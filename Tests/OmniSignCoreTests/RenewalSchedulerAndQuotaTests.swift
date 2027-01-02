import Foundation
import Testing
@testable import OmniSignCore

@Suite("RenewalScheduler")
struct RenewalSchedulerTests: Sendable {

    private func failedState(_ scheduler: RenewalScheduler) async -> (attempt: Int, next: Date?)? {
        let snapshot = await scheduler.snapshot()
        for job in snapshot.jobs {
            if case .failed(let attempt, _, let next) = job.state { return (attempt, next) }
        }
        return nil
    }

    private func jobState(_ scheduler: RenewalScheduler, appID: UUID? = nil) async -> RenewalJobState? {
        let snapshot = await scheduler.snapshot()
        return snapshot.jobs.first { appID == nil || $0.appID == appID }?.state
    }

    private func hasSucceeded(_ scheduler: RenewalScheduler) async -> Bool {
        let snapshot = await scheduler.snapshot()
        return snapshot.jobs.contains { job in
            if case .succeeded = job.state { return true }
            return false
        }
    }

    @Test("Repeated evaluation within the same threshold is idempotent")
    func schedulerIsIdempotentWithinSameThreshold() async throws {
        let fixture = try await makeSchedulerFixture(expirationOffset: 3600)
        let gate = Gate()
        await fixture.backend.setGate(gate)
        await fixture.scheduler.start()

        #expect(await eventually { await fixture.backend.renewCallCount == 1 })
        let initial = await fixture.scheduler.snapshot()
        #expect(initial.jobs.count == 1)

        for _ in 0..<3 { await fixture.scheduler.evaluate(trigger: .timer) }
        let repeated = await fixture.scheduler.snapshot()
        #expect(repeated.jobs.count == 1)
        #expect(await fixture.backend.renewCallCount == 1)

        await gate.open()
        #expect(await eventually { await self.hasSucceeded(fixture.scheduler) })
        await finishScheduler(fixture)
    }

    @Test("Threshold crossing enqueues exactly one job and one notice")
    func thresholdCrossing() async throws {
        // 49h remains: just above the 48h threshold at launch.
        let fixture = try await makeSchedulerFixture(expirationOffset: 49 * 3600)
        let gate = Gate()
        await fixture.backend.setGate(gate)
        await fixture.scheduler.start()

        var snapshot = await fixture.scheduler.snapshot()
        #expect(snapshot.jobs.isEmpty)

        await fixture.clock.advance(by: .seconds(2 * 3600))
        await fixture.scheduler.evaluate(trigger: .timer)

        #expect(await eventually { await self.jobState(fixture.scheduler) != nil })
        snapshot = await fixture.scheduler.snapshot()
        let job = try #require(snapshot.jobs.first)
        #expect(job.trigger == .thresholdCrossed)
        let notices = snapshot.notices.filter { $0.dedupeKey == "threshold-\(fixture.app.id)" }
        #expect(notices.count == 1)
        #expect(notices.first?.kind == .warning)

        // A second evaluation must not create a duplicate job or notice.
        await fixture.scheduler.evaluate(trigger: .timer)
        snapshot = await fixture.scheduler.snapshot()
        #expect(snapshot.jobs.count == 1)
        #expect(snapshot.notices.filter { $0.dedupeKey == "threshold-\(fixture.app.id)" }.count == 1)

        await gate.open()
        #expect(await eventually { await self.hasSucceeded(fixture.scheduler) })
        await finishScheduler(fixture)
    }

    @Test("Expired app is enqueued at launch with a warning")
    func expiredAppAtLaunch() async throws {
        let fixture = try await makeSchedulerFixture(expirationOffset: -3600)
        let gate = Gate()
        await fixture.backend.setGate(gate)
        await fixture.scheduler.start()

        #expect(await eventually { await self.jobState(fixture.scheduler) != nil })
        let snapshot = await fixture.scheduler.snapshot()
        #expect(snapshot.jobs.count == 1)
        #expect(snapshot.notices.contains { $0.dedupeKey == "threshold-\(fixture.app.id)" })

        await gate.open()
        #expect(await eventually { await self.hasSucceeded(fixture.scheduler) })
        await finishScheduler(fixture)
    }

    @Test("Exponential backoff follows 1m → 32m and stops at maxAttempts")
    func backoffSequenceMatchesPolicyAndIsJittered() async throws {
        let policy = RenewalPolicy(maxAttempts: 7,
                                   retryDelays: [60, 120, 240, 480, 960, 1920],
                                   jitterFraction: 0.15)
        let fixture = try await makeSchedulerFixture(expirationOffset: 7 * 86_400,
                                                    policy: policy, jitter: { 0 })
        await fixture.backend.setFailure(.provisioningFailed("boom"))
        await fixture.scheduler.start()
        await fixture.scheduler.renewAll()

        let expectedDelays = [60.0, 120, 240, 480, 960, 1920]
        for (index, expected) in expectedDelays.enumerated() {
            let attempt = index + 1
            #expect(await eventually { await self.failedState(fixture.scheduler)?.attempt == attempt },
                    "job never reached attempt \(attempt)")
            let state = await self.failedState(fixture.scheduler)
            let next = try #require(state?.next, "attempt \(attempt) has no nextRetryAt")
            let now = await fixture.clock.now
            let delay = next.timeIntervalSince(now)
            #expect(abs(delay - expected) < 0.01,
                    "attempt \(attempt) delay \(delay) != \(expected)")

