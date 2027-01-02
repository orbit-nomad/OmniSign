import OmniSignCore
import SwiftUI

struct CountdownTimeline<Content: View>: View {
    let store: RootStore
    var expiration: Date? = nil
    var seconds = false
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        let interval = seconds || store.isDemoMode ? 1.0 : 30.0
        TimelineView(.periodic(from: .now, by: interval)) { _ in
            let now = store.now
            if interval > 1, let expiration,
               expiration.timeIntervalSince(now) < Formatting.hour {
                TimelineView(.periodic(from: .now, by: 1)) { _ in content(store.now) }
            } else {
                content(now)
            }
        }
        .id(interval)
    }
}

struct CountdownRing: View {
    let remaining: TimeInterval?
    let level: HealthLevel
    var progress: Double?
    var symbol: String?
    var label = tr("Validity", "Validità", "有效期")
    var size = OS.Metric.ring
    var lineWidth = OS.Metric.ringLine
    var hud = false
    var animate = true
    var glowEnabled = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let presentation = HealthPresentation(level)
        let ratio = min(1, max(0, progress ?? (remaining ?? 0) / Formatting.validity))
        let color = contrast == .increased ? presentation.contrastColor : presentation.color
        ZStack {
            Circle().strokeBorder(hud ? OS.Color.Surface.track : OS.Color.Surface.inset, lineWidth: lineWidth)
            if level == .renewing && progress == nil {
                spin(color)
            } else {
                arc(color, ratio: ratio)
                    .animation(reduceMotion ? nil : OS.Motion.ring, value: ratio)
            }
            if let symbol {
                Image(systemName: symbol)
                    .font(OS.Font.hudTitle)
            } else if progress == nil, let remaining, remaining <= 0 {
                Image(systemName: "exclamationmark")
                    .font(OS.Font.ringValue)
            } else {
                Text(progress.map(Formatting.percent) ?? Formatting.countdown(remaining, compact: true))
                    .font(OS.Font.ringValue)
                    .contentTransition(reduceMotion ? .identity : .numericText(countsDown: progress == nil))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, lineWidth + OS.Space.xxs)
            }
        }
        .foregroundStyle(color)
        .frame(width: size, height: size)
        .overlay {
            if hud && glowEnabled {
                BreathingGlow(level: level, active: animate) { color, opacity, blur in
                    Circle().strokeBorder(color.opacity(opacity), lineWidth: OS.Metric.edgeGlow)
                        .shadow(color: color.opacity(opacity), radius: blur)
                }
                .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(progress.map(Formatting.percent) ?? "\(presentation.label) · \(Formatting.countdown(remaining))")
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func arc(_ color: Color, ratio: Double) -> some View {
        Circle().trim(from: 0, to: ratio)
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .padding(lineWidth / 2)
    }

    private func spin(_ color: Color) -> some View {
        TimelineView(.animation(minimumInterval: OS.Motion.glowTick, paused: reduceMotion || !animate)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
            arc(color, ratio: reduceMotion ? 0.75 : 0.25)
                .rotationEffect(.degrees(reduceMotion ? 0 : phase * 360))
        }
    }
}

struct BreathingGlow<Content: View>: View {
    let level: HealthLevel
    var active = true
    @ViewBuilder let content: (Color, Double, CGFloat) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewState private var previous: HealthLevel?
    @ViewState private var changedAt = Date.distantPast

    var body: some View {
        let current = HealthPresentation(level)
        TimelineView(.animation(minimumInterval: OS.Motion.glowTick,
                                paused: !active || reduceMotion || (current.period == 0 && previous == nil))) { context in
            let elapsed = max(0, context.date.timeIntervalSince(changedAt))
            let blend = reduceMotion ? 1 : min(1, elapsed / OS.Motion.glowBlend)
            let old = HealthPresentation(previous ?? level)
            let base = old.base + (current.base - old.base) * blend
            let amplitude = old.amplitude + (current.amplitude - old.amplitude) * blend
            let period = old.period + (current.period - old.period) * blend
            let phase = period > 0 ? context.date.timeIntervalSinceReferenceDate / period : 0
            let wave = reduceMotion ? 0.5 : (1 - cos(2 * .pi * phase)) / 2
            content(current.glow, base + amplitude * wave, reduceTransparency ? 0 : current.blur)
        }
        .onChange(of: level) { old, _ in
            previous = old
            changedAt = .now
        }
        .task(id: level) {
            try? await Task.sleep(for: .seconds(OS.Motion.glowBlend))
            if !Task.isCancelled { previous = nil }
        }
        .accessibilityHidden(true)
    }
}
