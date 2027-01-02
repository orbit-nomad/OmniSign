import AppKit
import OmniSignCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Bindable var store: RootStore
    @ViewState private var loginItem = LoginItem()
    @ViewState private var thresholdDraft: RenewalPolicy?
    @ViewState private var confirmation: Maintenance?
    @ViewState private var maintenanceMessage: String?
    @ViewState private var cacheBytes: Int64?
    @ViewState private var cacheRevision = 0
    @ViewState private var screens = NSScreen.screens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Maintenance {
        case cache, reset
    }

    private var policy: RenewalPolicy { thresholdDraft ?? store.snapshot.policy }
    private var renewalHours: Double { boundedHours(policy.renewalThreshold, in: 12...96, fallback: 48) }
    private var urgentRange: ClosedRange<Double> { 2...min(24, renewalHours) }
    private var urgentHours: Double { boundedHours(policy.urgentThreshold, in: urgentRange, fallback: 12) }

    var body: some View {
        settingsTabs
            .omniScrollEdgeEffect()
            .padding(OS.Space.l)
            .onAppear { loginItem.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = NSScreen.screens
        }
        .onChange(of: store.isDemoMode) { thresholdDraft = nil; cacheBytes = nil }
        .confirmationDialog(confirmation == .cache ? localized("清理旧构建缓存？") : localized("恢复默认设置？"),
                            isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
                            titleVisibility: .visible, presenting: confirmation) { action in
            Button(action == .cache ? localized("移到废纸篓") : localized("恢复默认设置"), role: .destructive) {
                if action == .cache { clearOldCache() }
                else { store.resetPreferences() }
            }
        } message: { action in
            Text(action == .cache ? localized("仅移除七天未修改的构建目录。") : localized("设备、App 和续签历史会保留。"))
        }
    }

    @ViewBuilder
    private var settingsTabs: some View {
        if #available(macOS 15.0, iOS 18.0, *) {
            TabView {
                Tab("通用", systemImage: "gearshape") { general }
                Tab("续签", systemImage: "arrow.triangle.2.circlepath") { renewal }
                Tab("HUD", systemImage: "macbook") { hud }
                Tab("高级", systemImage: "slider.horizontal.3") { advanced }
            }
        } else {
            TabView {
                general.tabItem { Label("通用", systemImage: "gearshape") }
                renewal.tabItem { Label("续签", systemImage: "arrow.triangle.2.circlepath") }
                hud.tabItem { Label("HUD", systemImage: "macbook") }
                advanced.tabItem { Label("高级", systemImage: "slider.horizontal.3") }
            }
        }
    }

    private var general: some View {
        Form {
            Section {
                Picker(tr("Language", "Lingua", "语言"), selection: $store.language) {
                    ForEach(AppLanguage.allCases, id: \.self) { language in
                        Text(language.title).tag(language)
                    }
                }
                .pickerStyle(.menu)
            }
            Section("启动") {
                Toggle("启动时显示主控台", isOn: $store.showWorkbenchAtLaunch)
                Toggle("登录时启动", isOn: Binding(get: { loginItem.enabled }, set: { loginItem.setEnabled($0) }))
                    .disabled(!loginItem.available)
                if let message = loginItem.message {
                    Text(message).font(OS.Font.caption).foregroundStyle(.secondary)
                }
                if loginItem.requiresApproval {
                    Button("打开登录项设置") { SMAppService.openSystemSettingsLoginItems() }
                }
            }
            Section("通知") {
                Toggle("续签失败时发送系统通知",
                       isOn: Binding(get: { store.failureNotifications }, set: store.setFailureNotifications))
                    .disabled(store.isSwitching || Bundle.main.bundleURL.pathExtension != "app")
            }
            Section("运行模式") {
                Toggle("演示模式", isOn: Binding(get: { store.isDemoMode }, set: store.switchDemo))
                    .disabled(store.isSwitching)
                Text("演示使用模拟设备、签名结果和 60 倍速时钟。").font(OS.Font.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var renewal: some View {
        Form {
            Section("检查与有效期") {
                Slider(value: threshold(urgent: false), in: 12...96, step: 6, onEditingChanged: finishThreshold) {
                    Text(tr("Renew below \(Int(renewalHours)) h", "Rinnova sotto le \(Int(renewalHours)) h", "剩余不足 \(Int(renewalHours)) 小时自动续签")).monospacedDigit()
                }
                Slider(value: threshold(urgent: true), in: urgentRange, step: 1,
                       onEditingChanged: finishThreshold) {
                    Text(tr("Urgent below \(Int(urgentHours)) h", "Urgente sotto le \(Int(urgentHours)) h", "剩余不足 \(Int(urgentHours)) 小时标记为紧急")).monospacedDigit()
                }
                ThresholdPreview(policy: policy)
                Picker("检查间隔", selection: policyBinding(\.checkInterval)) {
                    ForEach([5, 10, 15, 30, 60], id: \.self) { minutes in
                        Text(Formatting.interval(Double(minutes) * Formatting.minute)).tag(Double(minutes) * Formatting.minute)
                    }
                    if ![5, 10, 15, 30, 60].contains(where: { Double($0) * Formatting.minute == policy.checkInterval }) {
                        Text(Formatting.interval(policy.checkInterval)).tag(policy.checkInterval)
                    }
                }
                Toggle("唤醒后检查", isOn: policyBinding(\.renewOnWake))
                Toggle("设备上线后续签", isOn: policyBinding(\.renewOnDeviceReconnect))
            }
            Section("失败重试") {
                Stepper(tr("Retry limit · \(policy.maxAttempts)", "Tentativi massimi · \(policy.maxAttempts)", "最多重试 \(policy.maxAttempts) 次"), value: policyBinding(\.maxAttempts), in: 1...10)
                    .monospacedDigit()
                Picker("初始重试间隔", selection: Binding(
                    get: { policy.retryDelays.first ?? Formatting.minute },
                    set: { initial in
                        var updated = policy
                        updated.retryDelays = (0..<updated.maxAttempts).map { initial * pow(2, Double($0)) }
                        store.setPolicy(updated)
                    })) {
                        ForEach([30.0, 60.0, 120.0, 300.0], id: \.self) { delay in
                            Text(Formatting.countdown(delay)).tag(delay)
                        }
                    }
            }
        }
        .formStyle(.grouped)
        .disabled(!store.canRenew)
    }

    private var hud: some View {
        Form {
            Section("显示模式") { HUDModePicker(store: store) }
            Section("显示与交互") {
                Picker("显示屏幕", selection: $store.hudDisplay) {
                    Text("自动").tag("automatic")
                    Text("主显示器").tag("primary")
                    Text("跟随鼠标").tag("pointer")
                    ForEach(screens.compactMap { screen in
                        screen.hudDisplayID.map { (id: $0, name: screen.localizedName) }
                    }, id: \.id) { display in
                        Text(display.name).tag(display.id)
                    }
                    if !["automatic", "primary", "pointer"].contains(store.hudDisplay),
                       !screens.contains(where: { $0.hudDisplayID == store.hudDisplay }) {
                        Text("已断开的屏幕").tag(store.hudDisplay)
                    }
                }
                Slider(value: Binding(get: { Double(store.hoverDelayMilliseconds) },
                                      set: { store.hoverDelayMilliseconds = Int($0) }),
                       in: 0...600, step: 25) {
                    Text(tr("Hover delay · \(store.hoverDelayMilliseconds) ms",
                            "Ritardo apertura · \(store.hoverDelayMilliseconds) ms",
                            "悬停延迟 · \(store.hoverDelayMilliseconds) 毫秒")).monospacedDigit()
                }
                Toggle("全屏 App 时隐藏 HUD", isOn: $store.hideHUDInFullScreen)
                Toggle("呼吸光", isOn: $store.breathingGlowEnabled)
                    .disabled(reduceMotion)
                if reduceMotion {
                    Text("系统已启用减少动态效果，HUD 使用静态状态标记。")
                        .font(OS.Font.caption).foregroundStyle(.secondary)
                }
            }
            Section("边缘胶囊") {
                Picker("吸附边缘", selection: $store.dockEdge) {
                    ForEach(DockEdge.allCases) { Text($0.title).tag($0) }
                }
                .disabled(store.hudMode != .edgePill)
            }
        }
        .formStyle(.grouped)
    }

    private var advanced: some View {
        Form {
            Section("维护") {
                Toggle("在续签日志中显示阶段变化", isOn: $store.verboseActivity)
                Button("打开数据目录") {
                    if let directory = store.dataDirectory {
                        NSWorkspace.shared.open(directory)
                    }
                }
                .disabled(store.dataDirectory == nil)
                LabeledContent("构建缓存", value: cacheBytes.map {
                    ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
                } ?? "—")
                Button("清理旧构建缓存…") { confirmation = .cache }
                    .disabled(!store.canRenew || store.jobs.contains(where: \.isActive) || cacheBytes == nil || cacheBytes == 0)
                Button("导出脱敏诊断…", action: exportDiagnostics)
                Button("恢复默认设置…", role: .destructive) { confirmation = .reset }
                    .disabled(!store.canRenew)
                if let maintenanceMessage { Text(maintenanceMessage).foregroundStyle(.secondary) }
            }
            Section("OmniSign") {
                Label("Apple 开发 App 自动续签", systemImage: "signature")
                if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                    LabeledContent("版本", value: version)
                }
            }
            Section("免费 Apple ID") {
                Text("Personal Team 签名通常在 7 天后到期，每台设备最多保留 3 个活跃 App，每 7 天最多创建 10 个 App ID。额度及可用性由 Apple 决定。")
                Text("OmniSign 使用 Apple 官方工具链，遵循 Apple 的签名机制。请仅续签你有权构建和安装的项目。")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task(id: CacheQuery(directory: store.buildCacheDirectory, revision: cacheRevision)) {
            guard let directory = store.buildCacheDirectory else { return }
            let scan = Task.detached(priority: .utility) { Self.buildCacheSize(directory) }
            let bytes = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
            if !Task.isCancelled { cacheBytes = bytes }
        }
    }

    private struct CacheQuery: Equatable {
        let directory: URL?
        let revision: Int
    }

    nonisolated private static func buildCacheSize(_ directory: URL) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey]
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in files {
            if Task.isCancelled { return 0 }
            if let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true {
                total += Int64(values.totalFileAllocatedSize ?? 0)
            }
        }
        return total
    }

    private func clearOldCache() {
        guard store.canRenew, !store.jobs.contains(where: \.isActive), let directory = store.buildCacheDirectory,
              (try? directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else { return }
        do {
            let cutoff = Date.now.addingTimeInterval(-Formatting.validity)
            let entries = try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey])
            var removed = 0
            for entry in entries {
                let values = try entry.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey])
                guard values.isDirectory == true, values.isSymbolicLink == false,
                      let modified = values.contentModificationDate, modified < cutoff else { continue }
                try FileManager.default.trashItem(at: entry, resultingItemURL: nil)
                removed += 1
            }
            maintenanceMessage = tr("Moved \(removed) build folders to Trash.",
                                    "Cartelle spostate nel Cestino · \(removed)",
                                    "已将 \(removed) 个构建文件夹移到废纸篓。")
        } catch {
            maintenanceMessage = localized("无法清理所有旧构建缓存。")
        }
        cacheRevision += 1
    }

    private func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "OmniSign-Diagnostics.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let summary: [String: Any] = [
            "demo": store.isDemoMode,
            "devices": store.devices.count,
            "apps": store.snapshot.apps.count,
            "diagnostics": store.diagnostics.map { ["check": $0.id.rawValue, "status": $0.status.rawValue] }
        ]
        do {
            let data = try JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url, options: .atomic)
            maintenanceMessage = localized("诊断摘要已导出。")
        } catch {
            maintenanceMessage = localized("无法保存诊断摘要。")
        }
    }

    private func boundedHours(_ interval: TimeInterval, in range: ClosedRange<Double>, fallback: Double) -> Double {
        let hours = interval / Formatting.hour
        return min(range.upperBound, max(range.lowerBound, hours.isFinite ? hours : fallback))
    }

    private func threshold(urgent: Bool) -> Binding<Double> {
        Binding(get: {
            urgent ? urgentHours : renewalHours
        }, set: { hours in
            var updated = policy
            if urgent {
                updated.renewalThreshold = renewalHours * Formatting.hour
                updated.urgentThreshold = hours * Formatting.hour
            }
            else {
                updated.renewalThreshold = hours * Formatting.hour
                updated.urgentThreshold = min(updated.urgentThreshold, updated.renewalThreshold)
            }
            if thresholdDraft != nil { thresholdDraft = updated }
            else { store.setPolicy(updated) }
        })
    }

    private func finishThreshold(_ editing: Bool) {
        if editing { thresholdDraft = store.snapshot.policy }
        else if let draft = thresholdDraft {
            thresholdDraft = nil
            store.setPolicy(draft)
        }
    }

    private func policyBinding<Value>(_ key: WritableKeyPath<RenewalPolicy, Value>) -> Binding<Value> {
        Binding(get: { policy[keyPath: key] }, set: { value in
            var updated = policy
            updated[keyPath: key] = value
            store.setPolicy(updated)
        })
    }
}