            await fixture.clock.advance(by: .seconds(delay))
            if attempt == expectedDelays.count {
                #expect(await eventually { await self.failedState(fixture.scheduler)?.attempt == attempt + 1 })
            }
        }

        let final = await self.failedState(fixture.scheduler)
        #expect(final?.attempt == 7)
        #expect(final?.next == nil)
        #expect(await fixture.backend.renewCallCount == 7)
        await finishScheduler(fixture)
    }

    @Test("Jitter stays inside the configured bounds",
          arguments: [(1.0, 69.0), (-1.0, 51.0), (0.5, 64.5)])
    func backoffJitterBounds(jitter: Double, expectedDelay: Double) async throws {
        let policy = RenewalPolicy(maxAttempts: 2, retryDelays: [60], jitterFraction: 0.15)
        let fixture = try await makeSchedulerFixture(expirationOffset: 7 * 86_400,
                                                    policy: policy, jitter: { jitter })
        await fixture.backend.setFailure(.provisioningFailed("boom"))
        await fixture.scheduler.start()
        await fixture.scheduler.renewAll()

        #expect(await eventually { await self.failedState(fixture.scheduler)?.attempt == 1 })
        let failure = await self.failedState(fixture.scheduler)
        let next = try #require(failure?.next)
        let delay = next.timeIntervalSince(await fixture.clock.now)
        #expect(abs(delay - expectedDelay) < 0.01)
        await finishScheduler(fixture)
    }

    @Test("maxRetryDelay caps an oversized retry delay")
    func backoffMaxDelayCap() async throws {
        let policy = RenewalPolicy(maxAttempts: 2, retryDelays: [10_000],
                                   maxRetryDelay: 3600, jitterFraction: 0.15)
        let fixture = try await makeSchedulerFixture(expirationOffset: 7 * 86_400,
                                                    policy: policy, jitter: { 0 })
        await fixture.backend.setFailure(.provisioningFailed("boom"))
        await fixture.scheduler.start()
        await fixture.scheduler.renewAll()

        #expect(await eventually { await self.failedState(fixture.scheduler)?.attempt == 1 })
        let failure = await self.failedState(fixture.scheduler)
        let next = try #require(failure?.next)
        #expect(abs(next.timeIntervalSince(await fixture.clock.now) - 3600) < 0.01)
        await finishScheduler(fixture)
    }

    @Test("Unknown errors get only one automatic retry")
    func unknownErrorRetryCeiling() async throws {
        let policy = RenewalPolicy(maxAttempts: 6, retryDelays: [60, 120], jitterFraction: 0)
        let fixture = try await makeSchedulerFixture(expirationOffset: 7 * 86_400,
                                                    policy: policy, jitter: { 0 })
        await fixture.backend.setFailure(.unknown(message: "mystery", exitCode: 1))
        await fixture.scheduler.start()
        await fixture.scheduler.renewAll()

        #expect(await eventually { await self.failedState(fixture.scheduler)?.attempt == 1 })
        let failureState = await self.failedState(fixture.scheduler)
        let first = try #require(failureState?.next)
        await fixture.clock.advance(by: .seconds(first.timeIntervalSince(await fixture.clock.now)))
        #expect(await eventually { await self.failedState(fixture.scheduler)?.attempt == 2 })
        let second = await self.failedState(fixture.scheduler)
        #expect(second?.next == nil)
        await finishScheduler(fixture)
    }

    @Test("A blocked job resumes after its device reconnects")
    func blockedJobRetriesOnDeviceReconnect() async throws {
        let fixture = try await makeSchedulerFixture(expirationOffset: 3600)
        await fixture.backend.setFailure(.deviceLocked)
        await fixture.scheduler.start()

        #expect(await eventually {
            guard case .blocked(.deviceLocked) = await self.jobState(fixture.scheduler) else {
                return false
            }
            return true
        })

        // Device goes offline: no recovery yet.
        await fixture.backend.setOffline(true)
        await fixture.scheduler.evaluate(trigger: .deviceReconnected)
        #expect(await fixture.backend.renewCallCount == 1)

        // Device reconnects: the blocked job becomes pending and is relaunched.
        await fixture.backend.setFailure(nil)
        await fixture.backend.setOffline(false)
        await fixture.scheduler.evaluate(trigger: .deviceReconnected)

        #expect(await eventually { await self.hasSucceeded(fixture.scheduler) })
        #expect(await fixture.backend.renewCallCount == 2)
        #expect(await fixture.backend.renewTriggers.last == .deviceReconnected)
        let snapshot = await fixture.scheduler.snapshot()
        #expect(snapshot.jobs.count == 1)
        await finishScheduler(fixture)
    }

    @Test("Cancelling a running job never triggers a retry")
    func cancellation() async throws {
        let fixture = try await makeSchedulerFixture(expirationOffset: 3600)
        let gate = Gate()
        await fixture.backend.setGate(gate)
        await fixture.scheduler.start()
        #expect(await eventually { await fixture.backend.renewCallCount == 1 })

        let snapshotBeforeCancel = await fixture.scheduler.snapshot()
        let job = try #require(snapshotBeforeCancel.jobs.first)
        await fixture.scheduler.cancel(jobID: job.id)
        let cancelled = await self.jobState(fixture.scheduler, appID: job.appID)
        #expect(cancelled == .cancelled)
        await gate.open()
        await settle(500)

        #expect(await self.jobState(fixture.scheduler, appID: job.appID) == .cancelled)
        #expect(await fixture.backend.cancelCallCount == 1)
        #expect(await fixture.backend.renewCallCount == 1)
        await finishScheduler(fixture)
    }

    @Test("An explicit unlock resumes the same job without a device disconnect")
    func lockRecoveryWhileConnected() async throws {
        let fixture = try await makeSchedulerFixture(expirationOffset: 3600)
        await fixture.backend.setFailure(.deviceLocked)
        await fixture.scheduler.start()
        #expect(await eventually { await self.jobState(fixture.scheduler) == .blocked(reason: .deviceLocked) })
        var device = fixture.device
        device.isLocked = true
        await fixture.backend.setDevices([device])
        await fixture.scheduler.evaluate(trigger: .timer)
        #expect(await fixture.backend.renewCallCount == 1)
        #expect(await fixture.scheduler.snapshot().devices.first?.lastSeenAt == fixture.device.lastSeenAt)
        device.isLocked = false
        await fixture.backend.setDevices([device])
        await fixture.backend.setFailure(nil)
        await fixture.scheduler.evaluate(trigger: .timer)
        #expect(await eventually { await self.hasSucceeded(fixture.scheduler) })
        #expect(await fixture.backend.renewCallCount == 2)
        #expect(await fixture.scheduler.snapshot().jobs.count == 1)
        await finishScheduler(fixture)
    }

    @Test("A connected device reporting no lock status retries after a cooldown")
    func unknownLockRecovery() async throws {
        let fixture = try await makeSchedulerFixture(expirationOffset: 3600)
        await fixture.backend.setFailure(.deviceLocked)
        await fixture.scheduler.start()
        #expect(await eventually { await self.jobState(fixture.scheduler) == .blocked(reason: .deviceLocked) })
        await fixture.backend.setFailure(nil)
        await fixture.scheduler.evaluate(trigger: .timer)
        #expect(await fixture.backend.renewCallCount == 1)
        await fixture.clock.advance(by: .seconds(60))
        await fixture.scheduler.evaluate(trigger: .timer)
        #expect(await eventually { await self.hasSucceeded(fixture.scheduler) })
        #expect(await fixture.backend.renewCallCount == 2)
        await finishScheduler(fixture)
    }

    @Test("New paired devices are not implicitly enrolled using an older device expiry")
    func newDeviceWithExistingExpirations() async throws {
        let fixture = try await makeSchedulerFixture(expirationOffset: 3600)
        await fixture.scheduler.start()
        #expect(await eventually { await self.hasSucceeded(fixture.scheduler) })
        let snapshot = await fixture.scheduler.snapshot()
        #expect(snapshot.apps.first?.deviceExpirations?[fixture.device.id] != nil)
        let second = makeDevice(udid: "second-device")
        await fixture.backend.setDevices([fixture.device, second])
        await fixture.clock.advance(by: .seconds(6 * 86_400))
        await fixture.scheduler.evaluate(trigger: .timer)
        await fixture.scheduler.renewAll()
        await fixture.scheduler.renew(appID: fixture.app.id, deviceID: second.id)
        #expect(await fixture.scheduler.snapshot().jobs.allSatisfy { $0.deviceID == fixture.device.id })
        #expect(await fixture.scheduler.snapshot().apps.first?.deviceExpirations?[second.id] == nil)
        await finishScheduler(fixture)
    }

    @Test("Manual retry supersedes the blocked job instead of leaving a second active entry")
    func manualRetrySupersedesBlockedJob() async throws {
        let fixture = try await makeSchedulerFixture(expirationOffset: 3600)
        await fixture.backend.setFailure(.authRequired)
        await fixture.scheduler.start()
        #expect(await eventually { await self.jobState(fixture.scheduler) == .blocked(reason: .authRequired) })
        await fixture.backend.setFailure(nil)
        await fixture.scheduler.renew(appID: fixture.app.id, deviceID: fixture.device.id)
        #expect(await eventually { await self.hasSucceeded(fixture.scheduler) })
        let jobs = await fixture.scheduler.snapshot().jobs
        #expect(jobs.count == 2)
        #expect(jobs.last?.state == .cancelled)
        await finishScheduler(fixture)
    }

    @Test("Stopping cancels in-flight work, finishes event streams, and releases the instance lock")
    func stopReleasesInstanceLock() async throws {
        let fixture = try await makeSchedulerFixture(expirationOffset: 3600)
        await fixture.backend.setGate(Gate())
        await fixture.scheduler.start()
        #expect(await eventually { await fixture.backend.renewCallCount == 1 })
        let stream = await fixture.scheduler.events
        await fixture.scheduler.stop()
        var iterator = stream.makeAsyncIterator()
        while await iterator.next() != nil {}
        #expect(await fixture.backend.cancelCallCount == 1)
        let lock = SingleInstanceLock(url: fixture.store.directory.appendingPathComponent(".lock"))
        #expect(try await lock.acquire())
        await lock.release()
        let saved = try await fixture.store.loadSnapshot()
        if case .pending = saved.jobs.first?.state {} else { Issue.record("Interrupted job was not saved as pending") }
        await finishScheduler(fixture)
    }

    @Test("A device absent for 30 days loses its blocked jobs and pinned expiration")
    func staleDeviceRetires() async throws {
        let fixture = try await makeSchedulerFixture()
        await fixture.scheduler.start()
        var app = fixture.app
        app.deviceExpirations = [fixture.device.id: .distantFuture]
        await fixture.scheduler.replaceApps([app])
        await fixture.backend.setDevices([])
        await fixture.scheduler.evaluate(trigger: .wake)
        await fixture.scheduler.renew(appID: fixture.app.id, deviceID: fixture.device.id)
        let offline = await fixture.scheduler.snapshot()
        #expect(offline.devices.count == 1)
        #expect(offline.devices.first?.lastSeenAt == nil)
        #expect(offline.jobs.first?.state == .blocked(reason: .deviceUnreachable))
        let now = await fixture.clock.now
        await fixture.clock.setNow(now.addingTimeInterval(30 * 86_400))
        await fixture.scheduler.evaluate(trigger: .wake)
        let retired = await fixture.scheduler.snapshot()
        #expect(retired.devices.isEmpty)
        #expect(retired.jobs.isEmpty)
        #expect(retired.apps.first?.deviceExpirations?.isEmpty == true)
        #expect(try await fixture.store.loadSnapshot().devices.isEmpty)
        await finishScheduler(fixture)
    }

    @Test("Manual renewAll skips watch apps")
    func manualRenewAllSkipsWatchApps() async throws {
        let fixture = try await makeSchedulerFixture(expirationOffset: 7 * 86_400)
        let watchApp = makeApp(bundleID: "com.orbitnomad.HabitLoop.watch", displayName: "Watch",
                               platform: .watch)
        await fixture.scheduler.replaceApps([fixture.app, watchApp])
        let gate = Gate()
        await fixture.backend.setGate(gate)
        await fixture.scheduler.start()
        await fixture.scheduler.renewAll()

        #expect(await eventually { await fixture.backend.renewCallCount == 1 })
        let snapshot = await fixture.scheduler.snapshot()
        #expect(snapshot.jobs.count == 1)
        #expect(snapshot.jobs.allSatisfy { $0.appID == fixture.app.id })
        await gate.open()
        #expect(await eventually { await self.hasSucceeded(fixture.scheduler) })
        await finishScheduler(fixture)
    }

    @Test("Clock jumps larger than 10 minutes raise a warning notice")
    func clockShiftNotice() async throws {
        let fixture = try await makeSchedulerFixture(expirationOffset: 7 * 86_400)
        await fixture.scheduler.start()
        await fixture.scheduler.evaluate(trigger: .timer)

        let now = await fixture.clock.now
        await fixture.clock.setNow(now.addingTimeInterval(3600))
        await fixture.scheduler.evaluate(trigger: .timer)

        let snapshot = await fixture.scheduler.snapshot()
        #expect(snapshot.notices.contains { $0.dedupeKey == "clock-shift" })
        await finishScheduler(fixture)
    }

    @Test("Policy updates reschedule or clear retries")
    func updatePolicy() async throws {
        let policy = RenewalPolicy(maxAttempts: 6, retryDelays: [60, 120], jitterFraction: 0)
        let fixture = try await makeSchedulerFixture(expirationOffset: 7 * 86_400,
                                                    policy: policy, jitter: { 0 })
        await fixture.backend.setFailure(.provisioningFailed("boom"))
        await fixture.scheduler.start()
        await fixture.scheduler.renewAll()
        #expect(await eventually { await self.failedState(fixture.scheduler)?.attempt == 1 })

        let beforeFailure = await self.failedState(fixture.scheduler)
        let before = try #require(beforeFailure?.next)
        var updated = policy
        updated.retryDelays = [300]
        await fixture.scheduler.updatePolicy(updated)
        let afterFailure = await self.failedState(fixture.scheduler)
        let after = try #require(afterFailure?.next)
        let delay = after.timeIntervalSince(await fixture.clock.now)
        #expect(abs(delay - 300) < 0.01)
        #expect(before != after)
        await finishScheduler(fixture)
    }
}

