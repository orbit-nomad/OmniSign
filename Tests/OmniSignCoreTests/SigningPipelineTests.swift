import Foundation
import Testing
@testable import OmniSignCore

@Suite("SigningPipeline")
struct SigningPipelineTests {

    private func makeJob(_ app: SignedApp, _ device: ManagedDevice,
                         trigger: RenewalTrigger = .manual,
                         state: RenewalJobState = .pending(scheduledAt: Date(timeIntervalSince1970: 1_800_000_000)))
        -> RenewalJob {
        RenewalJob(appID: app.id, deviceID: device.id, state: state,
                   createdAt: Date(timeIntervalSince1970: 1_800_000_000), trigger: trigger)
    }

    @Test("Happy path runs resolving → provisioning → signing → installing → verifying → watchSync")
    func happyPathAllSixStages() async throws {
        let clock = ImmediateClock()
        let fixture = try await makePipelineFixture(clock: clock, isWatchCompanion: true)
        await fixture.script.set(defaultPipelineHandler(fixture))
        let recorder = ProgressRecorder()
        let job = makeJob(fixture.app, fixture.device)

        let outcome = try await fixture.pipeline.renew(job, app: fixture.app, device: fixture.device) {
            recorder.record($0, $1)
        }

        #expect(outcome.appID == fixture.app.id)
        #expect(outcome.deviceID == fixture.device.id)
        #expect(outcome.installedVersion == "2.4.0")
        #expect(outcome.newExpiration == sampleProfileExpiration)
        #expect(outcome.profile.teamID == sampleTeamID)
        #expect(outcome.profile.provisionedDeviceUDIDs == [samplePhoneUDID, samplePadUDID])
        #expect(outcome.buildDuration == 5)
        let sleepCount = await clock.sleepCount
        #expect(sleepCount == 1)

        let events = recorder.events
        #expect(Set(events.map(\.stage)) == Set(RenewalStage.allCases))
        #expect(events.first?.stage == .resolving)
        #expect(events.last?.stage == .watchSync)
        #expect(events.last?.progress == 1)
        for event in events {
            #expect(event.progress >= 0 && event.progress <= 1)
        }
        let fractions = events.map(\.progress)
        #expect(fractions == fractions.sorted())

        let commands = await fixture.runner.commands
        #expect(commands.map(\.toolName) == [
            "xcodebuild", "xcrun", "xcodebuild", "security", "codesign", "codesign", "xcrun", "xcrun",
        ])
        #expect(commands.allSatisfy { $0.executable.path.hasPrefix("/usr/bin/") })
        #expect(commands.allSatisfy { $0.toolName != "sh" && $0.toolName != "bash" })

        // Stage 1: resolving.
        #expect(commands[0].arguments.contains("-showBuildSettings"))
        #expect(commands[0].arguments.contains("-json"))
        #expect(commands[0].arguments.contains("-destination"))
        #expect(commands[0].arguments.contains("generic/platform=ios"))
        #expect(commands[0].arguments.contains(fixture.projectURL.path))

        // Stage 2: provisioning.
        #expect(commands[2].arguments.contains("-allowProvisioningUpdates"))
        #expect(commands[2].arguments.contains("-derivedDataPath"))
        #expect(commands[2].arguments.contains("-configuration"))
        #expect(commands[2].arguments.contains("Release"))
        #expect(commands[2].arguments.last == "build")

        // Stage 3: signing.
        #expect(commands[3].arguments.prefix(3) == ["cms", "-D", "-i"])
        #expect(commands[4].arguments.prefix(2) == ["-d", "--entitlements"])
        #expect(commands[5].arguments.contains("--verify"))

        // Stage 4: installing uses the devicectl identifier, never the device name.
        #expect(commands[6].arguments.contains("install"))
        let deviceIndex = try #require(commands[6].arguments.firstIndex(of: "--device"))
        #expect(commands[6].arguments[deviceIndex + 1] == fixture.device.udid)
        #expect(!commands[6].arguments.contains(fixture.device.name))

        // Stage 5: verifying re-reads the installed app inventory.
        #expect(commands[7].arguments.contains("info"))
        #expect(commands[7].arguments.contains("apps"))

        // Side effects: the installed-app ledger and profile cache are updated.
        let ledger = try await fixture.store.loadQuota()
        #expect(ledger.installedBundleIDs[fixture.device.id]?.contains(fixture.app.bundleID) == true)
        let cachedProfile = try await fixture.store.loadProfile(uuid: sampleProfileUUID)
        #expect(cachedProfile != nil)
    }

    @Test("A first-time install is recorded in the 7-day App ID ledger")
    func newAppIsRecordedInQuotaLedger() async throws {
        let fixture = try await makePipelineFixture()
        let base = defaultPipelineHandler(fixture)
        let infoCalls = Counter()
        let emptyInventory = try appsInventoryJSON(bundleIDs: [])
        await fixture.script.set { command in
            if command.toolName == "xcrun" && command.hasArgument("info") && command.hasArgument("apps") {
                if infoCalls.next() == 1 { return .success(emptyInventory) }
                return .success(fixture.appsJSON)
            }
            return try await base(command)
        }

        _ = try await fixture.pipeline.renew(makeJob(fixture.app, fixture.device),
                                             app: fixture.app, device: fixture.device) { _, _ in }
        let ledger = try await fixture.store.loadQuota()
        #expect(ledger.appIDCreations[fixture.app.bundleID] != nil)
    }

    @Test("Non-watch app skips watchSync and does not sleep")
    func nonWatchSkipsWatchSync() async throws {
        let clock = ImmediateClock()
        let fixture = try await makePipelineFixture(clock: clock, isWatchCompanion: false)
        await fixture.script.set(defaultPipelineHandler(fixture))
        let recorder = ProgressRecorder()

        _ = try await fixture.pipeline.renew(makeJob(fixture.app, fixture.device),
                                             app: fixture.app, device: fixture.device) {
            recorder.record($0, $1)
        }

        #expect(recorder.stages == [.resolving, .provisioning, .signing, .installing, .verifying, .verifying])
        #expect(Set(recorder.stages) == Set(RenewalStage.allCases.dropLast()))
        let sleepCount = await clock.sleepCount
        #expect(sleepCount == 0)
    }

    @Test("Device locked during install maps to a blocking deviceLocked error")
    func deviceLockedInstall() async throws {
        let fixture = try await makePipelineFixture()
        let base = defaultPipelineHandler(fixture)
        await fixture.script.set { command in
            if command.toolName == "xcrun" && command.hasArgument("install") {
                return .failure("Device is locked. Please unlock and retry.", exitCode: 1)
            }
            return try await base(command)
        }

        do {
            _ = try await fixture.pipeline.renew(makeJob(fixture.app, fixture.device),
                                                 app: fixture.app, device: fixture.device) { _, _ in }
            Issue.record("Expected deviceLocked")
        } catch let error as RenewalError {
            #expect(error == .deviceLocked)
            #expect(error.isBlocking)
            #expect(error.blockReason == .deviceLocked)
            let notice = ErrorClassifier.notice(for: error, jobID: UUID())
            #expect(notice.kind == .warning)
            guard let action = notice.actions.first, case .retryJob = action else {
                Issue.record("Expected retryJob action, got \(String(describing: notice.actions))")
                return
            }
        }
    }

    @Test("Authentication failure during xcodebuild maps to authRequired")
    func authFailure() async throws {
        let fixture = try await makePipelineFixture()
        let base = defaultPipelineHandler(fixture)
        await fixture.script.set { command in
            if command.toolName == "xcodebuild" && command.arguments.contains("build") {
                return .failure("Authentication failed. Please sign in to your Apple ID.", exitCode: 65)
            }
            return try await base(command)
        }

        do {
            _ = try await fixture.pipeline.renew(makeJob(fixture.app, fixture.device),
                                                 app: fixture.app, device: fixture.device) { _, _ in }
            Issue.record("Expected authRequired")
        } catch let error as RenewalError {
            #expect(error == .authRequired)
            #expect(error.isBlocking)
            #expect(error.blockReason == .authRequired)
            #expect(ErrorClassifier.notice(for: error, jobID: UUID()).actions.first == .openXcode)
        }
        let commands = await fixture.runner.commands
        #expect(!commands.contains { $0.toolName == "codesign" })
        #expect(!commands.contains { $0.toolName == "xcrun" && $0.hasArgument("install") })
    }

    @Test("Unknown codesign failure maps to codesignFailed")
    func unknownCodesignFailure() async throws {
        let fixture = try await makePipelineFixture()
        let base = defaultPipelineHandler(fixture)
        await fixture.script.set { command in
            if command.toolName == "codesign" && command.arguments.first == "-d" {
                return .failure("an entirely novel codesign failure", exitCode: 1)
            }
            return try await base(command)
        }

        do {
            _ = try await fixture.pipeline.renew(makeJob(fixture.app, fixture.device),
                                                 app: fixture.app, device: fixture.device) { _, _ in }
            Issue.record("Expected codesignFailed")
        } catch let error as RenewalError {
            guard case .codesignFailed(let message) = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
            #expect(message.contains("an entirely novel codesign failure"))
        }
    }

    @Test("Invalid signature triggers codesign repair and succeeds")
    func codesignRepair() async throws {
        let fixture = try await makePipelineFixture()
        let base = defaultPipelineHandler(fixture)
        let verifyCount = Counter()
        await fixture.script.set { command in
            if command.toolName == "codesign" && command.arguments.contains("--verify") {
                if verifyCount.next() == 1 {
                    return .failure("code object does not have a valid signature", exitCode: 1)
                }
                return .success()
            }
            return try await base(command)
        }

        let outcome = try await fixture.pipeline.renew(makeJob(fixture.app, fixture.device),
                                                       app: fixture.app, device: fixture.device) { _, _ in }
        #expect(outcome.profile.teamID == sampleTeamID)

        let commands = await fixture.runner.commands
        #expect(commands.contains { $0.toolName == "security" && $0.arguments.first == "find-identity" })
        #expect(commands.contains { $0.toolName == "codesign" && $0.arguments.contains("--force") })
        #expect(commands.contains { $0.toolName == "codesign" && $0.arguments.contains("--sign") })
        #expect(commands.contains { $0.toolName == "xcrun" && $0.hasArgument("install") })
    }

    @Test("Repair fails cleanly when no matching signing identity exists")
    func repairWithoutIdentityFails() async throws {
        let fixture = try await makePipelineFixture()
        let base = defaultPipelineHandler(fixture)
        let verifyCount = Counter()
        await fixture.script.set { command in
            if command.toolName == "codesign" && command.arguments.contains("--verify") {
                if verifyCount.next() == 1 {
                    return .failure("code object does not have a valid signature", exitCode: 1)
                }
                return .success()
            }
            if command.toolName == "security" && command.arguments.first == "find-identity" {
                return .success(Data("0 valid identities found".utf8))
            }
            return try await base(command)
        }

        do {
            _ = try await fixture.pipeline.renew(makeJob(fixture.app, fixture.device),
                                                 app: fixture.app, device: fixture.device) { _, _ in }
            Issue.record("Expected codesignFailed")
        } catch let error as RenewalError {
            guard case .codesignFailed(let message) = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
            #expect(message.contains("Could not resolve signing identity"))
        }
    }

    @Test("Process timeout during provisioning maps to timeout(stage:)")
    func provisioningTimeout() async throws {
        let fixture = try await makePipelineFixture()
        let base = defaultPipelineHandler(fixture)
        await fixture.script.set { command in
            if command.toolName == "xcodebuild" && command.arguments.contains("build") {
                throw ProcessError.timedOut
            }
            return try await base(command)
        }

        do {
            _ = try await fixture.pipeline.renew(makeJob(fixture.app, fixture.device),
                                                 app: fixture.app, device: fixture.device) { _, _ in }
            Issue.record("Expected timeout")
        } catch let error as RenewalError {
            #expect(error == .timeout(stage: .provisioning))
        }
    }

    @Test("Unclassified provisioning and verification failures retain their stage", arguments: [true, false])
    func unclassifiedFailuresKeepTheirStage(duringBuild: Bool) async throws {
        let fixture = try await makePipelineFixture()
        let base = defaultPipelineHandler(fixture)
        let inventory = Counter()
        let message = "Unhandled tool failure"
        await fixture.script.set { command in
            if duringBuild && command.toolName == "xcodebuild" && command.arguments.contains("build") {
                return .failure(message, exitCode: 65)
            }
            if !duringBuild && command.toolName == "xcrun" && command.hasArgument("info"),
               inventory.next() == 2 {
                return .failure(message, exitCode: 1)
            }
            return try await base(command)
        }
        do {
            _ = try await fixture.pipeline.renew(makeJob(fixture.app, fixture.device),
                                                 app: fixture.app, device: fixture.device) { _, _ in }
            Issue.record("Expected stage failure")
        } catch let error as RenewalError {
            if duringBuild { #expect(error == .provisioningFailed(message + "\n")) }
            else { #expect(error == .verificationFailed(message)) }
        }
    }

    @Test("Install timeout maps to deviceUnreachable")
    func installTimeout() async throws {
        let fixture = try await makePipelineFixture()
        let base = defaultPipelineHandler(fixture)
        await fixture.script.set { command in
            if command.toolName == "xcrun" && command.hasArgument("install") {
                throw ProcessError.timedOut
            }
            return try await base(command)
        }

        do {
            _ = try await fixture.pipeline.renew(makeJob(fixture.app, fixture.device),
                                                 app: fixture.app, device: fixture.device) { _, _ in }
            Issue.record("Expected deviceUnreachable")
        } catch let error as RenewalError {
            #expect(error == .deviceUnreachable)
        }
    }

    @Test("Task cancellation aborts the pipeline without installing")
    func cancellation() async throws {
        let fixture = try await makePipelineFixture(allBundleIDs: [])
        let base = defaultPipelineHandler(fixture)
        let gate = Gate()
        await fixture.script.set { command in
            if command.toolName == "xcodebuild" && command.arguments.contains("build") {
                try await gate.wait()
            }
            return try await base(command)
        }
        let job = makeJob(fixture.app, fixture.device)

        let task = Task {
            try await fixture.pipeline.renew(job, app: fixture.app, device: fixture.device) { _, _ in }
        }
        await gate.waitUntilEntered()
        #expect(try await fixture.store.loadQuota().reservations?.count == 1)
        await fixture.pipeline.cancel(jobID: job.id)
        await gate.open()

        do {
            _ = try await task.value
            Issue.record("Expected cancellation")
        } catch is CancellationError {
            // Expected.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        let commands = await fixture.runner.commands
        #expect(!commands.contains { $0.toolName == "xcrun" && $0.hasArgument("install") })
        #expect(try await fixture.store.loadQuota().reservations?.isEmpty == true)
    }

    @Test("A job cannot be started twice while it is running")
    func duplicateJobRejected() async throws {
        let fixture = try await makePipelineFixture()
        let base = defaultPipelineHandler(fixture)
        let gate = Gate()
        await fixture.script.set { command in
            if command.toolName == "xcodebuild" && command.arguments.contains("build") {
                try await gate.wait()
            }
            return try await base(command)
        }
        let job = makeJob(fixture.app, fixture.device)
        let first = Task {
            try await fixture.pipeline.renew(job, app: fixture.app, device: fixture.device) { _, _ in }
        }
        await gate.waitUntilEntered()

        do {
            _ = try await fixture.pipeline.renew(job, app: fixture.app, device: fixture.device) { _, _ in }
            Issue.record("Expected configurationInvalid")
        } catch let error as RenewalError {
            guard case .configurationInvalid = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
        }

        await gate.open()
        _ = try await first.value
    }

    @Test("Per-device serialization prevents two installs on the same device")
    func perDeviceSerialization() async throws {
        let bundleA = "com.orbitnomad.HabitLoop"
        let bundleB = "com.orbitnomad.PulseRead"
        let fixture = try await makePipelineFixture(allBundleIDs: [bundleA, bundleB])
        let base = defaultPipelineHandler(fixture)

        let projectB = fixture.directory.appendingPathComponent("PulseRead.xcodeproj")
        try FileManager.default.createDirectory(at: projectB, withIntermediateDirectories: true)
        let appB = makeApp(bundleID: bundleB, displayName: "PulseRead",
                           projectPath: projectB.path, scheme: "PulseRead")
        let buildB = try await fixture.store.buildDirectory(for: appB.id)
        let productsB = buildB.appendingPathComponent("Build/Products/Release-iphoneos")
        try FileManager.default.createDirectory(at: productsB, withIntermediateDirectories: true)
        try makeAppBundle(at: productsB.appendingPathComponent("PulseRead.app"), bundleID: bundleB)

        let buildA = try await fixture.store.buildDirectory(for: fixture.app.id)
        let gate = Gate()
        await fixture.script.set { command in
            if command.toolName == "xcodebuild" && command.arguments.contains("build"),
               command.arguments.contains(buildA.path) {
                try await gate.wait()
            }
            return try await base(command)
        }

        let jobA = makeJob(fixture.app, fixture.device)
        let jobB = makeJob(appB, fixture.device)
        let taskA = Task {
            try await fixture.pipeline.renew(jobA, app: fixture.app, device: fixture.device) { _, _ in }
        }
        await gate.waitUntilEntered()
        let taskB = Task {
            try await fixture.pipeline.renew(jobB, app: appB, device: fixture.device) { _, _ in }
        }

        // B must not issue any command while A holds the device.
        for _ in 0..<200 { await Task.yield() }
        let beforeOpen = await fixture.runner.commands
        #expect(!beforeOpen.contains { $0.arguments.contains(projectB.path) })

        await gate.open()
        let outcomeA = try await taskA.value
        let outcomeB = try await taskB.value
        #expect(outcomeA.deviceID == fixture.device.id)
        #expect(outcomeB.deviceID == fixture.device.id)

        let commands = await fixture.runner.commands
        let installA = try #require(commands.firstIndex {
            $0.toolName == "xcrun" && $0.hasArgument("install")
                && $0.arguments.contains { $0.contains(fixture.productsURL.path) }
        })
        let firstB = try #require(commands.firstIndex { $0.arguments.contains(projectB.path) })
        #expect(firstB > installA)
    }

    @Test("Invalid project/scheme/configuration is rejected before any command")
    func invalidConfiguration() async throws {
        let fixture = try await makePipelineFixture()
        await fixture.script.set(defaultPipelineHandler(fixture))

        var invalid: [SignedApp] = []
        var app = fixture.app; app.scheme = ""; invalid.append(app)
        app = fixture.app; app.scheme = "../Evil"; invalid.append(app)
        app = fixture.app; app.scheme = "-evil"; invalid.append(app)
        app = fixture.app; app.configuration = ""; invalid.append(app)
        app = fixture.app; app.configuration = "Release/../Debug"; invalid.append(app)
        app = fixture.app; app.configuration = "-Debug"; invalid.append(app)
        app = fixture.app; app.projectPath = "relative/App.xcodeproj"; invalid.append(app)

        for app in invalid {
            do {
                _ = try await fixture.pipeline.renew(makeJob(app, fixture.device),
                                                     app: app, device: fixture.device) { _, _ in }
                Issue.record("Expected configurationInvalid for \(app.scheme) / \(app.configuration)")
            } catch let error as RenewalError {
                guard case .configurationInvalid = error else {
                    Issue.record("Unexpected error: \(error)")
                    continue
                }
            }
        }
        #expect(await fixture.runner.commands.isEmpty)
    }

    @Test("Missing project or unsupported project extension maps to projectUnreadable")
    func unreadableProject() async throws {
        let fixture = try await makePipelineFixture()
        await fixture.script.set(defaultPipelineHandler(fixture))

        var missing = fixture.app
        missing.projectPath = "/tmp/OmniSignMissing-\(UUID().uuidString).xcodeproj"
        do {
            _ = try await fixture.pipeline.renew(makeJob(missing, fixture.device),
                                                 app: missing, device: fixture.device) { _, _ in }
            Issue.record("Expected projectUnreadable")
        } catch let error as RenewalError {
            guard case .projectUnreadable = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
        }

        let textFile = fixture.directory.appendingPathComponent("NotAProject.txt")
        try Data("hello".utf8).write(to: textFile)
        var wrongExtension = fixture.app
        wrongExtension.projectPath = textFile.path
        do {
            _ = try await fixture.pipeline.renew(makeJob(wrongExtension, fixture.device),
                                                 app: wrongExtension, device: fixture.device) { _, _ in }
            Issue.record("Expected projectUnreadable")
        } catch let error as RenewalError {
            guard case .projectUnreadable = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
        }
    }

    @Test("Watch apps/devices and disabled Developer Mode are rejected")
    func platformAndDeveloperModeGuards() async throws {
        let fixture = try await makePipelineFixture()
        await fixture.script.set(defaultPipelineHandler(fixture))

        var watchApp = fixture.app
        watchApp.platform = .watch
        do {
            _ = try await fixture.pipeline.renew(makeJob(watchApp, fixture.device),
                                                 app: watchApp, device: fixture.device) { _, _ in }
            Issue.record("Expected configurationInvalid")
        } catch let error as RenewalError {
            guard case .configurationInvalid = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
        }

        let watchDevice = makeDevice(udid: "watch-1", name: "Watch", platform: .watch,
                                     productType: "Watch7,5", marketingName: "Watch")
        do {
            _ = try await fixture.pipeline.renew(makeJob(fixture.app, watchDevice),
                                                 app: fixture.app, device: watchDevice) { _, _ in }
            Issue.record("Expected configurationInvalid")
        } catch let error as RenewalError {
            guard case .configurationInvalid = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
        }

        var lockedDevice = fixture.device
        lockedDevice.isDeveloperModeEnabled = false
        do {
            _ = try await fixture.pipeline.renew(makeJob(fixture.app, lockedDevice),
                                                 app: fixture.app, device: lockedDevice) { _, _ in }
            Issue.record("Expected developerModeDisabled")
        } catch let error as RenewalError {
            #expect(error == .developerModeDisabled)
        }
    }

    @Test("Live signing refuses a demo StateStore")
    func livePipelineRefusesDemoStore() async throws {
        let directory = try TempDirectory()
        defer { directory.remove() }
        let project = directory.url("HabitLoop.xcodeproj")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let store = StateStore(directory: directory.url("State-Demo"), mode: .demo)
        let clock = ImmediateClock()
        let runner = FakeProcessRunner()
        let pipeline = SigningPipeline(runner: runner, parser: ProvisioningProfileParser(processRunner: runner),
                                       policy: RenewalPolicy(), store: store, clock: clock)
        let app = makeApp(projectPath: project.path)
        let device = makeDevice()

        do {
            _ = try await pipeline.renew(makeJob(app, device), app: app, device: device) { _, _ in }
            Issue.record("Expected configurationInvalid")
        } catch let error as RenewalError {
            guard case .configurationInvalid = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
        }
        #expect(await runner.commands.isEmpty)
    }

    @Test("Ten-App-ID sliding-window quota blocks a new bundle before building")
    func quotaPreflight() async throws {
        let clock = ImmediateClock()
        let fixture = try await makePipelineFixture(clock: clock, allBundleIDs: [])
        await fixture.script.set(defaultPipelineHandler(fixture))
        let now = await clock.now
        var ledger = QuotaTracker.Ledger()
        for index in 0..<10 {
            ledger.appIDCreations["com.example.app\(index)"] = now.addingTimeInterval(-Double(index) * 3600)
        }
        try await fixture.store.saveQuota(ledger)

        do {
            _ = try await fixture.pipeline.renew(makeJob(fixture.app, fixture.device),
                                                 app: fixture.app, device: fixture.device) { _, _ in }
            Issue.record("Expected quotaExceeded")
        } catch let error as RenewalError {
            #expect(error == .quotaExceeded)
        }
        let commands = await fixture.runner.commands
        #expect(!commands.contains { $0.toolName == "xcodebuild" && $0.arguments.contains("build") })
    }

    @Test("An expired cached profile cannot bypass App ID preflight")
    func expiredCachedProfileDoesNotBypassQuota() async throws {
        let clock = ImmediateClock()
        let fixture = try await makePipelineFixture(clock: clock, allBundleIDs: [])
        await fixture.script.set(defaultPipelineHandler(fixture))
        let now = await clock.now
        var app = fixture.app
        let profile = makeProfile(expirationDate: now.addingTimeInterval(-1),
                                  appIdentifier: "\(sampleTeamID).\(app.bundleID)")
        app.profileUUID = profile.uuid
        try await fixture.store.saveProfile(profile)
        let renewingApp = app
        let creations = Dictionary(uniqueKeysWithValues: (0..<10).map { ("com.existing.\($0)", now) })
        try await fixture.store.saveQuota(.init(appIDCreations: creations))
        await #expect(throws: RenewalError.quotaExceeded) {
            try await fixture.pipeline.renew(makeJob(renewingApp, fixture.device),
                                             app: renewingApp, device: fixture.device) { _, _ in }
        }
    }

    @Test("Three-app limit blocks installing a fourth app on one device")
    func appLimitPreflight() async throws {
        let fixture = try await makePipelineFixture(
            allBundleIDs: ["com.other.One", "com.other.Two", "com.other.Three"])
        await fixture.script.set(defaultPipelineHandler(fixture))

        do {
            _ = try await fixture.pipeline.renew(makeJob(fixture.app, fixture.device),
                                                 app: fixture.app, device: fixture.device) { _, _ in }
            Issue.record("Expected appLimitReached")
        } catch let error as RenewalError {
            #expect(error == .appLimitReached)
        }
        let commands = await fixture.runner.commands
        #expect(!commands.contains { $0.toolName == "xcodebuild" && $0.arguments.contains("build") })
    }

    @Test("A paid developer account bypasses the free quota preflight")
    func paidAccountBypassesQuota() async throws {
        let clock = ImmediateClock()
        let fixture = try await makePipelineFixture(clock: clock, accountKind: .paidDeveloper,
                                                    allBundleIDs: [])
        await fixture.script.set(defaultPipelineHandler(fixture))
        let now = await clock.now
        var ledger = QuotaTracker.Ledger()
        for index in 0..<20 {
            ledger.appIDCreations["com.example.app\(index)"] = now.addingTimeInterval(-Double(index) * 3600)
        }
        try await fixture.store.saveQuota(ledger)

        do {
            _ = try await fixture.pipeline.renew(makeJob(fixture.app, fixture.device),
                                                 app: fixture.app, device: fixture.device) { _, _ in }
        } catch {
            // Verification fails because the replayed inventory omits the bundle;
            // the point is that quota did not block the build.
            #expect((error as? RenewalError) != .quotaExceeded)
        }
        let commands = await fixture.runner.commands
        #expect(commands.contains { $0.toolName == "xcodebuild" && $0.arguments.contains("build") })
    }

    @Test("A profile that expires during the build fails verification")
    func expiredBuiltProfile() async throws {
        let expired = try mutatedProfileData { root in
            root["ExpirationDate"] = Date(timeIntervalSince1970: 1_600_000_000)
        }
        let fixture = try await makePipelineFixture(profileData: expired)
        await fixture.script.set(defaultPipelineHandler(fixture))

        do {
            _ = try await fixture.pipeline.renew(makeJob(fixture.app, fixture.device),
                                                 app: fixture.app, device: fixture.device) { _, _ in }
            Issue.record("Expected verificationFailed")
        } catch let error as RenewalError {
            guard case .verificationFailed(let message) = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
            #expect(message.contains("expired"))
        }
        let commands = await fixture.runner.commands
        #expect(!commands.contains { $0.toolName == "xcrun" && $0.hasArgument("install") })
    }

    @Test("A completed job can be renewed again")
    func jobCanBeReusedAfterCompletion() async throws {
        let fixture = try await makePipelineFixture()
        await fixture.script.set(defaultPipelineHandler(fixture))
        let job = makeJob(fixture.app, fixture.device)
        _ = try await fixture.pipeline.renew(job, app: fixture.app, device: fixture.device) { _, _ in }
        let second = try await fixture.pipeline.renew(job, app: fixture.app, device: fixture.device) { _, _ in }
        #expect(second.appID == fixture.app.id)
    }
}

/// Small thread-safe counter for command handlers.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    @discardableResult
    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }

    var current: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
