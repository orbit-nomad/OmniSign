import Foundation

public actor SigningPipeline {
    let runner: any ProcessRunning
    private let parser: ProvisioningProfileParser
    public static var userProfileFolders: [URL] { XcodeProfiles.userFolders }
    private let xcodeProfiles: XcodeProfiles?
    private let policy: RenewalPolicy
    let store: StateStore
    let clock: any ClockProtocol
    private let accountKind: AccountKind
    private var jobs: [UUID: Task<RenewalOutcome, any Error>] = [:]
    private var active: [UUID: RenewalJob] = [:]
    private var waiting: [Waiter] = []
    private var profileCache: [URL: CachedProfile] = [:]

    private struct CachedProfile {
        let modifiedAt: Date
        let uuid: UUID
    }

    private struct Waiter {
        let token: UUID
        let job: RenewalJob
        let expiration: Date?
        let continuation: CheckedContinuation<Void, any Error>
    }

    public init(runner: any ProcessRunning, parser: ProvisioningProfileParser,
                policy: RenewalPolicy, store: StateStore, clock: any ClockProtocol = SystemClock(),
                accountKind: AccountKind = .freePersonal, profileFolders: [URL] = []) {
        self.runner = runner
        self.parser = parser
        self.policy = policy
        self.store = store
        self.clock = clock
        self.accountKind = accountKind
        self.xcodeProfiles = !profileFolders.isEmpty && store.mode == .live ?
            XcodeProfiles(folders: profileFolders,
                recovery: store.directory.appendingPathComponent("profile-recovery"), parser: parser) : nil
    }

    public func renew(_ job: RenewalJob, app: SignedApp, device: ManagedDevice,
                      progress: @escaping @Sendable (RenewalStage, Double) -> Void) async throws -> RenewalOutcome {
        guard jobs[job.id] == nil else { throw RenewalError.configurationInvalid("Job is already running") }
        try Task.checkCancellation()
        let task = Task {
            try await acquire(job, expiration: app.expirationDate)
            defer {
                active.removeValue(forKey: job.id)
                admitWaitingJobs()
            }
            return try await execute(job, app: app, device: device, progress: progress)
        }
        jobs[job.id] = task
        defer { jobs.removeValue(forKey: job.id) }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    func recoverProfiles() throws {
        try xcodeProfiles?.restore()
    }

    public func cancel(jobID: UUID) {
        jobs[jobID]?.cancel()
        removeWaiter(jobID)
    }

    private func acquire(_ job: RenewalJob, expiration: Date?) async throws {
        try Task.checkCancellation()
        let token = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiting.append(Waiter(token: token, job: job, expiration: expiration, continuation: continuation))
                admitWaitingJobs()
            }
        } onCancel: {
            Task { await self.removeWaiter(job.id, token: token) }
        }
    }

    private func removeWaiter(_ id: UUID, token: UUID? = nil) {
        guard let index = waiting.firstIndex(where: { $0.job.id == id && (token == nil || $0.token == token) })
        else { return }
        waiting.remove(at: index).continuation.resume(throwing: CancellationError())
    }

    private func admitWaitingJobs() {
        waiting.sort {
            if ($0.job.trigger == .manual) != ($1.job.trigger == .manual) {
                return $0.job.trigger != .manual
            }
            return ($0.expiration ?? .distantFuture) < ($1.expiration ?? .distantFuture)
        }
        // The Xcode profile cache is shared across schemes and devices.
        let limit = xcodeProfiles == nil ? min(2, max(1, policy.maxConcurrentBuilds)) : 1
        while active.count < limit,
              let index = waiting.firstIndex(where: { waiter in
                  !active.values.contains { $0.deviceID == waiter.job.deviceID || $0.appID == waiter.job.appID }
              }) {
            let waiter = waiting.remove(at: index)
            active[waiter.job.id] = waiter.job
            waiter.continuation.resume()
        }
    }

    private func execute(_ job: RenewalJob, app: SignedApp, device: ManagedDevice,
                         progress: @Sendable (RenewalStage, Double) -> Void) async throws -> RenewalOutcome {
        try Task.checkCancellation()
        guard store.mode == .live else { throw RenewalError.configurationInvalid("Live signing requires a live store") }
        guard app.platform != .watch, device.platform != .watch else {
            throw RenewalError.configurationInvalid("Watch apps install through their iPhone companion")
        }
        if device.isDeveloperModeEnabled == false { throw RenewalError.developerModeDisabled }
        guard app.projectPath.hasPrefix("/"), !app.scheme.isEmpty, !app.scheme.contains(".."),
              !app.scheme.hasPrefix("-"), !app.configuration.isEmpty,
              !app.configuration.contains("/"), !app.configuration.contains(".."),
              !app.configuration.hasPrefix("-") else {
            throw RenewalError.configurationInvalid("Invalid project path, scheme, or build configuration")
        }
        guard let target = app.destination, target.deviceID == device.id, device.isPaired,
              app.platform == device.platform, let team = app.teamID, !team.isEmpty,
              job.appID == app.id, job.deviceID == device.id,
              target.automatic || job.trigger == .manual else {
            throw RenewalError.configurationInvalid("请核对所选团队和设备。")
        }
        guard !job.isPhoneOnly || ((job.trigger == .manual || target.syncWatchViaPhone) &&
                                    app.isWatchCompanion && device.platform == .iPhone) else {
            throw RenewalError.configurationInvalid("iPhone")
        }
        let project = URL(fileURLWithPath: app.projectPath).standardizedFileURL
        guard FileManager.default.fileExists(atPath: project.path) else {
            throw RenewalError.projectUnreadable(project.path)
        }
        let projectFlag: String
        switch project.pathExtension {
        case "xcworkspace": projectFlag = "-workspace"
        case "xcodeproj": projectFlag = "-project"
        default: throw RenewalError.projectUnreadable(app.projectPath)
        }
        let buildDirectory = try await store.buildDirectory(for: app.id)
        let base = [projectFlag, project.path, "-scheme", app.scheme, "-configuration", app.configuration]
        let destination = ["-destination", "generic/platform=iOS"]
        let started = await clock.monotonicTime
        progress(.resolving, 0)
        let settings = try await command("xcodebuild", base + ["-showBuildSettings", "-json", "-derivedDataPath", buildDirectory.path] + destination,
                                         stage: .resolving)
        let builds = (try? JSONSerialization.jsonObject(with: settings.stdout)) as? [[String: Any]]
        let targetSettings = builds?.compactMap { $0["buildSettings"] as? [String: Any] }.first {
            $0["PRODUCT_BUNDLE_IDENTIFIER"] as? String == app.bundleID
        }
        guard targetSettings?["DEVELOPMENT_TEAM"] as? String == team,
              let name = targetSettings?["FULL_PRODUCT_NAME"] as? String, name.hasSuffix(".app"),
              !name.contains("/") else { throw RenewalError.configurationInvalid("请检查 Scheme、团队和构建配置。") }
        let installedBefore = try await installedApps(device, stage: .resolving)
        let phone = DeviceSession(device: device, bundle: app.bundleID, runner: runner, clock: clock)
        // An iPhone-only job still validates the embedded Watch app against the paired hardware.
        let watch = try await watchSession(for: app, phone: device, validatePackageOnly: job.isPhoneOnly)
        let current = try phone.read(installedBefore)
        let wrist = job.isPhoneOnly ? nil : try await watch?.reconnectWatch()
        if job.trigger != .manual && (current == nil || (!job.isPhoneOnly && watch != nil && wrist == nil)) {
            throw RenewalError.configurationInvalid("请先手动安装。")
        }
        try await phone.requireIdle(current)
        if !job.isPhoneOnly { try await watch?.requireIdle(wrist) }
        let products = buildDirectory.appendingPathComponent("Build/Products/\(app.configuration)-iphoneos")
        let bundle = products.appendingPathComponent(name)
        if !job.isPhoneOnly, let watch, let receipt = try await store.receipt(appID: app.id, deviceID: device.id),
           receipt.bundleID == app.bundleID, receipt.build == current?.version,
           app.watchReceipt?.build != receipt.build, receipt.expires > (await clock.now),
           FileManager.default.fileExists(atPath: bundle.path),
           try await phone.profiles()[receipt.profile] == receipt.expires,
           try await readProfile(at: bundle.appendingPathComponent("embedded.mobileprovision")).uuid == receipt.profile,
           try DeploymentPackage.info(bundle)["CFBundleVersion"] as? String == receipt.build {
            // Resume the interrupted transfer from the exact package already verified on iOS.
            var pending = app
            pending.phoneReceipt = nil
            pending.expirationDate = pending.watchReceipt?.expires
            return try await deploy(app: pending, host: phone, watch: watch, current: current, wrist: wrist,
                bundle: bundle, build: receipt.build, team: team, started: started, manual: job.trigger == .manual,
                progress: progress)
        }
        let watchBuild = job.isPhoneOnly ? app.watchReceipt?.build : wrist?.version
        let attempts = [current?.version, watchBuild, targetSettings?["CURRENT_PROJECT_VERSION"] as? String].compactMap { $0 }
        let buildNumber = try Self.nextBuild(attempts)
        let existing = Self.activeBundleIDs(installedBefore, including: app.bundleID)
        let now = await clock.now
        let reusableProfile: Bool
        if let uuid = app.profileUUID, !existing.contains(app.bundleID),
           let profile = try await store.loadProfile(uuid: uuid) {
            reusableProfile = profile.expirationDate > now &&
                profile.applicationIdentifier == "\(profile.teamID).\(app.bundleID)" &&
                (app.teamID == nil || app.teamID == profile.teamID)
        } else {
            reusableProfile = false
        }
        let needsReservation = !existing.contains(app.bundleID) && !reusableProfile
        // A retry gets its own token so its failure cannot release an
        // unresolved reservation left by a prior process that crashed.
        let reservationID = UUID()
        try Task.checkCancellation()
        try await store.reserveProvisioning(jobID: reservationID, bundleID: app.bundleID, deviceID: device.id,
            installed: existing, isNewAppID: needsReservation,
            accountKind: accountKind, now: now)

        progress(.provisioning, 0.2)
        let build = base + destination
            + ["-derivedDataPath", buildDirectory.path, "-allowProvisioningUpdates", "ONLY_ACTIVE_ARCH=NO",
               "CURRENT_PROJECT_VERSION=" + buildNumber, "build"]
        let compile: @Sendable () async throws -> Void = { [self] in
            do { _ = try await command("xcodebuild", build, stage: .provisioning, timeout: .seconds(900)) }
            catch RenewalError.projectUnreadable {
                try FileManager.default.removeItem(at: buildDirectory)
                _ = try await command("xcodebuild", build, stage: .provisioning, timeout: .seconds(900))
            }
        }
        let previousProfiles: Set<UUID>
        do {
            if let xcodeProfiles, accountKind == .freePersonal {
                var targets = [team + "." + phone.bundle: device.hardwareID ?? device.udid]
                if let watch { targets[team + "." + watch.bundle] = watch.device.hardwareID ?? watch.device.udid }
                previousProfiles = try await xcodeProfiles.withFreshProfiles(team: team, devices: targets, build: compile)
            } else {
                try await compile()
                previousProfiles = []
            }
        } catch {
            if needsReservation { try await store.releaseProvisioning(jobID: reservationID) }
            throw error
        }
        if needsReservation {
            let provisionedAt = await clock.now
            try await store.recordProvisioning(jobID: reservationID, at: provisionedAt)
        }

        progress(.signing, 0.4)
        return try await deploy(app: app, host: phone, watch: watch, current: current, wrist: wrist,
            bundle: bundle, build: buildNumber, team: team, started: started, manual: job.trigger == .manual,
            phoneOnly: job.isPhoneOnly, previousProfiles: previousProfiles, progress: progress)
    }

    func readProfile(at url: URL) async throws -> ProvisioningProfileInfo {
        let modifiedAt = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if let cached = profileCache[url], cached.modifiedAt == modifiedAt,
           let profile = try await store.loadProfile(uuid: cached.uuid) { return profile }
        let profile = try await parser.parse(contentsOf: url)
        try await store.saveProfile(profile)
        if let modifiedAt { profileCache[url] = CachedProfile(modifiedAt: modifiedAt, uuid: profile.uuid) }
        return profile
    }

    func repairSignature(bundle: URL, teamID: String, entitlements: Data) async throws {
        let identities = try await command("security", ["find-identity", "-v", "-p", "codesigning"], stage: .signing)
        let identity = identities.output.split(separator: "\n").first {
            $0.contains("Apple Development:") && $0.contains("(\(teamID))")
        }?.split(separator: "\"").dropFirst().first
        guard let identity,
              (try? PropertyListSerialization.propertyList(from: entitlements, format: nil)) is [String: Any] else {
            throw RenewalError.codesignFailed("Could not resolve signing identity and entitlements for team \(teamID)")
        }
        let temporary = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
            appropriateFor: FileManager.default.temporaryDirectory, create: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let plist = temporary.appendingPathComponent("entitlements.plist")
        try entitlements.write(to: plist)
        _ = try await command("codesign", ["--force", "--sign", String(identity), "--entitlements", plist.path,
                                          bundle.path], stage: .signing)
        _ = try await command("codesign", ["--verify", "--deep", "--strict", bundle.path], stage: .signing)
    }

    func installedApps(_ device: ManagedDevice, stage: RenewalStage) async throws -> [[String: Any]] {
        let data: Data
        do {
            data = try await deviceJSON(runner: runner, arguments: ["device", "info", "apps", "--device", device.udid])
        } catch ProcessError.timedOut { throw RenewalError.deviceUnreachable }
        catch let error as CocoaError where error.code == .fileReadCorruptFile {
            throw RenewalError.verificationFailed("Device returned invalid app inventory")
        } catch let error as RenewalError {
            if case .unknown(let details, _) = error, stage == .verifying {
                throw RenewalError.verificationFailed(details)
            }
            throw error
        } catch {
            try Task.checkCancellation()
            if stage == .verifying { throw RenewalError.verificationFailed(String(describing: error)) }
            throw error
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = root["result"] as? [String: Any],
              let apps = (result["apps"] ?? result["installedApps"]) as? [[String: Any]] else {
            throw RenewalError.verificationFailed("Unrecognized device app inventory")
        }
        return apps
    }

    static func activeBundleIDs(_ apps: [[String: Any]], including current: String) -> Set<String> {
        Set(apps.filter {
            bundleID($0) == current ||
            (($0["builtByDeveloper"] as? Bool ?? true) && ($0["appClip"] as? Bool != true))
        }.compactMap(bundleID))
    }

    private static func bundleID(_ app: [String: Any]) -> String? {
        (app["bundleIdentifier"] ?? app["bundleID"] ?? app["identifier"]) as? String
    }

    func command(_ executable: String, _ arguments: [String], stage: RenewalStage,
                         timeout: Duration = .seconds(60)) async throws -> CommandResult {
        try Task.checkCancellation()
        let result: CommandResult
        do {
            result = try await runner.run(Command(executable: URL(fileURLWithPath: "/usr/bin/" + executable),
                                                   arguments: arguments, timeout: timeout, stdoutLimit: 16_777_216))
        } catch ProcessError.timedOut {
            if stage == .installing { throw RenewalError.deviceUnreachable }
            throw RenewalError.timeout(stage: stage)
        } catch let error as RenewalError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            if stage == .provisioning { throw RenewalError.provisioningFailed(String(describing: error)) }
            throw error
        }
        guard result.exitCode != 0 else { return result }
        let details = result.errorOutput + "\n" + result.output
        let classified = ErrorClassifier.classify(stderr: details, exitCode: result.exitCode, stage: stage)
        guard case .unknown = classified else { throw classified }
        switch stage {
        case .provisioning: throw RenewalError.provisioningFailed(details)
        case .verifying: throw RenewalError.verificationFailed(details)
        case .signing: throw RenewalError.codesignFailed(details)
        case .installing: throw RenewalError.installRejected(code: Int(result.exitCode), message: details)
        default: throw classified
        }
    }
}
