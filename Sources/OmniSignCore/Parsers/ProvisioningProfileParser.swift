import CoreFoundation
import Foundation

public enum ProfileParseError: Error, Equatable {
    case cmsDecodeFailed(String), invalidPlist, missingField(String), teamMismatch
}

public struct ProvisioningProfileParser: Sendable {
    private let runner: any ProcessRunning

    public init(processRunner: any ProcessRunning = LiveProcessRunner()) { runner = processRunner }

    public func parse(contentsOf url: URL) async throws -> ProvisioningProfileInfo {
        try await parse(contentsOf: url, timeout: .seconds(60))
    }

    func parse(contentsOf url: URL, timeout: Duration) async throws -> ProvisioningProfileInfo {
        let result = try await runner.run(Command(executable: URL(fileURLWithPath: "/usr/bin/security"),
                                                   arguments: ["cms", "-D", "-i", url.path], timeout: timeout))
        guard result.exitCode == 0 else {
            throw ProfileParseError.cmsDecodeFailed(String(decoding: result.stderr, as: UTF8.self))
        }
        return try decodePlist(result.stdout)
    }

    public func parseEmbedded(inAppBundle appURL: URL) async throws -> ProvisioningProfileInfo {
        try await parse(contentsOf: appURL.appendingPathComponent("embedded.mobileprovision"))
    }

    public func decodePlist(_ data: Data) throws -> ProvisioningProfileInfo {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let root = plist as? [String: Any] else { throw ProfileParseError.invalidPlist }
        func require<T>(_ key: String) throws -> T {
            guard let value = root[key] as? T else { throw ProfileParseError.missingField(key) }
            return value
        }
        let expiration: Date = try require("ExpirationDate")
        let creation: Date = try require("CreationDate")
        let uuidString: String = try require("UUID")
        guard let uuid = UUID(uuidString: uuidString) else { throw ProfileParseError.invalidPlist }
        let teams: [String] = try require("TeamIdentifier")
        guard let team = teams.first, !team.isEmpty else { throw ProfileParseError.missingField("TeamIdentifier") }
        let entitlements: [String: Any] = try require("Entitlements")
        guard let identifier = entitlements["application-identifier"] as? String else {
            throw ProfileParseError.missingField("application-identifier")
        }
        guard identifier.hasPrefix(team + "."),
              (entitlements["com.apple.developer.team-identifier"] as? String ?? team) == team else {
            throw ProfileParseError.teamMismatch
        }
        return ProvisioningProfileInfo(name: try require("Name"), uuid: uuid, teamID: team,
            teamName: root["TeamName"] as? String ?? "", appIDName: root["AppIDName"] as? String ?? "",
            applicationIdentifier: identifier, creationDate: creation, expirationDate: expiration,
            provisionedDeviceUDIDs: root["ProvisionedDevices"] as? [String] ?? [],
            platforms: (root["Platform"] ?? root["Platforms"]) as? [String] ?? [],
            entitlements: entitlements.mapValues(Self.decodeValue),
            getTaskAllow: entitlements["get-task-allow"] as? Bool ?? false)
    }

    private static func decodeValue(_ value: Any) -> PlistValue {
        switch value {
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
            if ["f", "d"].contains(String(cString: number.objCType)) { return .real(number.doubleValue) }
            return .integer(number.intValue)
        case let value as String: return .string(value)
        case let value as Date: return .date(value)
        case let value as Data: return .data(value)
        case let value as [Any]: return .array(value.map(decodeValue))
        case let value as [String: Any]: return .dictionary(value.mapValues(decodeValue))
        default: return .unknown
        }
    }
}
