import AppKit
import OmniSignCore
import SwiftUI
import UniformTypeIdentifiers

struct DevicesAppsView: View {
    let store: RootStore
    let search: String
    @ViewState private var platform: ManagedDevice.Platform?
    @ViewState private var inspectorAppID: UUID?
    @ViewState private var adding = false
    @ViewState private var editApp: SignedApp?
    @ViewState private var removal: SignedApp?

    private var visibleDevices: [ManagedDevice] {
        store.devices.filter { device in
            (platform == nil || device.platform == platform) && matches(device)
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: OS.Space.l) {
                    if #unavailable(macOS 26.0) {
                        Text(store.selectedSection.title)
                            .font(OS.Font.largeTitle)
                            .accessibilityAddTraits(.isHeader)
                    }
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
                            Button("添加 App…", systemImage: "plus") { adding = true }
                                .omniGlassButton()
                                .disabled(!store.canAddApp)
                                .help(store.isDemoMode ? "仅在退出演示模式后可用" : "添加 App")
                        }
                    }
                    CountdownTimeline(store: store, expiration: store.shortest(in: store.placements)?.expiration) { now in
                        AdaptiveGlassContainer(spacing: OS.Space.l) {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: OS.Metric.deviceCardMin,
                                                                  maximum: OS.Metric.deviceCardMax), spacing: OS.Space.l, alignment: .top)],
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
                            !store.devices.contains { app.matches($0, demo: store.isDemoMode) } &&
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
                .frame(maxWidth: OS.Metric.contentWidth, alignment: .leading)
                .padding(OS.Space.xxxl)
                .frame(maxWidth: .infinity)
            }
            .omniScrollEdgeEffect()
            .onChange(of: store.selectedDeviceID, initial: true) { _, deviceID in
                guard let deviceID else { return }
                platform = nil
                Task { @MainActor in
                    await Task.yield()
                    proxy.scrollTo(deviceID, anchor: .top)
                }
            }
        }
        .sheet(isPresented: $adding) { AddAppView(store: store) }
        .sheet(item: $editApp) { AddAppView(store: store, original: $0) }
        .confirmationDialog("停止管理此项目？",
                            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
                            titleVisibility: .visible, presenting: removal) { app in
            Button("移除", role: .destructive) { store.removeApp(app) }
        } message: { _ in
            Text("已安装的 App 将保留在设备上。")
        }
        .inspector(isPresented: Binding(get: { inspectorAppID != nil }, set: { if !$0 { inspectorAppID = nil } })) {
            if let app = store.snapshot.apps.first(where: { $0.id == inspectorAppID }) {
                ProfileInspector(store: store, app: app) { editApp = app }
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
        let online = device.lastSeenAt != nil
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
                    Text("活跃 App · \(count) / \(account.maxActiveAppsPerDevice)")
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
        let level = entry.health(at: now, policy: store.snapshot.policy, deviceOnly: true)
        let isWatch = device.platform == .watch
        let identifier = isWatch ? (app.destination?.watchBundleID ?? app.bundleID) : app.bundleID
        let expiry = entry.deviceExpiration
        return HStack(spacing: OS.Space.s) {
            Button {
                inspectorAppID = app.id
            } label: {
                HStack(spacing: OS.Space.s) {
                    CountdownRing(remaining: expiry?.timeIntervalSince(now), level: level,
                                  progress: entry.deviceJob?.progress, label: app.displayName,
                                  size: OS.Metric.appRing, lineWidth: OS.Metric.appRingLine)
                    VStack(alignment: .leading, spacing: OS.Space.xxs) {
                        Text(app.displayName).font(OS.Font.headline).lineLimit(1)
                        Text(identifier).font(OS.Font.mono).foregroundStyle(.secondary).truncationMode(.middle)
                            .lineLimit(1)
                        let status = isWatch && app.destination?.syncWatchViaPhone == true ?
                            "由 iPhone 管理" : "待验证"
                        Text(!store.isDemoMode && entry.deviceNeedsVerification ? status :
                            Formatting.countdown(expiry?.timeIntervalSince(now)))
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
                if !store.isDemoMode && device.platform == .iPhone && app.isWatchCompanion {
                    Button("仅续签 iPhone") {
                        store.renew(appID: app.id, deviceID: device.id, phoneOnly: true)
                    }
                    .disabled(!store.canRenew || !device.isPaired || entry.job?.isActive == true)
                }
                Button("查看描述文件") { inspectorAppID = app.id }
                Button("编辑…") { editApp = app }
                    .disabled(!store.canAddApp || entry.job?.isActive == true)
                Button("在 Finder 中显示项目") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.projectPath)])
                }
                .disabled(store.isDemoMode || app.projectPath.isEmpty)
                Button("从管理中移除", role: .destructive) { removal = app }
                    .disabled(!store.canRenew || entry.job?.isActive == true || store.isDemoMode)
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
    let edit: () -> Void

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
                    DisclosureGroup("授权") {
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
                LabeledContent("Scheme", value: app.scheme)
                LabeledContent("构建配置", value: app.configuration)
                if let target = app.destination {
                    LabeledContent("续签", value: target.automatic ?
                        "自动" : "手动")
                    if target.syncWatchViaPhone {
                        LabeledContent("Apple Watch", value: "由 iPhone 管理")
                    }
                }
                ForEach([app.phoneReceipt, app.watchReceipt].compactMap { $0 }, id: \.deviceID) { receipt in
                    LabeledContent(store.deviceName(receipt.deviceID), value: "#" + receipt.build)
                    Text(receipt.expires.formatted()).font(OS.Font.mono)
                }
                Button("编辑…", action: edit)
                    .disabled(!store.canAddApp || store.jobs.contains { $0.appID == app.id && $0.isActive })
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
