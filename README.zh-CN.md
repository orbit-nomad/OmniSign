<a id="top"></a>

<div align="center">

<h1>OmniSign</h1>

<p>
  <strong>一台 Mac 上的 Apple 免费开发自动续签平台</strong><br />
  <sub>基于 Xcode + 免费 Apple ID，统一为 iPhone、iPad 与 Apple Watch 提供签名检测、定时续签、无线部署与失败重试，零密码存储。</sub>
</p>

<p>
  <a href="https://github.com/orbit-nomad/OmniSign/stargazers"><img src="https://img.shields.io/github/stars/orbit-nomad/OmniSign?style=flat-square&logo=github&color=0284C7&labelColor=0F172A" alt="GitHub Stars" /></a>
  <img src="https://img.shields.io/badge/macOS-14--26%20Liquid%20Glass-0F172A?style=flat-square&logo=apple&logoColor=white" alt="macOS 14–26 Liquid Glass" />
  <img src="https://img.shields.io/badge/Swift-6.0%2B-F05138?style=flat-square&logo=swift&logoColor=white&labelColor=0F172A" alt="Swift 6.0+" />
  <img src="https://img.shields.io/badge/测试-148%20项通过-10B981?style=flat-square&labelColor=0F172A" alt="148 项测试通过" />
  <img src="https://img.shields.io/badge/凭证安全-零密码存储-0891B2?style=flat-square&labelColor=0F172A" alt="零凭证存储" />
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MIT-64748B?style=flat-square&labelColor=0F172A" alt="MIT License" /></a>
</p>

<p>
  <a href="./README.md">English</a> &nbsp;&middot;&nbsp; <strong>简体中文</strong>
</p>

<p>
  <a href="#why-omnisign">为何选择</a> &bull;
  <a href="#interface-showcase">界面预览</a> &bull;
  <a href="#framework-architecture">系统架构</a> &bull;
  <a href="#renewal-pipeline">六阶段流水线</a> &bull;
  <a href="#guardrails">免费额度感知</a> &bull;
  <a href="#quick-start">快速开始</a> &bull;
  <a href="./ARCHITECTURE.md">架构文档</a> &bull;
  <a href="./DESIGN.md">设计规范</a>
</p>

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/hero-zh-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/hero-zh-light.svg" />
  <img alt="OmniSign 架构与刘海 HUD 总览" src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/hero-zh-dark.svg" width="940" />
</picture>

<br />
<sub><em>页面中的全部界面展示与流程图均支持随 GitHub 与系统浅色 / 深色外观自动切换。</em></sub>

</div>

<br />

<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-light.svg" />
    <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-dark.svg" width="100%" alt="" />
  </picture>
</div>

<a id="why-omnisign"></a>

## 为何选择 OmniSign？

**OmniSign** 是基于 **Swift 6 + SwiftUI + AppKit** 构建的纯原生 macOS 签名管家。它完全建立在 Apple 官方开发者工具链（**Xcode + 免费 Apple ID Personal Team**）之上，将原本琐碎易忘的 7 天手动重签流程，转化为一套**有状态、可观测、可自动恢复**的后台续签与无线部署服务，统一守护 **iPhone (iOS)**、**iPad (iPadOS)** 与 **Apple Watch (watchOS)**。

| 对比维度 | 手动打开 Xcode 重签 | **OmniSign** |
| :--- | :--- | :--- |
| **7 天证书续签** | 极易遗忘，往往等到 App 闪退才发现过期 | 默认 `&lt; 48h` 自动触发，结合 15 分钟轮询、Mac 唤醒与设备重连即时续签 |
| **多设备状态感知** | 逐台连接查看，无法一目了然 | **Notch 刘海 HUD**、**Edge 边缘胶囊**与**主控台**共享同一套呼吸光健康度 |
| **免费账号配额限制** | 触及 3 App 或 10 App ID 上限时报错晦涩 | 安装前 `X / 3` 槽位预检 + 持久化 7 天 `10 App ID` 滑动窗口圆环仪表 |
| **Apple Watch 伴随包** | 独立安装报错难以排查 | 自动识别 watchOS 伴随关系，经配对 iPhone 验证同步交付 |
| **账号凭证安全** | 安全留存于本机 Xcode 与 Keychain | **零密码存储** — 永不读取、保存或代理你的 Apple ID 密码与 2FA 验证码 |
| **零真机上手体验** | 必须安装 Xcode 并连接真机 | 内置第一等公民 `--demo` 模式，60&times; 加速时钟模拟 3 台设备与故障恢复 |

