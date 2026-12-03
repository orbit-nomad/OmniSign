import Foundation

public struct AppleAccountStatus: Sendable, Codable, Hashable {
    public var teamID: String?
    public var teamName: String?
    public var isSignedIn: Bool
    public var accountKind: AccountKind          // .freePersonal, .paidDeveloper, .unknown
    public var appIDsUsedInLast7Days: Int
    public var maxAppIDsPer7Days: Int            // 10（免费）
    public var activeAppsPerDevice: [UUID: Int]  // deviceID → 已安装 App 数
    public var maxActiveAppsPerDevice: Int       // 3（免费）
    public var lastProvisioningAt: Date?

    public init(teamID: String? = nil,
                teamName: String? = nil,
                isSignedIn: Bool = false,
                accountKind: AccountKind = .unknown,
                appIDsUsedInLast7Days: Int = 0,
                maxAppIDsPer7Days: Int = 10,
                activeAppsPerDevice: [UUID: Int] = [:],
                maxActiveAppsPerDevice: Int = 3,
                lastProvisioningAt: Date? = nil) {
        self.teamID = teamID
        self.teamName = teamName
        self.isSignedIn = isSignedIn
        self.accountKind = accountKind
        self.appIDsUsedInLast7Days = appIDsUsedInLast7Days
        self.maxAppIDsPer7Days = maxAppIDsPer7Days
        self.activeAppsPerDevice = activeAppsPerDevice
        self.maxActiveAppsPerDevice = maxActiveAppsPerDevice
        self.lastProvisioningAt = lastProvisioningAt
    }
}
public enum AccountKind: String, Sendable, Codable { case freePersonal, paidDeveloper, unknown }
