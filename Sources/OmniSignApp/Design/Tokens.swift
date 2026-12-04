import AppKit
import SwiftUI

enum OS {
    enum Color {
        private static func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                    green: CGFloat((hex >> 8) & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: alpha)
        }

        private static func adaptive(_ light: UInt32, _ dark: UInt32,
                                     lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> SwiftUI.Color {
            SwiftUI.Color(nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? rgb(dark, alpha: darkAlpha) : rgb(light, alpha: lightAlpha)
            })
        }

        enum Status {
            static let healthy = adaptive(0x12A150, 0x30D158)
            static let warning = adaptive(0xC77700, 0xFFB340)
            static let urgent = adaptive(0xE5484D, 0xFF6961)
            static let renewing = adaptive(0x0A8FB8, 0x5AD8FF)
            static let neutral = adaptive(0x8E8E93, 0x98989D)
            static let healthyContrast = adaptive(0x0B7A3B, 0x30D158)
            static let warningContrast = adaptive(0x9A5B00, 0xFFB340)
            static let urgentContrast = adaptive(0xC4262E, 0xFF6961)
            static let renewingContrast = adaptive(0x076A8A, 0x5AD8FF)
        }

        enum Glow {
            static let healthy = Status.healthy.opacity(0.45)
            static let warning = Status.warning.opacity(0.55)
            static let urgent = Status.urgent.opacity(0.65)
            static let renewing = Status.renewing.opacity(0.60)
        }

        enum Surface {
            static let hud = SwiftUI.Color.black.opacity(0.88)
            static let hudExpanded = SwiftUI.Color.black.opacity(0.55)
            static let hudGlassTint = SwiftUI.Color.black.opacity(0.32)
            static let hudExpandedGlassTint = SwiftUI.Color.black.opacity(0.42)
            static let opaqueHUD = SwiftUI.Color(nsColor: rgb(0x1C1C1E))
            static let card = adaptive(0xFFFFFF, 0xFFFFFF, lightAlpha: 0.72, darkAlpha: 0.06)
            static let cardHover = adaptive(0xFFFFFF, 0xFFFFFF, lightAlpha: 0.90, darkAlpha: 0.10)
            static let cardGlassTint = adaptive(0xFFFFFF, 0xFFFFFF, lightAlpha: 0.24, darkAlpha: 0.04)
            static let cardHoverGlassTint = adaptive(0xFFFFFF, 0xFFFFFF, lightAlpha: 0.38, darkAlpha: 0.09)
            static let inset = adaptive(0x000000, 0xFFFFFF, lightAlpha: 0.04, darkAlpha: 0.04)
            static let chip = SwiftUI.Color.white.opacity(0.08)
            static let chipHover = SwiftUI.Color.white.opacity(0.15)
            static let track = SwiftUI.Color.white.opacity(0.12)
            static let pillTrack = SwiftUI.Color.white.opacity(0.15)
        }

        enum Stroke {
            static let hairline = adaptive(0x000000, 0xFFFFFF, lightAlpha: 0.08, darkAlpha: 0.10)
            static let highContrast = adaptive(0x000000, 0xFFFFFF, lightAlpha: 0.20, darkAlpha: 0.25)
            static let hudEdge = SwiftUI.Color.white.opacity(0.10)
            static let glassHighlight = adaptive(0xFFFFFF, 0xFFFFFF, lightAlpha: 0.55, darkAlpha: 0.16)
            static let standardWidth: CGFloat = 0.5
        }

        enum Text {
            static let primary = SwiftUI.Color(nsColor: .labelColor)
            static let secondary = SwiftUI.Color(nsColor: .secondaryLabelColor)
            static let tertiary = SwiftUI.Color(nsColor: .tertiaryLabelColor)
            static let onHUD = SwiftUI.Color.white.opacity(0.95)
            static let onHUDSecondary = SwiftUI.Color.white.opacity(0.60)
            static let onHUDContrast = SwiftUI.Color.white.opacity(0.80)
        }

        enum Platform {
            static let iPhone = SwiftUI.Color(nsColor: rgb(0x0A84FF))
            static let iPad = SwiftUI.Color(nsColor: rgb(0xBF5AF2))
            static let watch = SwiftUI.Color(nsColor: rgb(0xFF9F0A))
        }

