<div align="center">

<h1>OmniSign</h1>

<p>
  <strong>一台 Mac 上的 Apple 免费开发自动续签平台</strong><br />
  <sub>基于 Xcode + 免费 Apple ID，统一为 iPhone、iPad 与 Apple Watch 提供签名检测、定时续签、无线部署与失败重试。</sub>
</p>

<p>
  <img src="https://img.shields.io/badge/分类-Apple%20开发工具-4F46E5?style=for-the-badge" alt="分类：Apple 开发工具" />
  <img src="https://img.shields.io/badge/macOS-14--26%20Liquid%20Glass-0F172A?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 14-26 Liquid Glass" />
  <img src="https://img.shields.io/badge/Swift-6.0%2B-F05138?style=for-the-badge&logo=swift&logoColor=white" alt="Swift 6.0+" />
  <img src="https://img.shields.io/badge/测试-148%20项通过-10B981?style=for-the-badge" alt="148 项测试通过" />
  <img src="https://img.shields.io/badge/凭证安全-零密码存储-0891B2?style=for-the-badge" alt="零凭证存储" />
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MIT-475569?style=for-the-badge" alt="MIT License" /></a>
</p>

<p>
  <a href="./README.md">English</a> &nbsp;|&nbsp; <strong>简体中文</strong>
</p>

<p>
  <a href="#-系统框架架构">系统架构</a> &bull;
  <a href="#-核心亮点">核心亮点</a> &bull;
  <a href="#-三表面原生交互">三表面交互</a> &bull;
  <a href="#-六阶段续签流水线">六阶段流水线</a> &bull;
  <a href="#-免费-apple-id-约束与缓解">免费额度感知</a> &bull;
  <a href="#-快速开始">快速开始</a> &bull;
  <a href="./ARCHITECTURE.md">架构文档</a> &bull;
  <a href="./DESIGN.md">设计规范</a>
</p>

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/hero-zh-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/hero-zh-light.svg" />
  <img alt="OmniSign 架构与刘海 HUD 总览" src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/hero-zh-dark.svg" width="900" />
</picture>

</div>

---

**OmniSign** 是基于 **Swift 6 + SwiftUI + AppKit** 构建的 macOS 原生「签名管家」。它利用本机 **Xcode + 免费 Apple ID（Personal Team）**，将原本零散、易忘的 7 天过期手动重签流程，整合为一套**有状态、可观测、可自动恢复**的后台续签与无线部署服务，统一守护你的 **iPhone (iOS)**、**iPad (iPadOS)** 与 **Apple Watch (watchOS)**。

> [!NOTE]
> **零凭证存储**：OmniSign 永不读取、保存或代理你的 Apple ID 密码或 2FA 验证码，认证与签名私钥完全由本机 Xcode 与 macOS Keychain 保管。

---

## 🏗️ 系统框架架构

