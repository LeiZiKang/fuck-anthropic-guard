# Product requirements — fuck-anthropic guard

**English** | [简体中文](PRD.md)

## Goal

Give macOS users who already use Surge two clear capabilities: manage recognized Claude processes and view IPv6 settings; restrict recognized clients to a verified Surge path. Surge forwards traffic. Guard provides no proxy or VPN.

## User needs

- See recognized Desktop, native CLI and reliably traced descendants, then confirm quitting the listed processes without targeting Surge.
- Read physical-network IPv6 settings without changing them.
- Explicitly enable protection; allow the verified dedicated Surge path and withdraw permission when checks fail, expire or lose contact.
- Consistently distinguish ready, idle, checking, paused, recovering and blocked/attention states across the main window, menu bar and Dock icon. Unknown or paused states must never look safe or green.
- Switch between Simplified Chinese and English and dark/light themes without restarting monitoring or changing protection state.

## Requirements

| Area | Requirement |
|---|---|
| Identity | Official signature or stable same-user ancestry; names alone are not identity. Exited audit-token records are reclaimed only when both token and independent PID checks report `ESRCH`. |
| Quit | Freeze targets before confirmation; recheck PID, UID, start time and path before SIGTERM. No automatic force quit. |
| IPv6 | Read-only current Wi-Fi/Ethernet service settings; explicitly show unknown. |
| Filtering | Restrict recognized clients to the configured TCP endpoint; check Surge signature, kernel listener socket, effective rules, bounded configuration evidence and exit; run uncached identity work off the lease queue. |
| Lifecycle | Expiry, control loss and Surge identity change revoke permission and drop tracked flows. Manual block or quit-with-filter enters a paused state that requires explicit resume. |
| Launch & Login | **Start Claude protected** verifies the official signature and listener when protection is fresh before passing dedicated proxy flags; **Open Guard at login** registers Guard only via `SMAppService`. |
| Status Indicators | Menu bar and Dock icon share `GuardMenuIndicator`; green renders only when verified, fresh protection is active with recognized processes. |
| Notifications | Coalesced alerts on an independent control queue: transient route checks wait 3s before banner presentation (never delaying blocking), while filter loss escalates immediately once. |
| Language & UI | Bilingual UI, 4-stage route pipeline strip, semantic verdict pills and non-modal inspector popovers. Production saves language/theme; Preview is memory-only. |
| Distribution | Default offline Preview and hostless `00 Guard Tests`; production targets build only. A real filter requires valid signing and macOS approval. |

## Out of scope

Proxy/VPN/SSH forwarding, VPS private-key access, automatic Surge changes or fallback, credential cleanup, IPv6 toggles, background operation of real Claude sessions, and account-safety guarantees.

## Constraints and acceptance

Shared ports 6152/6153 can legitimately select DIRECT. Strict protection requires a dedicated Surge listener and first `IN-PORT` rule pinned to a supported Hysteria2 node (with optional reviewed HTTPS backup, never DIRECT); unrelated app rules after the first `IN-PORT` rule do not invalidate the dedicated route digest. Consented exit probes reach `api.ipify.org` through Surge (reusing transport within the same challenge/owner context without caching responses or falling back to DIRECT).

A snapshot is not per-packet proof. Unknown processes, provider failures, early boot traffic and physical-network transitions need live validation. The app, guide and release notes must present these limits consistently.

Offline acceptance covers wrong endpoints/direct traffic/UDP, infrastructure exclusions, user and unknown-identity boundaries, expiry, replay, identity change, 20,000-generation identity reclamation, single-flow duplicate cancellation, and Menu Bar/Dock state and pixel consistency. Preview, host, filter and hostless tests must build independently, and Preview must not link production backends. See [validation status](FEATURE-STATUS.md).

## 0.5.0 editorial UI & synchronized Menu Bar / Dock status

- **Unified Menu Bar & Dock indicator**: Both surfaces resolve from `GuardMenuIndicator` in lockstep — green (`.protected`) only when protection and filter sync are verified with active clients; blue (`.idle`) when verified with zero clients; yellow (`.checking` / `.recovering`) only during bounded 8s startup or 60s post-recovery observation; red (`.paused` / `.attention`) whenever paused, blocked, disabled, or unconfirmed.
- **Refined Main Window & Menu Popover**: Warm paper / charcoal editorial layout featuring a 4-stage route pipeline strip (`Claude → Guard Filter → 127.0.0.1:6154 → Policy` + live sync timestamp), capsule verdict pills, non-modal event detail and coverage popovers, and two-column Architecture/IPv6 and Settings/Diagnostics views.
- **Modular Swift & Canvas Previews**: Codebase modularized under 400 lines per file; `Guard/App/GuardPreviews.swift` provides 17 individual `#Preview` scenarios (main window states & themes, 6 menu bar states, 6 Dock badge states) verified via hostless `00 Guard Tests` and Xcode `RenderPreview`.
