import Foundation

public actor StateStore {
    public enum Mode: String, Sendable { case live, demo }

    public nonisolated let directory: URL
    public nonisolated let mode: Mode
    private var warnings: [Notice] = []
    var provisioningReservations: [UUID: String] = [:]

    public init(directory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/OmniSign"), mode: Mode = .live) {
        self.mode = mode
        self.directory = mode == .demo ? directory.deletingLastPathComponent()
            .appendingPathComponent(directory.lastPathComponent + "-Demo") : directory
    }

    public func loadSnapshot(recoverCorruption: Bool = true) throws -> SchedulerSnapshot {
        let main = try read(SchedulerSnapshot.self, name: "state.json", recoverCorruption: recoverCorruption)
        let settings = try read(RenewalPolicy.self, name: "settings.json", recoverCorruption: recoverCorruption)
        let jobs = try read([RenewalJob].self, name: "jobs.json", recoverCorruption: recoverCorruption)
        var snapshot = main ?? SchedulerSnapshot(policy: settings ?? RenewalPolicy())
        if main == nil { snapshot.jobs = jobs ?? [] }
        snapshot.notices.append(contentsOf: warnings)
        warnings.removeAll()
        snapshot.isDemoMode = mode == .demo
        return snapshot
    }

    public func saveSnapshot(_ snapshot: SchedulerSnapshot) throws {
        var persisted = snapshot
        persisted.jobs = Array(snapshot.jobs.sorted { $0.createdAt > $1.createdAt }.prefix(200))
        try write(persisted.policy, name: "settings.json")
        try write(persisted.jobs, name: "jobs.json")
        try write(persisted, name: "state.json")
    }

    public func saveProfile(_ profile: ProvisioningProfileInfo) throws {
        try write(profile, name: "cache/profiles/\(profile.uuid.uuidString).json")
    }

    public func loadProfile(uuid: UUID) throws -> ProvisioningProfileInfo? {
        try read(ProvisioningProfileInfo.self, name: "cache/profiles/\(uuid.uuidString).json")
    }

    public func loadQuota() throws -> QuotaTracker.Ledger {
        try read(QuotaTracker.Ledger.self, name: "quota.json") ?? .init()
    }

    public func saveQuota(_ ledger: QuotaTracker.Ledger) throws { try write(ledger, name: "quota.json") }

    public func buildDirectory(for appID: UUID) throws -> URL {
        let url = directory.appendingPathComponent("build/\(appID.uuidString)")
        try createDirectory(url)
        return url
    }

    private func createDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    private func read<T: Decodable>(_ type: T.Type, name: String, recoverCorruption: Bool = true) throws -> T? {
        let url = directory.appendingPathComponent(name)
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do { return try decoder.decode(type, from: data) }
        catch {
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
        guard FileManager.default.createFile(atPath: temporary.path, contents: data,
                                             attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if rename(temporary.path, url.path) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
