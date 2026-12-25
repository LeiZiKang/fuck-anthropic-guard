# Changelog

All notable changes to **fuck-anthropic guard** are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and release versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html). Detailed bilingual release notes for the current version also live in [`docs/RELEASE-NOTES.md`](docs/RELEASE-NOTES.md) and [`docs/RELEASE-NOTES.zh-CN.md`](docs/RELEASE-NOTES.zh-CN.md).

## [Unreleased]

### Changed
- Relicensed repository from MIT to the community [MIT + No Capture License (`MITNC-1.1`)](./LICENSE) (source-available; prior tagged releases `v0.6.0` and earlier remain under their original MIT terms) and updated bilingual README and website notices accordingly.

## [0.6.0] - 2026-12-10

### Added
- **Controlled Hot Reload**: Review and atomically sync valid Surge profile digest updates without disabling the Network System Extension (`HotReloadReviewSheet`, `ControlledHotReload`, `FilterHotReload`, XPC `reloadBinding` with compare-and-swap digest, monotonic `sequenceGate`, pre-commit live Surge re-verification, automatic `NEFilterManager` rollback on error/timeout/disconnect, and fail-closed `binding-mismatch` detection).
- **Bounded Claude Desktop Self-Update Window**: Opt-in 15-minute monotonic-clock window allowing only directly verified Anthropic Claude Desktop (`Team Q6L2SF6YDW`) over TCP to Surge's verified secondary loopback HTTP listener or official download hosts (`downloads.claude.ai:443` / `releases.claude.com:443`), with immediate revocation on expiry/drift/sleep/disconnect, `ShipIt` protection, uncached disk `Info.plist` upgrade detection, and one-click protected relaunch.
- **Zero-Server Sparkle 2 + Ed25519 Auto-Updates**: Embedded SHA-256-pinned Sparkle 2.7.0 with 6-hour automatic checks, manual-install-only policy (`SUAutomaticallyUpdate = false`, `SUAllowsAutomaticUpdates = false`), fail-closed System Extension relaunch hook (`model.lock()` before Sparkle quits Guard), in-app Settings & App Menu controls, and compartmentalized `Release Guard` CI Ed25519 signing, CryptoKit verification, and GitHub Releases `appcast.xml` publishing.
- Detailed `SurgeContract.diagnose` failure reporting distinguishing safe profile digest drift from unsafe Surge contract violations.
- Bilingual GitHub Pages project website (`docs/index.html`) featuring Guard's Charcoal Dark & Warm-Paper Light editorial theme, an interactive 6-state protection simulator, localized screenshot gallery, copyable Homebrew install snippets, and an interactive Update Cadence chart.
- Keep a Changelog root `CHANGELOG.md` and zero-dependency `scripts/update-changelog-chart.mjs` generator producing `assets/changelog-activity.svg` and `docs/changelog-activity.json` directly from `git log` and `CHANGELOG.md`.

### Changed
- Upgraded `README.md` and `README.zh-CN.md` to the unified open-source visual standard with top-level Website & Changelog links, native Mermaid `flowchart LR` architecture diagram, collapsible reference matrices, and embedded Update Cadence chart.
- Expanded hostless XCTest coverage to 25/25 tests, offline self-tests to 950 checks, and Xcode Canvas `#Preview` coverage to 21 scenarios.

## [0.5.0] - 2026-12-08

### Added
- Synchronized 6-state Menu Bar & Dock status indicators backed by a single `GuardMenuIndicator` state source (`Protected`, `Ready · Idle`, `Checking`, `Observing`, `Paused`, `Attention`).
- Refined editorial Dark and Warm-Paper Light dashboard featuring the 4-stage route pipeline strip (`Claude → Guard Filter → 127.0.0.1:<port> → Policy`), semantic verdict pills, non-modal event detail/coverage popovers, and a two-column Settings & Diagnostics layout.
- One-click **Start Claude protected** launcher (verifying `/Applications/Claude.app` code signature and dedicated Surge listener before passing proxy flags) and opt-in **Open Guard at login** via `SMAppService`.
- Explicit **Connection checks are paused** state for manual blocks and **Keep blocking and quit**, preventing silent resumption or false checking states.
- `ARCHITECTURE.md`, 17 standalone Xcode Canvas `#Preview` scenarios, and 17 hostless `00 Guard Tests` XCTest cases alongside 925 offline assertions.
- App Store Connect API key (`.p8`) notarization support and pinned G2 CA ephemeral keychain registration in the compartmentalized `Release Guard` GitHub Actions workflow.

