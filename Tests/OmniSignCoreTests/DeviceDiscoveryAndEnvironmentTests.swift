import Foundation
import Testing
@testable import OmniSignCore

@Suite("DeviceDiscoveryService")
struct DeviceDiscoveryTests {

    private func discoveryRunner(_ data: Data) -> FakeProcessRunner {
        FakeProcessRunner { command in
            guard command.toolName == "xcrun",
                  command.arguments.first == "devicectl",
                  command.arguments.contains("list"),
                  command.arguments.contains("devices") else {
                throw ProcessError.unexpectedCommand
            }
            return .success(data)
        }
    }

    @Test("Parses iPhone + iPad + paired Apple Watch from devicectl JSON")
    func discoversIPhoneIPadAndWatch() async throws {
        let runner = discoveryRunner(try Fixtures.devicesJSON())
        let service = DeviceDiscoveryService(runner: runner)

        let devices = try await service.discover()

        #expect(devices.count == 3)
        let phone = try #require(devices.first { $0.platform == .iPhone })
        let pad = try #require(devices.first { $0.platform == .iPad })
        let watch = try #require(devices.first { $0.platform == .watch })

        #expect(phone.udid == "D1111111-2222-3333-4444-555555555501")
        #expect(phone.name == "Xiaohu 的 iPhone 16 Pro")
        #expect(phone.productType == "iPhone17,1")
        #expect(phone.marketingName == "iPhone 16 Pro")
        #expect(phone.osVersion == "18.3")
        #expect(phone.transport == .localNetwork)
        #expect(phone.isPaired)
        #expect(phone.isDeveloperModeEnabled == true)
        #expect(phone.lastSeenAt != nil)

        #expect(pad.udid == "D1111111-2222-3333-4444-555555555502")
        #expect(pad.productType == "iPad16,5")
        #expect(pad.marketingName == "iPad Pro 13-inch (M4)")
        #expect(pad.transport == .localNetwork)
        #expect(pad.isPaired)

        #expect(watch.udid == "D1111111-2222-3333-4444-555555555503")
        #expect(watch.productType == "Watch7,5")
        #expect(watch.marketingName == "Apple Watch Ultra 2")
        #expect(watch.osVersion == "11.3")
        #expect(watch.isPaired)
        // Fixture sets tunnelState=disconnected for the watch.
        #expect(watch.lastSeenAt == nil)
        #expect(watch.companionDeviceID == phone.id)

        let commands = await runner.commands
        #expect(commands.count == 1)
        #expect(commands[0].executable.path == "/usr/bin/xcrun")
        #expect(commands[0].arguments.prefix(3) == ["devicectl", "list", "devices"])
        #expect(commands[0].arguments.contains("--json-output"))
    }

    @Test("Device identifiers are stable across repeated parses")
    func identifiersAreStable() throws {
        let data = try Fixtures.devicesJSON()
        let first = try DeviceDiscoveryService.decodeJSON(data)
        let second = try DeviceDiscoveryService.decodeJSON(data)
        #expect(first.map(\.id) == second.map(\.id))
        #expect(Set(first.map(\.id)).count == 3)
    }