@Suite("QuotaTracker")
struct QuotaTrackerTests {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("7-day sliding window drops entries older than 7 days")
    func quotaWindowDropsEntriesOlderThanSevenDays() async {
        let ledger = QuotaTracker.Ledger(appIDCreations: [
            "old.8d": now.addingTimeInterval(-8 * 86_400),
            "boundary.7d": now.addingTimeInterval(-7 * 86_400),
            "recent.6d": now.addingTimeInterval(-6 * 86_400),
            "recent.now": now,
        ])
        let tracker = QuotaTracker(ledger: ledger)
        let snapshot = await tracker.snapshot(now: now)

        #expect(snapshot.appIDCreations["old.8d"] == nil)
        #expect(snapshot.appIDCreations["boundary.7d"] == nil)
        #expect(snapshot.appIDCreations["recent.6d"] != nil)
        #expect(snapshot.appIDCreations["recent.now"] != nil)
        #expect(snapshot.appIDCreations.count == 2)
    }

    @Test("Recording an app ID refreshes an expired entry")
    func recordAppIDRefreshesEntry() async {
        let tracker = QuotaTracker(ledger: .init(appIDCreations: [
            "com.orbitnomad.HabitLoop": now.addingTimeInterval(-8 * 86_400),
        ]))
        await tracker.recordAppID("com.orbitnomad.HabitLoop", at: now)
        let snapshot = await tracker.snapshot(now: now)
        #expect(snapshot.appIDCreations["com.orbitnomad.HabitLoop"] == now)
    }