下图完整呈现了 OmniSign 从三大原生 macOS 界面、纯 Swift 6 Actor 核心引擎（`OmniSignCore`）到 Apple 官方工具链与无线部署的端到端系统框架——由 LaTeX/TikZ 与定制矢量风格图标排版绘制（[`assets/tex/framework.tex`](https://github.com/orbit-nomad/OmniSign/blob/assets/assets/tex/framework.tex) · [`assets/framework.pdf`](https://github.com/orbit-nomad/OmniSign/blob/assets/assets/framework.pdf) · [`assets/icons/`](https://github.com/orbit-nomad/OmniSign/tree/assets/assets/icons)）。

<div align="center">
  <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/framework.png" alt="OmniSign 系统框架架构图（LaTeX/TikZ 绘制）" width="100%" />
</div>

<details>
<summary><strong>重新编译 LaTeX 系统框架图</strong></summary>

```bash
git fetch origin assets && git checkout assets
cd assets/tex
pdflatex -interaction=nonstopmode -output-directory=/tmp framework.tex
cp /tmp/framework.pdf ../framework.pdf
gs -dSAFER -dBATCH -dNOPAUSE -sDEVICE=png16m -r300 \
   -dTextAlphaBits=4 -dGraphicsAlphaBits=4 \
   -sOutputFile=../framework.png ../framework.pdf
```

</details>

---

## ✨ 核心亮点

- **纯原生 macOS 质感**：使用 Swift 6 + SwiftUI + AppKit 构建，适配 macOS 26 Liquid Glass 材质（macOS 14–15 自动平滑回退），无 Electron 开销，作为菜单栏常驻应用运行（`LSUIElement`），不占用 Dock 空间、不打断当前窗口焦点。
- **一眼即知的状态 HUD**：灵感源自 `agent-hud-open` 与 Apple Fluid Interfaces——支持 **MacBook 刘海吸附（Notch HUD）** 与 **屏幕边缘悬浮胶囊（Edge Pill）**，状态呼吸光让你无需打开主窗口即可掌握最紧迫的签名倒计时。
- **高可靠后台续签引擎**：封装 `xcodebuild -allowProvisioningUpdates`、`codesign`、`security cms -D` 与 `xcrun devicectl`，具备 6 阶段进度追踪、单设备串行锁、全局并发限流、指数退避重试与设备重连自动恢复。
- **第一等公民 Demo 模式（`--demo`）**：无需安装 Xcode 或连接真机，内置 60× 加速时钟与 3 台模拟设备（iPhone 16 Pro / iPad Pro M4 / Apple Watch Ultra 2），开箱即可体验 5 种健康态、6 阶段续签进度与失败自动恢复。
- **零凭证存储**：认证与签名私钥完全由本机 Xcode 与 macOS Keychain 保管。

---

## 🖥️ 三表面原生交互

| 界面表面 | 设计定位 | 交互亮点 |
| :--- | :--- | :--- |
| **Notch HUD**<br /><sub>刘海吸附模式</sub> | 无缝贴合 MacBook 物理刘海（外接屏自动降级顶部胶囊） | 静止态仅呈现**呼吸状态光 + 最短倒计时**；悬停 150ms 以临界阻尼弹簧丝滑展开快捷面板，支持一键续签与可向上拖拽关闭的提示卡片 |
| **Edge HUD Pill**<br /><sub>屏幕边缘悬浮胶囊</sub> | 吸附于屏幕左 / 右 / 上边缘的轻量悬浮胶囊 | 设备图标嵌于环形有效期进度条内；拖拽支持**橡皮筋阻尼 + 速度投射吸附**；相邻设备环连续悬停 0ms 瞬时切换摘要 |
| **Main Workbench**<br /><sub>macOS 原生主控台</sub> | 面向完整管理与诊断的毛玻璃分栏工作台 | 五大区块：**总览拓扑**（含 3/4 配额圆环）、**设备与应用**（含 `.mobileprovision` 检查器）、**续签日志**、**Environment Doctor 环境自检**、**策略设置** |

### 界面示意图

<table>
  <tr>
    <td width="50%" align="center">
      <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-notch-hud.png" alt="OmniSign MacBook Notch HUD" width="100%" /><br />
      <sub><strong>Notch HUD（刘海吸附）</strong> — 无缝贴合 MacBook 物理刘海，呈现底部状态呼吸光、设备槽位筹码、6 阶段实时进度点与可操作提示卡片。</sub>
    </td>
    <td width="50%" align="center">
      <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-edge-pill.png" alt="OmniSign Edge HUD Pill" width="100%" /><br />
      <sub><strong>Edge HUD Pill（边缘悬浮胶囊）</strong> — 吸附于屏幕边缘的胶囊式设备环，点击或悬停即弹出设备应用列表与一键续签操作。</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-overview.png" alt="OmniSign 主控台总览视图" width="100%" /><br />
      <sub><strong>主控台 · 总览（Overview）</strong> — 实时 Mac 到设备拓扑流、7 天 App ID 3/4 配额圆环仪表与即将过期应用队列。</sub>
    </td>
    <td width="50%" align="center">
      <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-devices.png" alt="OmniSign 主控台设备与描述文件检查器" width="100%" /><br />
      <sub><strong>主控台 · 设备与描述文件检查器</strong> — 实时展示每台设备 <code>X / 3</code> 活跃槽位、Apple Watch 伴随关系与右侧 <code>.mobileprovision</code> 检查器。</sub>
    </td>
  </tr>
</table>

> *由 Python 结合 macOS 原生字体与 SF Symbols 程序化渲染（[render_ui_showcase.py](https://github.com/orbit-nomad/OmniSign/blob/assets/assets/render_ui_showcase.py)），对应内置 `--demo` 演示场景。*

### 全局健康态与呼吸光语义

所有界面（Notch HUD、Edge Pill、菜单栏图标、主控台）共享同一套状态判定优先级（`failed > urgent > renewing > warning > healthy`）：

| 状态 | 触发条件 | 颜色标识 | 视觉表现 |
| :--- | :--- | :--- | :--- |
| **续签中** (`renewing`) | 存在活跃续签任务 | `Cyan` `#5AD8FF` | 1.2s 青色脉冲 + 6 阶段进度点 |
| **失败 / 阻塞** (`failed`) | 任务失败、设备锁定或已过期 | `Coral` `#FF6961` | 1.6s 强呼吸 + 可操作修复卡片 |
| **紧急** (`urgent`) | 剩余有效期 `< 12h` | `Coral` `#FF6961` | 1.6s 强呼吸 + 倒计时高亮 |
| **预警** (`warning`) | 剩余有效期 `< 48h`（可配置） | `Amber` `#FFB340` | 2.8s 柔和呼吸 + 自动排入续签队列 |
| **健康** (`healthy`) | 剩余有效期 `≥ 48h` | `Emerald` `#30D158` | 4.0s 极弱静息呼吸，安静不打扰 |

---

## ⚙️ 六阶段续签流水线

<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/pipeline-zh-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/pipeline-zh-light.svg" />
    <img alt="OmniSign 六阶段自动续签与无线部署流水线" src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/pipeline-zh-dark.svg" width="940" />
  </picture>
  <br />
  <sub>由 LaTeX / TikZ 源码直接编译渲染（<a href="https://github.com/orbit-nomad/OmniSign/blob/assets/assets/tex/pipeline-zh-dark.tex">深色源码</a> · <a href="https://github.com/orbit-nomad/OmniSign/blob/assets/assets/tex/pipeline-zh-light.tex">浅色源码</a>）。</sub>
</div>

<br />

每次自动或手动续签都会依次经过 **6 个可观测、可中断的阶段**：

1. **`resolving`（解析与预检）** — 校验 `.xcodeproj` / `.xcworkspace`、Scheme 与设备配对状态，执行免费配额预检（每设备 3 App、7 天 10 App ID）。
2. **`provisioning`（刷新描述文件）** — 调用 `xcodebuild -allowProvisioningUpdates` 刷新 7 天个人团队描述文件并构建产物。
3. **`signing`（签名校验）** — 校验 `codesign` 签名完整性与 Entitlements，必要时使用开发证书自动修复。
4. **`installing`（无线部署）** — 经 `xcrun devicectl device install app` 无线静默覆盖安装，保留应用数据。
5. **`verifying`（回查验证）** — 回查设备已安装版本并通过 `security cms -D` 解析 `embedded.mobileprovision` 精确到期时间。
6. **`watchSync`（手表同步）** — 确认内嵌于 iPhone 包中的 watchOS 伴随应用完成同步部署。

---

## 🛡️ 免费 Apple ID 约束与缓解

| Apple 免费账号限制 | OmniSign 的应对机制 |
| :--- | :--- |
| **7 天证书过期** | 默认 `< 48h` 自动触发续签；支持 15 分钟轮询、Mac 唤醒与设备重连即时评估 |
| **每设备最多 3 个活跃 App** | 安装前查询 `devicectl` 预检，设备卡片实时显示 `X / 3` 槽位占用 |
| **7 天最多注册 10 个 App ID** | 本地持久化 7 天滑动窗口配额账本，首页 3/4 圆环实时可视化剩余额度 |
| **iOS 17+ 需开启开发者模式** | `Environment Doctor` 自动探测并在 HUD 卡片提供逐步开启指引 |
| **watchOS 无独立安装通道** | 自动识别 Watch 伴随关系，标注「随 iPhone 伴随部署」避免误操作 |
| **Xcode 会话 / 2FA 过期** | 绝不保存密码；精准识别认证错误并一键跳转 Xcode 账号设置 |

---

## 🚀 快速开始

### 环境要求
- **系统**：macOS 14.0+（Apple Silicon / Intel）
- **编译与 Demo 体验**：Swift 6.0+（仅需 Apple Command Line Tools，无需完整 Xcode）
- **真实无线续签**：安装 Xcode 15+ 并登录免费 Apple ID（Personal Team），目标设备开启「开发者模式」并完成一次配对

### 1. 克隆与构建
```bash
git clone https://github.com/orbit-nomad/OmniSign.git
cd OmniSign
swift build
```

### 2. 运行单元测试（148 项测试，零真机依赖）
```bash
# 完整 Xcode 环境
swift test

# 仅安装 Command Line Tools 环境（显式指定 TestingMacros 插件路径）
swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

### 3. 打包为 `OmniSign.app` 并启动
```bash
# Release 构建、组装 .build/OmniSign.app 并自动完成 ad-hoc 签名
./Scripts/bundle.sh --release

# 方式 A：以 Demo 模式立即体验（无需 Xcode 或真机）
.build/OmniSign.app/Contents/MacOS/OmniSign --demo

# 方式 B：以真实模式启动
open .build/OmniSign.app
```

---

## 📂 项目结构与文档

<details>
<summary><strong>点击展开完整目录树</strong></summary>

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

</details>

- **[ARCHITECTURE.md](./ARCHITECTURE.md)** — 分层架构、6 阶段续签流水线、并发安全与持久化设计
- **[DESIGN.md](./DESIGN.md)** — 参考 `agent-hud-open` 与 Apple HIG 的视觉令牌、动效参数与无障碍降级规范

---

## 免责声明

OmniSign 完全依赖 Apple 官方工具链（`xcodebuild`、`codesign`、`security`、`xcrun devicectl`）与 Apple 免费个人开发者计划。本项目**不绕过任何签名校验、证书有效期或系统安全机制**；如 Apple 调整相关政策，具体限制与配额以 Apple 官方规则为准。

## License

基于 [MIT License](./LICENSE) 开源发布。
