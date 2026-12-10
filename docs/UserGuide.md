# fuck-anthropic guard — User guide

**English** | [简体中文](UserGuide.zh-CN.md)

Applies to 0.5.0 stable / build 25.0 (2026-12-07). Requires macOS 14+. This is an experimental Surge companion, not the older SSH-relay app.

## 1. Scope

Guard recognizes signed Claude Desktop, native Claude Code and reliably traceable same-user descendants. Its optional system filter restricts these clients to a verified local Surge TCP endpoint. Other users, infrastructure proxies and unknown attribution are outside this proven scope.

**Surge forwards the traffic. Guard is not a VPN/proxy/SSH tunnel and does not modify system networking or read VPS keys.**

```text
Claude -> Guard system filter -> dedicated local Surge endpoint (127.0.0.1:6154) -> proxy node -> website
```

## 2. Install and upgrade

Download the versioned notarized Universal 2 ZIP (or run `brew install --cask leizikang/tap/fuck-anthropic-guard`), extract it and keep a single copy in `Applications`. Apple Silicon and Intel are compiled; Intel hardware is not live-tested. Installing is separate from enabling protection.

Before upgrading, save work and quit Claude clients first while leaving Surge running. Quit Guard choosing **Keep blocking and quit**, replace the app, launch the new version and explicitly click **Resume checks…** (0.5.0 ships an updated system extension build 25.0 that macOS may ask you to approve). Do not reopen Claude clients until the main window, menu bar and Dock indicator confirm readiness. If macOS requests a restart, verify protection after reboot before use.

To uninstall, close protected clients first, explicitly disable protection in **Settings & Diagnostics**, confirm disablement and quit.

## 3. Prepare the Surge endpoint

A shared proxy port (6152/6153) may legitimately route unrelated traffic `DIRECT`. Protection therefore requires a dedicated HTTP listener such as `127.0.0.1:6154` and a first `IN-PORT` rule pinned to a supported Hysteria2 node (an explicit two-member `fallback` group with one IP-addressed HTTPS backup and no `DIRECT` or nested groups is also supported). Unrelated app rules placed below that first `IN-PORT` rule do not invalidate the dedicated route digest.

Merge this example into your own Surge profile without overwriting existing sections; Guard never edits Surge for you:

```ini
[General]
http-listen = 127.0.0.1:6152, 127.0.0.1:6154

[Proxy Group]
CLAUDE-LOCKED = select, Hysteria2

[Rule]
IN-PORT,6154,CLAUDE-LOCKED
# Must be the first effective rule. Keep other rules below it.
```

MITM, scripting, rewrites and temporary rules must remain disabled/empty. Unsupported or drifted configurations receive no lease.

## 4. Configure, enable, and start at login

1. With protection disabled, open **Configure endpoint…** in **Settings & Diagnostics**.
2. Enter the dedicated port, expected egress IPv4/IPv6 addresses and protected policy name. Invalid fields display inline errors and focus the field without closing; cancel discards changes.
3. **Verify and save** performs a read-only check via the signed Surge CLI and stores non-secret route conditions plus a profile digest (never proxy passwords).
4. Choose **Enable protection…** and complete macOS System Extension approval. Consented account-free probes query `api.ipify.org` through Surge.
5. Optionally enable **Open Guard at login** in **Settings & Diagnostics**: macOS Login Items launches Guard only (never Claude), keeping connections blocked until route checks pass.
6. **Controlled hot reload**: If you later update Surge sections such as `[General]`, `[Proxy]`, `[Proxy Group]`, or `[Host]` while keeping Guard's security contract valid, Guard keeps blocking and surfaces **Review & Hot Reload…**. Review the non-secret digest and section summary, then approve to atomically sync the new binding without disabling protection.

## 5. Launch and self-update clients safely

Recognized clients must connect through the dedicated loopback TCP endpoint; direct remote connections, other ports and direct UDP/QUIC are dropped. Launching Claude Desktop directly without proxy flags may use a shared port and be blocked.

- **One-click protected launch**: When protection is verified and filter sync is fresh, **Start Claude protected** is enabled in both the main window and menu bar popover. It verifies the official `/Applications/Claude.app` signature and dedicated Surge listener before launching a new process with dedicated proxy environment variables and Chromium flags (never force-quitting an already running session).
- **Bounded Claude Desktop self-update window**: Because macOS Squirrel/NSURLSession updates ignore Chromium proxy flags, open **Allow Claude Update (15m)** in **Settings & Diagnostics** while protection is verified. The time-capped window permits only directly verified Anthropic Claude Desktop TCP traffic to Surge's verified secondary loopback HTTP listener or `downloads.claude.ai:443` / `releases.claude.com:443`, auto-closes when `/Applications/Claude.app` upgrades (with a one-click **Relaunch protected** button), and revokes immediately on expiry, sleep, or route drift.
- **CLI / script launch**: You can also use the bundled helper script:

```bash
bash scripts/launch-claude-via-surge.sh desktop 6154
bash scripts/launch-claude-via-surge.sh cli 6154
```

## 6. Menu bar, Dock badge, and connection journal

Both the menu bar status item and the Dock application icon badge resolve from the exact same `GuardMenuIndicator` state source and update in lockstep — **green appears only when protection and live filter sync are confirmed ready with recognized clients running**:

| Indicator state | Color | Meaning |
|---|---|---|
| Protected · Claude is running | Green | Route proof and live filter enforcement are confirmed with active recognized processes. |
| Idle · No Claude processes | Blue | Protection and live filter enforcement are confirmed, with zero active Claude processes. |
| Checking / Observing stability | Yellow | Bounded initial 8s startup check or 60s observation window after recovering from an interruption. |
| Checks paused · Resume manually | Red | Entered after manual block or **Keep blocking and quit**; requires explicit **Resume checks…**. |
| Attention · Check protection | Red | Protection off, connections blocked, stale evidence, or unconfirmed filter enforcement. |

The connection journal retains only the latest 80 protected-client metadata events in filter memory and clears when the extension restarts. Filter by All/Allowed/Denied, search by process/PID/endpoint, sort columns, open the non-modal **Details** popover (or double-click a row), and copy records. `127.0.0.1:6154` is the local Surge ingress, not the final website. **Unknown Owner** discloses attribution gaps without logging unrelated apps.

## 7. Validation limits and safe development

Periodic profile and exit checks are not per-packet cryptographic route proof. Physical network loss/recovery, full reboot/wake, provider crashes, early boot traffic and complete unknown-attribution coverage still require dedicated live acceptance. Signing and notarization do not guarantee zero IP exposure or account safety; see [Security Model](../SECURITY.md) and [Validation Status](FEATURE-STATUS.md).

Develop safely using hostless **00 Guard Tests** and offline **01 Preview (Safe)**. `Guard/App/GuardPreviews.swift` provides 20 `#Preview` scenarios in Xcode Canvas covering main window states/themes, menu bar states, and Dock badges; production schemes build without activating filtering. See [Contributing](../CONTRIBUTING.md).
