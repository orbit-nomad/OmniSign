import AppKit
import Observation
import OmniSignCore

/// Keep the same NSMenuItems throughout tracking, even when a device reconnects
/// or a renewal changes stage while the pointer is over a submenu.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let store: RootStore
    private var statusItem: NSStatusItem?
    private var tracking = false
    let menu = NSMenu(title: "OmniSign")

    init(store: RootStore) {
        self.store = store
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
    }

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.menu = menu
        statusItem = item
        observeStatus()
    }

    func stop() {
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
    }

    private func observeStatus() {
        guard statusItem != nil else { return }
        withObservationTracking {
            let level = store.health(at: store.now)
            if !tracking { updateIcon(level) }
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeStatus() }
        }
    }

    private func updateIcon(_ level: HealthLevel) {
        let health = HealthPresentation(level)
        let symbol = level == .unknown ? "signature" : health.symbol
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "OmniSign")
        image?.isTemplate = true
        statusItem?.button?.image = image
        statusItem?.button?.toolTip = "OmniSign · " + health.label
    }

    func menuWillOpen(_ menu: NSMenu) {
        tracking = true
    }

    func menuDidClose(_ menu: NSMenu) {
        tracking = false
        updateIcon(store.health(at: store.now))
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === self.menu, !tracking else { return }
        menu.removeAllItems()
        let now = store.now
        let status = HealthPresentation(store.health(at: now))
        menu.note("OmniSign  ·  " + status.label + (store.isDemoMode ? " · DEMO" : ""))
        for placement in store.placements where placement.app.platform != .watch {
            let app = placement.app
            let time = Formatting.countdown(placement.remaining(at: now), compact: true)
            let submenu = menu.section(app.displayName + "  ·  " + (placement.job?.runningStage?.title ?? time))
            if let device = placement.device { submenu.note(device.name) }
            let appID = app.id
            let deviceID = placement.device?.id
            submenu.action("立即续签", symbol: "signature",
                           enabled: store.canRenew && deviceID != nil && placement.job?.isActive != true) { [weak store] in
                store?.renew(appID: appID, deviceID: deviceID)
            }
            submenu.action("查看设备", symbol: "iphone") { [weak store] in
                store?.openWorkbench(.devices, device: deviceID)
            }
        }
        menu.addItem(.separator())
        menu.action(store.isScanning ? "正在刷新…" : "刷新设备",
                    symbol: "arrow.clockwise", key: "r", enabled: store.canRefresh) { [weak store] in
            store?.scan()
        }
        menu.action("全部续签", symbol: "signature",
                    enabled: store.canRenew && !store.snapshot.apps.isEmpty && store.running.isEmpty) { [weak store] in
            store?.renewAll()
        }
        menu.action("打开 OmniSign", symbol: "macwindow", key: "o") { [weak store] in
            store?.openWorkbench()
        }
        menu.action("添加 App…", symbol: "plus", enabled: store.canAddApp) { [weak store] in
            store?.addProject()
        }
        menu.settingsItem(store: store)
        let hud = menu.section("HUD")
        for mode in HUDMode.allCases {
            hud.action(mode.title, symbol: mode.symbol, selected: store.hudMode == mode) { [weak store] in
                store?.hudMode = mode
            }
        }
        menu.addItem(.separator())
        menu.action("退出 OmniSign", symbol: "power", key: "q") {
            NSApp.terminate(nil)
        }
    }
}

@MainActor
private final class MenuCommand: NSObject {
    let run: @MainActor () -> Void
    init(_ run: @escaping @MainActor () -> Void) { self.run = run }
    @objc func invoke(_ sender: NSMenuItem) { run() }
}

@MainActor extension NSMenu {
    func settingsItem(store: RootStore, icon: Bool = true) {
        action("设置…", symbol: icon ? "gearshape" : nil, key: ",") { [weak store] in
            store?.openWorkbench(.settings)
        }
    }

    fileprivate func note(_ text: String) {
        addItem(withTitle: text, action: nil, keyEquivalent: "").isEnabled = false
    }

    fileprivate func section(_ title: String) -> NSMenu {
        let child = NSMenu(title: title)
        child.autoenablesItems = false
        let parent = addItem(withTitle: title, action: nil, keyEquivalent: "")
        parent.submenu = child
        parent.isEnabled = true
        return child
    }

    fileprivate func action(_ title: String, symbol: String? = nil, key: String = "", enabled: Bool = true,
                selected: Bool = false, perform: @escaping @MainActor () -> Void) {
        let command = MenuCommand(perform)
        let item = addItem(withTitle: title, action: #selector(MenuCommand.invoke(_:)), keyEquivalent: key)
        item.representedObject = command
        item.target = command
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        item.isEnabled = enabled
        item.state = selected ? .on : .off
    }
}
