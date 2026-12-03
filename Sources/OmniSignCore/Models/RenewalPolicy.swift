import Foundation

public struct RenewalPolicy: Sendable, Codable, Hashable {
    public var renewalThreshold: TimeInterval = 48 * 3600     // < 48h 触发
    public var urgentThreshold: TimeInterval = 12 * 3600     // < 12h 高危
    public var checkInterval: TimeInterval = 15 * 60         // 15min 一轮
    public var maxAttempts: Int = 6
    public var retryDelays: [TimeInterval] = [60, 120, 240, 480, 960, 1920]
    public var maxRetryDelay: TimeInterval = 3600
    public var jitterFraction: Double = 0.15
    public var renewOnWake: Bool = true
    public var renewOnDeviceReconnect: Bool = true
    public var maxConcurrentBuilds: Int = 2

    public init(renewalThreshold: TimeInterval = 48 * 3600,
                urgentThreshold: TimeInterval = 12 * 3600,
                checkInterval: TimeInterval = 15 * 60,
                maxAttempts: Int = 6,
                retryDelays: [TimeInterval] = [60, 120, 240, 480, 960, 1920],
                maxRetryDelay: TimeInterval = 3600,
                jitterFraction: Double = 0.15,
                renewOnWake: Bool = true,
                renewOnDeviceReconnect: Bool = true,
                maxConcurrentBuilds: Int = 2) {
        self.renewalThreshold = renewalThreshold
        self.urgentThreshold = urgentThreshold
        self.checkInterval = checkInterval
        self.maxAttempts = maxAttempts
        self.retryDelays = retryDelays
        self.maxRetryDelay = maxRetryDelay
        self.jitterFraction = jitterFraction
        self.renewOnWake = renewOnWake
        self.renewOnDeviceReconnect = renewOnDeviceReconnect
        self.maxConcurrentBuilds = maxConcurrentBuilds
    }
}

