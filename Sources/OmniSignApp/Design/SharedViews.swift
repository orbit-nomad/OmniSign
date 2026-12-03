import OmniSignCore
import SwiftUI

// Use SwiftUI’s property wrapper on toolchains that do not bundle its State macro.
typealias ViewState<Value> = SwiftUI.State<Value>

struct StageProgress: View {
    let stage: RenewalStage
    let progress: Double
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: OS.Space.xs) {
            HStack(spacing: OS.Space.s) {
                Text(stage.title).lineLimit(1)
                ForEach(RenewalStage.allCases, id: \.self) { step in
                    stageDot(step)
                }
                Spacer(minLength: 0)
                Text(Formatting.percent(progress)).font(OS.Font.mono)
            }
            ProgressView(value: min(1, max(0, progress)))
                .tint(OS.Color.Status.renewing)
                .controlSize(.small)
        }
        .font(compact ? OS.Font.hudCaption : OS.Font.caption)
        .animation(reduceMotion ? nil : OS.Motion.ring, value: progress)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("续签进度")
        .accessibilityValue("\(stage.title) · \(Formatting.percent(progress))")
    }

    private func stageDot(_ step: RenewalStage) -> some View {
        let stages = RenewalStage.allCases
        let current = stages.firstIndex(of: stage) ?? 0
        let index = stages.firstIndex(of: step) ?? 0
        let color = index < current ? OS.Color.Status.healthy : OS.Color.Status.renewing
        return HStack(spacing: OS.Space.xs) {
            if index != 0 {
                Capsule().fill(index <= current ? color : OS.Color.Status.neutral)
                    .frame(width: OS.Space.s, height: OS.Color.Stroke.standardWidth)
            }
            Circle()
                .fill(index <= current ? color : .clear)
                .overlay {
                    Circle().strokeBorder(index <= current ? color : OS.Color.Status.neutral)
                }
                .frame(width: OS.Metric.platformDot, height: OS.Metric.platformDot)
                .help(step.title)
        }
    }
}

struct DemoBadge: View {
    var body: some View {
        Text("DEMO").font(OS.Font.demo).tracking(OS.Font.captionTracking)
            .padding(.horizontal, OS.Space.xs)
            .padding(.vertical, OS.Space.xxs)
            .foregroundStyle(OS.Color.Status.renewingContrast)
            .background {
                RoundedRectangle(cornerRadius: OS.Radius.xs)
                    .strokeBorder(OS.Color.Status.renewing, lineWidth: OS.Color.Stroke.standardWidth)
            }
            .accessibilityLabel("演示模式")
    }
}

struct HealthLabel: View {
    let level: HealthLevel
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let style = HealthPresentation(level)
        Label(style.label, systemImage: style.symbol)
            .font(OS.Font.headline)
            .foregroundStyle(contrast == .increased ? style.contrastColor : style.color)
    }
}

struct TactileButtonStyle: ButtonStyle {
    var scale: CGFloat = OS.Motion.pressScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(reduceMotion ? nil : OS.Motion.press, value: configuration.isPressed)
    }
}

struct QuotaGaugeRing: View {
    let used: Int
    let limit: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var ratio: Double {
        Double(max(0, min(limit, used))) / Double(max(1, limit))
    }

    private var tint: Color {
        if ratio >= 0.9 { return OS.Color.Status.urgent }
        if ratio >= 0.7 { return OS.Color.Status.warning }
        return OS.Color.Status.healthy
    }

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(OS.Color.Surface.inset, style: StrokeStyle(lineWidth: OS.Metric.appRingLine, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0, to: 0.75 * ratio)
                .stroke(tint, style: StrokeStyle(lineWidth: OS.Metric.appRingLine, lineCap: .round))
                .rotationEffect(.degrees(135))
                .animation(reduceMotion ? nil : OS.Motion.ring, value: ratio)
            Text("\(used)/\(limit)")
                .font(OS.Font.mono)
                .foregroundStyle(tint)
                .contentTransition(reduceMotion ? .identity : .numericText())
        }
        .frame(width: OS.Metric.ring, height: OS.Metric.ring)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("7 天 App ID 配额")
        .accessibilityValue("\(used) / \(limit)")
    }
}

struct WorkbenchCard<Content: View>: View {
    var interactive = false
    var accentGlow: Color? = nil
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: OS.Radius.l)
        let elevated = interactive && hovered
        content
            .padding(OS.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if reduceTransparency || contrast == .increased {
                    shape.fill(Color(nsColor: .windowBackgroundColor))
                } else {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(elevated ? OS.Color.Surface.cardHover : OS.Color.Surface.card)
                }
            }
            .overlay {
                if let accentGlow {
                    shape.strokeBorder(accentGlow.opacity(0.45), lineWidth: 1)
                        .shadow(color: accentGlow.opacity(0.28), radius: OS.Space.s)
                        .allowsHitTesting(false)
                } else {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                contrast == .increased ? OS.Color.Stroke.highContrast : OS.Color.Stroke.glassHighlight,
                                contrast == .increased ? OS.Color.Stroke.highContrast : OS.Color.Stroke.hairline,
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: contrast == .increased ? 1 : OS.Color.Stroke.standardWidth
                    )
                    .allowsHitTesting(false)
                }
            }
            .shadow(color: colorScheme == .light ? .black.opacity(elevated ? 0.10 : 0.06) : .clear,
                    radius: elevated ? OS.Space.m : OS.Space.s,
                    y: elevated ? OS.Space.xs : OS.Space.xxs)
            .animation(reduceMotion ? nil : OS.Motion.hoverFade, value: hovered)
            .onHover { inside in
                if interactive { hovered = inside }
            }
    }
}
