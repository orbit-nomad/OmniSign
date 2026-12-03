# OmniSignApp — DeepSeek UI / AppKit / Swift 6 Review

**Scope:** all 18 Swift files under `Sources/OmniSignApp/` (3,483 LOC), checked against `DESIGN.md` (757 lines), `ARCHITECTURE.md`, and Swift 6 concurrency rules.
**Mode:** read-only review. No `.swift` file was edited.
**Build check:** `swift build --disable-sandbox --target OmniSignApp` → **Build complete** (Swift 6.4.2, deployment target macOS 14). No compile errors; this report is about runtime behavior, AppKit semantics, concurrency ownership, and design-spec alignment.
**Counts:** **P0 = 1 · P1 = 9 · P2 = 29**

Severity key:
- **P0** — safety/data-integrity or mode-isolation violation; fix before merging.
- **P1** — broken core interaction, crash, common-path layout/behavior defect, or explicit design requirement missing.
- **P2** — polish, spec drift, dead code/token, performance, or edge-case robustness.

---

## P0

### P0-1 — Live toolchain work is not owned by a session; it can outlive a Demo↔Live switch and app quit

**Evidence**
- `Sources/OmniSignApp/State/RootStore.swift:127-132` — only `consumer`, `startup`, `transition`, and `policyWriter` are tracked tasks.
- `Sources/OmniSignApp/State/RootStore.swift:278-308` — `tearDown()` cancels only those four; it does **not** cancel scan, inspect, renew, remediation, or save/remove tasks.
- `Sources/OmniSignApp/State/RootStore.swift:386-407` — `renewAll` / `renew` / `cancel` / `retry` create untracked `Task`s.
- `Sources/OmniSignApp/State/RootStore.swift:447-507` — `scan()` and `inspect()` create untracked tasks that capture the old `backend` / `inspector` and keep running; `remediate(.installCommandLineTools)` (497-505) launches `xcode-select --install` with no cancellation handle at all.
- `Sources/OmniSignApp/State/RootStore.swift:528-544` — `saveApp` / `removeApp` are untracked.
- `Sources/OmniSignApp/OmniSignApp.swift:112-119` — termination awaits only `store.stop()`; it does not cancel outstanding UI-initiated tasks.

**Impact**
`switchDemo(true)` awaits `tearDown()` and installs the demo backend, but an in-flight live `discoverDevices()`, `EnvironmentInspector.inspect()`, or `xcode-select --install` continues against the real machine. The user has explicitly selected “演示模式，不执行真实签名”, yet live Xcode/`devicectl` tooling still runs; on quit those child processes can be orphaned. (Actual renewal jobs are later cancelled by `RenewalScheduler.stop()`, but discovery/inspection/remediation are outside that path.) This is a mode-isolation violation, not just a leak.

**Minimal fix**
Add a session-scoped task registry to `RootStore` (e.g. `private var operations: [UUID: Task<Void, Never>]`); register every `Task` created in `scan`, `inspect`, `remediate`, `renew*`, `cancel`, `saveApp`, `removeApp`; in `tearDown()` cancel **and await** them before `sessionID = UUID()`/new backend install; check `sessionID` before and after every `await`; in `applicationShouldTerminate` cancel the registry first and use a bounded wait (e.g. 2 s) before replying, so a stuck `xcodebuild` cannot hang quit.

---

## P1

### P1-1 — HUD can never become key and has no first-mouse handling

**Evidence**
- `Sources/OmniSignApp/HUD/HUDPanelController.swift:4-7` — `HUDPanel.canBecomeKey` always returns `false`, `canBecomeMain` `false`.
- `Sources/OmniSignApp/HUD/HUDPanelController.swift:44-45` — panel is created with `.nonactivatingPanel`; `acceptsFirstMouse` is not overridden anywhere in the app (grep finds no implementation).
- `Sources/OmniSignApp/HUD/NotchHUDView.swift:188` — “打开主控台” has `.keyboardShortcut("o", modifiers: .command)`; this cannot fire in a non-key panel.
- `Sources/OmniSignApp/HUD/HUDPanelController.swift:99-111` — ESC is handled by a local monitor (only when the app is active) or a global key monitor (requires Accessibility permission).
- `DESIGN.md:658` and `DESIGN.md:748` explicitly require first-click response and `canBecomeKey` only while expanded with keyboard interaction.

