import SwiftUI

/// Wraps Apple's official macOS 26 / iOS 26 `GlassEffectContainer` so adjacent Liquid Glass
/// controls and surfaces sample a shared backdrop and morph smoothly together.
/// Falls back transparently on macOS 14–15.
struct AdaptiveGlassContainer<Content: View>: View {
    var spacing: CGFloat?
    @ViewBuilder var content: Content

    init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}

enum OmniGlassStyle {
    case regular
    case clear
    case tinted(Color)
    case hud(tint: Color? = nil)
    case card(tint: Color? = nil)
}

private struct OmniGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    let style: OmniGlassStyle
    let shape: S
    let interactive: Bool
    let legacyElevated: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            content
                .background(opaqueFallback, in: shape)
                .overlay {
                    shape.strokeBorder(
                        isHUD ? OS.Color.Text.onHUDSecondary : OS.Color.Stroke.highContrast,
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
                }
        } else if #available(macOS 26.0, iOS 26.0, *) {
            content
                .glassEffect(resolvedGlass, in: shape)
        } else {
            content
                .background { legacyBackdrop }
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: isHUD
                                ? [OS.Color.Stroke.hudEdge.opacity(1.6), OS.Color.Stroke.hudEdge]
                                : [OS.Color.Stroke.glassHighlight, OS.Color.Stroke.hairline],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: OS.Color.Stroke.standardWidth
                    )
                    .allowsHitTesting(false)
                }
                .shadow(
                    color: legacyShadowColor,
                    radius: legacyElevated ? OS.Space.m : OS.Space.s,
                    y: legacyElevated ? OS.Space.xs : OS.Space.xxs
                )
        }
    }

    private var isHUD: Bool {
        if case .hud = style { return true }
        return false
    }

    private var opaqueFallback: Color {
        isHUD ? OS.Color.Surface.opaqueHUD : Color(nsColor: .windowBackgroundColor)
    }

    private var legacyShadowColor: Color {
        if isHUD { return .black.opacity(OS.Metric.shadowOpacity) }
        return colorScheme == .light ? .black.opacity(legacyElevated ? 0.10 : 0.06) : .clear
    }

    @ViewBuilder private var legacyBackdrop: some View {
        switch style {
        case .hud(let tint):
            VisualEffectView(material: .hudWindow, state: .active)
                .overlay(tint ?? OS.Color.Surface.hudExpanded)
                .clipShape(shape)
        case .card(let tint):
            shape.fill(.regularMaterial)
                .overlay {
                    shape.fill(tint ?? (legacyElevated ? OS.Color.Surface.cardHover : OS.Color.Surface.card))
                }
        case .tinted(let color):
            shape.fill(.regularMaterial)
                .overlay { shape.fill(color) }
        case .regular, .clear:
            shape.fill(.regularMaterial)
        }
    }

    @available(macOS 26.0, iOS 26.0, *)
    private var resolvedGlass: Glass {
        let base: Glass = switch style {
        case .regular:
            .regular
        case .clear:
            .clear
        case .tinted(let color):
            .regular.tint(color)
        case .hud(let tint):
            .regular.tint(tint ?? OS.Color.Surface.hudGlassTint)
        case .card(let tint):
            .regular.tint(tint ?? OS.Color.Surface.cardGlassTint)
        }
        return interactive ? base.interactive() : base
    }
}

private struct OmniGlassButtonModifier: ViewModifier {
    let prominent: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            if prominent {
                content.buttonStyle(.glassProminent)
            } else {
                content.buttonStyle(.glass)
            }
        } else {
            if prominent {
                content.buttonStyle(.borderedProminent)
            } else {
                content.buttonStyle(.bordered)
            }
        }
    }
}

extension View {
    func omniGlass<S: InsettableShape>(
        _ style: OmniGlassStyle = .regular,
        in shape: S,
        interactive: Bool = false,
        legacyElevated: Bool = false
    ) -> some View {
        modifier(OmniGlassSurfaceModifier(
            style: style,
            shape: shape,
            interactive: interactive,
            legacyElevated: legacyElevated
        ))
    }

    @ViewBuilder
    func omniGlassID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            self.glassEffectID(id, in: namespace)
        } else {
            self
        }
    }

    @ViewBuilder
    func omniGlassUnion<ID: Hashable & Sendable>(id: ID, namespace: Namespace.ID) -> some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            self.glassEffectUnion(id: id, namespace: namespace)
        } else {
            self
        }
    }

    @ViewBuilder
    func omniGlassMatchedTransition() -> some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            self.glassEffectTransition(.matchedGeometry)
        } else {
            self
        }
    }

    func omniGlassButton(prominent: Bool = false) -> some View {
        modifier(OmniGlassButtonModifier(prominent: prominent))
    }

    @ViewBuilder
    func omniScrollEdgeEffect() -> some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }
}

/// System Settings-style colored rounded-square badge for sidebar navigation rows,
/// inspired by macOS native sidebars and CodexBar's frosted sidebar icon chips.
struct SidebarIconChip: View {
    static let side: CGFloat = 20

    let systemImage: String
    let color: Color

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: Self.side, height: Self.side)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(LinearGradient(
                        colors: [color.opacity(0.85), color],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
            )
            .accessibilityHidden(true)
    }
}
