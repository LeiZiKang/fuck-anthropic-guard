<div align="center">
  <img src="Resources/AppIcon.png" width="80" alt="fuck-anthropic guard icon">
  <h1>fuck-anthropic guard</h1>
  <p><strong>Inspect local Claude connections and keep recognized clients on your dedicated Surge route.</strong></p>
  <p>An open-source macOS menu bar &amp; Dock utility. Surge handles proxying; Guard audits and constrains local client connections.</p>
  <p><strong>English</strong> · <a href="README.zh-CN.md">简体中文</a></p>
  <p><code>macOS 14+</code> · <code>Apple Silicon + Intel</code> · <code>v0.5.0</code> · <code>MIT License</code></p>
</div>

> [!IMPORTANT]
> **Read before using (v0.5.0 · open-source, protection is opt-in):**
> - **Not a VPN, proxy, or account-safety guarantee.** Guard only inspects and filters local network connections on your Mac. It cannot prevent account holds, identity checks, billing disputes, or enforcement actions driven by Anthropic's server-side signals.
> - **Independent project.** Not affiliated with, endorsed by, or sponsored by Anthropic or Surge.
> - **Coverage boundaries remain.** Unknown process attribution and certain OS failure/lifecycle states (physical network loss, boot, wake, provider crashes) are not fully live-validated. See [Validation Status](docs/FEATURE-STATUS.md) and [Security Model](SECURITY.md).

<p align="center">
  <img src="docs/images/preview-en.png" width="760" alt="Offline Guard preview showing connection decisions and route pipeline"><br>
  <sub>Offline sample data in Preview mode — not evidence of live filtering.</sub>
</p>

## What it does (and what it does not)

### What Guard does
- **Recognizes Claude clients**: Identifies signed Claude Desktop, native Claude Code, and traceable same-user descendant processes.
- **Opt-in Surge route boundary**: When enabled and route evidence is valid, restricts recognized client traffic to your dedicated Surge local TCP listener.
- **Synchronized Menu Bar & Dock indicators**: Shares a single verified status source across the Menu Bar icon, compact popover, and Dock icon badge — showing green **only** when protection and live filter synchronization are confirmed ready.
- **Protected launch & login startup**: Offers one-click **Start Claude protected** (verifying official signature and dedicated Surge listener before passing proxy flags) and opt-in **Open Guard at login** via `SMAppService` (starts Guard only, keeping connections blocked until route verification passes).
- **In-memory connection journal**: Keeps the latest 80 connection decisions in memory (process, PID, destination, protocol, verdict badge, trigger) with search, sort, non-modal popover inspection, and copy.
- **Explicit safety controls**: Distinguishes ready, idle, checking, paused, recovering, and blocked/attention states; confirms manual blocking and process termination; displays read-only physical IPv6 settings; and coalesces notifications.

### What Guard does NOT do
- Does **not** provide a proxy, VPN, or SSH tunnel — **Surge forwards all traffic**.
- Does **not** modify Surge configs, system proxy settings, routing tables, or DNS, and never reads VPS private keys.
- Does **not** phone home, collect telemetry, or silently fall back to direct connections.
- A journal entry such as `127.0.0.1:6154` shows the local Surge proxy endpoint, not the remote destination; `Allowed` means the local filter permitted the socket, not that the upstream request succeeded.

## How network-layer protection works

Guard acts as a local, opt-in outbound socket firewall for Claude Desktop and native Claude Code CLI without inspecting or modifying packet payloads:

