import Foundation
import Testing
@testable import OmniSignCore

// MARK: - Fixtures

enum FixtureError: Error, CustomStringConvertible {
    case missing(String)

    var description: String {
        switch self {
        case .missing(let name): "Missing test fixture: \(name)"
        }
    }
}

enum Fixtures {
    static func url(_ name: String, _ extension: String) throws -> URL {
        guard let url = Bundle.module.url(forResource: name, withExtension: `extension`,
                                          subdirectory: "Fixtures") else {
            throw FixtureError.missing("\(name).\(`extension`)")
        }
        return url
    }

    static func data(_ name: String, _ extension: String) throws -> Data {
        try Data(contentsOf: try url(name, `extension`))
    }

    static func devicesJSON() throws -> Data { try data("devicectl-devices", "json") }
    static func appsJSON() throws -> Data { try data("devicectl-apps", "json") }
    static func profilePlist() throws -> Data { try data("profile-sample", "plist") }
}

func decodedSampleProfile() throws -> ProvisioningProfileInfo {
    try ProvisioningProfileParser(processRunner: FakeProcessRunner())
        .decodePlist(try Fixtures.profilePlist())
}

/// ISO-8601 date used by the profile fixture.
let sampleProfileExpiration = ISO8601DateFormatter().date(from: "2026-12-08T08:00:00Z")!
let sampleProfileCreation = ISO8601DateFormatter().date(from: "2026-12-01T08:00:00Z")!
let sampleProfileUUID = UUID(uuidString: "9F8E7D6C-5B4A-4321-8765-FEDCBA098765")!
let sampleTeamID = "AB12CD34EF"
let samplePhoneUDID = "00008140-001A2B3C4D5E6F01"
let samplePadUDID = "00008132-009F8E7D6C5B4A02"

/// Rewrites the sample plist after applying `mutate` to its root dictionary.
func mutatedProfileData(_ mutate: (inout [String: Any]) -> Void) throws -> Data {
    var root = try PropertyListSerialization.propertyList(
        from: try Fixtures.profilePlist(), format: nil) as! [String: Any]
    mutate(&root)
    return try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)
}

func entitlementsPlistData(teamID: String = sampleTeamID,
                           bundleID: String = "com.orbitnomad.HabitLoop") -> Data {
    let plist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
        <key>application-identifier</key>
        <string>\(teamID).\(bundleID)</string>
        <key>com.apple.developer.team-identifier</key>
        <string>\(teamID)</string>
        <key>get-task-allow</key>
        <true/>
        <key>keychain-access-groups</key>
        <array><string>\(teamID).*</string></array>
    </dict>
    </plist>
    """
    return Data(plist.utf8)
}

func appsInventoryJSON(bundleIDs: [String], version: String = "2.4.0", build: String = "141") throws -> Data {
    let apps: [[String: Any]] = bundleIDs.map { bundleID in
        [
            "bundleIdentifier": bundleID,
            "name": bundleID.split(separator: ".").last.map(String.init) ?? bundleID,
            "version": version,
            "bundleVersion": build,
            "url": "file:///private/var/containers/Bundle/Application/TEST/\(bundleID).app/",
            "appClip": false,
            "builtByDeveloper": true,
            "removable": true,
        ]
    }
    let root: [String: Any] = [
        "info": ["outcome": "success", "version": "397.28"],
        "result": ["apps": apps],
    ]
    return try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
}

func buildSettingsJSON(bundleIDs: [String]) throws -> Data {
    let entries: [[String: Any]] = bundleIDs.map { bundleID in
        let name = bundleID.split(separator: ".").last.map(String.init) ?? "App"
        return [
            "buildSettings": [
                "PRODUCT_BUNDLE_IDENTIFIER": bundleID,
                "FULL_PRODUCT_NAME": "\(name).app",
                "PRODUCT_NAME": name,
                "DEVELOPMENT_TEAM": sampleTeamID, "CURRENT_PROJECT_VERSION": "141",
            ],
        ]
    }
    return try JSONSerialization.data(withJSONObject: entries, options: [.sortedKeys])
}

// MARK: - Temporary files

struct TempDirectory: Sendable {
    let url: URL

    init(prefix: String = "OmniSignTests") throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        url = base
    }

    func url(_ relativePath: String) -> URL {
        url.appendingPathComponent(relativePath)
    }

    func makeDirectory(_ relativePath: String) throws -> URL {
        let directory = url(relativePath)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}

func makeAppBundle(at bundleURL: URL, bundleID: String) throws {
    try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
    let plist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
        <key>CFBundleIdentifier</key><string>\(bundleID)</string>
        <key>CFBundleExecutable</key><string>App</string>
        <key>CFBundleName</key><string>App</string>
        <key>CFBundlePackageType</key><string>APPL</string>
        <key>CFBundleShortVersionString</key><string>2.4.0</string>
        <key>CFBundleVersion</key><string>142</string>
    </dict>
    </plist>
    """
    try Data(plist.utf8).write(to: bundleURL.appendingPathComponent("Info.plist"))
    try Data().write(to: bundleURL.appendingPathComponent("embedded.mobileprovision"))
}

