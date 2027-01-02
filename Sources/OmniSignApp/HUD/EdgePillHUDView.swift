import OmniSignCore
import SwiftUI

struct EdgePillHUDView: View {
    let store: RootStore
    let controller: HUDPanelController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var edgeGlass
    @ViewState private var selected: UUID?
    @ViewState private var hovering: UUID?
    @ViewState private var hoverTask: Task<Void, Never>?
    @ViewState private var dragging = false

    var body: some View {
        CountdownTimeline(store: store, expiration: store.shortest(in: store.placements)?.expiration, seconds: !store.notices.isEmpty) { now in
            let pillView = pill(now: now)
            AdaptiveGlassContainer(spacing: OS.Space.s) {
                switch controller.displayedEdge {
                case .left:
                    HStack(spacing: OS.Space.s) { pillView; accessory(now: now) }
                case .right:
                    HStack(spacing: OS.Space.s) { accessory(now: now); pillView }
                case .top:
                    VStack(spacing: OS.Space.s) { pillView; accessory(now: now) }
                }
            }
        }
        .onChange(of: store.isDemoMode) { selected = nil; hovering = nil }
        .onChange(of: selected) { controller.edgeDetailsOpen = selected != nil }
        .onChange(of: controller.dismissal) { selected = nil }
        .onDisappear {
            hoverTask?.cancel()
            controller.edgeDetailsOpen = false
        }
    }

