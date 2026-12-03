# OmniSign 前端美化与交互设计审计（Gemini 4 Neon）

> 审计依据：`emil-design-eng`（Emil Kowalski Design Engineering）、`apple-design`（WWDC Fluid Interfaces）、`choreograph`（Motion Choreography）与 `DESIGN.md`。

## 审计与升级清单（Before / After / Why）

| Before | After | Why |
| --- | --- | --- |
| `Tokens.swift` 定义了 `OS.Motion.press` / `pressScale` 但按钮无按压反馈 | 新增 `TactileButtonStyle`（pointer-down 立即 `scale(0.97)` + `OS.Motion.press` 弹簧，`Reduce Motion` 下仅用透明度）并应用到 HUD Chip、Edge Pill 设备环与交互行 | 遵循 `emil-design-eng` 与 `apple-design`：按下瞬间必须有反馈，等待松手才响应会让界面显得迟钝 |
| `WorkbenchCard` 静态渲染，未启用 `OS.Color.Surface.cardHover`，边缘缺乏玻璃受光层次 | 为 `WorkbenchCard` 增加 `interactive` 悬停态（平滑过渡到 `cardHover`、微妙阴影抬升）与顶部 0.5pt 玻璃高光渐变描边 | 遵循 `apple-design §12`：材质需通过顶边微光与悬停层次传达空间深度与可交互性 |
| `EdgePillHUDView` 鼠标从一个设备环移到下一个设备环时每次都重新等待 300ms | 记录 Tooltip 是否已激活：首次悬停 300ms，相邻设备环切换 0ms 瞬时更新；卡片退出后重置 | 遵循 `emil-design-eng` 工具提示规范：后续悬停跳过延迟能显著提升感知速度 |
| `Tokens.swift` 中 `toastOut` 使用 `Animation.easeIn(duration: 0.18)`；`NoticeStack` 仅纯淡入淡出；`NoticeCard` 拖拽关闭无跟手位移 | `toastOut` 改为 `easeOut(duration: 0.16)`；入场采用 `opacity + scale(0.96, anchor: .top) + offset(y: -6)`；`NoticeCard` 拖拽支持 1:1 向上跟手位移、向下橡皮筋阻尼及释放回弹/关闭 | `ease-in` 会让退场显得拖沓；`scale(0.96)` 比纯淡入更有物理实体感；1:1 拖拽与橡皮筋阻尼符合 Apple 流体手势规范 |
| `NotchHUDView`、`CountdownRing`、`OverviewView` 的倒计时与配额数字硬切跳变 | 为动态数字添加 `.contentTransition(.numericText(countsDown: true))` 并用 `reduceMotion` 守卫 | 原生 macOS/iOS 滚动数字质感，配合 `monospacedDigit` 消除抖动 |
| `OverviewView` 的 7 天 App ID 配额仅使用线性 `ProgressView`，`ArchitectureFlow` 卡片无活跃光晕 | 升级为动态分色 3/4 圆环仪表（Emerald → Amber → Coral）；续签进行时为「统一自动续签服务」节点叠加柔和青色光晕描边；`DevicesAppsView` 区分离线设备柔和视觉层级 | 对齐 `DESIGN.md` 视觉规范并强化「Mac → 服务 → 多端设备」的实时脉动感 |
