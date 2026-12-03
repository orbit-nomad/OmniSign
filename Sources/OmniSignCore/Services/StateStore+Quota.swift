import Foundation

extension StateStore {
    func reserveProvisioning(jobID: UUID, bundleID: String, deviceID: UUID, installed: Set<String>,
                             isNewAppID: Bool, accountKind: AccountKind, now: Date) throws {
        var ledger = try loadQuota()
        ledger.installedBundleIDs[deviceID] = installed
        try saveQuota(ledger)
        let recent = Set(ledger.appIDCreations.filter { now.timeIntervalSince($0.value) < 7 * 86400 }.keys)
        let reserved = recent.union(provisioningReservations.values)
        if accountKind == .freePersonal {
            if isNewAppID, !reserved.contains(bundleID), reserved.count >= 10 { throw RenewalError.quotaExceeded }
            if !installed.contains(bundleID), installed.count >= 3 { throw RenewalError.appLimitReached }
        }
        if isNewAppID { provisioningReservations[jobID] = bundleID }
    }

    func releaseProvisioning(jobID: UUID) { provisioningReservations.removeValue(forKey: jobID) }

    func recordProvisioning(bundleID: String, at date: Date) throws {
        var ledger = try loadQuota()
        ledger.appIDCreations = ledger.appIDCreations.filter { date.timeIntervalSince($0.value) < 7 * 86400 }
        if ledger.appIDCreations[bundleID] == nil { ledger.appIDCreations[bundleID] = date }
        try saveQuota(ledger)
    }

    func recordInstalledApps(_ apps: Set<String>, deviceID: UUID) throws {
        var ledger = try loadQuota()
        ledger.installedBundleIDs[deviceID] = apps
        try saveQuota(ledger)
    }
}
