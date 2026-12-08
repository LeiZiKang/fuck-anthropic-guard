<p align="right">
  <strong>English</strong> | <a href="./README.zh-CN.md">简体中文</a>
</p>

<div align="center">
  <img src="Resources/AppIcon.png" width="96" alt="fuck-anthropic guard icon" />

  <h1>fuck-anthropic guard</h1>

  <p><strong>Native macOS Network System Extension, Menu Bar &amp; Dock guard that pins recognized Claude Desktop and Claude Code traffic to a verified local Surge route.</strong></p>

  <p>
    <a href="ARCHITECTURE.md"><img src="https://img.shields.io/badge/Platform-macOS%2014%2B-111111?style=flat-square&logo=apple" alt="macOS 14+" /></a>
    <a href="scripts/build.sh"><img src="https://img.shields.io/badge/Arch-Universal%202%20(arm64%20%2B%20x86__64)-334155?style=flat-square" alt="Universal 2" /></a>
    <a href="ARCHITECTURE.md"><img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 5.9+" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-059669?style=flat-square" alt="MIT License" /></a>
    <a href="SECURITY.md"><img src="https://img.shields.io/badge/Backend-Zero%20Relay%20%C2%B7%20Local%20Only-2563EB?style=flat-square" alt="Zero Relay · Local Only" /></a>
    <a href="https://github.com/LeiZiKang/fuck-anthropic-guard/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/LeiZiKang/fuck-anthropic-guard/ci.yml?branch=main&style=flat-square&label=CI" alt="CI Status" /></a>
  </p>

  <p>
    <a href="#install">Install</a> ·
    <a href="#visual-tour">Visual Tour</a> ·
    <a href="#how-network-layer-protection-works">How It Works</a> ·
    <a href="ARCHITECTURE.md">Architecture</a> ·
    <a href="docs/UserGuide.md">Setup Guide</a> ·
    <a href="docs/FEATURE-STATUS.md">Validation Status</a> ·
    <a href="docs/RELEASE-NOTES.md">Release Notes</a>
  </p>
</div>

---

> [!IMPORTANT]
> **Read before using (`v0.5.0` · open-source MIT, protection is strictly opt-in):**
> - **Not a VPN, proxy, or account-safety guarantee.** Surge forwards all network traffic; Guard only inspects and filters local sockets on your Mac. It cannot prevent account holds, identity checks, billing reviews, or enforcement driven by Anthropic's server-side signals.
> - **Independent project.** Not affiliated with, endorsed by, or sponsored by Anthropic or Surge.
> - **Explicit coverage boundaries.** Unattributed/orphaned processes and certain OS lifecycle transitions (physical network loss, cold boot, sleep/wake, provider crashes) remain outside live-proven guarantees. See [Validation Status](docs/FEATURE-STATUS.md) and [Security Model](SECURITY.md).

<p align="center">
  <img src="docs/images/preview-en.png" width="92%" alt="Guard Dark Mode Dashboard — 4-stage route pipeline and connection journal" /><br />
  <sub>Rendered from the isolated offline Preview target — sample records, not live packet capture.</sub>
</p>

## Visual Tour

### Main Dashboard · Warm-Paper Light Mode & Fail-Closed Blocked State

| Warm-Paper Light Mode | Blocked / Revoked Verdict State |
| :---: | :---: |
| <img src="docs/images/preview-light-en.png" alt="Guard Light Mode Dashboard" width="100%" /> | <img src="docs/images/blocked-preview-en.png" alt="Guard Blocked Connections State" width="100%" /> |

### Menu Bar Popover & Synchronized 6-State Dock Indicators

| Menu Bar · Protected Ready | Menu Bar · Attention / Blocked |
| :---: | :---: |
| <img src="docs/images/menubar-en.png" alt="Menu Bar Popover Protected Ready" width="320" /> | <img src="docs/images/menubar-blocked-en.png" alt="Menu Bar Popover Blocked" width="320" /> |

<p align="center">
  <img src="docs/images/dock-badges-en.png" width="92%" alt="Synchronized 6-State Dock & Menu Bar Indicators" /><br />
  <sub>Menu Bar and Dock badges share a single <code>GuardMenuIndicator</code> state source — green lights up <strong>only</strong> when route proof and live filter sync are fresh with active recognized clients.</sub>
</p>

---

## Why Guard?

Shared system proxies (`127.0.0.1:6152` / `6153`) routinely evaluate general app rules that can legitimately fall back to `DIRECT`, while desktop and CLI tools may spawn helper subprocesses, open UDP/QUIC sockets, or connect before a proxy listener is ready. Guard enforces a strict, auditable local boundary around recognized Claude clients without touching the rest of your Mac's traffic.

