# Architecture & How Guard Works

`fuck-anthropic guard` is a zero-backend, local-only macOS security companion built with native Swift, AppKit, and Apple's `NetworkExtension` framework (`NEFilterDataProvider`). It pairs a user-space host auditing app with a kernel-attributed Network System Extension so recognized Claude clients only communicate through a separately managed, verified local **Surge** listener.

```text
fuck-anthropic-guard/
├── ClaudeConnectionWatcher.xcodeproj   # 4 schemes: 00 Guard Tests · 01 Preview (Safe) · 02 Watcher · 04 Filter
├── Guard/
│   ├── App/                            # AppKit UI, single-source status state machine, Canvas #Previews
│   ├── Shared/                         # Runtime identity, process identity & monotonic timers
│   └── Tests/                          # Hostless XCTest & 925 offline state/protocol/pixel assertions
├── Sources/                            # Core Surge auditor, XPC lease controller, ancestry & localization
├── NetworkFilter/                      # NEFilterDataProvider System Extension + BSM audit_token C bridge
├── Preview/                            # Isolated offline Preview bundle metadata (no system extension)
├── Resources/                          # App icons (.icns / .png) & en / zh-Hans InfoPlist strings
├── docs/                               # Bilingual User Guide (MD + offline HTML), Validation Status, Release Notes
└── scripts/                            # Reproducible Universal 2 build, scope check & CI signing/verification
```

---

## 1. System Architecture

```mermaid
flowchart TB
    subgraph CLIENTS["Recognized Local Clients (Same macOS UID)"]
        CD["Claude Desktop<br/>com.anthropic.claudefordesktop (Team Q6L2SF6YDW)"]
        CC["Native Claude Code CLI<br/>com.anthropic.claude-code (Team Q6L2SF6YDW)"]
        CH["Verified Descendants<br/>Traceable same-user child processes"]
        CD --> CH
        CC --> CH
    end

    subgraph EXT["NetworkFilter · NEFilterDataProvider System Extension"]
        FLOW["handleNewFlow & Tracked Flow Table<br/>• Explicit loopback (127.0.0.0/8, ::1/128) + default outbound rules<br/>• Drops non-TCP (UDP/QUIC), direct remote IPs & wrong local ports"]
        ID["Kernel BSM audit_token_t Verifier<br/>• Async off-queue SecCode signature & bundle ancestry check<br/>• Bounded pending tickets + dual ESRCH generation reclamation"]
        LEASE["Monotonic Lease & Sequence Gate<br/>• 6-second short-lived permits bound to boot/session & challenge<br/>• Immediate revocation on expiry, drift, or pause/block"]
        FLOW <--> ID
        LEASE --> FLOW
    end

    subgraph HOST["Guard Host App (User-Space Control & Editorial UI)"]
        AUD["LocalSurgeAuditor (Rolling Dual-Snapshot)<br/>• Signed surge-cli & kernel socket listener ownership<br/>• Rule mode, MITM/scripting/rewrite/temp-rules off<br/>• First IN-PORT rule pinned to Hysteria2 (+ optional reviewed HTTPS backup)<br/>• Consented egress probe via Surge (task-isolated URLSession)"]
        WATCH["Drift Watchers & Login Control<br/>• NWPathMonitor · SCDynamicStore · NSWorkspace sleep/wake<br/>• SMAppService Login Item (Guard only) & Protected Claude Launcher"]
        STATE["GuardMenuIndicator (Single State Source)<br/>• Main Window 4-Stage Pipeline & 80-Event In-Memory Journal<br/>• Synchronized Menu Bar Item & Compact Popover<br/>• Synchronized Dock Icon Status Badge"]
        AUD --> STATE
        WATCH --> AUD
    end

    subgraph SURGE["Separately Managed Surge (Traffic Forwarder)"]
        PORT["Dedicated Local HTTP Listener<br/>e.g. 127.0.0.1:6154"]
        NODE["Pinned Hysteria2 Proxy Policy<br/>(Zero DIRECT fallback)"]
        PORT --> NODE
    end

    CLIENTS ==>|"All outbound sockets"| FLOW
    FLOW ==>|"Allowed ONLY when lease fresh<br/>TCP -> 127.0.0.1:6154"| PORT
    AUD <-->|"Code-signed Mach XPC<br/>6s sequenced permits & 80-event ring"| LEASE
    AUD -.->|"Read-only CLI, socket & egress audit<br/>(Never mutates Surge)"| PORT
```

---

## 2. How Protection Works

### 2.1 Loopback-Inclusive Flow Interception (`NEFilterDataProvider`)
Standard macOS firewall rules often exempt `localhost`, which would leave local proxy ports (`127.0.0.1:6152` vs `127.0.0.1:6154`) unobserved. `NetworkFilter` installs explicit loopback network rules (`127.0.0.0/8` and `::1/128`) alongside default outbound rules so **every** outbound socket—whether targeting a remote public IP or a local proxy port—enters `handleNewFlow`.

