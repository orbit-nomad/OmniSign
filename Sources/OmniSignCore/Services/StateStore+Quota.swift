import Foundation

extension StateStore {
    func reserveProvisioning(jobID: UUID, bundleID: String, deviceID: UUID, installed: Set<String>,
                             isNewAppID: Bool, accountKind: AccountKind, now: Date) throws {
        var ledger = try loadQuota()
        ledger.prune(at: now)
        ledger.recordInventory(installed, deviceID: deviceID, at: now)
        try ledger.check(bundleID: bundleID, deviceID: deviceID, isNewAppID: isNewAppID,
                         accountKind: accountKind, now: now)
        if isNewAppID {
            if ledger.reservations == nil { ledger.reservations = [:] }
            ledger.reservations?[jobID] = .init(bundleID: bundleID, date: now)
        }
        try saveQuota(ledger)
    }

    func releaseProvisioning(jobID: UUID) throws {
        var ledger = try loadQuota()
        guard ledger.reservations?.removeValue(forKey: jobID) != nil else { return }
        try saveQuota(ledger)
    }

    func recordProvisioning(jobID: UUID, at date: Date) throws {
        var ledger = try loadQuota()
        guard let bundleID = ledger.reservations?.removeValue(forKey: jobID)?.bundleID else { return }
        ledger.prune(at: date)
        ledger.reservations = ledger.reservations?.filter { $0.value.bundleID != bundleID }
        if ledger.appIDCreations[bundleID] == nil { ledger.appIDCreations[bundleID] = date }
        try saveQuota(ledger)
    }

    func recordInstalledApps(_ apps: Set<String>, deviceID: UUID, at now: Date) throws {
        var ledger = try loadQuota()
        ledger.prune(at: now)
        ledger.recordInventory(apps, deviceID: deviceID, at: now)
        try saveQuota(ledger)
    }
}
