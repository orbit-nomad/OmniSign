# OmniSign 架构设计（ARCHITECTURE.md）

> 版本：v1.0 · 面向实施方：Codex / DeepSeek Harness
> 技术栈：Swift 6.4.2（Strict Concurrency，Swift 6 language mode）· macOS 14+ · SwiftPM
> 定位：免费、开源的 macOS 原生 App，为 iPhone / iPad / Apple Watch 提供统一的 7 天自动续签与无线部署。

---

## 0. 一句话定位

OmniSign 是**一台 Mac 上的"签名管家"**：它把 `xcodebuild -allowProvisioningUpdates`、`codesign`、`security cms -D`、`xcrun devicectl` 这些彼此割裂、需要人工记住时机的命令，封装成一个**有状态、可观测、可重试**的后台服务，再用一个始终可见的 HUD 让用户随时知道"谁快过期了、正在续签谁、为什么失败"。

核心设计原则（实施时必须遵守）：

1. **Core 无 UI 依赖**：`OmniSignCore` 不允许 `import AppKit` / `import SwiftUI`。所有 Core 类型可脱离 UI 单元测试。
2. **UI 无命令依赖**：UI 不直接拼接 shell 命令，只调用 Core 暴露的 actor 方法。
3. **Demo 模式为第一等公民**：`RenewalBackend` 协议只有一个实现切换点，Demo 与 Live 走完全相同的状态机、事件流与 UI 路径。
4. **所有副作用可注入**：`ProcessRunning`、`Clock`、`FileManager`（通过 `StateStore`）都可替换，测试中零真实子进程、零真实等待。
5. **单实例**：同一时刻只允许一个 OmniSign 进程持有调度器（文件锁）。

---

## 1. 产品目标与非目标

### 1.1 目标

| 目标 | 验收方式 |
|---|---|
| 自动发现已配对的 iPhone / iPad / Apple Watch | `DeviceDiscoveryService` 能从 `devicectl` JSON 解析出设备与连接方式 |
| 解析并跟踪每个 `.mobileprovision` 的过期时间 | `ProvisioningProfileParser` 能从真实 CMS 数据解析 ExpirationDate / TeamID / AppID / Devices / Entitlements |
| 在剩余 < 48h 时自动续签并无线安装 | 调度器 + 流水线端到端跑通，失败进入退避重试 |
| 失败可解释、可操作 | 每个失败都映射到 `RenewalError` 并附一条 `Notice`，含一键修复动作 |
| 无 Xcode / 无设备也能完整体验 | Demo 模式驱动全部 HUD、倒计时、动画、重试流程 |
| 环境问题可自诊 | Environment Doctor 覆盖 Xcode / 命令行工具 / 签名身份 / 设备配对 / Developer Mode / 账号额度 |

### 1.2 非目标（v1 明确不做）

- 不做 App Store 分发、不做企业证书（Enterprise / Ad Hoc）签名。
- 不代理 Apple ID 登录、不保存 Apple ID 密码或 2FA 验证码（见 §10）。
- 不做 App 源码编辑、不做打包配置向导（只读取已有 `.xcodeproj` / `.xcworkspace` 的 scheme）。
- 不做越狱设备 / 非官方安装通道（AltStore 式替代安装）——只走 Apple 原生 toolchain。
- 不做 Windows / Linux。

---

## 2. 总体架构

### 2.1 分层图

```
┌──────────────────────────────────────────────────────────────────────────────┐
│                     macOS 主程序 · OmniSign.app                               │
│                     SwiftUI + AppKit · @MainActor 默认隔离                    │
│                                                                              │
│  ┌──────────────┐ ┌──────────────┐ ┌──────────────────┐ ┌──────────────────┐ │
│  │ Notch HUD    │ │ Edge HUD Pill│ │ Main Workbench   │ │ MenuBarExtra     │ │
│  │ (NSPanel)    │ │ (NSPanel)    │ │ (WindowGroup)    │ │ (NSStatusItem)   │ │
│  └──────┬───────┘ └──────┬───────┘ └────────┬─────────┘ └────────┬─────────┘ │
│         └────────────────┴──────────────────┴────────────────────┘           │
│                                   │                                          │
│                       ┌───────────▼────────────┐                             │
│                       │ RootStore (@MainActor) │  单向数据流：                │
│                       │ 观测 snapshot + events │  Core → RootStore → View     │
│                       └───────────┬────────────┘                             │
├───────────────────────────────────┼──────────────────────────────────────────┤
│                       OmniSignCore（actor / Sendable，零 UI 依赖）            │
│                                   │                                          │
│  ┌────────────────────────────────▼───────────────────────────────────────┐   │
│  │                        统一自动续签服务                                 │   │
│  │  签名检测 · 定时续签 · 无线部署 · 失败重试                               │   │
│  │                                                                        │   │
│  │  RenewalScheduler ──→ SigningPipeline ──→ ProcessRunner               │   │
│  │        ▲  ▲                  │                    │                    │   │
│  │        │  └── StateStore ◄───┘                    │                    │   │
│  │        │        (JSON 持久化)                     │                    │   │
│  │  DeviceDiscoveryService · EnvironmentInspector · ProvisioningProfileParser │
│  └────────────────────────────────┬───────────────────────────────────────┘   │
└───────────────────────────────────┼──────────────────────────────────────────┘
                                    │ 本地子进程（POSIX fork/exec）
                                    ▼
              ┌──────────────────────────────────────────────┐
              │  Xcode + Free Apple ID (Personal Team)       │
              │  xcodebuild · codesign · security · xcrun     │
              └──────────────────────┬───────────────────────┘
                                     │ 无线局域网（devicectl tunnel）
                                     ▼
              ┌──────────────────────────────────────────────┐
              │  iPhone (iOS App)      iPad (iPadOS App)     │
              │        └── Apple Watch (watchOS App，随包)    │
              └──────────────────────────────────────────────┘
                                     ▲
              ┌──────────────────────┴───────────────────────┐
              │ DemoDataProvider（Demo 模式：同接口、假后端）  │
              └──────────────────────────────────────────────┘
```

### 2.2 一次"自动续签"的完整数据流

```
Timer(15min) / 唤醒 / 设备重连 / 手动
        │
        ▼
RenewalScheduler.evaluate(trigger:)
        │  1. 读 StateStore：设备、App、上次 profile 过期时间
        │  2. 过滤：remaining < threshold(48h) 且 未被阻塞 且 未在队列中
        │  3. 生成 RenewalJob(.pending) → 入队（按 device 串行、跨 device 并行度 ≤2）
        ▼
SigningPipeline.renew(job)                                    [actor，串行执行]
        │  resolving   → 解析 project / scheme / destination
        │  provisioning→ xcodebuild -allowProvisioningUpdates（触发 Apple 重新签发 7 天 profile）
        │  signing     → 校验 codesign -d --entitlements；必要时 codesign --force
        │  installing  → xcrun devicectl device install app
        │  verifying   → devicectl device info apps 查安装版本 + 读 embedded.mobileprovision
        │  watchSync   → watchOS：确认随 iPhone 安装完成（无独立安装步骤）
        ▼
RenewalOutcome  ── 成功 ──→ 更新 SignedApp.expiration / ProvisioningProfileInfo / quota.json
        │                            └→ SchedulerEvent.jobStateChanged(.succeeded)
        └── 失败 ──→ RenewalError → 判定是否可重试
                             ├─ 可重试 → .failed(attempt,nextRetryAt)，指数退避
                             └─ 阻塞   → .blocked(reason)，等待解锁/重连/登录事件
                                             └→ Notice（HUD 可操作卡片）
```

关键点：**签名检测不是"定时读文件"，而是"先验证设备上装的版本，再反推 profile 过期时间"**。设备上的 App 才是真相源；本地 profile 只作为缓存与预判依据。

### 2.3 线程与并发模型

