import Foundation
import Network

public struct EnvironmentReport: Sendable, Codable, Hashable {
    public var diagnostics: [DiagnosticCheck]
    public var account: AppleAccountStatus
    public var xcodePath: String?
    public var developerDirectory: String?
    public var xcodeVersion: String?
    public var signingIdentities: [String]
    public var isDemoAvailable: Bool

    public init(diagnostics: [DiagnosticCheck] = [], account: AppleAccountStatus = .init(),
                xcodePath: String? = nil, developerDirectory: String? = nil,
                xcodeVersion: String? = nil, signingIdentities: [String] = [], isDemoAvailable: Bool = true) {
        self.diagnostics = diagnostics
        self.account = account
        self.xcodePath = xcodePath
        self.developerDirectory = developerDirectory
        self.xcodeVersion = xcodeVersion
        self.signingIdentities = signingIdentities
        self.isDemoAvailable = isDemoAvailable
    }
}

public actor EnvironmentInspector {
    private let runner: any ProcessRunning
    private let discovery: DeviceDiscoveryService
    private let clock: any ClockProtocol
    private let store: StateStore
    private var cache: (TimeInterval, EnvironmentReport)?
    private var probeTask: Task<EnvironmentReport, Never>?

    public init(runner: any ProcessRunning = LiveProcessRunner(), discovery: DeviceDiscoveryService? = nil,
                clock: any ClockProtocol = SystemClock(), store: StateStore = StateStore()) {
        self.runner = runner
        self.discovery = discovery ?? DeviceDiscoveryService(runner: runner)
        self.clock = clock
        self.store = store
    }

    public func inspect(force: Bool = false) async -> EnvironmentReport {
        let uptime = await clock.monotonicTime
        if let cache, !force, uptime - cache.0 < 60 { return cache.1 }
        if let probeTask { return await probeTask.value }
        let task = Task { await collect() }
        probeTask = task
        let report = await task.value
        cache = (uptime, report)
        probeTask = nil
        return report
    }

    private func collect() async -> EnvironmentReport {
        let date = await clock.now
        async let quota = try? store.loadQuota()
        async let selected = output("xcode-select", ["-p"])
        async let version = output("xcodebuild", ["-version"])
        async let deviceTool = output("xcrun", ["--find", "devicectl"])
        async let swiftTool = output("xcrun", ["--find", "swift"])
        async let swiftVersion = output("xcrun", ["swift", "--version"])
        async let identityOutput = output("security", ["find-identity", "-v", "-p", "codesigning"])
        async let teamOutput = output("defaults", ["read", "com.apple.dt.Xcode", "IDEProvisioningTeams"])
        async let discovered = try? discovery.discover()
        let directory = await selected
        let xcodeVersion = await version?.split(whereSeparator: \.isNewline).first.map(String.init)
        let xcodePath = directory.flatMap { path in
            path.range(of: ".app/").map { String(path[..<$0.upperBound].dropLast()) }
        }
        let hasDeviceTool = await deviceTool != nil
        let hasSwiftTool = await swiftTool != nil
        let installedSwift = await swiftVersion
        let swiftParts = installedSwift.flatMap { version in
            version.range(of: #"[0-9]+\.[0-9]+(?:\.[0-9]+)?"#, options: .regularExpression)
                .map { version[$0].split(separator: ".").compactMap { Int($0) } }
        } ?? []
        let modernSwift = !swiftParts.lexicographicallyPrecedes([6, 4, 2])
        let identityText = await identityOutput ?? ""
        let identities = identityText.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            guard line.contains("Apple Development:"), let start = line.firstIndex(of: "\""),
                  let end = line.lastIndex(of: "\""), start < end else { return nil }
            return String(line[line.index(after: start)..<end])
        }
        let devices = await discovered ?? []
        let profileDirectory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Developer/Xcode/UserData/Provisioning Profiles")
        let profiles = (try? FileManager.default.contentsOfDirectory(at: profileDirectory,
                                    includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let newest = profiles.filter { $0.pathExtension == "mobileprovision" }.max {
            modificationDate($0) < modificationDate($1)
        }
        let profile: ProvisioningProfileInfo?
        if let newest { profile = try? await ProvisioningProfileParser(processRunner: runner).parse(contentsOf: newest) }
        else { profile = nil }
        let teams = await teamOutput
        let signedIn = profile != nil || (teams?.contains("team") == true)
        let capacity = try? profileDirectory.deletingLastPathComponent().resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        let freeSpace = capacity ?? (try? FileManager.default.homeDirectoryForCurrentUser.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage)
        func check(_ id: DiagnosticCheck.ID, _ title: String, _ detail: String,
                   _ status: DiagnosticCheck.Status, _ action: Remediation? = nil) -> DiagnosticCheck {
            DiagnosticCheck(id: id, title: title, detail: detail, status: status,
                            remediation: status == .pass ? nil : action, checkedAt: date)
        }
        let modeStatus: DiagnosticCheck.Status =
            devices.contains { $0.isDeveloperModeEnabled == false } ? .fail :
            (devices.contains { $0.isDeveloperModeEnabled == true } ? .pass : .unknown)
        let diskStatus: DiagnosticCheck.Status = freeSpace.map {
            $0 < 3_000_000_000 ? .fail : ($0 < 10_000_000_000 ? .warn : .pass)
        } ?? .unknown
        let ledger = await quota
        let recentAppIDs = ledger?.appIDCreations.values.count {
            let age = date.timeIntervalSince($0)
            return age >= 0 && age < 7 * 86_400
        } ?? 0
        let account = AppleAccountStatus(teamID: profile?.teamID, teamName: profile?.teamName, isSignedIn: signedIn,
                                         appIDsUsedInLast7Days: recentAppIDs,
                                         activeAppsPerDevice: ledger?.installedBundleIDs.mapValues(\.count) ?? [:])
        let limitReached = recentAppIDs >= account.maxAppIDsPer7Days
        return EnvironmentReport(diagnostics: [
            check(.xcodeInstalled, "Xcode", xcodeVersion ?? "完整 Xcode 不可用",
                  xcodePath != nil && xcodeVersion != nil ? .pass : .fail, .openXcode),
            check(.commandLineTools, "Command Line Tools", installedSwift ?? "工具不可用",
                  hasDeviceTool && hasSwiftTool ? (modernSwift ? .pass : .warn) : .fail, .installCommandLineTools),
            check(.signingIdentity, "Apple Development", identities.joined(separator: ", "),
                  identities.isEmpty ? .fail : .pass, .openXcode),
            check(.xcodeAccount, "Xcode 账号", profile?.teamName ?? "检查 Xcode 登录状态",
                  signedIn ? .pass : .warn, .openXcode),
            check(.quota, "免费账号配额",
                  ledger == nil ? "无法读取本地配额记录" : "\(recentAppIDs) / \(account.maxAppIDsPer7Days) 个 App ID（过去 7 天，本地记录）",
                  ledger == nil ? .unknown : (limitReached ? .warn : .pass), limitReached ? .openWorkbench : nil),
            check(.deviceReachability, "设备连接", "\(devices.count) 台设备",
                  devices.contains { $0.lastSeenAt != nil } ? .pass : .warn),
            check(.wirelessPairing, "无线配对", "检查设备的配对状态",
                  devices.contains { $0.isPaired && $0.transport.isWireless } ? .pass : .unknown),
            check(.developerMode, "开发者模式", "检查设备的开发者模式", modeStatus, .openDeveloperSettings),
            check(.diskSpace, "磁盘空间", freeSpace.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "",
                  diskStatus),
            check(.profileDirectory, "描述文件", profileDirectory.path, profiles.isEmpty ? .warn : .pass, .openXcode),
            check(.network, "网络", "检查本机网络连通性", await networkAvailable() ? .pass : .fail)
        ], account: account,
            xcodePath: xcodePath, developerDirectory: directory, xcodeVersion: xcodeVersion,
            signingIdentities: identities)
    }

    private func output(_ binary: String, _ arguments: [String]) async -> String? {
        guard let result = try? await runner.run(Command(executable: URL(fileURLWithPath: "/usr/bin/" + binary),
            arguments: arguments, timeout: .seconds(15))), result.exitCode == 0 else { return nil }
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private func modificationDate(_ url: URL) -> Date {
    (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
}

private func networkAvailable() async -> Bool {
    await withCheckedContinuation { continuation in
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in
            monitor.cancel()
            continuation.resume(returning: path.status == .satisfied)
        }
        monitor.start(queue: DispatchQueue(label: "OmniSign.network-probe"))
    }
}
