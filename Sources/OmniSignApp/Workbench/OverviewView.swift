import OmniSignCore
import SwiftUI

struct OverviewView: View {
    let store: RootStore

    var body: some View {
        CountdownTimeline(store: store, expiration: store.shortest(in: store.placements)?.expiration) { now in
            VStack(alignment: .leading, spacing: OS.Space.xxl) {
                AdaptiveGlassContainer(spacing: OS.Space.s) {
                    HStack(spacing: OS.Space.s) {
                        HealthStatusPill(level: store.health(at: now))
                        Spacer()
                        if store.isScanning { ProgressView().controlSize(.small) }
                        Button("扫描设备", systemImage: "antenna.radiowaves.left.and.right") { store.scan() }
                            .omniGlassButton()
                            .disabled(store.isScanning || store.isSwitching)
                        Button("全部立即续签", systemImage: "arrow.clockwise") { store.renewAll() }
                            .omniGlassButton(prominent: true)
                            .disabled(!store.canRenew || store.snapshot.apps.isEmpty)
                    }
                }
                ArchitectureFlow(store: store, now: now)

                AdaptiveGlassContainer(spacing: OS.Space.m) {
                    HStack(alignment: .top, spacing: OS.Space.m) {
                        tile(localized("最短剩余"), value: Formatting.countdown(store.shortest(in: store.placements)?.remaining(at: now), compact: true),
                             detail: store.shortest(in: store.placements)?.app.displayName ?? localized("暂无有效期"),
                             color: HealthPresentation(store.health(at: now)).contrastColor)
                        tile(localized("管理中"), value: "\(store.snapshot.apps.count) App", detail: tr("Devices · \(store.devices.count)", "Dispositivi · \(store.devices.count)", "设备 · \(store.devices.count)"))
                        quotaTile(now: now)
                        tile(localized("下次检查"), value: Formatting.clock(store.snapshot.nextEvaluationAt),
                             detail: tr("Every ", "Ogni ", "每 ") + Formatting.interval(store.snapshot.policy.checkInterval))
                    }
                }

                let upcoming = store.placements.filter {
                    let level = $0.health(at: now, policy: store.snapshot.policy)
                    return level == .warning || level >= .urgent
                }.sorted { ($0.expiration ?? .distantFuture) < ($1.expiration ?? .distantFuture) }
                if !upcoming.isEmpty {
                    Text("即将过期").font(OS.Font.title)
                    WorkbenchCard {
                        VStack(spacing: OS.Space.s) {
                            ForEach(upcoming.prefix(OS.Metric.urgentRows)) { entry in
                                HStack(spacing: OS.Space.m) {
                                    CountdownRing(remaining: entry.remaining(at: now),
                                                  level: entry.health(at: now, policy: store.snapshot.policy),
                                                  label: entry.app.displayName, size: OS.Metric.appRing,
                                                  lineWidth: OS.Metric.appRingLine)
                                    VStack(alignment: .leading) {
                                        Text(entry.app.displayName).font(OS.Font.headline)
                                        Text(entry.device?.name ?? localized("未连接设备")).font(OS.Font.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("立即续签") { store.renew(appID: entry.app.id, deviceID: entry.device?.id) }
                                        .omniGlassButton()
                                        .disabled(!store.canRenew || entry.device?.isPaired != true || entry.app.platform == .watch)
                                }
                            }
                        }
                    }
                }
                if !store.jobs.filter(\.isActive).isEmpty {
                    Text("当前任务").font(OS.Font.title)
                    ForEach(store.jobs.filter(\.isActive).prefix(OS.Metric.urgentRows)) { job in
                        WorkbenchCard { RenewalJobRow(store: store, job: job, now: now) }
                    }
                }
                if !store.notices.isEmpty {
                    Text("提醒").font(OS.Font.title)
                    ForEach(store.notices) { notice in
                        WorkbenchCard {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(notice.title).font(OS.Font.headline)
                                    if let body = notice.body { Text(body).foregroundStyle(.secondary) }
                                }
                                Spacer()
                                ForEach(notice.actions.filter { $0 != .dismiss }, id: \.self) { action in
                                    Button(action.title) { store.perform(action, from: notice) }
                                        .omniGlassButton()
                                        .disabled(store.isDemoMode && action.requiresLive)
                                }
                                Button("关闭提醒", systemImage: "xmark") { store.dismiss(notice) }
                                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                            }
                        }
                    }
                }
                if !store.activity.isEmpty {
                    Text("最近活动").font(OS.Font.title)
                    WorkbenchCard {
                        VStack(alignment: .leading, spacing: OS.Space.s) {
                            ForEach(store.activity.prefix(OS.Metric.recentRows)) { entry in
                                ActivityRow(entry: entry)
                            }
                        }
                    }
                }
                if store.devices.isEmpty {
                    ContentUnavailableView {
                        Label("连接一台设备开始", systemImage: "iphone.and.arrow.forward")
                    } actions: {
                        Button("打开环境诊断") { store.selectedSection = .doctor }
                        if !store.isDemoMode {
                            Button("试试演示模式") { store.switchDemo(true) }.disabled(store.isSwitching)
                        }
                    }
                }
            }
        }
    }

