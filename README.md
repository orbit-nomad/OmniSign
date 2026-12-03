# OmniSign

**A free, open-source, unified macOS automatic re-signing & wireless deployment platform for iPhone, iPad, and Apple Watch.**

一台 Mac 上的「Apple 免费开发签名管家」——基于 Xcode + 免费 Apple ID（Personal Team），为你的 **iPhone (iOS)**、**iPad (iPadOS)** 与 **Apple Watch (watchOS)** 提供统一的 **签名检测 · 定时续签 · 无线部署 · 失败重试** 服务。

---

## 架构总览

```text
macOS 主程序（OmniSign.app · Swift 6 + SwiftUI + AppKit）
  ├── Xcode + 免费 Apple ID (Personal Team)
  ▼
统一自动续签服务（OmniSignCore）
  ├── 签名检测（.mobileprovision 解析 & 设备已安装版本校验）
  ├── 定时续签（默认剩余 <48h 自动触发，支持唤醒 / 重连触发）
  ├── 无线部署（xcodebuild -allowProvisioningUpdates + xcrun devicectl）
  └── 失败重试（指数退避 1m→32m + 阻塞状态自动监听恢复）
  ▼
多端自动分发
  ├── iPhone (iOS App)
  ├── iPad (iPadOS App)
  └── Apple Watch (watchOS Companion App，随 iPhone 包自动同步)
```

详细架构与设计规范请参阅：
- [ARCHITECTURE.md](./ARCHITECTURE.md) — 分层架构、6 阶段流水线、并发模型、状态机与安全策略
- [DESIGN.md](./DESIGN.md) — 参考 `agent-hud-open` 与 Apple Fluid Interfaces 的三界面交互规范与 Design Tokens

---

## 核心特性

- **三表面交互体验（参考 `agent-hud-open` + Apple HIG）**
  - **Notch HUD（刘海吸附模式）**：无缝贴合 MacBook 刘海（非刘海屏自动降级顶部胶囊），通过呼吸光（绿 / 琥珀 / 珊瑚红 / 青色脉冲）一眼感知最紧迫的签名倒计时；悬停丝滑展开快捷面板与一键续签。
  - **Edge HUD Pill（屏幕边缘悬浮胶囊）**：可拖拽贴靠屏幕左 / 右 / 上边缘，支持橡皮筋阻尼与速度投射吸附。
  - **Main Workbench（macOS 主控台）**：原生毛玻璃侧栏，提供全局拓扑总览、设备与应用倒计时环、续签流水与退避日志、Environment Doctor 环境自检及策略设置。
- **第一等公民 Demo 模式（`--demo`）**：无需安装 Xcode 或连接真机，即可通过 60× 加速时钟完整体验 3 台设备（iPhone 16 Pro / iPad Pro M4 / Apple Watch Ultra 2）、5 种签名状态、6 阶段续签进度与失败自动重试。
- **免费 Apple ID 约束感知**：内置 7 天有效期倒计时、单设备 3 活跃 App 预检、7 天 10 App ID 滑动窗口配额追踪、Developer Mode 自检与 watchOS 随附状态展示。
- **零凭证存储**：OmniSign 永不读取、保存或代理你的 Apple ID 密码或 2FA 验证码，认证完全交由本机 Xcode 管理。

---

## 快速开始

### 环境要求
- macOS 14.0+（Apple Silicon / Intel）
- Swift 6.0+（仅编译和运行 Demo 模式只需 Apple Command Line Tools）
- 真实无线续签需安装 Xcode 15+ 并登录免费 Apple ID（Personal Team），目标设备开启「开发者模式」并完成一次配对。

### 构建与测试

```bash
# 编译
swift build

# 运行单元测试（Swift Testing，无需 Xcode.app）
swift test
```

### 打包并运行 `.app`

```bash
# 打包为 .build/OmniSign.app（自动 ad-hoc 签名）
./Scripts/bundle.sh

# 以 Demo 模式立即体验（无需 Xcode / 真机）
.build/OmniSign.app/Contents/MacOS/OmniSign --demo

# 以真实模式启动
open .build/OmniSign.app
```

---

## 免费 Apple ID 限制与免责声明

OmniSign 完全依赖 Apple 官方工具链（`xcodebuild`、`codesign`、`security`、`xcrun devicectl`）与 Apple 免费个人开发者计划（7 天有效期、每设备 3 个活跃 App、每 7 天 10 个 App ID）。本项目不绕过任何签名校验或系统限制；如 Apple 调整相关政策，具体配额以官方规则为准。

---

## 多 Agent 协作致谢

本项目由多 Agent 协同完成：
- **Gemini (Antigravity)** & **Claude Code**：架构设计、交互范式调研与 `ARCHITECTURE.md` / `DESIGN.md` 规划
- **Codex**：`OmniSignCore` 引擎与 `OmniSignApp` 原生 SwiftUI / AppKit 前端实现及代码审查
- **Antigravity**：最终构建、测试、打包验证与 GitHub 发布

---

## License

MIT License
