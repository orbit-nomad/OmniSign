import AppKit
import OmniSignCore
import SwiftUI

@main @MainActor
struct OmniSignApp: App {
    @NSApplicationDelegateAdaptor(OmniSignDelegate.self) private var delegate

    var body: some Scene {
        let store = delegate.store
        let status = store.health(at: store.now)
        MenuBarExtra("OmniSign", systemImage: status == .unknown ? "signature" : HealthPresentation(status).symbol) {
            MenuBarControls(store: store)
                .id(store.language)
                .environment(\.locale, store.language.locale)
        }
    }
}

@MainActor
final class OmniSignDelegate: NSObject, NSApplicationDelegate {
    let store = RootStore()
    private var hud: HUDPanelController?
    private var workbenchWindow: NSWindow?
    private var terminationCleanup: Task<Void, Never>?
    private var terminationTimeout: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let controller = HUDPanelController(store: store)
        hud = controller
        store.showWorkbench = { [weak self] in self?.showWorkbench() }
        store.start()
        if store.showWorkbenchAtLaunch { store.openWorkbench() }
        installWorkbenchShortcuts()

        let appNotifications = NotificationCenter.default
        appNotifications.addObserver(self, selector: #selector(screensChanged),
                                     name: NSApplication.didChangeScreenParametersNotification, object: nil)
        appNotifications.addObserver(self, selector: #selector(occlusionChanged),
                                     name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(activeSpaceChanged), name: name, object: nil)
        }
        workspace.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screensChanged),
                              name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    @objc private func screensChanged() { hud?.screensChanged() }
    @objc private func occlusionChanged() { hud?.updateOcclusion() }
    @objc private func activeSpaceChanged() { hud?.layout() }
    @objc private func woke() { store.wake(); hud?.screensChanged() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        store.openWorkbench()
        return false
    }

    private var shortcutMonitor: Any?

    private func installWorkbenchShortcuts() {
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === workbenchWindow,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  let key = event.charactersIgnoringModifiers else { return event }
            if key == "," { store.openWorkbench(.settings) }
            else if key == "l" { store.openWorkbench(.logs) }
            else if let number = Int(key), WorkbenchSection.allCases.indices.contains(number - 1) {
                store.openWorkbench(WorkbenchSection.allCases[number - 1])
            } else { return event }
            return nil
        }
    }

    private func showWorkbench() {
        if let workbenchWindow {
            if workbenchWindow.isMiniaturized { workbenchWindow.deminiaturize(nil) }
            workbenchWindow.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: OS.Metric.windowWidth, height: OS.Metric.windowHeight),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = store.selectedSection.title
        // On macOS 26+ NavigationSplitView owns the unified Liquid Glass toolbar, title, and scroll edge effects.
        if #unavailable(macOS 26.0) {
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
        }
        window.isReleasedWhenClosed = false
        window.contentMinSize = CGSize(width: OS.Metric.minimumWidth, height: OS.Metric.minimumHeight)
        let hosting = NSHostingController(rootView: WorkbenchView(store: store))
        hosting.sizingOptions = []
        window.contentViewController = hosting
        if !window.setFrameUsingName("OmniSign.WorkbenchWindow") {
            window.setContentSize(CGSize(width: OS.Metric.windowWidth, height: OS.Metric.windowHeight))
            window.center()
        }
        window.setFrameAutosaveName("OmniSign.WorkbenchWindow")
        workbenchWindow = window
        window.makeKeyAndOrderFront(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard terminationTimeout == nil else { return .terminateLater }
        terminationTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self?.finishTermination(sender)
        }
        terminationCleanup = Task { [weak self, store] in
            await store.stop()
            self?.finishTermination(sender)
        }
        return .terminateLater
    }

    private func finishTermination(_ app: NSApplication) {
        guard let deadline = terminationTimeout else { return }
        terminationTimeout = nil
        deadline.cancel()
        terminationCleanup?.cancel()
        terminationCleanup = nil
        if let shortcutMonitor { NSEvent.removeMonitor(shortcutMonitor) }
        hud?.stop()
        app.reply(toApplicationShouldTerminate: true)
    }
}

private struct MenuBarControls: View {
    let store: RootStore

    var body: some View {
        let status = HealthPresentation(store.health(at: store.now))
        let count = store.devices.count
        let devices = tr(count == 1 ? "1 device" : "\(count) devices", "\(count) dispositivi", "\(count) 台设备")
        Text("\(status.label) · \(devices)\(store.isDemoMode ? " · DEMO" : "")")
        let remaining = Formatting.countdown(store.shortest(in: store.placements)?.remaining(at: store.now))
        Text(tr("Shortest remaining \(remaining)", "Scadenza più vicina \(remaining)", "最短剩余 \(remaining)"))
        Divider()
        Button("立即全部续签", systemImage: "arrow.clockwise") { store.renewAll() }
            .disabled(!store.canRenew || store.snapshot.apps.isEmpty)
        Button("打开主控台", systemImage: "macwindow") { store.openWorkbench() }
            .keyboardShortcut("o", modifiers: .command)
        Button("设置…", systemImage: "gearshape") { store.openWorkbench(.settings) }
            .keyboardShortcut(",", modifiers: .command)
        Menu("HUD 模式") {
            Picker("HUD 模式", selection: Binding(get: { store.hudMode }, set: { store.hudMode = $0 })) {
                ForEach(HUDMode.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
        }
        Toggle("演示模式", isOn: Binding(get: { store.isDemoMode }, set: store.switchDemo))
            .disabled(store.isSwitching)
        Divider()
        Button("退出 OmniSign", systemImage: "power") { NSApp.terminate(nil) }
            .keyboardShortcut("q", modifiers: .command)
    }
}