**Impact**
Keyboard shortcuts in the HUD are dead; Tab/VoiceOver keyboard focus (`DESIGN.md:720`) is impossible; ESC usually does nothing when another app is frontmost. First-click on SwiftUI buttons may be consumed by window activation rules, depending on `NSHostingView.acceptsFirstMouse`. The panel still does not steal focus (good), but it also cannot participate in keyboard interaction at all.

**Minimal fix**
Make `canBecomeKey` dynamic (`true` only while `notchExpanded` with a keyboard-focusable surface); subclass the hosting view (`NSHostingView` or a wrapper `NSView`) and override `acceptsFirstMouse(for:) -> true` (the hook is on `NSView`, not `NSWindow`); set `becomesKeyOnlyIfNeeded = true`; keep ESC in a local monitor while the panel is key. Add a runtime test that clicks the HUD with another app frontmost and then presses ESC.

### P1-2 — Hover re-entry is broken after collapsing while the pointer is still over the HUD

**Evidence**
- `Sources/OmniSignApp/HUD/NotchHUDView.swift:34` — expansion is driven solely by `.onChange(of: controller.pointerInNotch)`.
- `Sources/OmniSignApp/HUD/NotchHUDView.swift:263-269` — `setExpanded(_:)` writes `expanded` and `controller.notchExpanded` but never refreshes pointer state.
- `Sources/OmniSignApp/HUD/HUDPanelController.swift:188-200` — `pointerInNotch` is recomputed only from mouse-event callbacks (`updatePointer()`), not from expansion changes.

**Impact**
Press ESC while the pointer is over the expanded HUD: `pointerInNotch` remains `true` (it was true before collapse). Because the value does not change, `.onChange` never fires again; moving within the resting shell does not re-trigger hover expansion. Hover works again only after the pointer leaves all hit frames and re-enters. This breaks the primary notch interaction after any collapse/auto-collapse with the pointer nearby.

**Minimal fix**
Expose `func refreshPointer()` on `HUDPanelController` (calling `updatePointer()`); call it at the end of `setExpanded`, after `controller.notchExpanded = value`, and in `onDisappear`. Optionally reset `pointerInNotch = false` on collapse and let the next pointer event recompute it.

### P1-3 — Edge-pill snap animates to the wrong origin whenever the snap changes edges

**Evidence**
- `Sources/OmniSignApp/HUD/HUDPanelController.swift:271-286` — `snapDock` is selected, then the snap target is computed with `panelOrigin(center: target, edge: store.dockEdge)`.
- `Sources/OmniSignApp/HUD/HUDPanelController.swift:314-318` — `store.dockEdge` is updated only later in `finishSnap()` (via `cancelSnap(commit: true)`).

**Impact**
`panelOrigin(center:edge:)` encodes the pill position inside the oversized 412-pt panel: left = `center.x - 22`, right = `center.x - 390`, top also differs vertically. When the user drags from the right edge to the left edge, the spring animates to an origin up to **368 pt** off (and up to ~266 pt vertically for right→top), then `layout()` snaps the panel to the true place at the end. The “magnetic” snap visibly overshoots off-screen and jumps.

**Minimal fix**
Use the newly selected edge for the target: `panelOrigin(center: target, edge: snapDock.side)`. Add a drag test that crosses all three edges and asserts no `setFrame` discontinuity after `finishSnap`.

### P1-4 — Notched expanded HUD content is taller than the fixed 196-pt content area; bottom controls clip

**Evidence**
- `Sources/OmniSignApp/HUD/NotchHUDView.swift:48-51` — expanded physical height is `restingHeight + OS.Metric.notchContent`.
- `Sources/OmniSignApp/Design/Tokens.swift:138` — `notchContent = 196`.
- `Sources/OmniSignApp/HUD/NotchHUDView.swift:191-194` — expanded content uses `.padding(.top, 12)` + `.padding(.bottom, 16)`, leaving **168 pt** for content.
- `Sources/OmniSignApp/HUD/NotchHUDView.swift:131-195` — content is fixed and non-scrollable: header (ring 44 but three text lines ≈49), device chips (44), progress row (≈22-25), button row (≈22), plus four 8-pt gaps = **≈169–175 pt**.

**Impact**
With a running job (progress row present), the button row is clipped by `.clipShape(shape)` on notched Macs; the “立即续签 / 打开主控台” controls can be cut off or overlap the bottom edge. At larger text sizes or with a longer caption the overflow grows. Non-notch mode (`fallbackContent = 220`) fits.

**Minimal fix**
Raise `OS.Metric.notchContent` to at least 210-214, or replace the fixed `VStack` with `ViewThatFits`/a compact variant that drops the secondary caption and uses 6-pt spacing when `store.running.isEmpty == false`; add `.layoutPriority` to the button row and a snapshot test at the 196-pt budget.