### Changed
- Offloaded uncached flow code-signature verification from the serial lease queue with single-flow duplicate cancellation and bounded pending tickets.
- Switched Surge listener discovery to kernel process/socket inspection (`proc_pidinfo`) and introduced rolling dual-snapshot Surge auditing on an independent control queue.
- Added dual-corroborated `ESRCH` audit-token generation reclamation and reused egress-probe `URLSession` transport with per-task `URLSessionTaskMetrics` isolation.
- Refactored Swift sources into modular files (`≤400` lines each) and aligned repository documentation to English-first bilingual layout.

## [0.4.4] - 2026-09-29

### Changed
- Promoted the Developer ID-signed, Apple-notarized Universal 2 `0.4.4` (`build 13.0`) release to the stable release channel and Homebrew cask without rebuilding the verified binary.

## [0.4.4-beta.1] - 2026-09-29

### Added
- Inspectable in-memory connection journal retaining the latest 80 recognized-client verdicts (process/PID, destination, protocol, reason, and trigger) with search, filtering, and copy.
- Redesigned dark/light dashboard, inline endpoint validation, shared Menu Bar / Xcode Canvas layout, and reproducible build + audited publication gate (`scripts/publish_release.py`).

### Fixed
- Preserved explicit protection pause/resume state across Network System Extension upgrades.

## [0.4.0-beta.1] - 2026-09-22

### Added
- Scoped Surge companion architecture: `NEFilterDataProvider` Network System Extension pinning recognized Claude Desktop and Claude Code clients to a separately managed local Surge TCP endpoint via short-lived XPC permits.
- Rebranded from *Claude Connection Watcher* to **fuck-anthropic guard** with updated app icon, bilingual English/Simplified Chinese UI, illustrated User Guides, read-only IPv6 inspection, and deduplicated macOS safety notifications.

## [0.2.2] - 2026-09-05

### Added
- Background refresh, in-app English / Simplified Chinese language switching, native app icons grouped by Claude client in the Menu Bar popover, original vector Menu Bar icon, and signed Homebrew Cask / direct ZIP installation docs.

## [0.1.0] - 2026-09-02

### Added
- Initial public release as *Claude Connection Watcher*: Developer ID-signed, hardened-runtime, Apple-notarized Universal 2 macOS utility for inspecting Claude client network activity with SHA-256 release verification and fail-closed release packaging.

[Unreleased]: https://github.com/LeiZiKang/fuck-anthropic-guard/compare/v0.6.0...HEAD
[0.6.0]: https://github.com/LeiZiKang/fuck-anthropic-guard/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/LeiZiKang/fuck-anthropic-guard/compare/v0.4.4...v0.5.0
[0.4.4]: https://github.com/LeiZiKang/fuck-anthropic-guard/compare/v0.4.4-beta.1...v0.4.4
[0.4.4-beta.1]: https://github.com/LeiZiKang/fuck-anthropic-guard/compare/v0.4.0-beta.1...v0.4.4-beta.1
[0.4.0-beta.1]: https://github.com/LeiZiKang/fuck-anthropic-guard/compare/v0.2.2...v0.4.0-beta.1
[0.2.2]: https://github.com/LeiZiKang/fuck-anthropic-guard/compare/v0.1.0...v0.2.2
[0.1.0]: https://github.com/LeiZiKang/fuck-anthropic-guard/releases/tag/v0.1.0
