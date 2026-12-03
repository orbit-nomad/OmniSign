import SwiftUI

struct WorkbenchView: View {
    @Bindable var store: RootStore
    @AppStorage("finishedOnboarding") private var finishedOnboarding = false
    @ViewState private var showOnboarding = false
    @ViewState private var search = ""
    @ViewState private var searchVisible = false
    @FocusState private var searchFocused: Bool

    private var selection: Binding<WorkbenchSection?> {
        Binding(get: { store.selectedSection }, set: { if let value = $0 { store.selectedSection = value } })
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: OS.Space.s) {
                List(selection: selection) {
                    ForEach(WorkbenchSection.allCases) { section in
                        HStack {
                            Label(section.title, systemImage: section.symbol)
                            if let badge = badge(for: section), badge.count > 0 {
                                Spacer()
                                Text(badge.count, format: .number)
                                    .font(OS.Font.mono)
                                    .foregroundStyle(badge.color)
                            }
                        }
                        .tag(section)
                    }
                }
                .listStyle(.sidebar)
                CountdownTimeline(store: store, expiration: store.shortest(in: store.placements)?.expiration) { now in
                    WorkbenchCard {
                        VStack(alignment: .leading, spacing: OS.Space.xs) {
                            HealthLabel(level: store.health(at: now))
                            Text("下次检查 \(Formatting.clock(store.snapshot.nextEvaluationAt))")
                                .font(OS.Font.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding([.horizontal, .bottom], OS.Space.m)
                }
            }
            .navigationSplitViewColumnWidth(min: OS.Metric.sidebarMin, ideal: OS.Metric.sidebar,
                                            max: OS.Metric.sidebarMax)
            .background { VisualEffectView(material: .sidebar) }
        } detail: {
            if store.selectedSection == .settings {
                SettingsView(store: store)
                    .background { VisualEffectView(material: .underWindowBackground) }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: OS.Space.xxl) {
                        Text(store.selectedSection.title).font(OS.Font.largeTitle)
                            .accessibilityAddTraits(.isHeader)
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
                .background { VisualEffectView(material: .underWindowBackground) }
            }
        }
        .frame(minWidth: OS.Metric.minimumWidth, minHeight: OS.Metric.minimumHeight)
        .font(OS.Font.body)
        .toolbar {
            ToolbarItemGroup {
                Button("全部续签", systemImage: "arrow.clockwise") { store.renewAll() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(!store.canRenew || store.snapshot.apps.isEmpty)
                if searchVisible {
                    TextField("搜索 App 或设备", text: $search)
                        .focused($searchFocused)
                        .onExitCommand { searchVisible = false; search = "" }
                        .frame(minWidth: OS.Metric.sidebar)
                }
                Button("搜索", systemImage: "magnifyingglass") {
                    if ![.devices, .logs].contains(store.selectedSection) { store.selectedSection = .devices }
                    searchVisible = true
                    searchFocused = true
                }
                .keyboardShortcut("f", modifiers: .command)
                if store.isDemoMode { DemoBadge() }
                if store.isReadOnly { Label("只读", systemImage: "lock") }
            }
        }
        .onAppear {
            showOnboarding = !finishedOnboarding && !store.isDemoMode
        }
        .sheet(isPresented: $showOnboarding, onDismiss: { finishedOnboarding = true }) {
            OnboardingView(store: store) { showOnboarding = false }
        }
        .sheet(isPresented: $store.showDeveloperGuide) {
            DeveloperModeGuide { store.showDeveloperGuide = false }
        }
    }

    private func badge(for section: WorkbenchSection) -> (count: Int, color: Color)? {
        switch section {
        case .logs: (store.running.count, OS.Color.Status.renewing)
        case .doctor: (store.diagnostics.count(where: { $0.status == .fail }), OS.Color.Status.urgent)
        default: nil
        }
    }
}

private struct OnboardingView: View {
    let store: RootStore
    let finish: () -> Void
    @ViewState private var step = 0

    var body: some View {
        VStack(alignment: .leading, spacing: OS.Space.xl) {
            Text(["欢迎使用 OmniSign", "检查开发环境", "选择 HUD 样式"][step])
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
                HStack {
                    Button("按指引修复") { store.selectedSection = .doctor; finish() }
                    Button("先看看演示") { store.switchDemo(true); step = 2 }
                }
            default:
                HUDModePicker(store: store)
            }
            Divider()
            Text("OmniSign 使用 Apple 官方工具链与免费开发者账号，遵循 Apple 的签名机制。")
                .font(OS.Font.caption).foregroundStyle(.secondary)
            HStack {
                if step > 0 { Button("上一步") { step -= 1 } }
                Spacer()
                Button(step == 2 ? "开始使用" : "继续") {
                    if step == 2 { finish() } else { step += 1 }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(OS.Space.xxxl)
        .frame(width: OS.Metric.onboardingWidth)
    }
}