### P1-5 — Notch/multi-display selection always uses `NSScreen.screens.first`; the display setting from the spec is missing

**Evidence**
- `Sources/OmniSignApp/HUD/HUDPanelController.swift:14-22` — `NotchGeometry` derives the notch only from the screen passed in.
- `Sources/OmniSignApp/HUD/HUDPanelController.swift:142-164` — `.notch` mode ignores `targetScreen` and uses `NSScreen.screens.first`; `.edgePill` uses `targetScreen ?? screens.first`.
- `Sources/OmniSignApp/HUD/HUDPanelController.swift:127-130` — `screensChanged()` only drops a removed `targetScreen`.
- `Sources/OmniSignApp/Workbench/SettingsView.swift:87-98` — HUD settings expose only mode and dock edge; no “显示屏幕” picker.
- `DESIGN.md:612-613` requires 主显示器 / 跟随鼠标 / 指定屏幕.

**Impact**
On a MacBook with an external display as primary, the HUD is placed on the external screen and notch detection returns false, so the built-in notched display never gets the notch HUD. Screen reconfiguration during drag/snap is guarded (`dragOffset`/`snapLink`) and can leave the panel at a stale frame until the next interaction. There is no way to select or persist a target display.

**Minimal fix**
Choose the notched screen explicitly (`NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 && $0.auxiliaryTopLeftArea != nil && $0.auxiliaryTopRightArea != nil })`), fall back to `NSScreen.main`/persisted screen ID; add a `screenID` preference and Settings picker; on `didChangeScreenParameters` re-resolve and clamp the panel frame to the chosen `visibleFrame`.

### P1-6 — Two independent workbench windows, and no launch suppression for the SwiftUI `Window`

**Evidence**
- `Sources/OmniSignApp/OmniSignApp.swift:15-21` — a `Window` scene with `id: "workbench"`; no `.defaultLaunchBehavior(.suppressed)` (macOS 15 API) or equivalent.
- `Sources/OmniSignApp/OmniSignApp.swift:79-110` — `openFallbackWorkbench()` creates a separate AppKit `NSWindow` with its own `NSHostingController`, different window setup, no `WorkbenchWindowAction`.
- `Sources/OmniSignApp/State/RootStore.swift:437-443` — `openWorkbench` uses `showWorkbench` if set, otherwise the fallback.
- `Sources/OmniSignApp/OmniSignApp.swift:122-132` — `showWorkbench` is set only in `WorkbenchView.onAppear`.
- `DESIGN.md:456` and `DESIGN.md:589` specify one workbench and “启动时显示主控台” default off.

**Impact**
Before the `Window` scene first appears, `showWorkbench` is `nil`, so the HUD’s “打开主控台” and all menu commands use the AppKit fallback window. The fallback lacks the scene’s modifier and window styling, and the two paths can coexist (scene opens after fallback was closed), producing two different workbench implementations. On macOS 14, a SwiftUI `Window` scene is presented at launch by default in most configurations; if so, the workbench and onboarding sheet appear at launch despite the “startup show workbench = off” default. This is a common-path UX inconsistency that should be resolved deliberately.

**Minimal fix**
Pick one window strategy. Either make the AppKit window the only workbench (create it lazily in the delegate and remove the `Window` scene), or keep the scene and suppress auto-launch (macOS 15 `.defaultLaunchBehavior(.suppressed)`; on macOS 14 use an AppKit `NSWindow` created on demand). Set `showWorkbench` in the delegate/window controller, not in `WorkbenchView.onAppear`, and delete the fallback path.

### P1-7 — Termination can hang indefinitely, with the HUD already torn down

**Evidence**
- `Sources/OmniSignApp/OmniSignApp.swift:112-119` — `applicationShouldTerminate` returns `.terminateLater`, starts an untracked `Task`, immediately calls `hud?.stop()` (orders the panel out and sets `contentView = nil`), then awaits `store.stop()` before replying.
- `Sources/OmniSignApp/State/RootStore.swift:310-315` — `stop()` awaits the transition and `tearDown()`.
- `Sources/OmniSignApp/State/RootStore.swift:286-293` — `tearDown()` then awaits `scheduler.stop()`, which internally cancels every running job and awaits each job task.
- `Sources/OmniSignCore/Scheduler/RenewalScheduler.swift:108-146` — `stop()` cancels and then **awaits every running job task**; a `LiveProcessRunner` child that ignores cancellation or a slow `xcodebuild` keeps the await alive.