### What Guard does
- **Cryptographic client attribution**: Identifies Apple-signed Claude Desktop (`com.anthropic.claudefordesktop`), native Claude Code (`com.anthropic.claude-code`), and traceable same-user descendant processes via kernel `audit_token_t`.
- **Opt-in Surge loopback TCP pinning**: When enabled and route evidence is fresh, permits recognized client sockets **only** to your configured local Surge TCP ingress (e.g. `127.0.0.1:6154`), dropping direct remote IPs, UDP/QUIC, and shared proxy ports.
- **Synchronized Menu Bar & Dock badges**: Distinguishes `Protected` (green), `Ready · Idle` (blue), `Checking` / `Observing` (yellow), `Paused` (red), and `Attention` (red) from one shared state machine.
- **Protected launch & Login Item startup**: Provides one-click **Start Claude protected** (verifying `/Applications/Claude.app` signature and the dedicated Surge listener before injecting proxy flags) and opt-in **Open Guard at login** via `SMAppService` (launches Guard only, holding connections blocked until route verification passes).
- **In-memory connection journal & read-only IPv6 visibility**: Retains the latest 80 protected-client socket verdicts in provider memory with search, sorting, non-modal detail popovers, copy, and read-only physical interface IPv6 inspection.

### What Guard never does
- **Never acts as a proxy, VPN, or SSH tunnel** — Surge forwards all traffic.
- **Never modifies Surge profiles, system proxy settings, routes, or DNS**, and never reads VPS private keys or Claude credentials.
- **Never phones home, collects telemetry, or silently falls back to `DIRECT`**.
- Journal entries such as `127.0.0.1:6154` show the local Surge listener, not the upstream remote host; `Allowed` means the local socket filter permitted the connection to Surge, not that the upstream HTTP request succeeded.

---

## How Network-Layer Protection Works

```text
Claude Desktop / Claude Code CLI (+ verified same-user children)
          │  Every outbound socket (loopback 127.0.0.0/8, ::1/128 + remote IPs)
          ▼
   NetworkFilter (NEFilterDataProvider System Extension)
          ├── Kernel BSM audit_token_t -> SecCode Team ID (Q6L2SF6YDW) & ancestry check
          ├── Non-TCP (UDP/QUIC), direct remote IPs, or wrong local port -> DROP
          └── Valid 6s sequenced XPC lease -> ALLOW TCP to 127.0.0.1:6154 (tracked for revocation)
                                                      │
                                                      ▼
   Guard Host App (LocalSurgeAuditor)  ──(read-only CLI, socket & egress audit)──▶  Dedicated Surge Listener -> Pinned Hysteria2 Policy
```

1. **Loopback-inclusive flow interception (`NEFilterDataProvider`)**: Registers explicit loopback rules (`127.0.0.0/8`, `::1/128`) alongside default outbound filtering so local proxy sockets cannot bypass `handleNewFlow`. Uncached signature checks run asynchronously off the lease queue with bounded tickets and single-flow duplicate cancellation.
2. **Kernel `audit_token_t` attribution & safe reclamation**: Verifies code signatures against Anthropic's Team ID (`Q6L2SF6YDW`), encloses `.app` helper bundles, walks same-user parent chains, and reclaims exited process generations only after both `audit_token` and independent PID probes report `ESRCH`.
3. **Rolling Surge auditing & 6-second XPC permits**: On an independent control queue, `LocalSurgeAuditor` verifies Surge's signature, kernel listener ownership on `127.0.0.1:<port>`, `Rule` mode, disabled MITM/scripting/rewrite/temp rules, first `IN-PORT` rule pinned to Hysteria2 (with optional reviewed HTTPS backup and zero `DIRECT`), and consented `api.ipify.org` egress before renewing 6-second sequenced permits.
4. **Immediate drift revocation**: Tracked sockets use periodic data-verdict windows rather than permanent one-shot allows. If a permit expires, Surge exits, network paths or proxies change (`NWPathMonitor` / `SCDynamicStore`), the Mac sleeps/wakes, or you pause checks, both new and already-open sockets are dropped.

For the full Mermaid component diagram and subsystem breakdown, read [**ARCHITECTURE.md**](ARCHITECTURE.md).

---

## Inside This Repository

