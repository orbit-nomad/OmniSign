import Foundation
import OmniSignCore

enum Formatting {
    static let hour: TimeInterval = 3600
    static let day = 24 * hour
    static let validity = 7 * day
    static let minute: TimeInterval = 60

    static func countdown(_ remaining: TimeInterval?, compact: Bool = false) -> String {
        guard let remaining, remaining.isFinite else { return "—" }
        guard remaining > 0 else { return compact ? tr("Expired", "Scaduta", "过期") : tr("Expired · renew now", "Scaduta · rinnova ora", "已过期 · 需立即续签") }
        let seconds = Int(min(remaining.rounded(.up), Double(Int32.max)))
        let minutes = seconds / 60
        let hours = minutes / 60
        let days = hours / 24
        if compact {
            if days >= 2 { return tr("\(days)d", "\(days)g", "\(days)d") }
            if hours > 0 { return "\(hours)h" }
            return "\(max(1, minutes))m"
        }
        if days > 0 { return tr("\(days)d \(hours % 24)h", "\(days)g \(hours % 24)h", "\(days) 天 \(hours % 24) 小时") }
        if AppLanguage.current.resolved == .simplifiedChinese {
            if hours > 0 { return "\(hours) 小时 \(minutes % 60) 分" }
            return "\(minutes) 分 \(String(format: "%02d", seconds % 60)) 秒"
        }
        if hours > 0 { return "\(hours)h \(minutes % 60)m" }
        return "\(minutes)m \(String(format: "%02d", seconds % 60))s"
    }

    static func interval(_ duration: TimeInterval) -> String {
        guard duration.isFinite, duration > 0 else { return "—" }
        let minutes = Int(min(duration / minute, Double(Int32.max)))
        if AppLanguage.current.resolved == .simplifiedChinese {
            return minutes.isMultiple(of: 60) ? "\(minutes / 60) 小时" : "\(minutes) 分钟"
        }
        return minutes.isMultiple(of: 60) ? "\(minutes / 60) h" : "\(minutes) min"
    }

    static func clock(_ date: Date?) -> String {
        date?.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(AppLanguage.current.locale)) ?? "—"
    }

    static func dateTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .numeric, time: .shortened).locale(AppLanguage.current.locale))
    }

    static func percent(_ progress: Double) -> String {
        progress.formatted(.percent.precision(.fractionLength(0)))
    }
}

extension RenewalStage {
    var title: String {
        switch self {
        case .resolving: tr("Reading project", "Lettura progetto", "解析项目")
        case .provisioning: tr("Building", "Compilazione", "构建")
        case .signing: tr("Signing", "Firma", "签名")
        case .installing: tr("Installing", "Installazione", "安装")
        case .verifying: tr("Verifying", "Verifica", "验证")
        case .watchSync: tr("Syncing Watch", "Sincronizzazione Watch", "同步手表")
        }
    }
}

extension BlockReason {
    var title: String {
        switch self {
        case .deviceLocked: tr("Device locked", "Dispositivo bloccato", "设备已锁定")
        case .deviceUnreachable: tr("Device unavailable", "Dispositivo non raggiungibile", "设备不可达")
        case .developerModeDisabled: tr("Developer Mode off", "Modalità sviluppatore disattivata", "开发者模式未开启")
        case .authRequired: tr("Sign in again", "Accedi di nuovo", "需要重新登录")
        case .quotaExceeded: tr("App ID limit reached", "Limite ID app raggiunto", "App ID 配额已满")
        case .appLimitReached: tr("App limit reached", "Limite app raggiunto", "设备 App 名额已满")
        case .manuallyPaused: tr("Paused", "In pausa", "已暂停")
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
