import Foundation

public enum HealthLevel: Int, Sendable, Codable, Comparable {
    case unknown, healthy, warning, renewing, urgent, failed, unverified

    // Keep existing Codable values. A missing verification is less urgent than an actual expiry.
    private var priority: Double { self == .unverified ? 1.5 : Double(rawValue) }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.priority < rhs.priority }
}

public func healthLevel(remaining: TimeInterval?, job: RenewalJobState?, policy: RenewalPolicy = .init()) -> HealthLevel {
    if case .running = job { return .renewing }
    if case .failed = job { return .failed }
    if case .blocked = job { return .failed }
    guard let remaining, !remaining.isNaN else { return .unknown }
    if remaining <= 0 { return .failed }
    if remaining < policy.urgentThreshold { return .urgent }
    if remaining < policy.renewalThreshold { return .warning }
    return .healthy
}
