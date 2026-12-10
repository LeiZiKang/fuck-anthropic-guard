# 0.6.0 / build 26.0

**English** | [简体中文](RELEASE-NOTES.zh-CN.md)

Security & workflow release introducing **Controlled Hot Reload** (review and atomically update Surge profile bindings without disabling the Network System Extension), a **Bounded Claude Desktop Self-Update Window** (opt-in 15-minute window allowing official Claude Desktop self-updates without weakening daily protection), and **Sparkle 2 + Ed25519 Zero-Server Auto-Updates** (manual-confirmation in-app update checking with fail-closed System Extension relaunch).

## Highlights

- **Controlled Hot Reload (zero unprotected gap)**:
  - Distinguishes safe Surge profile digest drift (`profile-digest-changed`) from unsafe contract violations (`unsupported-section`, `mode-or-interception-unverified`, `temporary-rules-present-or-unknown`, `first-rule-mismatch`, `policy-unsupported`), refusing hot reload whenever any security invariant fails.
  - Adds a non-secret **Review & Hot Reload** sheet displaying previous/candidate digests, dedicated endpoint, pinned policy, expected exit IPs, and profile section counts while keeping the system filter continuously enabled and blocking.
  - Re-verifies Surge immediately before commit to reject concurrent edits during review, then performs an atomic two-phase sync (`NEFilterManager` preferences + code-signed XPC `reloadBinding` with compare-and-swap digest, monotonic `sequenceGate`, session/`bootID`/`generation` binding, server-side `scopeDigest` recomputation, and immediate `revoke("binding-reloaded")`).
  - Automatically rolls back `NEFilterManager` preferences on rejection, timeout, or XPC disconnect (propagating rollback errors honestly) and fails closed on `binding-mismatch` after crashes or restarts.
- **Bounded Claude Desktop Self-Update Window**:
  - Opt-in 15-minute monotonic-clock window (default off, enabled only while protection is verified) permitting **only** directly verified Anthropic Claude Desktop (`Team Q6L2SF6YDW`, `com.anthropic.claudefordesktop` — never child descendants, Claude Code CLI, unknown owners, or UDP/QUIC) over TCP to either Surge's verified secondary loopback HTTP listener (owned by the same verified `surgeOwner`) or `downloads.claude.ai:443` / `releases.claude.com:443`.
  - Immediately revokes all update-window flows on expiry, manual close, main-lease drift/block, sleep/wake, network change, XPC disconnect, or hot reload.
  - Anchors `ShipIt` verification to Anthropic Team `Q6L2SF6YDW`, protects `ShipIt` from accidental termination, reads `/Applications/Claude.app/Contents/Info.plist` directly from disk to auto-close the window on upgrade, and offers one-click **Relaunch protected**.
- **Zero-Server Sparkle 2 + Ed25519 Auto-Updates**:
  - Embeds SHA-256-pinned Sparkle 2.7.0 (`Universal 2`) backed by GitHub Releases `appcast.xml` and Ed25519 ZIP verification (`SUPublicEDKey` in `Info.plist`; private signing key isolated inside the approval-gated `release` CI environment).
  - Enforces `SUAutomaticallyUpdate = false`, `SUAllowsAutomaticUpdates = false`, and `automaticallyDownloadsUpdates = false` so Guard checks every 6 hours and always waits for explicit user confirmation before installing a Network System Extension update.
  - Synchronously withdraws connection leases (`model.lock()`) on main before Sparkle relaunches Guard, keeping the filter fail-closed without deadlocking on the interactive quit confirmation sheet.

## Verification and remaining limits

Verified offline on macOS arm64 / Universal 2 (`arm64` + `x86_64`) compilation with 25/25 hostless `00 Guard Tests` XCTest cases, 931 Preview / 950 host offline assertions, `audit-token` liveness C integration tests, Python publication/release gate suites (41/41, including CryptoKit Ed25519 signature verification and ZipSlip symlink regression tests), 21 Xcode Canvas `#Preview` scenarios (visually verified via Xcode `RenderPreview`), and independent security audits (PASS). Release archives are signed inside-out with Developer ID, notarized by Apple, Ed25519-signed, and independently verified in CI before GitHub Release (`appcast.xml` + ZIP) and exact-hash Homebrew cask publication. Intel hardware is compile-verified only.

Live System Extension upgrade, physical network loss/recovery, live Claude Desktop Squirrel self-update, live multi-version Sparkle in-app upgrade, full reboot/wake, provider crashes, early boot traffic, and complete unknown-attribution coverage remain unverified in the offline test harness and are not claimed as passed. Guard is not a VPN, proxy, or account-safety guarantee; Surge remains separately managed.

## Installation and upgrade

Install or upgrade via Homebrew (`brew install --cask leizikang/tap/fuck-anthropic-guard` / `brew upgrade --cask leizikang/tap/fuck-anthropic-guard`) or download `fuck-anthropic-guard-0.6.0.zip` from GitHub Releases (macOS 14+). Starting with 0.6.0, future releases can also be checked and installed directly inside Guard via **Settings & Diagnostics → Check for Updates…** (Sparkle 2, Ed25519-verified, manual install confirmation). Because 0.6.0 updates the Network System Extension to build 26.0 (Mach service `.v26.0`), save work and quit Claude clients before upgrading, choose **Keep blocking and quit** in Guard, keep Surge running, replace the app, approve the updated System Extension if prompted by macOS, and click **Resume checks…** before reopening Claude.