struct HUDModePicker: View {
    let store: RootStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var modeGlass

    var body: some View {
        AdaptiveGlassContainer(spacing: OS.Space.s) {
            HStack(spacing: OS.Space.s) {
                ForEach(HUDMode.allCases) { mode in
                    let selected = store.hudMode == mode
                    let shape = RoundedRectangle(cornerRadius: OS.Radius.m, style: .continuous)
                    Button {
                        withAnimation(OS.Motion.resolve(OS.Motion.content, reduceMotion: reduceMotion)) {
                            store.hudMode = mode
                        }
                    } label: {
                        VStack(spacing: OS.Space.s) {
                            Image(systemName: mode.symbol)
                                .font(.system(size: OS.Metric.deviceIcon))
                                .foregroundStyle(selected ? OS.Color.accent : .primary)
                            Text(mode.title)
                                .font(OS.Font.caption)
                                .foregroundStyle(selected ? .primary : .secondary)
                        }
                        .padding(OS.Space.m)
                        .frame(maxWidth: .infinity)
                        .omniGlass(
                            selected ? .tinted(OS.Color.accent.opacity(0.22)) : .regular,
                            in: shape,
                            interactive: true
                        )
                        .omniGlassID(mode, in: modeGlass)
                        .overlay {
                            if selected {
                                shape.strokeBorder(OS.Color.accent.opacity(0.75), lineWidth: 1)
                                    .allowsHitTesting(false)
                            }
                        }
                        .contentShape(shape)
                    }
                    .buttonStyle(TactileButtonStyle(scale: 0.97))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }
}

private struct ThresholdPreview: View {
    let policy: RenewalPolicy

    var body: some View {
        VStack(spacing: OS.Space.xs) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(OS.Color.Status.healthy).opacity(0.3)
                        .frame(height: OS.Space.xs)
                    marker(time: policy.renewalThreshold, color: OS.Color.Status.warning, width: proxy.size.width)
                    marker(time: policy.urgentThreshold, color: OS.Color.Status.urgent, width: proxy.size.width)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: OS.Space.l)
            HStack {
                Text("过期")
                Spacer()
                Text("7 天")
            }
            .font(OS.Font.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityLabel("描述文件有效期阈值预览")
    }

    private func marker(time: TimeInterval, color: Color, width: CGFloat) -> some View {
        Capsule().fill(color).frame(width: OS.Space.xxs, height: OS.Space.l)
            .offset(x: width * max(0, min(1, time / Formatting.validity)))
    }
}

@MainActor private struct LoginItem {
    var enabled = false
    var requiresApproval = false
    var message: String?
    var available: Bool { Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil }

    mutating func refresh() {
        guard available else {
            message = localized("从打包的 OmniSign.app 启动后即可设置登录项。")
            return
        }
        let status = SMAppService.mainApp.status
        enabled = status == .enabled || status == .requiresApproval
        requiresApproval = status == .requiresApproval
        message = requiresApproval ? localized("请在系统设置中允许 OmniSign 登录时启动。") : nil
    }

    mutating func setEnabled(_ enabled: Bool) {
        guard available else { return }
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            refresh()
        } catch {
            refresh()
            message = error.localizedDescription
        }
    }
}