    @Test("Ten recent App IDs block a new bundle but not an existing one")
    func preflightTenAppIDLimit() async throws {
        var creations: [String: Date] = [:]
        for index in 0..<10 {
            creations["com.example.app\(index)"] = now.addingTimeInterval(-Double(index) * 3600)
        }
        let device = UUID()
        let tracker = QuotaTracker(ledger: .init(appIDCreations: creations,
                                                 installedBundleIDs: [device: ["com.existing"]]))

        do {
            try await tracker.preflight(bundleID: "com.new", deviceID: device, isNewAppID: true, now: now)
            Issue.record("Expected quotaExceeded")
        } catch let error as RenewalError {
            #expect(error == .quotaExceeded)
        }

        // Existing bundle ID in the window is always allowed.
        try await tracker.preflight(bundleID: "com.example.app3", deviceID: device,
                                    isNewAppID: true, now: now)
        // Renewing an installed app is not a new App ID.
        try await tracker.preflight(bundleID: "com.existing", deviceID: device,
                                    isNewAppID: false, now: now)
    }

    @Test("Expired App ID records do not count toward the quota")
    func expiredAppIDsDoNotCount() async throws {
        var creations: [String: Date] = [:]
        for index in 0..<10 {
            creations["com.old.app\(index)"] = now.addingTimeInterval(-8 * 86_400)
        }
        let tracker = QuotaTracker(ledger: .init(appIDCreations: creations))
        try await tracker.preflight(bundleID: "com.new", deviceID: UUID(), isNewAppID: true, now: now)
    }

