# OmniSign 设计规范（DESIGN.md）

> 版本：v1.0 · 面向实施方：Codex / DeepSeek Harness
> 配套：`ARCHITECTURE.md`（数据模型、状态机、`Notice` 契约）
> 设计来源：`jazzenchen/agent-hud-open` 的交互范式（刘海 HUD / 边缘胶囊 / 呼吸光 / 悬停展开 / 可操作卡片）+ Apple HIG 与 WWDC "Designing Fluid Interfaces"（临界阻尼弹簧、可中断、速度投射、材质、光学排版、无障碍降级）。

---

## 0. 设计原则

| # | 原则 | 落地含义 |
|---|---|---|
| 1 | **一眼即知（Glanceable）** | 静止态 HUD 只用一个颜色 + 一个数字回答"最危险的那个还剩多久"。不需要读文字。 |
| 2 | **安静直到需要（Calm until it matters）** | 健康时呼吸光几乎不可见；只有 Amber / Coral 才有存在感；Cyan 只在"正在工作"时出现。 |
| 3 | **每个提示都能点（Actionable）** | 任何警告卡片都至少带一个按钮。没有"仅告知"的红色。 |
| 4 | **跟手（Direct & Interruptible）** | 所有动画可被新手势打断并从当前呈现值继续，不排队、不回弹到起点。 |
| 5 | **原生而非仿制** | 只用系统材质、SF Pro / SF Mono、SF Symbols。不引入自定义字体或位图。 |
| 6 | **降级优雅** | Reduce Motion / Reduce Transparency / Increase Contrast 下的每个组件都有明确替代表现（§8）。 |

---

## 1. 状态语义（全局唯一来源）

所有 surface 的颜色、图标、文案都从**一个函数**推导，禁止各视图自行判断。

```swift
enum HealthLevel: Int, Comparable { case healthy, warning, urgent, renewing, failed, unknown }

// 输入：SignedApp 剩余时间 + 最近 RenewalJob 状态
func healthLevel(remaining: TimeInterval?, job: RenewalJobState?) -> HealthLevel
```

判定优先级（从高到低，命中即返回）：

| 优先级 | 条件 | Level | 颜色 Token | SF Symbol | 呼吸 |
|---|---|---|---|---|---|
| 1 | job == `.running` | `renewing` | `status.renewing` (Cyan) | `arrow.triangle.2.circlepath` | 脉冲 1.2s |
| 2 | job == `.failed` / `.blocked` 或 remaining ≤ 0 | `failed` | `status.urgent` (Coral) | `exclamationmark.triangle.fill` | 1.6s 强呼吸 |
| 3 | remaining < 12h | `urgent` | `status.urgent` (Coral) | `clock.badge.exclamationmark` | 1.6s 强呼吸 |
| 4 | remaining < 48h | `warning` | `status.warning` (Amber) | `clock` | 2.8s 中呼吸 |
| 5 | remaining ≥ 48h | `healthy` | `status.healthy` (Emerald) | `checkmark.seal.fill` | 4.0s 极弱呼吸 |
| 6 | 无数据 | `unknown` | `status.neutral` (Gray) | `questionmark.circle` | 无 |

**聚合规则（HUD 用）**：

- 全局颜色 = 所有 App 中**最严重**的 level，但 `renewing` 只在"没有任何 failed/urgent"时胜出（正在续签不能掩盖另一个即将过期的 App）。
  - 即：`failed > urgent > renewing > warning > healthy > unknown`。
- 全局数字 = **最短剩余时间**（排除正在续签的那一个）。

阈值 48h / 12h 读取 `RenewalPolicy.renewalThreshold` / `urgentThreshold`，用户在设置里改了，颜色也必须跟着变。

---

## 2. Design Tokens

所有 token 放在 `Sources/OmniSignApp/Design/Tokens.swift`，以 `enum OS { enum Color, Font, Space, Radius, Motion }` 命名空间组织。**视图中禁止出现字面颜色值或魔法数字**（`0` 与 `1` 除外）。

### 2.1 颜色

使用动态 `NSColor(name:dynamicProvider:)` 构造，light / dark 两套值，SwiftUI 侧用 `Color(nsColor:)` 包装。

#### 状态色（核心）

| Token | Light | Dark | 用途 |
|---|---|---|---|
| `status.healthy` | `#12A150` | `#30D158` | Emerald：全部 > 48h |
| `status.warning` | `#C77700` | `#FFB340` | Amber：< 48h |
| `status.urgent` | `#E5484D` | `#FF6961` | Coral：< 12h / 失败 |
| `status.renewing` | `#0A8FB8` | `#5AD8FF` | Cyan：续签中 |
| `status.neutral` | `#8E8E93` | `#98989D` | 未知 / 随附 / 禁用 |

Light 值整体比 Dark 更深一档，保证在白色 `.ultraThinMaterial` 上文字对比度 ≥ 4.5:1（状态色作为文字时）、≥ 3:1（作为图形/环时）。

#### 光晕色（Glow，只用于呼吸光与阴影，不用于文字）

| Token | 定义 |
|---|---|
| `glow.healthy` | `status.healthy` @ opacity 0.45 |
| `glow.warning` | `status.warning` @ 0.55 |
| `glow.urgent` | `status.urgent` @ 0.65 |
| `glow.renewing` | `status.renewing` @ 0.60 |

#### 表面与文字

| Token | Light | Dark | 说明 |
|---|---|---|---|
| `surface.hud` | `#000000` @ 0.88 | `#000000` @ 0.88 | 刘海 HUD 始终为黑，与物理刘海融为一体（两种外观相同） |
| `surface.hudExpanded` | `.hudWindow` 材质 + `#000` @ 0.55 叠层 | 同左 | 展开卡片 |
| `surface.pill` | `.hudWindow` 材质 | `.hudWindow` 材质 | 边缘胶囊 |
| `surface.card` | `#FFFFFF` @ 0.72 | `#FFFFFF` @ 0.06 | 主控台卡片（叠在窗口材质上） |
| `surface.cardHover` | `#FFFFFF` @ 0.90 | `#FFFFFF` @ 0.10 | — |
| `surface.inset` | `#000000` @ 0.04 | `#FFFFFF` @ 0.04 | 输入框 / 代码块 / 日志 |
| `stroke.hairline` | `#000000` @ 0.08 | `#FFFFFF` @ 0.10 | 0.5pt 描边 |
| `stroke.hudEdge` | `#FFFFFF` @ 0.10 | `#FFFFFF` @ 0.10 | HUD 内描边，形成玻璃边缘 |
| `text.primary` | `.labelColor` | `.labelColor` | 系统语义色 |
| `text.secondary` | `.secondaryLabelColor` | — | — |
| `text.tertiary` | `.tertiaryLabelColor` | — | — |
| `text.onHUD` | `#FFFFFF` @ 0.95 | 同左 | HUD 文字（HUD 永远是深色底） |
| `text.onHUDSecondary` | `#FFFFFF` @ 0.60 | 同左 | — |
| `accent` | `.controlAccentColor` | — | 跟随系统强调色；主按钮 |

