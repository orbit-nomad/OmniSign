<div align="center">

<h1>OmniSign</h1>

<p>
  <strong>Unified automatic re-signing &amp; wireless deployment for Apple devices on macOS.</strong><br />
  <sub>Keep your free-developer iPhone, iPad, and Apple Watch apps alive automatically — from a single Mac.</sub>
</p>

<p>
  <img src="https://img.shields.io/badge/Category-Apple%20DevTools-4F46E5?style=for-the-badge" alt="Category: Apple DevTools" />
  <img src="https://img.shields.io/badge/macOS-14--26%20Liquid%20Glass-0F172A?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 14-26 Liquid Glass" />
  <img src="https://img.shields.io/badge/Swift-6.0%2B-F05138?style=for-the-badge&logo=swift&logoColor=white" alt="Swift 6.0+" />
  <img src="https://img.shields.io/badge/Tests-148%20Passed-10B981?style=for-the-badge" alt="148 Tests Passed" />
  <img src="https://img.shields.io/badge/Credentials-Zero%20Stored-0891B2?style=for-the-badge" alt="Zero Stored Credentials" />
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MIT-475569?style=for-the-badge" alt="MIT License" /></a>
</p>

<p>
  <strong>English</strong> &nbsp;|&nbsp; <a href="./README.zh-CN.md">简体中文</a>
</p>

<p>
  <a href="#-framework-architecture">Framework</a> &bull;
  <a href="#-highlights">Highlights</a> &bull;
  <a href="#-three-native-surfaces">Three Surfaces</a> &bull;
  <a href="#-6-stage-renewal-pipeline">6-Stage Pipeline</a> &bull;
  <a href="#-free-apple-id-constraints--mitigations">Guardrails</a> &bull;
  <a href="#-quick-start">Quick Start</a> &bull;
  <a href="./ARCHITECTURE.md">Arch Spec</a> &bull;
  <a href="./DESIGN.md">Design Spec</a>
</p>

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/hero-en-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/hero-en-light.svg" />
  <img alt="OmniSign Architecture and Notch HUD Overview" src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/hero-en-dark.svg" width="900" />
</picture>

</div>

---

**OmniSign** is a native **Swift 6 + SwiftUI + AppKit** macOS utility that acts as a unified signing guardian for your personal Apple devices. Built on top of your local **Xcode + Free Apple ID (Personal Team)**, it turns fragile manual 7-day re-signing into a **stateful, observable, and automatically recoverable** background service covering **iPhone (iOS)**, **iPad (iPadOS)**, and **Apple Watch (watchOS)**.

> [!NOTE]
> **Zero Credential Storage**: OmniSign never reads, stores, or proxies your Apple ID password or 2FA codes. Authentication and signing keys remain strictly inside local Xcode and macOS Keychain.

---

## 🏗️ Framework Architecture

The diagram below shows OmniSign's end-to-end architecture across its three native macOS surfaces, pure Swift 6 actor core (`OmniSignCore`), official Apple developer toolchain, and wireless LAN deployment — typeset in LaTeX/TikZ with custom vector-style icons ([`assets/tex/framework.tex`](https://github.com/orbit-nomad/OmniSign/blob/assets/assets/tex/framework.tex) · [`assets/framework.pdf`](https://github.com/orbit-nomad/OmniSign/blob/assets/assets/framework.pdf) · [`assets/icons/`](https://github.com/orbit-nomad/OmniSign/tree/assets/assets/icons)).

<div align="center">
  <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/framework.png" alt="OmniSign Unified Apple Auto-Signing & Wireless Renewal Framework (LaTeX/TikZ)" width="100%" />
</div>

<details>
<summary><strong>Recompile the LaTeX Framework Diagram</strong></summary>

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

## ✨ Highlights

- **Pure Native macOS Craft**: Built with Swift 6, SwiftUI, and AppKit — featuring macOS 26 Liquid Glass materials (with seamless fallback on macOS 14–15), zero Electron overhead, silent menu bar execution (`LSUIElement`), and zero focus stealing.
- **Glanceable Status HUD**: Inspired by `agent-hud-open` and Apple Fluid Interfaces, featuring both a **MacBook Notch HUD** and a **dockable Edge Pill HUD** whose breathing glow surfaces your shortest expiry countdown at a glance.
- **Resilient Background Engine**: Wraps `xcodebuild -allowProvisioningUpdates`, `codesign`, `security cms -D`, and `xcrun devicectl` with 6-stage progress tracking, per-device serialization, exponential backoff retry, and automatic reconnect resume.
- **First-Class Demo Mode (`--demo`)**: Try the entire experience with zero Xcode or physical devices — powered by a 60× accelerated clock, 3 simulated devices (iPhone 16 Pro, iPad Pro M4, Apple Watch Ultra 2), 5 health states, and scripted failure recovery.
- **Zero Credential Storage**: Authentication and signing identities stay strictly inside Xcode and macOS Keychain.

---

## 🖥️ Three Native Surfaces

