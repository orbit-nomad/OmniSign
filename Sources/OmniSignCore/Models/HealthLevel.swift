import Foundation

public enum HealthLevel: Int, Sendable, Codable, Comparable {
    case unknown, healthy, warning, renewing, urgent, failed

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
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
