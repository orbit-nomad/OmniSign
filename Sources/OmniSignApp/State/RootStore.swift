import AppKit
import Foundation
import Observation
import OmniSignCore
import UserNotifications

enum HUDMode: String, CaseIterable, Identifiable {
    case notch, edgePill, hidden
    var id: Self { self }
    var title: String {
        switch self {
        case .notch: tr("Notch", "Tacca", "刘海模式")
        case .edgePill: tr("Edge", "Bordo", "边缘胶囊")
        case .hidden: tr("Off", "Disattivato", "隐藏 HUD")
        }
    }
    var symbol: String {
        switch self {
        case .notch: "macbook"
        case .edgePill: "capsule.portrait"
        case .hidden: "eye.slash"
        }
    }
}

enum DockEdge: String, CaseIterable, Identifiable {
    case left, right, top
    var id: Self { self }
    var title: String {
        switch self {
        case .left: tr("Left", "Sinistra", "左侧")
        case .right: tr("Right", "Destra", "右侧")
        case .top: tr("Top", "Alto", "顶部")
        }
    }
}

enum WorkbenchSection: String, CaseIterable, Identifiable {
    case overview, devices, logs, doctor, settings
    var id: Self { self }
    var title: String {
        switch self {
        case .overview: tr("Overview", "Panoramica", "总览")
        case .devices: tr("Devices & apps", "Dispositivi e app", "设备与应用")
        case .logs: tr("History", "Cronologia", "续签日志")
        case .doctor: tr("Diagnostics", "Diagnostica", "环境诊断")
        case .settings: tr("Settings", "Impostazioni", "设置")
        }
    }
    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .devices: "iphone.gen3"
        case .logs: "list.bullet.rectangle"
        case .doctor: "stethoscope"
        case .settings: "gearshape"
        }
    }
}

struct ActivityEntry: Identifiable {
    enum Kind: String, CaseIterable {
        case success, failure, retry, info
        var title: String {
            switch self {
            case .success: tr("Success", "Riusciti", "成功")
            case .failure: tr("Failure", "Errori", "失败")
            case .retry: tr("Retry", "Tentativi", "重试")
            case .info: tr("Info", "Info", "信息")
            }
        }
    }
    let id = UUID()
    let date: Date
    let kind: Kind
    let title: String
    var detail: String? = nil
}

struct AppPlacement: Identifiable {
    struct ID: Hashable {
        let app: UUID
        let device: UUID?
    }
    let app: SignedApp
    let device: ManagedDevice?
    let job: RenewalJob?
    let expiration: Date?
    var id: ID { ID(app: app.id, device: device?.id) }

    func remaining(at now: Date) -> TimeInterval? { expiration?.timeIntervalSince(now) }
    func health(at now: Date, policy: RenewalPolicy) -> HealthLevel {
        healthLevel(remaining: remaining(at: now), job: job?.state, policy: policy)
    }
}

@MainActor @Observable
final class RootStore {
    private(set) var snapshot = SchedulerSnapshot()
    private(set) var activity: [ActivityEntry] = []
    private(set) var environment: EnvironmentReport?
    private(set) var isChecking = false
    private var diagnosticsLanguage = AppLanguage.current
    var needsLocalizedDiagnostics: Bool {
        !isChecking && !isSwitching && diagnosticsLanguage != language
    }
    private(set) var isScanning = false
    private(set) var isSwitching = false
    private(set) var isReadOnly = false
    private(set) var isDemoMode: Bool
    private(set) var clock = SystemClock()
    private var demoClock: DemoClock?
    private var scanDevices: [ManagedDevice]?
    private var quotaLedger: QuotaTracker.Ledger?
    private var transientNotices: [Notice] = []
    private var dismissed: Set<UUID> = []
    private var seenJobs: [UUID: RenewalJobState] = [:]
    var selectedDeviceID: UUID?
    private var backHistory: [WorkbenchSection] = []
    private var forwardHistory: [WorkbenchSection] = []
    @ObservationIgnored private var isNavigatingHistory = false
    var selectedSection: WorkbenchSection = .overview {
        didSet {
            guard !isNavigatingHistory, oldValue != selectedSection else { return }
            backHistory.append(oldValue)
            if backHistory.count > 32 { backHistory.removeFirst() }
            forwardHistory.removeAll()
        }
    }
    var canGoBack: Bool { !backHistory.isEmpty }
    var canGoForward: Bool { !forwardHistory.isEmpty }