| Directory / File | Responsibility |
| :--- | :--- |
| [`Guard/App/`](Guard/App) | AppKit editorial dashboard, compact menu bar popover, `GuardMenuIndicator` & `GuardDockIcon`, `SMAppService` login item, and 17 Xcode Canvas `#Preview` scenarios |
| [`Guard/Shared/`](Guard/Shared) | Shared runtime/bundle identities, `ProcessIdentity`, probe models, and monotonic `GuardianTimer` |
| [`Guard/Tests/`](Guard/Tests) | Hostless `XCTest` target (**00 Guard Tests**) and 925 offline protocol, lease, ancestry, UI state, and Dock sRGB pixel assertions |
| [`Sources/`](Sources) | `LocalSurgeAuditor`, `FilterController`, `FilterSystemExtension`, XPC `FilterProtocol`, `PolicyEvidence`, and bilingual `Localization` |
| [`NetworkFilter/`](NetworkFilter) | `NEFilterDataProvider` System Extension (`ClaudeConnectionFilter`) and C BSM `audit_token_t` bridge |
| [`ARCHITECTURE.md`](ARCHITECTURE.md) | End-to-end Mermaid architecture diagram, XPC lease protocol, and threat/coverage boundaries |
| [`docs/`](docs) | Bilingual [Setup & Upgrade Guide](docs/UserGuide.md), [Validation Status](docs/FEATURE-STATUS.md), [Release Notes](docs/RELEASE-NOTES.md), and [Automated Releases](docs/AUTOMATED-RELEASES.md) |
| [`scripts/`](scripts) | Universal 2 reproducible build, compile-time scope gate (`check_scope.py`), C `audit_token` liveness test, and CI release verification |

---

## Install

### Option 1: Homebrew Cask (Recommended)

Distributed as a Developer ID signed, Apple-notarized Universal 2 app (`0.5.0 / build 25.0`) via [`LeiZiKang/homebrew-tap`](https://github.com/LeiZiKang/homebrew-tap):

```bash
# Fresh install
brew install --cask leizikang/tap/fuck-anthropic-guard

# Upgrade an existing installation
brew update && brew upgrade --cask leizikang/tap/fuck-anthropic-guard
```

### Option 2: Direct Download

Download the latest signed and notarized Universal 2 archive (`fuck-anthropic-guard-0.5.0.zip`) from [**GitHub Releases**](https://github.com/LeiZiKang/fuck-anthropic-guard/releases/latest) and move `fuck-anthropic guard.app` into `/Applications`.

### Before Enabling Protection

Installing the app bundle does **not** automatically install or activate network filtering. Before turning protection on:
1. Configure a dedicated Surge local HTTP listener (e.g. `127.0.0.1:6154`) whose **first** effective rule is `IN-PORT,6154,<POLICY>` pinned to a supported Hysteria2 node (zero `DIRECT`).
2. Save work and close running Claude clients during initial activation or System Extension upgrades while keeping Surge running.
3. Follow the step-by-step [**Setup & Upgrade Guide**](docs/UserGuide.md) and wait until the Main Window, Menu Bar, and Dock badge all confirm readiness before reopening Claude.

---

## Develop Safely (Offline Preview & Canvas)

```bash
git clone https://github.com/LeiZiKang/fuck-anthropic-guard.git
cd fuck-anthropic-guard
bash scripts/test.sh
open "dist/guard/fuck-anthropic guard Preview.app"
```

- **Compile-time isolated Preview**: Default builds and Xcode Run (**01 Preview (Safe)**) compile strictly against in-memory sample data (`PreviewModel`) and never link or activate the production Network System Extension, Surge CLI, or Login Items.
- **Hostless unit tests & Xcode Canvas**: Run **00 Guard Tests** in `ClaudeConnectionWatcher.xcodeproj` for fast hostless `XCTest` verification, or open [`Guard/App/GuardPreviews.swift`](Guard/App/GuardPreviews.swift) in Xcode Canvas to inspect all 17 standalone `#Preview` states across Dark/Light themes, Menu Bar popovers, and Dock badges.
- **Build-only production compilation**: Run `CCW_BUILD_MODE=host bash scripts/build.sh` (add `CCW_ARCHITECTURES='arm64 x86_64'` for Universal 2) to compile the production host and System Extension bundles into `dist/` without installing them.

---

## Security, Documentation & License

- **Local-only data handling**: Connection metadata (latest 80 events) lives exclusively in filter memory and clears on extension restart. Consented egress probes query `api.ipify.org` through Surge with zero Claude account data.
- **Documentation**: [Architecture](ARCHITECTURE.md) · [Setup & Upgrade Guide](docs/UserGuide.md) · [Release Notes](docs/RELEASE-NOTES.md) · [Validation Status](docs/FEATURE-STATUS.md) · [Security Model](SECURITY.md) · [Contributing](CONTRIBUTING.md) · [Automated Releases](docs/AUTOMATED-RELEASES.md)
- **License**: Released under the [MIT License](LICENSE).
