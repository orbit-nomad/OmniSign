import Darwin
import Foundation

public actor StateStore {
    public enum Mode: String, Sendable { case live, demo }

    public nonisolated let directory: URL
    public nonisolated let mode: Mode
    private var warnings: [Notice] = []

    public init(directory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/OmniSign"), mode: Mode = .live) {
        self.mode = mode
        self.directory = mode == .demo ? directory.deletingLastPathComponent()
            .appendingPathComponent(directory.lastPathComponent + "-Demo") : directory
    }

    public func saveReceipt(_ receipt: InstallReceipt, appID: UUID) throws {
        try write(receipt, name: "receipts/\(appID)/\(receipt.deviceID).json")
    }

    public func receipt(appID: UUID, deviceID: UUID) throws -> InstallReceipt? {
        try read(InstallReceipt.self, name: "receipts/\(appID)/\(deviceID).json")
    }

    public func loadSnapshot(recoverCorruption: Bool = true) throws -> SchedulerSnapshot {
        let main = try read(SchedulerSnapshot.self, name: "state.json", recoverCorruption: recoverCorruption)
        var snapshot: SchedulerSnapshot
        if let main {
            snapshot = main
        } else {
            let settings = try read(RenewalPolicy.self, name: "settings.json", recoverCorruption: recoverCorruption)
            let jobs = try read([RenewalJob].self, name: "jobs.json", recoverCorruption: recoverCorruption)
            snapshot = SchedulerSnapshot(jobs: jobs ?? [], policy: settings ?? RenewalPolicy())
        }
        snapshot.pruneJobHistory()
        snapshot.notices.append(contentsOf: warnings)
        warnings.removeAll()
        snapshot.isDemoMode = mode == .demo
        return snapshot
    }

    public func saveSnapshot(_ snapshot: SchedulerSnapshot) throws {
        var persisted = snapshot
        // Older callers can pass chronological history. Keep the latest job
        // for each placement at the head of the persisted log.
        persisted.jobs.sort { $0.createdAt > $1.createdAt }
        persisted.pruneJobHistory()
        try saveOrderedSnapshot(persisted)
    }

    func saveOrderedSnapshot(_ snapshot: SchedulerSnapshot) throws { try write(snapshot, name: "state.json") }

    public func saveProfile(_ profile: ProvisioningProfileInfo) throws {
        try write(profile, name: "cache/profiles/\(profile.uuid.uuidString).json")
    }

    public func loadProfile(uuid: UUID) throws -> ProvisioningProfileInfo? {
        try read(ProvisioningProfileInfo.self, name: "cache/profiles/\(uuid.uuidString).json")
    }

    public func loadQuota() throws -> QuotaTracker.Ledger {
        try read(QuotaTracker.Ledger.self, name: "quota.json", failOnCorruption: true) ?? .init()
    }

    public func saveQuota(_ ledger: QuotaTracker.Ledger) throws { try write(ledger, name: "quota.json") }

    public func buildDirectory(for appID: UUID) throws -> URL {
        let url = directory.appendingPathComponent("build/\(appID.uuidString)")
        try createDirectory(url)
        return url
    }

    private func createDirectory(_ url: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        if url != directory {
            try manager.createDirectory(at: url, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
    }

    private func read<T: Decodable>(_ type: T.Type, name: String, recoverCorruption: Bool = true,
                                    failOnCorruption: Bool = false) throws -> T? {
        let url = directory.appendingPathComponent(name)
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do { return try decoder.decode(type, from: data) }
        catch {
            if failOnCorruption { throw error }
            if recoverCorruption {
                let backup = url.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))-\(UUID())")
                try FileManager.default.moveItem(at: url, to: backup)
            }
            warnings.append(Notice(kind: .warning,
                                   title: recoverCorruption ? "本地状态已损坏，已重置" : "无法读取损坏的本地状态", body: name,
                                   actions: [.openWorkbench], dedupeKey: "corrupt-\(name)"))
            return nil
        }
    }

    private func write<T: Encodable>(_ value: T, name: String) throws {
        let url = directory.appendingPathComponent(name)
        let parent = url.deletingLastPathComponent()
        try createDirectory(parent)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let temporary = parent.appendingPathComponent(UUID().uuidString + ".tmp")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let data = try encoder.encode(value)
        try data.write(to: temporary, options: .atomic)
        let descriptor = open(temporary.path, O_RDWR | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        guard fchmod(descriptor, 0o600) == 0,
              fcntl(descriptor, F_FULLFSYNC) == 0 || fsync(descriptor) == 0,
              rename(temporary.path, url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let parentDescriptor = open(parent.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard parentDescriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(parentDescriptor) }
        guard fsync(parentDescriptor) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
