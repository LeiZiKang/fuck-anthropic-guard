# fuck-anthropic guard

**English** | [简体中文](./README.zh-CN.md) · [Website](https://leizikang.github.io/fuck-anthropic-guard/) · [Changelog](./CHANGELOG.md) · [Architecture](./ARCHITECTURE.md)

**Native macOS Network System Extension, Menu Bar & Dock guard that pins recognized Claude Desktop and Claude Code traffic to a verified local Surge route.**

> **Website & Interactive 6-State Simulator:** [leizikang.github.io/fuck-anthropic-guard](https://leizikang.github.io/fuck-anthropic-guard/) — explore all 6 synchronized protection states, Charcoal/Warm-Paper themes, and interactive update cadence without installing anything.

<p align="center">
  <img src="./docs/images/preview-en.png" width="100%" alt="fuck-anthropic guard Dark Mode Dashboard — 4-stage route pipeline and connection journal" /><br />
  <sub>Rendered from the compile-time isolated offline Preview target — sample records, not live packet capture.</sub>
</p>

> [!IMPORTANT]
> **Read before using (`v0.6.0` · MITNC-1.1 source-available · protection is strictly opt-in):**
> - **Not a VPN, proxy, or account-safety guarantee.** Surge forwards all network traffic; Guard only inspects and filters local sockets on your Mac. It cannot prevent account holds, identity checks, billing reviews, or enforcement driven by Anthropic's server-side signals.
> - **Independent project.** Not affiliated with, endorsed by, or sponsored by Anthropic or Surge.

---

## Features

- **Cryptographic client attribution** — Identifies Apple-signed Claude Desktop (`com.anthropic.claudefordesktop`), native Claude Code (`com.anthropic.claude-code`), and traceable same-user descendants via kernel BSM `audit_token_t` (Team ID `Q6L2SF6YDW`).
- **Opt-in Surge loopback TCP pinning** — Permits recognized client sockets **only** to your dedicated local Surge TCP listener (e.g. `127.0.0.1:6154`), dropping direct public IPs, UDP/QUIC, and shared proxy ports.
- **Rolling Surge auditing & 6-second XPC leases** — Read-only verification of Surge's code signature, kernel socket listener ownership (`proc_pidinfo`), `Rule` mode, disabled MITM/scripting/rewrite/temp rules, first `IN-PORT` Hysteria2 pin (zero `DIRECT`), and consented `api.ipify.org` egress probes.
- **Immediate mid-stream revocation** — Tracked sockets use periodic data-verdict windows; lease expiry, Surge exit, `NWPathMonitor`/`SCDynamicStore` drift, sleep/wake, or manual pause revokes both new and already-open flows.
- **Synchronized 6-state Menu Bar & Dock badges** — Single `GuardMenuIndicator` state source across `Protected` (green), `Ready · Idle` (blue), `Checking` / `Observing` (yellow), `Paused` (red), and `Attention` (red).
- **Protected launch & opt-in Login Item** — One-click **Start Claude protected** verifies `/Applications/Claude.app` signature and Surge ingress before injecting proxy flags; optional `SMAppService` login startup opens Guard fail-closed until checks pass.
- **In-memory 80-event journal & read-only IPv6 view** — Search, filter, inspect, and copy the latest 80 protected-client verdicts stored strictly in extension memory (cleared on restart), with zero telemetry.

### Visual Showcase

| Warm-Paper Light Mode | Fail-Closed Blocked / Revoked State |
| :---: | :---: |
| <img src="./docs/images/preview-light-en.png" alt="Guard Warm-Paper Light Mode Dashboard" width="100%" /> | <img src="./docs/images/blocked-preview-en.png" alt="Guard Blocked Connections State" width="100%" /> |

| Menu Bar · Protected vs. Attention | Synchronized 6-State Dock Indicators |
| :---: | :---: |
| <img src="./docs/images/menubar-en.png" alt="Menu Bar Protected" width="48%" /> <img src="./docs/images/menubar-blocked-en.png" alt="Menu Bar Blocked" width="48%" /> | <img src="./docs/images/dock-badges-en.png" alt="Synchronized 6-State Dock Badges" width="100%" /> |

---

## Architecture

```mermaid
flowchart LR
    C["Claude Desktop / Code<br/>+ traceable same-user children"] -->|"All outbound sockets<br/>(127.0.0.0/8, ::1/128, remote)"| F["NetworkFilter<br/>NEFilterDataProvider<br/>BSM audit_token_t check"]
    F -->|"UDP/QUIC, direct IP,<br/>wrong port, stale lease"| D["DROP / Revoke"]
    F -->|"TCP -> 127.0.0.1:6154<br/>valid 6s sequenced lease"| S["Dedicated Surge Listener<br/>IN-PORT -> Hysteria2<br/>(Zero DIRECT)"]
    H["Guard Host App<br/>LocalSurgeAuditor"] <-->|"Code-signed Mach XPC<br/>6s leases & 80-event ring"| F
    H -.->|"Read-only CLI, socket<br/>& api.ipify.org audit"| S
```

See [**ARCHITECTURE.md**](./ARCHITECTURE.md) for the full subsystem diagram, XPC monotonic sequence gate, and dual-corroborated `ESRCH` identity reclamation details.

---

## Quick Start

| Channel | Command / Link | Notes |
| :--- | :--- | :--- |
| **Homebrew Cask** *(recommended)* | `brew install --cask leizikang/tap/fuck-anthropic-guard` | Developer ID signed, Apple notarized Universal 2 (`arm64` + `x86_64`), macOS 14+ |
| **Upgrade via Homebrew** | `brew update && brew upgrade --cask leizikang/tap/fuck-anthropic-guard` | Quit Claude clients before upgrading the Network System Extension |
| **Direct ZIP** | [GitHub Releases (`v0.6.0`)](https://github.com/LeiZiKang/fuck-anthropic-guard/releases/latest) | Move `fuck-anthropic guard.app` into `/Applications` |
| **Setup & Upgrade Guide** | [User Guide](./docs/UserGuide.md) · [Interactive Web Guide](https://leizikang.github.io/fuck-anthropic-guard/UserGuide.html) | Required Surge `IN-PORT` rule setup and macOS extension approval |

Installing the app **never** activates network filtering automatically. Configure a dedicated Surge local HTTP listener (e.g. `127.0.0.1:6154`) whose **first** effective rule is `IN-PORT,6154,<POLICY>` pinned to Hysteria2 (zero `DIRECT`), then follow the [Setup & Upgrade Guide](./docs/UserGuide.md).

<details>
<summary><strong>Develop Safely (Offline Preview, Xcode Canvas &amp; Repository Layout)</strong></summary>

```bash
git clone https://github.com/LeiZiKang/fuck-anthropic-guard.git
cd fuck-anthropic-guard
bash scripts/test.sh
open "dist/guard/fuck-anthropic guard Preview.app"
```

- **Compile-time isolated Preview**: Default builds and Xcode scheme **01 Preview (Safe)** run strictly on in-memory `PreviewModel` data and never link or activate the live Network System Extension, Surge CLI, or Login Items (`scripts/check_scope.py` enforces this boundary).
- **Hostless unit tests & Xcode Canvas**: Run **00 Guard Tests** in `ClaudeConnectionWatcher.xcodeproj` (17 XCTest cases + 925 offline assertions), or open [`Guard/App/GuardPreviews.swift`](./Guard/App/GuardPreviews.swift) to inspect all 17 standalone `#Preview` scenarios.
- **Build-only production compilation**: Run `CCW_BUILD_MODE=host bash scripts/build.sh` (add `CCW_ARCHITECTURES='arm64 x86_64'` for Universal 2) to compile production bundles into `dist/` without installing them.

| Directory / File | Responsibility |
| :--- | :--- |
| [`Guard/App/`](./Guard/App) | AppKit editorial dashboard, compact menu bar popover, `GuardMenuIndicator` & `GuardDockIcon`, `SMAppService` login item, 17 `#Preview` scenarios |
| [`Guard/Shared/`](./Guard/Shared) | Shared runtime/bundle identities, `ProcessIdentity`, probe models, monotonic `GuardianTimer` |
| [`Guard/Tests/`](./Guard/Tests) | Hostless `XCTest` target (**00 Guard Tests**) and 925 offline protocol, lease, ancestry, UI state, and Dock sRGB pixel assertions |
| [`Sources/`](./Sources) | `LocalSurgeAuditor`, `FilterController`, `FilterSystemExtension`, XPC `FilterProtocol`, `PolicyEvidence`, bilingual `Localization` |
| [`NetworkFilter/`](./NetworkFilter) | `NEFilterDataProvider` System Extension (`ClaudeConnectionFilter`) and C BSM `audit_token_t` bridge |
| [`docs/`](./docs) | Bilingual GitHub Pages website (`index.html`), [Setup Guide](./docs/UserGuide.md), [Validation Status](./docs/FEATURE-STATUS.md), [Release Notes](./docs/RELEASE-NOTES.md), [Automated Releases](./docs/AUTOMATED-RELEASES.md) |
| [`scripts/`](./scripts) | Reproducible Universal 2 build, compile-time scope gate (`check_scope.py`), C `audit_token` liveness test, CI release checks, and cadence chart generator |

</details>

---

## Security & Known Limits

### Security guarantees
- **Never acts as a proxy, VPN, or SSH tunnel** — Surge forwards all traffic; Guard never touches VPS private keys or Claude account credentials.
- **Never modifies Surge profiles, system proxy settings, routes, or DNS** — read-only auditing only.
- **Local-only data handling** — Connection metadata (latest 80 events) stays strictly in provider memory and clears on restart. Consented egress probes query `api.ipify.org` through Surge with zero Claude account data.
- **Compartmentalized releases** — Universal 2 builds and self-tests run in a zero-secret CI job; Developer ID signing and Apple notarization run in an isolated job verified before publication.

### Known limits
- **Coverage boundaries**: Unattributed or orphaned processes without valid Anthropic signatures or traceable same-user ancestry are counted as unknown owners, not claimed as covered.
- **Unverified OS lifecycle transitions**: Physical network loss/recovery, cold boot early traffic, full sleep/wake transitions, and provider crashes remain outside live-proven guarantees.
- **Hardware & verdict semantics**: Intel hardware is compile-verified only; `Allowed` means the local socket filter permitted a TCP connection to `127.0.0.1:<port>`, not that the upstream HTTP request succeeded.

Read the full [**Security Model**](./SECURITY.md) and [**Validation Status**](./docs/FEATURE-STATUS.md) before relying on Guard.

---

## Changelog & Update Cadence

See [**CHANGELOG.md**](./CHANGELOG.md) and [**Release Notes**](./docs/RELEASE-NOTES.md) for full release history.

![fuck-anthropic-guard update cadence](./assets/changelog-activity.svg)

---

## License

[![License: MITNC-1.1](https://img.shields.io/badge/License-MITNC--1.1-red.svg)](./LICENSE)

Released under the [MIT + No Capture License (`MITNC-1.1`)](./LICENSE) — a source-available license (not OSI Open Source; permissive for everyone except Excluded Parties under Section 2). Prior releases (`v0.6.0` and earlier) remain available under their original MIT terms. See [Contributing](./CONTRIBUTING.md) for guidelines.