| Surface | Role | Interaction Highlights |
| :--- | :--- | :--- |
| **Notch HUD**<br /><sub>MacBook Notch / Top Island</sub> | Wraps seamlessly around the physical notch (auto-falls back to a sleek top pill on external displays) | Idle state shows only a **breathing glow + shortest countdown**; hovering 150 ms smoothly expands with a critically-damped spring into device chips, live renewal progress, one-click renew, and swipe-to-dismiss notice cards |
| **Edge HUD Pill**<br /><sub>Dockable Screen-Edge Capsule</sub> | Lightweight floating capsule snapped to the left, right, or top screen edge | Device icons sit inside live circular expiry rings; dragging supports **rubber-banding + velocity-projected edge snapping**; hovering across adjacent device rings updates summaries with zero subsequent delay |
| **Main Workbench**<br /><sub>Native Translucent Console</sub> | Full management, inspection, and diagnostics window | Five sections: **Overview** (live architecture topology & 3/4 quota gauge), **Devices & Apps** (with `.mobileprovision` inspector), **Renewal Logs**, **Environment Doctor**, and **Settings** |

### Interface Showcase

<table>
  <tr>
    <td width="50%" align="center">
      <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-notch-hud.png" alt="OmniSign MacBook Notch HUD" width="100%" /><br />
      <sub><strong>Notch HUD</strong> — Wraps the physical MacBook notch with breathing status glow, live stage dots, device slot chips, and actionable notice cards.</sub>
    </td>
    <td width="50%" align="center">
      <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-edge-pill.png" alt="OmniSign Edge HUD Pill" width="100%" /><br />
      <sub><strong>Edge HUD Pill</strong> — Dockable screen-edge capsule with circular expiry rings, instant device popover, and inline renewal progress.</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-overview.png" alt="OmniSign Main Workbench Overview" width="100%" /><br />
      <sub><strong>Main Workbench · Overview</strong> — Live Mac-to-device topology, 7-day App ID 3/4 quota gauge, and upcoming expiration queue.</sub>
    </td>
    <td width="50%" align="center">
      <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-devices.png" alt="OmniSign Main Workbench Devices and Inspector" width="100%" /><br />
      <sub><strong>Main Workbench · Devices &amp; Inspector</strong> — Per-device <code>X / 3</code> active app slots, companion watch tracking, and <code>.mobileprovision</code> inspector.</sub>
    </td>
  </tr>
</table>

