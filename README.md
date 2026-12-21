<a id="top"></a>

<div align="center">

<h1>OmniSign</h1>

<p>
  <strong>Unified automatic re-signing &amp; wireless deployment for Apple devices on macOS.</strong><br />
  <sub>Keep your free-developer iPhone, iPad, and Apple Watch apps alive automatically — from a single Mac, with zero stored passwords.</sub>
</p>

<p>
  <a href="https://github.com/orbit-nomad/OmniSign/stargazers"><img src="https://img.shields.io/github/stars/orbit-nomad/OmniSign?style=flat-square&logo=github&color=0284C7&labelColor=0F172A" alt="GitHub Stars" /></a>
  <img src="https://img.shields.io/badge/macOS-14--26%20Liquid%20Glass-0F172A?style=flat-square&logo=apple&logoColor=white" alt="macOS 14–26 Liquid Glass" />
  <img src="https://img.shields.io/badge/Swift-6.0%2B-F05138?style=flat-square&logo=swift&logoColor=white&labelColor=0F172A" alt="Swift 6.0+" />
  <img src="https://img.shields.io/badge/Tests-148%20Passed-10B981?style=flat-square&labelColor=0F172A" alt="148 Tests Passed" />
  <img src="https://img.shields.io/badge/Credentials-Zero%20Stored-0891B2?style=flat-square&labelColor=0F172A" alt="Zero Stored Credentials" />
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MIT-64748B?style=flat-square&labelColor=0F172A" alt="MIT License" /></a>
</p>

<p>
  <strong>English</strong> &nbsp;&middot;&nbsp; <a href="./README.zh-CN.md">简体中文</a>
</p>

<p>
  <a href="#why-omnisign">Why OmniSign</a> &bull;
  <a href="#interface-showcase">Interface Showcase</a> &bull;
  <a href="#framework-architecture">Architecture</a> &bull;
  <a href="#renewal-pipeline">6-Stage Pipeline</a> &bull;
  <a href="#guardrails">Guardrails</a> &bull;
  <a href="#quick-start">Quick Start</a> &bull;
  <a href="./ARCHITECTURE.md">Arch Spec</a> &bull;
  <a href="./DESIGN.md">Design Spec</a>
</p>

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/hero-en-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/hero-en-light.svg" />
  <img alt="OmniSign Architecture and Notch HUD Overview" src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/hero-en-dark.svg" width="940" />
</picture>

<br />
<sub><em>All visual previews and diagrams automatically adapt to your GitHub &amp; macOS Light / Dark appearance.</em></sub>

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

## Why OmniSign?

**OmniSign** is a pure native **Swift 6 + SwiftUI + AppKit** macOS signing guardian built exclusively on Apple's official developer toolchain (**Xcode + Free Apple ID Personal Team**). It turns fragile 7-day manual re-signing across **iPhone (iOS)**, **iPad (iPadOS)**, and **Apple Watch (watchOS)** into a stateful, observable, and automatically recoverable background service.

| Dimension | Manual Xcode Re-Signing | **OmniSign** |
| :--- | :--- | :--- |
| **7-Day Expiry Renewal** | Easy to forget until apps crash on launch | Auto-renews at `< 48h` via 15-min scheduler, Mac wake &amp; Wi-Fi reconnect |
| **Multi-Device Visibility** | Open Xcode &amp; inspect devices one by one | **Notch HUD**, **Edge Pill**, and **Workbench** share one live breathing-glow health priority |
| **Free-Tier Quotas** | Cryptic errors at 3-app or 10-App-ID limits | Live `X / 3` device slot preflight + durable 7-day `10 App ID` sliding-window gauge |
| **Apple Watch Companions** | Confusing standalone install failures | Auto-detects watchOS companion bundles &amp; verifies delivery through paired iPhone |
| **Credential Security** | Safe inside Xcode &amp; Keychain | **Zero Credential Storage** — never reads, stores, or proxies Apple ID passwords or 2FA |
| **Zero-Hardware Evaluation** | Requires Xcode &amp; physical iOS devices | First-class `--demo` mode with 60&times; clock, 3 simulated devices &amp; scripted recovery |

> [!NOTE]
> **Official Toolchain Only · Zero Credential Storage**: OmniSign strictly wraps `xcodebuild`, `codesign`, `security cms -D`, and `xcrun devicectl`. Authentication and signing keys stay inside local Xcode and macOS Keychain — never bypasses Apple signing policies.