    private func tile(_ title: String, value: String, detail: String, color: Color = .primary) -> some View {
        WorkbenchCard(interactive: true) {
            VStack(alignment: .leading, spacing: OS.Space.xs) {
                Text(title).font(OS.Font.headline).foregroundStyle(.secondary)
                Text(value).font(OS.Font.ringValueLarge).foregroundStyle(color)
                    .contentTransition(.numericText())
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text(detail).font(OS.Font.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func quotaTile(now: Date) -> some View {
        let quota = store.account(at: now)
        return WorkbenchCard(interactive: true) {
            HStack(alignment: .center, spacing: OS.Space.m) {
                VStack(alignment: .leading, spacing: OS.Space.xs) {
                    Text("7 天 App ID").font(OS.Font.headline).foregroundStyle(.secondary)
                    Text("\(quota.appIDsUsedInLast7Days) / \(quota.maxAppIDsPer7Days)")
                        .font(OS.Font.ringValueLarge)
                        .contentTransition(.numericText())
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Text("免费团队 7 天滑窗额度").font(OS.Font.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                QuotaGaugeRing(used: quota.appIDsUsedInLast7Days, limit: quota.maxAppIDsPer7Days)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ArchitectureFlow: View {
    let store: RootStore
    let now: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        AdaptiveGlassContainer(spacing: OS.Space.s) {
            HStack(spacing: OS.Space.xs) {
                node(localized("Mac 主程序"), symbol: "macbook") {
                    Text(store.environment?.xcodeVersion ?? "Xcode").foregroundStyle(.secondary)
                    Text(store.snapshot.account.teamName ?? localized("Apple 开发账号")).foregroundStyle(.secondary)
                }
                connection(active: false)
                node(localized("统一自动续签服务"), symbol: "arrow.triangle.2.circlepath",
                     accentGlow: store.running.isEmpty ? nil : OS.Color.Status.renewing) {
                    Text("签名检测 · 定时续签")
                    Text("无线部署 · 失败重试").foregroundStyle(.secondary)
                    if let current = store.running.first, let stage = current.runningStage, let progress = current.progress {
                        StageProgress(stage: stage, progress: progress)
                    }
                }
                connection(active: !store.running.isEmpty)
                node(localized("Apple 设备"), symbol: "iphone.and.arrow.forward") {
                    ForEach(ManagedDevice.Platform.allCases, id: \.self) { platform in
                        let devices = store.devices.filter { $0.platform == platform }
                        let health = devices.map { store.health(at: now, device: $0) }.max() ?? .unknown
                        HStack {
                            Label(platform.title, systemImage: platform.symbol)
                            Spacer()
                            Text(platform == .watch && !devices.isEmpty ? localized("随附") : "\(devices.count)")
                                .font(OS.Font.mono)
                                .foregroundStyle(HealthPresentation(health).contrastColor)
                        }
                    }
                }
            }
        }
        .frame(minHeight: OS.Metric.heroHeight)
    }

    private func node<Content: View>(_ title: String, symbol: String, accentGlow: Color? = nil,
                                     @ViewBuilder content: () -> Content) -> some View {
        WorkbenchCard(interactive: true, accentGlow: accentGlow) {
            VStack(alignment: .leading, spacing: OS.Space.s) {
                Image(systemName: symbol)
                    .font(.system(size: OS.Metric.deviceIcon))
                    .foregroundStyle(accentGlow ?? OS.Color.accent)
                    .accessibilityHidden(true)
                Text(title).font(OS.Font.headline)
                content().font(OS.Font.callout)
            }
            .frame(maxWidth: .infinity, minHeight: OS.Metric.heroHeight - 2 * OS.Space.l, alignment: .leading)
        }
    }

    private func connection(active: Bool) -> some View {
        GeometryReader { proxy in
            let color = active ? OS.Color.Status.renewing : OS.Color.Stroke.highContrast
            Path { path in
                path.move(to: CGPoint(x: 0, y: proxy.size.height / 2))
                path.addLine(to: CGPoint(x: proxy.size.width, y: proxy.size.height / 2))
            }
            .stroke(color, style: StrokeStyle(lineWidth: OS.Space.xxs,
                                               dash: active && reduceMotion ? [] : [OS.Space.xs, OS.Radius.s]))
            if active && !reduceMotion {
                TimelineView(.animation(minimumInterval: OS.Motion.glowTick)) { context in
                    let position = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                    Circle().fill(color)
                        .frame(width: OS.Metric.platformDot, height: OS.Metric.platformDot)
                        .position(x: position * proxy.size.width, y: proxy.size.height / 2)
                }
            }
        }
        .frame(width: OS.Space.xxxl, height: OS.Space.l)
        .accessibilityHidden(true)
    }
}
