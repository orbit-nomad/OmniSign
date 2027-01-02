import CryptoKit
import Foundation
import OSLog

public protocol DeviceProviding: Sendable {
    func discoverDevices() async throws -> [ManagedDevice]
}

public actor DeviceDiscoveryService: DeviceProviding {
    private let runner: any ProcessRunning
    private let demo: (any DeviceProviding)?
    private var monitor: Task<Void, Never>?

    public init(runner: any ProcessRunning = LiveProcessRunner(), demo: (any DeviceProviding)? = nil) {
        self.runner = runner
        self.demo = demo
    }

    public func discoverDevices() async throws -> [ManagedDevice] { try await discover() }

    public func discover() async throws -> [ManagedDevice] {
        try await discover(timeout: .seconds(60))
    }

    func discover(timeout: Duration) async throws -> [ManagedDevice] {
        if let demo { return try await demo.discoverDevices() }
        let result = try await deviceJSON(runner: runner, arguments: ["list", "devices"], timeout: timeout)
        return try Self.decodeJSON(result)
    }

    /// A closed CoreDevice tunnel can be opened on demand, even over Wi-Fi.
    func probe(_ device: ManagedDevice) async throws -> Bool {
        let data = try await deviceJSON(runner: runner,
            arguments: ["device", "info", "lockState", "--device", device.udid], timeout: .seconds(25))
        struct Reply: Decodable {
            struct Status: Decodable {
                let deviceIdentifier: String
                let passcodeRequired: Bool
            }
            let result: Status
        }
        let status = try JSONDecoder().decode(Reply.self, from: data).result
        guard status.deviceIdentifier.caseInsensitiveCompare(device.udid) == .orderedSame else {
            throw RenewalError.deviceUnreachable
        }
        return status.passcodeRequired
    }

    deinit { monitor?.cancel() }

    public func startMonitoring(interval: Duration = .seconds(20)) -> AsyncStream<[ManagedDevice]> {
        stopMonitoring()
        let (stream, continuation) = AsyncStream<[ManagedDevice]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let task = Task { [weak self] in
            while !Task.isCancelled, self != nil {
                if let devices = try? await self?.discover(), !Task.isCancelled { continuation.yield(devices) }
                do { try await Task.sleep(for: max(.milliseconds(100), interval)) }
                catch { break }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        monitor = task
        return stream
    }

    public func stopMonitoring() {
        monitor?.cancel()
        monitor = nil
    }

    public nonisolated static func decodeJSON(_ data: Data, now: Date = Date()) throws -> [ManagedDevice] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = ((root["result"] as? [String: Any])?["devices"] ?? root["devices"]) as? [[String: Any]]
        else { throw CocoaError(.fileReadCorruptFile) }
        var found: [ManagedDevice] = []
        var seen: Set<String> = []
        var companions: [UUID: String] = [:]
        var identifiers: [String: UUID] = [:]
        for entry in entries {
            let hardware = entry["hardwareProperties"] as? [String: Any] ?? [:]
            let properties = entry["deviceProperties"] as? [String: Any] ?? [:]
            let connection = entry["connectionProperties"] as? [String: Any] ?? [:]
            guard let udid = (entry["identifier"] ?? hardware["udid"] ?? entry["udid"]) as? String,
                  !udid.isEmpty else { continue }
            let product = (hardware["productType"] ?? entry["productType"]) as? String ?? ""
            let platform: ManagedDevice.Platform
            if product.hasPrefix("iPhone") { platform = .iPhone }
            else if product.hasPrefix("iPad") { platform = .iPad }
            else if product.hasPrefix("Watch") { platform = .watch }
            else {
                Logger(subsystem: "OmniSign", category: "Discovery").warning("Unknown device platform: \(product)")
                continue
            }
            guard seen.insert(udid.lowercased()).inserted else { continue }
            let marketing = hardware["marketingName"] as? String ?? [
                "iPhone17,1": "iPhone 16 Pro", "iPad16,6": "iPad Pro 13-inch (M4)", "Watch7,5": "Apple Watch Ultra 2"
            ][product] ?? product
            let transport = (connection["transportType"] as? String)?.lowercased()
            let tunnel = (connection["tunnelState"] as? String)?.lowercased()
            let paired = (connection["pairingState"] as? String)?.lowercased() == "paired"
            let reachable = tunnel == "connected" || (tunnel == nil && transport == "wired" && paired)
            let mode = properties["developerModeStatus"] as? String
            let id = stableID(udid)
            identifiers[udid.lowercased()] = id
            if let hardwareID = hardware["udid"] as? String { identifiers[hardwareID.lowercased()] = id }
            companions[id] = (connection["companionDeviceIdentifier"] ?? properties["companionDeviceIdentifier"]) as? String
            var device = ManagedDevice(id: id, udid: udid, name: properties["name"] as? String ?? marketing,
                platform: platform, productType: product, marketingName: marketing,
                osVersion: properties["osVersionNumber"] as? String ?? "",
                transport: transport == "wired" ? .wired : (transport == "localnetwork" ? .localNetwork : .unknown),
                isPaired: paired,
                isDeveloperModeEnabled: properties["developerModeEnabled"] as? Bool
                    ?? (mode == "enabled" ? true : (mode == "disabled" ? false : nil)),
                lastSeenAt: reachable ? now : nil)
            device.isLocked = (properties["isLocked"] ?? properties["locked"]) as? Bool
            found.append(device)
        }
        let phones = found.filter { $0.platform == .iPhone && $0.isPaired }
        return found.map { device in
            var device = device
            if let companion = companions[device.id] {
                device.companionDeviceID = identifiers[companion.lowercased()]
            } else if device.platform == .watch, device.isPaired, phones.count == 1 {
                device.companionDeviceID = phones.first?.id
            }
            return device
        }
    }

    public nonisolated static func inferWatchCompanions(devices: [ManagedDevice], apps: [SignedApp]) -> [ManagedDevice] {
        guard apps.contains(where: { $0.isWatchCompanion && $0.platform == .iPhone }) else { return devices }
        let companionIDs = Set(devices.lazy.filter { $0.platform == .watch }.compactMap(\.companionDeviceID))
        let inferred = devices.filter { $0.platform == .iPhone && $0.isPaired }.compactMap { phone -> ManagedDevice? in
            guard !companionIDs.contains(phone.id) else { return nil }
            let identifier = "watch-companion-\(phone.id)"
            return ManagedDevice(id: stableID(identifier), udid: identifier, name: "Apple Watch",
                platform: .watch, productType: "Watch", marketingName: "Apple Watch", osVersion: "",
                transport: phone.transport, isPaired: true, lastSeenAt: phone.lastSeenAt, companionDeviceID: phone.id)
        }
        return devices + inferred
    }
}

func stableID(_ text: String) -> UUID {
    if let uuid = UUID(uuidString: text) { return uuid }
    let hash = Array(SHA256.hash(data: Data(text.lowercased().utf8)))
    return UUID(uuid: (hash[0], hash[1], hash[2], hash[3], hash[4], hash[5], hash[6], hash[7],
                       hash[8], hash[9], hash[10], hash[11], hash[12], hash[13], hash[14], hash[15]))
}

func deviceJSON(runner: any ProcessRunning, arguments: [String], timeout: Duration = .seconds(60)) async throws -> Data {
    let directory = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                appropriateFor: FileManager.default.temporaryDirectory, create: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let output = directory.appendingPathComponent("devicectl.json")
    let result = try await runner.run(Command(executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
        arguments: ["devicectl"] + arguments + ["--json-output", output.path], timeout: timeout))
    guard result.exitCode == 0 else {
        throw ErrorClassifier.classify(stderr: result.errorOutput, exitCode: result.exitCode)
    }
    if let data = try? Data(contentsOf: output), !data.isEmpty { return data }
    guard let start = result.stdout.firstIndex(of: 123), let end = result.stdout.lastIndex(of: 125),
          start <= end else { throw CocoaError(.fileReadCorruptFile) }
    return Data(result.stdout[start...end])
}