> HUD（刘海 / 胶囊 / 展开卡片）**永远是深色**，不随系统外观切换——它紧贴物理刘海，任何浅色都会暴露刘海边界。主控台跟随系统外观。

#### 设备平台色（仅用于小面积标识）

| Token | 值 | 用途 |
|---|---|---|
| `platform.iPhone` | `#0A84FF` | 设备 chip 左侧色点 |
| `platform.iPad` | `#BF5AF2` | — |
| `platform.watch` | `#FF9F0A` | — |

平台色**不与状态色竞争**：只作 6pt 圆点或图标描边，绝不填充大面积。

### 2.2 字体

| Token | 规格 | 用途 |
|---|---|---|
| `font.hudCountdown` | SF Mono, 13pt, `.semibold`, `.monospacedDigit()` | 刘海 HUD 静止态数字 |
| `font.hudTitle` | SF Pro Text, 13pt, `.semibold` | 展开卡片标题 |
| `font.hudBody` | SF Pro Text, 12pt, `.regular` | 展开卡片正文 |
| `font.hudCaption` | SF Pro Text, 11pt, `.medium`, tracking +0.2 | chip 标签、DEMO 徽标 |
| `font.ringValue` | SF Mono, 15pt, `.semibold`, `.monospacedDigit()` | 倒计时环中心（主控台卡片） |
| `font.ringValueLarge` | SF Pro Rounded, 34pt, `.bold`, `.monospacedDigit()` | 概览页最大倒计时 |
| `font.largeTitle` | SF Pro Display, 26pt, `.bold` | 页面标题 |
| `font.title` | SF Pro Display, 20pt, `.semibold` | 区块标题 |
| `font.headline` | SF Pro Text, 13pt, `.semibold` | 卡片标题 |
| `font.body` | SF Pro Text, 13pt, `.regular` | 正文 |
| `font.callout` | SF Pro Text, 12pt, `.regular` | 辅助说明 |
| `font.caption` | SF Pro Text, 11pt, `.regular` | 时间戳、元数据 |
| `font.mono` | SF Mono, 11pt, `.regular` | 日志、命令、UDID |

规则：

- **所有会跳动的数字**（倒计时、进度百分比、配额 3/3）必须 `.monospacedDigit()`，否则每秒宽度抖动。
- SwiftUI 实现：`.font(.system(size: 13, weight: .semibold, design: .monospaced))` 用于 SF Mono；`.system(size:weight:design: .rounded)` 用于 Rounded。不打包字体文件。
- 支持 Dynamic Type 并非 macOS 惯例；主控台尊重系统"文字大小"偏好即可（macOS 14+ 的 sidebar 尺寸设置），HUD 尺寸固定。

#### 倒计时格式化（`Formatting.swift`）

| 剩余 | 格式（HUD 静止） | 格式（卡片） |
|---|---|---|
| ≥ 48h | `5d` | `5 天 3 小时` |
| 24h–48h | `28h` | `1 天 4 小时` |
| 1h–24h | `6h` | `6 小时 12 分` |
| < 1h | `42m` | `42 分 08 秒`（秒级跳动） |
| ≤ 0 | `过期` | `已过期 · 需立即续签` |
| 续签中 | `42%` | `安装中 · 42%` |

刷新频率：剩余 ≥ 1h 时每 30s 刷新，< 1h 每 1s 刷新。用 `TimelineView(.periodic(from:by:))` 而非 `Timer`。

### 2.3 间距（4pt 网格）

| Token | 值 |
|---|---|
| `space.xxs` | 2 |
| `space.xs` | 4 |
| `space.s` | 8 |
| `space.m` | 12 |
| `space.l` | 16 |
| `space.xl` | 20 |
| `space.xxl` | 24 |
| `space.xxxl` | 32 |
| `space.section` | 40 |

### 2.4 圆角

一律用 `RoundedRectangle(cornerRadius:style: .continuous)`（连续曲率，Apple 风格）。

| Token | 值 | 用途 |
|---|---|---|
| `radius.xs` | 4 | 徽标、代码 inline |
| `radius.s` | 6 | chip、小按钮 |
| `radius.m` | 10 | 输入框、列表行 |
| `radius.l` | 14 | 卡片 |
| `radius.xl` | 20 | 展开 HUD 卡片 |
| `radius.notchBottom` | 12 | 刘海 HUD 底部圆角（顶部直角贴屏幕边缘） |
| `radius.pill` | `height / 2` | 胶囊 |

**同心圆角**：嵌套元素圆角 = 外层圆角 − 内边距。例如展开 HUD（20）内 12pt 内边距的 chip 圆角 = 8。实现成 `OS.Radius.concentric(outer:padding:)` 函数，不手算。

### 2.5 阴影与材质

| Token | 规格 |
|---|---|
| `shadow.hud` | `color: .black @0.35, radius: 18, y: 8` |
| `shadow.card` | Light: `.black @0.06, radius: 8, y: 2`；Dark: 无阴影，改用 `stroke.hairline` |
| `shadow.cardHover` | Light: `.black @0.10, radius: 14, y: 6` |
| `material.hud` | `NSVisualEffectView.material = .hudWindow`, `blendingMode = .behindWindow`, `state = .active` |
| `material.sidebar` | `.sidebar`（`NavigationSplitView` 默认）|
| `material.workbench` | 窗口背景 `.underWindowBackground`；卡片区 `.ultraThinMaterial` |
| `material.popover` | `.popover` |

`NSVisualEffectView` 必须设置 `state = .active`，否则 HUD 面板（非 key window）的模糊会在失去焦点后变灰。

### 2.6 动效（Motion）

#### 弹簧参数