    @Test("Paid accounts bypass the free quota preflight")
    func paidAccountBypassesQuota() async throws {
        let creations = Dictionary(uniqueKeysWithValues: (0..<20).map {
            ("com.example.app\($0)", now.addingTimeInterval(-3600))
        })
        let device = UUID()
        let tracker = QuotaTracker(ledger: .init(appIDCreations: creations,
                                                 installedBundleIDs: [device: ["a", "b", "c"]]))
        try await tracker.preflight(bundleID: "com.new", deviceID: device, isNewAppID: true,
                                    accountKind: .paidDeveloper, now: now)
    }

    @Test("Three installed apps block a fourth on the same device only")
    func preflightThreeAppLimit() async throws {
        let device = UUID()
        let other = UUID()
        let tracker = QuotaTracker(ledger: .init(installedBundleIDs: [
            device: ["a", "b", "c"], other: ["x"],
        ]))

        do {
            try await tracker.preflight(bundleID: "d", deviceID: device, isNewAppID: false, now: now)
            Issue.record("Expected appLimitReached")
        } catch let error as RenewalError {
            #expect(error == .appLimitReached)
        }

        // Replacing an already-installed app is allowed.
        try await tracker.preflight(bundleID: "b", deviceID: device, isNewAppID: false, now: now)
        // Another device is unaffected.
        try await tracker.preflight(bundleID: "y", deviceID: other, isNewAppID: false, now: now)
    }