| 层 | 隔离方式 | 规则 |
|---|---|---|
| 模型 / 纯函数（struct、enum） | `nonisolated`（默认） | 必须 `Sendable`，不可含引用类型可变状态 |
| 有副作用的服务 | `actor` | 每个 actor 只暴露 `async` 方法，内部状态不可跨 actor 直接读写 |
| UI | `@MainActor`（App target 默认隔离） | 只消费 `AsyncStream` 快照，绝不 `await` 长任务阻塞主线程 |
| 桥接 | `RootStore`（`@MainActor @Observable`） | 唯一允许同时接触 Core 与 SwiftUI 的类型 |

规则细化：

- `SigningPipeline` 内部用 `[UUID: Task<RenewalOutcome, Never>]` 管理在飞任务，`cancel(jobID)` 可中断；每个 device 一个**串行通道**（`AsyncSemaphore(1)`），避免同一设备并发安装。
- 全局并发上限 2 个 `xcodebuild`（Apple 工具链本身吃 CPU/磁盘，且 provisioning 服务端有速率限制）。
- 所有长时间操作都要能把进度写回 `SchedulerEvent`，UI 不能靠轮询。

---

## 3. SwiftPM Target 布局

### 3.1 目录树

```
OmniSign/
├── Package.swift
├── ARCHITECTURE.md
├── DESIGN.md
├── README.md
├── Sources/
│   ├── OmniSignCore/
│   │   ├── Models/
│   │   │   ├── ManagedDevice.swift
│   │   │   ├── SignedApp.swift
│   │   │   ├── ProvisioningProfileInfo.swift
│   │   │   ├── RenewalJob.swift
│   │   │   ├── RenewalPolicy.swift
│   │   │   ├── AppleAccountStatus.swift
│   │   │   ├── DiagnosticCheck.swift
│   │   │   ├── EnvironmentReport.swift
│   │   │   └── Notice.swift
│   │   ├── Services/
│   │   │   ├── ProvisioningProfileParser.swift
│   │   │   ├── EnvironmentInspector.swift
│   │   │   ├── DeviceDiscoveryService.swift
│   │   │   ├── SigningPipeline.swift
│   │   │   ├── RenewalScheduler.swift
│   │   │   ├── StateStore.swift
│   │   │   └── QuotaTracker.swift
│   │   ├── Backend/
│   │   │   ├── RenewalBackend.swift        // protocol
│   │   │   ├── LiveRenewalBackend.swift
│   │   │   └── DemoRenewalBackend.swift
│   │   ├── Demo/
│   │   │   ├── DemoDataProvider.swift
│   │   │   └── DemoScenario.swift
│   │   └── Platform/
│   │       ├── ProcessRunner.swift         // protocol + SystemProcessRunner
│   │       ├── Clock.swift                 // protocol + ContinuousClock 适配
│   │       └── FileLock.swift
│   └── OmniSignApp/
│       ├── OmniSignApp.swift               // @main
│       ├── AppDelegate.swift
│       ├── RootStore.swift
│       ├── HUD/
│       │   ├── HUDPanelController.swift
│       │   ├── HUDPanel.swift              // NSPanel 子类
│       │   ├── NotchHUDView.swift
│       │   ├── EdgePillHUDView.swift
│       │   ├── HUDScreenGeometry.swift
│       │   └── HUDAnimator.swift
│       ├── Workbench/
│       │   ├── WorkbenchView.swift
│       │   ├── SidebarView.swift
│       │   ├── OverviewView.swift
│       │   ├── DeviceGridView.swift
│       │   ├── DeviceCardView.swift
│       │   ├── RenewalQueueView.swift
│       │   ├── EnvironmentDoctorView.swift
│       │   ├── LogViewerView.swift
│       │   └── SettingsView.swift
│       ├── Components/                     // CountdownRing, StatusDot, Chip, ToastCard
│       └── Design/
│           ├── Tokens.swift
│           ├── Motion.swift
│           └── Formatting.swift
├── Tests/
│   └── OmniSignCoreTests/
│       ├── ProvisioningProfileParserTests.swift
│       ├── SchedulerTests.swift
│       ├── BackoffTests.swift
│       ├── SigningPipelineTests.swift
│       ├── DeviceDiscoveryParsingTests.swift
│       ├── QuotaTrackerTests.swift
│       └── Fixtures/
│           ├── devicectl-devices.json
│           ├── profile-sample.plist
│           └── xcodebuild-errors.json
└── Scripts/
    ├── bundle.sh                           // 生成 OmniSign.app
    └── Info.plist
```

