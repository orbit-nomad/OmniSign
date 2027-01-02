import Foundation

public struct SignedApp: Sendable, Codable, Identifiable, Hashable {
    public var verificationPending: Bool?
    public var destination: Destination?
    public var phoneReceipt: InstallReceipt?
    public var watchReceipt: InstallReceipt?
    public var id: UUID
    public var bundleID: String
    public var displayName: String
    public var projectPath: String          // .xcodeproj / .xcworkspace 绝对路径
    public var scheme: String
    public var configuration: String        // 默认 "Release"
    public var platform: ManagedDevice.Platform
    public var teamID: String?
    public var profileUUID: UUID?           // 最近一次解析到的 profile
    public var installedVersion: String?
    public var installedAt: Date?
    public var deviceExpirations: [UUID: Date]? = nil
    public var expirationDate: Date?        // 设备侧权威过期时间
    public var isWatchCompanion: Bool       // watch app 内嵌在 iPhone 包内

    public init(id: UUID = UUID(),
                bundleID: String,
                displayName: String,
                projectPath: String,
                scheme: String,
                configuration: String = "Release",
                platform: ManagedDevice.Platform,
                teamID: String? = nil,
                profileUUID: UUID? = nil,
                installedVersion: String? = nil,
                installedAt: Date? = nil,
                expirationDate: Date? = nil,
                isWatchCompanion: Bool = false) {
        self.id = id
        self.bundleID = bundleID
        self.displayName = displayName
        self.projectPath = projectPath
        self.scheme = scheme
        self.configuration = configuration
        self.platform = platform
        self.teamID = teamID
        self.profileUUID = profileUUID
        self.installedVersion = installedVersion
        self.installedAt = installedAt
        self.expirationDate = expirationDate
        self.isWatchCompanion = isWatchCompanion
    }
}