**Impact**
On quit during a signing run, the menu bar icon is gone (HUD stopped) but the app remains alive behind `.terminateLater` with no progress or cancel path. There is no timeout. A force-quit is the only escape.

**Minimal fix**
Keep the HUD alive until termination completes, cancel all operation tasks first (P0-1), and bound the wait (`withTaskGroup`/`Task.sleep` race, or make `RenewalScheduler.stop()` return after a maximum grace period and leave cleanup to the next launch). Always call `reply(toApplicationShouldTerminate:)` on every path.

### P1-8 — A large part of the Settings spec is unimplemented (no Advanced tab, missing HUD/General controls)

**Evidence**
- `Sources/OmniSignApp/Workbench/SettingsView.swift:12-18` — tabs are 通用 / 续签 / HUD / 关于. The spec’s fourth tab is **高级**.
- `Sources/OmniSignApp/Workbench/SettingsView.swift:24-43` — missing “启动时显示主控台” and “通知”.
- `Sources/OmniSignApp/Workbench/SettingsView.swift:87-98` — missing “显示屏幕”, “悬停展开延迟”, “全屏 App 时隐藏”, “呼吸光”.
- `DESIGN.md:584-619` requires all of the above plus 打开数据目录 / 清理构建缓存（显示大小）/ 导出诊断包 / 重置所有设置（二次确认）.

**Impact**
Several visible design promises have no implementation; users cannot control display selection, hover delay, full-screen behavior, breathing, notifications, or any maintenance/destructive action. “关于” is not a substitute for “高级”.

**Minimal fix**
Add the missing toggles/sliders and a real Advanced tab; wire them to `RootStore`/`UserDefaults` (display ID, hover delay, hide-on-fullscreen, breathing, notifications). The advanced actions can be minimal first: reveal `StateStore.directory` in Finder, compute build-cache size, and gate reset behind a confirmation dialog.

### P1-9 — Settings’ urgent-threshold Slider can crash on a persisted policy below 2 h

**Evidence**
- `Sources/OmniSignApp/Workbench/SettingsView.swift:51-52` — `Slider(value: ..., in: 2...min(24, policy.renewalThreshold / Formatting.hour), ...)`.
- `Sources/OmniSignApp/State/RootStore.swift:509-522` — policy comes from `SchedulerSnapshot` and can be loaded from `settings.json`.
- `Sources/OmniSignCore/Services/StateStore.swift:21-39` — `loadSnapshot()` decodes `RenewalPolicy` without validating ranges.

**Impact**
If `renewalThreshold < 2 h` (hand-edited/corrupt `settings.json`, a future migration, or a zero value), `min(24, ...)` is below 2 and `2...1` triggers a fatal “Range requires lowerBound <= upperBound” when the Settings/续签 tab is rendered. The app crashes on opening Settings, not just a bad display. NaN thresholds are similarly unsafe.

**Minimal fix**
Clamp before constructing the range: `let upper = max(3, min(24, policy.renewalThreshold / Formatting.hour))`, or validate/clamp `RenewalPolicy` on load in Core. Also clamp the displayed value into the valid range. This is cheap insurance for opaque persisted state.

---

## P2

### HUD / AppKit

