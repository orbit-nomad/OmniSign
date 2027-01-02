import Foundation

public struct DiagnosticCheck: Sendable, Codable, Identifiable, Hashable {
    public enum Status: String, Sendable, Codable { case pass, warn, fail, unknown }
    public enum ID: String, Sendable, Codable, CaseIterable {
        case xcodeInstalled, commandLineTools, xcodeAccount, signingIdentity
        case developerMode, wirelessPairing, deviceReachability
        case diskSpace, profileDirectory, quota, network
    }
    public var id: ID
    public var title: String
    public var detail: String
    public var status: Status
    public var remediation: Remediation?     // 一键修复：打开设置/打开 Xcode/重装 CLI tools
    public var checkedAt: Date

    public init(id: ID,
                title: String,
                detail: String,
                status: Status,
                remediation: Remediation? = nil,
                checkedAt: Date) {
        self.id = id
        self.title = title
        self.detail = detail
        self.status = status
        self.remediation = remediation
        self.checkedAt = checkedAt
    }
}
public enum Remediation: String, Sendable, Codable { case openXcode, installCommandLineTools, openDeveloperSettings, openWorkbench }

extension DiagnosticCheck.ID {
    var displayName: String {
        switch self {
        case .xcodeInstalled: "Xcode"
        case .commandLineTools: "Command Line Tools"
        case .xcodeAccount: tr("Xcode account", "Account Xcode", "Xcode 账户")
        case .signingIdentity: tr("Signing certificate", "Certificato di firma", "签名证书")
        case .developerMode: tr("Developer Mode", "Modalità sviluppatore", "开发者模式")
        case .wirelessPairing: tr("Wireless pairing", "Abbinamento wireless", "无线配对")
        case .deviceReachability: tr("Connection", "Connessione", "设备连接")
        case .diskSpace: tr("Disk space", "Spazio su disco", "磁盘空间")
        case .profileDirectory: tr("Profiles", "Profili", "描述文件")
        case .quota: tr("Personal Team quota", "Limiti del team personale", "个人团队配额")
        case .network: tr("Network", "Rete", "网络")
        }
    }
}