    func goBack() {
        guard let previous = backHistory.popLast() else { return }
        isNavigatingHistory = true
        forwardHistory.append(selectedSection)
        selectedSection = previous
        isNavigatingHistory = false
    }

    func goForward() {
        guard let next = forwardHistory.popLast() else { return }
        isNavigatingHistory = true
        backHistory.append(selectedSection)
        selectedSection = next
        isNavigatingHistory = false
    }
    var showDeveloperGuide = false
    @ObservationIgnored var showWorkbench: (() -> Void)?

    var language = AppLanguage.current {
        didSet {
            guard language != oldValue else { return }
            AppLanguage.current = language
        }
    }

    var hudMode: HUDMode {
        didSet { defaults.set(hudMode.rawValue, forKey: "hudMode") }
    }
    var dockEdge: DockEdge {
        didSet { defaults.set(dockEdge.rawValue, forKey: "dockEdge") }
    }
    var dockPosition: Double {
        didSet { defaults.set(dockPosition, forKey: "dockPosition") }
    }

    var hudDisplay = UserDefaults.standard.string(forKey: "hudDisplay") ?? "automatic" {
        didSet { defaults.set(hudDisplay, forKey: "hudDisplay") }
    }
    var hoverDelayMilliseconds = UserDefaults.standard.object(forKey: "hoverDelay") == nil ? 150 :
        min(600, max(0, UserDefaults.standard.integer(forKey: "hoverDelay"))) {
        didSet { defaults.set(hoverDelayMilliseconds, forKey: "hoverDelay") }
    }
    var hideHUDInFullScreen = UserDefaults.standard.bool(forKey: "hideHUDInFullScreen") {
        didSet { defaults.set(hideHUDInFullScreen, forKey: "hideHUDInFullScreen") }
    }
    var breathingGlowEnabled = UserDefaults.standard.object(forKey: "breathingGlow") as? Bool ?? true {
        didSet { defaults.set(breathingGlowEnabled, forKey: "breathingGlow") }
    }
    var showWorkbenchAtLaunch = UserDefaults.standard.bool(forKey: "showWorkbenchAtLaunch") {
        didSet { defaults.set(showWorkbenchAtLaunch, forKey: "showWorkbenchAtLaunch") }
    }
    private(set) var failureNotifications = UserDefaults.standard.bool(forKey: "failureNotifications")
    var verboseActivity = UserDefaults.standard.bool(forKey: "verboseActivity") {
        didSet { defaults.set(verboseActivity, forKey: "verboseActivity") }
    }

