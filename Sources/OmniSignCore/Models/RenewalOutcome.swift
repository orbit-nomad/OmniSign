import Foundation

public struct RenewalOutcome: Sendable, Codable {
    public var phoneReceipt: InstallReceipt?
    public var watchReceipt: InstallReceipt?
    public var appID: UUID
    public var deviceID: UUID
    public var installedVersion: String?
    public var newExpiration: Date
    public var profile: ProvisioningProfileInfo
    public var buildDuration: TimeInterval

    public init(appID: UUID,
                deviceID: UUID,
                installedVersion: String? = nil,
                newExpiration: Date,
                profile: ProvisioningProfileInfo,
                buildDuration: TimeInterval) {
        self.appID = appID
        self.deviceID = deviceID
        self.installedVersion = installedVersion
        self.newExpiration = newExpiration
        self.profile = profile
        self.buildDuration = buildDuration
    }
}