func posixPermissions(at url: URL) throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
}

// MARK: - Clock

/// A clock whose `sleep` completes immediately while still advancing time.
/// Useful for pipeline tests that must never perform real waiting.
actor ImmediateClock: ClockProtocol {
    private(set) var now: Date
    private(set) var monotonicTime: TimeInterval = 0
    private(set) var sleepCount = 0

    init(now: Date = Date(timeIntervalSince1970: 1_796_342_400)) {
        self.now = now
    }

    func sleep(for duration: Duration) async throws {
        try Task.checkCancellation()
        sleepCount += 1
        let interval = max(0, duration.timeInterval)
        now.addTimeInterval(interval)
        monotonicTime += interval
    }

    func setNow(_ date: Date) { now = date }
}

// MARK: - Recording

/// Thread-safe recorder for synchronous `progress` callbacks.
final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [(stage: RenewalStage, progress: Double)] = []

    func record(_ stage: RenewalStage, _ progress: Double) {
        lock.lock()
        storage.append((stage, progress))
        lock.unlock()
    }

    var events: [(stage: RenewalStage, progress: Double)] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    var stages: [RenewalStage] { events.map(\.stage) }
}

// MARK: - Async coordination (no real sleeps)

/// A one-shot gate that is cancellation aware.
actor Gate {
    private var opened = false
    private var entered = false
    private var waiters: [CheckedContinuation<Void, any Error>] = []

    func wait() async throws {
        entered = true
        try Task.checkCancellation()
        if opened { return }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if opened { continuation.resume() } else { waiters.append(continuation) }
            }
        } onCancel: {
            Task { await self.cancel() }
        }
        try Task.checkCancellation()
    }

    func waitUntilEntered() async {
        while !entered { await Task.yield() }
    }

    func open() {
        opened = true
        let pending = waiters
        waiters.removeAll()
        for continuation in pending { continuation.resume() }
    }

    func cancel() {
        let pending = waiters
        waiters.removeAll()
        for continuation in pending { continuation.resume(throwing: CancellationError()) }
    }
}

actor Flag {
    private(set) var value = false
    func set() { value = true }
    func reset() { value = false }
}

/// Polls a condition using only `Task.yield()` (never a real sleep).
@discardableResult
func eventually(iterations: Int = 20_000,
                _ condition: @escaping @Sendable () async -> Bool) async -> Bool {
    for _ in 0..<iterations {
        if await condition() { return true }
        await Task.yield()
    }
    return await condition()
}

func settle(_ iterations: Int = 200) async {
    for _ in 0..<iterations { await Task.yield() }
}

enum PumpError: Error { case timedOut }

enum PumpOutcome<T: Sendable>: Sendable {
    case value(T)
    case timedOut
}

/// Runs an operation while continuously advancing a `ManualClock`.
/// This is how tests drive production code that awaits `clock.sleep` without
/// ever performing a real wait.
func drive<T: Sendable>(clock: ManualClock, step: Duration = .seconds(1),
                        iterations: Int = 10_000,
                        operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: PumpOutcome<T>.self) { group in
        group.addTask { .value(try await operation()) }
        group.addTask {
            for _ in 0..<iterations {
                await Task.yield()
                await clock.advance(by: step)
            }
            return .timedOut
        }
        while let outcome = try await group.next() {
            switch outcome {
            case .value(let value):
                group.cancelAll()
                return value
            case .timedOut:
                group.cancelAll()
                throw PumpError.timedOut
            }
        }
        throw PumpError.timedOut
    }
}

// MARK: - Command helpers

extension CommandResult {
    static func success(_ stdout: Data = Data(), exitCode: Int32 = 0) -> CommandResult {
        CommandResult(exitCode: exitCode, stdout: stdout)
    }

