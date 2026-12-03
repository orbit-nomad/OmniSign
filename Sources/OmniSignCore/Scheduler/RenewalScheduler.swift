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
    private var probingDevices = false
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
            addNotice(title: "无法读取本地状态", key: "state-read", detail: error.localizedDescription)
        }
        guard session == generation else { return }
        if isReadOnly {
            addNotice(title: "OmniSign 当前为只读模式", key: "instance-locked")
            publish(.snapshotChanged(value))
            return
        }
        let report = await backend.probe()
        guard session == generation else { return }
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
        probingDevices = false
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
        if shouldSave, !jobs.isEmpty {
            let now = await clock.now
            for index in value.jobs.indices {
                if case .running = value.jobs[index].state {
                    value.jobs[index].state = .pending(scheduledAt: now)
                }
            }
            try? await store.saveSnapshot(value)
        }
        _ = await lockAcquisition?.value
        lockAcquisition = nil
        await lock.release()
        stopping = false
    }

    public func updatePolicy(_ policy: RenewalPolicy) async {
        guard ready, !isReadOnly else { return }
        let session = generation
        value.policy = policy
        for task in retries.values { task.cancel() }
        retries.removeAll()
        let now = await clock.now
        guard session == generation else { return }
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

    public func replaceApps(_ apps: [SignedApp]) async {
        guard ready, !isReadOnly else { return }
        value.apps = apps
        value.devices = DeviceDiscoveryService.inferWatchCompanions(devices: value.devices, apps: apps)
        await commit()
    }

    public func evaluate(trigger: RenewalTrigger) async {
        guard ready, !isReadOnly, !evaluating,
              trigger != .wake || value.policy.renewOnWake,
              trigger != .deviceReconnected || value.policy.renewOnDeviceReconnect else { return }
        let session = generation
        evaluating = true
        defer { if session == generation { evaluating = false } }
        await refreshDevices()
        let now = await clock.now
        let monotonic = await clock.monotonicTime
        guard session == generation else { return }
        if let previous = value.lastEvaluationAt, let lastMonotonic,
           abs(now.timeIntervalSince(previous) - (monotonic - lastMonotonic)) > 600 {
            addNotice(title: "系统时间发生变化，请检查时间设置", key: "clock-shift")
        }
        let previousEvaluation = value.lastEvaluationAt
        lastMonotonic = monotonic
        value.lastEvaluationAt = now
        value.nextEvaluationAt = now.addingTimeInterval(interval)
        for app in value.apps where app.platform != .watch {
            for device in value.devices where device.platform == app.platform && device.isPaired {
                guard let expiration = expiration(for: app, deviceID: device.id),
                      expiration.timeIntervalSince(now) < value.policy.renewalThreshold else { continue }
                let crossed = previousEvaluation.map {
                    expiration.timeIntervalSince($0) >= value.policy.renewalThreshold
                } ?? (expiration <= now)
                if enqueue(app: app, device: device, trigger: crossed ? .thresholdCrossed : trigger, now: now), crossed {
                    let notice = Notice(kind: .warning, title: "\(app.displayName) 即将过期",
                                        actions: [.renewApp(app.id)], dedupeKey: "threshold-\(app.id)", createdAt: now)
                    addNotice(notice)
                }
            }
        }
        launchPending(now: now)
        await commit()
        if session == generation { scheduleRetries() }
    }

    public func renewAll(trigger: RenewalTrigger = .manual) async {
        guard ready, !isReadOnly else { return }
        let session = generation
        let now = await clock.now
        guard session == generation else { return }
        for app in value.apps where app.platform != .watch {
            for device in value.devices where device.platform == app.platform && device.isPaired {
                _ = enqueue(app: app, device: device, trigger: trigger, now: now)
            }
        }
        launchPending(now: now)
        await commit()
    }

    public func renew(appID: UUID, deviceID: UUID) async {
        guard ready, !isReadOnly,
              let app = value.apps.first(where: { $0.id == appID && $0.platform != .watch }),
              let device = value.devices.first(where: { $0.id == deviceID && $0.platform == app.platform }) else { return }
        let session = generation
        let now = await clock.now
        guard session == generation else { return }
        _ = enqueue(app: app, device: device, trigger: .manual, now: now)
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
        guard !probingDevices else { return }
        probingDevices = true
        let session = generation
        defer { if session == generation { probingDevices = false } }
        guard let discovered = try? await backend.discoverDevices(), session == generation else { return }
        let devices = DeviceDiscoveryService.inferWatchCompanions(devices: discovered, apps: value.apps)
        let current = Set(devices.filter { $0.isPaired && $0.lastSeenAt != nil && $0.isLocked != true }.map(\.id))
        let recovered = current.subtracting(online)
        online = current
        var merged = devices
        for previous in value.devices where !devices.contains(where: { $0.id == previous.id }) {
            var offline = previous
            offline.lastSeenAt = nil
            merged.append(offline)
        }
        value.devices = merged
        if value.policy.renewOnDeviceReconnect {
            let now = await clock.now
            guard session == generation else { return }
            var checked = Set<Placement>()
            var recoveredLocks = Set<UUID>()
            for index in value.jobs.indices {
                let job = value.jobs[index]
                let key = Placement(app: job.appID, device: job.deviceID)
                guard checked.insert(key).inserted, current.contains(job.deviceID) else { continue }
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
                    value.jobs[index].trigger = .deviceReconnected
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
        app.deviceExpirations?[deviceID] ?? app.expirationDate ?? app.deviceExpirations?.values.min()
    }

    @discardableResult
    private func enqueue(app: SignedApp, device: ManagedDevice, trigger: RenewalTrigger, now: Date) -> Bool {
        let last = value.jobs.first { $0.appID == app.id && $0.deviceID == device.id }
        var attempt = 0
        var lastChance = false
        if let last {
            switch last.state {
            case .pending, .running, .blocked(.appLimitReached): return false
            case .blocked:
                if trigger != .manual { return false }
                if let index = value.jobs.firstIndex(where: { $0.id == last.id }) {
                    value.jobs[index].state = .cancelled
                }
            case .failed(_, let error, let date):
                if trigger != .manual {
                    guard date == nil, error.isRetryable, last.attempt >= max(1, value.policy.maxAttempts),
                          !last.isLastChance,
                          let expiration = expiration(for: app, deviceID: device.id),
                          expiration.timeIntervalSince(now) < 6 * 3600 else { return false }
                    attempt = last.attempt
                    lastChance = true
                } else {
                    retries.removeValue(forKey: last.id)?.cancel()
                }
            case .cancelled:
                if trigger != .manual { return false }
            case .succeeded: break
            }
        }
        var job = RenewalJob(appID: app.id, deviceID: device.id, state: .pending(scheduledAt: now),
                             createdAt: now, trigger: trigger, attempt: attempt)
        job.lastChance = lastChance ? true : nil
        value.jobs.insert(job, at: 0)
        return true
    }

    private func launchPending(now: Date) {
        let candidates = value.jobs.filter {
            if case .pending = $0.state { return true }
            return false
        }.sorted { lhs, rhs in
            let left = value.apps.first { $0.id == lhs.appID }.flatMap { expiration(for: $0, deviceID: lhs.deviceID) }
            let right = value.apps.first { $0.id == rhs.appID }.flatMap { expiration(for: $0, deviceID: rhs.deviceID) }
            func rank(_ expiration: Date?, trigger: RenewalTrigger) -> Int {
                let remaining = expiration?.timeIntervalSince(now) ?? .infinity
                if remaining < value.policy.urgentThreshold { return 0 }
                if remaining < value.policy.renewalThreshold { return 1 }
                return trigger == .manual ? 2 : 3
            }
            let leftRank = rank(left, trigger: lhs.trigger)
            let rightRank = rank(right, trigger: rhs.trigger)
            if leftRank != rightRank { return leftRank < rightRank }
            if left != right { return (left ?? .distantFuture) < (right ?? .distantFuture) }
            return lhs.createdAt < rhs.createdAt
        }
        for job in candidates {
            guard running.count < min(2, max(1, value.policy.maxConcurrentBuilds)) else { break }
            guard let index = value.jobs.firstIndex(where: { $0.id == job.id }),
                  let app = value.apps.first(where: { $0.id == job.appID }),
                  let device = value.devices.first(where: { $0.id == job.deviceID }),
                  !value.jobs.contains(where: { $0.deviceID == device.id && running[$0.id] != nil }) else { continue }
            if device.isLocked == true || device.lastSeenAt == nil {
                value.jobs[index].state = .blocked(reason: device.isLocked == true ? .deviceLocked : .deviceUnreachable)
                continue
            }
            var runningJob = job
            runningJob.state = .running(stage: .resolving, startedAt: now, progress: 0)
            value.jobs[index] = runningJob
            launch(runningJob, app: app, device: device)
        }
    }

    private func launch(_ job: RenewalJob, app: SignedApp, device: ManagedDevice) {
        let session = generation
        running[job.id] = Task { [weak self, backend] in
            let (stream, updates) = AsyncStream<(RenewalStage, Double)>.makeStream()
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
            await self?.finish(job: job, result: result, cancelled: Task.isCancelled, session: session)
        }
    }

    private func receiveProgress(jobID: UUID, stage: RenewalStage, fraction: Double, session: UUID) {
        guard session == generation, let index = value.jobs.firstIndex(where: { $0.id == jobID }),
              case .running(_, let start, _) = value.jobs[index].state else { return }
        value.jobs[index].state = .running(stage: stage, startedAt: start, progress: min(1, max(0, fraction)))
        publish(.jobProgress(jobID: jobID, stage: stage, progress: fraction))
        publish(.snapshotChanged(value))
    }

    private func finish(job: RenewalJob, result: Result<RenewalOutcome, any Error>, cancelled: Bool,
                        session: UUID) async {
        let now = await clock.now
        guard session == generation else { return }
        running.removeValue(forKey: job.id)
        if let index = value.jobs.firstIndex(where: { $0.id == job.id }), case .running = value.jobs[index].state {
            if cancelled { value.jobs[index].state = .cancelled }
            else {
                switch result {
                case .success(let outcome):
                    value.jobs[index].state = .succeeded(expiration: outcome.newExpiration)
                    if let appIndex = value.apps.firstIndex(where: { $0.id == job.appID }) {
                        var expirations = value.apps[appIndex].deviceExpirations ?? [:]
                        if let previous = value.apps[appIndex].expirationDate {
                            for device in value.devices where device.platform == value.apps[appIndex].platform {
                                if expirations[device.id] == nil { expirations[device.id] = previous }
                            }
                        }
                        expirations[job.deviceID] = outcome.newExpiration
                        value.apps[appIndex].deviceExpirations = expirations
                        value.apps[appIndex].expirationDate = expirations.values.min()
                        value.apps[appIndex].installedVersion = outcome.installedVersion
                        value.apps[appIndex].installedAt = now
                        value.apps[appIndex].profileUUID = outcome.profile.uuid
                        value.apps[appIndex].teamID = outcome.profile.teamID
                    }
                    publish(.toast("续签成功"))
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
        await commit()
        if ready, session == generation { scheduleRetries() }
    }

    private func retryDate(error: RenewalError, count: Int, job: RenewalJob, now: Date) -> Date? {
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
        for job in value.jobs where retries[job.id] == nil {
            guard case .failed(_, _, let deadline?) = job.state,
                  value.jobs.first(where: { $0.appID == job.appID && $0.deviceID == job.deviceID })?.id == job.id else { continue }
            retries[job.id] = Task { [weak self, clock] in
                do {
                    let now = await clock.now
                    try await clock.sleep(for: .seconds(max(0, deadline.timeIntervalSince(now))))
                    try Task.checkCancellation()
                    await self?.retry(jobID: job.id, deadline: deadline)
                } catch {}
            }
        }
    }

    private func retry(jobID: UUID, deadline: Date) async {
        guard ready, !Task.isCancelled else { return }
        retries.removeValue(forKey: jobID)
        guard let index = value.jobs.firstIndex(where: { $0.id == jobID }),
              case .failed(_, _, let scheduled) = value.jobs[index].state, scheduled == deadline else { return }
        let now = await clock.now
        guard !Task.isCancelled, value.jobs.indices.contains(index), value.jobs[index].id == jobID,
              case .failed(_, _, let current) = value.jobs[index].state, current == deadline else { return }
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
        publish(.notice(notice))
    }

    private func commit() async {
        publish(.snapshotChanged(value))
        guard !isReadOnly else { return }
        let session = generation
        do { try await store.saveSnapshot(value) }
        catch {
            guard session == generation else { return }
            addNotice(title: "无法保存本地状态", key: "state-write", detail: error.localizedDescription)
            publish(.snapshotChanged(value))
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
