import Foundation

public struct Notice: Sendable, Codable, Identifiable, Hashable {
    public enum Kind: String, Sendable, Codable { case info, success, warning, error, action }
    public enum Action: Sendable, Codable, Hashable {
        case renewAll, renewApp(UUID), openWorkbench, openXcode
        case openDeveloperSettings, retryJob(UUID), dismiss
    }
    public var id: UUID
    public var kind: Kind
    public var title: String          // 已本地化
    public var body: String?
    public var actions: [Action]
    public var dedupeKey: String      // 同 key 只保留最新一条，避免刷屏
    public var createdAt: Date
    public var expiresAt: Date?

    public init(id: UUID = UUID(),
                kind: Kind,
                title: String,
                body: String? = nil,
                actions: [Action],
                dedupeKey: String,
                createdAt: Date = Date(),
                expiresAt: Date? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.actions = actions
        self.dedupeKey = dedupeKey
        self.createdAt = createdAt
        self.expiresAt = expiresAt
    }
}