- **P2-1 — HUD rebuilds at 1 Hz even when the shortest expiry is days away.** `NotchHUDView.swift:23` and `EdgePillHUDView.swift:14` pass `seconds: true` unconditionally; `RenewalLogsView.swift:10` does the same. `CountdownRing.swift:11-21` therefore always selects the 1-s timeline, contradicting `DESIGN.md:149` (30 s above 1 h). This re-evaluates the full HUD/ring/chip tree every second and never pauses on occlusion (`HUDPanelController.swift:132-135` only feeds `BreathingGlow`). Fix: pass `seconds: false` for HUD/queue, let `CountdownTimeline` switch to 1 s below the 1-h boundary, and pause the timeline when `!controller.visible`.
- **P2-2 — Multiple independent 30 fps glow timelines.** `CountdownRing.swift:64-72` adds a `BreathingGlow` per ring (`hud: true`), `EdgePillHUDView.swift:55-61` adds one per pill, and `NotchHUDView.swift:87-95` adds the shell glow. A 3-device edge pill runs **four** 30 fps `TimelineView`s; the HUD idle-CPU target in `DESIGN.md:231` (<1%) is unlikely to hold. Fix: one shared timeline/clock for all glows, or only glow the shell and use static level color on rings.
- **P2-3 — No `NSTrackingArea`; a `Task` is allocated per global mouse event, and key monitoring depends on Accessibility.** `HUDPanelController.swift:94-111` installs global monitors for mouse-move/down/up/drag plus global keyDown; every event does `Task { @MainActor in self?.updatePointer() }` even when the panel is hidden or the HUD is in notch mode. `DESIGN.md:347` asks for a tracking area; `DESIGN.md:720` asks for a global hotkey. Fix: use a tracking area / a main-thread direct call with a 1/60 s throttle; return early when `!panel.isVisible`; remove/re-add monitors when hidden; keep key monitoring in one local monitor while the panel is key.
- **P2-4 — Retain cycle between controller, panel, and SwiftUI root.** `HUDPanelController.swift:44` holds `panel`; `HUDPanelController.swift:78` puts `HUDSurface(controller: self)` in `NSHostingView`; `HUDPanelController.swift:344-346` declares `HUDSurface`’s `let controller` strongly, so `controller → panel → contentView → rootView → controller`. `stop()` (`118-125`) breaks it, but there is no `deinit` and no guaranteed call if the controller is ever replaced. Fix: make the root’s controller reference a weak box, or install the hosting view outside the controller and clear it in a guaranteed `shutdown()`; at minimum add a comment/assert that `stop()` is mandatory.
- **P2-5 — Dead state and tokens.** `RootStore.swift:105` `hudVisible` is only written (`HUDPanelController.swift:134`), never read; `RootStore.swift:445` `toggleHUD` is unused; `RootStore.swift:98` `clock` is never reassigned. `Tokens.swift:105-155` defines `Motion.snap` (animation), `Motion.interactive`, `Motion.press`/`pressScale`, `Surface.cardHover`, `Surface.pillTrack`, `Metric.buttonHeight`, `Metric.largeGlyph`; none are used. `OS.Color.Text.primary/secondary/tertiary` are unused because views say `.primary`/`.secondary`. Fix: remove or wire these, and make theme text tokens the only text colors.
- **P2-6 — Notch resting spec drift and tight ear geometry.** `NotchHUDView.swift:104-126` uses an 11-pt status SF Symbol instead of the specified 8-pt dot (`DESIGN.md:292`), and replaces the right-ear device glyphs with `DemoBadge` in demo mode (the spec puts the badge in the expanded header). The left ear also reserves `Spacer(minLength: notch.width)` inside a `notchWidth + 112` shell, leaving ~52 pt per ear; with three glyphs plus `+N` the row can clip. Fix: add a small `StatusDot`, keep glyphs visible in demo, and give the ears explicit widths with `layoutPriority`.
- **P2-7 — `CountdownRing` does not implement failed/unknown states or the pill track token.** `CountdownRing.swift:44-60`: `.failed` uses a normal partial arc with a countdown/`%` center instead of the full ring + `!` (`DESIGN.md:648`); `.unknown` uses a solid track instead of the dashed track; the HUD track always uses `Surface.track` (0.12) even in the pill where the spec says 0.15 (`Tokens.swift:48` defines `pillTrack` but it is unused). Fix: switch on `level` for track style/center content, and use `pillTrack` when the caller is the edge pill.
- **P2-8 — HUD transition order, shadow, and shoulder stroke.** `NotchHUDView.swift:60-65` delays the content removal by the same 60 ms as insertion, so on collapse the shape starts shrinking before the content fades (spec says content fades first, then shape). `HUDPanelController.swift:72` sets `panel.hasShadow = false`; the notch shell never adds `shadow.hud`, so only the edge pill gets the specified shadow. `NotchHUDView.swift:300-302` implements “strokeBorderIfPossible” with `stroke`, and the custom `HUDOutline` adds separate shoulder subpaths whose closing seam is stroked inside the shape. Fix: separate insertion/removal transitions, add the shell shadow, and build/stroke the outline as one path (or clip the seam).
- **P2-9 — Increase Contrast disables vibrancy instead of only strengthening strokes.** `VisualEffectView.swift:19-24` sets `effect.isHidden = reduceTransparency || contrast == .increased`. `DESIGN.md:705-709` only asks for stronger hairlines/status colors in Increase Contrast; losing the material is a much larger visual change and makes `WorkbenchCard` (which separately fills solid) double-handle the mode. Fix: keep the material for `contrast == .increased`, raise stroke width/opacity, and leave `reduceTransparency` as the only material-disabling switch.
- **P2-10 — Caption tracking and semantic text tokens are not used consistently.** `Tokens.swift:80` defines `hudCaption` with no `.tracking(OS.Font.captionTracking)`, although `DESIGN.md:121` specifies +0.2; only `DemoBadge` applies tracking (`SharedViews.swift:57`). Chips/timestamps use the raw font. Additionally, workbench views use `.secondary`/`.primary` (e.g. `OverviewView.swift:48`, `DevicesAppsView.swift:109`) instead of `OS.Color.Text.*`, so the token layer is not the single source. Fix: apply tracking at the `hudCaption` construction or add a `caption()` modifier, and replace raw semantic styles with tokens.