> [!NOTE]
> **仅调用官方工具链 · 零凭证存储**：OmniSign 严格封装 `xcodebuild`、`codesign`、`security cms -D` 与 `xcrun devicectl`，认证与签名私钥完全留存在本机 Xcode 与 macOS Keychain，绝不绕过 Apple 安全校验。

<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-light.svg" />
    <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-dark.svg" width="100%" alt="" />
  </picture>
</div>

<a id="interface-showcase"></a>

## 三表面原生 Liquid Glass 交互

全面适配 macOS 26 **Liquid Glass** 液态玻璃材质（macOS 14–15 自动平滑回退），作为菜单栏常驻应用运行（`LSUIElement`），不占用 Dock、不抢占窗口焦点。下方所有界面图均随系统浅色 / 深色模式自动切换。

<table>
  <tr>
    <td width="50%" align="center" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-notch-hud-dark.png" />
        <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-notch-hud-light.png" />
        <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-notch-hud-dark.png" alt="OmniSign MacBook Notch HUD" width="100%" />
      </picture>
      <br />
      <strong>Notch HUD · MacBook 刘海吸附</strong><br />
      <sub>无缝贴合 MacBook 物理刘海（外接屏自动降级顶部胶囊）。静止态仅呈现柔和呼吸光与最短倒计时；悬停 150ms 以临界阻尼弹簧展开设备筹码、6 阶段进度点、一键续签与可拖拽关闭的修复卡片。</sub>
    </td>
    <td width="50%" align="center" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-edge-pill-dark.png" />
        <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-edge-pill-light.png" />
        <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-edge-pill-dark.png" alt="OmniSign Edge HUD Pill" width="100%" />
      </picture>
      <br />
      <strong>Edge HUD Pill · 屏幕边缘悬浮胶囊</strong><br />
      <sub>可自由吸附于屏幕左 / 右 / 上边缘，支持橡皮筋阻尼拖拽与速度投射吸附；设备图标嵌于环形有效期进度条内，相邻设备环连续悬停 0ms 瞬时切换摘要。</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-overview-dark.png" />
        <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-overview-light.png" />
        <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-overview-dark.png" alt="OmniSign 主控台总览视图" width="100%" />
      </picture>
      <br />
      <strong>主控台 · 总览拓扑与配额仪表</strong><br />
      <sub>实时呈现 Mac 到设备无线部署拓扑流、7 天 App ID 3/4 圆形配额仪表、最短到期提示卡片与按紧急程度排序的即将过期队列。</sub>
    </td>
    <td width="50%" align="center" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-devices-dark.png" />
        <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-devices-light.png" />
        <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-devices-dark.png" alt="OmniSign 主控台设备与描述文件检查器" width="100%" />
      </picture>
      <br />
      <strong>主控台 · 设备槽位与描述文件检查器</strong><br />
      <sub>实时展示每台设备的 <code>X / 3</code> 活跃槽位、Apple Watch 伴随关系，右侧原生检查器直接解析 <code>.mobileprovision</code> 权限与 Scheme 构建参数。</sub>
    </td>
  </tr>
</table>

<details>
<summary><strong>🌗 对比预览浅色与深色双风格界面</strong></summary>
<br />
<table>
  <tr>
    <th width="50%">☀️ 浅色模式 · Liquid Glass</th>
    <th width="50%">🌙 深色模式 · Liquid Glass</th>
  </tr>
  <tr>
    <td><img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-notch-hud-light.png" alt="Notch HUD 浅色模式" width="100%" /></td>
    <td><img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-notch-hud-dark.png" alt="Notch HUD 深色模式" width="100%" /></td>
  </tr>
  <tr>
    <td><img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-overview-light.png" alt="主控台总览浅色模式" width="100%" /></td>
    <td><img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-overview-dark.png" alt="主控台总览深色模式" width="100%" /></td>
  </tr>
</table>
<sub><em>由 Python 结合 macOS 原生字体与 SF Symbols 可复现渲染（<a href="https://github.com/orbit-nomad/OmniSign/blob/assets/assets/render_ui_showcase.py">render_ui_showcase.py</a>）。</em></sub>
</details>

### 核心能力一览