<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-light.svg" />
    <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-dark.svg" width="100%" alt="" />
  </picture>
</div>

<a id="interface-showcase"></a>

## Three Native Liquid Glass Surfaces

Crafted with macOS 26 **Liquid Glass** materials (with seamless visual fallback on macOS 14–15), silent menu bar execution (`LSUIElement`), and zero focus stealing. Every preview below follows your system appearance automatically.

<table>
  <tr>
    <td width="50%" align="center" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-notch-hud-dark.png" />
        <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-notch-hud-light.png" />
        <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-notch-hud-dark.png" alt="OmniSign MacBook Notch HUD" width="100%" />
      </picture>
      <br />
      <strong>Notch HUD · MacBook Top Island</strong><br />
      <sub>Wraps seamlessly around the physical notch (auto-falls back to a top pill on external displays). Idle state breathes gently with the shortest countdown; hovering 150 ms expands into device chips, 6-stage progress dots, one-click renew, and swipeable notices.</sub>
    </td>
    <td width="50%" align="center" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-edge-pill-dark.png" />
        <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-edge-pill-light.png" />
        <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-edge-pill-dark.png" alt="OmniSign Edge HUD Pill" width="100%" />
      </picture>
      <br />
      <strong>Edge HUD Pill · Dockable Screen Capsule</strong><br />
      <sub>Snaps to the left, right, or top screen edge with rubber-banding &amp; velocity-projected edge magnetism. Circular expiry rings surround each device icon; gliding across adjacent rings updates summaries with 0 ms delay.</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-overview-dark.png" />
        <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-overview-light.png" />
        <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-overview-dark.png" alt="OmniSign Main Workbench Overview" width="100%" />
      </picture>
      <br />
      <strong>Main Workbench · Overview &amp; Topology</strong><br />
      <sub>Live Mac-to-device signing topology, interactive 3/4 circular 7-day App ID quota gauge, shortest-expiry callout, and prioritized upcoming renewal queue.</sub>
    </td>
    <td width="50%" align="center" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-devices-dark.png" />
        <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-devices-light.png" />
        <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-devices-dark.png" alt="OmniSign Main Workbench Devices and Inspector" width="100%" />
      </picture>
      <br />
      <strong>Main Workbench · Devices &amp; Profile Inspector</strong><br />
      <sub>Per-device <code>X / 3</code> active app slot badges, companion watchOS tracking, and an inline <code>.mobileprovision</code> CMS/Plist inspector with build scheme controls.</sub>
    </td>
  </tr>
</table>

<details>
<summary><strong>🌗 Preview Light &amp; Dark Appearance Side-by-Side</strong></summary>
<br />
<table>
  <tr>
    <th width="50%">☀️ Light Mode · Liquid Glass</th>
    <th width="50%">🌙 Dark Mode · Liquid Glass</th>
  </tr>
  <tr>
    <td><img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-notch-hud-light.png" alt="Notch HUD Light" width="100%" /></td>
    <td><img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-notch-hud-dark.png" alt="Notch HUD Dark" width="100%" /></td>
  </tr>
  <tr>
    <td><img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-overview-light.png" alt="Workbench Overview Light" width="100%" /></td>
    <td><img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/ui-workbench-overview-dark.png" alt="Workbench Overview Dark" width="100%" /></td>
  </tr>
</table>
<sub><em>Deterministically rendered on macOS using system fonts &amp; SF Symbols (<a href="https://github.com/orbit-nomad/OmniSign/blob/assets/assets/render_ui_showcase.py">render_ui_showcase.py</a>).</em></sub>
</details>

### Core Capabilities