    static func failure(_ stderr: String, exitCode: Int32 = 65,
                        stdout: String = "") -> CommandResult {
        CommandResult(exitCode: exitCode, stdout: Data(stdout.utf8), stderr: Data(stderr.utf8))
    }
}

extension Command {
    var toolName: String { executable.lastPathComponent }

    func hasArgument(_ argument: String) -> Bool { arguments.contains(argument) }
}

actor ResultBox<T: Sendable> {
    private(set) var value: T?
    func store(_ value: T) { self.value = value }
    var isDone: Bool { value != nil }
}

/// Runs production code that awaits `clock.sleep` while advancing a manual
/// clock, and returns the operation result instead of throwing it. The clock is
/// advanced at most one step after the operation completes, which keeps
/// time-sensitive assertions (for example a 30-second demo lockout) stable.
func driveResult<T: Sendable>(clock: ManualClock, step: Duration = .seconds(1),
                              iterations: Int = 5_000,
                              operation: @escaping @Sendable () async throws -> T)
    async throws -> Result<T, RenewalError> {
    let box = ResultBox<Result<T, RenewalError>>()
    let task = Task {
        let result: Result<T, RenewalError>
        do { result = .success(try await operation()) }
        catch let error as RenewalError { result = .failure(error) }
        catch { result = .failure(.unknown(message: "\(error)", exitCode: -1)) }
        await box.store(result)
    }
    for _ in 0..<iterations {
        if await box.isDone { break }
        await clock.advance(by: step)
        await Task.yield()
    }
    for _ in 0..<200 {
        if await box.isDone { break }
        await Task.yield()
    }
    await task.value
    guard let result = await box.value else { throw PumpError.timedOut }
    return result
}

// MARK: - Model factories

func makeDevice(udid: String = samplePhoneUDID,
                name: String = "Test iPhone",
                platform: ManagedDevice.Platform = .iPhone,
                productType: String = "iPhone17,1",
                marketingName: String = "iPhone 16 Pro",
                osVersion: String = "18.3",
                transport: ManagedDevice.Transport = .localNetwork,
                isPaired: Bool = true,
                developerMode: Bool? = true,
                lastSeenAt: Date? = Date(timeIntervalSince1970: 1_800_000_000),
                companionDeviceID: UUID? = nil) -> ManagedDevice {
    ManagedDevice(id: stableID(udid), udid: udid, name: name, platform: platform,
                  productType: productType, marketingName: marketingName, osVersion: osVersion,
                  transport: transport, isPaired: isPaired, isDeveloperModeEnabled: developerMode,
                  lastSeenAt: lastSeenAt, companionDeviceID: companionDeviceID)
}

func makeApp(id: UUID = UUID(),
             bundleID: String = "com.orbitnomad.HabitLoop",
             displayName: String = "HabitLoop",
             projectPath: String = "/tmp/HabitLoop.xcodeproj",
             scheme: String = "HabitLoop",
             configuration: String = "Release",
             platform: ManagedDevice.Platform = .iPhone,
             teamID: String? = sampleTeamID,
             profileUUID: UUID? = nil,
             expirationDate: Date? = nil,
             isWatchCompanion: Bool = false) -> SignedApp {
    var app = SignedApp(id: id, bundleID: bundleID, displayName: displayName, projectPath: projectPath,
              scheme: scheme, configuration: configuration, platform: platform, teamID: teamID,
              profileUUID: profileUUID, expirationDate: expirationDate,
              isWatchCompanion: isWatchCompanion)
    app.destination = Destination(deviceID: stableID(samplePhoneUDID), automatic: true)
    return app
}

func makeProfile(uuid: UUID = UUID(),
                 teamID: String = sampleTeamID,
                 expirationDate: Date = Date(timeIntervalSince1970: 1_900_000_000),
                 appIdentifier: String? = nil) -> ProvisioningProfileInfo {
    ProvisioningProfileInfo(
        name: "Test Profile", uuid: uuid, teamID: teamID, teamName: "Test Team",
        appIDName: "Test App",
        applicationIdentifier: appIdentifier ?? "\(teamID).com.orbitnomad.HabitLoop",
        creationDate: Date(timeIntervalSince1970: 1_800_000_000),
        expirationDate: expirationDate,
        provisionedDeviceUDIDs: [samplePhoneUDID], platforms: ["iOS"],
        entitlements: ["application-identifier": .string(appIdentifier ?? "\(teamID).com.orbitnomad.HabitLoop")],
        getTaskAllow: true)
}

