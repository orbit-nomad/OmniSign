import AppKit
import OmniSignCore
import SwiftUI
import UniformTypeIdentifiers

struct DevicesAppsView: View {
    let store: RootStore
    let search: String
    @ViewState private var platform: ManagedDevice.Platform?
    @ViewState private var inspectorAppID: UUID?
    @ViewState private var addApp = false

    private var visibleDevices: [ManagedDevice] {
        store.devices.filter { device in
            (platform == nil || device.platform == platform) && matches(device)
        }
    }

    @ViewState private var removingCopy = false

    var body: some View {
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: OS.Space.l) {
                AdaptiveGlassContainer(spacing: OS.Space.s) {
                    HStack {
                        Picker("平台", selection: $platform) {
                            Text("全部").tag(nil as ManagedDevice.Platform?)
                            ForEach(ManagedDevice.Platform.allCases, id: \.self) {
                                Text($0.title).tag(Optional($0))
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        Spacer()
                        Button("添加 App…", systemImage: "plus") { addApp = true }
                            .omniGlassButton()
                            .disabled(!store.canRenew)
                    }
                }
                CountdownTimeline(store: store, expiration: store.shortest(in: store.placements)?.expiration) { now in
                    AdaptiveGlassContainer(spacing: OS.Space.l) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: OS.Metric.deviceCardMin,
                                                              maximum: OS.Metric.deviceCardMax), spacing: OS.Space.l)],
                                  alignment: .leading, spacing: OS.Space.l) {
                            ForEach(visibleDevices) { device in
                                card(device, now: now).id(device.id)
                            }
                        }
                    }
                    if visibleDevices.isEmpty {
                        ContentUnavailableView("暂无匹配设备", systemImage: "iphone",
                                               description: Text("检查无线配对，或调整当前筛选。"))
                    }
                    let unassigned = store.snapshot.apps.filter { app in
                        !store.devices.contains { $0.platform == app.platform } &&
                            (platform == nil || app.platform == platform) && matches(app)
                    }
                    if !unassigned.isEmpty {
                        Text("等待设备").font(OS.Font.title)
                        ForEach(unassigned) { app in
                            WorkbenchCard {
                                Button(app.displayName) { inspectorAppID = app.id }
                                    .buttonStyle(.link)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            }
            .onChange(of: store.selectedDeviceID, initial: true) { _, deviceID in
                guard let deviceID else { return }
                platform = nil
                Task { @MainActor in
                    await Task.yield()
                    proxy.scrollTo(deviceID, anchor: .top)
                }
            }
        }
        .sheet(isPresented: $addApp) {
            AddAppView(store: store)
        }
        .inspector(isPresented: Binding(get: { inspectorAppID != nil }, set: { if !$0 { inspectorAppID = nil } })) {
            if let app = store.snapshot.apps.first(where: { $0.id == inspectorAppID }) {
                ProfileInspector(store: store, app: app)
                    .id(app.id)
                    .inspectorColumnWidth(OS.Metric.inspectorWidth)
            }
        }
        .toolbar {
            if let fallbackApp = store.snapshot.apps.first {
                ToolbarItem(placement: .automatic) {
                    Button {
                        inspectorAppID = inspectorAppID == nil ? fallbackApp.id : nil
                    } label: {
                        Label("检查器", systemImage: "sidebar.right")
                    }
                    .help(inspectorAppID == nil ? "显示描述文件检查器" : "隐藏描述文件检查器")
                }
            }
        }
    }

    private func matches(_ app: SignedApp) -> Bool {
        search.isEmpty || app.displayName.localizedCaseInsensitiveContains(search)
            || app.bundleID.localizedCaseInsensitiveContains(search)
    }

    private func matches(_ device: ManagedDevice) -> Bool {
        search.isEmpty || device.name.localizedCaseInsensitiveContains(search)
            || device.marketingName.localizedCaseInsensitiveContains(search)
            || store.placements(for: device).contains { matches($0.app) }
    }

    private func card(_ device: ManagedDevice, now: Date) -> some View {
        let entries = store.placements(for: device)
        let account = store.account(at: now)
        let count = account.activeAppsPerDevice[device.id] ?? entries.filter { $0.expiration != nil }.count
        let online = device.transport != .unknown || (device.platform == .watch && device.companionDeviceID != nil)
        return WorkbenchCard(interactive: true) {
            VStack(alignment: .leading, spacing: OS.Space.m) {
                HStack(alignment: .top, spacing: OS.Space.s) {
                    Image(systemName: device.platform.symbol)
                        .font(.system(size: OS.Metric.deviceIcon))
                        .foregroundStyle(device.platform.accent)
                    VStack(alignment: .leading, spacing: OS.Space.xxs) {
                        Text(device.marketingName.isEmpty ? device.name : device.marketingName)
                            .font(OS.Font.headline)
                        Text(device.name).foregroundStyle(.secondary).font(OS.Font.caption)
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: OS.Space.xxs) {
                        Label(online ? (device.transport.isWireless ? "无线" : (device.platform == .watch ? "随附" : "有线")) : "离线",
                              systemImage: online ? (device.transport.isWireless ? "wifi" : "link") : "wifi.slash")
                        Text(device.osVersion).foregroundStyle(.secondary)
                    }
                    .font(OS.Font.caption).monospacedDigit()
                }
                if device.platform == .watch {
                    HStack {
                        Text("随 iPhone 伴随部署").foregroundStyle(.secondary)
                        Spacer()
                        if let companion = device.companionDeviceID {
                            Button("跳到 iPhone") { store.selectedDeviceID = companion }.buttonStyle(.link)
                        }
                    }
                    .font(OS.Font.caption)
                } else {
                    Text("\(count) / \(account.maxActiveAppsPerDevice) 个活动 App")
                        .font(OS.Font.mono)
                        .foregroundStyle(count >= account.maxActiveAppsPerDevice ? OS.Color.Status.warningContrast : .secondary)
                }
                Divider()
                if entries.isEmpty {
                    Text("暂无配对 App").foregroundStyle(.secondary).font(OS.Font.caption)
                }
                ForEach(entries.filter { matches($0.app) || device.name.localizedCaseInsensitiveContains(search) ||
                    device.marketingName.localizedCaseInsensitiveContains(search) }) { entry in
                    appRow(entry, device: device, now: now)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(online ? 1 : 0.72)
        }
    }

    private func appRow(_ entry: AppPlacement, device: ManagedDevice, now: Date) -> some View {
        let app = entry.app
        let level = entry.health(at: now, policy: store.snapshot.policy)
        return HStack(spacing: OS.Space.s) {
            Button {
                inspectorAppID = app.id
            } label: {
                HStack(spacing: OS.Space.s) {
                    CountdownRing(remaining: entry.remaining(at: now), level: level,
                                  progress: entry.job?.progress, label: app.displayName,
                                  size: OS.Metric.appRing, lineWidth: OS.Metric.appRingLine)
                    VStack(alignment: .leading, spacing: OS.Space.xxs) {
                        Text(app.displayName).font(OS.Font.headline).lineLimit(1)
                        Text(app.bundleID).font(OS.Font.mono).foregroundStyle(.secondary).truncationMode(.middle)
                            .lineLimit(1)
                        Text(app.isWatchCompanion ? "随 iPhone 部署" : Formatting.countdown(entry.remaining(at: now)))
                            .font(OS.Font.caption).monospacedDigit().foregroundStyle(HealthPresentation(level).contrastColor)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(TactileButtonStyle(scale: 0.985))
            if device.platform != .watch {
                if let job = entry.job, job.isActive {
                    Button("取消") { store.cancel(job.id) }
                        .omniGlassButton()
                        .disabled(!store.canRenew)
                } else {
                    Button("立即续签") { store.renew(appID: app.id, deviceID: device.id) }
                        .omniGlassButton()
                        .disabled(!store.canRenew || !device.isPaired)
                }
            }
            Menu("App 操作", systemImage: "ellipsis.circle") {
                Button("查看描述文件") { inspectorAppID = app.id }
                Button("在 Finder 中显示项目") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.projectPath)])
                }
                .disabled(store.isDemoMode || app.projectPath.isEmpty)
                Button("从管理中移除", role: .destructive) {
                    if app.revision?.snapshot != nil { removingCopy = true }
                    else { store.removeApp(app) }
                }
                    .disabled(!store.canRenew || entry.job?.isActive == true)
            }
            .confirmationDialog("移除项目并删除固定的副本？", isPresented: $removingCopy, titleVisibility: .visible) {
                Button("移除", role: .destructive) { store.removeApp(app) }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .labelStyle(.iconOnly)
            .fixedSize()
        }
        .controlSize(.small)
    }
}

private struct ProfileInspector: View {
    let store: RootStore
    let app: SignedApp
    @ViewState private var profile: ProvisioningProfileInfo?
    @ViewState private var profileError: String?
    @ViewState private var draft: SignedApp
    @ViewState private var revision: BuildRevision
    @ViewState private var history: ProjectSource.History?
    @ViewState private var pendingCopy: SourceSnapshot.Draft?
    @ViewState private var picking = false
    @ViewState private var busy = false
    @ViewState private var message: String?

    private var project: URL { URL(fileURLWithPath: draft.projectPath) }

    private var ready: Bool {
        switch revision.source {
        case .workingCopy: true
        case .snapshot: revision.snapshot != nil
        default: history?.supports(revision.source) == true && !revision.reference.isEmpty
        }
    }

    private func prepareCopy() {
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                let copy = try await SourceSnapshot.capture(project: project)
                pendingCopy = copy
                revision.snapshot = copy.snapshot
            } catch { message = error.localizedDescription }
        }
    }

    private func save() {
        if store.isDemoMode {
            store.saveApp(draft)
            return
        }
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                let hash = try await ProjectSource().resolve(project: project, source: revision.source, ref: revision.reference)
                if revision.source == .tag || revision.source == .commit {
                    if let pin = revision.pinnedCommit, pin != hash {
                        message = "所选版本已发生变化，请重新选择。"
                        return
                    }
                    revision.pinnedCommit = hash
                }
                draft.revision = revision
                if await store.saveRevision(draft, draft: pendingCopy) {
                    pendingCopy = nil
                    message = "已保存"
                } else { message = "无法保存构建设置。" }
            } catch { message = "无法读取版本，请检查项目和所选引用。" }
        }
    }

    init(store: RootStore, app: SignedApp) {
        self.store = store
        self.app = app
        _draft = State(initialValue: app)
        _revision = State(initialValue: app.revision ?? BuildRevision())
    }

    var body: some View {
        Form {
            Section("描述文件") {
                LabeledContent("名称", value: profile?.name ?? "—")
                LabeledContent("UUID", value: app.profileUUID?.uuidString ?? "—")
                LabeledContent("Team ID", value: profile?.teamID ?? app.teamID ?? "—")
                if let profile {
                    LabeledContent("创建时间", value: profile.creationDate.formatted())
                    LabeledContent("到期时间", value: profile.expirationDate.formatted())
                    LabeledContent("注册设备", value: profile.provisionedDeviceUDIDs.count.formatted())
                    DisclosureGroup("Entitlements") {
                        ForEach(profile.entitlements.keys.sorted(), id: \.self) { key in
                            Text("\(key) · \(String(describing: profile.entitlements[key] ?? .unknown))")
                                .font(OS.Font.mono).textSelection(.enabled)
                        }
                    }
                } else if let profileError {
                    Text(profileError).foregroundStyle(.secondary)
                } else {
                    Text("暂无本地描述文件详情").foregroundStyle(.secondary)
                }
            }
            Section("构建设置") {
                TextField("项目路径", text: $draft.projectPath)
                TextField("Scheme", text: $draft.scheme)
                TextField("配置", text: $draft.configuration)
                if !store.isDemoMode {
                    Picker("构建来源", selection: Binding(get: { revision.source }, set: { choice in
                        guard choice != revision.source else { return }
                        revision = BuildRevision(source: choice)
                        pendingCopy = nil
                        message = nil
                    })) {
                        ForEach(history?.choices(preserving: revision.source) ?? [revision.source], id: \.self) {
                            Text($0.title).tag($0)
                        }
                    }
                    if revision.source == .snapshot {
                        Text("将项目所在文件夹的源代码复制到本机，续签时使用该副本。")
                            .font(OS.Font.caption).foregroundStyle(.secondary)
                        if let copy = revision.snapshot { Text(copy.title) }
                        Button("创建副本", action: prepareCopy).disabled(draft.projectPath.isEmpty)
                    } else if revision.source != .workingCopy {
                        Button(revision.reference.isEmpty ? "选择版本…" : revision.reference) { picking = true }
                            .disabled(history?.supports(revision.source) != true)
                        if history?.supports(revision.source) == false { Text("所选 Git 引用不可用。") }
                    }
                }
                if let message { Text(message).font(OS.Font.caption) }
                Button("保存", action: save)
                    .disabled(!store.canRenew || !ready || draft.scheme.isEmpty || draft.projectPath.isEmpty)
            }
            .disabled(busy)
            .onChange(of: draft.projectPath) {
                history = nil
                revision = BuildRevision()
                pendingCopy = nil
                message = nil
            }
            .task(id: draft.projectPath) {
                guard !store.isDemoMode, draft.projectPath.hasPrefix("/") else { return }
                let result = await ProjectSource().history(project: project)
                if !Task.isCancelled { history = result }
            }
            .sheet(isPresented: $picking) {
                if let history {
                    RevisionPicker(project: project, scheme: draft.scheme, configuration: draft.configuration,
                                   history: history, source: revision.source, reference: revision.reference) { value, _ in
                        revision = BuildRevision(source: revision.source, reference: value)
                        message = nil
                    }
                }
            }
            Section("最近续签") {
                ForEach(store.jobs.filter { $0.appID == app.id }.prefix(OS.Metric.urgentRows)) { job in
                    RenewalJobRow(store: store, job: job, now: store.now)
                }
            }
        }
        .formStyle(.grouped)
        .task(id: app.profileUUID) {
            profile = nil
            profileError = nil
            if let id = app.profileUUID {
                do {
                    let result = try await store.profile(for: id)
                    if !Task.isCancelled { profile = result }
                } catch {
                    if !Task.isCancelled { profileError = error.localizedDescription }
                }
            }
        }
    }
}