<table>
  <tr>
    <td width="50%" valign="top">
      <h4>Pure Native macOS Craft</h4>
      <ul>
        <li><strong>Zero Electron Overhead</strong>: Pure Swift 6 + SwiftUI + AppKit with strict concurrency and <code>@MainActor</code> UI isolation.</li>
        <li><strong>Fluid Interfaces &amp; Motion</strong>: Critically-damped spring expansion, rubber-band edge snapping, and full Reduce Motion / Reduce Transparency accessibility fallbacks.</li>
      </ul>
    </td>
    <td width="50%" valign="top">
      <h4>Unified Health &amp; Breathing Glow</h4>
      <ul>
        <li>Single priority engine (<code>failed &gt; urgent &gt; renewing &gt; warning &gt; healthy</code>) drives Notch HUD, Edge Pill, Menu Bar icon, and Workbench simultaneously.</li>
        <li><strong>Rhythmic Calm</strong>: <code>Cyan #5AD8FF</code> (1.2 s renewing) · <code>Coral #FF6961</code> (1.6 s &lt; 12h / failed) · <code>Amber #FFB340</code> (2.8 s &lt; 48h) · <code>Emerald #30D158</code> (4.0 s healthy).</li>
      </ul>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h4>Resilient Background Engine</h4>
      <ul>
        <li><strong>Per-Device Serialization</strong>: Prevents conflicting <code>devicectl</code> installs while bounding global concurrency.</li>
        <li><strong>Self-Healing Recovery</strong>: Exponential backoff retry, Mac sleep/wake triggers, and automatic resume when an iPhone unlocks or rejoins Wi-Fi.</li>
      </ul>
    </td>
    <td width="50%" valign="top">
      <h4>First-Class Demo Mode (<code>--demo</code>)</h4>
      <ul>
        <li><strong>No Xcode or Devices Needed</strong>: Powered by a 60&times; accelerated injectable clock and deterministic demo backend.</li>
        <li>Simulates iPhone 16 Pro, iPad Pro M4, and Apple Watch Ultra 2 across all 5 health states and scripted lock-recovery flows.</li>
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

## Framework Architecture

<div align="center">
  <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/framework.png" alt="OmniSign Unified Apple Auto-Signing & Wireless Renewal Framework" width="100%" />
</div>

<br />

<a id="renewal-pipeline"></a>

## 6-Stage Deterministic Renewal Pipeline

<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/pipeline-en-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/pipeline-en-light.svg" />
    <img alt="OmniSign 6-Stage Auto-Resign and Wireless Deployment Pipeline" src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/pipeline-en-dark.svg" width="960" />
  </picture>
</div>

<br />

| Stage | Name | What Happens |
| :---: | :--- | :--- |
| **01** | `resolving` | Validates `.xcodeproj` / `.xcworkspace`, scheme, pairing status, and free-tier quotas (`3 apps/device`, `10 App IDs / 7d`). |
| **02** | `provisioning` | Runs `xcodebuild -allowProvisioningUpdates` to refresh the 7-day Personal Team profile and compile the target. |
| **03** | `signing` | Verifies `codesign` integrity and entitlements, repairing with your local Development certificate when required. |
| **04** | `installing` | Deploys wirelessly via `xcrun devicectl device install app`, updating in place while preserving user data. |
| **05** | `verifying` | Queries the installed build and parses `embedded.mobileprovision` via `security cms -D` as the source of truth. |
| **06** | `watchSync` | Confirms embedded watchOS companion delivery through the paired iPhone. |

<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-light.svg" />
    <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-dark.svg" width="100%" alt="" />
  </picture>
</div>

<a id="guardrails"></a>

## Free Apple ID Constraints &amp; Guardrails

| Apple Free-Tier Constraint | How OmniSign Protects Your Workflow |
| :--- | :--- |
| **7-day certificate expiry** | Auto-renews at `< 48h` remaining (configurable) via 15-min scheduler, Mac wake events, and device reconnects |
| **Max 3 active apps per device** | Preflights installed developer apps via `devicectl` and displays live `X / 3` slot badges on every device card |
| **Max 10 App IDs per 7 days** | Tracks a durable 7-day sliding-window quota ledger with an interactive 3/4 circular gauge on Overview |
| **Developer Mode required (iOS 17+)** | Detected automatically by Environment Doctor with step-by-step remediation guidance in the HUD |
| **No standalone watchOS install channel** | Recognizes watchOS companion bundles and tracks Watch deployment via the paired iPhone |
| **Xcode session / 2FA expiration** | Zero passwords stored; classifies auth errors cleanly and opens Xcode Accounts with one click |

<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-light.svg" />
    <img src="https://raw.githubusercontent.com/orbit-nomad/OmniSign/assets/assets/divider-dark.svg" width="100%" alt="" />
  </picture>
</div>

<a id="quick-start"></a>

## Quick Start

