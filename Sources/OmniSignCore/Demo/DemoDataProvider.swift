import Foundation

public struct ScriptedFailure: Sendable {
    public let appID: UUID
    public let automaticRun: Int
    public let reason: RenewalError
    public let recoveryDelay: Duration
}

public struct DemoScenario: Sendable {
    public var devices: [ManagedDevice]
    public var apps: [SignedApp]
    public var simulatedNow: Date
    public var speed: Double
    public var scriptedFailures: [ScriptedFailure]
    public var jobs: [RenewalJob]
}

public struct DemoDataProvider: DeviceProviding {
    public init() {}
    public func discoverDevices() async throws -> [ManagedDevice] { Self.scenario.devices }

    public static let scenario: DemoScenario = {
        let start = Date(timeIntervalSince1970: 1_796_342_400)
        func device(_ model: String, name: String, platform: ManagedDevice.Platform,
                    version: String, companion: UUID? = nil) -> ManagedDevice {
            ManagedDevice(id: stableID(model), udid: "demo-\(model)", name: name, platform: platform,
                productType: model, marketingName: name, osVersion: version, transport: .localNetwork,
                isPaired: true, isDeveloperModeEnabled: true, lastSeenAt: start, companionDeviceID: companion)
        }
        let phone = device("iPhone17,1", name: "iPhone 16 Pro", platform: .iPhone, version: "18.2")
        let pad = device("iPad16,6", name: "iPad Pro 13-inch (M4)", platform: .iPad, version: "18.2")
        let watch = device("Watch7,5", name: "Apple Watch Ultra 2", platform: .watch, version: "11.2", companion: phone.id)
        func app(_ name: String, slug: String, platform: ManagedDevice.Platform,
                 hours: Double?, companion: Bool = false) -> SignedApp {
            SignedApp(id: stableID(slug), bundleID: "com.omnisign.demo." + slug, displayName: name,
                projectPath: "/Demo/\(name).xcodeproj", scheme: name, platform: platform,
                teamID: "DEMO123456", installedVersion: "1.0", installedAt: start.addingTimeInterval(-86400),
                expirationDate: hours.map { start.addingTimeInterval($0 * 3600) }, isWatchCompanion: companion)
        }
        let healthy = app("OmniDemo", slug: "omnidemo", platform: .iPhone, hours: 123)
        let habit = app("HabitLoop", slug: "habitloop", platform: .iPhone, hours: 28)
        let focus = app("FocusTimer", slug: "focustimer", platform: .iPhone, hours: 6, companion: true)
        let sketch = app("SketchBook", slug: "sketchbook", platform: .iPad, hours: 24)
        let notes = app("Notes+", slug: "notes", platform: .iPad, hours: -1)
        let focusWatch = app("FocusTimer", slug: "focustimer.watch", platform: .watch, hours: nil, companion: true)
        let job = RenewalJob(id: stableID("demo-sketchbook-job"), appID: sketch.id, deviceID: pad.id,
                             state: .running(stage: .signing, startedAt: start, progress: 0.42),
                             createdAt: start, trigger: .launch)
        let failed = RenewalJob(id: stableID("demo-notes-job"), appID: notes.id, deviceID: pad.id,
                                state: .failed(attempt: 1, error: .configurationInvalid(tr("Invalid demo configuration", "Configurazione demo non valida", "演示配置无效")), nextRetryAt: nil),
                                createdAt: start.addingTimeInterval(-3600), trigger: .timer, attempt: 1)
        return DemoScenario(devices: [phone, pad, watch], apps: [healthy, habit, focus, sketch, notes, focusWatch],
            simulatedNow: start, speed: 60,
            scriptedFailures: [ScriptedFailure(appID: habit.id, automaticRun: 1, reason: .deviceLocked,
                                               recoveryDelay: .seconds(30))], jobs: [job, failed])
    }()
}