// MARK: - Scripted scheduler backend

/// A deterministic `RenewalBackend` used to exercise `RenewalScheduler`
/// without any process, network, or real time.
actor SchedulerTestBackend: RenewalBackend {
    nonisolated let isDemo: Bool
    nonisolated let preferredClock: (any ClockProtocol)?

    private let clock: any ClockProtocol
    private var seed: SchedulerSnapshot?
    private var devices: [ManagedDevice]
    private var probeReport: EnvironmentReport
    private var failure: RenewalError?
    private var gate: Gate?
    private var offline = false
    private var verifiedPhone: InstallReceipt?

    func setVerifiedPhone(_ receipt: InstallReceipt) { verifiedPhone = receipt }

    func inspect(_ app: SignedApp, devices: [ManagedDevice]) async -> SignedApp {
        guard let verifiedPhone else { return app }
        var result = app
        result.phoneReceipt = verifiedPhone
        result.verificationPending = true
        return result
    }

    private(set) var renewCallCount = 0
    private(set) var cancelCallCount = 0
    private(set) var renewDeviceIDs: [UUID] = []
    private(set) var renewTriggers: [RenewalTrigger] = []

    init(seed: SchedulerSnapshot?, devices: [ManagedDevice], clock: any ClockProtocol,
         isDemo: Bool = false, probe: EnvironmentReport? = nil) {
        self.seed = seed
        self.devices = devices
        self.clock = clock
        self.isDemo = isDemo
        self.preferredClock = clock
        self.probeReport = probe ?? EnvironmentReport(
            diagnostics: [], account: AppleAccountStatus(teamID: sampleTeamID, teamName: "Test Team",
                                                        isSignedIn: true, accountKind: .freePersonal))
    }

    func setFailure(_ error: RenewalError?) { failure = error }
    func setGate(_ gate: Gate?) { self.gate = gate }
    func setOffline(_ value: Bool) { offline = value }
    func setDevices(_ value: [ManagedDevice]) { devices = value }

    func initialSnapshot() async -> SchedulerSnapshot? { seed }

    func probe() async -> EnvironmentReport { probeReport }

    func discoverDevices() async throws -> [ManagedDevice] {
        devices.map { device in
            var copy = device
            copy.lastSeenAt = offline ? nil : device.lastSeenAt
            return copy
        }
    }

    func renew(_ job: RenewalJob, app: SignedApp, device: ManagedDevice,
               progress: @escaping @Sendable (RenewalStage, Double) -> Void) async throws -> RenewalOutcome {
        renewCallCount += 1
        renewDeviceIDs.append(device.id)
        renewTriggers.append(job.trigger)
        if let gate { try await gate.wait() }
        try Task.checkCancellation()
        progress(.resolving, 0)
        progress(.provisioning, 0.4)
        if let failure { throw failure }
        progress(.installing, 0.6)
        progress(.verifying, 1)
        let now = await clock.now
        let expiration = now.addingTimeInterval(7 * 86_400)
        let profile = makeProfile(teamID: app.teamID ?? sampleTeamID,
                                  expirationDate: expiration,
                                  appIdentifier: "\(app.teamID ?? sampleTeamID).\(app.bundleID)")
        return RenewalOutcome(appID: app.id, deviceID: device.id, installedVersion: "2.4.0",
                              newExpiration: expiration, profile: profile,
                              buildDuration: 1)
    }

    func cancel(jobID: UUID) async { cancelCallCount += 1 }
}

// MARK: - Scheduler fixture

struct SchedulerFixture: Sendable {
    let scheduler: RenewalScheduler
    let backend: SchedulerTestBackend
    let store: StateStore
    let clock: ManualClock
    let directory: URL
    let device: ManagedDevice
    let app: SignedApp
}

