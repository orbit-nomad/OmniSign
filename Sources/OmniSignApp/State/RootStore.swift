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
        case .notch: "刘海模式"
        case .edgePill: "边缘胶囊"
        case .hidden: "隐藏 HUD"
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
        case .left: "左侧"
        case .right: "右侧"
        case .top: "顶部"
        }
    }
}

enum WorkbenchSection: String, CaseIterable, Identifiable {
    case overview, devices, logs, doctor, settings
    var id: Self { self }
    var title: String {
        switch self {
        case .overview: "总览"
        case .devices: "设备与应用"
        case .logs: "续签日志"
        case .doctor: "环境诊断"
        case .settings: "设置"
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
        case success = "成功", failure = "失败", retry = "重试", info = "信息"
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
    var deviceJob: RenewalJob? {
        device?.platform == .watch && job?.isPhoneOnly == true ? nil : job
    }

    var deviceNeedsVerification: Bool {
        if device?.platform == .iPhone && app.isWatchCompanion { return app.phoneReceipt == nil }
        return app.needsVerification
    }

    var deviceExpiration: Date? {
        device?.platform == .iPhone && app.isWatchCompanion ? app.phoneReceipt?.expires ?? expiration : expiration
    }

    func health(at now: Date, policy: RenewalPolicy, deviceOnly: Bool = false) -> HealthLevel {
        let end = deviceOnly ? deviceExpiration : expiration
        let status = healthLevel(remaining: end?.timeIntervalSince(now), job: deviceJob?.state, policy: policy)
        let pending = deviceOnly || app.usesPhoneExpiry ?
            deviceNeedsVerification : app.needsVerification
        return app.destination != nil && pending ? max(.unverified, status) : status
    }
}

@MainActor @Observable
final class RootStore {
    private(set) var snapshot = SchedulerSnapshot()
    private(set) var activity: [ActivityEntry] = []
    private(set) var environment: EnvironmentReport?
    private(set) var isChecking = false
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
            id: .quota, title: "免费账号配额",
            detail: "\(account.appIDsUsedInLast7Days) / \(account.maxAppIDsPer7Days) 个 App ID（过去 7 天）",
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
                guard keys.insert(notice.dedupeKey).inserted, !dismissed.contains(notice.id),
                      notice.expiresAt.map({ $0 > now }) ?? true else { return false }
                guard notice.dedupeKey.hasPrefix("renewal-"),
                      let id = UUID(uuidString: String(notice.dedupeKey.dropFirst("renewal-".count))),
                      let attempt = jobs.first(where: { $0.id == id }) else { return true }
                return !jobs.prefix(while: { $0.id != id }).contains { later in
                    guard later.appID == attempt.appID, later.deviceID == attempt.deviceID,
                          !later.isPhoneOnly || attempt.isPhoneOnly else { return false }
                    if case .succeeded = later.state { return true }
                    return false
                }
            }
    }

    var placements: [AppPlacement] {
        snapshot.apps.flatMap { app in
            let candidates = devices.filter { app.matches($0, demo: isDemoMode) }
            if candidates.isEmpty {
                return [AppPlacement(app: app, device: nil, job: nil, expiration: app.expirationDate)]
            }
            return candidates.compactMap { device in
                if isDemoMode, let expirations = app.deviceExpirations, expirations[device.id] == nil { return nil }
                return placement(app, on: device)
            }
        }
    }

    func placement(_ app: SignedApp, on device: ManagedDevice) -> AppPlacement {
        if isDemoMode, device.platform == .watch,
           let host = snapshot.apps.first(where: { $0.watchReceipt?.bundleID == app.bundleID && $0.watchReceipt?.deviceID == device.id }) {
            return AppPlacement(app: app, device: device, job: jobs.first { $0.appID == host.id },
                                expiration: host.watchReceipt?.expires)
        }
        let job = jobs.first { $0.appID == app.id && $0.deviceID == device.id }
        let expiration = isDemoMode ? (app.deviceExpirations?[device.id] ?? app.expirationDate) : app.renewalExpiry
        return AppPlacement(app: app, device: device, job: job, expiration: expiration)
    }

    func placements(for device: ManagedDevice) -> [AppPlacement] {
        if device.platform == .watch && !isDemoMode {
            return snapshot.apps.filter { $0.destination?.watchID == device.id }.map { app in
                AppPlacement(app: app, device: device, job: jobs.first { $0.appID == app.id },
                             expiration: app.watchReceipt?.expires)
            }
        }
        return snapshot.apps.filter { $0.matches(device, demo: isDemoMode) }.map { placement($0, on: device) }
    }

    func shortest(in placements: [AppPlacement]) -> AppPlacement? {
        placements.filter { $0.job?.runningStage == nil && $0.expiration != nil }
            .min { ($0.expiration ?? .distantFuture) < ($1.expiration ?? .distantFuture) }
    }

    func health(at now: Date, device: ManagedDevice? = nil) -> HealthLevel {
        let entries = device.map { placements(for: $0) } ?? placements
        return entries.map { $0.health(at: now, policy: snapshot.policy, deviceOnly: device != nil) }.max() ?? .unknown
    }

    func start() {
        guard scheduler == nil, transition == nil else { return }
        installBackend(demo: isDemoMode)
    }

