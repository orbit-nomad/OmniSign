import Foundation

extension SigningPipeline {
    static func nextBuild(_ values: [String]) throws -> String {
        guard let latest = values.max(by: { $0.compare($1, options: .numeric) == .orderedAscending }),
              latest.wholeMatch(of: /[0-9]{1,9}(\.[0-9]{1,2}){0,2}/) != nil else {
            throw RenewalError.configurationInvalid("CFBundleVersion")
        }
        var parts = latest.split(separator: ".").compactMap { Int($0) }
        for i in parts.indices.reversed() {
            if i == 0 || parts[i] < 99 { parts[i] += 1; break }
            parts[i] = 0
        }
        return parts.map(String.init).joined(separator: ".")
    }

    func watchSession(for app: SignedApp, phone: ManagedDevice, validatePackageOnly: Bool = false) async throws -> DeviceSession? {
        guard let binding = app.destination else { throw RenewalError.configurationInvalid("Device") }
        guard app.isWatchCompanion || binding.watchID != nil || binding.watchBundleID != nil else { return nil }
        guard let id = binding.watchID, let bundle = binding.watchBundleID, !bundle.isEmpty,
              phone.platform == .iPhone else { throw RenewalError.configurationInvalid("Apple Watch") }
        let devices = try await DeviceDiscoveryService(runner: runner).discover()
        var candidate = devices.first { $0.id == id }
        if candidate == nil, validatePackageOnly, binding.syncWatchViaPhone {
            // CoreDevice can omit an offline Watch. Only use the selected, previously paired hardware
            // for local package checks, never for a direct installation or a mismatched pairing.
            let snapshot = try await store.loadSnapshot(recoverCorruption: false)
            candidate = snapshot.devices.first {
                $0.id == id && $0.companionDeviceID == phone.id && $0.hardwareID?.isEmpty == false
            }
        }
        guard let watch = candidate, watch.platform == .watch, watch.isPaired,
              watch.companionDeviceID == nil || watch.companionDeviceID == phone.id else {
            throw RenewalError.deviceUnreachable
        }
        if !validatePackageOnly {
            guard watch.isLocked != true else { throw RenewalError.deviceLocked }
            guard watch.isDeveloperModeEnabled != false else { throw RenewalError.developerModeDisabled }
        }
        return DeviceSession(device: watch, bundle: bundle, runner: runner, clock: clock)
    }

