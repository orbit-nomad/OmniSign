import Foundation

public struct ProvisioningProfileInfo: Sendable, Codable, Hashable {
    public var name: String                 // "iOS Team Provisioning Profile: com.x.y"
    public var uuid: UUID
    public var teamID: String
    public var teamName: String
    public var appIDName: String
    public var applicationIdentifier: String   // "ABCDE12345.com.example.app"
    public var creationDate: Date
    public var expirationDate: Date
    public var provisionedDeviceUDIDs: [String]
    public var platforms: [String]             // ["iOS", "xrOS", ...]
    public var entitlements: [String: PlistValue]
    public var getTaskAllow: Bool

    public var remaining: TimeInterval { remaining(at: Date()) }
    public var isExpired: Bool { isExpired(at: Date()) }

    public func remaining(at date: Date) -> TimeInterval { expirationDate.timeIntervalSince(date) }
    public func isExpired(at date: Date) -> Bool { remaining(at: date) <= 0 }

    public init(name: String,
                uuid: UUID,
                teamID: String,
                teamName: String,
                appIDName: String,
                applicationIdentifier: String,
                creationDate: Date,
                expirationDate: Date,
                provisionedDeviceUDIDs: [String],
                platforms: [String],
                entitlements: [String: PlistValue],
                getTaskAllow: Bool) {
        self.name = name
        self.uuid = uuid
        self.teamID = teamID
        self.teamName = teamName
        self.appIDName = appIDName
        self.applicationIdentifier = applicationIdentifier
        self.creationDate = creationDate
        self.expirationDate = expirationDate
        self.provisionedDeviceUDIDs = provisionedDeviceUDIDs
        self.platforms = platforms
        self.entitlements = entitlements
        self.getTaskAllow = getTaskAllow
    }
}
public enum PlistValue: Sendable, Codable, Hashable {
    case string(String), bool(Bool), integer(Int), real(Double)
    case date(Date), data(Data), array([PlistValue]), dictionary([String: PlistValue])
    case unknown
}
