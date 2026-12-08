# Validation status — 0.5.0 / build 25.0

**English** | [简体中文](FEATURE-STATUS.zh-CN.md)

| Area | Evidence | Boundary |
|---|---|---|
| Source and builds | 906 Preview / 925 host offline checks; 17 hostless `00 Guard Tests` XCTest cases; C `audit-token` liveness test; Xcode schemes and Universal 2 (`arm64` + `x86_64`) compilation | Counts share common checks; Intel hardware not live-tested |
| Filter & route auditing | Asynchronous flow identity checks with cancelled-duplicate isolation, 20,000-generation retired-token reclamation regression, rolling dual-snapshot Surge audit, reused probe `URLSession` task isolation, and dedicated route digest | Offline unit/integration verification; live System Extension replacement requires an explicitly approved signed macOS environment |
| Menu bar & Dock status | Shared `GuardMenuIndicator` state source across Menu Bar and Dock badge, verified across ready, idle, checking, paused, recovering, blocked and stale states plus rendered Dock badge sRGB pixel checks | Green renders only when route proof and filter sync are fresh with active clients |
| UI & Previews | Warm paper/charcoal editorial layout, 4-stage route strip, verdict pills, non-modal event detail popover, protected Claude launcher and `SMAppService` login-item wrapper; 17 Xcode Canvas `#Preview` scenarios rendered via Xcode `RenderPreview` | Canvas validates view layout and offline state transitions, not live system menu arrow placement or full accessibility audit |
| Distribution | Automated GitHub-hosted `Release Guard` pipeline builds Universal 2 without credentials, signs with Developer ID, notarizes with Apple, verifies bundle/Mach-service metadata in an isolated job, publishes GitHub Release, and binds Homebrew tap SHA-256 | Signing/notarization occurs on the trusted `main` release workflow after independent source audit |

## Still pending

Physical network loss/recovery, full machine reboot/wake, provider crashes, early boot traffic and complete unknown-attribution coverage. A running app, passing offline suite, or notarization receipt does not prove these cases.

## Data and controls

The journal retains only the latest 80 protected-client metadata events in provider memory and resets when the extension restarts. It contains no packet payloads, chat, URL paths or account credentials. Unknown owners are counted without recording unrelated application histories. Egress checks use the consented Surge path; no direct fallback is provided.

Production activation is explicit. Default Xcode schemes are **00 Guard Tests** (hostless XCTest) and **01 Preview (Safe)** (offline sample UI); host/filter schemes build without activating system filtering. See [Security Model](../SECURITY.md), [Architecture](../ARCHITECTURE.md), [User Guide](UserGuide.md) and [Release Notes](RELEASE-NOTES.md).
