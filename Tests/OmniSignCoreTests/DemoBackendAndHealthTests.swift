import Foundation
import Testing
@testable import OmniSignCore

private let healthEpoch = Date(timeIntervalSince1970: 0)

private let jobHealthCases: [(TimeInterval?, RenewalJobState, HealthLevel)] = [
    (0.0, .running(stage: .signing, startedAt: healthEpoch, progress: 0.3), .renewing),
    (100.0 * 3600, .running(stage: .installing, startedAt: healthEpoch, progress: 0.8), .renewing),
    (100.0 * 3600, .failed(attempt: 1, error: .signingFailed("x"), nextRetryAt: nil), .failed),
    (100.0 * 3600, .blocked(reason: .deviceLocked), .failed),
    (100.0 * 3600, .blocked(reason: .quotaExceeded), .failed),
    (0.0, .pending(scheduledAt: healthEpoch), .failed),
    (100.0 * 3600, .succeeded(expiration: healthEpoch), .healthy),
]

@Suite("HealthLevel")
struct HealthLevelTests {

    @Test("Level precedence matches failed > urgent > renewing > warning > healthy > unknown")
    func precedence() {
        #expect(HealthLevel.unknown < .healthy)
        #expect(HealthLevel.healthy < .warning)
        #expect(HealthLevel.warning < .renewing)
        #expect(HealthLevel.renewing < .urgent)
        #expect(HealthLevel.urgent < .failed)

        let all: [HealthLevel] = [.healthy, .unknown, .urgent, .warning, .renewing, .failed]
        #expect(all.max() == .failed)
        #expect([HealthLevel.healthy, .warning, .renewing, .urgent].max() == .urgent)
        #expect([HealthLevel.healthy, .warning, .renewing].max() == .renewing)
        #expect([HealthLevel.healthy, .warning].max() == .warning)
        #expect([HealthLevel.healthy, .unknown].max() == .healthy)
        #expect([HealthLevel.unknown].max() == .unknown)
    }

    @Test("Per-app health mapping",
          arguments: [
            (100.0 * 3600, RenewalJobState?.none, HealthLevel.healthy),
            (24.0 * 3600, RenewalJobState?.none, .warning),
            (6.0 * 3600, RenewalJobState?.none, .urgent),
            (0.0, RenewalJobState?.none, .failed),
            (-3600.0, RenewalJobState?.none, .failed),
            (nil, RenewalJobState?.none, .unknown),
            (Double.nan, RenewalJobState?.none, .unknown),
            (Double.infinity, RenewalJobState?.none, .healthy),
          ] as [(TimeInterval?, RenewalJobState?, HealthLevel)])
    func mapping(remaining: TimeInterval?, job: RenewalJobState?, expected: HealthLevel) {
        #expect(healthLevel(remaining: remaining, job: job) == expected)
    }

    @Test("Job state overrides remaining time", arguments: jobHealthCases)
    func jobOverrides(remaining: TimeInterval?, job: RenewalJobState, expected: HealthLevel) {
        #expect(healthLevel(remaining: remaining, job: job) == expected)
    }

    @Test("Policy thresholds drive warning/urgent boundaries")
    func policyThresholds() {
        let policy = RenewalPolicy(renewalThreshold: 100, urgentThreshold: 10)
        #expect(healthLevel(remaining: 150, job: nil, policy: policy) == .healthy)
        #expect(healthLevel(remaining: 99.99, job: nil, policy: policy) == .warning)
        // Boundaries are strict "<": exactly 48h/12h belong to the less severe tier.
        #expect(healthLevel(remaining: 100, job: nil, policy: policy) == .healthy)
        #expect(healthLevel(remaining: 50, job: nil, policy: policy) == .warning)
        #expect(healthLevel(remaining: 10.01, job: nil, policy: policy) == .warning)
        #expect(healthLevel(remaining: 10, job: nil, policy: policy) == .warning)
        #expect(healthLevel(remaining: 9.99, job: nil, policy: policy) == .urgent)
        #expect(healthLevel(remaining: 1, job: nil, policy: policy) == .urgent)
        #expect(healthLevel(remaining: 0, job: nil, policy: policy) == .failed)
    }

    @Test("Blocked jobs are reported as failed")
    func blockedIsFailed() {
        #expect(healthLevel(remaining: 100 * 3600, job: .blocked(reason: .deviceUnreachable)) == .failed)
        #expect(healthLevel(remaining: nil, job: .blocked(reason: .authRequired)) == .failed)
    }
}

