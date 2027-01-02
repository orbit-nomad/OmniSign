import AppKit
import OmniSignCore
import SwiftUI

@main @MainActor
final class OmniSignDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = OmniSignDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    let store = RootStore()
    private var statusMenu: StatusMenu?
    private var hud: HUDPanelController?
    private var workbenchWindow: NSWindow?
    private var terminationCleanup: Task<Void, Never>?
    private var terminationTimeout: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = ApplicationMenu.make(store: store)
        let controller = HUDPanelController(store: store)
        hud = controller
        store.showWorkbench = { [weak self] in self?.showWorkbench() }
        statusMenu = StatusMenu(store: store)
        statusMenu?.install()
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
            if key == "r" { store.scan() }
            else if key == "l" { store.openWorkbench(.logs) }
            else if let number = Int(key), WorkbenchSection.allCases.indices.contains(number - 1) {
                store.openWorkbench(WorkbenchSection.allCases[number - 1])
            } else { return event }
            return nil
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func showWorkbench() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        let window = workbenchWindow ?? makeWorkbench()
        workbenchWindow = window
        if NSApp.isHidden { NSApp.unhide(nil) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === workbenchWindow else { return }
        // Wait for AppKit to finish closing, and ignore a close followed by an immediate reopen.
        DispatchQueue.main.async { [weak self] in
            guard let self, let panel = self.workbenchWindow, !panel.isVisible, !panel.isMiniaturized,
                  self.terminationTimeout == nil else { return }
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private func makeWorkbench() -> NSWindow {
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
        window.delegate = self
        window.hidesOnDeactivate = false
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.contentMinSize = CGSize(width: OS.Metric.minimumWidth, height: OS.Metric.minimumHeight)
        let hosting = NSHostingController(rootView: WorkbenchView(store: store))
        hosting.sizingOptions = []
        window.contentViewController = hosting
        let frameName = "OmniSign.WorkbenchWindow"
        let restored = window.setFrameUsingName(frameName)
        if !restored || window.frame.width < OS.Metric.minimumWidth || window.frame.height < OS.Metric.minimumHeight {
            window.setContentSize(CGSize(width: OS.Metric.windowWidth, height: OS.Metric.windowHeight))
            window.center()
            window.saveFrame(usingName: frameName)
        }
        window.setFrameAutosaveName(frameName)
        return window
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
        statusMenu?.stop()
        hud?.stop()
        app.reply(toApplicationShouldTerminate: true)
    }
}
