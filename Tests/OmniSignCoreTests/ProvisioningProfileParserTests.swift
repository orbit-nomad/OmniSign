import Foundation
import Testing
@testable import OmniSignCore

@Suite("ProvisioningProfileParser")
struct ProvisioningProfileParserTests {

    @Test("Parses ExpirationDate, team, App ID, UUID, devices, entitlements")
    func profileParsingExtractsExpirationTeamAndDevices() async throws {
        let data = try Fixtures.profilePlist()
        let runner = FakeProcessRunner(results: [CommandResult.success(data)])
        let parser = ProvisioningProfileParser(processRunner: runner)

        let info = try await parser.parse(contentsOf: try Fixtures.url("profile-sample", "plist"))

        #expect(info.name == "iOS Team Provisioning Profile: com.orbitnomad.HabitLoop")
        #expect(info.uuid == sampleProfileUUID)
        #expect(info.teamID == sampleTeamID)
        #expect(info.teamName == "Orbit Nomad (Personal Team)")
        #expect(info.appIDName == "XC com orbitnomad HabitLoop")
        #expect(info.applicationIdentifier == "AB12CD34EF.com.orbitnomad.HabitLoop")
        #expect(info.creationDate == sampleProfileCreation)
        #expect(info.expirationDate == sampleProfileExpiration)
        #expect(info.provisionedDeviceUDIDs == [samplePhoneUDID, samplePadUDID])
        #expect(info.platforms == ["iOS"])
        #expect(info.getTaskAllow)
        #expect(info.entitlements["application-identifier"] == .string("AB12CD34EF.com.orbitnomad.HabitLoop"))
        #expect(info.entitlements["com.apple.developer.team-identifier"] == .string(sampleTeamID))
        #expect(info.entitlements["get-task-allow"] == .bool(true))
        #expect(info.entitlements["keychain-access-groups"] == .array([.string("AB12CD34EF.*")]))
        #expect(abs(info.remaining - sampleProfileExpiration.timeIntervalSinceNow) < 5)
    }

    @Test("decodePlist is a pure parser and does not touch the runner")
    func decodePlistDirectly() throws {
        let parser = ProvisioningProfileParser(processRunner: FakeProcessRunner())
        let info = try parser.decodePlist(try Fixtures.profilePlist())
        #expect(info.teamID == sampleTeamID)
        #expect(info.expirationDate == sampleProfileExpiration)
    }

    @Test("parseEmbedded reads embedded.mobileprovision from an app bundle")
    func parseEmbeddedInAppBundle() async throws {
        let directory = try TempDirectory()
        defer { directory.remove() }
        let appURL = directory.url("HabitLoop.app")
        try makeAppBundle(at: appURL, bundleID: "com.orbitnomad.HabitLoop")
        let runner = FakeProcessRunner(results: [CommandResult.success(try Fixtures.profilePlist())])
        let parser = ProvisioningProfileParser(processRunner: runner)

        _ = try await parser.parseEmbedded(inAppBundle: appURL)

        let commands = await runner.commands
        #expect(commands.count == 1)
        #expect(commands[0].executable.path == "/usr/bin/security")
        #expect(commands[0].arguments.prefix(3) == ["cms", "-D", "-i"])
        #expect(commands[0].arguments.last?.hasSuffix("embedded.mobileprovision") == true)
    }

    @Test("A failing CMS decode throws cmsDecodeFailed with stderr")
    func malformedCMSDecodeThrows() async throws {
        let runner = FakeProcessRunner(results: [CommandResult.failure("Unable to decode CMS payload", exitCode: 1)])
        let parser = ProvisioningProfileParser(processRunner: runner)

        do {
            _ = try await parser.parse(contentsOf: URL(fileURLWithPath: "/tmp/broken.mobileprovision"))
            Issue.record("Expected cmsDecodeFailed")
        } catch let error as ProfileParseError {
            guard case .cmsDecodeFailed(let message) = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
            #expect(message.contains("Unable to decode CMS payload"))
        }
    }