| Token | SwiftUI | 用途 |
|---|---|---|
| `motion.hudExpand` | `.spring(response: 0.32, dampingFraction: 0.92)` | 刘海/胶囊 悬停展开、收起 |
| `motion.snap` | `.spring(response: 0.38, dampingFraction: 0.86)` | 胶囊释放后吸附边缘（允许极轻微过冲，传达"磁吸"） |
| `motion.interactive` | `.interactiveSpring(response: 0.18, dampingFraction: 0.88)` | 拖拽跟手中 |
| `motion.content` | `.spring(response: 0.28, dampingFraction: 1.0)` | 内容切换、列表重排 |
| `motion.toastIn` | `.spring(response: 0.42, dampingFraction: 0.82)` | Toast 卡片入场 |
| `motion.toastOut` | `.easeIn(duration: 0.18)` | Toast 离场（离场要快且不弹） |
| `motion.ring` | `.spring(response: 0.6, dampingFraction: 1.0)` | 倒计时环/进度环数值变化 |
| `motion.press` | `.spring(response: 0.2, dampingFraction: 0.7)` + scale 0.96 | 按钮按下 |

原则：

- **dampingFraction ≥ 0.86 用于空间移动**（窗口、面板），只有"磁吸 / 弹入卡片"这种需要物理感的地方允许 0.82–0.86。
- **禁止 `.easeInOut` 用于可中断交互**——它在中途被打断会产生速度断崖。只有不可交互的离场才用 ease。
- AppKit 层（`NSPanel` 帧动画）用 `NSAnimationContext` + `CASpringAnimation`，参数换算：`stiffness = (2π / response)²`，`damping = 4π · dampingFraction / response`，`mass = 1`。`HUDAnimator` 封装此换算。
  - `response 0.32, ζ 0.92` → stiffness ≈ 385.5，damping ≈ 36.1。

#### 呼吸光（Breathing Glow）

```
opacity(t) = base + amplitude · (1 − cos(2π t / period)) / 2
```

| Level | period | base | amplitude | blur 半径 |
|---|---|---|---|---|
| healthy | 4.0s | 0.10 | 0.12 | 10 |
| warning | 2.8s | 0.25 | 0.30 | 14 |
| urgent / failed | 1.6s | 0.40 | 0.45 | 18 |
| renewing | 1.2s | 0.30 | 0.40 | 14 + 旋转渐变扫光 |

- 实现：`TimelineView(.animation(minimumInterval: 1/30))` 计算 opacity，**不要**用 `repeatForever` 动画（无法平滑切换 level，切换时会跳）。切换 level 时，在 0.4s 内对 `base/amplitude/period` 做插值。
- 30fps 足够；HUD 空闲时 CPU 占用目标 < 1%。窗口被遮挡（`NSWindow.occlusionState` 不含 `.visible`）时暂停 TimelineView。
- 光晕形状：刘海 HUD 下沿的 2pt 发光线 + 同色 blur 阴影向下溢出（看起来像刘海底部在发光）；胶囊为外圈 1.5pt 描边 + blur。

#### 速度投射（Velocity Projection，胶囊拖拽）

```swift
// UIScrollView.DecelerationRate.normal 的等价值
func project(_ velocity: CGFloat, decelerationRate: CGFloat = 0.998) -> CGFloat {
    (velocity / 1000) * decelerationRate / (1 - decelerationRate)
}
// projectedPoint = releasePoint + project(velocity)  → 选最近的吸附锚点
```

#### 橡皮筋阻力（Rubber-band）

```swift
func rubberBand(_ offset: CGFloat, limit: CGFloat, c: CGFloat = 0.55) -> CGFloat {
    (1 - 1 / (offset * c / limit + 1)) * limit
}
```

超出屏幕可用区域（`NSScreen.visibleFrame`）的拖拽偏移经过此函数衰减，`limit = 40pt`。

---

## 3. Surface 1 — 刘海吸附模式（Notch HUD）

### 3.1 几何

**刘海检测**（macOS 12+）：

```swift
let screen = NSScreen.main!
let hasNotch = screen.safeAreaInsets.top > 0
let notchWidth: CGFloat = {
    guard let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea else { return 0 }
    return screen.frame.width - l.width - r.width
}()
let notchHeight = screen.safeAreaInsets.top    // 通常 32–38pt
```

| 状态 | 有刘海 | 无刘海（外接屏 / 老机型） |
|---|---|---|
| **静止 (Rest)** | 宽 = `notchWidth + 2×56`，高 = `notchHeight`；物理刘海两侧各伸出 56pt"耳朵" | 顶部居中 pill：宽 168，高 28，距菜单栏底部 6pt |
| **悬停预览 (Peek)** | 宽 +24，高 `notchHeight + 6`（≈ 2 帧确认悬停意图） | 宽 184，高 30 |
| **展开 (Expanded)** | 宽 380，高 `notchHeight + 196`（向下长出） | 宽 380，高 220 |

- 窗口 frame 永远是**展开态最大尺寸**（380 × 最大高度），内容用 SwiftUI 在内部做形变动画；鼠标穿透通过 `ignoresMouseEvents` 在非内容区域动态切换（见 §3.4）。这样避免 `NSPanel.setFrame` 动画与 SwiftUI 动画双重驱动产生的撕裂。
- 窗口顶边对齐 `screen.frame.maxY`（覆盖菜单栏区域），`level = .statusBar`（高于菜单栏）。
- 形状：顶部两个直角紧贴屏幕上沿，底部 `radius.notchBottom` 圆角；展开态底部圆角渐变到 `radius.xl`。顶部两侧外侧加 8pt 反向圆角"肩部"（concave shoulder），使 HUD 看起来是从刘海里长出来的，而不是贴上去的——这是 agent-hud 风格最关键的视觉细节。

### 3.2 静止态布局（Rest）

```
         ┌────── 物理刘海（黑色，不可绘制）──────┐
 ┌───────┤                                      ├───────┐
 │ ●  5d │                                      │ 📱📱⌚ │   ← 高度 = notchHeight
 └───────┴──────────────────────────────────────┴───────┘
   ╰─ 呼吸光沿 HUD 底边溢出（2pt 线 + 下溢 blur） ─╯
```

- **左耳**：8pt 状态圆点（颜色 = 聚合 level，带呼吸）+ 最短倒计时（`font.hudCountdown`）。续签中显示 12pt 旋转进度环 + 百分比。
- **右耳**：最多 3 个设备 glyph（SF Symbols `iphone`、`ipad`、`applewatch`，13pt），每个 glyph 着色为该设备最严重 level。超过 3 台 → `+N`。
- 耳内容 **垂直居中于刘海高度**，左右内边距 `space.m`。
- 无刘海时：pill 内左侧状态点 + 倒计时，右侧设备 glyph，中间 `space.s` 分隔。

### 3.3 展开态布局（Expanded，380 × ~196 内容区）