    @Test("updateInstalledApps replaces the per-device set")
    func updateInstalledApps() async {
        let device = UUID()
        let tracker = QuotaTracker()
        await tracker.updateInstalledApps(["a", "b"], deviceID: device)
        var snapshot = await tracker.snapshot(now: now)
        #expect(snapshot.installedBundleIDs[device] == ["a", "b"])

        await tracker.updateInstalledApps(["c"], deviceID: device)
        snapshot = await tracker.snapshot(now: now)
        #expect(snapshot.installedBundleIDs[device] == ["c"])
    }
}

@Suite("StateStore")
struct StateStoreTests {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func sampleSnapshot() -> SchedulerSnapshot {
        let device = makeDevice()
        let app = makeApp(expirationDate: now.addingTimeInterval(3600))
        let job = RenewalJob(appID: app.id, deviceID: device.id,
                             state: .succeeded(expiration: now.addingTimeInterval(7 * 86_400)),
                             createdAt: now, trigger: .manual)
        let notice = Notice(kind: .info, title: "hello", actions: [.openWorkbench],
                            dedupeKey: "hello", createdAt: now)
        let diagnostic = DiagnosticCheck(id: .xcodeInstalled, title: "Xcode", detail: "ok",
                                         status: .pass, checkedAt: now)
        return SchedulerSnapshot(devices: [device], apps: [app], jobs: [job], notices: [notice],
                                 policy: RenewalPolicy(renewalThreshold: 3600, urgentThreshold: 1800),
                                 account: AppleAccountStatus(teamID: sampleTeamID, teamName: "Test",
                                                             isSignedIn: true, accountKind: .freePersonal),
                                 diagnostics: [diagnostic], isDemoMode: false,
                                 lastEvaluationAt: now, nextEvaluationAt: now.addingTimeInterval(900))
    }

    @Test("Snapshot round-trips through one private atomic JSON file")
    func snapshotRoundTrip() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let store = StateStore(directory: temp.url("State"), mode: .live)
        let snapshot = sampleSnapshot()

        try await store.saveSnapshot(snapshot)
        let loaded = try await store.loadSnapshot()

