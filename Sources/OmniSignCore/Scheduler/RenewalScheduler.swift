import Foundation

public actor RenewalScheduler {
    private let backend: any RenewalBackend
    private let store: StateStore
    private let clock: any ClockProtocol
    private let lock: SingleInstanceLock
    private let jitter: @Sendable () -> Double
    private var value: SchedulerSnapshot
    private var streams: [UUID: AsyncStream<SchedulerEvent>.Continuation] = [:]
    private var running: [UUID: Task<Void, Never>] = [:]
    private var retries: [UUID: Task<Void, Never>] = [:]
    private var timer: Task<Void, Never>?
    private var monitor: Task<Void, Never>?
    private var lastMonotonic: TimeInterval?
    private var online: Set<UUID> = []
    private var lockRetryAfter: [UUID: Date] = [:]
    private var evaluating = false
    private var deviceRefresh: Task<Void, Never>?
    private var initialProbe: Task<EnvironmentReport, Never>?
    private var pendingWrite: Task<Void, any Error>?
    private var generation = UUID()
    private var started = false
    private var stopping = false
    private var lockAcquisition: Task<Bool, Never>?
    private var ready = false
    public private(set) var isReadOnly = false

    public init(backend: any RenewalBackend, store: StateStore, policy: RenewalPolicy = .init(),
                clock: (any ClockProtocol)? = nil, jitter: @escaping @Sendable () -> Double = { Double.random(in: -1...1) }) {
        self.backend = backend
        self.store = store
        self.clock = clock ?? backend.preferredClock ?? SystemClock()
        self.jitter = jitter
        self.lock = SingleInstanceLock(url: store.directory.appendingPathComponent(".lock"))
        self.value = SchedulerSnapshot(policy: policy, isDemoMode: backend.isDemo)
    }

    public var events: AsyncStream<SchedulerEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<SchedulerEvent>.makeStream(bufferingPolicy: .bufferingNewest(64))
        streams[id] = continuation
        continuation.yield(.snapshotChanged(value))
        continuation.onTermination = { [weak self] _ in Task { await self?.removeStream(id) } }
        return stream
    }

    public func snapshot() -> SchedulerSnapshot { value }

    deinit {
        timer?.cancel()
        monitor?.cancel()
        deviceRefresh?.cancel()
        initialProbe?.cancel()
        for task in retries.values { task.cancel() }
        for task in running.values { task.cancel() }
        for continuation in streams.values { continuation.finish() }
    }

    public func start() async {
        guard !started, !stopping else { return }
        started = true
        let session = generation
        let acquired: Bool
        if (store.mode == .demo) == backend.isDemo {
            let acquisition = Task { [lock] in (try? await lock.acquire()) == true }
            lockAcquisition = acquisition
            acquired = await acquisition.value
        } else { acquired = false }
        guard session == generation else { return }
        lockAcquisition = nil
        isReadOnly = !acquired
        let initialPolicy = value.policy
        do {
            let loaded = try await store.loadSnapshot(recoverCorruption: acquired)
            guard session == generation else { return }
            if let demo = await backend.initialSnapshot(), loaded.apps.isEmpty {
                guard session == generation else { return }
                value = demo
                value.policy = initialPolicy
                value.notices += loaded.notices
            } else {
                value = loaded
                if loaded.policy == RenewalPolicy() { value.policy = initialPolicy }
                value.isDemoMode = backend.isDemo
            }
        } catch {
            guard session == generation else { return }
            addNotice(title: "无法读取本地状态", key: "state-read", detail: error.localizedDescription)
        }
        guard session == generation else { return }
        if isReadOnly {
            addNotice(title: "OmniSign 处于只读模式", key: "instance-locked")
            publish(.snapshotChanged(value))
            return
        }
        // Only the instance holding the live store lock can touch Xcode's profile cache.
        if let live = backend as? LiveRenewalBackend {
            do { try await live.recoverProfiles() }
            catch {
                guard session == generation else { return }
                isReadOnly = true
                addNotice(title: "无法恢复 Xcode 描述文件",
                          key: "profile-recovery")
                publish(.snapshotChanged(value))
                return
            }
        }
        guard session == generation else { return }
        let probe = Task { [backend] in await backend.probe() }
        initialProbe = probe
        let report = await probe.value
        guard session == generation else { return }
        initialProbe = nil
        value.account = report.account
        value.diagnostics = report.diagnostics
        publish(.environmentChanged(report))
        publish(.snapshotChanged(value))
        if let seed = await backend.initialSnapshot() {
            guard session == generation else { return }
            resumeSeedJobs(Set(seed.jobs.map(\.id)))
        }
        let now = await clock.now
        guard session == generation else { return }
        for index in value.jobs.indices {
            if case .running = value.jobs[index].state, running[value.jobs[index].id] == nil {
                value.jobs[index].state = .pending(scheduledAt: now)
            }
        }
        ready = true
        await evaluate(trigger: .launch)
        guard session == generation else { return }
        scheduleTimer()
        scheduleMonitor()
    }

    public func stop() async {
        guard !stopping else { return }
        stopping = true
        generation = UUID()
        started = false
        let shouldSave = ready && !isReadOnly
        ready = false
        online.removeAll()
        lockRetryAfter.removeAll()
        lastMonotonic = nil
        evaluating = false
        deviceRefresh?.cancel()
        deviceRefresh = nil
        initialProbe?.cancel()
        initialProbe = nil
        timer?.cancel()
        timer = nil
        monitor?.cancel()
        monitor = nil
        for task in retries.values { task.cancel() }
        retries.removeAll()
        let jobs = running
        running.removeAll()
        for task in jobs.values { task.cancel() }
        for continuation in streams.values { continuation.finish() }
        streams.removeAll()
        for id in jobs.keys { await backend.cancel(jobID: id) }
        for task in jobs.values { await task.value }
        _ = await pendingWrite?.result
        pendingWrite = nil
        if shouldSave, !jobs.isEmpty {
            let now = await clock.now
            for index in value.jobs.indices {
                if case .running = value.jobs[index].state {
                    value.jobs[index].state = .pending(scheduledAt: now)
                }
            }
            value.pruneJobHistory()
            try? await store.saveOrderedSnapshot(value)
        }
        _ = await lockAcquisition?.value
        lockAcquisition = nil
        await lock.release()
        stopping = false
    }

    public func updatePolicy(_ policy: RenewalPolicy) async {
        guard ready, !isReadOnly else { return }
        let session = generation
        let now = await clock.now
        guard session == generation else { return }
        value.policy = policy
        for task in retries.values { task.cancel() }
        retries.removeAll()
        for index in value.jobs.indices {
            if case .failed(let attempt, let error, let previous) = value.jobs[index].state, previous != nil {
                value.jobs[index].state = .failed(attempt: attempt, error: error,
                    nextRetryAt: retryDate(error: error, count: attempt, job: value.jobs[index], now: now))
            }
        }
        if started { scheduleTimer() }
        await commit()
        if session == generation { scheduleRetries() }
    }

    public func saveApp(_ app: SignedApp, replacing id: UUID?) async -> Bool {
        guard ready, !isReadOnly, !backend.isDemo, let target = app.destination else { return false }
        var apps = value.apps
        if let id {
            guard apps.contains(where: { $0.id == id }) else { return false }
            apps.removeAll { $0.id == id }
        }
        guard !apps.contains(where: { $0.bundleID == app.bundleID && $0.destination?.deviceID == target.deviceID }) else {
            return false
        }
        let index = value.apps.firstIndex(where: { $0.id == id }) ?? apps.count
        apps.insert(app, at: index)
        return await replaceApps(apps)
    }

    public func removeApp(id: UUID) async {
        await replaceApps(value.apps.filter { $0.id != id })
    }

    @discardableResult
    public func replaceApps(_ apps: [SignedApp]) async -> Bool {
        guard ready, !isReadOnly else { return false }
        let previous = value.apps
        let changed = Set(previous.filter { old in !apps.contains(old) }.map(\.id))
        guard !value.jobs.contains(where: { changed.contains($0.appID) && running[$0.id] != nil }) else { return false }
        value.apps = apps
        for index in value.jobs.indices where changed.contains(value.jobs[index].appID) {
            cancelQueuedJob(at: index)
        }
        if backend.isDemo { value.devices = DeviceDiscoveryService.inferWatchCompanions(devices: value.devices, apps: apps) }
        guard await commit() else {
            if value.apps == apps {
                value.apps = previous
                publish(.snapshotChanged(value))
            }
            return false
        }
        return true
    }

    private func recordContact(_ receipt: InstallReceipt?, previous: InstallReceipt?) {
        guard let receipt, receipt.verifiedAt > (previous?.verifiedAt ?? .distantPast),
              let i = value.devices.firstIndex(where: { $0.id == receipt.deviceID && $0.isPaired }),
              receipt.verifiedAt > (value.devices[i].lastSeenAt ?? .distantPast) else { return }
        value.devices[i].lastSeenAt = receipt.verifiedAt
    }

    private func inspectApps(session: UUID) async {
        for app in value.apps where !backend.isDemo && app.destination != nil && app.platform != .watch {
            guard generation == session, !Task.isCancelled else { return }
            guard !value.jobs.contains(where: { $0.appID == app.id && running[$0.id] != nil }) else { continue }
            let checked = await backend.inspect(app, devices: value.devices)
            guard session == generation, !Task.isCancelled else { return }
            if let index = value.apps.firstIndex(of: app),
               !value.jobs.contains(where: { $0.appID == app.id && running[$0.id] != nil }) {
                value.apps[index] = checked
                recordContact(checked.phoneReceipt, previous: app.phoneReceipt)
                recordContact(checked.watchReceipt, previous: app.watchReceipt)
            }
        }
    }

    public func evaluate(trigger: RenewalTrigger) async {
        guard ready, !isReadOnly, !evaluating,
              trigger != .wake || value.policy.renewOnWake,
              trigger != .deviceReconnected || value.policy.renewOnDeviceReconnect else { return }
        let session = generation
        evaluating = true
        defer { if session == generation { evaluating = false } }
        await refreshDevices()
        await inspectApps(session: session)
        let now = await clock.now
        let monotonic = await clock.monotonicTime
        guard session == generation else { return }
        if let previous = value.lastEvaluationAt, let lastMonotonic,
           abs(now.timeIntervalSince(previous) - (monotonic - lastMonotonic)) > 600 {
            addNotice(title: "请检查系统时间", key: "clock-shift")
        }
        let previousEvaluation = value.lastEvaluationAt
        lastMonotonic = monotonic
        value.lastEvaluationAt = now
        value.nextEvaluationAt = now.addingTimeInterval(interval)
        value.notices.removeAll { $0.expiresAt.map { $0 <= now } ?? false }
        let latest = latestJobIndices()
        let devices = Dictionary(grouping: value.devices.filter(\.isPaired), by: \.platform)
        var queued: [RenewalJob] = []
        for app in value.apps where app.platform != .watch {
            for device in devices[app.platform, default: []] where app.matches(device, demo: backend.isDemo) {
                guard app.destination?.automatic != false,
                      app.verificationPending == nil || (app.phoneReceipt != nil &&
                        (!app.isWatchCompanion || app.destination?.syncWatchViaPhone == true || app.watchReceipt != nil)),
                      let expiration = expiration(for: app, deviceID: device.id),
                      expiration.timeIntervalSince(now) < value.policy.renewalThreshold else { continue }
                let crossed = previousEvaluation.map {
                    expiration.timeIntervalSince($0) >= value.policy.renewalThreshold
                } ?? (expiration <= now)
                let placement = Placement(app: app.id, device: device.id)
                guard let job = makeJob(app: app, device: device, lastIndex: latest[placement],
                                        trigger: crossed ? .thresholdCrossed : (trigger == .manual ? .timer : trigger), now: now) else { continue }
                queued.append(job)
                if crossed {
                    let notice = Notice(kind: .warning, title: "\(app.displayName) 即将过期",
                                        actions: [.renewApp(app.id)], dedupeKey: "threshold-\(app.id)", createdAt: now)
                    addNotice(notice)
                }
            }
        }
        value.jobs.insert(contentsOf: queued.reversed(), at: 0)
        launchPending(now: now)
        await commit()
        if session == generation { scheduleRetries() }
    }

    public func renewAll(trigger: RenewalTrigger = .manual) async {
        guard ready, !isReadOnly else { return }
        let session = generation
        let now = await clock.now
        guard session == generation else { return }
        let latest = latestJobIndices()
        let devices = Dictionary(grouping: value.devices.filter(\.isPaired), by: \.platform)
        var queued: [RenewalJob] = []
        for app in value.apps where app.platform != .watch {
            for device in devices[app.platform, default: []] where app.matches(device, demo: backend.isDemo) {
                let placement = Placement(app: app.id, device: device.id)
                if let job = makeJob(app: app, device: device, lastIndex: latest[placement], trigger: trigger, now: now) {
                    queued.append(job)
                }
            }
        }
        value.jobs.insert(contentsOf: queued.reversed(), at: 0)
        launchPending(now: now)
        await commit()
    }

    public func renew(appID: UUID, deviceID: UUID, phoneOnly: Bool = false) async {
        guard ready, !isReadOnly else { return }
        let session = generation
        let now = await clock.now
        guard session == generation,
              let app = value.apps.first(where: { $0.id == appID && $0.platform != .watch }),
              let device = value.devices.first(where: { $0.id == deviceID && $0.isPaired && app.matches($0, demo: backend.isDemo) })
        else { return }
        let lastIndex = value.jobs.firstIndex { $0.appID == appID && $0.deviceID == deviceID }
        guard !phoneOnly || (!backend.isDemo && app.isWatchCompanion && device.platform == .iPhone) else { return }
        if var job = makeJob(app: app, device: device, lastIndex: lastIndex, trigger: .manual, now: now) {
            job.phoneOnly = phoneOnly ? true : nil
            value.jobs.insert(job, at: 0)
        }
        launchPending(now: now)
        await commit()
    }

    public func cancel(jobID: UUID) async {
        guard ready, !isReadOnly, let index = value.jobs.firstIndex(where: { $0.id == jobID }) else { return }
        let session = generation
        switch value.jobs[index].state {
        case .succeeded, .cancelled: return
        default: break
        }
        value.jobs[index].state = .cancelled
        retries.removeValue(forKey: jobID)?.cancel()
        running[jobID]?.cancel()
        await backend.cancel(jobID: jobID)
        if session == generation { await commit() }
    }

    private var interval: TimeInterval {
        let duration = value.policy.checkInterval
        return duration.isFinite ? max(1, duration) : 900
    }

    private func scheduleTimer() {
        timer?.cancel()
        timer = Task { [weak self, clock] in
            while !Task.isCancelled, let interval = await self?.interval {
                do { try await clock.sleep(for: .seconds(interval)) }
                catch { break }
                if !Task.isCancelled { await self?.evaluate(trigger: .timer) }
            }
        }
    }

    private func scheduleMonitor() {
        monitor?.cancel()
        monitor = Task { [weak self, clock] in
            while !Task.isCancelled, self != nil {
                do { try await clock.sleep(for: .seconds(20)) }
                catch { break }
                if !Task.isCancelled { await self?.monitorDevices() }
            }
        }
    }

    private func monitorDevices() async {
        guard ready, !Task.isCancelled else { return }
        let session = generation
        if backend is LiveRenewalBackend {
            guard value.policy.renewOnDeviceReconnect, value.jobs.contains(where: {
                switch $0.state {
                case .blocked(.deviceUnreachable), .blocked(.deviceLocked): return true
                default: return false
                }
            }) else { return }
        }
        await refreshDevices()
        guard ready, !Task.isCancelled, session == generation else { return }
        if value.policy.renewOnDeviceReconnect {
            let now = await clock.now
            guard session == generation else { return }
            launchPending(now: now)
        }
        await commit()
    }

    private func refreshDevices() async {
        if let deviceRefresh { return await deviceRefresh.value }
        let session = generation
        let refresh = Task { [weak self, backend, clock] in
            let discovered = try? await backend.discoverDevices()
            let now = await clock.now
            await self?.applyDiscovery(discovered, at: now, session: session)
        }
        deviceRefresh = refresh
        await refresh.value
    }

    private func applyDiscovery(_ discovered: [ManagedDevice]?, at now: Date, session: UUID) {
        guard session == generation else { return }
        defer { deviceRefresh = nil }
        guard let discovered else { return }
        var devices = backend.isDemo ? DeviceDiscoveryService.inferWatchCompanions(devices: discovered, apps: value.apps) : discovered
        for index in devices.indices { devices[index].lastObservedAt = now }
        let detected = Set(devices.lazy.map(\.id))
        let current = Set(devices.filter { $0.isPaired && $0.lastSeenAt != nil && $0.isLocked != true }.map(\.id))
        let recovered = current.subtracting(online)
        online = current
        let activeDevices = Set(value.jobs.lazy.filter { self.running[$0.id] != nil }.map(\.deviceID))
        let cutoff = now.addingTimeInterval(-30 * 86_400)
        var retired = Set<UUID>()
        for previous in value.devices where !detected.contains(previous.id) {
            var offline = previous
            let lastObserved = previous.lastObservedAt ?? previous.lastSeenAt ?? now
            guard lastObserved > cutoff || activeDevices.contains(previous.id) else {
                retired.insert(previous.id)
                continue
            }
            offline.lastObservedAt = lastObserved
            offline.lastSeenAt = nil
            devices.append(offline)
        }
        value.devices = devices
        if !retired.isEmpty {
            for id in retired { lockRetryAfter.removeValue(forKey: id) }
            for job in value.jobs where retired.contains(job.deviceID) {
                retries.removeValue(forKey: job.id)?.cancel()
            }
            value.jobs.removeAll { retired.contains($0.deviceID) }
            for index in value.apps.indices {
                guard var expirations = value.apps[index].deviceExpirations else { continue }
                for id in retired { expirations.removeValue(forKey: id) }
                value.apps[index].deviceExpirations = expirations
                if let earliest = expirations.values.min() { value.apps[index].expirationDate = earliest }
            }
        }
        if value.policy.renewOnDeviceReconnect {
            var checked = Set<Placement>()
            var recoveredLocks = Set<UUID>()
            for index in value.jobs.indices {
                let job = value.jobs[index]
                let key = Placement(app: job.appID, device: job.deviceID)
                guard checked.insert(key).inserted, !job.isManualPhoneRenewal, current.contains(job.deviceID) else { continue }
                let retry: Bool
                switch job.state {
                case .blocked(.deviceLocked):
                    let cooldownEnded = lockRetryAfter[job.deviceID].map { $0 <= now } ?? true
                    // Discovery can omit or lag the lock state. Retry at a bounded
                    // cadence until it reports an actual unlock or reconnect.
                    retry = recovered.contains(job.deviceID) || cooldownEnded
                    if retry { recoveredLocks.insert(job.deviceID) }
                case .blocked(.deviceUnreachable):
                    retry = recovered.contains(job.deviceID)
                default:
                    retry = false
                }
                if retry {
                    value.jobs[index].state = .pending(scheduledAt: now)
                    if job.trigger != .manual { value.jobs[index].trigger = .deviceReconnected }
                }
            }
            for id in recoveredLocks { lockRetryAfter.removeValue(forKey: id) }
        }
    }

    private func resumeSeedJobs(_ seedIDs: Set<UUID>) {
        for job in value.jobs {
            guard case .running = job.state, seedIDs.contains(job.id),
                  let app = value.apps.first(where: { $0.id == job.appID }),
                  let device = value.devices.first(where: { $0.id == job.deviceID }) else { continue }
            launch(job, app: app, device: device)
        }
    }

    private func expiration(for app: SignedApp, deviceID: UUID) -> Date? {
        if app.destination?.syncWatchViaPhone == true { return app.renewalExpiry }
        return app.deviceExpirations?[deviceID] ?? app.firstExpiry
    }

    private func cancelQueuedJob(at index: Int) {
        switch value.jobs[index].state {
        case .pending, .blocked, .failed(_, _, .some):
            value.jobs[index].state = .cancelled
            retries.removeValue(forKey: value.jobs[index].id)?.cancel()
        default: break
        }
    }

    private func latestJobIndices() -> [Placement: Int] {
        var latest: [Placement: Int] = [:]
        for (index, job) in value.jobs.enumerated() {
            let placement = Placement(app: job.appID, device: job.deviceID)
            if latest[placement] == nil { latest[placement] = index }
        }
        return latest
    }

    private func makeJob(app: SignedApp, device: ManagedDevice, lastIndex: Int?,
                         trigger: RenewalTrigger, now: Date) -> RenewalJob? {
        var attempt = 0
        var lastChance = false
        if let lastIndex {
            let last = value.jobs[lastIndex]
            switch last.state {
            case .pending, .running: return nil
            case _ where last.isManualPhoneRenewal && trigger != .manual:
                // A one-off phone attempt must not disable later scheduled renewals of the pair.
                break
            case .blocked:
                if trigger != .manual {
                    guard case .blocked(.deviceUnreachable) = last.state, backend is LiveRenewalBackend else { return nil }
                }
                value.jobs[lastIndex].state = .cancelled
            case .failed(_, let error, let date):
                if trigger != .manual {
                    guard date == nil, error.isRetryable, last.attempt >= max(1, value.policy.maxAttempts),
                          !last.isLastChance,
                          let expiration = expiration(for: app, deviceID: device.id),
                          expiration.timeIntervalSince(now) < 6 * 3600 else { return nil }
                    attempt = last.attempt
                    lastChance = true
                } else {
                    cancelQueuedJob(at: lastIndex)
                }
            case .cancelled:
                if trigger != .manual { return nil }
            case .succeeded: break
            }
        }
        var job = RenewalJob(appID: app.id, deviceID: device.id, state: .pending(scheduledAt: now),
                             createdAt: now, trigger: trigger, attempt: attempt)
        if trigger != .manual && app.destination?.syncWatchViaPhone == true { job.phoneOnly = true }
        job.lastChance = lastChance ? true : nil
        return job
    }

    private func launchPending(now: Date) {
        guard running.count < min(2, max(1, value.policy.maxConcurrentBuilds)) else { return }
        let apps = Dictionary(value.apps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let devices = Dictionary(value.devices.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var busyDevices = Set(value.jobs.lazy.filter { self.running[$0.id] != nil }.map(\.deviceID))
        let candidates = value.jobs.indices.compactMap { index -> (index: Int, rank: Int, expires: Date)? in
            let job = value.jobs[index]
            guard case .pending = job.state, let app = apps[job.appID], devices[job.deviceID] != nil else {
                return nil
            }
            let expires = expiration(for: app, deviceID: job.deviceID) ?? .distantFuture
            let remaining = expires.timeIntervalSince(now)
            let rank: Int
            if remaining < value.policy.urgentThreshold { rank = 0 }
            else if remaining < value.policy.renewalThreshold { rank = 1 }
            else { rank = job.trigger == .manual ? 2 : 3 }
            return (index, rank, expires)
        }.sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            if lhs.expires != rhs.expires { return lhs.expires < rhs.expires }
            return value.jobs[lhs.index].createdAt < value.jobs[rhs.index].createdAt
        }
        for candidate in candidates {
            guard running.count < min(2, max(1, value.policy.maxConcurrentBuilds)) else { break }
            let index = candidate.index
            let job = value.jobs[index]
            guard let app = apps[job.appID], let device = devices[job.deviceID],
                  !busyDevices.contains(device.id) else { continue }
            guard app.matches(device, demo: backend.isDemo), device.isPaired,
                  app.destination?.automatic != false || job.trigger == .manual else {
                value.jobs[index].state = .cancelled
                continue
            }
            if device.isLocked == true || (device.lastSeenAt == nil && !(backend is LiveRenewalBackend)) {
                value.jobs[index].state = .blocked(reason: device.isLocked == true ? .deviceLocked : .deviceUnreachable)
                continue
            }
            var runningJob = job
            runningJob.state = .running(stage: .resolving, startedAt: now, progress: 0)
            value.jobs[index] = runningJob
            busyDevices.insert(device.id)
            launch(runningJob, app: app, device: device)
        }
    }

    private func launch(_ job: RenewalJob, app: SignedApp, device: ManagedDevice) {
        let session = generation
        running[job.id] = Task { [weak self, backend] in
            let (stream, updates) = AsyncStream<(RenewalStage, Double)>.makeStream(bufferingPolicy: .bufferingNewest(8))
            let listener = Task { [weak self] in
                for await (stage, fraction) in stream {
                    await self?.receiveProgress(jobID: job.id, stage: stage, fraction: fraction, session: session)
                }
            }
            let result = await Result { try await backend.renew(job, app: app, device: device) {
                updates.yield(($0, $1))
            } }
            updates.finish()
            await listener.value
            await self?.finish(job: job, app: app, result: result, cancelled: Task.isCancelled, session: session)
        }
    }

    private func receiveProgress(jobID: UUID, stage: RenewalStage, fraction: Double, session: UUID) {
        guard session == generation, let index = value.jobs.firstIndex(where: { $0.id == jobID }),
              case .running(_, let start, _) = value.jobs[index].state else { return }
        value.jobs[index].state = .running(stage: stage, startedAt: start, progress: min(1, max(0, fraction)))
        publish(.jobProgress(jobID: jobID, stage: stage, progress: fraction))
        publish(.snapshotChanged(value))
    }

    private func finish(job: RenewalJob, app: SignedApp, result: Result<RenewalOutcome, any Error>, cancelled: Bool,
                        session: UUID) async {
        let now = await clock.now
        guard session == generation else { return }
        if case .failure = result, app.isWatchCompanion, !backend.isDemo,
           let receipt = try? await store.receipt(appID: app.id, deviceID: job.deviceID),
           receipt.bundleID == app.bundleID, receipt.verifiedAt >= job.createdAt,
           let index = value.apps.firstIndex(where: { $0.id == app.id && $0.destination == app.destination }),
           session == generation {
            recordContact(receipt, previous: app.phoneReceipt)
            value.apps[index].phoneReceipt = receipt
            value.apps[index].verificationPending = true
        }
        guard session == generation else { return }
        running.removeValue(forKey: job.id)
        if let index = value.jobs.firstIndex(where: { $0.id == job.id }), case .running = value.jobs[index].state {
            if cancelled { value.jobs[index].state = .cancelled }
            else {
                switch result {
                case .success(let outcome):
                    value.jobs[index].state = .succeeded(expiration: outcome.newExpiration)
                    if let appIndex = value.apps.firstIndex(where: {
                        $0.id == job.appID && $0.bundleID == app.bundleID && $0.platform == app.platform
                    }) {
                        var expirations = value.apps[appIndex].deviceExpirations ?? [:]
                        if let previous = value.apps[appIndex].expirationDate {
                            for device in value.devices where app.matches(device, demo: backend.isDemo) {
                                if expirations[device.id] == nil { expirations[device.id] = previous }
                            }
                        }
                        expirations[job.deviceID] = outcome.newExpiration
                        value.apps[appIndex].deviceExpirations = expirations
                        value.apps[appIndex].expirationDate = expirations.values.min()
                        value.apps[appIndex].installedVersion = outcome.installedVersion
                        value.apps[appIndex].installedAt = now
                        value.apps[appIndex].verificationPending = outcome.phoneReceipt == nil ? nil : job.isPhoneOnly
                        recordContact(outcome.phoneReceipt, previous: app.phoneReceipt)
                        recordContact(outcome.watchReceipt, previous: app.watchReceipt)
                        value.apps[appIndex].phoneReceipt = outcome.phoneReceipt
                        if !job.isPhoneOnly { value.apps[appIndex].watchReceipt = outcome.watchReceipt }
                        value.apps[appIndex].profileUUID = outcome.profile.uuid
                        value.apps[appIndex].teamID = outcome.profile.teamID
                    }
                    publish(.toast(job.isPhoneOnly ? "iPhone 续签成功" :
                        "续签成功"))
                case .failure(let failure):
                    let error = failure as? RenewalError ?? .unknown(message: failure.localizedDescription, exitCode: -1)
                    let attempt = job.attempt + 1
                    if let reason = error.blockReason {
                        value.jobs[index].state = .blocked(reason: reason)
                        if reason == .deviceLocked {
                            lockRetryAfter[job.deviceID] = now.addingTimeInterval(60)
                        }
                    } else if error == .deviceUnreachable && attempt >= 3 {
                        value.jobs[index].state = .blocked(reason: .deviceUnreachable)
                        online.remove(job.deviceID)
                    } else if error == .cancelled || failure is CancellationError {
                        value.jobs[index].state = .cancelled
                    } else {
                        value.jobs[index].attempt = attempt
                        let retry = retryDate(error: error, count: attempt, job: job, now: now)
                        value.jobs[index].state = .failed(attempt: attempt, error: error, nextRetryAt: retry)
                    }
                    if value.jobs[index].state != .cancelled { addNotice(ErrorClassifier.notice(for: error, jobID: job.id, now: now)) }
                }
            }
        }
        if ready { launchPending(now: now) }
        if ready { scheduleRetries() }
        await commit()
    }

    private func retryDate(error: RenewalError, count: Int, job: RenewalJob, now: Date) -> Date? {
        if job.isManualPhoneRenewal { return nil }
        if error == .appInUse || error == .profileUnchanged {
            return now.addingTimeInterval(max(60, min(interval, error == .appInUse ? 900 : 14400)))
        }
        var ceiling = max(1, min(value.policy.maxAttempts, Int.max - 3))
        if job.isLastChance { ceiling += 3 }
        else if case .unknown = error { ceiling = min(ceiling, 2) }
        guard error.isRetryable, count < ceiling else { return nil }
        let delays = value.policy.retryDelays
        let delay = delays.isEmpty ? 60 : delays[min(max(0, count - 1), delays.count - 1)]
        let capped = min(delay, value.policy.maxRetryDelay)
        let fraction = min(1, max(0, value.policy.jitterFraction))
        let adjusted = capped * (1 + min(1, max(-1, jitter())) * fraction)
        return now.addingTimeInterval(adjusted.isFinite ? max(1, adjusted) : 60)
    }

    private func scheduleRetries() {
        var seen = Set<Placement>()
        for job in value.jobs {
            let placement = Placement(app: job.appID, device: job.deviceID)
            guard seen.insert(placement).inserted, retries[job.id] == nil,
                  case .failed(_, _, let deadline?) = job.state else { continue }
            retries[job.id] = Task { [weak self, clock] in
                do {
                    try await clock.sleep(until: deadline)
                    try Task.checkCancellation()
                    await self?.retry(jobID: job.id, deadline: deadline)
                } catch {}
            }
        }
    }

    private func retry(jobID: UUID, deadline: Date) async {
        guard ready, !Task.isCancelled else { return }
        let session = generation
        let now = await clock.now
        guard session == generation, !Task.isCancelled else { return }
        retries.removeValue(forKey: jobID)
        guard let index = value.jobs.firstIndex(where: { $0.id == jobID }),
              case .failed(_, _, let scheduled) = value.jobs[index].state, scheduled == deadline else { return }
        value.jobs[index].state = .pending(scheduledAt: now)
        launchPending(now: now)
        await commit()
    }

    private func addNotice(title: String, key: String, detail: String? = nil) {
        addNotice(Notice(kind: .warning, title: title, body: detail, actions: [.openWorkbench], dedupeKey: key))
    }

    private func addNotice(_ notice: Notice) {
        value.notices.removeAll { $0.dedupeKey == notice.dedupeKey }
        value.notices.append(notice)
        if value.notices.count > 200 { value.notices.removeFirst(value.notices.count - 200) }
        publish(.notice(notice))
    }

    @discardableResult
    private func commit() async -> Bool {
        value.pruneJobHistory()
        publish(.snapshotChanged(value))
        guard !isReadOnly else { return false }
        let session = generation
        let previous = pendingWrite
        let write = Task { [store, snapshot = value] in
            _ = await previous?.result
            try await store.saveOrderedSnapshot(snapshot)
        }
        pendingWrite = write
        do {
            try await write.value
            return true
        } catch {
            guard session == generation else { return false }
            addNotice(title: "无法保存本地状态", key: "state-write", detail: error.localizedDescription)
            publish(.snapshotChanged(value))
            return false
        }
    }

    private func publish(_ event: SchedulerEvent) {
        for continuation in streams.values { continuation.yield(event) }
    }

    private func removeStream(_ id: UUID) { streams.removeValue(forKey: id) }

    private struct Placement: Hashable {
        let app: UUID
        let device: UUID
    }
}

private extension Result where Failure == any Error {
    init(_ operation: () async throws -> Success) async {
        do { self = .success(try await operation()) }
        catch { self = .failure(error) }
    }
}