    @Test("Non-plist data throws invalidPlist")
    func invalidPlistDataThrows() {
        let parser = ProvisioningProfileParser(processRunner: FakeProcessRunner())
        do {
            _ = try parser.decodePlist(Data("this is not a property list".utf8))
            Issue.record("Expected invalidPlist")
        } catch let error as ProfileParseError {
            #expect(error == .invalidPlist)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("Top-level array is rejected as invalidPlist")
    func nonDictionaryRootThrows() throws {
        let data = try PropertyListSerialization.data(fromPropertyList: ["a", "b"], format: .xml, options: 0)
        let parser = ProvisioningProfileParser(processRunner: FakeProcessRunner())
        do {
            _ = try parser.decodePlist(data)
            Issue.record("Expected invalidPlist")
        } catch let error as ProfileParseError {
            #expect(error == .invalidPlist)
        }
    }

    @Test("Missing required fields throw missingField")
    func missingFieldsThrow() throws {
        let cases: [(String, (inout [String: Any]) -> Void)] = [
            ("ExpirationDate", { $0.removeValue(forKey: "ExpirationDate") }),
            ("CreationDate", { $0.removeValue(forKey: "CreationDate") }),
            ("UUID", { $0.removeValue(forKey: "UUID") }),
            ("TeamIdentifier", { $0["TeamIdentifier"] = [String]() }),
            ("Name", { $0.removeValue(forKey: "Name") }),
            ("Entitlements", { $0.removeValue(forKey: "Entitlements") }),
        ]
        let parser = ProvisioningProfileParser(processRunner: FakeProcessRunner())
        for (field, mutate) in cases {
            let data = try mutatedProfileData(mutate)
            do {
                _ = try parser.decodePlist(data)
                Issue.record("Expected missingField(\(field))")
            } catch let error as ProfileParseError {
                #expect(error == .missingField(field), "field \(field) produced \(error)")
            }
        }
    }

    @Test("Missing application-identifier entitlement throws missingField")
    func missingApplicationIdentifierThrows() throws {
        let data = try mutatedProfileData { root in
            var entitlements = root["Entitlements"] as! [String: Any]
            entitlements.removeValue(forKey: "application-identifier")
            root["Entitlements"] = entitlements
        }
        let parser = ProvisioningProfileParser(processRunner: FakeProcessRunner())
        do {
            _ = try parser.decodePlist(data)
            Issue.record("Expected missingField")
        } catch let error as ProfileParseError {
            #expect(error == .missingField("application-identifier"))
        }
    }

    @Test("Team prefix mismatch throws teamMismatch")
    func teamMismatchThrows() throws {
        let data = try mutatedProfileData { root in
            var entitlements = root["Entitlements"] as! [String: Any]
            entitlements["application-identifier"] = "OTHER99999.com.orbitnomad.HabitLoop"
            root["Entitlements"] = entitlements
        }
        let parser = ProvisioningProfileParser(processRunner: FakeProcessRunner())
        do {
            _ = try parser.decodePlist(data)
            Issue.record("Expected teamMismatch")
        } catch let error as ProfileParseError {
            #expect(error == .teamMismatch)
        }
    }

    @Test("Team identifier entitlement mismatch throws teamMismatch")
    func entitlementTeamMismatchThrows() throws {
        let data = try mutatedProfileData { root in
            var entitlements = root["Entitlements"] as! [String: Any]
            entitlements["com.apple.developer.team-identifier"] = "OTHER99999"
            root["Entitlements"] = entitlements
        }
        let parser = ProvisioningProfileParser(processRunner: FakeProcessRunner())
        do {
            _ = try parser.decodePlist(data)
            Issue.record("Expected teamMismatch")
        } catch let error as ProfileParseError {
            #expect(error == .teamMismatch)
        }
    }

    @Test("Malformed UUID throws invalidPlist")
    func malformedUUIDThrows() throws {
        let data = try mutatedProfileData { $0["UUID"] = "not-a-uuid" }
        let parser = ProvisioningProfileParser(processRunner: FakeProcessRunner())
        do {
            _ = try parser.decodePlist(data)
            Issue.record("Expected invalidPlist")
        } catch let error as ProfileParseError {
            #expect(error == .invalidPlist)
        }
    }

    @Test("Optional fields fall back safely")
    func optionalFieldsFallBackSafely() throws {
        let data = try mutatedProfileData { root in
            root.removeValue(forKey: "TeamName")
            root.removeValue(forKey: "AppIDName")
            root.removeValue(forKey: "ProvisionedDevices")
            root.removeValue(forKey: "Platform")
        }
        let info = try ProvisioningProfileParser(processRunner: FakeProcessRunner()).decodePlist(data)
        #expect(info.teamName == "")
        #expect(info.appIDName == "")
        #expect(info.provisionedDeviceUDIDs.isEmpty)
        #expect(info.platforms.isEmpty)
        #expect(info.getTaskAllow)
    }

    @Test("Platforms singular key and missing get-task-allow are tolerated")
    func alternatePlatformKeyAndMissingGetTaskAllow() throws {
        let data = try mutatedProfileData { root in
            root.removeValue(forKey: "Platform")
            root["Platforms"] = ["iOS", "xrOS"]
            var entitlements = root["Entitlements"] as! [String: Any]
            entitlements.removeValue(forKey: "get-task-allow")
            root["Entitlements"] = entitlements
        }
        let info = try ProvisioningProfileParser(processRunner: FakeProcessRunner()).decodePlist(data)
        #expect(info.platforms == ["iOS", "xrOS"])
        #expect(info.getTaskAllow == false)
    }

    @Test("PlistValue decodes bool, integer, real, date, data, array and dictionary")
    func plistValueDecoding() throws {
        let extraDate = Date(timeIntervalSince1970: 1_700_000_000)
        let extraData = Data([0x01, 0x02, 0x03])
        let data = try mutatedProfileData { root in
            var entitlements = root["Entitlements"] as! [String: Any]
            entitlements["integer-value"] = 7
            entitlements["real-value"] = 0.5
            entitlements["date-value"] = extraDate
            entitlements["data-value"] = extraData
            entitlements["nested"] = ["flag": true, "list": [1, "two"]]
            root["Entitlements"] = entitlements
        }
        let info = try ProvisioningProfileParser(processRunner: FakeProcessRunner()).decodePlist(data)
        #expect(info.entitlements["integer-value"] == .integer(7))
        #expect(info.entitlements["real-value"] == .real(0.5))
        #expect(info.entitlements["date-value"] == .date(extraDate))
        #expect(info.entitlements["data-value"] == .data(extraData))
        #expect(info.entitlements["nested"] == .dictionary([
            "flag": .bool(true),
            "list": .array([.integer(1), .string("two")]),
        ]))
    }

    @Test("Expired profile reports isExpired and negative remaining")
    func expiredProfile() {
        let expired = makeProfile(expirationDate: Date(timeIntervalSinceNow: -60))
        #expect(expired.isExpired)
        #expect(expired.remaining < 0)
    }
}
