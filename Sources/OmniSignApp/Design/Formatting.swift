import Foundation
import OmniSignCore

enum Formatting {
    static let hour: TimeInterval = 3600
    static let day = 24 * hour
    static let validity = 7 * day
    static let minute: TimeInterval = 60

    static func countdown(_ remaining: TimeInterval?, compact: Bool = false) -> String {
        guard let remaining, remaining.isFinite else { return "—" }
        guard remaining > 0 else { return compact ? "过期" : "已过期 · 需立即续签" }
        let seconds = Int(min(remaining.rounded(.up), Double(Int32.max)))
        let minutes = seconds / 60
        let hours = minutes / 60
        let days = hours / 24
        if compact {
            if days >= 2 { return "\(days)d" }
            if hours > 0 { return "\(hours)h" }
            return "\(max(1, minutes))m"
        }
        if days > 0 { return "\(days) 天 \(hours % 24) 小时" }
        if hours > 0 { return "\(hours) 小时 \(minutes % 60) 分" }
        return "\(minutes) 分 \(String(format: "%02d", seconds % 60)) 秒"
    }

    static func clock(_ date: Date?) -> String {
        date?.formatted(date: .omitted, time: .shortened) ?? "—"
    }

    static func percent(_ progress: Double) -> String {
        progress.formatted(.percent.precision(.fractionLength(0)))
    }
}

extension RenewalStage {
    var title: String {
        switch self {
        case .resolving: "解析"
        case .provisioning: "准备描述文件"
        case .signing: "签名"
        case .installing: "安装"
        case .verifying: "验证"
        case .watchSync: "同步手表"
        }
    }
}

extension BlockReason {
    var title: String {
        switch self {
        case .deviceLocked: "设备已锁定"
        case .deviceUnreachable: "设备不可达"
        case .developerModeDisabled: "开发者模式未开启"
        case .authRequired: "需要重新登录"
        case .quotaExceeded: "App ID 配额已满"
        case .appLimitReached: "设备 App 名额已满"
        case .manuallyPaused: "已暂停"
        }
    }
}

extension RenewalJob {
    var isActive: Bool {
        switch state {
        case .running, .pending: true
        default: false
        }
    }
    var runningStage: RenewalStage? {
        if case .running(let stage, _, _) = state { return stage }
        return nil
    }
    var progress: Double? {
        if case .running(_, _, let progress) = state { return progress }
        return nil
    }
}
