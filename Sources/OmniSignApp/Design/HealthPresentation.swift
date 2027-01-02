import OmniSignCore
import SwiftUI

struct HealthPresentation {
    let color: Color
    let contrastColor: Color
    let glow: Color
    let symbol: String
    let label: String
    let period: TimeInterval
    let base: Double
    let amplitude: Double
    let blur: CGFloat

    init(_ level: HealthLevel) {
        typealias Status = OS.Color.Status
        typealias Glow = OS.Color.Glow
        switch level {
        case .healthy:
            (color, contrastColor, glow, symbol, label, period, base, amplitude, blur) =
                (Status.healthy, Status.healthyContrast, Glow.healthy, "checkmark.seal.fill", tr("Up to date", "In regola", "健康"), 4, 0.10, 0.12, 10)
        case .warning:
            (color, contrastColor, glow, symbol, label, period, base, amplitude, blur) =
                (Status.warning, Status.warningContrast, Glow.warning, "clock", tr("Expiring soon", "In scadenza", "即将过期"), 2.8, 0.25, 0.30, 14)
        case .urgent:
            (color, contrastColor, glow, symbol, label, period, base, amplitude, blur) =
                (Status.urgent, Status.urgentContrast, Glow.urgent, "clock.badge.exclamationmark", tr("Urgent", "Urgente", "紧急"), 1.6, 0.40, 0.45, 18)
        case .failed:
            (color, contrastColor, glow, symbol, label, period, base, amplitude, blur) =
                (Status.urgent, Status.urgentContrast, Glow.urgent, "exclamationmark.triangle.fill", tr("Needs attention", "Da controllare", "需要处理"), 1.6, 0.40, 0.45, 18)
        case .renewing:
            (color, contrastColor, glow, symbol, label, period, base, amplitude, blur) =
                (Status.renewing, Status.renewingContrast, Glow.renewing, "arrow.triangle.2.circlepath", tr("Renewing", "Rinnovo in corso", "续签中"), 1.2, 0.30, 0.40, 14)
        case .unknown:
            let text = tr("No status", "Nessun dato", "暂无状态")
            (color, contrastColor, glow, symbol, label, period, base, amplitude, blur) =
                (Status.neutral, Status.neutral, .clear, "questionmark.circle", text, 0, 0, 0, 0)
        }
    }
}

extension ManagedDevice.Platform {
    var title: String {
        switch self {
        case .iPhone: "iPhone"
        case .iPad: "iPad"
        case .watch: "Apple Watch"
        }
    }

    var symbol: String {
        switch self {
        case .iPhone: "iphone"
        case .iPad: "ipad"
        case .watch: "applewatch"
        }
    }

    var accent: Color {
        switch self {
        case .iPhone: OS.Color.Platform.iPhone
        case .iPad: OS.Color.Platform.iPad
        case .watch: OS.Color.Platform.watch
        }
    }
}
