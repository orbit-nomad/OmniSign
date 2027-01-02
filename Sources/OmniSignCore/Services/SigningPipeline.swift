import Foundation

public actor SigningPipeline {
    private let runner: any ProcessRunning
    private let parser: ProvisioningProfileParser
    private let policy: RenewalPolicy
    private let store: StateStore
    private let clock: any ClockProtocol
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
                accountKind: AccountKind = .freePersonal) {
        self.runner = runner
        self.parser = parser
        self.policy = policy
        self.store = store
        self.clock = clock
        self.accountKind = accountKind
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
        while active.count < min(2, max(1, policy.maxConcurrentBuilds)),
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
        let original = URL(fileURLWithPath: app.projectPath).standardizedFileURL
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let revision = app.revision ?? BuildRevision()
        if revision.source != .workingCopy {
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        }
        defer {
            if revision.source != .workingCopy { try? FileManager.default.removeItem(at: scratch) }
        }
        let project = try await ProjectSource(runner: runner, store: store)
            .prepare(original, target: revision, scratch: scratch)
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
        let base = [projectFlag, project.path, "-scheme", app.scheme]
        let destination = ["-destination", "generic/platform=ios"]
        let started = await clock.monotonicTime
        progress(.resolving, 0)
        let settings = try await command("xcodebuild", base + ["-showBuildSettings", "-json"] + destination,
                                         stage: .resolving)
        let builds = (try? JSONSerialization.jsonObject(with: settings.stdout)) as? [[String: Any]]
        let targetSettings = builds?.compactMap { $0["buildSettings"] as? [String: Any] }.first {
            $0["PRODUCT_BUNDLE_IDENTIFIER"] as? String == app.bundleID
        }
        let installedBefore = try await installedApps(device, stage: .resolving)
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
        let build = base + ["-configuration", app.configuration] + destination
            + ["-derivedDataPath", buildDirectory.path, "-allowProvisioningUpdates", "build"]
        do {
            do { _ = try await command("xcodebuild", build, stage: .provisioning, timeout: .seconds(900)) }
            catch RenewalError.projectUnreadable {
                try FileManager.default.removeItem(at: buildDirectory)
                _ = try await command("xcodebuild", build, stage: .provisioning, timeout: .seconds(900))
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
        let products = buildDirectory.appendingPathComponent("Build/Products/\(app.configuration)-iphoneos")
        let bundle = try locateBundle(in: products, bundleID: app.bundleID,
                                      productName: targetSettings?["FULL_PRODUCT_NAME"] as? String)
        let profileURL = bundle.appendingPathComponent("embedded.mobileprovision")
        let profile = try await readProfile(at: profileURL)
        guard !profile.isExpired(at: await clock.now) else {
            throw RenewalError.verificationFailed("Built profile has expired")
        }
        let entitlements = try await command("codesign", ["-d", "--entitlements", ":-", bundle.path], stage: .signing)
        do { _ = try await command("codesign", ["--verify", "--deep", "--strict", bundle.path], stage: .signing) }
        catch RenewalError.codesignFailed {
            try await repairSignature(bundle: bundle, teamID: profile.teamID, entitlements: entitlements.stdout)
        }

        progress(.installing, 0.6)
        _ = try await command("xcrun", ["devicectl", "device", "install", "app", "--device", device.udid, bundle.path],
                              stage: .installing, timeout: .seconds(180))

        progress(.verifying, 0.8)
        let installed = try await installedApps(device, stage: .verifying)
        guard let match = installed.first(where: { Self.bundleID($0) == app.bundleID }) else {
            throw RenewalError.verificationFailed("Bundle ID missing from installed apps")
        }
        let verifiedAt = await clock.now
        try await store.recordInstalledApps(Self.activeBundleIDs(installed, including: app.bundleID),
                                            deviceID: device.id, at: verifiedAt)

        if app.isWatchCompanion {
            progress(.watchSync, 0.95)
            try await clock.sleep(for: .seconds(5))
        }
        progress(app.isWatchCompanion ? .watchSync : .verifying, 1)
        let identifiedVersion = match["version"] ?? match["bundleShortVersion"] ?? match["bundleVersion"]
        return RenewalOutcome(appID: app.id, deviceID: device.id,
                              installedVersion: identifiedVersion as? String, newExpiration: profile.expirationDate,
                              profile: profile, buildDuration: await clock.monotonicTime - started)
    }

    private func readProfile(at url: URL) async throws -> ProvisioningProfileInfo {
        let modifiedAt = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if let cached = profileCache[url], cached.modifiedAt == modifiedAt,
           let profile = try await store.loadProfile(uuid: cached.uuid) { return profile }
        let profile = try await parser.parse(contentsOf: url)
        try await store.saveProfile(profile)
        if let modifiedAt { profileCache[url] = CachedProfile(modifiedAt: modifiedAt, uuid: profile.uuid) }
        return profile
    }

    private func repairSignature(bundle: URL, teamID: String, entitlements: Data) async throws {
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

    private func locateBundle(in products: URL, bundleID: String, productName: String?) throws -> URL {
        let paths = (try? FileManager.default.contentsOfDirectory(at: products, includingPropertiesForKeys: nil)) ?? []
        let candidates = paths.filter { $0.pathExtension == "app" }
        if let match = candidates.first(where: { Bundle(url: $0)?.bundleIdentifier == bundleID }) { return match }
        throw RenewalError.codesignFailed("Could not find \(productName ?? bundleID) in \(products.path)")
    }

    private func installedApps(_ device: ManagedDevice, stage: RenewalStage) async throws -> [[String: Any]] {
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

    private static func activeBundleIDs(_ apps: [[String: Any]], including current: String) -> Set<String> {
        Set(apps.filter {
            bundleID($0) == current ||
            (($0["builtByDeveloper"] as? Bool ?? true) && ($0["appClip"] as? Bool != true))
        }.compactMap(bundleID))
    }

    private static func bundleID(_ app: [String: Any]) -> String? {
        (app["bundleIdentifier"] ?? app["bundleID"] ?? app["identifier"]) as? String
    }

    private func command(_ executable: String, _ arguments: [String], stage: RenewalStage,
                         timeout: Duration = .seconds(60)) async throws -> CommandResult {
        try Task.checkCancellation()
        let result: CommandResult
        do {
            result = try await runner.run(Command(executable: URL(fileURLWithPath: "/usr/bin/" + executable),
                                                   arguments: arguments, timeout: timeout))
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