### HUD behavior / edge pill

- **P2-11 — Auto-expansion only considers `.error`/`.action` notices, not urgent/warning ones.** `NotchHUDView.swift:246-255` filters `[.error, .action]`; `DESIGN.md:344` says “有 urgent Notice”. A warning-level notice for a <12 h app never auto-expands. `automaticKeys` also grows for the app lifetime (reset only on demo switch, line 36) and the 4-s `autoTask` is not cancelled by the resting-button click path (line 67-74 cancels only `hoverTask`). Fix: include `kind == .warning` when the associated level is urgent, prune `automaticKeys` on notice expiry, and cancel both tasks from every collapse/expand path.
- **P2-12 — Edge-pill double-click also toggles the detail popover; no anchored arrow/Esc close.** `EdgePillHUDView.swift:71` adds a simultaneous double-tap while the ring’s single-tap button (`96-101`) toggles `selected`; a double-click therefore toggles details on, off, then opens the workbench. The details view (`147-184`) is a plain card, not an anchored popover with an arrow (`DESIGN.md:410`), and Esc does not close it. Fix: use a real `.popover(item:)` anchored to the ring (or suppress the single-tap when a double-tap is recognized) and add an Esc handler.
- **P2-13 — Default dock position is 2/3, not the specified 1/3.** `RootStore.swift:139` defaults `dockPosition` to `2.0 / 3.0`; `DESIGN.md:397` says “默认屏幕 1/3 高度”. Fix: default `1.0 / 3.0`.
- **P2-14 — Offline devices lose their countdown in the HUD and lack the specified offline treatment in the workbench.** `NotchHUDView.swift:211-213` prints “离线” instead of the countdown; `DevicesAppsView.swift:99,113-132` never applies the 0.6 opacity or “最后在线 … 前” header from `DESIGN.md:530`. The spec explicitly says the countdown must continue offline. Fix: always show the countdown (optionally prefixed with `wifi.slash`), and add opacity/last-seen text based on `device.lastSeenAt`.
- **P2-15 — Watch companion app is modeled/rendered as an independent watch app; there is no renewal path and no merge into the iPhone row.** `Sources/OmniSignCore/Demo/DemoDataProvider.swift:41-46` creates `FocusTimer` and `FocusTimer.watch` as separate `SignedApp`s; `DevicesAppsView.swift:119-127` shows the watch card and `170-177` hides the renew button for watch, while `161` only prints “随 iPhone 部署”. `RootStore.swift:391-397` renews by `app.platform`, so a watch-platform app would target the watch device rather than its companion iPhone. Fix: key companion apps by `isWatchCompanion` + companion device ID, show them inside the iPhone card with the `applewatch` suffix and “随 iPhone 部署”, and map renewal to the phone.
- **P2-16 — `.inspector` is attached inside the workbench’s outer `ScrollView`.** `WorkbenchView.swift:53-69` wraps every non-Settings section in a `ScrollView`; `DevicesAppsView.swift:75-81` attaches `.inspector` to a view inside that scroll content. On macOS 14 the inspector is a window-level trailing column; nesting it inside scrolling content risks clipping/incorrect width and a scrollbar conflict. Fix: hoist the inspector to the `NavigationSplitView` detail level (or WorkbenchView) and pass the selected app ID up.
- **P2-17 — “添加 App…” is a flat form, not the specified 3-step flow; `NSOpenPanel.runModal()` blocks the main actor.** `DevicesAppsView.swift:266-310` collects name/bundle/scheme/path in one sheet, with no scheme discovery, device selection, duplicate detection, or bundle-ID validation; `289` calls `runModal()` synchronously. `DESIGN.md:501` asks for project → scheme → target-device steps. Fix: use `beginSheetModal(for:)`/`begin` async, add the three steps (or at least a device picker and duplicate guard), and validate the bundle ID.
- **P2-18 — `ProfileInspector` draft is captured once and can go stale.** `DevicesAppsView.swift:201-207` initializes `_draft` from `app`; `.id(app.id)` (`77`) recreates only when the app ID changes, not when the same app’s project path/scheme changes after a save or a scheduler update. Clicking “保存” after an external update writes the stale draft back. Fix: sync `draft` in `.onChange(of: app)` (or use a binding to the live snapshot) and track dirty state.