        #expect(loaded == snapshot)
        let directory = store.directory
        let state = directory.appendingPathComponent("state.json")
        #expect(try posixPermissions(at: state) & 0o777 == 0o600)
        #expect(try posixPermissions(at: directory) & 0o777 == 0o700)
        let entries = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(entries == ["state.json"])

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        try await store.saveSnapshot(snapshot)
        #expect(try posixPermissions(at: directory) & 0o777 == 0o700)
    }

    @Test("Only the newest 200 jobs are persisted")
    func jobsAreTruncated() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let store = StateStore(directory: temp.url("State"), mode: .live)
        let device = makeDevice()
        let app = makeApp()
        let jobs = (0..<205).map { index in
            RenewalJob(appID: app.id, deviceID: device.id, state: .cancelled,
                       createdAt: now.addingTimeInterval(Double(index)), trigger: .timer)
        }
        let snapshot = SchedulerSnapshot(devices: [device], apps: [app], jobs: jobs)

        try await store.saveSnapshot(snapshot)
        let loaded = try await store.loadSnapshot()
        #expect(loaded.jobs.count == 200)
        #expect(loaded.jobs.first?.createdAt == now.addingTimeInterval(204))
        #expect(loaded.jobs.last?.createdAt == now.addingTimeInterval(5))
    }

    @Test("Old live work survives the terminal history limit")
    func historyRetainsLiveWork() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let store = StateStore(directory: temp.url("State"))
        var snapshot = sampleSnapshot()
        let app = try #require(snapshot.apps.first)
        let device = try #require(snapshot.devices.first)
        let pending = RenewalJob(appID: app.id, deviceID: device.id, state: .pending(scheduledAt: now),
                                 createdAt: now.addingTimeInterval(-1), trigger: .timer)
        snapshot.jobs = (0..<205).map { index in
            RenewalJob(appID: UUID(), deviceID: device.id, state: .cancelled,
                       createdAt: now.addingTimeInterval(Double(index)), trigger: .timer)
        } + [pending]
        try await store.saveSnapshot(snapshot)
        let loaded = try await store.loadSnapshot()
        #expect(loaded.jobs.count == 201)
        #expect(loaded.jobs.contains(pending))
    }

    @Test("Corrupt state is backed up, reported, and recovered")
    func corruptStateRecovery() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let store = StateStore(directory: temp.url("State"), mode: .live)
        try await store.saveSnapshot(sampleSnapshot())
        let stateURL = store.directory.appendingPathComponent("state.json")
        try Data("{ definitely not json".utf8).write(to: stateURL)

        let recovered = try await store.loadSnapshot()
        #expect(recovered.devices.isEmpty)
        #expect(recovered.apps.isEmpty)
        #expect(recovered.notices.contains { $0.dedupeKey == "corrupt-state.json" })
        #expect(!FileManager.default.fileExists(atPath: stateURL.path))

        let backups = try FileManager.default.contentsOfDirectory(atPath: store.directory.path)
            .filter { $0.hasPrefix("state.json.corrupt-") }
        #expect(backups.count == 1)

        // The warning is surfaced once; the next load is clean.
        let clean = try await store.loadSnapshot()
        #expect(!clean.notices.contains { $0.dedupeKey == "corrupt-state.json" })
    }

    @Test("recoverCorruption: false leaves the damaged file in place")
    func corruptStateWithoutRecovery() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let store = StateStore(directory: temp.url("State"), mode: .live)
        try await store.saveSnapshot(sampleSnapshot())
        let stateURL = store.directory.appendingPathComponent("state.json")
        try Data("garbage".utf8).write(to: stateURL)

        let loaded = try await store.loadSnapshot(recoverCorruption: false)
        #expect(loaded.devices.isEmpty)
        #expect(loaded.notices.contains { $0.dedupeKey == "corrupt-state.json" })
        #expect(FileManager.default.fileExists(atPath: stateURL.path))
        let backups = try FileManager.default.contentsOfDirectory(atPath: store.directory.path)
            .filter { $0.hasPrefix("state.json.corrupt-") }
        #expect(backups.isEmpty)
    }

    @Test("Legacy policy and jobs migrate, then the snapshot is authoritative")
    func legacyMigration() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let store = StateStore(directory: temp.url("State"), mode: .live)
        let snapshot = sampleSnapshot()
        let settingsURL = store.directory.appendingPathComponent("settings.json")
        let jobsURL = store.directory.appendingPathComponent("jobs.json")
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(snapshot.policy).write(to: settingsURL)
        try encoder.encode(snapshot.jobs).write(to: jobsURL)
        let legacy = try await store.loadSnapshot()
        #expect(legacy.policy == snapshot.policy)
        #expect(legacy.jobs == snapshot.jobs)

        try await store.saveSnapshot(snapshot)
        try Data("not a policy".utf8).write(to: settingsURL)
        try Data("not a job log".utf8).write(to: jobsURL)

        let loaded = try await store.loadSnapshot()
        #expect(loaded == snapshot)
    }

    @Test("Live and Demo stores use isolated directories")
    func liveDemoIsolation() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let base = temp.url("OmniSign")
        let live = StateStore(directory: base, mode: .live)
        let demo = StateStore(directory: base, mode: .demo)
        #expect(live.directory.lastPathComponent == "OmniSign")
        #expect(demo.directory.lastPathComponent == "OmniSign-Demo")
        #expect(live.directory != demo.directory)

        let liveSnapshot = sampleSnapshot()
        try await live.saveSnapshot(liveSnapshot)
        let emptyDemo = try await demo.loadSnapshot()
        #expect(emptyDemo.devices.isEmpty)
        #expect(emptyDemo.isDemoMode)

        var demoSnapshot = sampleSnapshot()
        demoSnapshot.apps = []
        demoSnapshot.devices = []
        try await demo.saveSnapshot(demoSnapshot)
        let liveAgain = try await live.loadSnapshot()
        #expect(liveAgain.devices == liveSnapshot.devices)
        #expect(!liveAgain.isDemoMode)
        #expect(!liveAgain.apps.isEmpty)
    }

    @Test("Profile cache round-trips and is scoped by UUID")
    func profileCache() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let store = StateStore(directory: temp.url("State"), mode: .live)
        let profile = makeProfile()
        try await store.saveProfile(profile)
        let loaded = try await store.loadProfile(uuid: profile.uuid)
        #expect(loaded == profile)
        let missing = try await store.loadProfile(uuid: UUID())
        #expect(missing == nil)
    }

    @Test("buildDirectory creates a 0700 directory per app")
    func buildDirectory() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let store = StateStore(directory: temp.url("State"), mode: .live)
        let appID = UUID()
        let directory = try await store.buildDirectory(for: appID)
        #expect(directory.lastPathComponent == appID.uuidString)
        #expect(FileManager.default.fileExists(atPath: directory.path))
        #expect(try posixPermissions(at: directory) & 0o777 == 0o700)
    }

    @Test("Quota ledger round-trips")
    func quotaLedger() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let store = StateStore(directory: temp.url("State"), mode: .live)
        let device = UUID()
        let ledger = QuotaTracker.Ledger(appIDCreations: ["com.a": now],
                                         installedBundleIDs: [device: ["com.a", "com.b"]])
        try await store.saveQuota(ledger)
        let loaded = try await store.loadQuota()
        #expect(loaded.appIDCreations == ledger.appIDCreations)
        #expect(loaded.installedBundleIDs == ledger.installedBundleIDs)
    }

    @Test("Reservations count toward the 10-App-ID quota and release cleanly")
    func provisioningReservations() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let store = StateStore(directory: temp.url("State"), mode: .live)
        let device = UUID()
        let existing = Dictionary(uniqueKeysWithValues: (0..<9).map {
            ("com.example.app\($0)", now.addingTimeInterval(-3600))
        })
        try await store.saveQuota(.init(appIDCreations: existing))

        let firstJob = UUID()
        let secondJob = UUID()
        try await store.reserveProvisioning(jobID: firstJob, bundleID: "com.new.one", deviceID: device,
                                            installed: ["com.installed"], isNewAppID: true,
                                            accountKind: .freePersonal, now: now)
        let reopened = StateStore(directory: store.directory)
        do {
            try await reopened.reserveProvisioning(jobID: secondJob, bundleID: "com.new.two", deviceID: device,
                                                installed: ["com.installed"], isNewAppID: true,
                                                accountKind: .freePersonal, now: now)
            Issue.record("Expected quotaExceeded due to an outstanding reservation")
        } catch let error as RenewalError {
            #expect(error == .quotaExceeded)
        }

        try await reopened.releaseProvisioning(jobID: firstJob)
        try await reopened.reserveProvisioning(jobID: secondJob, bundleID: "com.new.two", deviceID: device,
                                            installed: ["com.installed"], isNewAppID: true,
                                            accountKind: .freePersonal, now: now)
    }

    @Test("recordProvisioning prunes old entries and adds the bundle")
    func recordProvisioning() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let store = StateStore(directory: temp.url("State"), mode: .live)
        try await store.saveQuota(.init(appIDCreations: [
            "com.old": now.addingTimeInterval(-8 * 86_400),
        ]))
        let orphan = UUID()
        let job = UUID()
        try await store.reserveProvisioning(jobID: orphan, bundleID: "com.orphan", deviceID: UUID(), installed: [],
                                            isNewAppID: true, accountKind: .freePersonal,
                                            now: now.addingTimeInterval(-7 * 86_400))
        try await store.reserveProvisioning(jobID: job, bundleID: "com.new", deviceID: UUID(), installed: [],
                                            isNewAppID: true, accountKind: .freePersonal, now: now)
        try await store.recordProvisioning(jobID: job, at: now)
        let ledger = try await store.loadQuota()
        #expect(ledger.appIDCreations["com.old"] == nil)
        #expect(ledger.appIDCreations["com.new"] == now)
        #expect(ledger.reservations?.isEmpty == true)
    }
}

