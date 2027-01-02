import AppKit
import SwiftUI

private final class HUDPanel: NSPanel {
    var permitsKeyWindow = false
    override var canBecomeKey: Bool { permitsKeyWindow }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, canBecomeKey, !isKeyWindow {
            makeKey()
        }
        super.sendEvent(event)
    }
}

private final class HUDHostingView: NSHostingView<HUDSurface> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { window?.canBecomeKey == true }
}

extension NSScreen {
    var hudDisplayID: String? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue
    }
}

struct NotchGeometry: Equatable {
    let width: CGFloat
    let height: CGFloat
    var physical: Bool { width > 0 && height > 0 }

    init(screen: NSScreen?) {
        if let screen, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            width = screen.frame.width - left.width - right.width
            height = screen.safeAreaInsets.top
        } else {
            width = 0
            height = 0
        }
    }
}

private struct HUDHitFrames: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    func hudHitArea() -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(key: HUDHitFrames.self, value: [proxy.frame(in: .named("HUD"))])
            }
        }
    }
}

@MainActor @Observable
final class HUDPanelController {
    private let panel = HUDPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: true)
    private let store: RootStore
    private let panelWidth = OS.Metric.hudWidth + 2 * OS.Space.l
    private let panelHeight = OS.Metric.fallbackContent + 2 * (OS.Metric.toastMaxHeight + OS.Space.s) + 2 * OS.Space.xxxl
    private var targetScreen: NSScreen?
    private var hitFrames: [CGRect] = []
    private var dragOffset: CGVector?
    private var dragSamples: [(point: CGPoint, time: TimeInterval)] = []
    private var snapLink: CADisplayLink?
    private var snapStart: (origin: CGPoint, target: CGPoint, velocity: CGVector, time: TimeInterval)?
    private var snapDock: (side: DockEdge, position: Double)?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var stopped = false
    private var collapsedAt: CGPoint?
    private(set) var displayedEdge: DockEdge
    private var displayedScreenID: String?
    private var activeMode: HUDMode?
    private(set) var notch = NotchGeometry(screen: nil)
    private(set) var visible = true
    private(set) var pointerInNotch = false
    private(set) var dismissal = UUID()
    var notchExpanded = false {
        didSet {
            guard oldValue != notchExpanded else { return }
            if !notchExpanded {
                collapsedAt = NSEvent.mouseLocation
                pointerInNotch = false
            } else { collapsedAt = nil }
            updateKeyEligibility()
            refreshPointer()
        }
    }
    var edgeDetailsOpen = false {
        didSet { updateKeyEligibility() }
    }

    private func updateKeyEligibility() {
        panel.permitsKeyWindow = notchExpanded || edgeDetailsOpen
        if !panel.permitsKeyWindow, panel.isKeyWindow { panel.resignKey() }
    }

    init(store: RootStore) {
        self.store = store
        displayedEdge = store.dockEdge
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.isOpaque = false
        panel.hasShadow = false
        panel.backgroundColor = .clear
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.acceptsMouseMovedEvents = true
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.contentView = HUDHostingView(rootView: HUDSurface(store: store, controller: self))
        startTracking()
        observePreferences()
    }

    private func observePreferences() {
        guard !stopped else { return }
        withObservationTracking {
            _ = store.hudMode
            _ = store.dockEdge
            _ = store.dockPosition
            _ = store.hudDisplay
            _ = store.hideHUDInFullScreen
        } onChange: { [weak self] in
            Task { @MainActor in self?.observePreferences() }
        }
        layout()
    }

    private func startTracking() {
        let eventMask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: eventMask) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPointer(moved: true) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: eventMask.union(.keyDown)) { [weak self] event in
            if event.type == .keyDown, event.keyCode == 53, self?.panel.isKeyWindow == true {
                self?.dismissExpanded()
                return nil
            }
            self?.refreshPointer(moved: event.type == .mouseMoved)
            return event
        }
    }

    private func dismissExpanded() {
        if notchExpanded || edgeDetailsOpen { dismissal = UUID() }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        cancelSnap(commit: false)
        panel.orderOut(nil)
        panel.contentView = nil
    }

    func screensChanged() {
        if let targetScreen {
            self.targetScreen = NSScreen.screens.first { $0.hudDisplayID == targetScreen.hudDisplayID }
        }
        dragOffset = nil
        cancelSnap(commit: false)
        layout()
    }

    private func preferredScreen() -> NSScreen? {
        let screens = NSScreen.screens
        let primary = screens.first ?? NSScreen.main
        switch store.hudDisplay {
        case "primary": return primary
        case "pointer": return screen(at: NSEvent.mouseLocation) ?? primary
        case "automatic":
            if store.hudMode == .notch {
                return screens.first { NotchGeometry(screen: $0).physical } ?? primary
            }
            return targetScreen ?? primary
        default: return screens.first { $0.hudDisplayID == store.hudDisplay } ?? primary
        }
    }

    private func foregroundCovers(_ screen: NSScreen) -> Bool {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier,
              let primary = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return false }
        let appKitBounds = screen.frame
        let bounds = CGRect(x: appKitBounds.minX, y: primary.frame.maxY - appKitBounds.maxY,
                            width: appKitBounds.width, height: appKitBounds.height)
        return windows.contains { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t == pid,
                  window[kCGWindowLayer as String] as? Int == 0,
                  let dictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: dictionary as CFDictionary) else { return false }
            return frame.insetBy(dx: -1, dy: -1).contains(bounds)
        }
    }

    func updateOcclusion() {
        visible = panel.occlusionState.contains(.visible)
    }

    func setHitFrames(_ frames: [CGRect]) {
        hitFrames = frames
        refreshPointer()
    }

    func layout() {
        guard !stopped, let screen = preferredScreen() else { return }
        let mode = store.hudMode
        if activeMode != mode {
            cancelSnap(commit: false)
            dragOffset = nil
            hitFrames = []
            activeMode = mode
            notchExpanded = false
            edgeDetailsOpen = false
        }
        displayedScreenID = screen.hudDisplayID
        guard mode != .hidden, !store.hideHUDInFullScreen || !foregroundCovers(screen) else {
            panel.orderOut(nil)
            pointerInNotch = false
            visible = false
            return
        }
        guard dragOffset == nil, snapLink == nil else { return }
        if mode == .notch {
            notch = NotchGeometry(screen: screen)
            panel.level = .statusBar
            let top = notch.physical ? screen.frame.maxY : screen.visibleFrame.maxY - OS.Metric.islandGap
            panel.setFrame(NSRect(x: screen.frame.midX - panelWidth / 2, y: top - panelHeight,
                                  width: panelWidth, height: panelHeight), display: true)
        } else {
            panel.level = .floating
            let frame = screen.visibleFrame
            let edge = store.dockEdge
            displayedEdge = edge
            let center: CGPoint
            switch edge {
            case .left, .right:
                let inset = OS.Space.s + OS.Metric.edgeThickness / 2
                let margin = pillLength / 2 + OS.Space.s
                let y = frame.minY + margin + max(0, frame.height - 2 * margin) * store.dockPosition
                center = CGPoint(x: edge == .left ? frame.minX + inset : frame.maxX - inset, y: y)
            case .top:
                let margin = pillLength / 2 + OS.Space.s
                let x = frame.minX + margin + max(0, frame.width - 2 * margin) * store.dockPosition
                center = CGPoint(x: x, y: frame.maxY - OS.Space.s - OS.Metric.edgeThickness / 2)
            }
            let origin = panelOrigin(center: center, edge: edge)
            panel.setFrame(NSRect(origin: origin, size: CGSize(width: panelWidth, height: panelHeight)), display: true)
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
        refreshPointer()
    }

    func refreshPointer(moved: Bool = false) {
        guard !stopped else { return }
        let pointer = NSEvent.mouseLocation
        if moved, store.hudDisplay == "pointer", preferredScreen()?.hudDisplayID != displayedScreenID,
           store.hudMode != .hidden, dragOffset == nil, snapLink == nil {
            layout()
            return
        }
        guard panel.isVisible else { return }
        let local = CGPoint(x: pointer.x - panel.frame.minX, y: panel.frame.maxY - pointer.y)
        let hit = hitFrames.contains { $0.contains(local) }
        panel.ignoresMouseEvents = !hit && dragOffset == nil
        if store.hudMode == .notch {
            if let collapsedAt {
                guard moved, pointer != collapsedAt else { return }
                self.collapsedAt = nil
            }
            pointerInNotch = hit || (notchExpanded && hitFrames.contains { frame in
                CGRect(x: frame.minX, y: frame.minY, width: frame.width,
                       height: frame.height + OS.Metric.hoverBuffer).contains(local)
            })
        }
    }

    var pillLength: CGFloat {
        CGFloat(max(1, min(store.devices.count, OS.Metric.maxGlyphs))) * OS.Metric.edgeItem + 2 * OS.Space.m
    }

    private func panelOrigin(center: CGPoint, edge: DockEdge) -> CGPoint {
        let half = OS.Metric.edgeThickness / 2
        switch edge {
        case .left: return CGPoint(x: center.x - half, y: center.y - panelHeight / 2)
        case .right: return CGPoint(x: center.x + half - panelWidth, y: center.y - panelHeight / 2)
        case .top: return CGPoint(x: center.x - panelWidth / 2, y: center.y + half - panelHeight)
        }
    }

    private func pillCenter() -> CGPoint {
        let origin = panel.frame.origin
        let offset = panelOrigin(center: .zero, edge: displayedEdge)
        return CGPoint(x: origin.x - offset.x, y: origin.y - offset.y)
    }

    func drag(translation: CGSize) {
        guard store.hudMode == .edgePill else { return }
        let pointer = NSEvent.mouseLocation
        if dragOffset == nil {
            cancelSnap(commit: false)
            let center = pillCenter()
            dragOffset = CGVector(dx: center.x - pointer.x + translation.width,
                                  dy: center.y - pointer.y - translation.height)
            dragSamples = []
        }
        guard let dragOffset else { return }
        let time = ProcessInfo.processInfo.systemUptime
        dragSamples.append((pointer, time))
        dragSamples = Array(dragSamples.filter { time - $0.time <= OS.Metric.dragSampleAge }.suffix(OS.Metric.dragSamples))
        let raw = CGPoint(x: pointer.x + dragOffset.dx, y: pointer.y + dragOffset.dy)
        guard let frame = screen(at: raw)?.visibleFrame else { return }
        let center = CGPoint(x: rubber(raw.x, min: frame.minX, max: frame.maxX),
                             y: rubber(raw.y, min: frame.minY, max: frame.maxY))
        panel.setFrameOrigin(panelOrigin(center: center, edge: displayedEdge))
        refreshPointer()
    }

    func endDrag(reduceMotion: Bool) {
        guard dragOffset != nil else { return }
        dragOffset = nil
        let center = pillCenter()
        let pointer = NSEvent.mouseLocation
        let time = ProcessInfo.processInfo.systemUptime
        let velocity: CGVector
        if let sample = dragSamples.first, time > sample.time, time - sample.time <= OS.Metric.dragSampleAge {
            let elapsed = time - sample.time
            velocity = CGVector(dx: (pointer.x - sample.point.x) / elapsed,
                                dy: (pointer.y - sample.point.y) / elapsed)
        } else {
            velocity = .zero
        }
        let factor = OS.Motion.deceleration / (1000 * (1 - OS.Motion.deceleration))
        let projected = CGPoint(x: center.x + velocity.dx * factor, y: center.y + velocity.dy * factor)
        guard let screen = (store.hudDisplay == "automatic" ? screen(at: projected) : preferredScreen()) else {
            layout()
            return
        }
        targetScreen = screen
        let frame = screen.visibleFrame
        let inset = OS.Space.s + OS.Metric.edgeThickness / 2
        let margin = pillLength / 2 + OS.Space.s
        let y = min(max(projected.y, frame.minY + margin), frame.maxY - margin)
        let x = min(max(projected.x, frame.minX + margin), frame.maxX - margin)
        let candidates: [(DockEdge, CGPoint)] = [
            (.left, CGPoint(x: frame.minX + inset, y: y)),
            (.right, CGPoint(x: frame.maxX - inset, y: y)),
            (.top, CGPoint(x: x, y: frame.maxY - inset))
        ]
        guard let (edge, target) = candidates.min(by: {
            distance($0.1, projected) < distance($1.1, projected)
        }) else { return }
        let position = edge == .top
            ? (x - frame.minX - margin) / max(1, frame.width - 2 * margin)
            : (y - frame.minY - margin) / max(1, frame.height - 2 * margin)
        snapDock = (edge, min(1, max(0, position)))
        if reduceMotion {
            finishSnap()
        } else {
            displayedEdge = edge
            let origin = panelOrigin(center: center, edge: edge)
            panel.setFrameOrigin(origin)
            snapStart = (origin, panelOrigin(center: target, edge: edge), velocity, time)
            let link = panel.contentView?.displayLink(target: self, selector: #selector(advanceSnap))
            snapLink = link
            link?.add(to: .main, forMode: .common)
            if link == nil { finishSnap() }
        }
    }

    @objc private func advanceSnap() {
        guard let spring = snapStart else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - spring.time
        let omega = 2 * Double.pi / OS.Motion.snapResponse
        let damping = OS.Motion.snapDamping * omega
        let frequency = omega * sqrt(1 - OS.Motion.snapDamping * OS.Motion.snapDamping)
        func axis(_ start: CGFloat, _ target: CGFloat, velocity: CGFloat) -> CGFloat {
            let displacement = start - target
            let launch = (velocity + damping * displacement) / frequency
            return target + exp(-damping * elapsed)
                * (displacement * cos(frequency * elapsed) + launch * sin(frequency * elapsed))
        }
        panel.setFrameOrigin(CGPoint(x: axis(spring.origin.x, spring.target.x, velocity: spring.velocity.dx),
                                     y: axis(spring.origin.y, spring.target.y, velocity: spring.velocity.dy)))
        refreshPointer()
        if elapsed >= 2 * OS.Motion.snapResponse { finishSnap() }
    }

    private func finishSnap() { cancelSnap(commit: true) }

    private func cancelSnap(commit: Bool) {
        snapLink?.invalidate()
        snapLink = nil
        snapStart = nil
        if commit, let snapDock {
            store.dockEdge = snapDock.side
            store.dockPosition = snapDock.position
            layout()
        }
        snapDock = nil
    }

    private func rubber(_ value: CGFloat, min lower: CGFloat, max upper: CGFloat) -> CGFloat {
        let boundary = min(upper, max(lower, value))
        let offset = value - boundary
        let limit = OS.Motion.rubberLimit
        let distance = (1 - 1 / (abs(offset) * OS.Motion.resistance / limit + 1)) * limit
        return boundary + (offset < 0 ? -distance : distance)
    }

    private func screen(at point: CGPoint) -> NSScreen? {
        NSScreen.screens.min(by: {
            distance(to: $0.frame, from: point) < distance(to: $1.frame, from: point)
        })
    }

    private func distance(to frame: CGRect, from point: CGPoint) -> CGFloat {
        distance(point, CGPoint(x: min(frame.maxX, max(frame.minX, point.x)),
                                y: min(frame.maxY, max(frame.minY, point.y))))
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
}

private struct HUDSurface: View {
    let store: RootStore
    weak var controller: HUDPanelController?

    var body: some View {
        if let controller { surface(controller) }
    }

    private func surface(_ controller: HUDPanelController) -> some View {
        Group {
            switch store.hudMode {
            case .notch:
                NotchHUDView(store: store, controller: controller)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            case .edgePill:
                EdgePillHUDView(store: store, controller: controller)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment(controller.displayedEdge))
            case .hidden:
                Color.clear
            }
        }
        .coordinateSpace(name: "HUD")
        .onPreferenceChange(HUDHitFrames.self) { frames in controller.setHitFrames(frames) }
        .onChange(of: store.devices.count) { controller.layout() }
        .id(store.language)
        .environment(\.locale, store.language.locale)
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
    }

    private func alignment(_ edge: DockEdge) -> Alignment {
        switch edge {
        case .left: .leading
        case .right: .trailing
        case .top: .top
        }
    }
}