func makeSchedulerFixture(
    expirationOffset: TimeInterval = 7 * 86_400,
    policy: RenewalPolicy = RenewalPolicy(),
    jitter: @escaping @Sendable () -> Double = { 0 },
    now: Date = Date(timeIntervalSince1970: 1_800_000_000),
    appPlatform: ManagedDevice.Platform = .iPhone,
    deviceLocked: Bool = false,
    isDemo: Bool = false
) async throws -> SchedulerFixture {
    let directory = try TempDirectory(prefix: "OmniSignSchedulerTests")
    let clock = ManualClock(now: now)
    let device = makeDevice(platform: appPlatform == .iPad ? .iPad : appPlatform,
                            productType: appPlatform == .iPad ? "iPad16,6" : "iPhone17,1",
                            marketingName: appPlatform == .iPad ? "iPad Pro 13-inch (M4)" : "iPhone 16 Pro",
                            lastSeenAt: deviceLocked ? nil : now)
    let app = makeApp(bundleID: "com.orbitnomad.HabitLoop", platform: appPlatform,
                      expirationDate: now.addingTimeInterval(expirationOffset))
    let seed = SchedulerSnapshot(devices: [device], apps: [app], jobs: [], policy: policy,
                                 account: AppleAccountStatus(teamID: sampleTeamID, teamName: "Test Team",
                                                             isSignedIn: true, accountKind: .freePersonal),
                                 isDemoMode: isDemo)
    let backend = SchedulerTestBackend(seed: seed, devices: [device], clock: clock, isDemo: isDemo)
    let store = StateStore(directory: directory.url("State"), mode: isDemo ? .demo : .live)
    let scheduler = RenewalScheduler(backend: backend, store: store, policy: policy,
                                     clock: clock, jitter: jitter)
    return SchedulerFixture(scheduler: scheduler, backend: backend, store: store, clock: clock,
                            directory: directory.url, device: device, app: app)
}

func finishScheduler(_ fixture: SchedulerFixture) async {
    await fixture.scheduler.stop()
    await settle(500)
    try? FileManager.default.removeItem(at: fixture.directory)
}

// MARK: - Pipeline fixture

/// Lets a test install the command handler after the fixture (which owns the
/// fake runner and its canned output) has been built.
actor DeferredCommandHandler {
    private var handler: (@Sendable (Command) async throws -> CommandResult)?

    func set(_ handler: @escaping @Sendable (Command) async throws -> CommandResult) {
        self.handler = handler
    }

    func run(_ command: Command) async throws -> CommandResult {
        guard let handler else { throw ProcessError.unexpectedCommand }
        return try await handler(command)
    }
}

struct PipelineFixture: Sendable {
    let pipeline: SigningPipeline
    let store: StateStore
    let runner: FakeProcessRunner
    let script: DeferredCommandHandler
    let app: SignedApp
    let device: ManagedDevice
    let projectURL: URL
    let productsURL: URL
    let directory: URL
    let profileData: Data
    let entitlementsData: Data
    let appsJSON: Data
    let buildSettingsJSON: Data
}