    @Test("devicectl apps fixture parses through FakeProcessRunner")
    func parsesAppsFixture() async throws {
        let appsData = try Fixtures.appsJSON()
        let runner = FakeProcessRunner(results: [CommandResult.success(appsData)])
        let data = try await deviceJSON(runner: runner, arguments: ["device", "info", "apps", "--device", samplePhoneUDID])

        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let result = try #require(root["result"] as? [String: Any])
        let apps = try #require(result["apps"] as? [[String: Any]])
        #expect(apps.count == 2)
        #expect(apps.compactMap { $0["bundleIdentifier"] as? String }
            == ["com.orbitnomad.HabitLoop", "com.orbitnomad.PulseRead"])
    }

    @Test("devicectl JSON written to --json-output is preferred over stdout")
    func prefersJSONOutputFile() async throws {
        let devicesData = try Fixtures.devicesJSON()
        let runner = FakeProcessRunner { command in
            guard let outputIndex = command.arguments.firstIndex(of: "--json-output"),
                  command.arguments.indices.contains(outputIndex + 1) else {
                throw ProcessError.unexpectedCommand
            }
            try devicesData.write(to: URL(fileURLWithPath: command.arguments[outputIndex + 1]))
            return .success(Data(#"{"result":{"devices":[]}}"#.utf8))
        }
        let data = try await deviceJSON(runner: runner, arguments: ["list", "devices"])
        let devices = try DeviceDiscoveryService.decodeJSON(data)
        #expect(devices.count == 3)
    }

    @Test("Failures from xcrun are classified")
    func deviceJSONClassifiesFailures() async {
        let runner = FakeProcessRunner(results: [CommandResult.failure("Device not found.", exitCode: 1)])
        do {
            _ = try await deviceJSON(runner: runner, arguments: ["list", "devices"])
            Issue.record("Expected deviceUnreachable")
        } catch let error as RenewalError {
            #expect(error == .deviceUnreachable)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("Invalid JSON from devicectl throws a corrupt-file error")
    func invalidJSONThrows() async {
        let runner = FakeProcessRunner(results: [CommandResult.success(Data("not json".utf8))])
        do {
            _ = try await deviceJSON(runner: runner, arguments: ["list", "devices"])
            Issue.record("Expected fileReadCorruptFile")
        } catch let error as CocoaError {
            #expect(error.code == .fileReadCorruptFile)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("Partial device entries use safe defaults and skip unusable rows")
    func partialJSONIsGraceful() throws {
        let json = #"""
        {
          "result": {
            "devices": [
              {"identifier":"D1","hardwareProperties":{"productType":"iPhone17,1"}},
              {"identifier":"D2","hardwareProperties":{"productType":"iPad16,5","marketingName":"Custom iPad"}},
              {"hardwareProperties":{"udid":"00008140-ABCDEF","productType":"iPhone17,1"},
               "deviceProperties":{"name":"Fallback UDID","osVersionNumber":"17.0","developerModeStatus":"enabled"}},
              {"identifier":"","hardwareProperties":{"productType":"iPhone17,1"}},
              {"identifier":"D3","hardwareProperties":{"productType":"Mac14,2"}},
              {"identifier":"d1","hardwareProperties":{"productType":"iPhone17,1"}}
            ]
          }
        }
        """#
        let devices = try DeviceDiscoveryService.decodeJSON(Data(json.utf8))
        #expect(devices.count == 3)
        let first = try #require(devices.first { $0.udid == "D1" })
        #expect(first.name == "iPhone 16 Pro")
        #expect(first.osVersion == "")
        #expect(first.transport == .unknown)
        #expect(!first.isPaired)
        #expect(first.isDeveloperModeEnabled == nil)
        #expect(first.lastSeenAt == nil)
        #expect(devices.first { $0.udid == "D2" }?.marketingName == "Custom iPad")
        #expect(devices.first { $0.udid == "00008140-ABCDEF" }?.name == "Fallback UDID")
        #expect(devices.first { $0.udid == "00008140-ABCDEF" }?.isDeveloperModeEnabled == true)
    }

    @Test("Missing result/devices throws a corrupt-file error")
    func missingDevicesThrows() {
        for json in [#"{}"#, #"{"result":{}}"#, #"{"result":{"devices":42}}"#, #"[]"#] {
            do {
                _ = try DeviceDiscoveryService.decodeJSON(Data(json.utf8))
                Issue.record("Expected corrupt-file error for \(json)")
            } catch let error as CocoaError {
                #expect(error.code == .fileReadCorruptFile)
            } catch {
                Issue.record("Unexpected error for \(json): \(error)")
            }
        }
    }

    @Test("Top-level devices key is accepted")
    func topLevelDevicesKey() throws {
        let json = #"{"devices":[{"identifier":"X","hardwareProperties":{"productType":"iPhone17,1"}}]}"#
        let devices = try DeviceDiscoveryService.decodeJSON(Data(json.utf8))
        #expect(devices.count == 1)
        #expect(devices[0].platform == .iPhone)
    }

    @Test("developerModeEnabled bool wins over developerModeStatus")
    func developerModeBoolPrecedence() throws {
        let json = #"""
        {"result":{"devices":[{"identifier":"X","hardwareProperties":{"productType":"iPhone17,1"},
         "deviceProperties":{"developerModeStatus":"disabled","developerModeEnabled":true}}]}}
        """#
        let devices = try DeviceDiscoveryService.decodeJSON(Data(json.utf8))
        #expect(devices[0].isDeveloperModeEnabled == true)
    }

    @Test("isLocked is decoded and does not affect discovery")
    func lockedDecoding() throws {
        let json = #"""
        {"result":{"devices":[{"identifier":"X","hardwareProperties":{"productType":"iPhone17,1"},
         "deviceProperties":{"isLocked":true},"connectionProperties":{"tunnelState":"connected"}}]}}
        """#
        let devices = try DeviceDiscoveryService.decodeJSON(Data(json.utf8))
        #expect(devices[0].isLocked == true)
        #expect(devices[0].lastSeenAt != nil)
    }

    @Test("Explicit companionDeviceIdentifier wins")
    func explicitWatchCompanion() throws {
        let json = #"""
        {"result":{"devices":[
          {"identifier":"PHONE","hardwareProperties":{"productType":"iPhone17,1"},
           "connectionProperties":{"pairingState":"paired","tunnelState":"connected"}},
          {"identifier":"WATCH","hardwareProperties":{"productType":"Watch7,5"},
           "connectionProperties":{"pairingState":"paired","tunnelState":"connected",
                                   "companionDeviceIdentifier":"PHONE"}}
        ]}}
        """#
        let devices = try DeviceDiscoveryService.decodeJSON(Data(json.utf8))
        let phone = try #require(devices.first { $0.platform == .iPhone })
        let watch = try #require(devices.first { $0.platform == .watch })
        #expect(watch.companionDeviceID == phone.id)
    }

    @Test("A paired USB device remains reachable across lock changes without a tunnel field")
    func wiredLockStateWithoutTunnel() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for locked in [true, false] {
            let json = """
            {"devices":[{"identifier":"USB","hardwareProperties":{"productType":"iPhone17,1"},
              "deviceProperties":{"isLocked":\(locked)},
              "connectionProperties":{"transportType":"wired","pairingState":"paired"}}]}
            """
            let device = try #require(DeviceDiscoveryService.decodeJSON(Data(json.utf8), now: now).first)
            #expect(device.transport == .wired)
            #expect(device.lastSeenAt == now)
            #expect(device.isLocked == locked)
        }
    }

    @Test("Watch is not attached when multiple iPhones are ambiguous")
    func ambiguousWatchCompanion() throws {
        let json = #"""
        {"result":{"devices":[
          {"identifier":"PHONE1","hardwareProperties":{"productType":"iPhone17,1"},
           "connectionProperties":{"pairingState":"paired","tunnelState":"connected"}},
          {"identifier":"PHONE2","hardwareProperties":{"productType":"iPhone17,1"},
           "connectionProperties":{"pairingState":"paired","tunnelState":"connected"}},
          {"identifier":"WATCH","hardwareProperties":{"productType":"Watch7,5"},
           "connectionProperties":{"pairingState":"paired","tunnelState":"connected"}}
        ]}}
        """#
        let devices = try DeviceDiscoveryService.decodeJSON(Data(json.utf8))
        let watch = try #require(devices.first { $0.platform == .watch })
        #expect(watch.companionDeviceID == nil)
    }

    @Test("inferWatchCompanions adds a synthetic watch for watch-companion apps")
    func inferWatchCompanions() {
        let phone = makeDevice()
        let companionApp = makeApp(platform: .iPhone, isWatchCompanion: true)
        let inferred = DeviceDiscoveryService.inferWatchCompanions(
            devices: [phone], apps: [companionApp])
        #expect(inferred.count == 2)
        let watch = inferred.first { $0.platform == .watch }
        #expect(watch?.companionDeviceID == phone.id)
        #expect(watch?.isPaired == true)
        #expect(watch?.transport == phone.transport)
        #expect(watch?.lastSeenAt == phone.lastSeenAt)
    }

    @Test("inferWatchCompanions does not duplicate an existing watch")
    func inferWatchCompanionsDoesNotDuplicate() {
        let phone = makeDevice()
        let watch = makeDevice(udid: "watch-1", name: "Watch", platform: .watch,
                               productType: "Watch7,5", marketingName: "Watch",
                               companionDeviceID: phone.id)
        let companionApp = makeApp(platform: .iPhone, isWatchCompanion: true)
        let inferred = DeviceDiscoveryService.inferWatchCompanions(
            devices: [phone, watch], apps: [companionApp])
        #expect(inferred.count == 2)
    }

    @Test("inferWatchCompanions is a no-op without a watch companion app")
    func inferWatchCompanionsNoop() {
        let phone = makeDevice()
        let app = makeApp(platform: .iPhone, isWatchCompanion: false)
        let inferred = DeviceDiscoveryService.inferWatchCompanions(devices: [phone], apps: [app])
        #expect(inferred.map(\.id) == [phone.id])
    }

    @Test("Demo DeviceProviding bypasses the process runner")
    func demoProviderBypassesRunner() async throws {
        let runner = FakeProcessRunner()
        let service = DeviceDiscoveryService(runner: runner, demo: DemoDataProvider())
        let devices = try await service.discover()
        #expect(devices.count == 3)
        #expect(await runner.commands.isEmpty)
    }

    @Test("stableID is deterministic and preserves UUID-shaped identifiers")
    func stableIDBehavior() {
        #expect(stableID("ABC") == stableID("abc"))
        #expect(stableID("ABC") != stableID("ABD"))
        let uuid = UUID()
        #expect(stableID(uuid.uuidString) == uuid)
    }

    @Test("Explicit watch companion matches a hardware UDID when discovery uses CoreDevice identifiers")
    func hardwareCompanionIdentifier() throws {
        let data = Data(#"""
        {"devices":[
          {"identifier":"phone-coredevice","hardwareProperties":{"udid":"hardware-phone","productType":"iPhone17,1"},
           "connectionProperties":{"pairingState":"paired","transportType":"wired"}},
          {"identifier":"watch-coredevice","hardwareProperties":{"productType":"Watch7,5"},
           "connectionProperties":{"companionDeviceIdentifier":"HARDWARE-PHONE"}}
        ]}
        """#.utf8)
        let devices = try DeviceDiscoveryService.decodeJSON(data)
        let phone = try #require(devices.first { $0.platform == .iPhone })
        #expect(phone.lastSeenAt != nil)
        #expect(devices.first { $0.platform == .watch }?.companionDeviceID == phone.id)
    }
}

@Suite("EnvironmentInspector")
struct EnvironmentInspectorTests {
    @Test("An unanswered network probe times out and an outstanding wait can be cancelled")
    func networkProbeTimeoutAndCancellation() async {
        let (updates, continuation) = AsyncStream<Bool>.makeStream()
        defer { continuation.finish() }
        #expect(await networkStatus(updates: updates, timeout: .milliseconds(30)) == .unknown)

        let (cancelledUpdates, cancelledContinuation) = AsyncStream<Bool>.makeStream()
        defer { cancelledContinuation.finish() }
        let probe = Task { await networkStatus(updates: cancelledUpdates, timeout: .seconds(5)) }
        probe.cancel()
        #expect(await probe.value == .unknown)
    }

    @Test("A slow coalesced probe gets its full cache lifetime after completion")
    func probeCacheStartsOnCompletion() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let gate = Gate()
        let clock = ManualClock()
        let runner = FakeProcessRunner { command in
            if command.toolName == "xcode-select" { try await gate.wait() }
            return .failure("unavailable", exitCode: 1)
        }
        let inspector = EnvironmentInspector(runner: runner, clock: clock, store: StateStore(directory: temp.url))
        let first = Task { await inspector.inspect() }
        await gate.waitUntilEntered()
        await clock.advance(by: .seconds(120))
        await gate.open()
        let initialReport = await first.value
        let initialCalls = await runner.commands.count
        #expect(await inspector.inspect() == initialReport)
        #expect(await runner.commands.count == initialCalls)
    }

    private struct ProbeOutput {
        var xcodeSelect = "/Applications/Xcode.app/Contents/Developer\n"
        var xcodeBuild = "Xcode 16.2\nBuild version 16C5032a\n"
        var devicectlPath = "/usr/bin/xcrun\n"
        var swiftPath = "/usr/bin/swift\n"
        var swiftVersion = "Swift version 6.4.2 (swiftlang-6.4.2.1.1)\nTarget: arm64-apple-macosx14.0\n"
        var identities = "  1) 1234567890ABCDEF \"Apple Development: Test User (TEAM123456)\"\n  2) FEDCBA \"Some Other Certificate\"\n"
        var teams = "(\n    TEAM123456 = { team = \"Test Team\"; };\n)\n"
        var devices = Data()
        var failEverything = false
        var identityExitCode: Int32 = 0
        var devicectlExitCode: Int32 = 0
        var devicectlFindExitCode: Int32 = 0
    }

    private func makeRunner(_ output: ProbeOutput) -> FakeProcessRunner {
        FakeProcessRunner { command in
            if output.failEverything { return .failure("command failed", exitCode: 1) }
            switch (command.toolName, command.arguments) {
            case ("xcode-select", _):
                return .success(Data(output.xcodeSelect.utf8))
            case ("xcodebuild", _):
                return .success(Data(output.xcodeBuild.utf8))
            case ("xcrun", ["--find", "devicectl"]):
                return CommandResult(exitCode: output.devicectlFindExitCode,
                                     stdout: Data(output.devicectlPath.utf8))
            case ("xcrun", ["--find", "swift"]):
                return .success(Data(output.swiftPath.utf8))
            case ("xcrun", ["swift", "--version"]):
                return .success(Data(output.swiftVersion.utf8))
            case ("security", let args) where args.first == "find-identity":
                return CommandResult(exitCode: output.identityExitCode,
                                     stdout: Data(output.identities.utf8))
            case ("defaults", _):
                return .success(Data(output.teams.utf8))
            case ("xcrun", let args) where args.first == "devicectl":
                return CommandResult(exitCode: output.devicectlExitCode, stdout: output.devices)
            case ("security", let args) where args.first == "cms":
                return .success(try! Fixtures.profilePlist())
            default:
                return .failure("unexpected", exitCode: 1)
            }
        }
    }

    private func makeInspector(_ output: ProbeOutput,
                               clock: ManualClock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000)))
        -> (EnvironmentInspector, FakeProcessRunner, ManualClock) {
        let runner = makeRunner(output)
        let inspector = EnvironmentInspector(runner: runner,
                                             discovery: DeviceDiscoveryService(runner: runner),
                                             clock: clock)
        return (inspector, runner, clock)
    }

    @Test("Healthy environment reports Xcode, CLT, identity, devices and diagnostics")
    func healthyEnvironment() async throws {
        var output = ProbeOutput()
        output.devices = try Fixtures.devicesJSON()
        let (inspector, _, _) = makeInspector(output)

        let report = await inspector.inspect(force: true)

        #expect(report.xcodeVersion == "Xcode 16.2")
        #expect(report.xcodePath == "/Applications/Xcode.app")
        #expect(report.developerDirectory == "/Applications/Xcode.app/Contents/Developer")
        #expect(report.signingIdentities == ["Apple Development: Test User (TEAM123456)"])
        #expect(report.account.isSignedIn)
        #expect(report.account.accountKind == .unknown)

        let ids = Set(report.diagnostics.map(\.id))
        let expected: Set<DiagnosticCheck.ID> = [
            .xcodeInstalled, .commandLineTools, .signingIdentity, .xcodeAccount,
            .deviceReachability, .wirelessPairing, .developerMode, .diskSpace,
            .profileDirectory, .network, .quota,
        ]
        #expect(ids == expected)
        #expect(report.diagnostics.first { $0.id == .xcodeInstalled }?.status == .pass)
        #expect(report.diagnostics.first { $0.id == .commandLineTools }?.status == .pass)
        #expect(report.diagnostics.first { $0.id == .signingIdentity }?.status == .pass)
        #expect(report.diagnostics.first { $0.id == .xcodeAccount }?.status == .pass)
        #expect(report.diagnostics.first { $0.id == .deviceReachability }?.status == .pass)
        #expect(report.diagnostics.first { $0.id == .wirelessPairing }?.status == .pass)
        #expect(report.diagnostics.first { $0.id == .developerMode }?.status == .pass)
        #expect(report.diagnostics.first { $0.id == .profileDirectory } != nil)
        #expect(report.diagnostics.first { $0.id == .network } != nil)
    }

    @Test("Quota diagnosis uses the local seven-day ledger")
    func quotaDiagnostic() async throws {
        let directory = try TempDirectory(prefix: "EnvironmentQuota")
        defer { directory.remove() }
        let store = StateStore(directory: directory.url("State"))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var creations = Dictionary(uniqueKeysWithValues: (0..<10).map { ("app-\($0)", now) })
        creations["expired"] = now.addingTimeInterval(-7 * 86_400)
        try await store.saveQuota(.init(appIDCreations: creations))
        let runner = makeRunner(ProbeOutput())
        let inspector = EnvironmentInspector(runner: runner, clock: ManualClock(now: now), store: store)
        let report = await inspector.inspect()
        #expect(report.account.appIDsUsedInLast7Days == 10)
        #expect(report.diagnostics.first { $0.id == .quota }?.status == .warn)
    }

    @Test("Inspection is cached for 60 seconds of monotonic time")
    func inspectionCache() async throws {
        var output = ProbeOutput()
        output.devices = try Fixtures.devicesJSON()
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        let (inspector, runner, _) = makeInspector(output, clock: clock)

        _ = await inspector.inspect()
        let countAfterFirst = await runner.commands.count
        _ = await inspector.inspect()
        let countAfterCached = await runner.commands.count
        #expect(countAfterCached == countAfterFirst)

        await clock.advance(by: .seconds(61))
        _ = await inspector.inspect()
        let countAfterExpiry = await runner.commands.count
        #expect(countAfterExpiry > countAfterCached)
    }

    @Test("force: true bypasses the cache")
    func forceBypassesCache() async throws {
        var output = ProbeOutput()
        output.devices = try Fixtures.devicesJSON()
        let (inspector, runner, _) = makeInspector(output)

        _ = await inspector.inspect()
        let first = await runner.commands.count
        _ = await inspector.inspect(force: true)
        #expect(await runner.commands.count > first)
    }

    @Test("Command Line Tools-only machine fails Xcode but passes CLT")
    func commandLineToolsOnly() async {
        var output = ProbeOutput()
        output.xcodeSelect = "/Library/Developer/CommandLineTools\n"
        output.xcodeBuild = ""
        output.devices = Data(#"{"result":{"devices":[]}}"#.utf8)
        let (inspector, _, _) = makeInspector(output)

        let report = await inspector.inspect(force: true)
        #expect(report.xcodePath == nil)
        #expect(report.xcodeVersion == nil)
        #expect(report.diagnostics.first { $0.id == .xcodeInstalled }?.status == .fail)
        #expect(report.diagnostics.first { $0.id == .commandLineTools }?.status == .pass)
    }

    @Test("Old Swift version downgrades Command Line Tools to warning")
    func oldSwiftWarns() async {
        var output = ProbeOutput()
        output.swiftVersion = "Swift version 5.9.2 (swiftlang-5.9.2.2.56)\n"
        output.devices = Data(#"{"result":{"devices":[]}}"#.utf8)
        let (inspector, _, _) = makeInspector(output)
        let report = await inspector.inspect(force: true)
        #expect(report.diagnostics.first { $0.id == .commandLineTools }?.status == .warn)
    }

    @Test("Missing devicectl fails Command Line Tools")
    func missingDevicectlFailsCLT() async {
        var output = ProbeOutput()
        output.devicectlFindExitCode = 1
        output.devices = Data()
        let (inspector, _, _) = makeInspector(output)
        let report = await inspector.inspect(force: true)
        #expect(report.diagnostics.first { $0.id == .commandLineTools }?.status == .fail)
    }

    @Test("Developer Mode disabled on one device fails the developerMode check")
    func developerModeDisabled() async throws {
        var output = ProbeOutput()
        output.devices = Data(#"""
        {"result":{"devices":[{"identifier":"X","hardwareProperties":{"productType":"iPhone17,1"},
         "deviceProperties":{"developerModeStatus":"disabled"},
         "connectionProperties":{"pairingState":"paired","tunnelState":"connected"}}]}}
        """#.utf8)
        let (inspector, _, _) = makeInspector(output)
        let report = await inspector.inspect(force: true)
        #expect(report.diagnostics.first { $0.id == .developerMode }?.status == .fail)
        #expect(report.diagnostics.first { $0.id == .developerMode }?.remediation == .openDeveloperSettings)
    }

    @Test("No devices yields warn/unreachable diagnostics without crashing")
    func noDevices() async {
        var output = ProbeOutput()
        output.devices = Data(#"{"result":{"devices":[]}}"#.utf8)
        let (inspector, _, _) = makeInspector(output)
        let report = await inspector.inspect(force: true)
        #expect(report.diagnostics.first { $0.id == .deviceReachability }?.status == .warn)
        #expect(report.diagnostics.first { $0.id == .wirelessPairing }?.status == .unknown)
        #expect(report.diagnostics.first { $0.id == .developerMode }?.status == .unknown)
    }

    @Test("All failing commands produce diagnostic failures")
    func allCommandsFail() async {
        let output = ProbeOutput(failEverything: true)
        let (inspector, _, _) = makeInspector(output)
        let report = await inspector.inspect(force: true)
        #expect(report.diagnostics.first { $0.id == .xcodeInstalled }?.status == .fail)
        #expect(report.diagnostics.first { $0.id == .commandLineTools }?.status == .fail)
        #expect(report.diagnostics.first { $0.id == .signingIdentity }?.status == .fail)
        #expect(report.diagnostics.first { $0.id == .xcodeAccount }?.status == .warn)
        #expect(report.account.isSignedIn == false)
        #expect(report.signingIdentities.isEmpty)
    }

    @Test("Non-Apple-Development identities are filtered out")
    func identityFiltering() async {
        var output = ProbeOutput()
        output.identities = """
          1) ABC "Some Other Certificate"
          2) DEF "Apple Development: Someone (TEAM123456)"
          3) GHI "Apple Distribution: Someone (TEAM123456)"
        """
        output.devices = Data(#"{"result":{"devices":[]}}"#.utf8)
        let (inspector, _, _) = makeInspector(output)
        let report = await inspector.inspect(force: true)
        #expect(report.signingIdentities == ["Apple Development: Someone (TEAM123456)"])
    }
}