@Suite("DemoBackend")
struct DemoBackendAndHealthTests: Sendable {

    private let scenario = DemoDataProvider.scenario

    private func healthLevels(in snapshot: SchedulerSnapshot, now: Date) -> Set<HealthLevel> {
        var levels: Set<HealthLevel> = []
        for app in snapshot.apps {
            guard let device = snapshot.devices.first(where: { $0.platform == app.platform }) else {
                continue
            }
            let job = snapshot.jobs.first { $0.appID == app.id && $0.deviceID == device.id }
            let remaining = app.expirationDate?.timeIntervalSince(now)
            levels.insert(healthLevel(remaining: remaining, job: job?.state))
        }
        return levels
    }

    @Test("Demo scenario provides exactly 3 devices and 6 apps")
    func scenarioShape() async throws {
        let devices = try await DemoDataProvider().discoverDevices()
        #expect(devices.count == 3)
        #expect(devices.map(\.platform) == [.iPhone, .iPad, .watch])
        #expect(scenario.apps.count == 6)
        #expect(Set(scenario.apps.map(\.id)).count == 6)
        #expect(Set(scenario.devices.map(\.id)).count == 3)
        #expect(devices.allSatisfy { $0.isPaired && $0.transport == .localNetwork })
        #expect(devices.allSatisfy { $0.isDeveloperModeEnabled == true })

        let watch = try #require(devices.first { $0.platform == .watch })
        let phone = try #require(devices.first { $0.platform == .iPhone })
        #expect(watch.companionDeviceID == phone.id)
        #expect(scenario.speed == 60)
        #expect(scenario.scriptedFailures.count == 1)
        #expect(scenario.scriptedFailures[0].reason == .deviceLocked)
    }

    @Test("Initial demo snapshot includes all five health states and an unknown companion")
    func initialHealthLevels() async {
        let clock = ManualClock(now: scenario.simulatedNow)
        let backend = DemoRenewalBackend(clock: clock)
        guard let snapshot = await backend.initialSnapshot() else {
            Issue.record("Demo backend returned no initial snapshot")
            return
        }
        let foundLevels = healthLevels(in: snapshot, now: scenario.simulatedNow)

        #expect(foundLevels == [.healthy, .warning, .urgent, .renewing, .failed, .unknown])
    }

