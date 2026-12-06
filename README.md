<div align="center">
  <img src="Resources/AppIcon.png" width="80" alt="fuck-anthropic guard icon">
  <h1>fuck-anthropic guard</h1>
  <p><strong>Inspect local Claude connections and keep recognized clients on your dedicated Surge route.</strong></p>
  <p>An open-source macOS menu bar utility. Surge handles proxying; Guard audits and constrains local client connections.</p>
  <p><strong>English</strong> · <a href="README.zh-CN.md">简体中文</a></p>
  <p><code>macOS 14+</code> · <code>Apple Silicon + Intel</code> · <code>v0.4.4</code> · <code>MIT License</code></p>
</div>

> [!IMPORTANT]
> **Read before using (v0.4.4 · open-source, protection is opt-in):**
> - **Not a VPN, proxy, or account-safety guarantee.** Guard only inspects and filters local network connections on your Mac. It cannot prevent account holds, identity checks, billing disputes, or enforcement actions driven by Anthropic's server-side signals.
> - **Independent project.** Not affiliated with, endorsed by, or sponsored by Anthropic or Surge.
> - **Coverage boundaries remain.** Unknown process attribution and certain OS failure/lifecycle states (physical network loss, boot, wake, provider crashes) are not fully live-validated. See [Validation Status](docs/FEATURE-STATUS.md) and [Security Model](SECURITY.md).

<p align="center">
  <img src="docs/images/preview-en.png" width="720" alt="Offline Guard preview showing connection decisions"><br>
  <sub>Offline sample data in Preview mode — not evidence of live filtering.</sub>
</p>

## What it does (and what it does not)

### What Guard does
- **Recognizes Claude clients**: Identifies signed Claude Desktop, native Claude Code, and traceable same-user descendant processes.
- **Opt-in Surge route boundary**: When enabled and route evidence is valid, restricts recognized client traffic to your dedicated Surge local TCP listener.
- **In-memory connection journal**: Keeps the latest 80 connection decisions in memory (process, PID, destination, protocol, trigger) with search, sort, inspection, and copy.
- **Explicit safety controls**: Confirms manual blocking and process termination before acting, displays read-only IPv6 visibility, and surfaces status notifications.
- **Native macOS UI**: Bilingual (English / Simplified Chinese), dark/light appearance, compact menu bar popover, and four Xcode Canvas previews backed by the production AppKit view.

### What Guard does NOT do
- Does **not** provide a proxy, VPN, or SSH tunnel — **Surge forwards all traffic**.
- Does **not** modify Surge configs, system proxy settings, routing tables, or DNS, and never reads VPS private keys.
- Does **not** phone home, collect telemetry, or silently fall back to direct connections.
- A journal entry such as `127.0.0.1:6154` shows the local Surge proxy endpoint, not the remote destination; `Allowed` means the local filter permitted the socket, not that the upstream request succeeded.

## How network-layer protection works

Guard acts as a local, opt-in outbound socket firewall for Claude Desktop and native Claude Code CLI without inspecting or modifying packet payloads:

1. **System-level flow interception (`NEFilterDataProvider`)**: A macOS Network System Extension registers explicit loopback rules (`127.0.0.0/8`, `::1/128`) plus default outbound filtering so both direct internet sockets and local proxy connections pass through `handleNewFlow`.
2. **Code-signing & ancestry attribution**: For each outbound socket, the filter reads the kernel `audit_token_t` (PID/UID) and validates Apple code signatures against Anthropic's Team ID (`Q6L2SF6YDW`) for Claude Desktop (`com.anthropic.claudefordesktop`) and native Claude Code CLI (`com.anthropic.claude-code`), including enclosing signed `.app` bundles and verified same-user child processes spawned by them.
3. **Strict Surge loopback TCP pinning**: Once a flow is attributed to a recognized Claude client, only **TCP** connections to the exact configured local Surge loopback endpoint (e.g. `127.0.0.1:<port>`) are permitted. Any direct outbound IP, UDP/QUIC socket, or unexpected port is dropped immediately (`wrong-endpoint`).
4. **Short-lived permits backed by live Surge auditing**: The host app continuously verifies Surge via its signature-checked `surge-cli` and local listener checks (Rule mode, `mitm`/`scripting`/`rewrite` and temp rules disabled, verified `Surge` process owning the loopback port, first `IN-PORT` rule matching the target policy, effective profile SHA-256 digest, and optional consented exit check) before renewing short-lived permits over a code-signed XPC channel.
5. **Active revocation on drift**: Permitted flows stay tracked with periodic data-verdict checks rather than blind one-time allows. If the permit expires, Surge exits, the network path or proxy configuration changes (`NWPathMonitor` / `SCDynamicStore`), the Mac sleeps/wakes, or you manually block, the filter revokes the lease and drops both new and already-open sockets.

## Install

### Option 1: Homebrew (Recommended)

The [Homebrew tap](https://github.com/LeiZiKang/homebrew-tap) distributes the Developer ID signed, Apple-notarized Universal 2 archive (**0.4.4 / build 13.0**):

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
1. A separately configured Surge local listener with a first `IN-PORT` rule pinned to a supported Hysteria2 node.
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

- The default **Preview** build runs exclusively on offline sample data and never activates the production Network Extension.
- Open `ClaudeConnectionWatcher.xcodeproj` with the **01 Preview (Safe)** scheme for UI/state development. Canvas previews in `App/main.swift` cover ready, blocked, checking, and disabled states (`CCW_CANVAS` is enabled only in the Xcode Preview target; standalone CLI builds do not require the Canvas macro plugin).
- Production schemes are build-only: `CCW_BUILD_MODE=host bash scripts/build.sh` compiles without installing; set `CCW_ARCHITECTURES='arm64 x86_64'` for Universal 2.

## Privacy, security & documentation

- **Local-only metadata**: Process and connection records stay in memory on your Mac. Optional, user-consented egress checks query `api.ipify.org` through Surge without sending any Claude credentials.
- **Docs**: [Setup & Upgrade Guide](docs/UserGuide.en.md) · [Release Notes](docs/RELEASE-NOTES.md) · [Validation Status](docs/FEATURE-STATUS.md) · [Security Model](SECURITY.md) · [Contributing](CONTRIBUTING.md) · [Branch & Release Workflow](docs/BRANCHES.md) · [Automated Releases](docs/AUTOMATED-RELEASES.md)
- **License**: Released as open source under the [MIT License](LICENSE).
