import Foundation
import Testing
@testable import OmniSignCore

@Suite("Managed renewals")
struct ManagedRenewalTests {
    @Test("Choosing a phone and watch leaves automatic renewal and indirect delivery off by default")
    func optIn() throws {
        let target = Destination(deviceID: UUID(), watchID: UUID())
        let restored = try JSONDecoder().decode(Destination.self, from: JSONEncoder().encode(target))
        #expect(!restored.automatic)
        #expect(!restored.syncWatchViaPhone)
    }

    private func run(_ fixture: PipelineFixture, _ app: SignedApp, automatic: Bool = false) async throws -> RenewalOutcome {
        let job = RenewalJob(appID: app.id, deviceID: fixture.device.id, state: .pending(scheduledAt: .now),
                             createdAt: .now, trigger: automatic ? .timer : .manual)
        return try await fixture.pipeline.renew(job, app: app, device: fixture.device) { _,_ in }
    }

    @Test("A new phone receipt confirms reachability even while Watch verification is pending")
    func freshPhoneReceipt() async throws {
        let f = try await makeSchedulerFixture(policy: .managed)
        await f.backend.setOffline(true)
        await f.scheduler.start()
        var app = f.app
        app.isWatchCompanion = true
        app.destination?.watchID = UUID()
        app.destination?.watchViaPhone = true
        #expect(await f.scheduler.replaceApps([app]))
        let now = await f.clock.now
        await f.backend.setVerifiedPhone(InstallReceipt(deviceID: f.device.id, bundleID: app.bundleID,
            build: "7", profile: UUID(), expires: now.addingTimeInterval(7 * 86400), verifiedAt: now))

        await f.scheduler.evaluate(trigger: .timer)
        let fresh = await f.scheduler.snapshot()
        #expect(fresh.apps.first?.verificationPending == true)
        #expect(fresh.devices.first?.lastSeenAt == now)
        await f.clock.advance(by: .seconds(1))
        await f.scheduler.evaluate(trigger: .timer)
        #expect(await f.scheduler.snapshot().devices.first?.lastSeenAt == nil)
        await finishScheduler(f)
    }

    @Test("Managed renewals check every four hours and only start below 72 hours")
    func managedCadence() async throws {
        let f = try await makeSchedulerFixture(expirationOffset: 72 * 3600, policy: .managed)
        await f.scheduler.start()
        let before = await f.scheduler.snapshot()
        #expect(before.jobs.isEmpty)
        let checked = try #require(before.lastEvaluationAt)
        #expect(before.nextEvaluationAt == checked.addingTimeInterval(4 * 3600))
        await f.clock.advance(by: .seconds(1))
        await f.scheduler.evaluate(trigger: .timer)
        #expect(await eventually { await f.backend.renewCallCount == 1 })
        await finishScheduler(f)
    }

    @Test("A profile from another team or bundle is not adopted during discovery")
    func inspectExisting() async throws {
        let f = try await makePipelineFixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let directory = f.directory.appendingPathComponent("Profiles")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try f.profileData.write(to: directory.appendingPathComponent(sampleProfileUUID.uuidString + ".mobileprovision"))
        await f.script.set(defaultPipelineHandler(f))
        let session = DeviceSession(device: f.device, bundle: f.app.bundleID, runner: f.runner, clock: ImmediateClock())
        let valid = try await session.observe(team: sampleTeamID, previous: nil, directory: directory)
        #expect(valid?.build == "141")
        #expect(valid?.expires == sampleProfileExpiration)
        #expect(try await session.observe(team: "OTHER", previous: nil, directory: directory) == nil)
        #expect(await !f.runner.commands.contains { $0.hasArgument("build") || $0.hasArgument("install") })
    }