```
┌────────────────────────────────────────────────────────┐
│ [刘海区域，留空]                                         │
├────────────────────────────────────────────────────────┤
│  ╭─────╮   最短剩余  6 小时 12 分           [DEMO]      │
│  │ ◔6h │   FocusTimer · iPhone 16 Pro                  │
│  ╰─────╯   下次自动检查 12:45 · 阈值 48h                │
│                                                        │
│  ┌──────────┐ ┌──────────┐ ┌──────────┐                │
│  │📱 iPhone │ │📟 iPad   │ │⌚ Watch  │   ← 设备 chips  │
│  │ ● 6h  3/3│ │ ◌ 42%    │ │ 随 iPhone│                │
│  └──────────┘ └──────────┘ └──────────┘                │
│                                                        │
│  ▸ 正在续签 SketchBook · 安装中 ━━━━━━━░░░░ 42%         │
│                                                        │
│  [ ⟳ 立即全部续签 ]              [ 打开主控台 ⌘O ]       │
└────────────────────────────────────────────────────────┘
```

规格：

| 区块 | 规格 |
|---|---|
| 内边距 | 水平 `space.l`(16)，顶部紧接刘海下沿 `space.m`(12)，底部 `space.l` |
| 倒计时环 | 直径 44，线宽 4，轨道 `#FFF @0.12`，进度色 = level；中心 `font.ringValue` |
| 标题行 | `font.hudTitle`，`text.onHUD` |
| 副标题 | `font.hudBody`，`text.onHUDSecondary` |
| 设备 chip | 高 44，圆角 `concentric(20, 16) ≈ 10`，背景 `#FFF @0.08`，hover `@0.14`；左上平台色 6pt 点；第二行状态色文字 + 配额 `3/3`（`font.hudCaption`） |
| 进度行 | 仅当有 running job 时出现；高 18；`ProgressView` 线性，tint `status.renewing`；多于 1 个 → "正在续签 2 个 App" 并显示总进度 |
| 主按钮 | "立即全部续签"：高 28，填充 `accent`，白字 `font.hudCaption` semibold；续签进行中变为 "续签中…" 并 disabled |
| 次按钮 | "打开主控台"：高 28，`#FFF @0.10` 填充 |
| DEMO 徽标 | `status.renewing` 文字 + 描边，`radius.xs`，`font.hudCaption` 10pt |

内容入场：展开弹簧启动后 **60ms** 内容才开始淡入（opacity 0→1 + y 偏移 −6→0，`motion.content`），避免内容在形状还很小时被挤压。收起时内容先淡出（0.1s），再收形状。

### 3.4 交互

| 输入 | 行为 |
|---|---|
| 鼠标进入 HUD 静止区 | 立即进入 Peek（轻微变大，确认 hover 有效） |
| 持续悬停 **150ms** | 展开（`motion.hudExpand`）。150ms 防止鼠标划过菜单栏时误触发 |
| 鼠标离开展开区 | **350ms** 宽限期后收起（期间重新进入则取消收起）；宽限期内鼠标在 HUD 下方 24pt 的"缓冲带"不计为离开 |
| 点击静止态 | 直接展开（不等 150ms）；对触控板用户更友好 |
| 点击设备 chip | 主控台打开并定位到该设备 |
| `Esc`（展开时） | 收起 |
| 有 urgent Notice 且用户未交互 | 自动展开 4s 一次（每个 `dedupeKey` 只一次），之后回到静止态并保留更强呼吸 |
| 全屏 App 前台 | 保持可见（`.fullScreenAuxiliary`）；可在设置中选"全屏时隐藏" |

**鼠标穿透**：面板 frame 比可见形状大。用 `NSTrackingArea`（`.mouseMoved, .activeAlways, .inVisibleRect`）监听，命中测试使用当前形状路径；不在形状内时 `panel.ignoresMouseEvents = true`，否则 `false`。不能整体 ignore，否则拿不到 hover。

**可中断**：展开中途鼠标离开 → 弹簧直接以当前呈现值反向；不能等展开完成再收起。SwiftUI 的 `withAnimation(.spring)` 天然满足，前提是所有形变都由同一个 `@State isExpanded` 驱动。

### 3.5 Toast / 可操作卡片（Notch 模式）

Toast 从 HUD 下沿"滴落"出现，宽度 = 展开态宽 380，高度自适应（最小 56）。

```
┌───────────────────────────────────────────────────┐
│ ⚠︎  iPhone 未解锁，无线部署已挂起                   │
│    解锁后将自动继续，或现在重试            [重试]  │
└───────────────────────────────────────────────────┘
```

| 元素 | 规格 |
|---|---|
| 图标 | 16pt，颜色 = Notice.kind 对应状态色 |
| 标题 | `font.hudTitle` |
| 正文 | `font.hudBody`，最多 2 行，截断 |
| 动作按钮 | 最多 2 个，右侧对齐；高 24，`radius.s` |
| 左边 3pt 色条 | Notice.kind 颜色 |
| 停留 | info/success 4s；warning 8s；error/action **不自动消失**，需点击或执行动作 |
| 叠放 | 最多同时 2 张，新卡片推旧卡片下移 8pt 并缩至 0.96 + opacity 0.7；第 3 张起合并为"还有 N 条提醒" |
| 离场手势 | 向上轻扫（velocity > 300pt/s）或点击 × 关闭 |

文案模板（`Notice` → 中文，放在 `Formatting.swift`）：

| 场景 | 标题 | 正文 | 动作 |
|---|---|---|---|
| 设备锁屏 | iPhone 未解锁，无线部署已挂起 | 解锁后将自动继续 | `重试` |
| 设备重新上线 | 检测到设备重新上线 | 正在自动续签 2 个 App | `查看` |
| 续签成功 | SketchBook 已续签 | 有效期至 12月11日 14:02 | — |
| 进入警告 | HabitLoop 将在 28 小时后过期 | 已加入续签队列 | `立即续签` |
| 认证失效 | Apple ID 会话已过期 | 请在 Xcode › Settings › Accounts 重新登录 | `打开 Xcode` |
| 配额耗尽 | 本周 App ID 额度已用完 (10/10) | 12月7日 09:30 恢复 1 个名额 | `了解详情` |
| 3 App 上限 | iPad 已安装 3 个签名 App | 需要移除一个才能安装 Notes+ | `选择替换` |
| Developer Mode | iPad 未开启开发者模式 | 设置 › 隐私与安全性 › 开发者模式 | `查看步骤` |
| 重试耗尽 | FocusTimer 续签失败 6 次 | 最近错误：设备不可达 | `重试` `查看日志` |