> *Rendered directly via Python + macOS system fonts & SF Symbols ([render_ui_showcase.py](https://github.com/orbit-nomad/OmniSign/blob/assets/assets/render_ui_showcase.py)), illustrating OmniSign's three native Liquid Glass surfaces with the built-in `--demo` scenario.*

### Unified Health & Breathing Glow Semantics

Every surface derives its color, icon, and breathing rhythm from a single priority function (`failed > urgent > renewing > warning > healthy`):

| Level | Condition | Color Token | Visual Behavior |
| :--- | :--- | :--- | :--- |
| **Renewing** (`renewing`) | Active renewal job running | `Cyan` `#5AD8FF` | 1.2 s pulse + 6-stage dot progress |
| **Failed / Blocked** (`failed`) | Failed, device locked, or expired | `Coral` `#FF6961` | 1.6 s strong glow + actionable HUD card |
| **Urgent** (`urgent`) | Remaining validity `< 12h` | `Coral` `#FF6961` | 1.6 s strong glow + highlighted countdown |
| **Warning** (`warning`) | Remaining validity `< 48h` (configurable) | `Amber` `#FFB340` | 2.8 s gentle glow + auto-enqueued renewal |
| **Healthy** (`healthy`) | Remaining validity `≥ 48h` | `Emerald` `#30D158` | 4.0 s whisper-quiet resting glow |

---

## ⚙️ 6-Stage Renewal Pipeline

<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/pipeline-en-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/pipeline-en-light.svg" />
    <img alt="OmniSign 6-Stage Auto-Resign and Wireless Deployment Pipeline" src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/pipeline-en-dark.svg" width="940" />
  </picture>
  <br />
  <sub>Rendered directly from LaTeX / TikZ source (<a href="https://github.com/orbit-nomad/OmniSign/blob/assets/assets/tex/pipeline-en-dark.tex">dark</a> · <a href="https://github.com/orbit-nomad/OmniSign/blob/assets/assets/tex/pipeline-en-light.tex">light</a>).</sub>
</div>

<br />

Each renewal job executes deterministically across six observable, cancellable stages:

1. **`resolving`** — Validates `.xcodeproj` / `.xcworkspace`, scheme, pairing status, and free-tier quota (`3 apps/device`, `10 App IDs / 7 days`).
2. **`provisioning`** — Runs `xcodebuild -allowProvisioningUpdates` to refresh the 7-day Personal Team provisioning profile and build the target.
3. **`signing`** — Verifies `codesign` integrity and entitlements, repairing with your local Development identity if needed.
4. **`installing`** — Deploys wirelessly via `xcrun devicectl device install app`, updating the app in place without losing user data.
5. **`verifying`** — Queries the installed build on-device and parses `embedded.mobileprovision` via `security cms -D` as the source of truth.
6. **`watchSync`** — Confirms embedded watchOS companion delivery through the paired iPhone.

---

## 🛡️ Free Apple ID Constraints & Mitigations

| Apple Free-Tier Constraint | How OmniSign Handles It |
| :--- | :--- |
| **7-day certificate expiry** | Auto-renews by default at `< 48h` remaining via 15-minute scheduler, Mac wake events, and device reconnect triggers |
| **Max 3 active apps per device** | Preflights installed developer apps via `devicectl` and displays live `X / 3` slot badges on every device card |
| **Max 10 App IDs per 7 days** | Tracks a durable 7-day sliding-window quota ledger with an interactive 3/4 circular gauge on the Overview |
| **Developer Mode required (iOS 17+)** | Detected automatically by Environment Doctor with step-by-step remediation guidance |
| **No standalone watchOS install channel** | Detects watchOS companion bundles and clearly marks Watch apps as deployed via their paired iPhone |
| **Xcode session / 2FA expiration** | Zero passwords stored; classifies auth errors cleanly and opens Xcode Accounts with one click |

---

## 🚀 Quick Start

### Prerequisites
- **OS**: macOS 14.0+ (Apple Silicon or Intel)
- **Building & Demo Mode**: Swift 6.0+ (Apple Command Line Tools alone is sufficient — no full Xcode required)
- **Live Wireless Renewal**: Xcode 15+ signed in with a Free Apple ID (Personal Team), Developer Mode enabled on target devices, and one-time device pairing completed

### 1. Clone & Build
```bash
git clone https://github.com/orbit-nomad/OmniSign.git
cd OmniSign
swift build
```

### 2. Run Unit Tests (148 Tests, Zero Physical Devices Required)
```bash
# With full Xcode installed
swift test

# With Command Line Tools only (explicitly pass the TestingMacros plugin path)
swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

### 3. Bundle `OmniSign.app` & Launch
```bash
# Build Release binary, assemble .build/OmniSign.app, and ad-hoc sign
./Scripts/bundle.sh --release

# Option A: Experience Demo Mode immediately (no Xcode or devices needed)
.build/OmniSign.app/Contents/MacOS/OmniSign --demo

# Option B: Launch Live Mode
open .build/OmniSign.app
```

---

## 📂 Project Structure & Documentation

<details>
<summary><strong>Expand full repository layout</strong></summary>

```text
OmniSign/
├── Package.swift                      # Swift 6 Package manifest (OmniSignCore / OmniSignApp / Tests)
├── ARCHITECTURE.md                    # System architecture, concurrency model, state machines & security
├── DESIGN.md                          # Three-surface UI spec, spring physics, tokens & accessibility
├── Resources/Info.plist               # LSUIElement menu bar app & local network usage metadata
├── Scripts/bundle.sh                  # Release build, .app bundle assembly & ad-hoc codesign script
├── Sources/
│   ├── OmniSignCore/                  # Pure Swift 6 core library (zero AppKit / SwiftUI imports)
│   │   ├── Models/                    # Device, SignedApp, Profile, Job, Error, HealthLevel & Snapshot types
│   │   ├── Infrastructure/            # Injectable Clock, process-group ProcessRunner & single-instance lock
│   │   ├── Parsers/                   # .mobileprovision CMS/Plist parser & stderr ErrorClassifier
│   │   ├── Services/                  # Discovery, EnvironmentDoctor, 6-stage SigningPipeline, Quota & StateStore
│   │   ├── Scheduler/                 # Periodic evaluator, exponential backoff & reconnect recovery
│   │   └── Demo/                      # 60x accelerated clock & deterministic scripted Demo backend
│   └── OmniSignApp/                   # Native macOS app (@MainActor isolated)
│       ├── Design/                    # Design tokens, glass materials, countdown ring, tactile buttons & quota gauge
│       ├── State/                     # RootStore unidirectional bridge & session-scoped process runner
│       ├── HUD/                       # Notch HUD, Edge Pill HUD, NSPanel controller & swipeable notice stack
│       └── Workbench/                 # Overview, Devices & Apps, Renewal Logs, Environment Doctor & Settings
└── Tests/OmniSignCoreTests/           # 13 suites / 148 Swift Testing unit tests & realistic fixtures
```

</details>

- **[ARCHITECTURE.md](./ARCHITECTURE.md)** — Full architecture, 6-stage pipeline contracts, concurrency & persistence guarantees
- **[DESIGN.md](./DESIGN.md)** — Complete UI tokens, motion curves, HUD geometry & accessibility specifications

---

## Disclaimer

OmniSign relies exclusively on Apple's official developer toolchain (`xcodebuild`, `codesign`, `security`, `xcrun devicectl`) and Apple's Free Personal Team program. It **never bypasses** code-signing verification, certificate expiration, or platform security policies. Quotas and limits remain governed by Apple.

## License

Released under the [MIT License](./LICENSE).
