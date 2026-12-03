import Foundation

public actor QuotaTracker {
    public struct Ledger: Sendable, Codable {
        public var appIDCreations: [String: Date]
        public var installedBundleIDs: [UUID: Set<String>]

        public init(appIDCreations: [String: Date] = [:], installedBundleIDs: [UUID: Set<String>] = [:]) {
            self.appIDCreations = appIDCreations
            self.installedBundleIDs = installedBundleIDs
        }
    }

    private var ledger: Ledger
    public init(ledger: Ledger = .init()) { self.ledger = ledger }

    public func snapshot(now: Date = Date()) -> Ledger {
        ledger.appIDCreations = ledger.appIDCreations.filter { now.timeIntervalSince($0.value) < 7 * 86400 }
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
        guard accountKind == .freePersonal else { return }
        let current = snapshot(now: now)
        if isNewAppID, current.appIDCreations[bundleID] == nil, current.appIDCreations.count >= 10 {
            throw RenewalError.quotaExceeded
        }
        let installed = current.installedBundleIDs[deviceID, default: []]
        if !installed.contains(bundleID), installed.count >= 3 { throw RenewalError.appLimitReached }
    }
}