### Workbench

- **P2-19 — Renewal queue/timeline has spec gaps.** `RenewalLogsView.swift:14-23` includes terminal `.failed` jobs with no `nextRetryAt` forever (the queue should show current/waiting/backoff only); `46-48` groups by date but never labels “今天/昨天” (`DESIGN.md:552`); `116-129` sends `.blocked(.quotaExceeded)` to the generic “立即重试” action, which cannot resolve a quota block; per-stage hover durations from `DESIGN.md:547` are not implemented. Fix: filter terminal failures, add localized day labels, map quota blocks to a “处理” action, and add per-dot `.help` with elapsed time.
- **P2-20 — Environment Doctor stagger/empty flash and missing check coverage.** `EnvironmentDoctorView.swift:29-38` resets `visibleChecks = []` and re-staggers on every `store.diagnostics` identity change (including `checkedAt` refreshes), so the card can flash empty every re-check; `24-27` groups omit the `devicectl` row and the four-row Xcode group from `DESIGN.md:562` (the Core `DiagnosticCheck.ID` lacks `devicectl`, so this is partly a Core contract issue). Fix: stagger only when the set of IDs changes, keep the previous rows during refresh; add `devicectl` to the Core ID enum or document the deviation.
- **P2-21 — Overview tiles and empty state drift from the spec.** `OverviewView.swift:22-30` uses 34-pt `ringValueLarge` for every tile (spec: 28 pt for the shortest value), has no 3/4 quota ring (`DESIGN.md:490`), and omits the threshold in the “下次检查” detail; `94-103` appends `ContentUnavailableView` below all populated sections when `devices.isEmpty`, instead of the specified replacing empty state. Fix: add a compact value style/quota ring, include “阈值 48h”, and early-return the empty state when there are no devices.
- **P2-22 — Workbench material/search/settings-window polish.** `WorkbenchView.swift:32-47` places `VisualEffectView(material: .sidebar)` behind a `.listStyle(.sidebar)` List that may paint its own opaque background (verify in both appearances); `OmniSignApp.swift:39-42` sizes the Settings window by width only (no height/content min), so the tab content can be clipped; the toolbar search field (`WorkbenchView.swift:79-90`) has a 220-pt minimum and can overflow at the 1040-pt minimum window. Fix: use `.scrollContentBackground(.hidden)`/a matched sidebar background, set a reasonable Settings frame, and let the search field flex with a smaller minimum.
- **P2-23 — Onboarding can be dismissed as “finished” and lacks the specified inspection/step chrome.** `WorkbenchView.swift:95-100` sets `finishedOnboarding = true` in `onDismiss`, so pressing Esc/clicking outside permanently skips all three steps; `115-155` never calls `store.inspect()` for step 1 (if diagnostics are empty it sits on “正在读取环境…”), has no step dots, and no interactive HUD previews from `DESIGN.md:728-738`. Fix: use `.interactiveDismissDisabled()` and gate “完成” on the final step; trigger `inspect()` on step 1; add step dots and preview cards.
- **P2-24 — Menu bar menu is only a subset of §5.7.** `OmniSignApp.swift:139-163` has no per-device rows, no “设置…”, no ⌘R on “立即全部续签”, no aggregate color dot, and no renewing percentage next to the icon. Fix: add the device rows from `snapshot.devices`/`placements`, a `SettingsLink`, the shortcut, and a custom menu-bar label with a level-tinted dot.

### State / formatting / shared components