<table>
  <tr>
    <td width="50%" valign="top">
      <h4>纯原生 macOS 质感</h4>
      <ul>
        <li><strong>零 Electron 开销</strong>：纯 Swift 6 + SwiftUI + AppKit，严格并发与 <code>@MainActor</code> 前端状态隔离。</li>
        <li><strong>Fluid Interfaces 物理手感</strong>：临界阻尼弹簧展开、边缘吸附动效，完整支持系统降低动态效果与降低透明度回退。</li>
      </ul>
    </td>
    <td width="50%" valign="top">
      <h4>全局健康态与呼吸光语义</h4>
      <ul>
        <li>统一优先级函数（<code>failed &gt; urgent &gt; renewing &gt; warning &gt; healthy</code>）同步驱动 Notch HUD、Edge Pill、菜单栏图标与主控台。</li>
        <li><strong>一眼感知的节律</strong>：<code>Cyan #5AD8FF</code>（1.2s 续签中）· <code>Coral #FF6961</code>（1.6s &lt; 12h / 失败）· <code>Amber #FFB340</code>（2.8s &lt; 48h）· <code>Emerald #30D158</code>（4.0s 静息健康）。</li>
      </ul>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h4>高可靠后台续签引擎</h4>
      <ul>
        <li><strong>单设备串行锁</strong>：避免并发 <code>devicectl</code> 安装冲突，同时对全局任务进行并发限流。</li>
        <li><strong>自愈式自动恢复</strong>：指数退避重试、Mac 休眠唤醒触发，设备解锁或重新连入 Wi-Fi 后自动续跑队列。</li>
      </ul>
    </td>
    <td width="50%" valign="top">
      <h4>第一等公民 Demo 模式（<code>--demo</code>）</h4>
      <ul>
        <li><strong>零 Xcode、零真机即可完整体验</strong>：内置 60&times; 加速可注入时钟与确定性演示后端。</li>
        <li>开箱模拟 iPhone 16 Pro / iPad Pro M4 / Apple Watch Ultra 2 的 5 种健康态、6 阶段续签与解锁恢复流程。</li>
      </ul>
    </td>
  </tr>
</table>

<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-light.svg" />
    <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-dark.svg" width="100%" alt="" />
  </picture>
</div>

<a id="framework-architecture"></a>

## 系统框架架构

<div align="center">
  <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/framework.png" alt="OmniSign 系统框架架构图" width="100%" />
</div>

<br />

<a id="renewal-pipeline"></a>

## 六阶段确定性续签流水线

<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/pipeline-zh-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/pipeline-zh-light.svg" />
    <img alt="OmniSign 六阶段自动续签与无线部署流水线" src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/pipeline-zh-dark.svg" width="960" />
  </picture>
</div>

<br />

| 阶段 | 标识 | 核心动作 |
| :---: | :--- | :--- |
| **01** | `resolving` | 校验 `.xcodeproj` / `.xcworkspace`、Scheme 与设备配对状态，执行免费配额预检（每设备 3 App、7 天 10 App ID）。 |
| **02** | `provisioning` | 调用 `xcodebuild -allowProvisioningUpdates` 刷新 7 天个人团队描述文件并构建产物。 |
| **03** | `signing` | 校验 `codesign` 完整性与 Entitlements，必要时使用本地开发证书自动修复签名。 |
| **04** | `installing` | 经 `xcrun devicectl device install app` 无线静默覆盖安装，完整保留应用数据。 |
| **05** | `verifying` | 回查设备已安装版本，并通过 `security cms -D` 解析 `embedded.mobileprovision` 精确到期时间。 |
| **06** | `watchSync` | 确认内嵌于 iPhone 包中的 watchOS 伴随应用完成同步交付。 |

<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-light.svg" />
    <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-dark.svg" width="100%" alt="" />
  </picture>
</div>

<a id="guardrails"></a>

## 免费 Apple ID 约束与缓解机制

| Apple 免费账号限制 | OmniSign 的防护与应对 |
| :--- | :--- |
| **7 天证书过期** | 默认 `< 48h` 自动续签（可配置），支持 15 分钟轮询、Mac 唤醒与设备重连即时评估 |
| **每设备最多 3 个活跃 App** | 安装前查询 `devicectl` 预检，设备卡片实时呈现 `X / 3` 槽位占用 |
| **7 天最多注册 10 个 App ID** | 本地持久化 7 天滑动窗口配额账本，首页 3/4 圆环实时可视化剩余额度 |
| **iOS 17+ 需开启开发者模式** | `Environment Doctor` 自动探测并在 HUD 卡片提供逐步开启指引 |
| **watchOS 无独立安装通道** | 自动识别 Watch 伴随关系，标注「随 iPhone 伴随部署」避免误操作 |
| **Xcode 会话 / 2FA 过期** | 绝不保存密码；精准识别认证错误并一键跳转 Xcode 账号设置 |

<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-light.svg" />
    <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-dark.svg" width="100%" alt="" />
  </picture>
</div>

<a id="quick-start"></a>

## 快速开始

