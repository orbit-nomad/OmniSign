import AppKit
import OmniSignCore
import SwiftUI

struct NotchHUDView: View {
    let store: RootStore
    let controller: HUDPanelController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Namespace private var hudGlass
    @ViewState private var expanded = false
    @ViewState private var peek = false
    @ViewState private var hoverTask: Task<Void, Never>?
    @ViewState private var autoTask: Task<Void, Never>?
    @ViewState private var automaticKeys: Set<String> = []

    private var notch: NotchGeometry { controller.notch }
    private var restingHeight: CGFloat { notch.physical ? notch.height : OS.Metric.islandHeight }
    private var restingWidth: CGFloat { notch.physical ? notch.width + 2 * OS.Metric.notchEar : OS.Metric.islandWidth }
    private var animation: Animation { OS.Motion.resolve(OS.Motion.hudExpand, reduceMotion: reduceMotion) }

    var body: some View {
        CountdownTimeline(store: store, expiration: store.shortest(in: store.placements)?.expiration, seconds: !store.notices.isEmpty) { now in
            let notices = store.notices
            AdaptiveGlassContainer(spacing: OS.Space.s) {
                VStack(spacing: OS.Space.xs) {
                    shell(now: now)
                    if !notices.isEmpty {
                        NoticeStack(store: store, notices: notices, width: OS.Metric.hudWidth)
                    }
                }
            }
            .onChange(of: notices.first?.id) { _, _ in considerAutomaticExpansion(notices) }
            .onAppear { considerAutomaticExpansion(notices) }
        }
        .onChange(of: controller.pointerInNotch) { _, inside in scheduleHover(inside) }
        .onChange(of: controller.dismissal) { close() }
        .onChange(of: store.isDemoMode) { automaticKeys = [] }
        .onDisappear {
            hoverTask?.cancel()
            autoTask?.cancel()
            controller.notchExpanded = false
        }
    }