- **Asynchronous identity resolution**: Uncached `SecCode` signature checks run off the serial lease queue while the flow waits in `.pause()`, keeping permit renewals responsive under bursty CLI subprocess spawning. Duplicate flow registrations cancel only the superseded single ticket rather than flushing unrelated waiters.
- **Active mid-stream revocation**: Permitted sockets receive bounded data-verdict windows rather than permanent one-shot allows. When a permit expires or is revoked, already-open sockets are dropped on their next data window.

### 2.2 Kernel `audit_token_t` Attribution & Safe Identity Reclamation
Process names and bare PIDs are spoofable and subject to PID wraparound. `NetworkFilter/Sources/AuditToken.c` extracts the kernel BSM `audit_token_t` (PID, UID, and process version/generation) directly from each `NEFilterFlow`:

1. **Cryptographic identity**: Matches Apple code signatures against Anthropic's Team ID (`Q6L2SF6YDW`) for `com.anthropic.claudefordesktop` and `com.anthropic.claude-code`, resolving enclosing `.app` bundles when helper binaries live inside frameworks.
2. **Same-user ancestry**: Walks parent chains within the same macOS UID to cover child processes spawned by Claude Code or Desktop MCP tools, while explicitly excluding Surge and unrelated system daemons.
3. **Dual-corroborated `ESRCH` cleanup**: Retired audit-token generations are evicted from the bounded cache only when both `audit_token` liveness and an independent PID probe report `ESRCH` (never on `EPERM` or transient sandbox errors).

### 2.3 Rolling Surge Route Auditing & Short-Lived Permits
Guard never acts as a proxy and never edits Surge profiles. Instead, `LocalSurgeAuditor` runs on an independent control queue and renews **6-second sequenced permits** over a code-signed Mach XPC service only while every route invariant holds:

- **Listener ownership**: Kernel socket inspection (`proc_pidinfo`) confirms a validly signed `Surge` process owns `127.0.0.1:<dedicated-port>`.
- **Profile & rule invariants**: Surge is in `Rule` mode with MITM, scripting, URL rewrite, and temporary rules disabled; the **first** effective rule is `IN-PORT,<port>,<policy>` pointing to a supported Hysteria2 policy (or an explicit two-member fallback with one IP-addressed HTTPS backup and zero `DIRECT` members). Unrelated app rules placed below that first `IN-PORT` rule do not break the dedicated route digest.
- **Rolling dual-snapshot reuse & egress verification**: Fast intermediate ticks verify lightweight runtime invariants while bounded profile/egress probes verify actual exit IPs via `api.ipify.org` through Surge (with per-task `URLSessionTaskMetrics` remote-peer checks preventing direct-connection contamination).
- **Monotonic sequence gate**: Every XPC update carries a strictly increasing sequence number and boot/session binding so a delayed permit can never overwrite a newer block or pause command.

### 2.4 Single-Source 6-State UI (`GuardMenuIndicator`)
Main window cards, the Menu Bar icon and popover, and the Dock application icon badge all derive from one pure value calculation (`GuardMenuIndicator.resolve`):

| State | Badge Color | Condition |
| :--- | :--- | :--- |
| `.protected` | **Green** | Route verification + live filter XPC sync are fresh **and** ≥1 recognized Claude process is running. |
| `.idle` | **Blue** | Route verification + live filter XPC sync are fresh, with 0 active Claude processes. |
| `.checking` | **Yellow** | Bounded 8-second initial startup grace while the first audit completes (flows remain blocked until verified). |
| `.recovering` | **Yellow** | Protection recovered from a recent interruption; held under a 60-second stability observation window. |
| `.paused` | **Red** | User explicitly paused checks (manual block or **Keep blocking and quit**); requires manual **Resume checks…**. |
| `.attention` | **Red** | Protection disabled, route fault/drift detected, permit expired, or filter XPC heartbeat stale/unknown. |

---

## 3. Isolated Preview & Zero-Credential Release Pipeline

- **Compile-time Preview isolation (`CCW_PREVIEW`)**: Both **00 Guard Tests** and **01 Preview (Safe)** exclude `LiveModel`, `FilterController`, `FilterSystemExtension`, and `LocalSurgeAuditor` activation paths (`scripts/check_scope.py` enforces this boundary on every test run). Developers and reviewers can inspect all 17 UI states in Xcode Canvas (`Guard/App/GuardPreviews.swift`) without installing a System Extension or touching system networking.
- **Compartmentalized CI releases (`Release Guard`)**: In `.github/workflows/release.yml`, Universal 2 (`arm64` + `x86_64`) compilation and `--self-test` run in an untrusted build job with **zero signing secrets**. Signing and Apple notarization run in an isolated job that never executes product code, followed by a separate secret-free verification job that validates code signatures, System Extension Mach metadata, staple tickets, and SHA-256 digests before publishing the GitHub Release and updating [`LeiZiKang/homebrew-tap`](https://github.com/LeiZiKang/homebrew-tap).