### 环境要求
- **系统**：macOS 14.0+（Apple Silicon / Intel；macOS 26+ 原生呈现 Liquid Glass）
- **编译与 Demo 体验**：Swift 6.0+（仅需 Apple Command Line Tools，无需完整 Xcode）
- **真实无线续签**：Xcode 15+ 并登录免费 Apple ID（Personal Team），目标设备开启「开发者模式」并完成一次配对

### 60 秒编译打包并启动

```bash
# 1. 克隆仓库并一键构建 Release 应用包（生成 .build/OmniSign.app 并完成 ad-hoc 签名）
git clone https://github.com/orbit-nomad/OmniSign.git
cd OmniSign
./Scripts/bundle.sh --release

# 2A. 立即以 Demo 模式体验（无需 Xcode 或真机）
.build/OmniSign.app/Contents/MacOS/OmniSign --demo

# 2B. 或以真实模式启动
open .build/OmniSign.app
```

<details>
<summary><strong>运行 148 项 Swift Testing 单元测试（零真机依赖）</strong></summary>

```bash
# 完整 Xcode 环境
swift test

# 仅安装 Command Line Tools 环境（显式指定 TestingMacros 插件路径）
swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

</details>

<details>
<summary><strong>目录结构与设计文档</strong></summary>

```text
OmniSign/
├── Package.swift                      # Swift 6 Package 清单（OmniSignCore / OmniSignApp / Tests）
├── ARCHITECTURE.md                    # 完整架构设计、并发模型、状态机与安全策略
├── DESIGN.md                          # 三表面前端交互规范、动效曲线与 Design Tokens
├── Resources/Info.plist               # LSUIElement 菜单栏常驻与本地网络权限配置
├── Scripts/bundle.sh                  # 一键编译、打包 .app 与 ad-hoc 签名脚本
├── Sources/
│   ├── OmniSignCore/                  # 纯核心引擎（零 AppKit / SwiftUI 依赖）
│   │   ├── Models/                    # 设备、应用、描述文件、任务、错误、健康态模型
│   │   ├── Infrastructure/            # 可注入 Clock、进程组安全 ProcessRunner、单实例文件锁
│   │   ├── Parsers/                   # .mobileprovision CMS/Plist 解析与错误分类器
│   │   ├── Services/                  # 设备发现、环境诊断、6 阶段流水线、配额账本、原子存储
│   │   ├── Scheduler/                 # 定时评估、退避重试与重连恢复调度器
│   │   └── Demo/                      # 60× 时钟与可脚本化演示后端
│   └── OmniSignApp/                   # 原生 macOS 前端（@MainActor 隔离）
│       ├── Design/                    # Design Tokens、玻璃材质、倒计时环、触感按钮与配额仪表
│       ├── State/                     # RootStore 单向数据流桥接与会话隔离进程封装
│       ├── HUD/                       # Notch HUD、Edge Pill HUD、NSPanel 控制器与提示卡片栈
│       └── Workbench/                 # 总览、设备与应用、续签日志、环境诊断、设置五大区块
└── Tests/OmniSignCoreTests/           # 13 个套件 / 148 个 Swift Testing 单元测试与 Fixtures
```

- **[ARCHITECTURE.md](./ARCHITECTURE.md)** — 分层架构、6 阶段续签流水线、并发安全与持久化设计
- **[DESIGN.md](./DESIGN.md)** — 视觉令牌、动效曲线、HUD 几何与无障碍降级规范

</details>

<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-light.svg" />
    <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-dark.svg" width="100%" alt="" />
  </picture>
</div>

<div align="center">
  <p>
    <sub>
      <strong>免责声明</strong>：OmniSign 完全依赖 Apple 官方工具链（<code>xcodebuild</code>、<code>codesign</code>、<code>security</code>、<code>xcrun devicectl</code>）与免费个人开发者计划，不绕过任何签名校验或系统安全机制。
    </sub>
  </p>
  <p>
    <sub>
      属于 <strong>orbit-nomad Apple Liquid Glass 原生生态套件</strong> &nbsp;&middot;&nbsp;
      <strong>OmniSign</strong> &nbsp;&bull;&nbsp;
      <a href="https://github.com/orbit-nomad/quorum-studio">Quorum Studio</a> &nbsp;&bull;&nbsp;
      <a href="https://github.com/orbit-nomad/research-hub">Research Hub</a>
    </sub>
  </p>
  <p>
    <sub>基于 <a href="./LICENSE">MIT License</a> 开源发布 &nbsp;&middot;&nbsp; <a href="#top">返回顶部 &uarr;</a></sub>
  </p>
</div>
