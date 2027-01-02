import Foundation

extension DeviceSession {
    /// A search for the iOS ID can also return the companion or an extension.
    /// Only adopt an existing Xcode build with a unique, exact profile match.
    func observe(team: String, previous: InstallReceipt?, directory: URL) async throws -> InstallReceipt? {
        guard let app = try await installed() else { return nil }
        let candidates = try await profiles()
        let now = await clock.now
        if let old = previous, old.deviceID == device.id, old.bundleID == bundle,
           old.build == app.version, candidates[old.profile] == old.expires {
            return InstallReceipt(deviceID: device.id, bundleID: bundle, build: app.version,
                                  profile: old.profile, expires: old.expires, verifiedAt: now)
        }
        let parser = ProvisioningProfileParser(processRunner: runner)
        var matches: [InstallReceipt] = []
        for (id, expiry) in candidates {
            try Task.checkCancellation()
            let path = directory.appendingPathComponent(id.uuidString + ".mobileprovision")
            guard FileManager.default.fileExists(atPath: path.path),
                  let profile = try? await parser.parse(contentsOf: path),
                  profile.uuid == id, profile.expirationDate == expiry,
                  profile.teamID == team, profile.getTaskAllow, profile.applicationIdentifier == team + "." + bundle,
                  profile.provisionedDeviceUDIDs.contains(where: {
                      $0.caseInsensitiveCompare(device.hardwareID ?? device.udid) == .orderedSame
                  }) else { continue }
            matches.append(InstallReceipt(deviceID: device.id, bundleID: bundle, build: app.version,
                                          profile: id, expires: expiry, verifiedAt: now))
        }
        return matches.count == 1 ? matches.first : nil
    }
}

extension SigningPipeline {
    func inspect(_ original: SignedApp, devices: [ManagedDevice]) async -> SignedApp {
        var app = original
        app.verificationPending = true
        guard let target = app.destination, let team = app.teamID,
              let phone = devices.first(where: { $0.id == target.deviceID && $0.isPaired && $0.platform == app.platform })
        else { return app }
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Developer/Xcode/UserData/Provisioning Profiles")
        let host = DeviceSession(device: phone, bundle: app.bundleID, runner: runner, clock: clock)
        do {
            let prior = try await store.receipt(appID: app.id, deviceID: phone.id)
            app.phoneReceipt = try await host.observe(team: team, previous: prior ?? app.phoneReceipt, directory: directory)
            let checkWatch = !target.syncWatchViaPhone || devices.contains {
                $0.id == target.watchID && $0.isPaired && $0.lastSeenAt != nil && $0.isLocked != true
            }
            if checkWatch, let watch = try await watchSession(for: app, phone: phone) {
                let prior = try await store.receipt(appID: app.id, deviceID: watch.device.id)
                app.watchReceipt = try await watch.observe(team: team, previous: prior ?? app.watchReceipt, directory: directory)
            }
            app.verificationPending = !checkWatch
            app.deviceExpirations = nil
            app.expirationDate = nil
            app.expirationDate = app.renewalExpiry
            app.installedVersion = app.phoneReceipt?.build
            app.profileUUID = app.phoneReceipt?.profile
        } catch { /* Preserve the last confirmed times while a device is offline. */ }
        return app
    }
}
