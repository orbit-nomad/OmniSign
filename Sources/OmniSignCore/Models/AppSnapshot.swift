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
