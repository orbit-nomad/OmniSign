import Foundation

public struct SchedulerSnapshot: Sendable, Codable, Hashable {
    public var devices: [ManagedDevice]
    public var apps: [SignedApp]
    public var jobs: [RenewalJob]
    public var notices: [Notice]
    public var policy: RenewalPolicy
    public var account: AppleAccountStatus
    public var diagnostics: [DiagnosticCheck]
    public var isDemoMode: Bool
    public var lastEvaluationAt: Date?
    public var nextEvaluationAt: Date?

    public init(devices: [ManagedDevice] = [],
                apps: [SignedApp] = [],
                jobs: [RenewalJob] = [],
                notices: [Notice] = [],
                policy: RenewalPolicy = RenewalPolicy(),
                account: AppleAccountStatus = AppleAccountStatus(),
                diagnostics: [DiagnosticCheck] = [],
                isDemoMode: Bool = false,
                lastEvaluationAt: Date? = nil,
                nextEvaluationAt: Date? = nil) {
        self.devices = devices
        self.apps = apps
        self.jobs = jobs
        self.notices = notices
        self.policy = policy
        self.account = account
        self.diagnostics = diagnostics
        self.isDemoMode = isDemoMode
        self.lastEvaluationAt = lastEvaluationAt
        self.nextEvaluationAt = nextEvaluationAt
    }
}

public typealias AppSnapshot = SchedulerSnapshot

extension SchedulerSnapshot {
    mutating func pruneJobHistory(limit: Int = 200) {
        // Keep the scheduler's newest-first placement semantics, including for
        // equal timestamps and wall-clock changes.
        let appIDs = Set(apps.lazy.map(\.id))
        let deviceIDs = Set(devices.lazy.map(\.id))
        var latest: [UUID: Set<UUID>] = [:]
        var historicalCount = 0
        jobs = jobs.compactMap { job in
            var job = job
            let isLatest = latest[job.appID, default: []].insert(job.deviceID).inserted
            switch job.state {
            case .running, .pending, .blocked, .failed(_, _, .some):
                if isLatest { return job }
                job.state = .cancelled
            default: break
            }
            if historicalCount < limit {
                historicalCount += 1
                return job
            }
            // Exhausted failures and cancellations still govern automatic
            // enqueueing for a current placement.
            if case .succeeded = job.state { return nil }
            return isLatest && appIDs.contains(job.appID) && deviceIDs.contains(job.deviceID) ? job : nil
        }
    }
}