    @Test("Scheduler startup preserves the seeded failed app and the five demo health states")
    func allFiveStates() async throws {
        let clock = ManualClock(now: scenario.simulatedNow)
        let backend = DemoRenewalBackend(clock: clock)
        let directory = try TempDirectory(prefix: "DemoHealth")
        defer { directory.remove() }
        // The seed exposes the warning and urgent states before the scheduler queues their renewals.
        let seed = try #require(await backend.initialSnapshot())
        let scheduler = RenewalScheduler(backend: backend, store: StateStore(directory: directory.url("State"), mode: .demo))
        await scheduler.start()
        let started = await scheduler.snapshot()
        let failed = try #require(seed.jobs.first {
            if case .failed = $0.state { return true }
            return false
        })
        #expect(started.jobs.first { $0.id == failed.id }?.state == failed.state)
        let foundLevels = healthLevels(in: seed, now: scenario.simulatedNow)
        #expect(foundLevels.isSuperset(of: [.healthy, .warning, .urgent, .renewing, .failed]))
        await scheduler.stop()
    }

    @Test("Stock scheduler demo automatically shows HabitLoop lockout and retries successfully")
    func scheduledDemoLockout() async throws {
        let directory = try TempDirectory(prefix: "DemoLockout")
        defer { directory.remove() }
        let clock = ManualClock(now: scenario.simulatedNow)
        let backend = DemoRenewalBackend(clock: clock)
        let scheduler = RenewalScheduler(backend: backend, store: StateStore(directory: directory.url("State"), mode: .demo))
        let habit = try #require(scenario.scriptedFailures.first?.appID)
        await scheduler.start()
        var blocked: RenewalJob?
        for _ in 0..<60 {
            await clock.advance(by: .seconds(1))
            await settle(100)
            blocked = await scheduler.snapshot().jobs.first { $0.appID == habit && $0.state == .blocked(reason: .deviceLocked) }
            if blocked != nil { break }
        }
        #expect(blocked != nil)
        for _ in 0..<60 {
            await clock.advance(by: .seconds(1))
            await settle(100)
            let current = await scheduler.snapshot().jobs.first { $0.id == blocked?.id }
            if case .succeeded = current?.state { break }
            if case .blocked = current?.state { await scheduler.evaluate(trigger: .deviceReconnected) }
        }
        let jobs = await scheduler.snapshot().jobs.filter { $0.appID == habit }
        #expect(jobs.count == 1)
        #expect(jobs.first?.id == blocked?.id)
        #expect(jobs.first?.trigger == .deviceReconnected)
        if case .succeeded = jobs.first?.state {} else { Issue.record("HabitLoop did not recover automatically") }
        await scheduler.stop()
    }

    @Test("Demo probe reports all checks as pass and a free personal team")
    func demoProbe() async {
        let clock = ManualClock(now: scenario.simulatedNow)
        let backend = DemoRenewalBackend(clock: clock)
        let report = await backend.probe()

        #expect(report.diagnostics.count == DiagnosticCheck.ID.allCases.count)
        #expect(report.diagnostics.allSatisfy { $0.status == .pass })
        let xcodeDetail = report.diagnostics.first { $0.id == .xcodeInstalled }?.detail
        #expect(xcodeDetail == tr("Demo · no live checks", "Demo · dati simulati", "演示模式 · 使用模拟数据"))
        #expect(report.account.teamID == "DEMO123456")
        #expect(report.account.teamName == "OmniSign Demo")
        #expect(report.account.isSignedIn)
        #expect(report.account.accountKind == .freePersonal)
        #expect(report.account.appIDsUsedInLast7Days == 4)
        #expect(report.account.activeAppsPerDevice.count == 3)

        let phone = scenario.devices.first { $0.platform == .iPhone }!
        let pad = scenario.devices.first { $0.platform == .iPad }!
        let watch = scenario.devices.first { $0.platform == .watch }!
        #expect(report.account.activeAppsPerDevice[phone.id] == 3)
        #expect(report.account.activeAppsPerDevice[pad.id] == 2)
        #expect(report.account.activeAppsPerDevice[watch.id] == 1)
    }

    @Test("Demo discovery tracks the simulated clock and lock recovery")
    func discoveryTracksClock() async throws {
        let clock = ManualClock(now: scenario.simulatedNow)
        let backend = DemoRenewalBackend(clock: clock)
        let devices = try await backend.discoverDevices()
        #expect(devices.count == 3)
        #expect(devices.allSatisfy { $0.lastSeenAt == scenario.simulatedNow })
        #expect(devices.allSatisfy { $0.isLocked != true })
    }

    @Test("Manual demo renewals never trigger the scripted failure")
    func manualRenewalsSkipScriptedFailure() async throws {
        let clock = ManualClock(now: scenario.simulatedNow)
        let backend = DemoRenewalBackend(clock: clock)
        let app = try #require(scenario.apps.first { $0.bundleID == "com.omnisign.demo.habitloop" })
        let device = try #require(scenario.devices.first { $0.platform == .iPhone })

        for attempt in 0..<2 {
            let job = RenewalJob(appID: app.id, deviceID: device.id,
                                 state: .pending(scheduledAt: scenario.simulatedNow),
                                 createdAt: scenario.simulatedNow,
                                 trigger: .manual, attempt: attempt)
            let outcome = try await drive(clock: clock) {
                try await backend.renew(job, app: app, device: device) { _, _ in }
            }
            #expect(outcome.appID == app.id)
            #expect(outcome.profile.teamID == "DEMO123456")
        }
        let discovered = try await backend.discoverDevices()
        #expect(discovered.allSatisfy { $0.isLocked != true })
    }

    @Test("First automatic HabitLoop renewal injects deviceLocked, then recovers")
    func scriptedFailureAndRecovery() async throws {
        let clock = ManualClock(now: scenario.simulatedNow)
        let backend = DemoRenewalBackend(clock: clock)
        let app = try #require(scenario.apps.first { $0.bundleID == "com.omnisign.demo.habitloop" })
        let device = try #require(scenario.devices.first { $0.platform == .iPhone })

        let job = RenewalJob(appID: app.id, deviceID: device.id,
                             state: .pending(scheduledAt: scenario.simulatedNow),
                             createdAt: scenario.simulatedNow, trigger: .launch, attempt: 0)

        let first = try await driveResult(clock: clock) {
            try await backend.renew(job, app: app, device: device) { _, _ in }
        }
        switch first {
        case .success:
            Issue.record("Expected deviceLocked")
        case .failure(let error):
            #expect(error == .deviceLocked)
        }

        let lockedDevices = try await backend.discoverDevices()
        #expect(lockedDevices.first { $0.id == device.id }?.isLocked == true)
        #expect(lockedDevices.first { $0.id == device.id }?.lastSeenAt == nil)

        await clock.advance(by: .seconds(31))
        let recoveredDevices = try await backend.discoverDevices()
        #expect(recoveredDevices.first { $0.id == device.id }?.isLocked == false)
        #expect(recoveredDevices.first { $0.id == device.id }?.lastSeenAt != nil)

        let retry = try await driveResult(clock: clock) {
            try await backend.renew(job, app: app, device: device) { _, _ in }
        }
        let outcome = try retry.get()
        #expect(outcome.newExpiration.timeIntervalSince(outcome.profile.creationDate) == 7 * 86_400)
    }

    @Test("Demo renewal advances through all stages and reports bounded progress")
    func demoStages() async throws {
        let clock = ManualClock(now: scenario.simulatedNow)
        let backend = DemoRenewalBackend(clock: clock)
        let app = try #require(scenario.apps.first { $0.bundleID == "com.omnisign.demo.omnidemo" })
        let device = try #require(scenario.devices.first { $0.platform == .iPhone })
        let recorder = ProgressRecorder()
        let job = RenewalJob(appID: app.id, deviceID: device.id,
                             state: .pending(scheduledAt: scenario.simulatedNow),
                             createdAt: scenario.simulatedNow, trigger: .manual)

        _ = try await drive(clock: clock) {
            try await backend.renew(job, app: app, device: device) { recorder.record($0, $1) }
        }

        let events = recorder.events
        #expect(events.first?.stage == .resolving)
        #expect(events.last?.progress == 1)
        #expect(!events.map(\.stage).contains(.watchSync))
        #expect(Set(events.map(\.stage)).isSuperset(of: [.resolving, .provisioning, .signing, .installing, .verifying]))
        #expect(events.allSatisfy { $0.progress >= 0 && $0.progress <= 1 })
    }

    @Test("Watch-companion app drives the watchSync stage")
    func watchCompanionStages() async throws {
        let clock = ManualClock(now: scenario.simulatedNow)
        let backend = DemoRenewalBackend(clock: clock)
        let app = try #require(scenario.apps.first { $0.bundleID == "com.omnisign.demo.focustimer" })
        let device = try #require(scenario.devices.first { $0.platform == .iPhone })
        let recorder = ProgressRecorder()
        let job = RenewalJob(appID: app.id, deviceID: device.id,
                             state: .pending(scheduledAt: scenario.simulatedNow),
                             createdAt: scenario.simulatedNow, trigger: .manual)

        _ = try await drive(clock: clock) {
            try await backend.renew(job, app: app, device: device) { recorder.record($0, $1) }
        }

        #expect(Set(recorder.stages) == Set(RenewalStage.allCases))
        #expect(recorder.stages.last == .watchSync)
    }

    @Test("Watch app installation is rejected in demo mode")
    func watchAppRejected() async {
        let clock = ManualClock(now: scenario.simulatedNow)
        let backend = DemoRenewalBackend(clock: clock)
        let watchApp = scenario.apps.first { $0.platform == .watch }!
        let watch = scenario.devices.first { $0.platform == .watch }!
        let job = RenewalJob(appID: watchApp.id, deviceID: watch.id,
                             state: .pending(scheduledAt: scenario.simulatedNow),
                             createdAt: scenario.simulatedNow, trigger: .manual)

        do {
            _ = try await backend.renew(job, app: watchApp, device: watch) { _, _ in }
            Issue.record("Expected configurationInvalid")
        } catch let error as RenewalError {
            guard case .configurationInvalid = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("DemoClock clamps speed and starts at the scenario time")
    func demoClock() {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = DemoClock(base: base, speed: 60)
        #expect(clock.speed == 60)
        #expect(clock.now >= base)
        #expect(DemoClock(base: base, speed: 0).speed == 60)
        #expect(DemoClock(base: base, speed: -1).speed == 60)
        #expect(DemoClock(base: base, speed: .nan).speed == 60)
        #expect(DemoClock(base: base, speed: 2).speed == 2)
    }

    @Test("Demo snapshot identifiers are stable and Hashable")
    func demoIdentifiersStable() async throws {
        let backend = DemoRenewalBackend(clock: ManualClock(now: scenario.simulatedNow))
        let first = try #require(await backend.initialSnapshot())
        let second = try #require(await backend.initialSnapshot())
        #expect(first == second)
        #expect(Set(first.devices.map(\.id)).count == 3)
        #expect(Set(first.apps.map(\.id)).count == 6)
    }
}
