import SwiftUI
import OmniSignCore

struct WorkbenchView: View {
    @Bindable var store: RootStore
    @AppStorage("finishedOnboarding") private var finishedOnboarding = false
    @AppStorage("workbenchSidebarWidth") private var sidebarWidth: Double = Double(OS.Metric.sidebar)
    @ViewState private var columnVisibility: NavigationSplitViewVisibility = .all
    @ViewState private var showOnboarding = false
    @ViewState private var search = ""

    private var selection: Binding<WorkbenchSection?> {
        Binding(get: { store.selectedSection }, set: { if let value = $0 { store.selectedSection = value } })
    }

    private var clampedSidebarWidth: CGFloat {
        min(max(sidebarWidth, OS.Metric.sidebarMin), OS.Metric.sidebarMax)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebarContent
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.width
                } action: { newWidth in
                    guard newWidth >= OS.Metric.sidebarMin,
                          newWidth <= OS.Metric.sidebarMax,
                          abs(sidebarWidth - newWidth) > 0.5 else { return }
                    sidebarWidth = newWidth
                }
                .navigationSplitViewColumnWidth(
                    min: OS.Metric.sidebarMin,
                    ideal: clampedSidebarWidth,
                    max: OS.Metric.sidebarMax
                )
        } detail: {
            NavigationStack {
                detailContent
                    .navigationTitle(store.selectedSection.title)
                    .navigationSubtitle(navigationSubtitle)
                    .toolbar {
                        workbenchToolbar
                    }
            }
        }
        .searchable(text: $search, placement: .toolbar, prompt: "搜索 App、Bundle ID 或设备")
        .onChange(of: search) { _, query in
            guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  ![.devices, .logs].contains(store.selectedSection) else { return }
            store.selectedSection = .devices
        }
        .frame(minWidth: OS.Metric.minimumWidth, minHeight: OS.Metric.minimumHeight)
        .font(OS.Font.body)
        .onAppear {
            showOnboarding = !finishedOnboarding && !store.isDemoMode
        }
        .sheet(isPresented: $showOnboarding, onDismiss: { finishedOnboarding = true }) {
            OnboardingView(store: store) { showOnboarding = false }
        }
        .sheet(isPresented: $store.showDeveloperGuide) {
            DeveloperModeGuide { store.showDeveloperGuide = false }
        }
        .id(store.language)
        .environment(\.locale, store.language.locale)
    }

    @ViewBuilder
    private var sidebarContent: some View {
        let list = List(selection: selection) {
            Section("工作区") {
                ForEach([WorkbenchSection.overview, .devices, .logs, .doctor]) { section in
                    sidebarRow(for: section)
                }
            }
            Section("系统") {
                sidebarRow(for: .settings)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            CountdownTimeline(store: store, expiration: store.shortest(in: store.placements)?.expiration) { now in
                AdaptiveGlassContainer {
                    WorkbenchCard {
                        VStack(alignment: .leading, spacing: OS.Space.xs) {
                            HealthLabel(level: store.health(at: now))
                            Text(tr("Next check \(Formatting.clock(store.snapshot.nextEvaluationAt))",
                                    "Prossimo controllo \(Formatting.clock(store.snapshot.nextEvaluationAt))",
                                    "下次检查 \(Formatting.clock(store.snapshot.nextEvaluationAt))"))
                                .font(OS.Font.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding([.horizontal, .bottom], OS.Space.m)
                .padding(.top, OS.Space.xs)
            }
        }

        // On macOS 26+ let NavigationSplitView supply the native floating Liquid Glass sidebar.
        // On macOS 14–15 fall back to CodexBar-style edge-to-edge NSVisualEffectView sidebar chrome.
        if #available(macOS 26.0, iOS 26.0, *) {
            list
        } else {
            list
                .scrollContentBackground(.hidden)
                .background {
                    VisualEffectView(material: .sidebar, state: .followsWindowActiveState)
                        .ignoresSafeArea()
                }
        }
    }

    private func sidebarRow(for section: WorkbenchSection) -> some View {
        HStack(spacing: OS.Space.s) {
            SidebarIconChip(systemImage: section.symbol, color: section.iconColor)
            Text(section.title)
        }
        .badge(badgeCount(for: section))
        .tag(section)
    }

    @ViewBuilder
    private var detailContent: some View {
        let content: some View = Group {
            if store.selectedSection == .settings {
                SettingsView(store: store)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: OS.Space.xxl) {
                        if #unavailable(macOS 26.0) {
                            Text(store.selectedSection.title)
                                .font(OS.Font.largeTitle)
                                .accessibilityAddTraits(.isHeader)
                        }
                        switch store.selectedSection {
                        case .overview: OverviewView(store: store)
                        case .devices: DevicesAppsView(store: store, search: search)
                        case .logs: RenewalLogsView(store: store, search: search)
                        case .doctor: EnvironmentDoctorView(store: store)
                        case .settings: EmptyView()
                        }
                    }
                    .frame(maxWidth: OS.Metric.contentWidth, alignment: .leading)
                    .padding(OS.Space.xxxl)
                    .frame(maxWidth: .infinity)
                }
                .omniScrollEdgeEffect()
            }
        }

        if #available(macOS 26.0, iOS 26.0, *) {
            content
        } else {
            content
                .background {
                    VisualEffectView(material: .windowBackground, state: .followsWindowActiveState)
                        .ignoresSafeArea()
                }
        }
    }

    @ToolbarContentBuilder
    private var workbenchToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            WorkbenchHistoryButtons(store: store)
        }

        if store.isDemoMode || store.isReadOnly {
            ToolbarItemGroup(placement: .status) {
                if store.isDemoMode { DemoBadge() }
                if store.isReadOnly {
                    Label("只读", systemImage: "lock")
                        .font(OS.Font.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }

        if #available(macOS 26.0, iOS 26.0, *) {
            ToolbarSpacer(.fixed)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button("扫描设备", systemImage: "antenna.radiowaves.left.and.right") {
                store.scan()
            }
            .disabled(store.isScanning || store.isSwitching)
            .help("扫描无线及有线已配对设备")

            Button("全部续签", systemImage: "arrow.clockwise") {
                store.renewAll()
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(!store.canRenew || store.snapshot.apps.isEmpty)
            .help("立即续签全部托管 App")
        }
    }

    private var navigationSubtitle: String {
        let status = HealthPresentation(store.health(at: store.now)).label
        let count = store.devices.count
        let apps = store.snapshot.apps.count
        let devices = count == 1 ? tr("1 device", "1 dispositivo", "1 台设备") : tr("\(count) devices", "\(count) dispositivi", "\(count) 台设备")
        return [status, devices, tr(apps == 1 ? "1 app" : "\(apps) apps", "\(apps) app", "\(apps) 个 App")].joined(separator: " · ") + (store.isDemoMode ? " · DEMO" : "")
    }

    private func badgeCount(for section: WorkbenchSection) -> Int {
        switch section {
        case .logs: store.running.count
        case .doctor: store.diagnostics.count(where: { $0.status == .fail })
        default: 0
        }
    }
}

private struct WorkbenchHistoryButtons: View {
    let store: RootStore

    var body: some View {
        ControlGroup {
            Button {
                store.goBack()
            } label: {
                Label("返回", systemImage: "chevron.backward")
            }
            .disabled(!store.canGoBack)
            .keyboardShortcut("[", modifiers: .command)
            .help("返回")

            Button {
                store.goForward()
            } label: {
                Label("前进", systemImage: "chevron.forward")
            }
            .disabled(!store.canGoForward)
            .keyboardShortcut("]", modifiers: .command)
            .help("前进")
        }
        .controlGroupStyle(.navigation)
        .labelStyle(.iconOnly)
        .fixedSize()
    }
}

private extension WorkbenchSection {
    var iconColor: Color {
        switch self {
        case .overview: OS.Color.Platform.iPhone
        case .devices: OS.Color.Platform.iPad
        case .logs: OS.Color.Status.renewing
        case .doctor: OS.Color.Status.healthy
        case .settings: .gray
        }
    }
}

private struct OnboardingView: View {
    let store: RootStore
    let finish: () -> Void
    @ViewState private var step = 0
    @Namespace private var stepGlass

    private let titles = [localized("欢迎使用 OmniSign"), localized("检查开发环境"), localized("选择 HUD 样式")]

    var body: some View {
        VStack(alignment: .leading, spacing: OS.Space.xl) {
            AdaptiveGlassContainer(spacing: OS.Space.s) {
                HStack(spacing: OS.Space.s) {
                    ForEach(titles.indices, id: \.self) { index in
                        let active = index == step
                        Capsule()
                            .fill(active ? OS.Color.accent : OS.Color.Surface.inset)
                            .frame(width: active ? 28 : 10, height: 6)
                            .omniGlassID("onboarding-step-\(index)", in: stepGlass)
                    }
                }
                .animation(OS.Motion.content, value: step)
            }
            Text(titles[step])
                .font(OS.Font.largeTitle)
            switch step {
            case 0:
                Text("查看开发签名的有效期，为 iPhone 和 iPad 上的开发 App 自动续签。")
                Label("Mac 主程序 → 统一自动续签服务 → Apple 设备", systemImage: "point.3.connected.trianglepath.dotted")
            case 1:
                if store.diagnostics.isEmpty { ProgressView("正在读取环境…") }
                ForEach(store.diagnostics.filter { [.xcodeInstalled, .signingIdentity, .wirelessPairing].contains($0.id) }) { check in
                    Label(check.title + " · " + check.detail,
                          systemImage: check.status == .pass ? "checkmark.circle.fill" : "exclamationmark.circle")
                }
                AdaptiveGlassContainer(spacing: OS.Space.s) {
                    HStack(spacing: OS.Space.s) {
                        Button("按指引修复") { store.selectedSection = .doctor; finish() }
                            .omniGlassButton()
                        Button("先看看演示") { store.switchDemo(true); step = 2 }
                            .omniGlassButton()
                    }
                }
            default:
                HUDModePicker(store: store)
            }
            Divider()
            Text("OmniSign 使用 Apple 官方工具链与免费开发者账号，遵循 Apple 的签名机制。")
                .font(OS.Font.caption)
                .foregroundStyle(.secondary)
            AdaptiveGlassContainer(spacing: OS.Space.s) {
                HStack {
                    if step > 0 {
                        Button("上一步") { step -= 1 }
                            .omniGlassButton()
                    }
                    Spacer()
                    Button(step == 2 ? localized("开始使用") : localized("继续")) {
                        if step == 2 { finish() } else { step += 1 }
                    }
                    .omniGlassButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(OS.Space.xxxl)
        .frame(width: OS.Metric.onboardingWidth)
    }
}
