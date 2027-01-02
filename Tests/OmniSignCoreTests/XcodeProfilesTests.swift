import Foundation
import Testing
@testable import OmniSignCore

@Suite("Xcode profile isolation")
struct XcodeProfilesTests {
    private let targets = [sampleTeamID + ".com.orbitnomad.HabitLoop": samplePhoneUDID,
                           sampleTeamID + ".com.orbitnomad.HabitLoop.watchkitapp": samplePadUDID]

    private func cache(_ temp: TempDirectory) throws -> XcodeProfiles {
        let runner = FakeProcessRunner { command in
            guard command.toolName == "security", let file = command.arguments.last else { throw ProcessError.unexpectedCommand }
            return .success(try Data(contentsOf: URL(fileURLWithPath: file)))
        }
        return try XcodeProfiles(folders: [temp.makeDirectory("Xcode"), temp.makeDirectory("Legacy")],
                                 recovery: temp.url("Recovery"), parser: ProvisioningProfileParser(processRunner: runner))
    }

    private func profile(in folder: URL, bundle: String, team: String = sampleTeamID,
                         developer: Bool = true, devices: [String] = [samplePhoneUDID, samplePadUDID]) throws -> URL {
        let id = UUID().uuidString
        let url = folder.appendingPathComponent(id + ".mobileprovision")
        let bytes = try mutatedProfileData {
            $0["UUID"] = id
            $0["TeamIdentifier"] = [team]
            $0["ProvisionedDevices"] = devices
            $0["Entitlements"] = ["application-identifier": team + "." + bundle, "get-task-allow": developer]
        }
        try bytes.write(to: url)
        return url
    }

    @Test("Only the selected development profiles move and they return even on error or cancellation",
          arguments: ["success", "failure", "cancel"])
    func isolate(_ mode: String) async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let cache = try cache(temp)
        let bundle = "com.orbitnomad.HabitLoop"
        let selected = try [profile(in: cache.folders[0], bundle: bundle),
                            profile(in: cache.folders[1], bundle: bundle + ".watchkitapp")]
        let contents = try selected.map { try Data(contentsOf: $0) }
        let untouched = try [profile(in: cache.folders[0], bundle: bundle + ".dev"),
                             profile(in: cache.folders[0], bundle: bundle, team: "OTHER"),
                             profile(in: cache.folders[0], bundle: bundle, developer: false),
                             profile(in: cache.folders[1], bundle: bundle, devices: ["other"])]
        do {
            let ids = try await cache.withFreshProfiles(team: sampleTeamID, devices: targets) {
                #expect(selected.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
                #expect(untouched.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
                if mode == "failure" { throw RenewalError.codesignFailed("test") }
                if mode == "cancel" { throw CancellationError() }
            }
            #expect(mode == "success")
            #expect(ids == Set(selected.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }))
        } catch is CancellationError {
            #expect(mode == "cancel")
        } catch let error as RenewalError {
            #expect(mode == "failure" && error == .codesignFailed("test"))
        }
        #expect(try selected.map { try Data(contentsOf: $0) } == contents)
    }

    @Test("The signing pipeline restores profiles before deployment and refuses a reused profile",
          arguments: [false, true])
    func signingBuild(reused: Bool) async throws {
        let f = try await makePipelineFixture(isWatchCompanion: true)
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let folder = f.directory.appendingPathComponent("Xcode")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let id = reused ? sampleProfileUUID : UUID()
        let old = folder.appendingPathComponent(id.uuidString + ".mobileprovision")
        let bytes = try mutatedProfileData { $0["UUID"] = id.uuidString }
        try bytes.write(to: old)
        let watchProfile = try profile(in: folder, bundle: f.app.bundleID + ".watchkitapp")
        let base = defaultPipelineHandler(f)
        await f.script.set { command in
            if command.toolName == "security", let file = command.arguments.last,
               URL(fileURLWithPath: file).deletingLastPathComponent().resolvingSymlinksInPath().path ==
                   folder.resolvingSymlinksInPath().path {
                return .success(try Data(contentsOf: URL(fileURLWithPath: file)))
            }
            if command.toolName == "xcodebuild" && command.hasArgument("build") {
                #expect(!FileManager.default.fileExists(atPath: old.path))
                #expect(!FileManager.default.fileExists(atPath: watchProfile.path))
            }
            if command.hasArgument("install") {
                #expect(try Data(contentsOf: old) == bytes)
                #expect(FileManager.default.fileExists(atPath: watchProfile.path))
            }
            return try await base(command)
        }
        let pipeline = SigningPipeline(runner: f.runner, parser: ProvisioningProfileParser(processRunner: f.runner),
                                      policy: .managed, store: f.store, clock: ImmediateClock(), profileFolders: [folder])
        var app = f.app
        app.destination?.watchViaPhone = true
        app.phoneReceipt = InstallReceipt(deviceID: f.device.id, bundleID: app.bundleID, build: "141",
            profile: UUID(), expires: sampleProfileExpiration.addingTimeInterval(-3600), verifiedAt: .now)
        var job = RenewalJob(appID: app.id, deviceID: f.device.id, state: .pending(scheduledAt: .now),
                             createdAt: .now, trigger: .timer)
        job.phoneOnly = true
        if reused {
            await #expect(throws: RenewalError.profileUnchanged) {
                try await pipeline.renew(job, app: app, device: f.device) { _,_ in }
            }
        } else {
            let result = try await pipeline.renew(job, app: app, device: f.device) { _,_ in }
            #expect(result.phoneReceipt?.build == "142")
        }
        #expect(try Data(contentsOf: old) == bytes)
        let commands = await f.runner.commands
        #expect(commands.filter { $0.hasArgument("install") }.count == (reused ? 0 : 1))
        #expect(!commands.contains { $0.hasArgument(samplePadUDID) })
    }

    @Test("Interrupted builds recover on startup without overwriting a replacement from Xcode")
    func interrupted() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let cache = try cache(temp)
        let staged = try temp.makeDirectory("Recovery/0")
        let first = try profile(in: staged, bundle: "com.orbitnomad.HabitLoop")
        let second = try profile(in: staged, bundle: "com.orbitnomad.HabitLoop")
        let saved = try Data(contentsOf: second)
        let replacement = cache.folders[0].appendingPathComponent(second.lastPathComponent)
        let fresh = Data("replacement".utf8)
        try fresh.write(to: replacement)
        try cache.restore()
        try cache.restore()
        #expect(FileManager.default.fileExists(atPath: cache.folders[0].appendingPathComponent(first.lastPathComponent).path))
        #expect(try Data(contentsOf: replacement) == fresh)
        let archived = try FileManager.default.contentsOfDirectory(at: cache.recovery, includingPropertiesForKeys: nil)
        let backup = try #require(archived.first { $0.pathExtension == "previous" })
        #expect(try Data(contentsOf: backup) == saved)
    }

    @Test("Recovery refuses a redirected staging directory")
    func symlink() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let cache = try cache(temp)
        let elsewhere = try temp.makeDirectory("Elsewhere")
        let source = try profile(in: elsewhere, bundle: "com.orbitnomad.HabitLoop")
        _ = try temp.makeDirectory("Recovery")
        try FileManager.default.createSymbolicLink(at: temp.url("Recovery/0"), withDestinationURL: elsewhere)
        #expect(throws: RenewalError.self) { try cache.restore() }
        #expect(FileManager.default.fileExists(atPath: source.path))
    }
}