    @Test("Automatic phone delivery keeps the verified receipt and follows the iPhone's 72-hour threshold")
    func viaPhoneSchedule() async throws {
        let f = try await makeSchedulerFixture(policy: .managed)
        await f.scheduler.start()
        let now = await f.clock.now
        var app = f.app
        app.isWatchCompanion = true
        app.verificationPending = true
        app.destination?.watchID = stableID(samplePadUDID)
        app.destination?.watchBundleID = app.bundleID + ".watchkitapp"
        app.destination?.automatic = false
        app.phoneReceipt = InstallReceipt(deviceID: f.device.id, bundleID: app.bundleID, build: "141",
            profile: UUID(), expires: now.addingTimeInterval(72 * 3600), verifiedAt: now)
        app.deviceExpirations = [f.device.id: now]
        var candidate = app
        candidate.id = UUID()
        candidate.phoneReceipt = nil
        candidate.destination?.automatic = true
        candidate.destination?.watchViaPhone = true
        let accepted = app.applyPreferences(from: candidate)
        #expect(accepted)
        #expect(app.id == f.app.id && app.phoneReceipt?.build == "141")
        candidate.destination?.deviceID = UUID()
        let changedDevice = app.applyPreferences(from: candidate)
        #expect(!changedDevice)
        #expect(await f.scheduler.replaceApps([app]))
        await f.scheduler.evaluate(trigger: .timer)
        #expect(await f.backend.renewCallCount == 0)
        await f.backend.setFailure(.appInUse)
        await f.clock.advance(by: .seconds(1))
        await f.scheduler.evaluate(trigger: .timer)
        #expect(await eventually {
            let job = await f.scheduler.snapshot().jobs.first
            if case .failed(_, .appInUse, .some) = job?.state {
                return job?.isPhoneOnly == true && job?.trigger != .manual
            }
            return false
        })
        await finishScheduler(f)
    }

    @Test("When iOS handles delivery, an offline Watch is validated locally against its last confirmed pairing",
          arguments: ["paired", "mismatch", "unpaired", "removed"])
    func viaPhoneInstall(_ mode: String) async throws {
        let f = try await makePipelineFixture(allBundleIDs: mode == "removed" ? [] : ["com.orbitnomad.HabitLoop"],
                                              isWatchCompanion: true)
        defer { try? FileManager.default.removeItem(at: f.directory) }
        var app = f.app
        app.destination?.watchViaPhone = true
        app.phoneReceipt = InstallReceipt(deviceID: f.device.id, bundleID: app.bundleID, build: "141",
            profile: UUID(), expires: sampleProfileExpiration.addingTimeInterval(-3600), verifiedAt: .now)
        var watch = makeDevice(udid: samplePadUDID, platform: .watch, lastSeenAt: nil,
                               companionDeviceID: mode == "mismatch" ? UUID() : f.device.id)
        watch.hardwareID = samplePadUDID
        try await f.store.saveSnapshot(SchedulerSnapshot(devices: [f.device, watch], apps: [app]))
        let base = defaultPipelineHandler(f)
        await f.script.set { command in
            if command.hasArgument("devices") {
                if mode == "unpaired" {
                    return .success(Data("""
                    {"result":{"devices":[{"identifier":"\(samplePadUDID)","hardwareProperties":{"productType":"Watch4,5"},"connectionProperties":{"pairingState":"unpaired"}}]}}
                    """.utf8))
                }
                return .success(Data(#"{"result":{"devices":[]}}"#.utf8))
            }
            return try await base(command)
        }
        var job = RenewalJob(appID: app.id, deviceID: f.device.id, state: .pending(scheduledAt: .now),
                             createdAt: .now, trigger: .timer)
        job.phoneOnly = true
        if mode == "paired" {
            let result = try await f.pipeline.renew(job, app: app, device: f.device) { _,_ in }
            #expect(result.phoneReceipt?.build == "142")
            #expect(result.watchReceipt == nil)
        } else {
            await #expect(throws: RenewalError.self) {
                try await f.pipeline.renew(job, app: app, device: f.device) { _,_ in }
            }
        }
        let commands = await f.runner.commands
        #expect(!commands.contains { $0.hasArgument(samplePadUDID) })
        #expect(commands.filter { $0.hasArgument("install") }.count == (mode == "paired" ? 1 : 0))
    }

    @Test("An unknown device, a missing binding and manual-only apps never start an automatic build",
          arguments: ["different", "missing", "manual"])
    func devicePin(_ mode: String) async throws {
        let fixture = try await makePipelineFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        var app = fixture.app
        switch mode {
        case "different": app.destination?.deviceID = UUID()
        case "missing": app.destination = nil
        default: app.destination?.automatic = false
        }
        await #expect(throws: RenewalError.self) { try await run(fixture, app, automatic: true) }
        #expect(await fixture.runner.commands.isEmpty)
    }

    @Test("An active process in the selected container protects both devices", arguments: [false, true])
    func appRunning(watch: Bool) async throws {
        let f = try await makePipelineFixture(isWatchCompanion: true)
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let base = defaultPipelineHandler(f)
        await f.script.set { command in
            if command.hasArgument("processes") && command.hasArgument(watch ? samplePadUDID : samplePhoneUDID) {
                let bundle = watch ? f.app.bundleID + ".watchkitapp" : f.app.bundleID
                return .success(Data("""
                {"result":{"runningProcesses":[{"executable":"file:///var/containers/Bundle/Application/TEST/\(bundle).app/App"}]}}
                """.utf8))
            }
            return try await base(command)
        }
        await #expect(throws: RenewalError.appInUse) { try await run(f, f.app) }
        #expect(await !f.runner.commands.contains { $0.hasArgument("build") || $0.hasArgument("install") })
    }

    @Test("A missing HealthKit capability or an unchanged expiry prevents both transfers", arguments: [false, true])
    func preflight(workout: Bool) async throws {
        let f = try await makePipelineFixture(isWatchCompanion: true)
        defer { try? FileManager.default.removeItem(at: f.directory) }
        await f.script.set(defaultPipelineHandler(f))
        var app = f.app
        app.destination?.requireWorkout = workout
        if !workout { app.expirationDate = sampleProfileExpiration }
        do {
            _ = try await run(f, app)
            Issue.record("Expected preflight to stop the renewal")
        } catch let error as RenewalError {
            if workout {
                guard case .verificationFailed(let detail) = error else { throw error }
                #expect(detail.contains("HealthKit"))
            } else { #expect(error == .profileUnchanged) }
        }
        #expect(await !f.runner.commands.contains { $0.hasArgument("install") })
    }

    @Test("An iPhone-only attempt does not retry or take over future scheduled renewals")
    func oneShot() async throws {
        let f = try await makeSchedulerFixture(expirationOffset: 4 * 86400, policy: .managed)
        await f.scheduler.start()
        var app = f.app
        app.isWatchCompanion = true
        app.destination?.watchID = stableID(samplePadUDID)
        app.destination?.watchBundleID = app.bundleID + ".watchkitapp"
        #expect(await f.scheduler.replaceApps([app]))
        await f.backend.setFailure(.profileUnchanged)
        await f.scheduler.renew(appID: app.id, deviceID: f.device.id, phoneOnly: true)
        #expect(await eventually {
            let job = await f.scheduler.snapshot().jobs.first
            if case .failed(_, .profileUnchanged, nil) = job?.state { return job?.isPhoneOnly == true }
            return false
        })
        await f.backend.setFailure(nil)
        await f.clock.advance(by: .seconds(2 * 86400))
        await f.scheduler.evaluate(trigger: .timer)
        #expect(await eventually { await f.backend.renewCallCount == 2 })
        let latest = await f.scheduler.snapshot().jobs.first
        #expect(latest?.isPhoneOnly == false)
        #expect(latest?.trigger != .manual)
        await finishScheduler(f)
    }

    @Test("An explicit iPhone renewal verifies the embedded app without contacting a locked Watch")
    func phoneOnly() async throws {
        let f = try await makePipelineFixture(isWatchCompanion: true)
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let base = defaultPipelineHandler(f)
        await f.script.set { command in
            if command.hasArgument("devices") {
                return .success(Data("""
                {"result":{"devices":[{"identifier":"\(samplePadUDID)","hardwareProperties":{"udid":"\(samplePadUDID)","productType":"Watch4,5"},"deviceProperties":{"isLocked":true},"connectionProperties":{"pairingState":"paired","tunnelState":"disconnected","companionDeviceIdentifier":"\(samplePhoneUDID)"}}]}}
                """.utf8))
            }
            return try await base(command)
        }
        await #expect(throws: RenewalError.deviceLocked) { try await run(f, f.app) }
        var job = RenewalJob(appID: f.app.id, deviceID: f.device.id, state: .pending(scheduledAt: .now),
                             createdAt: .now, trigger: .manual)
        job.phoneOnly = true
        let recorder = ProgressRecorder()
        var app = f.app
        app.phoneReceipt = InstallReceipt(deviceID: f.device.id, bundleID: app.bundleID, build: "141",
            profile: UUID(), expires: sampleProfileExpiration.addingTimeInterval(-3600), verifiedAt: .now)
        let outcome = try await f.pipeline.renew(job, app: app, device: f.device) { recorder.record($0, $1) }
        #expect(outcome.phoneReceipt?.build == "142")
        #expect(outcome.watchReceipt == nil)
        #expect(try await f.store.receipt(appID: f.app.id, deviceID: stableID(samplePadUDID)) == nil)
        #expect(!recorder.events.contains { $0.stage == .watchSync })
        let commands = await f.runner.commands
        #expect(commands.contains { $0.toolName == "codesign" && $0.arguments.last?.hasSuffix("Companion.app") == true })
        #expect(!commands.contains { $0.hasArgument(samplePadUDID) })
        #expect(commands.filter { $0.hasArgument("install") && $0.hasArgument(samplePhoneUDID) }.count == 1)
    }

    @Test("An iPhone-only job cannot bypass a signature check, reuse the same expiry or run unattended",
          arguments: ["workout", "profile", "unobserved", "timer"])
    func phoneOnlySafety(_ reason: String) async throws {
        let f = try await makePipelineFixture(isWatchCompanion: true)
        defer { try? FileManager.default.removeItem(at: f.directory) }
        await f.script.set(defaultPipelineHandler(f))
        var app = f.app
        app.destination?.requireWorkout = reason == "workout"
        if reason == "profile" {
            app.phoneReceipt = InstallReceipt(deviceID: f.device.id, bundleID: app.bundleID, build: "141",
                profile: sampleProfileUUID, expires: sampleProfileExpiration, verifiedAt: .now)
        }
        var job = RenewalJob(appID: app.id, deviceID: f.device.id, state: .pending(scheduledAt: .now),
                             createdAt: .now, trigger: reason == "timer" ? .timer : .manual)
        job.phoneOnly = true
        do {
            _ = try await f.pipeline.renew(job, app: app, device: f.device) { _,_ in }
            Issue.record("Unexpected iPhone deployment")
        } catch let error as RenewalError {
            switch reason {
            case "workout":
                guard case .verificationFailed(let detail) = error else { throw error }
                #expect(detail.contains("HealthKit"))
            case "profile", "unobserved": #expect(error == .profileUnchanged)
            default: #expect(error == .configurationInvalid("iPhone"))
            }
        }
        #expect(await !f.runner.commands.contains { $0.hasArgument("install") || $0.hasArgument(samplePadUDID) })
    }

    @Test("A Watch with no matching profile cannot produce a success or a second transfer on iOS")
    func resumeWatch() async throws {
        let f = try await makePipelineFixture(isWatchCompanion: true)
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let base = defaultPipelineHandler(f)
        await f.script.set { command in
            if command.hasArgument("profile") && command.hasArgument(samplePadUDID) {
                return .success(Data(#"{"result":{"provisioningProfiles":[]}}"#.utf8))
            }
            return try await base(command)
        }
        await #expect(throws: RenewalError.self) { try await run(f, f.app) }
        let phone = try #require(try await f.store.receipt(appID: f.app.id, deviceID: f.device.id))
        #expect(try await f.store.receipt(appID: f.app.id, deviceID: stableID(samplePadUDID)) == nil)
        var app = f.app
        app.phoneReceipt = phone
        await f.script.set { command in
            if command.hasArgument("apps") && command.hasArgument(samplePhoneUDID) {
                return .success(try appsInventoryJSON(bundleIDs: [f.app.bundleID], build: "142"))
            }
            return try await base(command)
        }
        let result = try await run(f, app)
        #expect(result.watchReceipt?.build == phone.build)
        let commands = await f.runner.commands
        #expect(commands.filter { $0.hasArgument("install") && $0.hasArgument(samplePhoneUDID) }.count == 1)
        #expect(commands.filter { $0.hasArgument("build") }.count == 1)
    }

    @Test("Automatic renewal cannot bring back an app that the owner removed")
    func uninstalled() async throws {
        let f = try await makePipelineFixture(allBundleIDs: [])
        defer { try? FileManager.default.removeItem(at: f.directory) }
        await f.script.set(defaultPipelineHandler(f))
        await #expect(throws: RenewalError.self) { try await run(f, f.app, automatic: true) }
        #expect(await !f.runner.commands.contains { $0.hasArgument("build") || $0.hasArgument("install") })
    }

    @Test("A changed hardware identifier never passes provisioning checks")
    func deviceNotInProfile() async throws {
        let profile = try mutatedProfileData { $0["ProvisionedDevices"] = [samplePadUDID] }
        let f = try await makePipelineFixture(profileData: profile)
        defer { try? FileManager.default.removeItem(at: f.directory) }
        await f.script.set(defaultPipelineHandler(f))
        await #expect(throws: RenewalError.self) { try await run(f, f.app) }
        #expect(await !f.runner.commands.contains { $0.hasArgument("install") })
    }

    @Test("Run configuration and companion discovery follow the selected scheme, not the Release default")
    func schemeSelection() async throws {
        let folder = try TempDirectory()
        defer { folder.remove() }
        let project = try folder.makeDirectory("Demo.xcodeproj")
        let schemes = try folder.makeDirectory("Demo.xcodeproj/xcshareddata/xcschemes")
        try #"<Scheme><LaunchAction buildConfiguration="Production"/><ArchiveAction buildConfiguration="Release"/></Scheme>"#
            .write(to: schemes.appendingPathComponent("Demo Pro.xcscheme"), atomically: true, encoding: .utf8)
        let scheme = try #require(XcodeProjectSettings.sharedSchemes(in: project).first)
        #expect(scheme.name == "Demo Pro")
        #expect(scheme.configuration == "Production")
        let phone = #"[{"buildSettings":{"PLATFORM_NAME":"iphoneos","FULL_PRODUCT_NAME":"Demo.app","DEVELOPMENT_TEAM":"TEST","PRODUCT_BUNDLE_IDENTIFIER":"org.demo.pro","INFOPLIST_KEY_CFBundleDisplayName":"Demo Pro","MARKETING_VERSION":"1.0","CURRENT_PROJECT_VERSION":"2"}}]"#
        let targets = """
        [{"buildSettings":{"PLATFORM_NAME":"watchos","DEVELOPMENT_TEAM":"TEST","FULL_PRODUCT_NAME":"Different.app",
                           "INFOPLIST_KEY_WKCompanionAppBundleIdentifier":"org.demo.dev","PRODUCT_BUNDLE_IDENTIFIER":"org.demo.dev.watch"}},
         {"buildSettings":{"PLATFORM_NAME":"watchos","DEVELOPMENT_TEAM":"TEST","FULL_PRODUCT_NAME":"DemoWatch.app",
                           "INFOPLIST_KEY_WKCompanionAppBundleIdentifier":"org.demo.pro","PRODUCT_BUNDLE_IDENTIFIER":"org.demo.pro.watch"}}]
        """
        let runner = FakeProcessRunner(results: [.success(Data(phone.utf8)), .success(Data(targets.utf8))])
        let preview = try await XcodeProjectSettings(runner: runner).settings(project: project, scheme: scheme.name,
            configuration: scheme.configuration)
        #expect(preview.displayName == "Demo Pro")
        #expect(preview.watch == "org.demo.pro.watch")
        #expect(await runner.commands.allSatisfy {
            $0.hasArgument("Production") && $0.hasArgument("-showBuildSettings") && !$0.hasArgument("build")
        })
    }
}
