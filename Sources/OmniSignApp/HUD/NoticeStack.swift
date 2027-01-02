import AppKit
import OmniSignCore
import SwiftUI

struct NoticeStack: View {
    let store: RootStore
    let notices: [Notice]
    let width: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        AdaptiveGlassContainer(spacing: OS.Space.xs) {
            VStack(spacing: OS.Space.xs) {
                ForEach(Array(notices.prefix(OS.Metric.maxToasts).enumerated()), id: \.element.id) { index, notice in
                    NoticeCard(store: store, notice: notice)
                        .scaleEffect(index == 0 || reduceMotion ? 1 : 0.96, anchor: .top)
                        .opacity(index == 0 ? 1 : 0.7)
                        .transition(.asymmetric(
                            insertion: reduceMotion
                                ? .opacity.animation(OS.Motion.resolve(OS.Motion.toastIn, reduceMotion: true))
                                : .opacity.combined(with: .scale(scale: 0.96, anchor: .top)).combined(with: .offset(y: -6))
                                    .animation(OS.Motion.toastIn),
                            removal: reduceMotion
                                ? .opacity.animation(OS.Motion.toastOut)
                                : .opacity.combined(with: .scale(scale: 0.96, anchor: .top)).combined(with: .offset(y: -8))
                                    .animation(OS.Motion.toastOut)))
                }
                if notices.count > OS.Metric.maxToasts {
                    Button(tr("\(notices.count - OS.Metric.maxToasts) more alerts",
                              "Altri avvisi · \(notices.count - OS.Metric.maxToasts)",
                              "另有 \(notices.count - OS.Metric.maxToasts) 条提醒")) { store.openWorkbench(.overview) }
                        .omniGlassButton()
                        .hudHitArea()
                        .font(OS.Font.hudCaption)
                }
            }
        }
        .frame(width: width)
        .animation(OS.Motion.resolve(OS.Motion.toastIn, reduceMotion: reduceMotion), value: notices.map(\.id))
    }
}

struct NoticeCard: View {
    let store: RootStore
    let notice: Notice
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var dragOffset: CGFloat = 0

    var body: some View {
        let style = presentation
        let shape = RoundedRectangle(cornerRadius: OS.Radius.l, style: .continuous)
        HStack(spacing: OS.Space.s) {
            Capsule()
                .fill(style.color)
                .frame(width: OS.Metric.toastStripe)
                .padding(.vertical, OS.Space.xs)
            VStack(alignment: .leading, spacing: OS.Space.xs) {
                HStack(alignment: .top, spacing: OS.Space.s) {
                    Image(systemName: style.symbol).foregroundStyle(style.color)
                        .font(.system(size: OS.Metric.icon))
                    VStack(alignment: .leading, spacing: OS.Space.xxs) {
                        Text(notice.title).font(OS.Font.hudTitle).lineLimit(1)
                        if let body = notice.body {
                            Text(body).font(OS.Font.hudBody)
                                .foregroundStyle(OS.Color.Text.onHUDSecondary)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                    Button(tr("Close", "Chiudi", "关闭"), systemImage: "xmark") { store.dismiss(notice) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help(tr("Dismiss alert", "Chiudi avviso", "关闭提醒"))
                }
                let actions = Array(notice.actions.filter { $0 != .dismiss }.prefix(2))
                if !actions.isEmpty {
                    AdaptiveGlassContainer(spacing: OS.Space.xs) {
                        HStack {
                            Spacer()
                            ForEach(actions, id: \.self) { action in
                                Button(action.title) { store.perform(action, from: notice) }
                                    .omniGlassButton()
                                    .disabled(store.isDemoMode && action.requiresLive)
                                    .help(store.isDemoMode && action.requiresLive ? tr("Unavailable in demo", "Non disponibile in demo", "演示模式不可用") : action.title)
                            }
                        }
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(OS.Space.m)
        .frame(minHeight: OS.Metric.toastHeight, alignment: .leading)
        .foregroundStyle(OS.Color.Text.onHUD)
        .omniGlass(.hud(tint: style.color.opacity(0.16)), in: shape, interactive: true)
        .hudHitArea()
        .offset(y: dragOffset)
        .opacity(dragOffset < 0 ? max(0.35, 1 + dragOffset / 90) : 1)
        .gesture(
            DragGesture(minimumDistance: OS.Space.s)
                .onChanged { value in
                    let dy = value.translation.height
                    if dy < 0 {
                        dragOffset = dy
                    } else {
                        let d: CGFloat = 48
                        dragOffset = (dy * d * OS.Motion.resistance) / (d + OS.Motion.resistance * abs(dy))
                    }
                }
                .onEnded { value in
                    if value.predictedEndTranslation.height < -OS.Space.section || value.translation.height < -OS.Space.xxl {
                        store.dismiss(notice)
                    } else {
                        withAnimation(OS.Motion.resolve(OS.Motion.interactive, reduceMotion: reduceMotion)) {
                            dragOffset = 0
                        }
                    }
                }
        )
        .task(id: notice.id) {
            if notice.kind == .error || notice.kind == .action {
                NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                     userInfo: [.announcement: notice.title,
                                                .priority: NSAccessibilityPriorityLevel.high.rawValue])
            }
            let duration: Duration
            switch notice.kind {
            case .info, .success: duration = .seconds(4)
            case .warning: duration = .seconds(8)
            case .error, .action: return
            }
            do { try await Task.sleep(for: duration) } catch { return }
            store.dismiss(notice)
        }
    }

    private var presentation: HealthPresentation {
        switch notice.kind {
        case .info: HealthPresentation(.unknown)
        case .success: HealthPresentation(.healthy)
        case .warning: HealthPresentation(.warning)
        case .error: HealthPresentation(.failed)
        case .action: HealthPresentation(.urgent)
        }
    }
}

extension Notice.Action {
    var title: String {
        switch self {
        case .renewAll: tr("Renew all", "Rinnova tutte", "全部续签")
        case .renewApp: tr("Renew now", "Rinnova ora", "立即续签")
        case .openWorkbench: tr("Details", "Dettagli", "详情")
        case .openXcode: tr("Open Xcode", "Apri Xcode", "打开 Xcode")
        case .openDeveloperSettings: tr("Instructions", "Istruzioni", "查看步骤")
        case .retryJob: tr("Retry", "Riprova", "重试")
        case .dismiss: tr("Close", "Chiudi", "关闭")
        }
    }

    var requiresLive: Bool { self == .openXcode || self == .openDeveloperSettings }
}
