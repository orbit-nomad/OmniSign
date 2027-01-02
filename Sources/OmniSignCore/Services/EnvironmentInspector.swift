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
    private var probeTask: (id: UUID, task: Task<Void, Never>)?
    private var waiters: [UUID: AsyncStream<EnvironmentReport>.Continuation] = [:]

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
        guard !Task.isCancelled else { return cache?.1 ?? EnvironmentReport() }
        let waiter = UUID()
        let (stream, continuation) = AsyncStream<EnvironmentReport>.makeStream(bufferingPolicy: .bufferingNewest(1))
        waiters[waiter] = continuation
        if probeTask == nil {
            let id = UUID()
            probeTask = (id, Task {
                let report = await collect()
                let completedAt = await clock.monotonicTime
                completeProbe(id, report: report, at: completedAt)
            })
        }
        var iterator = stream.makeAsyncIterator()
        let report = await iterator.next()
        waiters.removeValue(forKey: waiter)
        if waiters.isEmpty, let pending = probeTask {
            pending.task.cancel()
            probeTask = nil
        }
        return report ?? cache?.1 ?? EnvironmentReport()
    }

    private func completeProbe(_ id: UUID, report: EnvironmentReport, at completedAt: TimeInterval) {
        guard probeTask?.id == id else { return }
        cache = (completedAt, report)
        probeTask = nil
        for waiter in waiters.values {
            waiter.yield(report)
            waiter.finish()
        }
        waiters.removeAll()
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
        async let discovered = try? discovery.discover(timeout: .seconds(15))
        async let network = networkAvailable()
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
        let newest = profiles.lazy.filter { $0.pathExtension == "mobileprovision" }
            .map { ($0, modificationDate($0)) }.max { $0.1 < $1.1 }?.0
        let profile: ProvisioningProfileInfo?
        if let newest, !Task.isCancelled {
            profile = try? await ProvisioningProfileParser(processRunner: runner)
                .parse(contentsOf: newest, timeout: .seconds(15))
        } else { profile = nil }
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
        let recentAppIDs = ledger?.occupiedAppIDs(at: date).count ?? 0
        let account = AppleAccountStatus(teamID: profile?.teamID, teamName: profile?.teamName, isSignedIn: signedIn,
                                         appIDsUsedInLast7Days: recentAppIDs,
                                         activeAppsPerDevice: ledger?.installedBundleIDs.mapValues(\.count) ?? [:])
        let limitReached = recentAppIDs >= account.maxAppIDsPer7Days
        return EnvironmentReport(diagnostics: [
            check(.xcodeInstalled, DiagnosticCheck.ID.xcodeInstalled.displayName, xcodeVersion ?? tr("Full Xcode unavailable", "Xcode completo non disponibile", "找不到完整的 Xcode"),
                  xcodePath != nil && xcodeVersion != nil ? .pass : .fail, .openXcode),
            check(.commandLineTools, DiagnosticCheck.ID.commandLineTools.displayName, installedSwift ?? tr("Tools unavailable", "Strumenti non disponibili", "工具不可用"),
                  hasDeviceTool && hasSwiftTool ? (modernSwift ? .pass : .warn) : .fail, .installCommandLineTools),
            check(.signingIdentity, DiagnosticCheck.ID.signingIdentity.displayName, identities.joined(separator: ", "),
                  identities.isEmpty ? .fail : .pass, .openXcode),
            check(.xcodeAccount, DiagnosticCheck.ID.xcodeAccount.displayName, profile?.teamName ?? tr("Check Xcode sign-in", "Controlla l’accesso a Xcode", "请检查 Xcode 登录状态"),
                  signedIn ? .pass : .warn, .openXcode),
            check(.quota, DiagnosticCheck.ID.quota.displayName,
                  ledger == nil ? tr("Cannot read local usage", "Impossibile leggere l’utilizzo locale", "无法读取本地使用情况") : tr("\(recentAppIDs) / \(account.maxAppIDsPer7Days) App IDs · 7 days on this Mac", "\(recentAppIDs) / \(account.maxAppIDsPer7Days) ID app · 7 giorni su questo Mac", "此 Mac 近 7 天使用的 App ID · \(recentAppIDs) / \(account.maxAppIDsPer7Days)"),
                  ledger == nil ? .unknown : (limitReached ? .warn : .pass), limitReached ? .openWorkbench : nil),
            check(.deviceReachability, DiagnosticCheck.ID.deviceReachability.displayName, tr("Devices · \(devices.count)", "Dispositivi · \(devices.count)", "设备 · \(devices.count)"),
                  devices.contains { $0.lastSeenAt != nil } ? .pass : .warn),
            check(.wirelessPairing, DiagnosticCheck.ID.wirelessPairing.displayName, tr("Device pairing status", "Stato abbinamento", "设备配对状态"),
                  devices.contains { $0.isPaired && $0.transport.isWireless } ? .pass : .unknown),
            check(.developerMode, DiagnosticCheck.ID.developerMode.displayName, tr("Check Developer Mode", "Controlla la modalità sviluppatore", "请检查开发者模式"), modeStatus, .openDeveloperSettings),
            check(.diskSpace, DiagnosticCheck.ID.diskSpace.displayName, freeSpace.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "",
                  diskStatus),
            check(.profileDirectory, DiagnosticCheck.ID.profileDirectory.displayName, profileDirectory.path, profiles.isEmpty ? .warn : .pass, .openXcode),
            check(.network, DiagnosticCheck.ID.network.displayName, tr("Network connectivity", "Connettività del Mac", "网络连接"), await network)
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

private func networkAvailable() async -> DiagnosticCheck.Status {
    let (updates, continuation) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let monitor = NWPathMonitor()
    monitor.pathUpdateHandler = { path in
        continuation.yield(path.status == .satisfied)
        continuation.finish()
    }
    monitor.start(queue: DispatchQueue(label: "OmniSign.network-probe"))
    defer { monitor.cancel() }
    return await networkStatus(updates: updates, timeout: .seconds(2))
}

func networkStatus(updates: AsyncStream<Bool>, timeout: Duration) async -> DiagnosticCheck.Status {
    await withTaskGroup(of: DiagnosticCheck.Status.self) { group in
        group.addTask {
            var iterator = updates.makeAsyncIterator()
            guard let available = await iterator.next() else { return .unknown }
            return available ? .pass : .fail
        }
        group.addTask {
            try? await Task.sleep(for: timeout)
            return .unknown
        }
        let status = await group.next() ?? .unknown
        group.cancelAll()
        return status
    }
}
