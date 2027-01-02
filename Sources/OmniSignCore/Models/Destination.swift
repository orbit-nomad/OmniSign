import Foundation

public struct Destination: Sendable, Codable, Hashable {
    public var deviceID: UUID
    public var watchID: UUID?
    public var watchBundleID: String?
    public var requireWorkout: Bool
    public var automatic: Bool
    public var watchViaPhone: Bool?
    public var syncWatchViaPhone: Bool { automatic && watchID != nil && watchViaPhone == true }

    public init(deviceID: UUID, watchID: UUID? = nil, watchBundleID: String? = nil,
                requireWorkout: Bool = false, automatic: Bool = false) {
        self.deviceID = deviceID
        self.watchID = watchID
        self.watchBundleID = watchBundleID
        self.requireWorkout = requireWorkout
        self.automatic = automatic
    }
}

public struct InstallReceipt: Codable, Hashable, Sendable {
    public let deviceID: UUID
    public let bundleID: String
    public let build: String
    public let profile: UUID
    public let expires: Date
    public let verifiedAt: Date
}

public extension SignedApp {
    func matches(_ device: ManagedDevice, demo: Bool) -> Bool {
        guard device.platform == platform else { return false }
        return demo || destination?.deviceID == device.id
    }

    var firstExpiry: Date? {
        [phoneReceipt?.expires, watchReceipt?.expires].compactMap { $0 }.min() ?? expirationDate
    }

    var verificationLabel: String {
        if isWatchCompanion, phoneReceipt != nil, needsVerification {
            if destination?.syncWatchViaPhone == true { return "通过 iPhone 更新手表" }
            return "手表待验证"
        }
        return "待验证"
    }

    var usesPhoneExpiry: Bool { destination?.syncWatchViaPhone == true && phoneReceipt != nil }
    var renewalExpiry: Date? {
        destination?.syncWatchViaPhone == true ? phoneReceipt?.expires : firstExpiry
    }

    /// Changing renewal preferences must not discard the verified install or its history.
    mutating func applyPreferences(from candidate: SignedApp) -> Bool {
        guard var target = destination, let next = candidate.destination,
              bundleID == candidate.bundleID, teamID == candidate.teamID, scheme == candidate.scheme,
              configuration == candidate.configuration, projectPath == candidate.projectPath,
              platform == candidate.platform, isWatchCompanion == candidate.isWatchCompanion else { return false }
        target.automatic = next.automatic
        target.watchViaPhone = next.watchViaPhone
        guard target == next else { return false }
        destination = target
        displayName = candidate.displayName
        return true
    }

    var needsVerification: Bool {
        verificationPending == true || destination == nil || phoneReceipt == nil ||
          (isWatchCompanion && (watchReceipt == nil || watchReceipt?.build != phoneReceipt?.build))
    }
}