private struct AddAppView: View {
    let store: RootStore
    @Environment(\.dismiss) private var dismiss
    @ViewState private var projectPath = ""
    @ViewState private var name = ""
    @ViewState private var bundle = ""
    @ViewState private var scheme = ""
    @ViewState private var platform = ManagedDevice.Platform.iPhone

    var body: some View {
        Form {
            TextField("App 名称", text: $name)
            TextField("Bundle ID", text: $bundle)
            TextField("Scheme", text: $scheme)
            Picker("设备平台", selection: $platform) {
                Text("iPhone").tag(ManagedDevice.Platform.iPhone)
                Text("iPad").tag(ManagedDevice.Platform.iPad)
            }
            LabeledContent("Xcode 项目") {
                Button(projectPath.isEmpty ? "选择项目…" : URL(fileURLWithPath: projectPath).lastPathComponent) {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = ["xcodeproj", "xcworkspace"].compactMap { UTType(filenameExtension: $0) }
                    panel.treatsFilePackagesAsDirectories = false
                    if panel.runModal() == .OK, let url = panel.url {
                        projectPath = url.path
                        if name.isEmpty { name = url.deletingPathExtension().lastPathComponent }
                    }
                }
            }
            AdaptiveGlassContainer(spacing: OS.Space.s) {
                HStack {
                    Spacer()
                    Button("取消", role: .cancel) { dismiss() }
                        .omniGlassButton()
                    Button("添加") {
                        store.saveApp(SignedApp(bundleID: bundle, displayName: name, projectPath: projectPath,
                                               scheme: scheme, platform: platform))
                        dismiss()
                    }
                    .omniGlassButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
                    .disabled([name, bundle, scheme, projectPath].contains { $0.trimmingCharacters(in: .whitespaces).isEmpty })
                }
            }
        }
        .formStyle(.grouped)
        .padding(OS.Space.l)
        .frame(width: OS.Metric.onboardingWidth)
    }
}
