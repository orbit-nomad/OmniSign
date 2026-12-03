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