文案规则：标题 ≤ 18 个汉字，说清"谁 + 发生了什么"；正文说"接下来会怎样 / 你要做什么"；动作用动词。不用"错误代码 65"这种开发者术语（放日志里）。

---

## 4. Surface 2 — 边缘悬浮胶囊模式（Simple Edge HUD）

### 4.1 几何

| 方向 | 静止尺寸 | 位置 |
|---|---|---|
| 竖向（吸附左/右边缘） | 宽 44，高 `12 + 设备数×40 + 12`（3 设备 = 144） | 距边缘 `space.s`(8)，垂直位置由用户拖拽决定，默认屏幕 1/3 高度 |
| 横向（吸附顶边） | 高 44，宽 `12 + 设备数×40 + 12` | 距菜单栏下沿 8；水平位置自由 |

- 形状：`Capsule`（`radius.pill`），`material.hud` + `stroke.hudEdge` 0.5pt + `shadow.hud`。
- 每个设备：直径 32 的**倒计时环**（线宽 3，轨道 `#FFF @0.15`），中心 SF Symbol 14pt（`iphone` / `ipad` / `applewatch`）。环的填充比例 = `remaining / 7d`，颜色 = 该设备最严重 level。
- 续签中：环变为 Cyan 不定进度旋转弧（90° 弧，1.0s/圈，`.linear`）——旋转是唯一允许线性曲线的地方。
- 外圈呼吸光：整个胶囊外描边按聚合 level 呼吸。

### 4.2 交互

| 输入 | 行为 |
|---|---|
| 悬停某个设备环 **300ms** | 旁侧弹出单行 tooltip（自定义，不用系统 `help`）：`iPhone 16 Pro · 最短 6 小时 · 3 个 App` |
| 点击设备环 | 弹出详情 popover（宽 300，`material.popover`，箭头指向该环）：设备名 + App 列表（每行：名字、倒计时、状态、单独续签按钮）+ 底部"打开主控台" |
| 拖拽胶囊 | 跟手（`motion.interactive`），超出可用区域施加橡皮筋 |
| 释放 | `projectedPoint = release + project(velocity)` → 选择最近锚点（左边缘 / 右边缘 / 顶边，以及该边上的投射位置），`motion.snap` 吸附；吸附到顶边时自动切换为横向布局（布局切换在吸附动画完成后 100ms 内交叉淡入完成） |
| 双击胶囊 | 打开主控台 |
| 右键 | 菜单：立即全部续签 / 切换到刘海模式 / 隐藏 HUD / 设置… |

**拖拽实现**：不要用 `isMovableByWindowBackground`（它没有速度信息也无法吸附），在 `HUDPanel` 中重写 `mouseDown/mouseDragged/mouseUp`，采样最近 5 个点（≤ 80ms 内）计算速度，自行 `setFrameOrigin`。吸附动画在 AppKit 层用 `CASpringAnimation`（参数见 §2.6）驱动 `NSWindow.frame`，或使用 `NSAnimationContext` + 每帧 `CADisplayLink`（macOS 14 `NSView.displayLink(target:selector:)`）手动求解弹簧。推荐后者：可中断（拖拽中再次按下立即停止弹簧，从当前位置接手）。

拖拽阈值：移动 < 3pt 视为点击。

**持久化**：吸附边 + 沿边归一化位置（0…1）存 `settings.json`，换屏幕分辨率仍能落在合理位置。

**多屏**：拖拽可以跨屏；释放时以 `NSScreen.screens` 中包含投射点的那块屏为准。

### 4.3 Toast（胶囊模式）

从胶囊朝屏幕内侧方向弹出（贴左边 → 向右弹出），宽 320，其余规格同 §3.5。

---

## 5. Surface 3 — 主控台窗口（Main Workbench）

### 5.1 窗口骨架

```
┌─────────────────────────────────────────────────────────────────────────┐
│ ● ● ●                                         ⟳ 全部续签   ⌕   [DEMO] │ ← 统一工具栏
├──────────────┬──────────────────────────────────────────────────────────┤
│  OmniSign    │                                                          │
│              │                    内容区（detail）                       │
│  概览         │                                                          │
│  设备与 App   │                                                          │
│  续签队列     │                                                          │
│  环境诊断  ⚠︎ │                                                          │
│  日志         │                                                          │
│ ──────────── │                                                          │
│  设置         │                                                          │
│              │                                                          │
│ ╭──────────╮ │                                                          │
│ │● 全部健康 │ │ ← 侧栏底部状态卡（与 HUD 同源）                            │
│ ╰──────────╯ │                                                          │
└──────────────┴──────────────────────────────────────────────────────────┘
```

| 项 | 规格 |
|---|---|
| 窗口 | 默认 1240×820，最小 1040×720；`.windowStyle(.hiddenTitleBar)`、`.windowToolbarStyle(.unified(showsTitle: false))` |
| 结构 | `NavigationSplitView(columnVisibility:)`，sidebar 宽 220（min 200, max 280） |
| 侧栏材质 | 系统 `.sidebar`（`NavigationSplitView` 默认即为半透明）；底部状态卡用 `.ultraThinMaterial` + `radius.l` |
| 侧栏项 | SF Symbols：`square.grid.2x2`(概览)、`iphone.gen3`(设备与 App)、`list.bullet.rectangle`(续签队列)、`stethoscope`(环境诊断)、`doc.text.magnifyingglass`(日志)、`gearshape`(设置) |
| 侧栏徽标 | 环境诊断有 fail → 红色数字徽标；续签队列有 running → Cyan 数字 |
| 内容区背景 | `material.workbench`；内容最大宽 1080，居中，水平内边距 `space.xxxl` |
| 键盘 | ⌘1–⌘6 切换分区；⌘R 全部续签；⌘, 设置；⌘L 日志；⌘F 搜索 |

### 5.2 概览（Overview）

自上而下：

**A. 架构流图（Hero，高 220）** —— 对应 ARCHITECTURE 的三层图，但是活的：

```
 ┌──────────────┐        ┌────────────────────────────┐        ┌───────────────┐
 │  💻 Mac       │ ─────▶ │  统一自动续签服务             │ ─────▶ │ 📱 iPhone  6h  │
 │  Xcode 16.2  │  ···   │  签名检测 · 定时续签          │  ···   │ 📟 iPad   42%  │
 │  Personal    │        │  无线部署 · 失败重试          │        │ ⌚ Watch  随附 │
 │  Team ✓      │        │  下次检查 12:45              │        └───────────────┘
 └──────────────┘        └────────────────────────────┘
```

