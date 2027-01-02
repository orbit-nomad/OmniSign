import Darwin
import Foundation

/// Xcode reuses even a nearly expired development profile if it can see it at build time.
/// Only the live app supplies the user's Xcode directories. Tests use private fixtures.
struct XcodeProfiles: Sendable {
    let folders: [URL]
    let recovery: URL
    let parser: ProvisioningProfileParser

    static var userFolders: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return ["Library/Developer/Xcode/UserData/Provisioning Profiles",
                "Library/MobileDevice/Provisioning Profiles"].map { home.appendingPathComponent($0) }
    }

    private func staging(_ index: Int) -> URL {
        recovery.appendingPathComponent(String(index))
    }

    private func ensureFolder(_ url: URL, create: Bool = false) throws -> Bool {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            guard create else { return false }
            try fm.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
        guard try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
              try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw RenewalError.provisioningFailed("Unexpected provisioning folder")
        }
        return true
    }

    private func files(_ folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter {
            $0.pathExtension == "mobileprovision" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil
        }
    }

    private func regular(_ url: URL) throws -> Bool {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        return values.isRegularFile == true && values.isSymbolicLink != true
    }

    private func move(_ source: URL, to destination: URL) throws {
        // Atomic and no clobber, even if Xcode creates a file between the check and the move.
        guard renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    /// The original filename and directory index survive a crash without a separate manifest.
    func restore() throws {
        guard try ensureFolder(recovery) else { return }
        var failed = false
        for (index, folder) in folders.enumerated() {
            do {
                let staged = staging(index)
                guard try ensureFolder(staged) else { continue }
                for file in try files(staged) {
                    do {
                        guard try ensureFolder(folder), try regular(file) else { failed = true; continue }
                        let original = folder.appendingPathComponent(file.lastPathComponent)
                        do { try move(file, to: original) }
                        catch let error as POSIXError where error.code == .EEXIST {
                            // Xcode replaced this UUID. Preserve both files without overriding its choice.
                            let saved = recovery.appendingPathComponent(UUID().uuidString + ".previous")
                            try move(file, to: saved)
                        }
                    } catch { failed = true }
                }
            } catch { failed = true }
        }
        if failed {
            throw RenewalError.provisioningFailed("请检查 OmniSign 的描述文件恢复文件夹。")
        }
    }

    private func isolate(team: String, devices: [String: String]) async throws -> Set<UUID> {
        var isolated = Set<UUID>()
        for (index, folder) in folders.enumerated() {
            guard try ensureFolder(folder) else { continue }
            for file in try files(folder) {
                try Task.checkCancellation()
                guard try regular(file),
                      let profile = try? await parser.parse(contentsOf: file, timeout: .seconds(10)),
                      profile.uuid == UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                      profile.getTaskAllow, profile.teamID == team,
                      let device = devices[profile.applicationIdentifier],
                      profile.provisionedDeviceUDIDs.contains(where: { $0.caseInsensitiveCompare(device) == .orderedSame })
                else { continue }
                _ = try ensureFolder(recovery, create: true)
                _ = try ensureFolder(staging(index), create: true)
                try move(file, to: staging(index).appendingPathComponent(file.lastPathComponent))
                isolated.insert(profile.uuid)
            }
        }
        return isolated
    }

    func withFreshProfiles(team: String, devices: [String: String],
                           build: @Sendable () async throws -> Void) async throws -> Set<UUID> {
        try restore()
        let previous: Set<UUID>
        do {
            previous = try await isolate(team: team, devices: devices)
            try Task.checkCancellation()
            try await build()
        } catch {
            try restore()
            throw error
        }
        try restore()
        return previous
    }
}
