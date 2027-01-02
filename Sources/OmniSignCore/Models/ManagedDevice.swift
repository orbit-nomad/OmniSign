import Foundation

public struct ManagedDevice: Sendable, Codable, Identifiable, Hashable {
    public enum Platform: String, Sendable, Codable, CaseIterable {
        case iPhone, iPad, watch
    }
    public enum Transport: String, Sendable, Codable {
        case wired, localNetwork, unknown
        public var isWireless: Bool { self == .localNetwork }
    }

    public var hardwareID: String?
    public var architectures: [String]?
    public var id: UUID
    public var udid: String                 // devicectl identifier / UDID
    public var name: String                 // "小林's iPhone"
    public var platform: Platform
    public var productType: String          // "iPhone17,1"
    public var marketingName: String        // "iPhone 16 Pro"
    public var osVersion: String            // "18.2"
    public var transport: Transport
    public var isPaired: Bool
    public var isDeveloperModeEnabled: Bool?
    public var isLocked: Bool? = nil
    public var lastSeenAt: Date?
    var lastObservedAt: Date?              // includes offline discovery records
    public var companionDeviceID: UUID?     // watch → 配对的 iPhone

    public init(id: UUID = UUID(),
                udid: String,
                name: String,
                platform: Platform,
                productType: String,
                marketingName: String,
                osVersion: String,
                transport: Transport = .unknown,
                isPaired: Bool = false,
                isDeveloperModeEnabled: Bool? = nil,
                lastSeenAt: Date? = nil,
                companionDeviceID: UUID? = nil) {
        self.id = id
        self.udid = udid
        self.name = name
        self.platform = platform
        self.productType = productType
        self.marketingName = marketingName
        self.osVersion = osVersion
        self.transport = transport
        self.isPaired = isPaired
        self.isDeveloperModeEnabled = isDeveloperModeEnabled
        self.lastSeenAt = lastSeenAt
        self.companionDeviceID = companionDeviceID
    }
}

