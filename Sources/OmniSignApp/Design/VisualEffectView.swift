import AppKit
import SwiftUI

struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        let effect = NSVisualEffectView()
        effect.autoresizingMask = [.width, .height]
        effect.state = .active
        container.addSubview(effect)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        guard let effect = container.subviews.first as? NSVisualEffectView else { return }
        effect.frame = container.bounds
        effect.material = material
        effect.blendingMode = material == .underWindowBackground ? .withinWindow : .behindWindow
        effect.isHidden = reduceTransparency || contrast == .increased

        let fallback: NSColor
        switch material {
        case .hudWindow, .popover:
            fallback = NSColor(srgbRed: 28 / 255, green: 28 / 255, blue: 30 / 255, alpha: 1)
        case .sidebar: fallback = .controlBackgroundColor
        default: fallback = .windowBackgroundColor
        }
        container.effectiveAppearance.performAsCurrentDrawingAppearance {
            container.layer?.backgroundColor = effect.isHidden ? fallback.cgColor : NSColor.clear.cgColor
        }
    }
}
