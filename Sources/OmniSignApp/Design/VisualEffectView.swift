import AppKit
import SwiftUI

/// AppKit frosted-glass backing used on macOS 14–15 fallbacks and specialized window surfaces,
/// matching CodexBar's native `NSVisualEffectView` material blending discipline.
struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode? = nil
    var state: NSVisualEffectView.State = .followsWindowActiveState

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        let effect = NSVisualEffectView()
        effect.autoresizingMask = [.width, .height]
        container.addSubview(effect)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        guard let effect = container.subviews.first as? NSVisualEffectView else { return }
        effect.frame = container.bounds
        effect.material = material
        effect.state = state
        effect.blendingMode = blendingMode ?? defaultBlendingMode(for: material)
        effect.isHidden = reduceTransparency || contrast == .increased

        let fallback: NSColor = switch material {
        case .hudWindow, .popover:
            NSColor(srgbRed: 28 / 255, green: 28 / 255, blue: 30 / 255, alpha: 1)
        case .sidebar:
            .controlBackgroundColor
        default:
            .windowBackgroundColor
        }
        container.effectiveAppearance.performAsCurrentDrawingAppearance {
            container.layer?.backgroundColor = effect.isHidden ? fallback.cgColor : NSColor.clear.cgColor
        }
    }

    private func defaultBlendingMode(for material: NSVisualEffectView.Material) -> NSVisualEffectView.BlendingMode {
        switch material {
        case .underWindowBackground, .headerView:
            .withinWindow
        default:
            .behindWindow
        }
    }
}