    private func pill(now: Date) -> some View {
        let top = controller.displayedEdge == .top
        let layout = top ? AnyLayout(HStackLayout(spacing: OS.Space.s)) : AnyLayout(VStackLayout(spacing: OS.Space.s))
        let devices = Array(store.devices.prefix(OS.Metric.maxGlyphs))
        let shape = Capsule()
        return layout {
            if devices.isEmpty {
                Button { store.openWorkbench() } label: {
                    Image(systemName: "iphone.and.arrow.forward")
                        .frame(width: OS.Metric.edgeRing, height: OS.Metric.edgeRing)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Open OmniSign", "Apri OmniSign", "打开 OmniSign"))
            } else {
                ForEach(devices) { device in deviceRing(device, now: now) }
            }
        }
        .padding(top ? .horizontal : .vertical, OS.Space.m)
        .frame(width: top ? controller.pillLength : OS.Metric.edgeThickness,
               height: top ? OS.Metric.edgeThickness : controller.pillLength)
        .foregroundStyle(OS.Color.Text.onHUD)
        .omniGlass(.hud(tint: OS.Color.Surface.hudGlassTint), in: shape, interactive: true)
        .omniGlassID("edge-pill", in: edgeGlass)
        .overlay {
            if store.breathingGlowEnabled {
                BreathingGlow(level: store.health(at: now), active: controller.visible) { color, opacity, blur in
                    shape.strokeBorder(color.opacity(opacity), lineWidth: OS.Metric.edgeGlow)
                        .shadow(color: color.opacity(opacity), radius: blur)
                }
                .allowsHitTesting(false)
            }
        }
        .overlay(alignment: top ? .trailing : .bottom) {
            if store.isDemoMode {
                DemoBadge().padding(OS.Space.xxs)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(shape)
        .hudHitArea()
        .simultaneousGesture(TapGesture(count: 2).onEnded { store.openWorkbench() })
        .simultaneousGesture(
            DragGesture(minimumDistance: OS.Metric.dragThreshold, coordinateSpace: .global)
                .onChanged { value in
                    dragging = true
                    selected = nil
                    hovering = nil
                    hoverTask?.cancel()
                    controller.drag(translation: value.translation)
                }
                .onEnded { _ in
                    controller.endDrag(reduceMotion: reduceMotion)
                    dragging = false
                })
        .contextMenu {
            Button(tr("Renew all", "Rinnova tutte", "全部续签")) { store.renewAll() }.disabled(!store.canRenew)
            Button(tr("Use notch", "Usa la tacca", "使用刘海模式")) { store.hudMode = .notch }
            Button(tr("Off", "Disattivato", "隐藏 HUD")) { store.hudMode = .hidden }
            Button(tr("Settings…", "Impostazioni…", "设置…")) { store.openWorkbench(.settings) }
        }
    }

    private func deviceRing(_ device: ManagedDevice, now: Date) -> some View {
        let entries = store.placements(for: device)
        let level = store.health(at: now, device: device)
        return Button {
            guard !dragging else { return }
            hovering = nil
            withAnimation(OS.Motion.resolve(OS.Motion.hudExpand, reduceMotion: reduceMotion)) {
                selected = selected == device.id ? nil : device.id
            }
        } label: {
            CountdownRing(remaining: store.shortest(in: entries)?.remaining(at: now), level: level,
                          progress: level == .renewing ? entries.compactMap { $0.job?.progress }.first : nil,
                          symbol: device.platform.symbol, label: device.name, size: OS.Metric.edgeRing,
                          lineWidth: OS.Metric.edgeRingLine, hud: true, animate: controller.visible, glowEnabled: store.breathingGlowEnabled)
        }
        .buttonStyle(TactileButtonStyle(scale: 0.94))
        .accessibilityLabel(device.name)
        .onHover { inside in
            hoverTask?.cancel()
            if inside, !dragging {
                // Skip delay on subsequent hovers while a device tooltip is already visible.
                if hovering != nil {
                    hovering = device.id
                } else {
                    hoverTask = Task {
                        do { try await Task.sleep(for: OS.Motion.edgeHover) } catch { return }
                        hovering = device.id
                    }
                }
            } else if hovering == device.id {
                hoverTask = Task {
                    do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                    if hovering == device.id { hovering = nil }
                }
            }
        }
    }

    @ViewBuilder private func accessory(now: Date) -> some View {
        if !dragging {
            VStack(alignment: controller.displayedEdge == .right ? .trailing : .leading, spacing: OS.Space.xs) {
                if let device = store.devices.first(where: { $0.id == selected }) {
                    details(device, now: now)
                } else if let device = store.devices.first(where: { $0.id == hovering }) {
                    let entries = store.placements(for: device)
                    Text(tr("\(device.marketingName) · \(Formatting.countdown(store.shortest(in: entries)?.remaining(at: now))) · \(entries.count) apps",
                            "\(device.marketingName) · \(Formatting.countdown(store.shortest(in: entries)?.remaining(at: now))) · \(entries.count) app",
                            "\(device.marketingName) · \(Formatting.countdown(store.shortest(in: entries)?.remaining(at: now))) · \(entries.count) 个 App"))
                        .font(OS.Font.hudCaption).monospacedDigit().lineLimit(1)
                        .padding(.horizontal, OS.Space.m)
                        .padding(.vertical, OS.Space.s)
                        .foregroundStyle(OS.Color.Text.onHUD)
                        .omniGlass(.hud(tint: OS.Color.Surface.hudExpandedGlassTint), in: Capsule())
                        .omniGlassID("edge-accessory", in: edgeGlass)
                        .omniGlassMatchedTransition()
                        .allowsHitTesting(false)
                }
                if !store.notices.isEmpty {
                    NoticeStack(store: store, notices: store.notices, width: OS.Metric.edgeToast)
                }
            }
        }
    }

    private func details(_ device: ManagedDevice, now: Date) -> some View {
        let entries = store.placements(for: device)
        let cardShape = RoundedRectangle(cornerRadius: OS.Radius.l, style: .continuous)
        return VStack(alignment: .leading, spacing: OS.Space.s) {
            HStack {
                Label(device.name, systemImage: device.platform.symbol).font(OS.Font.hudTitle)
                Spacer()
                Button(tr("Close", "Chiudi", "关闭"), systemImage: "xmark") { selected = nil }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
            if device.platform == .watch { Text(tr("Managed with iPhone", "Gestito con iPhone", "随 iPhone 伴随部署")).font(OS.Font.hudCaption) }
            if entries.isEmpty { Text(tr("No apps", "Nessuna app", "暂无 App")).font(OS.Font.hudBody) }
            ScrollView {
                ForEach(entries) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: OS.Space.xxs) {
                            Text(entry.app.displayName).font(OS.Font.hudTitle)
                            Text(Formatting.countdown(entry.remaining(at: now))).font(OS.Font.mono)
                            HealthLabel(level: entry.health(at: now, policy: store.snapshot.policy))
                        }
                        Spacer()
                        if device.platform != .watch {
                            Button(tr("Renew", "Rinnova", "续签")) { store.renew(appID: entry.app.id, deviceID: device.id) }
                                .omniGlassButton()
                                .controlSize(.small)
                                .disabled(!store.canRenew || entry.job?.isActive == true)
                        }
                    }
                }
            }
            .frame(maxHeight: OS.Metric.toastMaxHeight)
            Button(tr("Open OmniSign", "Apri OmniSign", "打开 OmniSign")) { store.openWorkbench(.devices, device: device.id) }
                .omniGlassButton()
                .controlSize(.small)
        }
        .padding(OS.Space.m)
        .frame(width: OS.Metric.edgeDetail)
        .foregroundStyle(OS.Color.Text.onHUD)
        .omniGlass(.hud(tint: OS.Color.Surface.hudExpandedGlassTint), in: cardShape)
        .omniGlassID("edge-accessory", in: edgeGlass)
        .omniGlassMatchedTransition()
        .hudHitArea()
    }
}
