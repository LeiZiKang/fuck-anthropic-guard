# 0.5.0 / build 25.0

**English** | [简体中文](RELEASE-NOTES.zh-CN.md)

Feature, reliability, and editorial UI release bringing synchronized Menu Bar & Dock protection indicators, protected Claude launch, opt-in Login Item startup, explicit paused-check handling, and filter/auditor performance hardening.

## Highlights

- **Synchronized Menu Bar & Dock status badge**: The Dock application icon and Menu Bar status item share a single `GuardMenuIndicator` state source and update in lockstep across protected (green), idle (blue), bounded startup checking / post-recovery observation (yellow), and paused / blocked / unconfirmed attention (red). Green renders **only** when route verification and live filter sync are confirmed ready with active recognized clients.
- **Refined editorial UI & inspector popovers**: Upgraded dark/light warm-paper interface featuring a 4-stage route pipeline strip (`Claude → Guard Filter → 127.0.0.1:<port> → Policy` + live sync timestamp), semantic verdict pills in the connection journal, non-modal event detail and coverage popovers, and a two-column Settings & Diagnostics layout.
- **Protected launch & Login Item startup**: Added **Start Claude protected** (verifies official `/Applications/Claude.app` signature and dedicated Surge listener before passing dedicated proxy flags, without restarting running tasks) and opt-in **Open Guard at login** via `SMAppService` (launches Guard only; connections remain blocked until route checks pass).
- **Explicit paused state**: Choosing manual block or **Keep blocking and quit** reopens in **Connection checks are paused** rather than silently resuming or masquerading as active checking.
- **Filter & Surge auditor hardening**: Offloaded uncached flow identity verification from the lease queue with single-flow duplicate cancellation, added dual-corroborated `ESRCH` audit-token identity reclamation, switched listener discovery to kernel process/socket inspection, introduced rolling dual-snapshot Surge auditing on an independent control queue, and reused egress-probe `URLSession` transport with strict per-task metric isolation.

## Verification and remaining limits

Verified offline on macOS arm64 / Universal 2 (`arm64` + `x86_64`) compilation with 17/17 hostless `00 Guard Tests` XCTest cases, 906 Preview / 925 host offline assertions (overlapping shared checks), `audit-token` liveness C integration tests, Python publication/release gate suites, and 17 Xcode Canvas `#Preview` scenarios rendered via Xcode `RenderPreview`. Release archives are signed with Developer ID, notarized by Apple, and verified in an isolated CI job before GitHub Release and exact-hash Homebrew cask publication. Intel hardware is compile-verified only.

Physical network loss/recovery, full machine reboot/wake, provider crashes, early boot traffic, and complete unknown-attribution coverage remain unverified and are not claimed as passed. Guard is not a VPN, proxy, or account-safety guarantee; Surge remains separately managed.

## Installation and upgrade

Install or upgrade via Homebrew (`brew install --cask leizikang/tap/fuck-anthropic-guard` / `brew upgrade --cask leizikang/tap/fuck-anthropic-guard`) or download `fuck-anthropic-guard-0.5.0.zip` from GitHub Releases (macOS 14+). Because 0.5.0 updates the Network System Extension to build 25.0, save work and quit Claude clients before upgrading, keep Surge running, approve the updated extension if prompted by macOS, and wait until the main window, Menu Bar, and Dock badge report ready before reopening Claude.
