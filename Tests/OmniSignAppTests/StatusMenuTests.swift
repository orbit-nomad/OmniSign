import AppKit
@testable import OmniSignCore
import Testing
@testable import OmniSignApp

@MainActor
struct StatusMenuTests {
    @Test("The menu has a dedicated refresh item, separate from renewal")
    func refreshMenu() throws {
        let store = RootStore()
        let status = StatusMenu(store: store)
        status.menuNeedsUpdate(status.menu)
        let refresh = try #require(status.menu.items.first { $0.keyEquivalent == "r" })
        #expect(refresh.title == "刷新设备")
        #expect(refresh.action != nil)
        #expect(refresh.isEnabled)
        #expect(status.menu.items.contains { $0.title == "全部续签" && !$0.isEnabled })
    }

    @Test("The app and status menus open settings in the workbench, demo stays in Settings")
    func settingsRoute() throws {
        let store = RootStore()
        var openings = 0
        store.showWorkbench = { openings += 1 }
        let bar = ApplicationMenu.make(store: store)
        let primary = try #require(bar.items.first?.submenu)
        let status = StatusMenu(store: store)
        status.menuNeedsUpdate(status.menu)
        status.menuWillOpen(status.menu)
        status.menuDidClose(status.menu)
        #expect(openings == 0)
        #expect(store.selectedSection == .overview)
        for menu in [primary, status.menu] {
            let demo = "演示模式"
            #expect(!menu.items.contains { $0.title.localizedCaseInsensitiveContains(demo) })
            store.selectedSection = .overview
            let item = try #require(menu.items.first { $0.keyEquivalent == "," })
            let target = try #require(item.target)
            let selector = try #require(item.action)
            let sent = NSApplication.shared.sendAction(selector, to: target, from: item)
            #expect(sent)
            #expect(store.selectedSection == .settings)
        }
        #expect(openings == 2)
    }

    @Test("An open submenu survives scheduler updates and refreshes on the next opening")
    func menuTracking() throws {
        let store = RootStore()
        let phone = try #require(DemoDataProvider.scenario.devices.first { $0.platform == .iPhone })
        let app = try #require(DemoDataProvider.scenario.apps.first { $0.platform == .iPhone })
        var snapshot = SchedulerSnapshot(devices: [phone], apps: [app])
        store.apply(.snapshotChanged(snapshot))
        let status = StatusMenu(store: store)
        let menu = status.menu
        status.menuNeedsUpdate(menu)
        let parent = try #require(menu.items.first { $0.title.hasPrefix(app.displayName) })
        let child = try #require(parent.submenu)
        let renew = try #require(child.items.first { $0.action != nil })
        #expect(parent.isEnabled)
        #expect(renew.isEnabled)
        #expect(renew.target != nil)
        status.menuWillOpen(menu)
        for stage in RenewalStage.allCases {
            snapshot.jobs = [RenewalJob(appID: app.id, deviceID: phone.id,
                state: .running(stage: stage, startedAt: .now, progress: 0.5), createdAt: .now, trigger: .timer)]
            store.apply(.snapshotChanged(snapshot))
            status.menuNeedsUpdate(menu)
            #expect(parent.menu === menu)
            #expect(child === parent.submenu)
            #expect(renew.menu === child)
        }
        status.menuDidClose(menu)
        status.menuNeedsUpdate(menu)
        let refreshed = try #require(menu.items.first { $0.title.hasPrefix(app.displayName) })
        #expect(refreshed.submenu?.items.first { $0.action != nil }?.isEnabled == false)
    }
}