@Suite("ManualClock")
struct ManualClockTests {

    @Test("advance moves wall and monotonic clocks and wakes sleepers")
    func advanceWakesSleepers() async throws {
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1000))
        let started = Flag()
        let task = Task {
            await started.set()
            try await clock.sleep(for: .seconds(10))
            return true
        }
        #expect(await eventually { await started.value })
        await settle(200)

        await clock.advance(by: .seconds(10))
        // If the sleeper registered after the first advance, its deadline is +10
        // from that moment; a second advance makes the test robust without sleeping.
        await clock.advance(by: .seconds(10))
        #expect(try await task.value)
        #expect(await clock.monotonicTime >= 10)
        #expect(await clock.now >= Date(timeIntervalSince1970: 1010))
    }

    @Test("Zero-duration sleep returns immediately")
    func zeroSleep() async throws {
        let clock = ManualClock()
        try await clock.sleep(for: .zero)
    }

    @Test("Cancelling a sleeper resumes it with CancellationError")
    func cancelSleep() async throws {
        let clock = ManualClock()
        let started = Flag()
        let task = Task {
            await started.set()
            try await clock.sleep(for: .seconds(100))
        }
        #expect(await eventually { await started.value })
        await settle(50)
        task.cancel()
        do {
            try await task.value
            Issue.record("Expected CancellationError")
        } catch is CancellationError {
            // Expected.
        }
    }

    @Test("setNow changes wall clock only")
    func setNow() async {
        let clock = ManualClock(now: Date(timeIntervalSince1970: 0))
        await clock.setNow(Date(timeIntervalSince1970: 5000))
        #expect(await clock.now == Date(timeIntervalSince1970: 5000))
        #expect(await clock.monotonicTime == 0)
    }

    @Test("advance ignores negative durations")
    func negativeAdvance() async {
        let clock = ManualClock(now: Date(timeIntervalSince1970: 100))
        await clock.advance(by: .seconds(-10))
        #expect(await clock.now == Date(timeIntervalSince1970: 100))
        #expect(await clock.monotonicTime == 0)
    }
}

@Suite("SingleInstanceLock")
struct SingleInstanceLockTests {

    @Test("Only one holder can acquire the lock; release allows takeover")
    func exclusiveLock() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let url = temp.url("State/.lock")
        let first = SingleInstanceLock(url: url)
        let second = SingleInstanceLock(url: url)

        #expect(try await first.acquire())
        #expect(try await first.acquire())
        #expect(try await second.acquire() == false)
        #expect(try posixPermissions(at: url) & 0o777 == 0o600)

        await first.release()
        #expect(try await second.acquire())
        await second.release()
    }
}
