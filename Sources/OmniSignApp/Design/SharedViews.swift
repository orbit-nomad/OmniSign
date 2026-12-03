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

struct WorkbenchCard<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: OS.Radius.l)
        content
            .padding(OS.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if reduceTransparency || contrast == .increased {
                    shape.fill(Color(nsColor: .windowBackgroundColor))
                } else {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(OS.Color.Surface.card)
                }
            }
            .overlay {
                shape.strokeBorder(contrast == .increased ? OS.Color.Stroke.highContrast : OS.Color.Stroke.hairline,
                                   lineWidth: contrast == .increased ? 1 : OS.Color.Stroke.standardWidth)
                    .allowsHitTesting(false)
            }
            .shadow(color: colorScheme == .light ? .black.opacity(0.06) : .clear,
                    radius: OS.Space.s, y: OS.Space.xxs)
    }
}
