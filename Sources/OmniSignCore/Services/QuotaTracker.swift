import Foundation

public actor QuotaTracker {
    public struct Ledger: Sendable, Codable {
        struct Reservation: Sendable, Codable {
            let bundleID: String
            let date: Date
        }

        static let window: TimeInterval = 7 * 86_400
        public var appIDCreations: [String: Date]
        public var installedBundleIDs: [UUID: Set<String>]
        // Optional for ledgers written before reservations were persisted.
        var reservations: [UUID: Reservation]?
        private var inventoryUpdatedAt: [UUID: Date]?

        public init(appIDCreations: [String: Date] = [:], installedBundleIDs: [UUID: Set<String>] = [:]) {
            self.appIDCreations = appIDCreations
            self.installedBundleIDs = installedBundleIDs
        }

        mutating func prune(at now: Date) {
            appIDCreations = appIDCreations.filter { now.timeIntervalSince($0.value) < Self.window }
            reservations = reservations?.filter { now.timeIntervalSince($0.value.date) < Self.window }
        }

        mutating func recordInventory(_ bundleIDs: Set<String>, deviceID: UUID, at now: Date) {
            if inventoryUpdatedAt == nil {
                inventoryUpdatedAt = installedBundleIDs.mapValues { _ in now }
            }
            installedBundleIDs[deviceID] = bundleIDs
            inventoryUpdatedAt?[deviceID] = now
            let stale = (inventoryUpdatedAt ?? [:]).filter { now.timeIntervalSince($0.value) >= 30 * 86_400 }
            for id in stale.keys {
                inventoryUpdatedAt?.removeValue(forKey: id)
                installedBundleIDs.removeValue(forKey: id)
            }
        }

        func occupiedAppIDs(at now: Date) -> Set<String> {
            let created = Set(appIDCreations.compactMap { id, date in
                now.timeIntervalSince(date) < Self.window ? id : nil
            })
            return created.union((reservations ?? [:]).values.lazy
                .filter { now.timeIntervalSince($0.date) < Self.window }.map(\.bundleID))
        }

        func check(bundleID: String, deviceID: UUID, isNewAppID: Bool,
                   accountKind: AccountKind, now: Date) throws {
            guard accountKind == .freePersonal else { return }
            let occupied = occupiedAppIDs(at: now)
            if isNewAppID, !occupied.contains(bundleID), occupied.count >= 10 { throw RenewalError.quotaExceeded }
            let installed = installedBundleIDs[deviceID, default: []]
            if !installed.contains(bundleID), installed.count >= 3 { throw RenewalError.appLimitReached }
        }
    }

    private var ledger: Ledger
    public init(ledger: Ledger = .init()) { self.ledger = ledger }

    public func snapshot(now: Date = Date()) -> Ledger {
        ledger.prune(at: now)
        return ledger
    }

    public func recordAppID(_ bundleID: String, at now: Date = Date()) {
        _ = snapshot(now: now)
        if ledger.appIDCreations[bundleID] == nil { ledger.appIDCreations[bundleID] = now }
    }

    public func updateInstalledApps(_ bundleIDs: Set<String>, deviceID: UUID) {
        ledger.installedBundleIDs[deviceID] = bundleIDs
    }

    public func preflight(bundleID: String, deviceID: UUID, isNewAppID: Bool,
                          accountKind: AccountKind = .freePersonal, now: Date = Date()) throws {
        try snapshot(now: now).check(bundleID: bundleID, deviceID: deviceID, isNewAppID: isNewAppID,
                                     accountKind: accountKind, now: now)
    }
}
