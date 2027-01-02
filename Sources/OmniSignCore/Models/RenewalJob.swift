import Foundation

public struct RenewalJob: Sendable, Codable, Identifiable, Hashable {
    public var id: UUID
    public var appID: UUID
    public var deviceID: UUID
    public var state: RenewalJobState
    public var createdAt: Date
    public var trigger: RenewalTrigger
    public var attempt: Int          // 已尝试次数（0 为首次）
    public var lastChance: Bool? = nil
    public var phoneOnly: Bool? = nil
    public var isPhoneOnly: Bool { phoneOnly == true }
    var isManualPhoneRenewal: Bool { trigger == .manual && isPhoneOnly }
    public var isLastChance: Bool { lastChance == true }

    public init(id: UUID = UUID(),
                appID: UUID,
                deviceID: UUID,
                state: RenewalJobState,
                createdAt: Date,
                trigger: RenewalTrigger,
                attempt: Int = 0) {
        self.id = id
        self.appID = appID
        self.deviceID = deviceID
        self.state = state
        self.createdAt = createdAt
        self.trigger = trigger
        self.attempt = attempt
    }
}
public enum RenewalStage: String, Sendable, Codable, CaseIterable {
    case resolving, provisioning, signing, installing, verifying, watchSync
}

public enum RenewalJobState: Sendable, Codable, Hashable {
    case pending(scheduledAt: Date)
    case running(stage: RenewalStage, startedAt: Date, progress: Double)   // 0...1
    case succeeded(expiration: Date)
    case failed(attempt: Int, error: RenewalError, nextRetryAt: Date?)
    case blocked(reason: BlockReason)
    case cancelled
}

public enum RenewalTrigger: String, Sendable, Codable {
    case timer, launch, wake, deviceReconnected, manual, thresholdCrossed
}

public enum BlockReason: String, Sendable, Codable {
    case deviceLocked, deviceUnreachable, developerModeDisabled
    case authRequired, quotaExceeded, appLimitReached, manuallyPaused
}