- 三个节点为 `surface.card` 卡片，`radius.l`。
- 连线：2pt 虚线（dash 4/6），颜色 `stroke.hairline`；**有 job running 时**，从服务节点到对应设备的连线上有一个 6pt Cyan 光点以 1.4s 周期沿线流动（`dashPhase` 动画），暗示"数据正在流过去"。
- 设备节点每行着色为其 level。
- 服务节点中心显示一个小型阶段指示：`resolving → provisioning → signing → installing → verifying`，当前阶段高亮。

**B. 关键指标行（4 个 Stat Tile，等宽，高 96）**

| Tile | 主值 | 副文字 |
|---|---|---|
| 最短剩余 | `6h 12m`（`font.ringValueLarge` 缩至 28pt，level 色） | FocusTimer · iPhone |
| 管理中 | `5 App / 3 设备` | 1 个随附 watchOS |
| 本周 App ID | `4 / 10`（附 3/4 圆环） | 12月7日 恢复 1 个 |
| 下次检查 | `12:45` | 每 15 分钟 · 阈值 48h |

**C. 即将过期（列表，最多 5 行）**：按剩余升序，每行右侧 `立即续签` 按钮。

**D. 最近活动（时间线，最近 6 条）**：同 §5.4 的行样式。

空状态（无设备）：居中插图（SF Symbol `iphone.and.arrow.forward` 48pt，`text.tertiary`）+ "连接一台设备开始" + 两个按钮"打开环境诊断" / "试试演示模式"。

### 5.3 设备与 App（Devices & Apps）

- 顶部分段控件：`全部 | iPhone | iPad | Watch`，右侧搜索框 + "添加 App…"（打开 `.xcodeproj/.xcworkspace` 选择器 → scheme 选择 → 目标设备选择三步 sheet）。
- **设备卡片**（`LazyVGrid(columns: [.adaptive(minimum: 320, maximum: 420)], spacing: 16)`）：

```
┌─────────────────────────────────────────────┐
│ 📱 iPhone 16 Pro            ● 无线  iOS 18.2 │
│    小林的 iPhone · 3/3 App                   │
├─────────────────────────────────────────────┤
│  ╭───╮ OmniDemo          5 天 3 小时    ⋯    │
│  │◕  │ com.x.omnidemo    v1.2 · 已验证        │
│  ╰───╯                                      │
│  ╭───╮ HabitLoop         1 天 4 小时   [续签] │
│  │◑  │ ...                                  │
│  ╰───╯                                      │
│  ╭───╮ FocusTimer ⌚     6 小时 12 分  [续签] │
│  │◔  │ 含 watchOS App · 随 iPhone 部署        │
│  ╰───╯                                      │
└─────────────────────────────────────────────┘
```

| 元素 | 规格 |
|---|---|
| 卡片 | `surface.card`，`radius.l`，内边距 `space.l`，hover → `surface.cardHover` + `shadow.cardHover`，`motion.content` |
| 卡片头 | 设备 SF Symbol 20pt + `font.headline`；右侧连接状态点（无线 = `wifi` 图标，有线 = `cable.connector`）+ OS 版本 `font.caption` |
| 配额 `3/3` | 达上限时 `status.warning` 色 |
| App 行 | 高 56；倒计时环 直径 36 线宽 3.5；名称 `font.body` semibold；bundle id `font.mono` `text.tertiary` |
| 环填充 | `remaining / 7d`，从 12 点钟顺时针；健康时满环 > 71%（5 天） |
| 行动作 | hover 出现 `续签`（warning/urgent 时常驻）；`⋯` 菜单：立即续签 / 在 Finder 显示项目 / 查看 profile / 从管理中移除 |
| Watch 行 | 名称后附 `applewatch` 12pt 图标；副标题"含 watchOS App · 随 iPhone 部署"；Watch 设备卡片中的同名 App 显示"随附"状态（`status.neutral`），并提供"跳到 iPhone"链接 |
| 离线设备 | 卡片整体 opacity 0.6；头部显示"离线 · 最后在线 2 小时前"；仍显示倒计时（倒计时不因离线停止，这是用户最需要知道的） |

**App 详情（点击 App 行 → 右侧 inspector，宽 320）**：Profile 信息（名称、UUID、TeamID、创建/过期时间、Entitlements 折叠列表、ProvisionedDevices 数）+ 最近 5 次续签记录 + 项目路径/Scheme/Configuration（可编辑）。

### 5.4 续签队列与日志（Renewal Timeline & Retry Log）

两栏：左 **队列**（当前 + 等待 + 退避中），右 **时间线**（历史）。

**队列行**：

```
⟳  SketchBook → iPad Pro       installing ━━━━━━░░░  42%   [取消]
◷  HabitLoop  → iPhone 16 Pro  等待中 · 第 2 位                [↑]
⏳  FocusTimer → iPhone 16 Pro  第 3 次重试 · 01:52 后         [立即重试]
⛔︎  Notes+     → iPad Pro       已阻塞 · 达到 3 App 上限        [处理]
```

- 运行中行显示**六阶段步进器**（6 个 6pt 点 + 连线，已完成 = level 色实心，当前 = Cyan 脉冲，未来 = 空心），hover 显示每阶段耗时。
- 退避倒计时 `font.mono` 秒级跳动。

**时间线**：

- 按日分组（"今天" / "昨天" / 日期），竖线时间轴，节点 8pt 圆点（level 色）。
- 每项：时间（`font.mono` 11pt）+ 事件一句话 + 耗时；失败项可展开显示归类后的错误提示 + "查看原始输出"（展开 `surface.inset` 代码块，`font.mono`，可复制）。
- 过滤：`全部 | 成功 | 失败 | 重试`；搜索 app/设备名。

### 5.5 环境诊断（Environment Doctor）

检查清单（与 `DiagnosticCheck.ID` 一一对应），按分组：

| 分组 | 检查项 |
|---|---|
| Xcode | Xcode 已安装 · `xcodebuild` 可用 · `devicectl` 可用 · Command Line Tools |
| Apple ID | Xcode 已登录 · Personal Team 签名证书 · 本周 App ID 额度 |
| 设备 | 无线配对 · 开发者模式 · 设备可达 |
| 系统 | 磁盘空间 · 数据目录可写 |

**行样式**：

```
✓  Xcode 已安装                     Xcode 16.2 · /Applications/Xcode.app
⚠︎  开发者模式                        iPad Pro 未开启               [查看步骤]
✕  Xcode 已登录                     未检测到 Personal Team          [打开 Xcode]
```