### 3.2 `Package.swift`

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OmniSign",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "OmniSign", targets: ["OmniSignApp"]),
        .library(name: "OmniSignCore", targets: ["OmniSignCore"]),
    ],
    targets: [
        .target(
            name: "OmniSignCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "OmniSignApp",
            dependencies: ["OmniSignCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "OmniSignCoreTests",
            dependencies: ["OmniSignCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
```

约束：

- `swift-tools-version: 6.0` 是下限；在 Swift 6.4.2 上前向兼容，不需要 6.2 新特性。
- 不使用 `resources:` 打包 UI 资源——v1 全部图形用 SF Symbols + Shape 绘制，避免资源路径在 `swift run` 与 `.app` 两种运行方式下不一致。
- 测试 fixture 用 `resources: [.copy("Fixtures")]` 挂在 **test target** 上（放 test target 的 `Resources/` 目录），不要污染 Core target。

### 3.3 依赖方向（硬规则）

```
OmniSignApp ──→ OmniSignCore
OmniSignCoreTests ──→ OmniSignCore
```

- Core 内部分层：`Models ← Services ← Backend`。Services 可以依赖 Models；Backend 可以依赖 Services；**Models 不可依赖任何东西**。
- Core 中禁止出现：`NSApplication`、`NSWindow`、`Color`、`View`、`NSImage`。
- App 中禁止出现：`Process()`、`Pipe()`、直接字符串拼接命令。App 若需要用 `NSWorkspace` 打开 Finder/Xcode，属于"系统交互"而非"签名命令"，允许，但必须放在 `AppDelegate` 或 `SystemLinks.swift`。

### 3.4 构建与打包

```bash
# 开发
swift build
swift test

# 发布产物（无 Xcode IDE 参与）
swift build -c release --product OmniSign
Scripts/bundle.sh          # 输出 .build/OmniSign.app
open .build/OmniSign.app
```

`bundle.sh` 职责（实施时照抄）：

1. 创建 `OmniSign.app/Contents/{MacOS,Resources}`。
2. 复制 `.build/release/OmniSign` → `Contents/MacOS/OmniSign`。
3. 写入 `Contents/Info.plist`（见下表），`CFBundleIdentifier = com.orbitnomad.OmniSign`。
4. 生成 `Contents/PkgInfo`（`APPL????`）。
5. `codesign --force --deep --sign - OmniSign.app`（ad-hoc，本地运行够用；分发另议）。
6. 校验 `plutil -lint`、`codesign -dv`。

Info.plist 必需键：

| Key | 值 | 原因 |
|---|---|---|
| `LSUIElement` | `true` | 菜单栏常驻、无 Dock 图标、HUD 不抢焦点 |
| `LSMinimumSystemVersion` | `14.0` | 目标平台 |
| `NSHighResolutionCapable` | `true` | Retina |
| `NSHumanReadableCopyright` | 开源许可 | — |
| `CFBundleShortVersionString` / `CFBundleVersion` | 语义版本 | 关于面板 |
| `NSSupportsAutomaticTermination` | `false` | 后台常驻，不能被系统回收 |

> 注意：`LSUIElement=true` 时主窗口不会自动出现。`AppDelegate.applicationDidFinishLaunching` 必须先建立状态栏项与 HUD，再根据 `settings.showWorkbenchOnLaunch` 决定是否 `openWindow`。

---

## 4. `OmniSignCore` 详细设计

### 4.1 模型（Models）

所有模型统一：`public struct` + `Sendable + Codable + Hashable + Identifiable`（ID 为 `UUID` 或天然主键）。日期统一 `Date`（UTC），持久化用 ISO8601；UI 层负责本地化显示。

```swift
public struct ManagedDevice: Sendable, Codable, Identifiable, Hashable {
    public enum Platform: String, Sendable, Codable, CaseIterable {
        case iPhone, iPad, watch
    }
    public enum Transport: String, Sendable, Codable {
        case wired, localNetwork, unknown
        var isWireless: Bool { self == .localNetwork }
    }

    public var id: UUID
    public var udid: String                 // devicectl identifier / UDID
    public var name: String                 // "小林's iPhone"
    public var platform: Platform
    public var productType: String          // "iPhone17,1"
    public var marketingName: String        // "iPhone 16 Pro"
    public var osVersion: String            // "18.2"
    public var transport: Transport
    public var isPaired: Bool
    public var isDeveloperModeEnabled: Bool?
    public var lastSeenAt: Date?
    public var companionDeviceID: UUID?     // watch → 配对的 iPhone
}
```

```swift
public struct SignedApp: Sendable, Codable, Identifiable, Hashable {
    public var id: UUID
    public var bundleID: String
    public var displayName: String
    public var projectPath: String          // .xcodeproj / .xcworkspace 绝对路径
    public var scheme: String
    public var configuration: String        // 默认 "Release"
    public var platform: ManagedDevice.Platform
    public var teamID: String?
    public var profileUUID: UUID?           // 最近一次解析到的 profile
    public var installedVersion: String?
    public var installedAt: Date?
    public var expirationDate: Date?        // 设备侧权威过期时间
    public var isWatchCompanion: Bool       // watch app 内嵌在 iPhone 包内
}
```

```swift
public struct ProvisioningProfileInfo: Sendable, Codable, Equatable {
    public var name: String                 // "iOS Team Provisioning Profile: com.x.y"
    public var uuid: UUID
    public var teamID: String
    public var teamName: String
    public var appIDName: String
    public var applicationIdentifier: String   // "ABCDE12345.com.example.app"
    public var creationDate: Date
    public var expirationDate: Date
    public var provisionedDeviceUDIDs: [String]
    public var platforms: [String]             // ["iOS", "xrOS", ...]
    public var entitlements: [String: PlistValue]
    public var getTaskAllow: Bool

    public var remaining: TimeInterval { expirationDate.timeIntervalSinceNow }
    public var isExpired: Bool { remaining <= 0 }
}

public enum PlistValue: Sendable, Codable, Equatable {
    case string(String), bool(Bool), integer(Int), real(Double)
    case date(Date), data(Data), array([PlistValue]), dictionary([String: PlistValue])
    case unknown
}
```

`RenewalJob`（含状态机载荷）：

```swift
public enum RenewalStage: String, Sendable, Codable, CaseIterable {
    case resolving, provisioning, signing, installing, verifying, watchSync
}

public enum RenewalJobState: Sendable, Codable, Equatable {
    case pending(scheduledAt: Date)
    case running(stage: RenewalStage, startedAt: Date, progress: Double)   // 0...1
    case succeeded(expiration: Date)
    case failed(attempt: Int, error: RenewalError, nextRetryAt: Date?)
    case blocked(reason: BlockReason)
    case cancelled
}

public struct RenewalJob: Sendable, Codable, Identifiable, Hashable {
    public var id: UUID
    public var appID: UUID
    public var deviceID: UUID
    public var state: RenewalJobState
    public var createdAt: Date
    public var trigger: RenewalTrigger
    public var attempt: Int          // 已尝试次数（0 为首次）
}

public enum RenewalTrigger: String, Sendable, Codable {
    case timer, launch, wake, deviceReconnected, manual, thresholdCrossed
}

public enum BlockReason: String, Sendable, Codable {
    case deviceLocked, deviceUnreachable, developerModeDisabled
    case authRequired, quotaExceeded, appLimitReached, manuallyPaused
}
```

```swift
public struct RenewalPolicy: Sendable, Codable, Equatable {
    public var renewalThreshold: TimeInterval = 48 * 3600     // < 48h 触发
    public var urgentThreshold: TimeInterval = 12 * 3600     // < 12h 高危
    public var checkInterval: TimeInterval = 15 * 60         // 15min 一轮
    public var maxAttempts: Int = 6
    public var retryDelays: [TimeInterval] = [60, 120, 240, 480, 960, 1920]
    public var maxRetryDelay: TimeInterval = 3600
    public var jitterFraction: Double = 0.15
    public var renewOnWake: Bool = true
    public var renewOnDeviceReconnect: Bool = true
    public var maxConcurrentBuilds: Int = 2
}
```

```swift
public struct AppleAccountStatus: Sendable, Codable, Equatable {
    public var teamID: String?
    public var teamName: String?
    public var isSignedIn: Bool
    public var accountKind: AccountKind          // .freePersonal, .paidDeveloper, .unknown
    public var appIDsUsedInLast7Days: Int
    public var maxAppIDsPer7Days: Int            // 10（免费）
    public var activeAppsPerDevice: [UUID: Int]  // deviceID → 已安装 App 数
    public var maxActiveAppsPerDevice: Int       // 3（免费）
    public var lastProvisioningAt: Date?
}

public struct DiagnosticCheck: Sendable, Codable, Identifiable, Hashable {
    public enum Status: String, Sendable, Codable { case pass, warn, fail, unknown }
    public enum ID: String, Sendable, Codable, CaseIterable {
        case xcodeInstalled, commandLineTools, xcodeAccount, signingIdentity
        case developerMode, wirelessPairing, deviceReachability
        case diskSpace, profileDirectory, quota
    }
    public var id: ID
    public var title: String
    public var detail: String
    public var status: Status
    public var remediation: Remediation?     // 一键修复：打开设置/打开 Xcode/重装 CLI tools
    public var checkedAt: Date
}
```

`Notice` —— Core 与 UI 之间的"可操作提示"契约（DESIGN.md 的 Toast 卡片直接消费它）：

```swift
public struct Notice: Sendable, Codable, Identifiable, Hashable {
    public enum Kind: String, Sendable, Codable { case info, success, warning, error, action }
    public enum Action: Sendable, Codable, Hashable {
        case renewAll, renewApp(UUID), openWorkbench, openXcode
        case openDeveloperSettings, retryJob(UUID), dismiss
    }
    public var id: UUID
    public var kind: Kind
    public var title: String          // 已本地化
    public var body: String?
    public var actions: [Action]
    public var dedupeKey: String      // 同 key 只保留最新一条，避免刷屏
    public var createdAt: Date
    public var expiresAt: Date?
}
```

### 4.2 `ProvisioningProfileParser`

**纯函数结构体**，无 IO。输入是 `.mobileprovision` 的原始字节（CMS/PKCS#7 容器），内部通过 `CommandRunning` 调 `security cms -D` 输出 XML plist，再用 `PropertyListDecoder` 解码为 `ProfilePayload`。

```swift
public struct ProvisioningProfileParser: Sendable {
    public init(processRunner: any ProcessRunning)

    /// 解析文件（读盘 + CMS 解码）
    public func parse(contentsOf url: URL) async throws -> ProvisioningProfileInfo

    /// 解析 App 包内嵌 profile（`<App>.app/embedded.mobileprovision`）
    public func parseEmbedded(inAppBundle appURL: URL) async throws -> ProvisioningProfileInfo

    /// 纯解码（fixture 测试直接喂 XML plist Data，不启子进程）
    public func decodePlist(_ data: Data) throws -> ProvisioningProfileInfo
}
```

实现要求：

1. `security cms -D -i <path>` 输出到 stdout 的 XML；`stderr` 非空但 `exitCode == 0` 时忽略。
2. 关键键路径：
   - `ExpirationDate` / `CreationDate`（plist `<date>`，直接 `Date`）
   - `TeamIdentifier[0]`、`TeamName`
   - `Entitlements["application-identifier"]`（形如 `TEAMID.com.x.y`）
   - `Entitlements["com.apple.developer.team-identifier"]`
   - `Entitlements["get-task-allow"]`
   - `ProvisionedDevices`（可选；免费 profile 必含）
   - `Platform` / `Platforms`
   - `UUID`
3. TeamID 与 AppID 前缀不一致 → `ProfileParseError.teamMismatch`，因为这是"团队切换"这类真实事故的信号。
4. 解不出 `ExpirationDate` → 直接失败，不要 fallback 成 `+7d`（会制造虚假安心）。
5. 结果按 `uuid` 缓存到 `StateStore`，文件 `mtime` 变化才重新解析。

### 4.3 `EnvironmentInspector`

`actor`，一次性探测全部外部依赖，产出 `[DiagnosticCheck]`，并缓存 60s。

| 检查 | 命令 | 判定 |
|---|---|---|
| Xcode 已安装 | `xcode-select -p` + `ls <path>/Xcode.app` | 路径含 `Xcode.app` 才 pass；仅 CLT 时 fail（`xcodebuild -allowProvisioningUpdates` 需要完整 Xcode） |
| `xcodebuild` 可用 | `xcodebuild -version` | 解析 `Xcode 16.x` |
| `devicectl` 可用 | `xcrun devicectl --version` 或 `xcrun --find devicectl` | 存在即 pass |
| CLT 版本 | `xcrun --find swift` + `swift --version` | `6.4.2` 起 pass，低版本 warn |
| 签名身份 | `security find-identity -v -p codesigning` | 至少一个 `Apple Development:` |
| 账号 | 解析 `~/Library/Developer/Xcode/UserData/Provisioning Profiles/*.mobileprovision` 中最近 profile 的 TeamName；或读 `defaults read com.apple.dt.Xcode IDEProvisioningTeams` | 能读到 team 即 pass，读不到 warn（"请在 Xcode 登录 Apple ID"） |
| 磁盘 | `URL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])` | < 10GB warn，< 3GB fail |
| 网络 | `NWPathMonitor` 快照（仅判断是否有网，不发请求） | 无网 fail（无法验证 profile） |

`EnvironmentReport` 额外携带 `xcodePath`、`developerDirectory`、`xcodeVersion`、`signingIdentities: [String]`、`isDemoAvailable`。

错误文本归类（用于把 `xcodebuild` 的 stderr 翻译成可行动建议）：见 §7.2。

### 4.4 `DeviceDiscoveryService`

```swift
public actor DeviceDiscoveryService {
    public init(runner: any ProcessRunning, demo: (any DeviceProviding)? = nil)
    public func discover() async throws -> [ManagedDevice]
    public func startMonitoring(interval: Duration = .seconds(20)) -> AsyncStream<[ManagedDevice]>
    public func stopMonitoring()
}
```

Live 路径：

1. `xcrun devicectl list devices --json-output /tmp/omnisign-devices-<uuid>.json`
2. 读取 JSON（若该 Xcode 版本把 `--json-output` 写到 stdout，也能处理：取 stdout 中第一个 `{` 到末尾）。
3. 用**宽松解码器**：所有字段 `decodeIfPresent`，未知字段忽略；`devicectl` 的 JSON schema 在 Xcode 16/17 之间发生过变化，必须容忍。
4. 字段映射（实现时以 `Tests/Fixtures/devicectl-devices.json` 为准，并在 fixture 中加入真实抓取的样本）：

| JSON 路径 | 模型字段 |
|---|---|
| `result.devices[].identifier` | `udid`（也作为 devicectl 的 `--device` 入参） |
| `result.devices[].deviceProperties.name` | `name` |
| `result.devices[].deviceProperties.osVersionNumber` | `osVersion` |
| `result.devices[].hardwareProperties.productType` | `productType` |
| `result.devices[].hardwareProperties.marketingName` | `marketingName`（缺失时用 productType 映射表） |
| `result.devices[].connectionProperties.transportType` | `transport`（`wired` / `localNetwork`） |
| `result.devices[].connectionProperties.tunnelState` | 是否可达（`connected`） |
| `result.devices[].connectionProperties.pairingState` | `isPaired` |

5. `platform` 由 `productType` 前缀推断：`iPhone` → `.iPhone`，`iPad` → `.iPad`，`Watch` → `.watch`；未知前缀丢弃并记 warn 日志（比误判更安全）。
6. **watch 特例**：免费签名下 watchOS App 不存在独立部署通道，`devicectl` 多数版本也不会列出 watch。因此：
   - watch 记录由"配对关系"推导：App 的 `isWatchCompanion == true` 时，在 iPhone 的卡片上挂一个 Watch 子 chip，其 `companionDeviceID` 指向 iPhone；
   - 若某版本 `devicectl` 确实列出了 `Watch` 设备，则作为独立设备展示，但续签仍走 iPhone 包；
   - 任何情况下都**不**对 watch 单独调用 `devicectl device install`。

去重：以 `udid` 为键；同名设备（两台 iPhone 同名）靠 `osVersion + productType` 辅助区分。

### 4.5 `SigningPipeline`

`actor`，唯一执行真实签名/安装的地方。

```swift
public actor SigningPipeline {
    public init(runner: any ProcessRunning, parser: ProvisioningProfileParser,
                policy: RenewalPolicy, store: StateStore)

    public func renew(_ job: RenewalJob, app: SignedApp, device: ManagedDevice,
                      progress: @Sendable (RenewalStage, Double) -> Void) async throws -> RenewalOutcome

    public func cancel(jobID: UUID)
}
```

```swift
public struct RenewalOutcome: Sendable, Codable {
    public var appID: UUID
    public var deviceID: UUID
    public var installedVersion: String?
    public var newExpiration: Date
    public var profile: ProvisioningProfileInfo
    public var buildDuration: TimeInterval
}
```

#### 执行序列（Live）

| # | stage | 命令 | 失败归属 |
|---|---|---|---|
| 1 | resolving | `xcodebuild -project <p> -scheme <s> -showBuildSettings -json -destination 'generic/platform=ios'` | `projectUnreadable` / `schemeNotFound` |
| 2 | provisioning | `xcodebuild -project <p> -scheme <s> -configuration Release -destination 'generic/platform=ios' -derivedDataPath <DD> -allowProvisioningUpdates build` | `provisioningFailed(text)` / `authRequired` / `quotaExceeded` |
| 3 | signing | 定位 `<DD>/Build/Products/Release-iphoneos/<X>.app`；`codesign -d --entitlements :- <app>`；若签名失效 → `codesign --force --sign "Apple Development: …" --entitlements <ent.plist> <app>` | `codesignFailed` |
| 4 | installing | `xcrun devicectl device install app --device <udid> <app>` | `deviceLocked` / `unreachable` / `installRejected(code, text)` |
| 5 | verifying | `xcrun devicectl device info apps --device <udid> --json-output <tmp>` → 匹配 bundleID 的 `version`；读 `<app>/embedded.mobileprovision` 用 parser 取新 `expirationDate` | `verificationFailed` |
| 6 | watchSync | 仅当 `app.isWatchCompanion`：等待 5s 让 iPhone 侧完成 watch app 安装（或检查 `devicectl` 输出中的 watch 相关警告），不单独执行命令 | 记录 warn，不判失败 |

实现细节（易错点，务必按此处理）：

- **DerivedData 路径固定**：`<AppSupport>/build/<appID>/`，便于定位产物与复用增量编译；每次续签前不清理（增量编译能把 2–4 分钟压到 20–40 秒），仅在 `projectUnreadable` 时清理重试一次。
- **`xcodebuild` 输出解析**：`-allowProvisioningUpdates` 的失败通常出现在 `stderr` 且 `exitCode == 65`。不要只看 exit code，必须扫描关键字（§7.2 表）。
- **`codesign` 校验用 `-d --entitlements :-`**（`:-` 输出到 stdout），比解析 `-dv` 稳定。
- **`--device` 参数**用 `udid`（`devicectl` 的 `identifier`），不要用设备名——同名设备会装错。
- **安装超时**：`devicectl` 自带长轮询，外层设 180s 超时；超时归为 `unreachable`（可重试，不阻塞）。
- **进程环境**：显式传入 `PATH=/usr/bin:/bin:/usr/sbin:/sbin` + `DEVELOPER_DIR=<xcodePath>`；不要继承 GUI App 的 `PATH`（`.app` 启动时 `PATH` 极简，`xcodebuild` 找不到）。
- **取消**：`Task.cancel()` 时向 `Process` 发 `SIGTERM`，2s 后 `SIGKILL`，并记录 `cancelled`。

#### 串行化与并发

- 每个 `deviceID` 一个 `AsyncSemaphore(1)`：同一设备不允许并发安装。
- 全局 `maxConcurrentBuilds = 2`。
- 队列排序：`urgent(<12h)` > `warning(<48h)` > `manual`；同优先级按剩余时间升序。

### 4.6 `RenewalScheduler`

`actor`，系统的心脏。持有：`policy`、`stateStore`、`backend`、`discovery`、定时任务、事件流。

```swift
public actor RenewalScheduler {
    public init(backend: any RenewalBackend, store: StateStore,
                policy: RenewalPolicy, clock: any ClockProtocol)

    public var events: AsyncStream<SchedulerEvent> { get }   // 单一订阅源，支持多消费者

    public func start() async
    public func stop()
    public func evaluate(trigger: RenewalTrigger) async
    public func renewAll(trigger: RenewalTrigger) async
    public func renew(appID: UUID, deviceID: UUID) async
    public func cancel(jobID: UUID) async
    public func updatePolicy(_ policy: RenewalPolicy) async
    public func snapshot() async -> SchedulerSnapshot
}
```

```swift
public enum SchedulerEvent: Sendable {
    case snapshotChanged(SchedulerSnapshot)      // 全量快照（UI 首选，简单可靠）
    case jobProgress(jobID: UUID, stage: RenewalStage, progress: Double)
    case notice(Notice)
    case toast(String)                           // 轻量提示，UI 自行本地化包装
    case environmentChanged(EnvironmentReport)   // 可选，低频
}

public struct SchedulerSnapshot: Sendable {
    public var devices: [ManagedDevice]
    public var apps: [SignedApp]
    public var jobs: [RenewalJob]
    public var notices: [Notice]
    public var policy: RenewalPolicy
    public var account: AppleAccountStatus
    public var diagnostics: [DiagnosticCheck]
    public var isDemoMode: Bool
    public var lastEvaluationAt: Date?
    public var nextEvaluationAt: Date?
}
```

**触发源**：

| 触发 | 来源 | 行为 |
|---|---|---|
| `launch` | `start()` | 立即评估一次 |
| `timer` | `Task` + `clock.sleep(checkInterval)` | 每 15min 评估；间隔可配置 |
| `wake` | `NSWorkspace.didWakeNotification` → App 转发 `scheduler.evaluate(.wake)` | 立即评估（合盖期间倒计时仍在走） |
| `deviceReconnected` | 设备监控发现"离线 → 在线" | 若该设备存在 `blocked(.unreachable/.deviceLocked)` 的 job，清除阻塞并立即重试 |
| `thresholdCrossed` | 评估时发现某 App 从 >48h 掉到 <48h | 生成 `Notice` + 入队 |
| `manual` | UI "立即全部续签" | 无视阈值，全部入队（但尊重 `appLimitReached`） |

**指数退避**：

```
delay(n) = min(policy.retryDelays[min(n, count-1)], maxRetryDelay) × (1 ± jitterFraction)
n = 已失败次数（1 起）
```

| attempt | 1 | 2 | 3 | 4 | 5 | 6 |
|---|---|---|---|---|---|---|
| 间隔 | 1m | 2m | 4m | 8m | 16m | 32m |

- 达到 `maxAttempts` → `.failed(attempt: 6, nextRetryAt: nil)`，发 `Notice(kind: .error)`，直到用户手动重试或阈值进一步逼近（< 6h 时允许"最后一搏"再给 3 次）。
- `blocked` 不计入 attempt 消耗（设备锁屏重试 6 次就没机会了，不合理）。
- 退避用 `clock.sleep`，且 `Task` 可取消（策略变更 / 手动重试时先取消再重排）。

**评估算法（幂等）**：

```
for app in snapshot.apps where app.expirationDate != nil:
    remaining = app.expiration - now
    if remaining <= 0                       → enqueue(urgent, trigger: .thresholdCrossed)
    else if remaining < threshold           → enqueue(normal)
    else                                    → skip
去重规则：同一 (appID, deviceID) 若已有 pending/running job → 跳过
```

**NTP / 时钟跳变**：`Date()` 是墙钟。若系统时间被手动改早，会让所有 App 显得"还有很久才过期"。缓解：每次评估时与"上次评估时间 + 单调时钟流逝"做交叉校验，偏差 > 10min 发 `Notice(kind: .warning, "系统时间发生变化，请检查时间设置")`。

**单实例**：`start()` 前获取 `~/Library/Application Support/OmniSign/.lock` 的 `flock(LOCK_EX|LOCK_NB)`；失败则进入"只读模式"（UI 可看，不可续签），并提示已有一个 OmniSign 在运行。

### 4.7 `SigningBackend` / `RenewalBackend` 抽象

```swift
public protocol RenewalBackend: Sendable {
    var isDemo: Bool { get }
    func probe() async -> EnvironmentReport
    func discoverDevices() async throws -> [ManagedDevice]
    func renew(_ job: RenewalJob, app: SignedApp, device: ManagedDevice,
               progress: @Sendable (RenewalStage, Double) -> Void) async throws -> RenewalOutcome
}
```

- `LiveRenewalBackend`：组合 `EnvironmentInspector` + `DeviceDiscoveryService` + `SigningPipeline`。
- `DemoRenewalBackend`：由 `DemoDataProvider` 提供设备/App，`renew` 用模拟时钟推进阶段（每阶段 0.6–2.4s），并**按剧本**注入失败（见 §9）。

调度器只认识 `RenewalBackend`。切 Demo 的方式是"重建 scheduler"，不是"在调度器里 if isDemo"。

### 4.8 `StateStore`

`actor`，唯一写磁盘的地方。

```
~/Library/Application Support/OmniSign/
├── state.json          # devices, apps, 最近 profile 缓存索引
├── settings.json       # RenewalPolicy + UI 偏好 + hudMode + demoEnabled
├── jobs.json           # 最近 200 条 job（超出按时间淘汰）
├── quota.json          # 7 天滑窗 App ID 创建记录 + 每设备安装历史
├── cache/
│   └── profiles/<uuid>.json
├── build/<appID>/      # DerivedData，可随时删除
└── logs/2026-12-04.jsonl
```

写入规则：**原子写**（写 `*.tmp` → `FileManager.replaceItemAt`），文件权限 `0o600`，目录 `0o700`。`JSONEncoder` 用 `.iso8601` + `.sortedKeys`，便于 diff 与人工排查。

损坏恢复：解码失败 → 重命名 `.corrupt-<timestamp>` 并返回空状态，同时发 `Notice(.warning, "本地状态已损坏，已重置")`。绝不静默清空。

`QuotaTracker`：

- `appIDsUsedInLast7Days`：记录每次"新建 App ID"（同 bundleID 续签不计数）的时间戳，删除 > 7 天的条目。
- `activeAppsPerDevice`：以设备上 `devicectl device info apps` 的已装 App 为准，安装前预检；≥3 时拒绝并给 `BlockReason.appLimitReached` + 引导用户选择要替换的 App。

### 4.9 `DemoDataProvider`

```swift
public struct DemoDataProvider: Sendable {
    public static let scenario: DemoScenario
}

public struct DemoScenario: Sendable {
    public var devices: [ManagedDevice]     // 3 台
    public var apps: [SignedApp]            // 5 个
    public var simulatedNow: Date           // 固定起点 + 可选倍速
    public var speed: Double                // 1x / 60x（1 分钟当 1 小时）
    public var scriptedFailures: [ScriptedFailure]
}
```

固定剧本（UI 验收必须同时看到 5 种状态，否则动画无法验证）：

| 设备 | App | 剩余 | 状态色 |
|---|---|---|---|
| iPhone 16 Pro (`iPhone17,1`, iOS 18.2, 无线) | OmniDemo | 5d 3h | Emerald 健康 |
| iPhone 16 Pro | HabitLoop | 28h | Amber 警告 |
| iPhone 16 Pro | FocusTimer（watch companion） | 6h | Coral 紧急 |
| iPad Pro 13" M4 (`iPad16,6`, iPadOS 18.2, 无线) | SketchBook | 正在续签 42% | Cyan 进行中 |
| Apple Watch Ultra 2 (`Watch7,5`, watchOS 11.2) | FocusTimer (watch) | 随 iPhone | 灰色随附 |

脚本化失败：第 2 次自动续签 HabitLoop 时注入 `deviceLocked`，30s（Demo 时间）后设备"解锁上线"，触发自动重试并成功——这是验收"失败重试 + 自动恢复"链路的唯一可靠方式。

Demo 的时钟：`DemoClock` 实现 `ClockProtocol`，`now = base + (elapsedReal × speed)`，并让 `sleep` 按倍速缩短。UI 的倒计时环因此会**肉眼可见地走动**，这是 Demo 的核心价值。

---

## 5. `OmniSignApp` 设计

### 5.1 窗口与控制器清单

| 组件 | 类型 | 关键配置 | 生命周期 |
|---|---|---|---|
| 菜单栏项 | `NSStatusItem`（要求 `LSUIElement` 下稳定）+ `NSMenu` | 模板图标（SF Symbol `signature` 或自绘），左键弹菜单/切换 HUD，右键菜单 | App 全程 |
| Notch HUD | `HUDPanel`（`NSPanel` 子类） | `styleMask: [.borderless, .nonactivatingPanel]`、`level: .statusBar`、`collectionBehavior: [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]`、`hidesOnDeactivate = false`、`isOpaque = false`、`backgroundColor = .clear`、`hasShadow = false`（自绘阴影） | 随 `settings.hudMode == .notch` |
| Edge Pill HUD | 同上，不同尺寸与内容 | 同上 + `isMovableByWindowBackground = true`（拖拽），拖动结束由代码吸附 | 随 `hudMode == .edge` |
| 主控台 | `WindowGroup("OmniSign")` / `NSWindow` | 最小 1040×720，默认 1240×820，`windowStyle(.hiddenTitleBar)` + `.unifiedCompact` | 按需创建 |
| 设置 | `Settings` scene（⌘,） | 与主控台共用 `RootStore` | 按需 |
| 引导（首次启动） | Sheet | 三条检查 + Demo 入口 | 首次 |

**HUD 与主窗口的关系**：HUD 是"显示器"不是"控制器"。点击 HUD 的"打开主控台"必须 `NSApp.activate(ignoringOtherApps: true)` 再 `openWindow`，否则窗口会出现在所有 App 之后。

### 5.2 `AppDelegate` 启动序列

```
applicationDidFinishLaunching
  1. 判断 settings.demoEnabled / ProcessInfo 是否 --demo
  2. 构建 backend（Live 或 Demo）
  3. StateStore.load()  →  结构损坏也继续（空状态）
  4. EnvironmentInspector.probe()（异步，不阻塞启动）
  5. 获取单实例锁；失败 → 只读模式
  6. scheduler.start()
  7. 创建 statusItem、HUDPanelController
  8. 订阅 scheduler.events → RootStore.apply(event)
  9. 注册 NSWorkspace.didWakeNotification / screensDidWake
```

退出：`applicationWillTerminate` → `scheduler.stop()` → 释放锁。**不要**在退出时等待在飞的 `xcodebuild`（用户点退出就该退出），但要把 job 状态写成 `pending` 以便下次启动恢复。

### 5.3 `RootStore`

```swift
@MainActor @Observable
public final class RootStore {
    var snapshot: SchedulerSnapshot
    var notices: [Notice]
    var hudMode: HUDMode
    var selectedDeviceID: UUID?
    var selectedSection: WorkbenchSection = .overview

    func apply(_ event: SchedulerEvent)
    func perform(_ action: Notice.Action)
    func renewAll()
    func toggleHUD(_ mode: HUDMode)
}
```

单向数据流：**Core 事件 → snapshot 替换 → 视图重绘**。视图不持有可变业务状态；HUD 的展开态、拖拽位置属于纯 UI 状态，留在视图/SwiftUI `@State` 里。

快照合并策略：`snapshotChanged` 直接整体替换（结构体值语义，SwiftUI diff 成本低）；`jobProgress` 只改对应 job 的 stage/progress，避免每 0.2s 全量重建导致倒计时环抖动。

---

## 6. 续签状态机

```
                    ┌──────────── cancel ────────────┐
                    │                                ▼
 [pending] ──start──▶ [running(stage)] ──ok──▶ [succeeded]  ◀── (7 天后重新 pending)
     ▲                    │
     │                    ├─ retryable error ──▶ [failed(attempt,n,nextRetryAt)] ──timer──┐
     │                    │                                                              │
     │                    └─ blocking error ──▶ [blocked(reason)] ──reconnect/unlock─────┘
     │                                                    │
     └──────────────── manual retry ──────────────────────┘
```

不变量：

1. `succeeded` 是不可逆终态，只能由"新一轮 pending"覆盖。
2. `running` 期间到达新的 timer 评估 → 忽略（幂等去重）。
3. 同一 `(appID, deviceID)` 最多一个非终态 job。
4. `cancelled` 只是 UI 终态，不写回 App 的 `expirationDate`。

---

## 7. 命令层与错误分类

### 7.1 `ProcessRunning`

```swift
public struct Command: Sendable {
    public var executable: URL
    public var arguments: [String]
    public var environment: [String: String]
    public var workingDirectory: URL?
    public var timeout: Duration
    public var stdoutLimit: Int          // 默认 1 MB，超出截断并标记
}

public struct CommandResult: Sendable {
    public var exitCode: Int32
    public var stdout: Data
    public var stderr: Data
    public var duration: TimeInterval
    public var wasTruncated: Bool
}

public protocol ProcessRunning: Sendable {
    func run(_ command: Command) async throws -> CommandResult
}

public struct SystemProcessRunner: ProcessRunning { /* Foundation.Process + Pipe + 超时 kill */ }
```

实现要点：

- 用 `Process` + 两个 `Pipe` 异步读，避免管道缓冲区写满造成死锁（`xcodebuild` 输出很大）。
- 超时用 `Task` + `withTaskCancellationHandler`；超时先 `terminate()`，2s 后 `kill(SIGKILL)`。
- 捕获 `terminationReason == .uncaughtSignal`，归类为 `processCrashed`。
- 统一注入环境：`PATH`、`DEVELOPER_DIR`、`HOME`、`LANG=en_US.UTF-8`（解析错误文本时依赖英文输出，不要继承中文 locale）。

### 7.2 错误分类表（`xcodebuild` / `devicectl` 文本 → `RenewalError`）

| 现象（stderr 关键字，大小写不敏感） | 归类 | 可重试 | 处理 |
|---|---|---|---|
| `No signing certificate` / `no profiles for` | `.signingFailed` | 否 | 提示检查 Xcode 账号/证书 |
| `Authentication failed` / `Invalid credentials` / `session expired` / `-1000` | `.authRequired` | 否 | 弹"在 Xcode 中重新登录 Apple ID"，深链 `open -a Xcode` |
| `maximum number of app IDs` / `has reached the limit` / `quota` | `.quotaExceeded` | 否（等 7 天窗口） | 显示配额环，建议复用已有 bundle id |
| `Developer Mode` / `developer mode is disabled` | `.developerModeDisabled` | 否 | 引导设备设置 → 隐私与安全性 → 开发者模式 |
| `device is locked` / `Locked` | `.deviceLocked` | 是（阻塞式） | `blocked(.deviceLocked)`，等待解锁事件 |
| `Unable to connect` / `timed out` / `not reachable` / `Device not found` | `.deviceUnreachable` | 是 | 退避重试 3 次后转 `blocked` |
| `The application does not have a valid signature` / `codesign_allocate` | `.codesignFailed` | 是 | 清理派生数据重试一次 |
| `This app contains an app extension` / `bundle identifier mismatch` | `.configurationInvalid` | 否 | 提示 scheme/bundle id 配置问题 |
| 其它非 0 退出 | `.unknown(text, exitCode)` | 是（最多 2 次） | 保留原始 stderr 供日志查看 |

`RenewalError` 定义：

```swift
public enum RenewalError: Error, Sendable, Codable, Equatable {
    case provisioningFailed(String)
    case projectUnreadable(String)
    case schemeNotFound(String)
    case signingFailed(String)
    case codesignFailed(String)
    case deviceLocked
    case deviceUnreachable
    case developerModeDisabled
    case authRequired
    case quotaExceeded
    case appLimitReached
    case installRejected(code: Int, message: String)
    case verificationFailed(String)
    case timeout(stage: RenewalStage)
    case cancelled
    case unknown(message: String, exitCode: Int32)

    public var isRetryable: Bool { ... }
    public var isBlocking: Bool { ... }      // 需等待外部事件而非计时
    public var localizedHint: String         // UI 提示语，中文
}
```

> 实施要求：错误文本解析必须是**纯函数**（`ErrorClassifier.classify(stderr:exitCode:)`），配 `xcodebuild-errors.json` fixture 做参数化测试。不要在执行路径里写 if-else 链。

### 7.3 日志

`logs/YYYY-MM-DD.jsonl`，每条：`{ts, level, event, jobID?, deviceID?, appID?, message, durationMs}`。**默认不记录**完整命令输出（含团队 ID 与设备 UDID 路径），只在 `settings.verboseLogging` 时写入，且 UDID 打码（前 4 后 4）。日志文件按天切割，保留 7 天。

---

## 8. Free Apple ID 约束与缓解

> 这是本项目存在的根本原因，也是所有 bug 报告的第一嫌疑。实施时所有策略都必须围绕这张表设计。

| 约束 | 具体表现 | OmniSign 缓解 |
|---|---|---|
| **7 天过期** | 免费 Personal Team 签发的 profile 自签发起 7×24h 失效，App 无法启动（闪退） | 默认阈值 48h 触发续签；15min 轮询；启动/唤醒/重连立即评估；HUD 倒计时到 `<12h` 变 Coral 并持续呼吸 |
| **每设备最多 3 个活跃 App** | 装第 4 个会替换或失败；用户常在"装新 App"时把续签好的挤掉 | 安装前读 `devicectl device info apps` 预检；设备卡片显示 `3/3`；超限时给出"替换哪一个"的选择器而不是硬失败 |
| **7 天内最多 10 个 App ID** | 每次新建 bundle id 消耗 1 个名额；续签同一 bundle id 不消耗 | `QuotaTracker` 7 天滑窗计数 + 环形配额指示；预检拦截并在设置页展示剩余额度与重置时间 |
| **Developer Mode 必须开启**（iOS 17+ 无线安装） | 未开启时安装报错，用户看不到原因 | Environment Doctor 检测 `isDeveloperModeEnabled`；失败卡片给出"设置 → 隐私与安全性 → 开发者模式"的操作步骤 |
| **首次配对必须走 USB/同一 Wi-Fi 信任** | 纯无线首次安装失败 | 首次安装提示"建议先用数据线连接一次并信任此电脑"；`transport == .wired` 时正常执行，不额外提示 |
| **watchOS App 无独立部署通道** | watch app 内嵌在 iPhone 包中，`devicectl` 不单独安装 | `isWatchCompanion` 标记；UI 显示"随 iPhone 部署"；`watchSync` 阶段只做确认与提示 |
| **Xcode 会话 / 2FA 过期** | `-allowProvisioningUpdates` 报认证错误，用户以为是网络问题 | 不存密码；识别 `authRequired` → 一键打开 Xcode 账号设置；重试前先复查账号状态 |
| **设备注册名额有限** | 新设备需要注册，超出后需移除旧设备 | Doctor 显示已注册设备数（从最近 profile 的 `ProvisionedDevices` 推断）；提示"在 developer.apple.com 移除不再使用的设备" |
| **Apple 服务端限流** | 短时间大量新 App ID 请求会被拒 | 全局限并发 2；同一 App 的失败重试必须走退避，不允许"点三次"立刻重试 |

> 免责声明必须写进 README 与首次启动引导：OmniSign 依赖 Apple 官方工具链与免费开发者计划，Apple 可随时调整策略；本项目不绕过任何签名校验。

---

## 9. Demo / Simulation Mode 规格

**目的**：没有 Xcode、没有 Apple ID、没有设备的用户第一次打开就能看到完整的"续签正在进行 / 倒计时下降 / 失败重试成功"的体验。这是产品的演示面，也是 CI 里 UI 逻辑的唯一可测路径。

### 9.1 进入方式（三条，全部必须可用）

1. 首次启动引导页的"先看看演示"按钮。
2. 设置 → 通用 → "演示模式" 开关（切换后重建 scheduler，保留 UI 位置）。
3. 命令行：`OmniSign --demo`（开发与截图用）。

### 9.2 行为契约

| 维度 | Demo 行为 |
|---|---|
| 设备发现 | 固定 3 台：iPhone 16 Pro（无线）、iPad Pro 13" M4（无线）、Apple Watch Ultra 2（随附） |
| 环境探测 | 全部 `pass`，但 `xcodeInstalled` 的 detail 写"演示模式：未检测真实环境" |
| 续签 | 阶段推进 6 步，每步 0.6–2.4s（带随机抖动）；进度条平滑插值 |
| 失败 | 第 2 次自动续签 HabitLoop → `deviceLocked`；Demo 时间 30s 后自动"解锁"并重试成功 |
| 倒计时 | 使用 `DemoClock`，倍速 60x（1 分钟 = 1 小时），倒计时环可见变化 |
| 持久化 | 写到 `~/Library/Application Support/OmniSign-Demo/`，与真实状态隔离，避免污染 |
| 退出 | 回到真实模式时**清空** Demo 状态，不做迁移 |
| 标识 | HUD 右上角常驻 `DEMO` 徽标（Cyan，10pt，圆角 4），主控台标题栏同步 |

### 9.3 实现约束

- `DemoRenewalBackend` 必须实现与 Live 完全相同的协议，不得在 UI 层出现 `if demo`。
- Demo 的"失败注入"通过 `DemoScenario.scriptedFailures` 声明，不用随机数（保证可复现、可截图对比）。
- Demo 模式下禁用"环境诊断修复"类动作（按钮置灰 + tooltip"演示模式不可用"）。

---

## 10. 安全与隐私

| 数据 | 处理 |
|---|---|
| Apple ID 密码 / 2FA | **永不接触**。认证完全交给 Xcode；OmniSign 只读 Xcode 已写入的账号缓存 |
| 签名证书 / 私钥 | 不导出、不复制。`codesign` 通过 Keychain 引用（`Apple Development: …`）签名 |
| `.mobileprovision` | 只读解析，缓存在 App Support；不含私钥，泄漏风险低，但仍按 0600 存 |
| 设备 UDID | 日志打码；UI 中默认隐藏（可在"关于"里查看完整值） |
| 项目路径 | 只在本地保存；不上报任何数据（项目**无网络上传代码**，除 Apple 工具链自身请求） |
| 子进程 | 不使用 `sh -c` 拼接命令，一律 `Process.executableURL + arguments`，杜绝 shell 注入 |
| 路径处理 | 所有用户输入路径过 `URL(fileURLWithPath:).standardized` 并校验存在性；拒绝包含 `..` 的 scheme 名 |
| 权限 | 不需要 Full Disk Access；不需要辅助功能权限；只申请 User Notifications（可选） |

唯一需要用户授权的系统能力：通知（可选）、网络（Apple 工具链出站）。如果实现"开机自启"，用 `SMAppService.mainApp`（macOS 13+），不要写 LaunchAgent plist。

---

## 11. 可测试性策略

### 11.1 测试金字塔

| 层 | 工具 | 覆盖 |
|---|---|---|
| 解析 / 分类纯函数 | Swift Testing `@Test` + 参数化 | `ProvisioningProfileParser.decodePlist`、`ErrorClassifier`、backoff 计算、配额滑窗 |
| actor 行为 | Swift Testing + `TestClock` | 调度器评估幂等、退避重试、阻塞恢复、取消 |
| 流水线编排 | FakeProcessRunner（录制/回放） | 6 个阶段的命令序列、超时、取消、错误映射 |
| 快照/状态 | 内存 `StateStore` | 原子写、损坏恢复、Live/Demo 隔离 |

### 11.2 关键测试（实施时必须存在）

```swift
@Test func profileParsingExtractsExpirationTeamAndDevices() throws
@Test(arguments: [
    (stderr: "No signing certificate", expected: RenewalError.signingFailed("")),
    (stderr: "Authentication failed", expected: .authRequired),
])
func errorClassification(stderr: String, expected: RenewalError)

@Test func backoffSequenceMatchesPolicyAndIsJittered()
@Test func schedulerIsIdempotentWithinSameThreshold() async throws
@Test func blockedJobRetriesOnDeviceReconnect() async throws
@Test func quotaWindowDropsEntriesOlderThanSevenDays()
@Test func snapshotSurvivesCorruptStateFile()
@Test func demoScenarioProducesFiveDistinctStates()
```

### 11.3 测试纪律

- 测试中 **禁止** `Task.sleep` 真实等待；一律用 `TestClock`（自实现 `ClockProtocol` 的 `ManualClock`）。
- 测试中 **禁止** 启动真实 `xcodebuild` / `devicectl`。CI 上没有 Xcode 环境。
- 每个测试自带 fixture，不共享可变全局状态。
- `swift test` 必须在 Apple Command Line Tools（无完整 Xcode）下通过——这意味着 Core 不能依赖 `XCTest` 的 macOS UI 能力，只用 Swift Testing。

---

## 12. 实施顺序与验收标准（Handoff）

> 给 Codex / DeepSeek Harness 的执行顺序。每个 Phase 结束必须是"`swift build` 干净 + `swift test` 全绿"。

### Phase 0 — 骨架（0.5 天）
- `Package.swift`、目录树、`Models` 全部类型（可先无逻辑）。
- **Done when**：`swift build` 通过；`OmniSignCore` 里 `grep -r "import AppKit\|import SwiftUI" Sources/OmniSignCore` 无结果。

### Phase 1 — 解析与分类（1 天）
- `ProvisioningProfileParser`（含 `decodePlist` 纯路径）、`ErrorClassifier`、`PlistValue` 解码。
- **Done when**：`profile-sample.plist` fixture 解出正确的 ExpirationDate / TeamID / Devices；9 条错误文本用例全部命中。

### Phase 2 — 发现与环境（1 天）
- `ProcessRunning` 真实实现 + `FakeProcessRunner`；`DeviceDiscoveryService`（含 watch 推导）；`EnvironmentInspector`。
- **Done when**：`devicectl-devices.json` fixture 解析出 2 台设备 + 1 个 watch 附属；缺失字段不崩溃。

### Phase 3 — 流水线（1.5 天）
- `SigningPipeline` 六阶段、超时、取消、产物定位、`codesign` 校验。
- **Done when**：录制回放测试覆盖"成功 / 设备锁定 / 认证失败 / 超时"四条路径；命令参数与本文档表格逐条一致。

### Phase 4 — 调度器（1.5 天）
- 评估、去重、退避、阻塞恢复、`StateStore`、`QuotaTracker`、单实例锁。
- **Done when**：`ManualClock` 推进 24h，断言的 job 序列与 §6 状态机一致；损坏状态文件可恢复。

### Phase 5 — Demo 后端（0.5 天）
- `DemoDataProvider` + `DemoRenewalBackend` + `DemoClock`。
- **Done when**：`swift test` 中断言 5 种状态齐全；Hashable/Identifiable 稳定（快照可 diff）。

### Phase 6 — App 外壳与 UI（3–4 天，配合 DESIGN.md）
- 菜单栏、HUD 两种模式、主控台五大区块、设置。
- **Done when**：Demo 模式下 "启动 → HUD 出现 → 悬停展开 → 点续签 → 进度 → 失败卡片 → 自动重试成功 → 倒计时更新" 全链路可复现。

### Phase 7 — 打包（0.5 天）
- `Scripts/bundle.sh`、`Info.plist`、ad-hoc 签名、`open .build/OmniSign.app` 可用。
- **Done when**：双击启动出现菜单栏图标；`LSUIElement` 生效（无 Dock 图标）；HUD 不夺焦点。

### 全局完成定义（Definition of Done）

1. `swift build -c release` 无 warning（至少无 `-warn-concurrency` 报错）。
2. `swift test` 全绿，且不依赖 Xcode.app。
3. Core 无 UI import；App 无 `Process()` 直接使用。
4. 断网、无设备、Demo 三种场景下 UI 都不崩、不空白（都有明确空状态）。
5. 文档中的每个"错误 → 提示"映射都有对应测试或 fixture。

---

## 13. 风险与未决项

| 风险 | 影响 | 决策 |
|---|---|---|
| `devicectl` JSON schema 随 Xcode 版本变化 | 设备列表解析失败 | 宽松解码 + 版本探测 + fixture 回归；解析失败时降级为"未知设备"而非崩溃 |
| `devicectl` 不支持 watch | 无法展示真实 watch 状态 | 以 iPhone 包内 `Watch/` 目录探测 companion 存在性，UI 标注"随附"而非"已安装" |
| `xcodebuild` 增量化偶发失败 | 续签变慢/失败 | 失败一次后清理 DerivedData 重试；记录该类失败率 |
| 免费账号额度政策变动 | 硬编码 10/3 失效 | 全部走 `AppleAccountStatus` 常量集中定义，UI 文案不写死数字 |
| 用户项目使用 CocoaPods/SPM 依赖 | `xcodebuild` 需先解析依赖 | v1 不自动执行 `pod install`；Doctor 检测 `Podfile` 且无 `Pods/` 时提示用户先手动安装 |
| 屏幕无刘海（外部显示器） | Notch HUD 无锚点 | 自动降级为"顶部中央 pill"，几何见 DESIGN.md §3.1 |
| 多显示器 | HUD 出现在错误屏幕 | 默认跟随"主显示器 + 最近一次所在屏幕"；设置中可选屏幕 |

---

*文档结束。UI 令牌、几何尺寸、动效参数与文案见 `DESIGN.md`。*
