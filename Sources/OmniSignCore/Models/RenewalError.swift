import Foundation

public enum RenewalError: Error, Sendable, Codable, Hashable {
    case provisioningFailed(String), projectUnreadable(String), schemeNotFound(String)
    case signingFailed(String), codesignFailed(String), configurationInvalid(String)
    case deviceLocked, deviceUnreachable, developerModeDisabled, authRequired, quotaExceeded, appLimitReached
    case installRejected(code: Int, message: String)
    case verificationFailed(String), timeout(stage: RenewalStage), cancelled
    case unknown(message: String, exitCode: Int32)

    public var blockReason: BlockReason? {
        switch self {
        case .deviceLocked: .deviceLocked
        case .developerModeDisabled: .developerModeDisabled
        case .authRequired: .authRequired
        case .quotaExceeded: .quotaExceeded
        case .appLimitReached: .appLimitReached
        default: nil
        }
    }

    public var isBlocking: Bool { blockReason != nil }
    public var isRetryable: Bool {
        switch self {
        case .provisioningFailed, .codesignFailed, .deviceLocked, .deviceUnreachable,
             .installRejected, .verificationFailed, .timeout, .unknown: true
        default: false
        }
    }

    public var localizedHint: String {
        switch self {
        case .authRequired: tr("Sign in again in Xcode", "Accedi di nuovo in Xcode", "请在 Xcode 中重新登录 Apple ID")
        case .quotaExceeded: tr("App ID limit reached. Reuse an existing ID.",
                                "Limite raggiunto. Usa un ID app già registrato.",
                                "App ID 配额已用完，请复用已有 Bundle ID")
        case .appLimitReached: tr("No free app slots on this device.", "Nessun posto libero per le app sul dispositivo.", "此设备上没有可用的 App 名额。")
        case .developerModeDisabled: tr("Enable Developer Mode in Privacy & Security.",
                                        "Attiva la modalità sviluppatore in Privacy e sicurezza.",
                                        "请在设备的隐私与安全性设置中启用开发者模式")
        case .deviceLocked: tr("Unlock the device", "Sblocca il dispositivo", "请解锁设备")
        case .deviceUnreachable, .timeout: tr("Check the device connection", "Verifica la connessione del dispositivo", "请检查设备连接")
        case .signingFailed, .codesignFailed, .provisioningFailed: tr("Check Xcode certificates and profiles", "Verifica i certificati e i profili in Xcode", "请检查 Xcode 中的签名证书和描述文件")
        case .projectUnreadable, .schemeNotFound, .configurationInvalid: tr("Check the project, scheme and bundle ID", "Verifica progetto, schema e ID app", "请检查 Xcode 项目、Scheme 和 Bundle ID")
        case .installRejected, .verificationFailed: tr("Check the installation on the device",
                                                       "Controlla l’installazione sul dispositivo",
                                                       "请检查设备上的安装状态")
        case .cancelled: tr("Renewal cancelled", "Rinnovo annullato", "续签已取消")
        case .unknown: tr("Check the renewal history", "Controlla la cronologia", "请在工作台查看续签日志")
        }
    }
}