- 图标：pass `checkmark.circle.fill`(healthy) · warn `exclamationmark.triangle.fill`(warning) · fail `xmark.octagon.fill`(urgent) · unknown `circle.dashed`(neutral)。
- 顶部总结条：`9 项通过 · 1 项警告 · 1 项失败` + `重新检查` 按钮（检查中按钮内为 `ProgressView` 小号）。
- 检查运行时逐项"点亮"：每项间隔 60ms 依次从 unknown 过渡到结果（`motion.content`），形成扫描感；Reduce Motion 下一次性显示。
- "查看步骤"打开内嵌分步指引 sheet（编号步骤 + 对应设备设置路径），不跳外部网页。

### 5.6 设置（Settings）

使用 `Form` + `.formStyle(.grouped)`，分 4 个 tab（`Settings` scene 中 `TabView`）：

**通用**

| 项 | 控件 | 默认 |
|---|---|---|
| 登录时启动 | Toggle（`SMAppService`） | 开 |
| 启动时显示主控台 | Toggle | 关 |
| 演示模式 | Toggle + 说明"使用模拟设备与数据，不执行真实签名" | 关（首次启动无 Xcode 时引导页推荐开） |
| 通知 | Toggle：续签失败时发送系统通知 | 开 |

**续签**

| 项 | 控件 | 默认 / 范围 |
|---|---|---|
| 检查间隔 | Picker：5 / 15 / 30 / 60 分钟 | 15 |
| 续签阈值 | Slider 12h–96h，步长 6h，实时标注"剩余 < 48 小时时续签" | 48h |
| 紧急阈值 | Slider 2h–24h | 12h |
| 最大重试次数 | Stepper 1–10 | 6 |
| 初始重试间隔 | Picker：30s / 1m / 2m / 5m | 1m（之后 ×2，上限 1h） |
| 唤醒后检查 | Toggle | 开 |
| 设备上线后续签 | Toggle | 开 |

阈值 slider 下方放一个**迷你预览条**：7 天时间轴，阈值与紧急阈值位置用 Amber / Coral 竖线标出，拖动时实时移动——让用户理解"48h"在 7 天中意味着什么。

**HUD**

| 项 | 控件 |
|---|---|
| HUD 模式 | 三选一卡片式 Picker（带缩略图）：刘海模式 / 边缘胶囊 / 关闭（仅菜单栏） |
| 显示屏幕 | Picker：主显示器 / 跟随鼠标 / 指定屏幕 |
| 悬停展开延迟 | Slider 0–600ms，默认 150 |
| 全屏 App 时隐藏 | Toggle，默认关 |
| 呼吸光 | Toggle，默认开（Reduce Motion 下强制关并说明） |

**高级**

- 详细日志（Toggle）· 打开数据目录 · 清理构建缓存（显示占用大小）· 导出诊断包（脱敏 zip）· 重置所有设置（destructive，二次确认）。

### 5.7 菜单栏项

- 图标：自绘 16×16 模板图（签名笔划 + 小圆点），圆点颜色 = 聚合 level（非模板部分），续签中图标旁显示百分比文字。
- 菜单：

```
OmniSign — 全部健康 · 最短 5 天
─────────────
iPhone 16 Pro          6 小时
iPad Pro               续签中 42%
Apple Watch Ultra 2    随附
─────────────
立即全部续签               ⌘R
打开主控台                 ⌘O
HUD 模式                    ▸  刘海 ✓ / 胶囊 / 关闭
─────────────
演示模式                    ✓
设置…                       ⌘,
退出 OmniSign               ⌘Q
```

---

## 6. 共享组件规格

| 组件 | 规格 | 状态 |
|---|---|---|
| `CountdownRing` | 参数：`fraction`（0…1，= remaining/7d）、`level`、`diameter`、`lineWidth`、`content`；`Circle().trim` + `.rotationEffect(-90°)`，`lineCap: .round`；轨道 = level 色 @0.15 | healthy/warning/urgent/renewing（不定进度旋转弧）/failed（满环 + 中心 `!`）/unknown（虚线轨道） |
| `StatusDot` | 直径 8；可选呼吸；可选外圈光晕 | 同 level |
| `DeviceChip` | 见 §3.3 | default / hover / pressed / offline |
| `StageStepper` | 6 点；点直径 6，间距 14，连线 1pt | pending / active / done / failed |
| `ToastCard` | 见 §3.5 | 5 种 Notice.kind |
| `StatTile` | 高 96，`surface.card`，`radius.l`，主值 + 副文字 + 可选迷你图 | — |
| `PrimaryButton` | 高 28（HUD）/ 32（主控台），`radius.s`/`radius.m`，按下 `motion.press` | default / hover / pressed / disabled / loading（文字替换为 `ProgressView` 小号 + "续签中…"） |
| `DemoBadge` | `DEMO`，10pt `font.hudCaption`，`status.renewing` 1pt 描边，`radius.xs`，内边距 4×2 | — |
| `EmptyState` | 48pt SF Symbol + 标题 `font.title` + 说明 `font.callout` + 最多 2 个按钮 | — |

**按钮按下反馈**：scale 0.96 + 亮度 −4%，`motion.press`；松开即回弹。HUD 中的按钮在 `NSPanel` 非激活状态下也必须响应首次点击——`HUDPanel` 重写 `acceptsFirstMouse(for:)` 返回 `true`，否则第一次点击只会激活窗口。

---

## 7. 动效编排清单（所有过渡的唯一真相表）