        static let accent = SwiftUI.Color(nsColor: .controlAccentColor)
    }

    enum Font {
        static let hudCountdown = SwiftUI.Font.system(size: 13, weight: .semibold, design: .monospaced).monospacedDigit()
        static let hudTitle = SwiftUI.Font.system(size: 13, weight: .semibold)
        static let hudBody = SwiftUI.Font.system(size: 12)
        static let hudCaption = SwiftUI.Font.system(size: 11, weight: .medium)
        static let demo = SwiftUI.Font.system(size: 10, weight: .semibold, design: .monospaced)
        static let ringValue = SwiftUI.Font.system(size: 15, weight: .semibold, design: .monospaced).monospacedDigit()
        static let ringValueLarge = SwiftUI.Font.system(size: 34, weight: .bold, design: .rounded).monospacedDigit()
        static let largeTitle = SwiftUI.Font.system(size: 26, weight: .bold)
        static let title = SwiftUI.Font.system(size: 20, weight: .semibold)
        static let headline = hudTitle
        static let body = SwiftUI.Font.system(size: 13)
        static let callout = hudBody
        static let caption = SwiftUI.Font.system(size: 11)
        static let mono = SwiftUI.Font.system(size: 11, design: .monospaced).monospacedDigit()
        static let captionTracking: CGFloat = 0.2
    }

    enum Space {
        static let xxs: CGFloat = 2, xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12
        static let l: CGFloat = 16, xl: CGFloat = 20, xxl: CGFloat = 24, xxxl: CGFloat = 32
        static let section: CGFloat = 40
    }

    enum Radius {
        static let xs: CGFloat = 4, s: CGFloat = 6, m: CGFloat = 10, l: CGFloat = 14
        static let xl: CGFloat = 20, notchBottom: CGFloat = 12
        static func concentric(outer: CGFloat, padding: CGFloat) -> CGFloat { max(0, outer - padding) }
        static func pill(height: CGFloat) -> CGFloat { height / 2 }
    }

    enum Motion {
        static let hudResponse = 0.32
        static let hudDamping = 0.92
        static let snapResponse = 0.38
        static let snapDamping = 0.86
        static let hudExpand = Animation.spring(response: hudResponse, dampingFraction: hudDamping)
        static let snap = Animation.spring(response: snapResponse, dampingFraction: snapDamping)
        static let interactive = Animation.interactiveSpring(response: 0.18, dampingFraction: 0.88)
        static let content = Animation.spring(response: 0.28, dampingFraction: 1)
        static let toastIn = Animation.spring(response: 0.42, dampingFraction: 0.82)
        static let toastOut = Animation.easeOut(duration: 0.16)
        static let hoverFade = Animation.easeOut(duration: 0.15)
        static let ring = Animation.spring(response: 0.6, dampingFraction: 1)
        static let press = Animation.spring(response: 0.2, dampingFraction: 0.7)
        static let pressScale = 0.96
        static let hoverIn = Duration.milliseconds(150)
        static let hoverOut = Duration.milliseconds(350)
        static let edgeHover = Duration.milliseconds(300)
        static let glowTick = 1.0 / 30
        static let glowBlend = 0.4
        static let deceleration = 0.998
        static let resistance = 0.55
        static let rubberLimit: CGFloat = 40
        static func resolve(_ animation: Animation, reduceMotion: Bool) -> Animation {
            reduceMotion ? .linear(duration: 0.15) : animation
        }
    }

    enum Metric {
        static let ring: CGFloat = 44, appRing: CGFloat = 36, edgeRing: CGFloat = 32
        static let ringLine: CGFloat = 4, appRingLine: CGFloat = 3.5, edgeRingLine: CGFloat = 3
        static let dot: CGFloat = 8, platformDot: CGFloat = 6, edgeGlow: CGFloat = 1.5
        static let hudWidth: CGFloat = 380, notchContent: CGFloat = 220, fallbackContent: CGFloat = 220
        static let notchEar: CGFloat = 56, notchShoulder: CGFloat = 8, hoverBuffer: CGFloat = 24
        static let islandWidth: CGFloat = 168, islandHeight: CGFloat = 28, islandGap: CGFloat = 6
        static let peekWidth: CGFloat = 24, peekHeight: CGFloat = 6
        static let edgeThickness: CGFloat = 44, edgeItem: CGFloat = 40, edgeDetail: CGFloat = 300
        static let edgeToast: CGFloat = 320, toastHeight: CGFloat = 56, toastMaxHeight: CGFloat = 110
        static let toastStripe: CGFloat = 3, maxToasts = 2, maxGlyphs = 3
        static let dragThreshold: CGFloat = 3, dragSamples = 5, dragSampleAge = 0.08
        static let shadowRadius: CGFloat = 18, shadowY: CGFloat = 8, shadowOpacity = 0.35
        static let windowWidth: CGFloat = 1240, windowHeight: CGFloat = 820
        static let minimumWidth: CGFloat = 1040, minimumHeight: CGFloat = 720
        static let sidebar: CGFloat = 220, sidebarMin: CGFloat = 200, sidebarMax: CGFloat = 280
        static let contentWidth: CGFloat = 1080, heroHeight: CGFloat = 220
        static let deviceCardMin: CGFloat = 320, deviceCardMax: CGFloat = 420
        static let inspectorWidth: CGFloat = 320, onboardingWidth: CGFloat = 560
        static let buttonHeight: CGFloat = 28, chipHeight: CGFloat = 44
        static let largeGlyph: CGFloat = 48, icon: CGFloat = 16, deviceIcon: CGFloat = 20
        static let urgentRows = 5, recentRows = 6
    }
}