    func setFailureNotifications(_ enabled: Bool) {
        if !enabled {
            failureNotifications = false
            defaults.set(false, forKey: "failureNotifications")
            return
        }
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        runInSession { [self] session in
            let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) == true
            guard isCurrent(session) else { return }
            failureNotifications = granted
            defaults.set(granted, forKey: "failureNotifications")
        }
    }

    var dataDirectory: URL? { persistence?.directory }
    var buildCacheDirectory: URL? { dataDirectory?.appendingPathComponent("build", isDirectory: true) }

    func resetPreferences() {
        language = .system
        hudMode = .notch
        dockEdge = .right
        dockPosition = 2.0 / 3.0
        hudDisplay = "automatic"
        hoverDelayMilliseconds = 150
        hideHUDInFullScreen = false
        breathingGlowEnabled = true
        showWorkbenchAtLaunch = false
        verboseActivity = false
        setFailureNotifications(false)
        setPolicy(.init())
        if isDemoMode { switchDemo(false) }
    }

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var operations: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var processRunner: SessionProcessRunner?
    @ObservationIgnored private var isClosing = false
    @ObservationIgnored private var scheduler: RenewalScheduler?
    @ObservationIgnored private var backend: (any RenewalBackend)?
    @ObservationIgnored private var inspector: EnvironmentInspector?
    @ObservationIgnored private var persistence: StateStore?
    @ObservationIgnored private var consumer: Task<Void, Never>?
    @ObservationIgnored private var startup: Task<Void, Never>?
    @ObservationIgnored private var transition: Task<Void, Never>?
    @ObservationIgnored private var sessionID = UUID()
    @ObservationIgnored private var queuedPolicy: RenewalPolicy?
    @ObservationIgnored private var policyWriter: Task<Void, Never>?

    init() {
        let settings = UserDefaults.standard
        isDemoMode = ProcessInfo.processInfo.arguments.contains("--demo") || settings.bool(forKey: "demoMode")
        hudMode = settings.string(forKey: "hudMode").flatMap(HUDMode.init) ?? .notch
        dockEdge = settings.string(forKey: "dockEdge").flatMap(DockEdge.init) ?? .right
        dockPosition = settings.object(forKey: "dockPosition") == nil ? 2.0 / 3.0 :
            min(1, max(0, settings.double(forKey: "dockPosition")))
    }

    var now: Date { demoClock?.now ?? clock.now }
    var devices: [ManagedDevice] { scanDevices ?? snapshot.devices }
    var jobs: [RenewalJob] { snapshot.jobs }
    var running: [RenewalJob] { jobs.filter { $0.runningStage != nil } }
    var diagnostics: [DiagnosticCheck] {
        let checks = environment?.diagnostics ?? snapshot.diagnostics
        guard !checks.isEmpty, !checks.contains(where: { $0.id == .quota }) else { return checks }
        let account = account(at: now)
        let full = account.appIDsUsedInLast7Days >= account.maxAppIDsPer7Days
        let quota = DiagnosticCheck(
            id: .quota, title: tr("Personal Team quota", "Limiti del team personale", "个人团队配额"),
            detail: tr("\(account.appIDsUsedInLast7Days) / \(account.maxAppIDsPer7Days) App IDs in 7 days",
                       "\(account.appIDsUsedInLast7Days) / \(account.maxAppIDsPer7Days) ID app in 7 giorni",
                       "7 天内已使用 \(account.appIDsUsedInLast7Days) / \(account.maxAppIDsPer7Days) 个 App ID"),
            status: quotaLedger == nil ? .unknown : (full ? .warn : .pass),
            remediation: full ? .openWorkbench : nil,
            checkedAt: environment?.diagnostics.first?.checkedAt ?? snapshot.lastEvaluationAt ?? .distantPast)
        return checks + [quota]
    }

    func account(at date: Date) -> AppleAccountStatus {
        var account = snapshot.account
        if let quotaLedger {
            account.appIDsUsedInLast7Days = quotaLedger.appIDCreations.values.count {
                $0 <= date && date.timeIntervalSince($0) < Formatting.validity
            }
            account.activeAppsPerDevice = quotaLedger.installedBundleIDs.mapValues(\.count)
        }
        return account
    }
    var canRenew: Bool { !isReadOnly && !isSwitching }
    var notices: [Notice] {
        var keys: Set<String> = []
        return (transientNotices + snapshot.notices).sorted { $0.createdAt > $1.createdAt }
            .filter { notice in
                keys.insert(notice.dedupeKey).inserted && !dismissed.contains(notice.id)
                    && (notice.expiresAt.map { $0 > now } ?? true)
            }
    }

    var placements: [AppPlacement] {
        snapshot.apps.flatMap { app in
            let candidates = devices.filter { $0.platform == app.platform }
            if candidates.isEmpty {
                return [AppPlacement(app: app, device: nil, job: nil, expiration: app.expirationDate)]
            }
            return candidates.compactMap { device in
                if let expirations = app.deviceExpirations, expirations[device.id] == nil { return nil }
                return placement(app, on: device)
            }
        }
    }

    func placement(_ app: SignedApp, on device: ManagedDevice) -> AppPlacement {
        let job = jobs.first { $0.appID == app.id && $0.deviceID == device.id }
        let expiration = app.deviceExpirations.map { $0[device.id] } ?? app.expirationDate
        return AppPlacement(app: app, device: device, job: job, expiration: expiration)
    }

    func placements(for device: ManagedDevice) -> [AppPlacement] {
        snapshot.apps.filter { $0.platform == device.platform }.map { placement($0, on: device) }
    }

    func shortest(in placements: [AppPlacement]) -> AppPlacement? {
        placements.filter { $0.job?.runningStage == nil && $0.expiration != nil }
            .min { ($0.expiration ?? .distantFuture) < ($1.expiration ?? .distantFuture) }
    }

    func health(at now: Date, device: ManagedDevice? = nil) -> HealthLevel {
        let entries = device.map { placements(for: $0) } ?? placements
        return entries.map { $0.health(at: now, policy: snapshot.policy) }.max() ?? .unknown
    }

    func start() {
        guard scheduler == nil, transition == nil else { return }
        installBackend(demo: isDemoMode)
    }

    func switchDemo(_ enabled: Bool) {
        guard !isClosing, enabled != isDemoMode, transition == nil else { return }
        isSwitching = true
        transition = Task { [weak self] in
            guard let self else { return }
            await tearDown()
            guard !Task.isCancelled else { return }
            isDemoMode = enabled
            defaults.set(enabled, forKey: "demoMode")
            installBackend(demo: enabled)
            transition = nil
        }
    }

    private func installBackend(demo: Bool) {
        let session = UUID()
        sessionID = session
        let demoClock = demo ? DemoClock(speed: DemoDataProvider.scenario.speed) : nil
        self.demoClock = demoClock
        let persistence = StateStore(mode: demo ? .demo : .live)
        self.persistence = persistence
        let backend: any RenewalBackend
        if let demoClock {
            backend = DemoRenewalBackend(clock: demoClock)
            inspector = nil
        } else {
            let runner = SessionProcessRunner()
            processRunner = runner
            let discovery = DeviceDiscoveryService(runner: runner)
            let inspector = EnvironmentInspector(runner: runner, discovery: discovery, store: persistence)
            self.inspector = inspector
            let pipeline = SigningPipeline(runner: runner, parser: ProvisioningProfileParser(processRunner: runner),
                                           policy: .init(), store: persistence)
            backend = LiveRenewalBackend(inspector: inspector, discovery: discovery, pipeline: pipeline)
        }
        self.backend = backend
        let scheduler = RenewalScheduler(backend: backend, store: persistence)
        self.scheduler = scheduler
        snapshot = SchedulerSnapshot(isDemoMode: demo)
        diagnosticsLanguage = language
        isSwitching = true

        consumer = Task { [weak self] in
            for await event in await scheduler.events {
                guard !Task.isCancelled, let self, sessionID == session else { return }
                apply(event)
            }
        }
        startup = Task { [weak self] in
            guard !Task.isCancelled else { return }
            await scheduler.start()
            let readOnly = await scheduler.isReadOnly
            let current = await scheduler.snapshot()
            guard let self, isCurrent(session) else { return }
            apply(.snapshotChanged(current))
            isReadOnly = readOnly
            isSwitching = false
            startup = nil
        }
    }

    private func runInSession(_ operation: @escaping @MainActor (UUID) async -> Void) {
        guard !isClosing, transition == nil, scheduler != nil else { return }
        let session = sessionID
        let id = UUID()
        operations[id] = Task { [weak self] in
            guard let self else { return }
            defer { operations.removeValue(forKey: id) }
            guard isCurrent(session) else { return }
            await operation(session)
        }
    }

    private func isCurrent(_ session: UUID) -> Bool {
        !isClosing && !Task.isCancelled && sessionID == session
    }

    private func tearDown() async {
        sessionID = UUID()
        let pending = Array(operations.values) + [consumer, startup, policyWriter].compactMap { $0 }
        for task in pending { task.cancel() }
        operations.removeAll()
        queuedPolicy = nil
        policyWriter = nil
        consumer = nil
        startup = nil
        let scheduler = scheduler
        let runner = processRunner
        self.scheduler = nil
        processRunner = nil
        backend = nil
        inspector = nil
        persistence = nil
        async let closed: Void? = runner?.close()
        await scheduler?.stop()
        for task in pending { await task.value }
        _ = await closed
        environment = nil
        scanDevices = nil
        quotaLedger = nil
        isChecking = false
        isScanning = false
        isReadOnly = false
        activity = []
        transientNotices = []
        dismissed = []
        seenJobs = [:]
        selectedDeviceID = nil
    }

    func stop() async {
        isClosing = true
        isSwitching = true
        transition?.cancel()
        let pendingTransition = transition
        await pendingTransition?.value
        await tearDown()
    }

    func apply(_ event: SchedulerEvent) {
        switch event {
        case .snapshotChanged(let incoming):
            let refreshed = incoming.lastEvaluationAt != snapshot.lastEvaluationAt
            snapshot = incoming
            scanDevices = nil
            if refreshed { refreshQuota() }
            for job in incoming.jobs.reversed() where seenJobs[job.id] != job.state {
                if seenJobs[job.id] != nil { notifyFailure(job) }
                record(job)
                seenJobs[job.id] = job.state
            }
        case .jobProgress(let id, let stage, let progress):
            guard let index = snapshot.jobs.firstIndex(where: { $0.id == id }),
                  case .running(let previous, let started, _) = snapshot.jobs[index].state else { return }
            snapshot.jobs[index].state = .running(stage: stage, startedAt: started, progress: progress)
            if previous != stage { record(snapshot.jobs[index]) }
        case .notice(let notice):
            transientNotices.removeAll { $0.dedupeKey == notice.dedupeKey }
            transientNotices.append(notice)
            log(notice.title, kind: notice.kind == .error ? .failure : .info, detail: notice.body)
        case .toast(let message):
            let notice = Notice(kind: .success, title: message, actions: [.dismiss], dedupeKey: "toast",
                                createdAt: now, expiresAt: now.addingTimeInterval(demoClock.map { $0.speed * 4 } ?? 4))
            transientNotices.removeAll { $0.dedupeKey == notice.dedupeKey }
            transientNotices.append(notice)
            log(message, kind: .success)
        case .environmentChanged(let report):
            environment = report
            refreshQuota()
        }
    }

    private func notifyFailure(_ job: RenewalJob) {
        guard failureNotifications, !isDemoMode, Bundle.main.bundleURL.pathExtension == "app" else { return }
        switch job.state {
        case .failed(_, _, nil), .blocked:
            let content = UNMutableNotificationContent()
            content.title = tr("OmniSign needs your attention", "OmniSign richiede attenzione", "OmniSign 需要你的关注")
            content.body = tr("See the renewal history.", "Controlla la cronologia dei rinnovi.", "请查看续签日志。")
            let request = UNNotificationRequest(identifier: job.id.uuidString, content: content, trigger: nil)
            runInSession { _ in try? await UNUserNotificationCenter.current().add(request) }
        default: break
        }
    }

    private func refreshQuota() {
        guard !isDemoMode, let persistence else { return }
        runInSession { [self] session in
            let ledger = try? await persistence.loadQuota()
            guard isCurrent(session) else { return }
            quotaLedger = ledger
        }
    }

    private func record(_ job: RenewalJob) {
        let name = "\(appName(job.appID)) → \(deviceName(job.deviceID))"
        switch job.state {
        case .pending: log(tr("\(name) queued", "\(name) in coda", "\(name) 已加入队列"))
        case .running(let stage, _, _):
            if case .running(let prior, _, _) = seenJobs[job.id], prior == stage { return }
            if stage == .signing { refreshQuota() }
            if verboseActivity { log("\(name) · \(stage.title)") }
        case .succeeded(let expiry):
            refreshQuota()
            log(tr("\(name) renewed", "\(name) rinnovata", "\(name) 续签成功"), kind: .success, detail: Formatting.dateTime(expiry))
        case .failed(_, let error, let retry):
            log(tr("\(name) renewal failed", "\(name) rinnovo non riuscito", "\(name) 续签失败"), kind: .failure, detail: error.localizedHint)
            if let retry { log(tr("\(name) retry scheduled", "\(name) nuovo tentativo previsto", "\(name) 已安排重试"), kind: .retry, detail: Formatting.dateTime(retry)) }
        case .blocked(let reason): log(tr("\(name) blocked", "\(name) bloccata", "\(name) 续签受阻"), kind: .failure, detail: reason.title)
        case .cancelled: log(tr("\(name) cancelled", "\(name) annullata", "\(name) 已取消"))
        }
    }

    private func log(_ title: String, kind: ActivityEntry.Kind = .info, detail: String? = nil) {
        activity.insert(ActivityEntry(date: now, kind: kind, title: title, detail: detail), at: 0)
        if activity.count > 200 { activity.removeLast() }
    }

    func appName(_ id: UUID) -> String { snapshot.apps.first { $0.id == id }?.displayName ?? "App" }
    func deviceName(_ id: UUID) -> String { devices.first { $0.id == id }?.name ?? tr("Device", "Dispositivo", "设备") }

    func renewAll() {
        guard canRenew, let scheduler else { return }
        runInSession { _ in await scheduler.renewAll() }
    }

    func renew(appID: UUID, deviceID: UUID? = nil) {
        guard canRenew, let scheduler, let app = snapshot.apps.first(where: { $0.id == appID }) else { return }
        let ids = deviceID.map { [$0] } ?? devices.filter { $0.platform == app.platform && $0.isPaired }.map(\.id)
        runInSession { [self] session in
            for id in ids {
                guard isCurrent(session) else { return }
                await scheduler.renew(appID: appID, deviceID: id)
            }
        }
    }

    func cancel(_ id: UUID) {
        guard canRenew, let scheduler else { return }
        runInSession { _ in await scheduler.cancel(jobID: id) }
    }

    func retry(_ id: UUID) {
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        renew(appID: job.appID, deviceID: job.deviceID)
    }

    func dismiss(_ notice: Notice) { dismissed.insert(notice.id) }

    func perform(_ action: Notice.Action, from notice: Notice? = nil) {
        if isDemoMode && (action == .openXcode || action == .openDeveloperSettings) { return }
        switch action {
        case .renewAll: renewAll()
        case .renewApp(let id): renew(appID: id)
        case .openWorkbench: openWorkbench(.logs)
        case .openXcode:
            if !openXcode() { return }
        case .openDeveloperSettings:
            showDeveloperGuide = true
            openWorkbench(.doctor)
        case .retryJob(let id): retry(id)
        case .dismiss: break
        }
        if let notice { dismiss(notice) }
    }

    @discardableResult
    func openXcode() -> Bool {
        let path = environment?.xcodePath.map { URL(fileURLWithPath: $0) }
        let url = path ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode")
        if let url, NSWorkspace.shared.open(url) { return true }
        log(tr("Xcode not found", "Xcode non trovato", "未找到 Xcode"), kind: .failure)
        return false
    }

    func openWorkbench(_ section: WorkbenchSection? = nil, device: UUID? = nil) {
        if let section { selectedSection = section }
        if let device { selectedDeviceID = device }
        NSApp.activate()
        showWorkbench?()
    }

    func toggleHUD(_ mode: HUDMode) { hudMode = mode }

    func wake() {
        guard let scheduler else { return }
        runInSession { _ in await scheduler.evaluate(trigger: .wake) }
    }

    func scan() {
        guard let backend, !isScanning, !isSwitching else { return }
        let scheduler = scheduler
        isScanning = true
        runInSession { [self] session in
            do {
                let found = try await backend.discoverDevices()
                guard isCurrent(session) else { return }
                scanDevices = DeviceDiscoveryService.inferWatchCompanions(devices: found, apps: snapshot.apps)
                log(tr("Scan complete · \(found.count) devices", "Scansione completata · \(found.count) dispositivi", "扫描完成 · \(found.count) 台设备"))
                await scheduler?.evaluate(trigger: .manual)
                guard isCurrent(session) else { return }
            } catch {
                guard isCurrent(session) else { return }
                log(tr("Device scan failed", "Scansione non riuscita", "设备扫描失败"), kind: .failure, detail: error.localizedDescription)
                apply(.notice(Notice(kind: .warning, title: tr("Device scan failed", "Scansione non riuscita", "设备扫描失败"), body: tr("Check the connection and Xcode tools.", "Verifica la connessione e gli strumenti di Xcode.", "请检查设备连接与 Xcode 工具链。"),
                                     actions: [.openWorkbench], dedupeKey: "manual-scan", createdAt: now)))
            }
            isScanning = false
        }
    }

    func inspect() {
        guard let backend, !isChecking, !isSwitching else { return }
        isChecking = true
        let requestedLanguage = language
        let inspector = inspector
        runInSession { [self] session in
            let report: EnvironmentReport
            if let inspector { report = await inspector.inspect(force: true) }
            else { report = await backend.probe() }
            guard isCurrent(session) else { return }
            apply(.environmentChanged(report))
            diagnosticsLanguage = requestedLanguage
            isChecking = false
        }
    }

    func remediate(_ action: Remediation) {
        guard !isDemoMode else { return }
        switch action {
        case .openXcode: openXcode()
        case .openDeveloperSettings: perform(.openDeveloperSettings)
        case .openWorkbench: openWorkbench(.overview)
        case .installCommandLineTools:
            guard let processRunner else { return }
            runInSession { [self] session in
                do {
                    let result = try await processRunner.run(Command(
                        executable: URL(fileURLWithPath: "/usr/bin/xcode-select"), arguments: ["--install"]))
                    guard isCurrent(session) else { return }
                    if result.exitCode != 0 { log(tr("Could not install Command Line Tools",
                                                     "Impossibile installare gli strumenti da riga di comando",
                                                     "无法安装命令行工具"), kind: .failure, detail: result.errorOutput) }
                } catch {
                    guard isCurrent(session) else { return }
                    log(tr("Could not install Command Line Tools", "Impossibile installare gli strumenti da riga di comando", "无法安装命令行工具"), kind: .failure, detail: error.localizedDescription)
                }
            }
        }
    }

    func setPolicy(_ policy: RenewalPolicy) {
        guard canRenew, let scheduler else { return }
        snapshot.policy = policy
        queuedPolicy = policy
        guard policyWriter == nil else { return }
        let session = sessionID
        policyWriter = Task {
            while isCurrent(session), let next = queuedPolicy {
                queuedPolicy = nil
                await scheduler.updatePolicy(next)
            }
            if sessionID == session { policyWriter = nil }
        }
    }

    func profile(for id: UUID) async throws -> ProvisioningProfileInfo? {
        let session = sessionID
        let profile = try await persistence?.loadProfile(uuid: id)
        guard isCurrent(session) else { throw CancellationError() }
        return profile
    }

    func saveApp(_ app: SignedApp) {
        guard canRenew, let scheduler else { return }
        runInSession { [self] session in
            var apps = await scheduler.snapshot().apps
            guard isCurrent(session) else { return }
            if let index = apps.firstIndex(where: { $0.id == app.id }) { apps[index] = app }
            else { apps.append(app) }
            await scheduler.replaceApps(apps)
        }
    }

    func removeApp(_ app: SignedApp) {
        guard canRenew, let scheduler else { return }
        runInSession { [self] session in
            let apps = await scheduler.snapshot().apps.filter { $0.id != app.id }
            guard isCurrent(session) else { return }
            await scheduler.replaceApps(apps)
        }
    }
}
