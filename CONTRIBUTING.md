# Contributing

**English** | [简体中文](CONTRIBUTING.zh-CN.md)

Keep the product strictly scoped to recognized Claude process visibility, read-only IPv6 inspection, and opt-in local Surge connection filtering. Do **not** add proxy forwarding, VPN/SSH tunnels, VPS credentials, automatic Surge/system network writes, telemetry, or account-cleanup features.

## Safe offline development

- Open `ClaudeConnectionWatcher.xcodeproj` and develop against **00 Guard Tests** (hostless `XCTest` unit suite) and **01 Preview (Safe)** (offline sample UI that never activates the production Network Extension or registers Login Items).
- Inspect UI states directly in Xcode Canvas via `Guard/App/GuardPreviews.swift` (17 standalone `#Preview` scenarios covering Main Window dark/light states, Menu Bar popovers, and Dock status badges).
- Keep individual Swift files compact and focused (`≤ 400` lines), and keep code comments in English.
- Run offline verification before opening a pull request:

```bash
python3 scripts/test_publish_release.py
python3 scripts/ci/test_release.py
bash scripts/test.sh
CCW_BUILD_MODE=host bash scripts/build.sh
```

- Automated tests must never activate a production System Extension, modify proxies/routes/DNS, or terminate real user applications. Live System Extension acceptance requires an isolated, explicitly approved signed macOS environment.

## Pull requests & releases

- Develop on a focused `feature/<topic>` branch targeting `main`, and update bilingual documentation (`README.md` / `README.zh-CN.md`, `docs/UserGuide.md` / `docs/UserGuide.zh-CN.md`, and `docs/FEATURE-STATUS.md` / `docs/FEATURE-STATUS.zh-CN.md`, re-rendering HTML guides with `python3 scripts/render-guide.py`) whenever user-visible behavior changes.
- Disclose remaining runtime boundaries honestly; never claim zero IP leaks, universal fail-closed behavior under all OS failures, or account-safety guarantees.
- Never commit private keys, API tokens, Surge profiles, provisioning profiles, `.p12`/`.p8` signing exports, or personal machine paths.
- Releases are built, signed, notarized, verified, and published from `main` through the audited GitHub Actions pipeline documented in [Automated Releases](docs/AUTOMATED-RELEASES.md).
