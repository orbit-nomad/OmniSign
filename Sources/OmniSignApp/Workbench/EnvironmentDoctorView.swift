import OmniSignCore
import SwiftUI

struct EnvironmentDoctorView: View {
    let store: RootStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var visibleChecks: [DiagnosticCheck] = []

    var body: some View {
        VStack(alignment: .leading, spacing: OS.Space.xxl) {
            AdaptiveGlassContainer(spacing: OS.Space.s) {
                HStack(spacing: OS.Space.s) {
                    let checks = store.diagnostics
                    diagnosticBadge("\(checks.count { $0.status == .pass }) 通过",
                                    symbol: "checkmark.circle.fill", color: OS.Color.Status.healthy)
                    diagnosticBadge("\(checks.count { $0.status == .warn }) 警告",
                                    symbol: "exclamationmark.triangle.fill", color: OS.Color.Status.warning)
                    diagnosticBadge("\(checks.count { $0.status == .fail }) 失败",
                                    symbol: "xmark.octagon.fill", color: OS.Color.Status.urgent)
                    Spacer()
                    if store.isChecking { ProgressView().controlSize(.small) }
                    Button("重新检测", systemImage: "arrow.clockwise") { store.inspect() }
                        .omniGlassButton()
                        .disabled(store.isChecking || store.isSwitching)
                }
            }
            if visibleChecks.isEmpty {
                ContentUnavailableView("暂无检测结果", systemImage: "stethoscope",
                                       description: Text("检测 Xcode、签名账号和已配对设备。"))
            }
            group("Xcode", ids: [.xcodeInstalled, .commandLineTools])
            group("Apple ID", ids: [.xcodeAccount, .signingIdentity, .quota])
            group("设备", ids: [.wirelessPairing, .developerMode, .deviceReachability])
            group("系统", ids: [.diskSpace, .profileDirectory, .network])
        }
        .task(id: store.diagnostics) {
            let checks = store.diagnostics
            guard !reduceMotion else { visibleChecks = checks; return }
            visibleChecks = []
            for check in checks {
                guard !Task.isCancelled else { return }
                withAnimation(OS.Motion.content) { visibleChecks.append(check) }
                do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
            }
        }
    }

    @ViewBuilder private func group(_ title: String, ids: [DiagnosticCheck.ID]) -> some View {
        let checks = ids.compactMap { id in visibleChecks.first { $0.id == id } }
        if !checks.isEmpty {
            VStack(alignment: .leading, spacing: OS.Space.s) {
                Text(title).font(OS.Font.title)
                WorkbenchCard {
                    VStack(alignment: .leading, spacing: OS.Space.m) {
                        ForEach(checks) { check in
                            let presentation = style(check.status)
                            HStack(alignment: .top, spacing: OS.Space.m) {
                                Image(systemName: presentation.symbol)
                                    .foregroundStyle(HealthPresentation(presentation.level).contrastColor)
                                    .accessibilityLabel(presentation.label)
                                VStack(alignment: .leading, spacing: OS.Space.xxs) {
                                    Text(store.isDemoMode ? diagnosticTitle(check.id) : check.title)
                                        .font(OS.Font.headline)
                                    Text(check.detail).font(OS.Font.callout).foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                                Spacer()
                                if let action = check.remediation {
                                    Button(remediationTitle(for: action)) { store.remediate(action) }
                                        .omniGlassButton()
                                        .disabled(store.isDemoMode)
                                        .help(store.isDemoMode ? "演示模式不可用" : remediationTitle(for: action))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func diagnosticBadge(_ text: String, symbol: String, color: Color) -> some View {
        Label(text, systemImage: symbol)
            .font(OS.Font.mono)
            .foregroundStyle(color)
            .padding(.horizontal, OS.Space.m)
            .padding(.vertical, OS.Space.xs)
            .omniGlass(.tinted(color.opacity(0.14)), in: Capsule())
    }

    private func style(_ status: DiagnosticCheck.Status) -> (symbol: String, level: HealthLevel, label: String) {
        switch status {
        case .pass: ("checkmark.circle.fill", .healthy, "通过")
        case .warn: ("exclamationmark.triangle.fill", .warning, "警告")
        case .fail: ("xmark.octagon.fill", .failed, "失败")
        case .unknown: ("circle.dashed", .unknown, "未知")
        }
    }

    private func remediationTitle(for action: Remediation) -> String {
        switch action {
        case .openXcode: "打开 Xcode"
        case .installCommandLineTools: "安装命令行工具"
        case .openDeveloperSettings: "查看步骤"
        case .openWorkbench: "查看主控台"
        }
    }

    private func diagnosticTitle(_ id: DiagnosticCheck.ID) -> String {
        switch id {
        case .xcodeInstalled: "Xcode"
        case .commandLineTools: "Command Line Tools"
        case .xcodeAccount: "Xcode 账号"
        case .signingIdentity: "Apple Development"
        case .developerMode: "开发者模式"
        case .wirelessPairing: "无线配对"
        case .deviceReachability: "设备连接"
        case .diskSpace: "磁盘空间"
        case .profileDirectory: "描述文件"
        case .quota: "免费账号配额"
        case .network: "网络"
        }
    }
}

struct DeveloperModeGuide: View {
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: OS.Space.l) {
            Label("开启开发者模式", systemImage: "hammer").font(OS.Font.title)
            Text("1. 在 iPhone 或 iPad 上打开「设置」。")
            Text("2. 进入「隐私与安全性」›「开发者模式」，打开开关。")
            Text("3. 重启设备并解锁，按系统提示确认，然后在 OmniSign 重新检测。")
            Button("完成", action: done)
                .omniGlassButton(prominent: true)
                .keyboardShortcut(.defaultAction)
        }
        .padding(OS.Space.xxxl)
        .frame(width: OS.Metric.onboardingWidth, alignment: .leading)
    }
}