### Prerequisites
- **macOS 14.0+** (Apple Silicon or Intel; macOS 26+ enables native Liquid Glass)
- **Building &amp; Demo Mode**: Swift 6.0+ (Command Line Tools alone is sufficient — no full Xcode required)
- **Live Wireless Renewal**: Xcode 15+ signed in with a Free Apple ID (Personal Team), Developer Mode enabled on target devices, and one-time pairing completed

### Build, Bundle &amp; Launch in 60 Seconds

```bash
# 1. Clone & build Release bundle (.build/OmniSign.app, ad-hoc signed)
git clone https://github.com/orbit-nomad/OmniSign.git
cd OmniSign
./Scripts/bundle.sh --release

# 2A. Try Demo Mode immediately (zero Xcode or physical devices needed)
.build/OmniSign.app/Contents/MacOS/OmniSign --demo

# 2B. Or launch Live Mode
open .build/OmniSign.app
```

<details>
<summary><strong>Run the 148-Test Swift Testing Suite</strong></summary>

```bash
# With full Xcode installed
swift test

# With Command Line Tools only (pass TestingMacros plugin path explicitly)
swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

</details>

<details>
<summary><strong>Repository Structure &amp; Design Specifications</strong></summary>

```text
OmniSign/
├── Package.swift                      # Swift 6 Package manifest (OmniSignCore / OmniSignApp / Tests)
├── ARCHITECTURE.md                    # Concurrency model, 6-stage contracts, state machines & security
├── DESIGN.md                          # Three-surface UI spec, spring physics, tokens & accessibility
├── Resources/Info.plist               # LSUIElement menu bar app & local network usage metadata
├── Scripts/bundle.sh                  # Release build, .app bundle assembly & ad-hoc codesign script
├── Sources/
│   ├── OmniSignCore/                  # Pure Swift 6 core library (zero AppKit / SwiftUI imports)
│   │   ├── Models/                    # Device, SignedApp, Profile, Job, Error, HealthLevel & Snapshot
│   │   ├── Infrastructure/            # Injectable Clock, process-group ProcessRunner & single-instance lock
│   │   ├── Parsers/                   # .mobileprovision CMS/Plist parser & stderr ErrorClassifier
│   │   ├── Services/                  # Discovery, EnvironmentDoctor, 6-stage SigningPipeline, Quota & StateStore
│   │   ├── Scheduler/                 # Periodic evaluator, exponential backoff & reconnect recovery
│   │   └── Demo/                      # 60x accelerated clock & deterministic scripted Demo backend
│   └── OmniSignApp/                   # Native macOS app (@MainActor isolated)
│       ├── Design/                    # Design tokens, glass materials, countdown ring & quota gauge
│       ├── State/                     # RootStore unidirectional bridge & session-scoped process runner
│       ├── HUD/                       # Notch HUD, Edge Pill HUD, NSPanel controller & swipeable notices
│       └── Workbench/                 # Overview, Devices & Apps, Renewal Logs, Environment Doctor & Settings
└── Tests/OmniSignCoreTests/           # 13 suites / 148 Swift Testing unit tests & realistic fixtures
```

- **[ARCHITECTURE.md](./ARCHITECTURE.md)** — Full architecture, 6-stage pipeline contracts, concurrency &amp; persistence guarantees
- **[DESIGN.md](./DESIGN.md)** — Complete UI tokens, motion curves, HUD geometry &amp; accessibility specifications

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
      <strong>Disclaimer</strong>: OmniSign relies exclusively on Apple's official developer toolchain (<code>xcodebuild</code>, <code>codesign</code>, <code>security</code>, <code>xcrun devicectl</code>) and never bypasses code-signing or platform security policies.
    </sub>
  </p>
  <p>
    <sub>
      Part of the <strong>orbit-nomad Native Apple Liquid Glass Suite</strong> &nbsp;&middot;&nbsp;
      <strong>OmniSign</strong> &nbsp;&bull;&nbsp;
      <a href="https://github.com/orbit-nomad/quorum-studio">Quorum Studio</a> &nbsp;&bull;&nbsp;
      <a href="https://github.com/orbit-nomad/research-hub">Research Hub</a>
    </sub>
  </p>
  <p>
    <sub>Released under the <a href="./LICENSE">MIT License</a> &nbsp;&middot;&nbsp; <a href="#top">Back to Top &uarr;</a></sub>
  </p>
</div>