    func switchDemo(_ enabled: Bool) {
        guard canSwitchMode, !isClosing, enabled != isDemoMode, transition == nil else { return }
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
                                           policy: .init(), store: persistence, profileFolders: SigningPipeline.userProfileFolders)
            backend = LiveRenewalBackend(inspector: inspector, discovery: discovery, pipeline: pipeline)
        }
        self.backend = backend
        let scheduler = RenewalScheduler(backend: backend, store: persistence)
        self.scheduler = scheduler
        snapshot = SchedulerSnapshot(isDemoMode: demo)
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
            content.title = "OmniSign 续签需要处理"
            content.body = "打开主控台查看续签日志。"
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
        let name = "\(appName(job.appID)) → \(deviceName(job.deviceID))" +
            (job.isPhoneOnly ? "（仅 iPhone）" : "")
        switch job.state {
        case .pending: log("\(name) 已加入队列")
        case .running(let stage, _, _):
            if case .running(let prior, _, _) = seenJobs[job.id], prior == stage { return }
            if stage == .signing { refreshQuota() }
            if verboseActivity { log("\(name) · \(stage.title)") }
        case .succeeded(let expiry):
            refreshQuota()
            log("\(name) 已续签", kind: .success, detail: expiry.formatted())
        case .failed(_, let error, let retry):
            log("\(name) 续签失败", kind: .failure, detail: error.localizedHint)
            if let retry { log("\(name) 已安排重试", kind: .retry, detail: retry.formatted()) }
        case .blocked(let reason): log("\(name) 已阻塞", kind: .failure, detail: reason.title)
        case .cancelled: log("\(name) 已取消")
        }
    }

    private func log(_ title: String, kind: ActivityEntry.Kind = .info, detail: String? = nil) {
        activity.insert(ActivityEntry(date: now, kind: kind, title: title, detail: detail), at: 0)
        if activity.count > 200 { activity.removeLast() }
    }

    func appName(_ id: UUID) -> String { snapshot.apps.first { $0.id == id }?.displayName ?? "App" }
    func deviceName(_ id: UUID) -> String { devices.first { $0.id == id }?.name ?? "设备" }

    func renewAll() {
        guard canRenew, let scheduler else { return }
        runInSession { _ in await scheduler.renewAll() }
    }

    func renew(appID: UUID, deviceID: UUID? = nil, phoneOnly: Bool = false) {
        guard canRenew, let scheduler, let app = snapshot.apps.first(where: { $0.id == appID }) else { return }
        let target = deviceID == app.destination?.watchID ? app.destination?.deviceID : deviceID
        let ids = target.map { [$0] } ?? devices.filter { app.matches($0, demo: isDemoMode) && $0.isPaired }.map(\.id)
        runInSession { [self] session in
            for id in ids {
                guard isCurrent(session) else { return }
                await scheduler.renew(appID: appID, deviceID: id, phoneOnly: phoneOnly)
            }
        }
    }

    func cancel(_ id: UUID) {
        guard canRenew, let scheduler else { return }
        runInSession { _ in await scheduler.cancel(jobID: id) }
    }

    func retry(_ id: UUID) {
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        renew(appID: job.appID, deviceID: job.deviceID, phoneOnly: job.isPhoneOnly)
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
        log("找不到 Xcode", kind: .failure)
        return false
    }

    var canAddApp: Bool { canRenew && !isDemoMode }
    var canSwitchMode: Bool { !isSwitching && running.isEmpty && !CommandLine.arguments.contains("--demo") }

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
                log("扫描完成 · \(found.count) 台设备")
                await scheduler?.evaluate(trigger: .manual)
                guard isCurrent(session) else { return }
            } catch {
                guard isCurrent(session) else { return }
                log("设备扫描失败", kind: .failure, detail: error.localizedDescription)
                apply(.notice(Notice(kind: .warning, title: "设备扫描失败", body: "请检查设备连接与 Xcode 工具链。",
                                     actions: [.openWorkbench], dedupeKey: "manual-scan", createdAt: now)))
            }
            isScanning = false
        }
    }

    func inspect() {
        guard let backend, !isChecking, !isSwitching else { return }
        isChecking = true
        let inspector = inspector
        runInSession { [self] session in
            let report: EnvironmentReport
            if let inspector { report = await inspector.inspect(force: true) }
            else { report = await backend.probe() }
            guard isCurrent(session) else { return }
            apply(.environmentChanged(report))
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
                    if result.exitCode != 0 { log("无法启动命令行工具安装", kind: .failure, detail: result.errorOutput) }
                } catch {
                    guard isCurrent(session) else { return }
                    log("无法启动命令行工具安装", kind: .failure, detail: error.localizedDescription)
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

    func saveApp(_ app: SignedApp, replacing id: UUID?) async -> Bool {
        guard canAddApp, let scheduler, isCurrent(sessionID),
              await scheduler.saveApp(app, replacing: id) else { return false }
        runInSession { _ in await scheduler.evaluate(trigger: .timer) }
        return true
    }

    func removeApp(_ app: SignedApp) {
        guard canAddApp, let scheduler else { return }
        runInSession { _ in await scheduler.removeApp(id: app.id) }
    }
}
