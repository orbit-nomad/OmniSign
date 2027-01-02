import Foundation

struct DeviceSession: Sendable {
    let device: ManagedDevice
    let bundle: String
    let runner: any ProcessRunning
    let clock: any ClockProtocol

    struct Installed: Equatable, Sendable {
        let version: String
        let path: String
    }

    private func rows(_ command: [String], _ key: String, _ extra: [String]) async throws -> [[String:Any]] {
        try Task.checkCancellation()
        let data: Data
        do {
            data = try await deviceJSON(runner: runner,
                arguments: ["device"] + command + ["--device", device.udid] + extra, timeout: .seconds(32))
        } catch ProcessError.timedOut { throw RenewalError.deviceUnreachable }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String:Any],
              let result = root["result"] as? [String:Any], let values = result[key] as? [[String:Any]]
        else { throw RenewalError.verificationFailed("设备返回的信息不完整") }
        return values
    }

    func installed() async throws -> Installed? {
        let apps = try await rows(["info","apps"], "apps", ["--bundle-id", bundle])
        return try read(apps)
    }

    func read(_ apps: [[String:Any]]) throws -> Installed? {
        guard let app = apps.first(where: { ($0["bundleIdentifier"] ?? $0["bundleID"]) as? String == bundle }) else { return nil }
        guard app["builtByDeveloper"] as? Bool == true,
              let version = app["bundleVersion"] as? String, !version.isEmpty,
              let path = app["url"] as? String, !path.isEmpty else {
            throw RenewalError.verificationFailed("无法识别此设备上的安装：" + device.name)
        }
        return Installed(version: version, path: path)
    }

    func requireIdle(_ current: Installed?) async throws {
        guard let current else { return }
        let components = URL(string: current.path)?.path(percentEncoded: false).split(separator: "/").suffix(2) ?? []
        guard components.count == 2, let filename = components.last, filename.hasSuffix(".app") else {
            throw RenewalError.verificationFailed("无法验证 App 是否正在运行")
        }
        let search = String(filename.dropLast(4))
        let processes = try await rows(["info","processes"], "runningProcesses", ["--search", search])
        let fragment = "/" + components.joined(separator: "/") + "/"
        for row in processes {
            guard let raw = row["executable"] as? String, let path = URL(string: raw)?.path(percentEncoded: false),
                  !path.isEmpty, !path.contains(fragment) else {
                throw RenewalError.appInUse
            }
        }
    }

    func profiles() async throws -> [UUID:Date] {
        let list = try await rows(["profile","list"], "provisioningProfiles",
                                  ["--type","provisioning","--search",bundle])
        var found: [UUID:Date] = [:]
        let normal = ISO8601DateFormatter()
        let fractions = ISO8601DateFormatter()
        fractions.formatOptions.insert(.withFractionalSeconds)
        for row in list {
            if let raw = row["uuid"] as? String, let uuid = UUID(uuidString: raw),
               let stamp = row["expirationDate"] as? String,
               let date = normal.date(from: stamp) ?? fractions.date(from: stamp) {
                found[uuid] = date
            }
        }
        return found
    }

    func confirm(_ pkg: DeploymentPackage) async throws -> InstallReceipt {
        for delay in [0, 2, 5] {
            if delay > 0 { try await clock.sleep(for: .seconds(delay)) }
            guard let app = try await installed(), app.version == pkg.build else { continue }
            if let actual = try await profiles()[pkg.profile.uuid], actual == pkg.profile.expirationDate {
                return InstallReceipt(deviceID: device.id, bundleID: bundle, build: pkg.build,
                    profile: pkg.profile.uuid, expires: actual, verifiedAt: await clock.now)
            }
        }
        throw RenewalError.verificationFailed("无法确认此设备上的构建或描述文件：" + device.name)
    }

    func checkBeforeInstall(previous: Installed?, pkg: DeploymentPackage, automatic: Bool) async throws -> Bool {
        let current = try await installed()
        if current?.version == pkg.build, try await profiles()[pkg.profile.uuid] == pkg.profile.expirationDate {
            return false
        }
        guard previous == current, current != nil || !automatic else {
            throw RenewalError.verificationFailed("构建期间设备上的安装发生了变化。")
        }
        if let current, current.version.compare(pkg.build, options: .numeric) == .orderedDescending {
            throw RenewalError.configurationInvalid("已安装的构建版本较新。")
        }
        try await requireIdle(current)
        return true
    }

    /// Probe only the selected Watch. CoreDevice opens a new tunnel when it can.
    func reconnectWatch() async throws -> Installed? {
        for delay in [0, 4, 8] {
            if delay > 0 {
                try await clock.sleep(for: .seconds(delay))
                _ = try? await deviceJSON(runner: runner,
                    arguments: ["device","info","details","--device",device.udid], timeout: .seconds(12))
            }
            do { return try await installed() }
            catch is CancellationError { throw CancellationError() }
            catch let error as RenewalError where error != .deviceUnreachable {
                if case .unknown = error { continue }
                throw error
            } catch { continue }
        }
        throw RenewalError.deviceUnreachable
    }
}

struct DeploymentPackage: Sendable {
    let url: URL
    let build: String
    let profile: ProvisioningProfileInfo

    static func info(_ url: URL) throws -> [String:Any] {
        let data = try Data(contentsOf: url.appendingPathComponent("Info.plist"))
        guard let fields = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String:Any]
        else { throw RenewalError.verificationFailed("Info.plist") }
        return fields
    }

    static func validate(url: URL, profile: ProvisioningProfileInfo, entitlements: Data, team: String,
                         session: DeviceSession, now: Date, workout: Bool) throws -> Self {
        let meta = try info(url)
        let expected = team + "." + session.bundle
        let device = session.device
        let signed = try PropertyListSerialization.propertyList(from: entitlements, format: nil) as? [String:Any]
        guard meta["CFBundleIdentifier"] as? String == session.bundle,
              let version = meta["CFBundleVersion"] as? String, !version.isEmpty,
              profile.teamID == team, profile.applicationIdentifier == expected, profile.getTaskAllow,
              profile.platforms.contains("iOS") || (device.platform == .watch && profile.platforms.contains("watchOS")),
              profile.provisionedDeviceUDIDs.contains(where: {
                  $0.caseInsensitiveCompare(device.hardwareID ?? device.udid) == .orderedSame }),
              signed?["application-identifier"] as? String == expected,
              signed?["com.apple.developer.team-identifier"] as? String == team,
              signed?["get-task-allow"] as? Bool == true else {
            throw RenewalError.verificationFailed("请检查此 App 的团队、设备和签名：" + session.bundle)
        }
        guard profile.expirationDate > now else { throw RenewalError.verificationFailed("构建使用的描述文件已过期") }
        if let minimum = meta["MinimumOSVersion"] as? String, !device.osVersion.isEmpty,
           minimum.compare(device.osVersion, options: .numeric) == .orderedDescending {
            throw RenewalError.configurationInvalid("\(device.name) · \(minimum)+")
        }
        let health = "com.apple.developer.healthkit"
        if workout || signed?[health] as? Bool == true {
            guard signed?[health] as? Bool == true, profile.entitlements[health] == .bool(true) else {
                throw RenewalError.verificationFailed("HealthKit · " + session.bundle)
            }
        }
        if workout {
            guard (meta["WKBackgroundModes"] as? [String])?.contains("workout-processing") == true,
                  meta["NSHealthShareUsageDescription"] != nil, meta["NSHealthUpdateUsageDescription"] != nil
            else { throw RenewalError.verificationFailed("HealthKit · workout-processing") }
        }
        return Self(url: url, build: version, profile: profile)
    }
}
