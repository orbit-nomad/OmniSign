import Foundation

public actor DemoRenewalBackend: RenewalBackend {
    public nonisolated let isDemo = true
    private let scenario: DemoScenario
    public nonisolated let preferredClock: (any ClockProtocol)?
    private let clock: any ClockProtocol
    private let stageTimeScale: Double
    private var automaticRuns: [UUID: Int] = [:]
    private var recoveringUntil: [UUID: Date] = [:]

    public init(scenario: DemoScenario = DemoDataProvider.scenario, clock: (any ClockProtocol)? = nil) {
        self.scenario = scenario
        let timeline = clock ?? DemoClock(base: scenario.simulatedNow, speed: scenario.speed)
        self.clock = timeline
        self.preferredClock = timeline
        self.stageTimeScale = (timeline as? DemoClock)?.speed ?? 1
    }

    public func initialSnapshot() async -> SchedulerSnapshot? {
        SchedulerSnapshot(devices: scenario.devices, apps: scenario.apps, jobs: scenario.jobs,
                          account: (await probe()).account, isDemoMode: true)
    }

    public func probe() async -> EnvironmentReport {
        let now = await clock.now
        let checks = DiagnosticCheck.ID.allCases.map {
            DiagnosticCheck(id: $0, title: $0.rawValue,
                detail: $0 == .xcodeInstalled ? "演示模式：未检测真实环境" : "演示模式",
                status: .pass, checkedAt: now)
        }
        return EnvironmentReport(diagnostics: checks, account: AppleAccountStatus(teamID: "DEMO123456", teamName: "OmniSign Demo",
            isSignedIn: true, accountKind: .freePersonal, appIDsUsedInLast7Days: 4,
            activeAppsPerDevice: Dictionary(uniqueKeysWithValues: scenario.devices.map { device in
                (device.id, scenario.apps.filter { $0.platform == device.platform }.count)
            })))
    }

    public func discoverDevices() async throws -> [ManagedDevice] {
        let now = await clock.now
        return scenario.devices.map { device in
            var device = device
            let locked = recoveringUntil[device.id].map { $0 > now } ?? false
            device.isLocked = locked
            device.lastSeenAt = locked ? nil : now
            return device
        }
    }

    public func renew(_ job: RenewalJob, app: SignedApp, device: ManagedDevice,
                      progress: @escaping @Sendable (RenewalStage, Double) -> Void) async throws -> RenewalOutcome {
        guard app.platform != .watch && device.platform != .watch else {
            throw RenewalError.configurationInvalid("Watch apps install through their iPhone companion")
        }
        let start = await clock.now
        if let deadline = recoveringUntil[device.id], deadline > start { throw RenewalError.deviceLocked }
        let failure: ScriptedFailure?
        if job.trigger == .manual {
            failure = nil
        } else {
            automaticRuns[app.id, default: 0] += 1
            let ordinal = automaticRuns[app.id]
            failure = scenario.scriptedFailures.first { $0.appID == app.id && $0.automaticRun == ordinal }
        }
        let stages = app.isWatchCompanion ? RenewalStage.allCases : Array(RenewalStage.allCases.dropLast())
        let seedProgress: Double
        if case .running(_, _, let value) = job.state { seedProgress = value }
        else { seedProgress = 0 }
        for (index, stage) in stages.enumerated() {
            let fraction = Double(index) / Double(stages.count)
            if fraction + 1 / Double(stages.count) < seedProgress { continue }
            progress(stage, max(fraction, seedProgress))
            try await clock.sleep(for: .seconds((Double(index + 1) * 0.35 + 0.25) * stageTimeScale))
            if stage == .installing, let failure {
                recoveringUntil[device.id] = (await clock.now).addingTimeInterval(failure.recoveryDelay.timeInterval)
                throw failure.reason
            }
        }
        let end = await clock.now
        let expiration = end.addingTimeInterval(7 * 86400)
        let team = app.teamID ?? "DEMO123456"
        let profile = ProvisioningProfileInfo(name: "Demo Provisioning Profile", uuid: stableID(job.id.uuidString),
            teamID: team, teamName: "OmniSign Demo", appIDName: app.displayName,
            applicationIdentifier: team + "." + app.bundleID, creationDate: end, expirationDate: expiration,
            provisionedDeviceUDIDs: [device.udid], platforms: ["iOS"], entitlements: [:], getTaskAllow: true)
        progress(stages.last ?? .verifying, 1)
        var result = RenewalOutcome(appID: app.id, deviceID: device.id, installedVersion: app.installedVersion ?? "1.0",
                              newExpiration: expiration, profile: profile, buildDuration: end.timeIntervalSince(start))
        result.phoneReceipt = InstallReceipt(deviceID: device.id, bundleID: app.bundleID,
            build: result.installedVersion ?? "1.0", profile: profile.uuid, expires: expiration, verifiedAt: end)
        if app.isWatchCompanion, let watch = scenario.devices.first(where: { $0.companionDeviceID == device.id }) {
            result.watchReceipt = InstallReceipt(deviceID: watch.id, bundleID: app.bundleID + ".watch",
                build: result.installedVersion ?? "1.0", profile: UUID(), expires: expiration.addingTimeInterval(-120), verifiedAt: end)
            result.newExpiration = expiration.addingTimeInterval(-120)
        }
        return result
    }
}