    private func signed(_ url: URL, session: DeviceSession, team: String, build: String,
                        workout: Bool = false) async throws -> DeploymentPackage {
        guard !((try url.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink ?? true) else {
            throw RenewalError.verificationFailed("Unexpected bundle link")
        }
        if let supported = session.device.architectures, !supported.isEmpty {
            guard let binary = try DeploymentPackage.info(url)["CFBundleExecutable"] as? String,
                  !binary.isEmpty, !binary.contains("/"), binary != ".", binary != ".." else {
                throw RenewalError.verificationFailed("CFBundleExecutable")
            }
            let slices = try await command("lipo", ["-archs", url.appendingPathComponent(binary).path], stage: .signing)
            guard !Set(slices.output.split(whereSeparator: \.isWhitespace).map(String.init)).isDisjoint(with: supported)
            else { throw RenewalError.verificationFailed("构建与此设备不兼容：" + session.device.name) }
        }
        let profile = try await readProfile(at: url.appendingPathComponent("embedded.mobileprovision"))
        let ent = try await command("codesign", ["-d", "--entitlements", "-", "--xml", url.path], stage: .signing)
        let pkg = try DeploymentPackage.validate(url: url, profile: profile, entitlements: ent.stdout,
            team: team, session: session, now: await clock.now, workout: workout)
        guard pkg.build == build else { throw RenewalError.verificationFailed("CFBundleVersion · " + session.bundle) }
        do { _ = try await command("codesign", ["--verify", "--deep", "--strict", url.path], stage: .signing) }
        catch RenewalError.codesignFailed {
            try await repairSignature(bundle: url, teamID: team, entitlements: ent.stdout)
        }
        return pkg
    }

    private func children(_ dir: URL, suffix: String) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: dir.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == suffix }
    }

    private func validatePlugins(_ parent: DeploymentPackage, session: DeviceSession, team: String) async throws {
        for url in try children(parent.url.appendingPathComponent("PlugIns"), suffix: "appex") {
            guard let bundle = try DeploymentPackage.info(url)["CFBundleIdentifier"] as? String,
                  bundle.hasPrefix(session.bundle + ".") else { throw RenewalError.verificationFailed("App extension") }
            let plugin = DeviceSession(device: session.device, bundle: bundle, runner: runner, clock: clock)
            let pkg = try await signed(url, session: plugin, team: team, build: parent.build)
            guard pkg.profile.expirationDate >= parent.profile.expirationDate.addingTimeInterval(-300)
            else { throw RenewalError.profileUnchanged }
        }
    }

    private func install(_ pkg: DeploymentPackage, on session: DeviceSession, previous: DeviceSession.Installed?,
                         automatic: Bool) async throws -> InstallReceipt {
        if try await session.checkBeforeInstall(previous: previous, pkg: pkg, automatic: automatic) {
            do {
                _ = try await command("xcrun", ["devicectl", "device", "install", "app", "--device",
                                                session.device.udid, pkg.url.path], stage: .installing,
                                      timeout: .seconds(180))
            } catch RenewalError.deviceUnreachable {
                try Task.checkCancellation()
                if let receipt = try? await session.confirm(pkg) { return receipt }
                throw RenewalError.deviceUnreachable
            }
        }
        return try await session.confirm(pkg)
    }

    func deploy(app: SignedApp, host: DeviceSession, watch: DeviceSession?,
                current: DeviceSession.Installed?, wrist: DeviceSession.Installed?,
                bundle: URL, build: String, team: String, started: TimeInterval, manual: Bool, phoneOnly: Bool = false,
                previousProfiles: Set<UUID> = [], progress: @Sendable (RenewalStage, Double) -> Void) async throws -> RenewalOutcome {
        let phone = try await signed(bundle, session: host, team: team, build: build)
        try await validatePlugins(phone, session: host, team: team)
        let nested = try children(bundle.appendingPathComponent("Watch"), suffix: "app")
        guard nested.count == (watch == nil ? 0 : 1) else {
            throw RenewalError.configurationInvalid("请检查所选的 Apple Watch。")
        }
        var companion: DeploymentPackage?
        if let watch, let url = nested.first {
            guard try DeploymentPackage.info(url)["WKCompanionAppBundleIdentifier"] as? String == app.bundleID else {
                throw RenewalError.verificationFailed("WKCompanionAppBundleIdentifier")
            }
            let pkg = try await signed(url, session: watch, team: team, build: build,
                                       workout: app.destination?.requireWorkout == true)
            try await validatePlugins(pkg, session: watch, team: team)
            companion = pkg
        }
        guard !previousProfiles.contains(phone.profile.uuid),
              companion.map({ !previousProfiles.contains($0.profile.uuid) }) ?? true else {
            throw RenewalError.profileUnchanged
        }
        let earliest = phoneOnly ? phone.profile.expirationDate :
            min(phone.profile.expirationDate, companion?.profile.expirationDate ?? .distantFuture)
        let baseline = phoneOnly ? app.phoneReceipt?.expires : app.firstExpiry
        if let baseline, earliest <= baseline { throw RenewalError.profileUnchanged }
        if phoneOnly, current != nil, app.phoneReceipt == nil,
           try await host.profiles()[phone.profile.uuid] == phone.profile.expirationDate {
            throw RenewalError.profileUnchanged
        }
        if let old = app.phoneReceipt, phone.profile.expirationDate < old.expires { throw RenewalError.profileUnchanged }
        if let old = app.watchReceipt, let companion, companion.profile.expirationDate < old.expires {
            throw RenewalError.profileUnchanged
        }
        if !phoneOnly { try await watch?.requireIdle(wrist) }
        progress(.installing, 0.6)
        let receipt = try await install(phone, on: host, previous: current, automatic: !manual)
        try await store.saveReceipt(receipt, appID: app.id)
        progress(.verifying, 0.8)
        let inventory = try await installedApps(host.device, stage: .verifying)
        try await store.recordInstalledApps(Self.activeBundleIDs(inventory, including: app.bundleID),
                                            deviceID: host.device.id, at: await clock.now)
        var verifiedWatch: InstallReceipt?
        if !phoneOnly, let watch, let companion {
            progress(.watchSync, 0.95)
            do {
                verifiedWatch = try await install(companion, on: watch, previous: wrist, automatic: !manual)
            } catch RenewalError.deviceUnreachable {
                _ = try await watch.reconnectWatch()
                verifiedWatch = try await install(companion, on: watch, previous: wrist, automatic: !manual)
            }
            if let verifiedWatch { try await store.saveReceipt(verifiedWatch, appID: app.id) }
        }
        progress(verifiedWatch == nil ? .verifying : .watchSync, 1)
        var outcome = RenewalOutcome(appID: app.id, deviceID: host.device.id, installedVersion: build,
            newExpiration: earliest, profile: phone.profile, buildDuration: await clock.monotonicTime - started)
        outcome.phoneReceipt = receipt
        outcome.watchReceipt = verifiedWatch
        return outcome
    }
}