1. **System-level flow interception (`NEFilterDataProvider`)**: A macOS Network System Extension registers explicit loopback rules (`127.0.0.0/8`, `::1/128`) plus default outbound filtering so both direct internet sockets and local proxy connections pass through `handleNewFlow`. Uncached identity verification runs off the lease queue while flows wait paused, with bounded pending tickets and lineage re-verification before resuming.
2. **Code-signing & ancestry attribution**: For each outbound socket, the filter reads the kernel `audit_token_t` (PID/UID) and validates Apple code signatures against Anthropic's Team ID (`Q6L2SF6YDW`) for Claude Desktop (`com.anthropic.claudefordesktop`) and native Claude Code CLI (`com.anthropic.claude-code`), including enclosing signed `.app` bundles and verified same-user child processes. Exited audit-token generations are safely reclaimed only after both audit-token and independent PID checks report `ESRCH`.
3. **Strict Surge loopback TCP pinning**: Once a flow is attributed to a recognized Claude client, only **TCP** connections to the exact configured local Surge loopback endpoint (e.g. `127.0.0.1:<port>`) are permitted. Any direct outbound IP, UDP/QUIC socket, or unexpected port is dropped immediately (`wrong-endpoint`).
4. **Short-lived permits backed by rolling Surge auditing**: On an independent control queue, the host app continuously verifies Surge via its signature-checked `surge-cli` and kernel socket ownership checks (Rule mode, `mitm`/`scripting`/`rewrite` and temp rules disabled, verified `Surge` process listening on `127.0.0.1:<port>`, first `IN-PORT` rule matching the pinned policy, dedicated route digest, and consented exit probe) before renewing 6-second permits over a code-signed XPC channel.
5. **Active revocation on drift**: Permitted flows stay tracked with periodic data-verdict checks rather than one-time allows. If the permit expires, Surge exits, the network path or proxy configuration changes (`NWPathMonitor` / `SCDynamicStore`), the Mac sleeps/wakes, or you pause/block checks, the filter revokes the lease and drops both new and already-open sockets.

## Install

### Option 1: Homebrew (Recommended)

The [Homebrew tap](https://github.com/LeiZiKang/homebrew-tap) distributes the Developer ID signed, Apple-notarized Universal 2 archive (**0.5.0 / build 25.0**):

```bash
# Fresh install
brew install --cask leizikang/tap/fuck-anthropic-guard

# Upgrade an existing installation
brew update && brew upgrade --cask leizikang/tap/fuck-anthropic-guard
```

### Option 2: Direct Download

Download the latest signed and notarized Universal 2 ZIP from [GitHub Releases](https://github.com/LeiZiKang/fuck-anthropic-guard/releases/latest).

### Before enabling protection

Installing the app does **not** activate filtering or establish coverage. Protection requires:
1. A separately configured Surge local listener with a first `IN-PORT` rule pinned to a supported Hysteria2 node (with optional reviewed HTTPS backup).
2. Valid code signing and explicit macOS approval for the Network System Extension.
3. Closing Claude clients during initial setup or upgrades, keeping Surge running, and confirming readiness before reopening them.

Read the [Setup & Upgrade Guide](docs/UserGuide.en.md) carefully before enabling or replacing an active filter.

## Develop safely

```bash
git clone https://github.com/LeiZiKang/fuck-anthropic-guard.git
cd fuck-anthropic-guard
bash scripts/test.sh
open "dist/guard/fuck-anthropic guard Preview.app"
```

- The default **Preview** build runs exclusively on offline sample data and never activates the production Network Extension or registers Login Items.
- Open `ClaudeConnectionWatcher.xcodeproj` with **00 Guard Tests** for hostless `XCTest` checks or **01 Preview (Safe)** for UI/state development. `Guard/App/GuardPreviews.swift` provides 17 individual Xcode Canvas `#Preview` scenarios covering the main window, menu bar popover, and Dock status badge.
- Production schemes are build-only: `CCW_BUILD_MODE=host bash scripts/build.sh` compiles without installing; set `CCW_ARCHITECTURES='arm64 x86_64'` for Universal 2.

## Privacy, security & documentation

- **Local-only metadata**: Process and connection records stay in memory on your Mac. Optional, user-consented egress checks query `api.ipify.org` through Surge without sending any Claude credentials.
- **Docs**: [Setup & Upgrade Guide](docs/UserGuide.en.md) · [Release Notes](docs/RELEASE-NOTES.md) · [Validation Status](docs/FEATURE-STATUS.md) · [Security Model](SECURITY.md) · [Contributing](CONTRIBUTING.md) · [Branch & Release Workflow](docs/BRANCHES.md) · [Automated Releases](docs/AUTOMATED-RELEASES.md)
- **License**: Released as open source under the [MIT License](LICENSE).