- **P2-25 — Unbounded session state and an untracked quota task.** `RootStore.swift:102-104` keeps `transientNotices`, `dismissed`, and `seenJobs` for the app lifetime; `409` inserts a UUID per dismissed notice and never prunes; `349-357` spawns an untracked `Task` per refresh. `tearDown()` (`278-308`) does not reset `isSwitching`, and a cancelled `transition` can remain non-nil because the cancellation guard at line 225 returns before `transition = nil` at line 229. Fix: prune expired notices/old job IDs, cap `dismissed`, track/await quota tasks, reset `isSwitching` and `transition` in `tearDown`.
- **P2-26 — `placements(for:)` includes apps with no expiration for that device.** `RootStore.swift:200-202` maps every app of the platform through `placement`, even when `deviceExpirations[device.id] == nil`; the device card then shows an app row with “—” expiry (and the watch card shows a companion app as if installed). Fix: filter by `deviceExpirations` when present, or return an explicit `isInstalled` flag and render “未安装”.
- **P2-27 — Locale-dependent formatting and awkward retry labels.** `Formatting.swift:27-29` uses `.shortened` clock (12-hour in en_US) while the spec shows 24-hour `12:45`; `SettingsView.swift:77-79` renders 30 s/1 min retry options via `Formatting.countdown` as “0 分 30 秒” / “1 分 00 秒” instead of “30s/1m”. Fix: use a fixed `HH:mm` formatter (or locale-aware but documented) and dedicated retry labels.
- **P2-28 — Retry settings are not kept internally consistent.** `SettingsView.swift:67-80`: changing `maxAttempts` does not resize `retryDelays`, and a persisted initial delay not in `[30, 60, 120, 300]` has no matching Picker tag (blank selection). `SettingsView.swift:56-63` also adds a 10-minute interval not in `DESIGN.md:597`. Fix: resize/trim `retryDelays` when `maxAttempts` changes, include the current value as a tag, and align the interval options with the spec (or document the extra option).
- **P2-29 — Shared component layer is incomplete: no hover cards, no `PrimaryButton`/`StatusDot`, incomplete press feedback.** `SharedViews.swift:81-107` `WorkbenchCard` never uses `Surface.cardHover`/`shadow.cardHover` or `.onHover`, so the card hover transition in `DESIGN.md:523`/`646-655` is missing; HUD/workbench buttons rely on system styles and never apply `Motion.pressScale`/`Motion.press` (`Tokens.swift:119-120` is dead). `StatusDot`, `DeviceChip`, and `PrimaryButton` are not implemented as shared components; `StageProgress` substitutes for `StageStepper` but lacks per-stage hover durations. Fix: add a hover state to `WorkbenchCard`, implement a small `PrimaryButton` with the specified 0.96 scale/4% dim, and either add `StatusDot`/`DeviceChip` or document their inlining.

---

## What is already correct

- `NSPanel` is genuinely non-activating: `.nonactivatingPanel`, `canBecomeMain = false`, `hidesOnDeactivate = false`, `orderFrontRegardless()`, `.statusBar` level in notch mode, `.fullScreenAuxiliary` + `.canJoinAllSpaces` (`HUDPanelController.swift:5-7,44-45,68-77,159-164`). It does not steal focus or app activation.
- `HealthLevel` (`Sources/OmniSignCore/Models/HealthLevel.swift:3-7`) is ordered `unknown < healthy < warning < renewing < urgent < failed`, so `RootStore.health(at:)`’s `.max()` exactly implements the required `failed > urgent > renewing > warning > healthy > unknown` aggregation. `healthLevel(...)` remains the single decision function; the app only maps colors via `HealthPresentation`.
- Token hex values, spacing, radii, typography sizes, motion constants, and HUD dimensions largely match `DESIGN.md` §2/§6; no literal `#RRGGBB`/`Color(red:)` exists outside `Design/`. The HUD is forced dark; `VisualEffectView` sets `state = .active` as required.
- Swift 6 isolation is broadly sound: `RootStore` and `HUDPanelController` are `@MainActor @Observable`; the scheduler/persistence are actors; no `Process()` is invoked directly in `OmniSignApp`; no `Task.detached` or `@unchecked Sendable` was found.
- Edge-pill dragging implements velocity projection, rubber-banding, snap springs, edge switching, normalized position persistence, and multi-screen hit testing; notch fallback geometry uses 168×28/184×30 as specified.
- `BreathingGlow` respects Reduce Motion by freezing at `base + amplitude/2`, `CountdownRing` freezes the renewing spin to a 3/4 arc under Reduce Motion, `WorkbenchCard`/`VisualEffectView` honor Reduce Transparency, and countdown fonts include `.monospacedDigit()`.

## Verification limits

- Read-only static review; no runtime UI/AppKit event-loop testing was possible. `Window` launch behavior (P1-6) and first-mouse behavior (P1-1) should be confirmed on a machine with an external display and a non-key app frontmost.
- The app target was built successfully, but `Sources/OmniSignCore/` was being edited by another agent in parallel; the build result reflects the tree at review time.
- No `.swift` file under `Sources/OmniSignApp/` or `Sources/OmniSignCore/` was modified by this review. Only this report was written.

*End of report.*
