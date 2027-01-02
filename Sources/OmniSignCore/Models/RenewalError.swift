import Foundation

public enum RenewalError: Error, Sendable, Codable, Hashable {
    case provisioningFailed(String), projectUnreadable(String), schemeNotFound(String)
    case signingFailed(String), codesignFailed(String), configurationInvalid(String)
    case appInUse, profileUnchanged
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
        case .appInUse, .profileUnchanged, .provisioningFailed, .codesignFailed, .deviceLocked, .deviceUnreachable,
             .installRejected, .verificationFailed, .timeout, .unknown: true
        default: false
        }
    }

    public var localizedHint: String {
        switch self {
        case .appInUse: "App 正在使用，已推迟续签。"
        case .profileUnchanged: "Xcode 重用了原有的描述文件。"
        case .authRequired: "请在 Xcode 中重新登录 Apple ID"
        case .quotaExceeded: "App ID 配额已用完，请复用已有 Bundle ID"
        case .appLimitReached: "此设备上没有可用的 App 名额。"
        case .developerModeDisabled: "请在设备的隐私与安全性设置中启用开发者模式"
        case .deviceLocked: "请解锁设备"
        case .deviceUnreachable, .timeout: "请检查设备连接"
        case .signingFailed, .codesignFailed, .provisioningFailed: "请检查 Xcode 中的签名证书和描述文件"
        case .projectUnreadable, .schemeNotFound, .configurationInvalid: "请检查 Xcode 项目、Scheme 和 Bundle ID"
        case .installRejected, .verificationFailed: "请检查设备上的安装状态"
        case .cancelled: "续签已取消"
        case .unknown: "请在工作台查看续签日志"
        }
    }
}