| 过渡 | 触发 | 曲线 | 时长参考 | 备注 |
|---|---|---|---|---|
| HUD 静止 → Peek | hover enter | `motion.hudExpand` | ~0.25s | 宽 +24 |
| Peek → 展开 | hover 150ms / click | `motion.hudExpand` | ~0.35s | 内容延迟 60ms 淡入 |
| 展开 → 静止 | hover exit + 350ms | `motion.hudExpand` | ~0.3s | 内容先 0.1s 淡出 |
| 胶囊拖拽 | drag | `motion.interactive` | 实时 | 越界橡皮筋 |
| 胶囊吸附 | release | `motion.snap` | ~0.4s | 速度投射选锚点 |
| 胶囊方向切换 | 吸附到顶边 | 交叉淡入 0.15s | — | 吸附后进行 |
| Toast 入场 | Notice 到达 | `motion.toastIn` | ~0.45s | y −12→0, scale 0.96→1, opacity 0→1 |
| Toast 离场 | 超时 / 关闭 | `motion.toastOut` | 0.18s | y →−8, opacity →0 |
| Level 变化（颜色） | 状态改变 | `.easeInOut(0.4)` | 0.4s | 颜色插值（非交互，允许 ease） |
| 呼吸参数变化 | level 变化 | 线性插值 0.4s | — | 不中断相位 |
| 倒计时环数值 | 每 30s/1s | `motion.ring` | — | 续签成功时环从当前值弹满：用 `motion.snap` 并附 success 光晕扩散一次（0.6s） |
| 续签成功庆祝 | job succeeded | 环弹满 + 圆点从 Cyan → Emerald + 一次光圈扩散（scale 1→1.6，opacity 0.6→0） | 0.6s | 每个 App 只播一次；连续 3 个以上合并为一次 |
| 列表重排 | 队列顺序变 | `motion.content` + `.matchedGeometryEffect` | — | 不要在倒计时刷新时触发重排 |
| 诊断逐项点亮 | 检查完成 | `motion.content`，stagger 60ms | — | — |
| 架构图光点流动 | job running | 线性 `dashPhase`，1.4s 周期 | 循环 | job 结束后光点走完当前周期再消失 |

---

## 8. 无障碍与降级

### 8.1 Reduce Motion（`NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` / SwiftUI `@Environment(\.accessibilityReduceMotion)`）

| 组件 | 正常 | 降级 |
|---|---|---|
| HUD 展开 | 形变弹簧 | 0.15s 交叉淡入，尺寸瞬切 |
| 呼吸光 | 周期 opacity | **静态**光晕：opacity 取 `base + amplitude/2` |
| 续签中旋转弧 | 1.0s/圈旋转 | 静态 3/4 弧 + 百分比文字 |
| 胶囊吸附 | 弹簧 + 过冲 | `.easeOut(0.2)` 无过冲 |
| Toast | 弹入 | 淡入 0.2s |
| 庆祝光圈 | 扩散 | 无，仅颜色变化 |
| 架构图光点 | 流动 | 连线变为实线 Cyan |

统一实现：`Motion.swift` 提供 `OS.Motion.resolve(_ token:, reduceMotion:) -> Animation`，视图不直接判断。

### 8.2 Reduce Transparency

- 所有 `NSVisualEffectView` / `.ultraThinMaterial` → 不透明背景：HUD `#1C1C1E`；主控台卡片 `.windowBackgroundColor`；侧栏 `.controlBackgroundColor`。
- 呼吸光的 blur 去除，只保留 2pt 实色描边。

### 8.3 Increase Contrast

- `stroke.hairline` 不透明度 ×2.5，线宽 0.5 → 1。
- 状态色文字在 Light 下切换到更深一档（healthy `#0B7A3B`、warning `#9A5B00`、urgent `#C4262E`、renewing `#076A8A`）。
- HUD 内 `text.onHUDSecondary` 从 0.60 → 0.80。

### 8.4 色觉无障碍

颜色从不单独承担语义：每个 level 都有**独立 SF Symbol 形状**（§1 表）；倒计时环在 urgent/failed 时中心叠加 `!`；HUD 静止态始终显示数字。

### 8.5 VoiceOver

- HUD 静止态：`accessibilityLabel("OmniSign，3 台设备，最短剩余 6 小时，1 个紧急")`，`accessibilityAddTraits(.updatesFrequently)`。
- 倒计时环：label = App 名，value = "剩余 6 小时 12 分"；不朗读每秒变化（`.updatesFrequently` + 只在跨越小时边界时发布 `NSAccessibility.post(.valueChanged)`）。
- Toast 出现时 `NSAccessibility.post(element:notification: .announcementRequested, userInfo: [.announcement: title, .priority: high])`（error/action 级）。
- 所有图标按钮有 label；HUD 可通过 `⌃⌥⌘O`（全局快捷键，可在设置改）展开并获得键盘焦点，Tab 在 chip / 按钮间移动。

### 8.6 键盘

主控台全部操作可键盘完成；焦点环使用系统默认，不自定义隐藏。

---

## 9. 首次启动引导（Onboarding）

单个 sheet，宽 560，三步，步骤点在底部：

1. **欢迎**：OmniSign 是什么（一句话）+ 三层架构插图（Mac → 服务 → 设备，复用 §5.2 A 组件的静态版）。
2. **环境检查**：内嵌精简版 Environment Doctor（只展示 Xcode / Apple ID / 设备 3 项），结果实时点亮。
   - 全部通过 → "开始使用"。
   - 有失败 → 两个按钮："按指引修复" / **"先看看演示"**（进入 Demo 模式）。
3. **选择 HUD 风格**：刘海 / 胶囊 两张可交互预览卡片（悬停即播放展开动画），选择即生效。

底部始终有免责小字："OmniSign 使用 Apple 官方工具链与免费开发者账号，不绕过任何签名机制。"

---

## 10. 实施检查清单（给 Codex / DeepSeek）

- [ ] `Tokens.swift` 定义 §2 全部 token；视图里 `grep -E '#[0-9A-F]{6}|Color\\(red:' Sources/OmniSignApp --include=*.swift | grep -v Design/` 无结果。
- [ ] `healthLevel(...)` 是唯一状态判定入口，并有单元测试覆盖 §1 表全部 6 行（可放 Core 的 `HealthLevel` 纯函数中，App 仅映射颜色）。
- [ ] 所有动画走 `OS.Motion.resolve`；Reduce Motion 开启后录屏无弹簧、无呼吸。
- [ ] 所有倒计时数字 `.monospacedDigit()`。
- [ ] `HUDPanel`：`nonactivatingPanel`、`acceptsFirstMouse == true`、`canBecomeKey` 仅在展开且有键盘交互时为 `true`、`NSVisualEffectView.state = .active`。
- [ ] 刘海检测在无刘海外接屏上降级为顶部 pill；拔插显示器（`NSApplication.didChangeScreenParametersNotification`）后 HUD 重新定位。
- [ ] 胶囊拖拽速度投射 + 橡皮筋 + 吸附 + 位置持久化。
- [ ] Toast 文案全部来自 §3.5 模板表；error/action 不自动消失。
- [ ] Demo 模式下 §1 的 5 种颜色同时可见，`DEMO` 徽标在 HUD 与主控台都可见。
- [ ] Light / Dark / Reduce Transparency / Increase Contrast 四种外观截图检查。

---

*文档结束。数据契约（`Notice`、`RenewalJobState`、`RenewalPolicy`）见 `ARCHITECTURE.md` §4。*