func makePipelineFixture(
    clock: any ClockProtocol = ImmediateClock(),
    policy: RenewalPolicy = RenewalPolicy(),
    accountKind: AccountKind = .freePersonal,
    extraInstalledBundleIDs: [String] = [],
    allBundleIDs: [String] = ["com.orbitnomad.HabitLoop"],
    profileData: Data? = nil,
    isWatchCompanion: Bool = false,
    appID: UUID = UUID(),
    bundleID: String = "com.orbitnomad.HabitLoop",
    scheme: String = "HabitLoop"
) async throws -> PipelineFixture {
    let directory = try TempDirectory(prefix: "OmniSignPipelineTests")
    let projectURL = directory.url("\(scheme).xcodeproj")
    try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
    let store = StateStore(directory: directory.url("State"), mode: .live)
    var app = makeApp(id: appID, bundleID: bundleID, displayName: scheme,
                      projectPath: projectURL.path, scheme: scheme,
                      isWatchCompanion: isWatchCompanion)
    let device = makeDevice()
    let buildDirectory = try await store.buildDirectory(for: app.id)
    let productsURL = buildDirectory.appendingPathComponent("Build/Products/Release-iphoneos")
    try FileManager.default.createDirectory(at: productsURL, withIntermediateDirectories: true)
    let productName = bundleID.split(separator: ".").last.map(String.init) ?? "App"
    try makeAppBundle(at: productsURL.appendingPathComponent("\(productName).app"), bundleID: bundleID)
    if isWatchCompanion {
        let url = productsURL.appendingPathComponent("\(productName).app/Watch/Companion.app")
        try makeAppBundle(at: url, bundleID: bundleID + ".watchkitapp")
        var meta = try DeploymentPackage.info(url)
        meta["WKCompanionAppBundleIdentifier"] = bundleID
        try PropertyListSerialization.data(fromPropertyList: meta, format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Info.plist"))
        app.destination?.watchID = stableID(samplePadUDID)
        app.destination?.watchBundleID = bundleID + ".watchkitapp"
    }
    let installed = allBundleIDs + extraInstalledBundleIDs
    let resolvedProfile = try profileData ?? Fixtures.profilePlist()
    let script = DeferredCommandHandler()
    let runner = FakeProcessRunner { command in try await script.run(command) }
    let pipeline = SigningPipeline(runner: runner,
                                   parser: ProvisioningProfileParser(processRunner: runner),
                                   policy: policy, store: store, clock: clock,
                                   accountKind: accountKind)
    return PipelineFixture(pipeline: pipeline, store: store, runner: runner, script: script,
                           app: app, device: device, projectURL: projectURL, productsURL: productsURL,
                           directory: directory.url, profileData: resolvedProfile,
                           entitlementsData: entitlementsPlistData(bundleID: bundleID),
                           appsJSON: try appsInventoryJSON(bundleIDs: installed),
                           buildSettingsJSON: try buildSettingsJSON(bundleIDs: Array(Set(allBundleIDs + [bundleID]))))
}

/// Default command handler for the live signing pipeline happy-path.
func defaultPipelineHandler(_ fixture: PipelineFixture) -> @Sendable (Command) async throws -> CommandResult {
    { command in
        if command.toolName == "xcodebuild" {
            if command.arguments.contains("-showBuildSettings") {
                return .success(fixture.buildSettingsJSON)
            }
            return .success()
        }
        let path = command.arguments.last ?? ""
        let extraBundle = path.contains("Companion.app") ? fixture.app.destination?.watchBundleID :
            (path.contains("PulseRead.app") ? "com.orbitnomad.PulseRead" : nil)
        if command.toolName == "security" {
            if command.arguments.first == "cms" {
                guard let extraBundle else { return .success(fixture.profileData) }
                return .success(try mutatedProfileData {
                    if extraBundle.hasSuffix(".watchkitapp") {
                        $0["UUID"] = "D760DC25-99B9-4DBB-9B29-D8AAFB540DDB"
                    }
                    var ent = $0["Entitlements"] as! [String:Any]
                    ent["application-identifier"] = sampleTeamID + "." + extraBundle
                    $0["Entitlements"] = ent
                })
            }
            if command.arguments.first == "find-identity" {
                return .success(Data("1) ABC \"Apple Development: Test (\(sampleTeamID))\"".utf8))
            }
        }
        if command.toolName == "codesign" {
            if command.arguments.first == "-d" { return .success(extraBundle.map { entitlementsPlistData(bundleID: $0) } ?? fixture.entitlementsData) }
            return .success()
        }
        if command.toolName == "xcrun" {
            if command.hasArgument("devices") {
                return .success(Data("""
                {"result":{"devices":[{"identifier":"\(samplePadUDID)","hardwareProperties":{"udid":"\(samplePadUDID)","productType":"Watch4,5","platform":"watchOS"},"deviceProperties":{"name":"Watch"},"connectionProperties":{"pairingState":"paired","tunnelState":"connected","companionDeviceIdentifier":"\(samplePhoneUDID)"}}]}}
                """.utf8))
            }
            if command.hasArgument("processes") { return .success(Data(#"{"result":{"runningProcesses":[]}}"#.utf8)) }
            if command.hasArgument("profile") {
                let uuid = command.hasArgument(samplePadUDID) ? "D760DC25-99B9-4DBB-9B29-D8AAFB540DDB" : sampleProfileUUID.uuidString
                return .success(Data("""
                {"result":{"provisioningProfiles":[{"uuid":"\(uuid)","expirationDate":"2026-12-08T08:00:00Z"}]}}
                """.utf8))
            }
            let watch = command.hasArgument(samplePadUDID)
            let current = await fixture.runner.commands.reversed().prefix { !$0.hasArgument("-showBuildSettings") }
            let installed = current.contains { $0.hasArgument("install") && $0.hasArgument(watch ? samplePadUDID : samplePhoneUDID) }
            if watch, let id = fixture.app.destination?.watchBundleID {
                return .success(try appsInventoryJSON(bundleIDs: [id], build: installed ? "142" : "141"))
            }
            let data = String(decoding: fixture.appsJSON, as: UTF8.self)
            return .success(installed ? Data(data.replacingOccurrences(of: "\"141\"", with: "\"142\"").utf8) : fixture.appsJSON)
        }
        throw ProcessError.unexpectedCommand
    }
}

extension RenewalPolicy {
    static let managed = RenewalPolicy(renewalThreshold: 72 * 3600, checkInterval: 4 * 3600)
}