    private func shell(now: Date) -> some View {
        let level = store.health(at: now)
        let shape = HUDOutline(physical: notch.physical,
                               radius: expanded ? OS.Radius.xl : (notch.physical ? OS.Radius.notchBottom : OS.Radius.pill(height: restingHeight)))
        let width = expanded ? max(OS.Metric.hudWidth, restingWidth) : restingWidth + (peek ? OS.Metric.peekWidth : 0)
        let height = expanded
            ? (notch.physical ? restingHeight + OS.Metric.notchContent : OS.Metric.fallbackContent)
            : restingHeight + (peek ? (notch.physical ? OS.Metric.peekHeight : OS.Space.xxs) : 0)
        let core = ZStack(alignment: .top) {
            if expanded {
                VStack(spacing: 0) {
                    if notch.physical { Color.clear.frame(height: restingHeight) }
                    expandedContent(now: now)
                }
                .transition(.opacity.animation(OS.Motion.resolve(OS.Motion.content, reduceMotion: reduceMotion)
                    .delay(reduceMotion ? 0 : 0.06)))
            } else {
                Button {
                    hoverTask?.cancel()
                    setExpanded(true)
                } label: {
                    restingContent(now: now)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("OmniSign · \(store.devices.count) devices",
                                       "OmniSign · \(store.devices.count) dispositivi",
                                       "OmniSign · \(store.devices.count) 台设备"))
                .accessibilityValue("\(HealthPresentation(level).label) · \(Formatting.countdown(store.shortest(in: store.placements)?.remaining(at: now)))")
                .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .frame(width: width, height: height)

        return shellSurface(core, shape: shape)
            .overlay(alignment: .bottom) {
                if store.breathingGlowEnabled {
                    BreathingGlow(level: level, active: controller.visible) { color, opacity, blur in
                        Capsule()
                            .fill(color.opacity(opacity))
                            .frame(width: width - 2 * OS.Space.xxl, height: OS.Space.xxs)
                            .shadow(color: color.opacity(opacity), radius: blur, y: OS.Space.xs)
                    }
                    .allowsHitTesting(false)
                }
            }
            .foregroundStyle(OS.Color.Text.onHUD)
            .hudHitArea()
    }

    @ViewBuilder
    private func shellSurface<Content: View>(_ content: Content, shape: HUDOutline) -> some View {
        let useOpaque = reduceTransparency || contrast == .increased
        let mergePhysicalNotch = notch.physical && !expanded
        if useOpaque || mergePhysicalNotch {
            content
                .background(useOpaque ? OS.Color.Surface.opaqueHUD : OS.Color.Surface.hud, in: shape)
                .clipShape(shape)
                .overlay {
                    shape.strokeBorderIfPossible(contrast == .increased ? OS.Color.Text.onHUDSecondary : OS.Color.Stroke.hudEdge)
                        .allowsHitTesting(false)
                }
                .omniGlassID("notch-shell", in: hudGlass)
        } else if #available(macOS 26.0, iOS 26.0, *) {
            let tint = expanded ? OS.Color.Surface.hudExpandedGlassTint : OS.Color.Surface.hudGlassTint
            let glass = expanded ? Glass.regular.tint(tint) : Glass.regular.tint(tint).interactive()
            content
                .glassEffect(glass, in: shape)
                .glassEffectID("notch-shell", in: hudGlass)
                .glassEffectTransition(.matchedGeometry)
        } else {
            content
                .background {
                    if expanded {
                        VisualEffectView(material: .hudWindow, state: .active)
                            .overlay(OS.Color.Surface.hudExpanded)
                    } else {
                        VisualEffectView(material: .hudWindow, state: .active)
                            .overlay(OS.Color.Surface.hud)
                    }
                }
                .clipShape(shape)
                .overlay {
                    shape.strokeBorderIfPossible(OS.Color.Stroke.hudEdge)
                        .allowsHitTesting(false)
                }
        }
    }

    private func restingContent(now: Date) -> some View {
        let level = store.health(at: now)
        let presentation = HealthPresentation(level)
        let shortest = store.shortest(in: store.placements)?.remaining(at: now)
        return HStack(spacing: OS.Space.xs) {
            Image(systemName: presentation.symbol)
                .foregroundStyle(presentation.color)
                .font(OS.Font.hudCaption)
            Text(level == .renewing && shortest == nil
                 ? Formatting.percent(store.running.first?.progress ?? 0)
                 : Formatting.countdown(shortest, compact: true))
                .font(OS.Font.hudCountdown)
                .contentTransition(reduceMotion ? .identity : .numericText(countsDown: level != .renewing))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Spacer(minLength: notch.physical ? notch.width : 0)
            if store.isDemoMode {
                DemoBadge()
            } else {
                ForEach(store.devices.prefix(OS.Metric.maxGlyphs)) { device in
                    Image(systemName: device.platform.symbol)
                        .foregroundStyle(HealthPresentation(store.health(at: now, device: device)).color)
                        .accessibilityHidden(true)
                }
                if store.devices.count > OS.Metric.maxGlyphs {
                    Text("+\(store.devices.count - OS.Metric.maxGlyphs)").font(OS.Font.mono)
                }
            }
        }
        .padding(.horizontal, notch.physical ? OS.Space.xs : OS.Space.m)
    }

    private func expandedContent(now: Date) -> some View {
        let shortest = store.shortest(in: store.placements)
        let level = shortest?.health(at: now, policy: store.snapshot.policy) ?? store.health(at: now)
        let secondary = contrast == .increased ? OS.Color.Text.onHUDContrast : OS.Color.Text.onHUDSecondary
        return VStack(alignment: .leading, spacing: OS.Space.s) {
            HStack(spacing: OS.Space.m) {
                CountdownRing(remaining: shortest?.remaining(at: now), level: level,
                              progress: shortest == nil ? store.running.first?.progress : nil,
                              label: shortest?.app.displayName ?? tr("Validity", "Validità", "有效期"), hud: true, animate: controller.visible, glowEnabled: store.breathingGlowEnabled)
                VStack(alignment: .leading, spacing: OS.Space.xxs) {
                    Text(shortest.map { tr("Next expiry  \(Formatting.countdown($0.remaining(at: now)))",
                                           "Scadenza  \(Formatting.countdown($0.remaining(at: now)))",
                                           "最短剩余  \(Formatting.countdown($0.remaining(at: now)))") }
                         ?? HealthPresentation(level).label)
                        .font(OS.Font.hudTitle).monospacedDigit()
                        .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                        .lineLimit(1)
                    if let shortest {
                        Text([shortest.app.displayName, shortest.device?.name].compactMap { $0 }.joined(separator: " · "))
                            .lineLimit(1)
                    }
                    Text(tr("Check \(Formatting.clock(store.snapshot.nextEvaluationAt)) · \(Int(store.snapshot.policy.renewalThreshold / Formatting.hour))h",
                            "Verifica \(Formatting.clock(store.snapshot.nextEvaluationAt)) · \(Int(store.snapshot.policy.renewalThreshold / Formatting.hour))h",
                            "下次检查 \(Formatting.clock(store.snapshot.nextEvaluationAt)) · \(Int(store.snapshot.policy.renewalThreshold / Formatting.hour)) 小时"))
                        .font(OS.Font.hudCaption).monospacedDigit()
                }
                .font(OS.Font.hudBody)
                .foregroundStyle(secondary)
                Spacer(minLength: 0)
                if store.isDemoMode { DemoBadge() }
            }

            if !store.devices.isEmpty {
                AdaptiveGlassContainer(spacing: OS.Space.s) {
                    HStack(spacing: OS.Space.s) {
                        ForEach(store.devices.prefix(OS.Metric.maxGlyphs)) { device in
                            chip(device, now: now)
                        }
                    }
                }
            }
            if let job = store.running.first, let stage = job.runningStage {
                HStack(spacing: OS.Space.s) {
                    Text(store.running.count == 1 ? store.appName(job.appID) : tr("Renewing \(store.running.count) apps", "Rinnovo di \(store.running.count) app", "正在续签 \(store.running.count) 个 App"))
                        .font(OS.Font.hudCaption).lineLimit(1)
                    StageProgress(stage: stage,
                                  progress: store.running.compactMap(\.progress).reduce(0, +) / Double(store.running.count),
                                  compact: true)
                }
            } else if let urgent = store.placements.filter({
                $0.health(at: now, policy: store.snapshot.policy) >= .urgent && $0.id != shortest?.id
            }).min(by: { ($0.expiration ?? .distantFuture) < ($1.expiration ?? .distantFuture) }) {
                Label("\(urgent.app.displayName) · \(Formatting.countdown(urgent.remaining(at: now)))",
                      systemImage: HealthPresentation(urgent.health(at: now, policy: store.snapshot.policy)).symbol)
                    .font(OS.Font.hudCaption)
                    .foregroundStyle(OS.Color.Status.urgent)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            AdaptiveGlassContainer(spacing: OS.Space.s) {
                HStack {
                    Button(store.running.isEmpty ? tr("Renew now", "Rinnova ora", "立即续签") : tr("Renewing…", "Rinnovo…", "正在续签…"), systemImage: "arrow.clockwise") { store.renewAll() }
                        .omniGlassButton(prominent: true)
                        .disabled(!store.canRenew || !store.running.isEmpty || store.snapshot.apps.isEmpty)
                    Spacer()
                    Button(tr("Open OmniSign", "Apri OmniSign", "打开 OmniSign")) { store.openWorkbench() }
                        .omniGlassButton()
                        .keyboardShortcut("o", modifiers: .command)
                }
            }
            .controlSize(.small)
            .layoutPriority(1)
        }
        .padding(.horizontal, OS.Space.l)
        .padding(.top, OS.Space.m)
        .padding(.bottom, OS.Space.l)
    }

    private func chip(_ device: ManagedDevice, now: Date) -> some View {
        let placements = store.placements(for: device)
        let duration = store.shortest(in: placements)?.remaining(at: now)
        let account = store.account(at: now)
        let count = account.activeAppsPerDevice[device.id] ?? placements.count
        return HUDDeviceChip(
            device: device,
            subtitle: device.platform == .watch ? tr("Via iPhone", "Con iPhone", "通过 iPhone")
                : "\(device.lastSeenAt == nil ? "Offline" : Formatting.countdown(duration, compact: true)) · \(count)/\(account.maxActiveAppsPerDevice)",
            statusColor: HealthPresentation(store.health(at: now, device: device)).color
        ) {
            store.openWorkbench(.devices, device: device.id)
        }
    }

    private func scheduleHover(_ inside: Bool) {
        hoverTask?.cancel()
        if inside {
            autoTask?.cancel()
            if !expanded {
                withAnimation(animation) { peek = true }
                hoverTask = Task {
                    do { try await Task.sleep(for: .milliseconds(store.hoverDelayMilliseconds)) } catch { return }
                    setExpanded(true)
                }
            }
        } else {
            hoverTask = Task {
                do { try await Task.sleep(for: OS.Motion.hoverOut) } catch { return }
                setExpanded(false)
            }
        }
    }

    private func considerAutomaticExpansion(_ notices: [Notice]) {
        guard !controller.pointerInNotch, !expanded,
              let notice = notices.first(where: { [.error, .action].contains($0.kind) && !automaticKeys.contains($0.dedupeKey) }) else { return }
        automaticKeys.insert(notice.dedupeKey)
        setExpanded(true)
        autoTask = Task {
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            if !controller.pointerInNotch { setExpanded(false) }
        }
    }

    private func close() {
        hoverTask?.cancel()
        autoTask?.cancel()
        setExpanded(false)
    }

    private func setExpanded(_ value: Bool) {
        withAnimation(animation) {
            expanded = value
            peek = false
        }
        controller.notchExpanded = value
    }
}

private struct HUDOutline: Shape {
    let physical: Bool
    var radius: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        if !physical { return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect) }
        let shoulder = OS.Metric.notchShoulder
        let body = CGRect(x: rect.minX + shoulder, y: rect.minY,
                          width: rect.width - 2 * shoulder, height: rect.height)
        var path = UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous).path(in: body)
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: body.minX, y: rect.minY + shoulder),
                          control: CGPoint(x: body.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: body.minX, y: rect.minY))
        path.closeSubpath()
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: body.maxX, y: rect.minY + shoulder),
                          control: CGPoint(x: body.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: body.maxX, y: rect.minY))
        path.closeSubpath()
        return path
    }

    func strokeBorderIfPossible(_ color: Color) -> some View {
        stroke(color, lineWidth: OS.Color.Stroke.standardWidth)
    }
}

private struct HUDDeviceChip: View {
    let device: ManagedDevice
    let subtitle: String
    let statusColor: Color
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovered = false

    var body: some View {
        let radius = OS.Radius.concentric(outer: OS.Radius.xl, padding: OS.Space.m)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: OS.Space.xxs) {
                HStack(spacing: OS.Space.xs) {
                    Circle().fill(device.platform.accent)
                        .frame(width: OS.Metric.platformDot, height: OS.Metric.platformDot)
                    Text(device.platform.title).lineLimit(1)
                }
                Text(subtitle)
                    .foregroundStyle(statusColor)
                    .lineLimit(1)
            }
            .font(OS.Font.hudCaption).monospacedDigit()
            .padding(.horizontal, OS.Space.s)
            .frame(maxWidth: .infinity, minHeight: OS.Metric.chipHeight, alignment: .leading)
            .omniGlass(.hud(tint: hovered ? OS.Color.Surface.chipHover : OS.Color.Surface.chip),
                       in: shape, interactive: true)
            .contentShape(shape)
        }
        .buttonStyle(TactileButtonStyle())
        .animation(reduceMotion ? nil : OS.Motion.hoverFade, value: hovered)
        .onHover { hovered = $0 }
        .help(device.name)
    }
}
