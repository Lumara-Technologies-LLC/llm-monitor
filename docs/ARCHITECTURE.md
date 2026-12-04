# Architecture

LLMMonitor is a native macOS application built in Swift 6 with SwiftUI, AppKit, and IOKit. It has zero external SwiftPM dependencies and separates all telemetry collection, security enforcement, and analytics into a platform-testable core library (`LLMMonitorCore`) behind a thin macOS shell (`LLMMonitor`).

## High-Level System Overview

```mermaid
flowchart TD
    subgraph App["LLMMonitor (AppKit + SwiftUI Shell)"]
        SB["StatusBarController (NSStatusItem + StatusPopoverPanel)"]
        FP["FloatingPanelController (Lazy FloatingPanel HUD)"]
        AD["AppDelegate (Dashboard + Settings NSWindow, Power & Sleep Observers)"]
        AN["AlertNotifier (UNUserNotificationCenter)"]
    end

    subgraph Core["LLMMonitorCore (Swift 6 Actors & Sendable Models)"]
        VM["MonitorViewModel (@MainActor @Observable)"]
        MC["MonitorCoordinator (Actor Poll Loop)"]
        AE["AlertEngine (30m Cooldown State Machine)"]
        RA["RouteAdvisor / QuotaPaceAnalyzer / PowerCostCalculator"]

        GPU["AppleSiliconGPUCollector (IOKit + host_statistics64)"]
        LR["LocalRuntimeCollector (Loopback Runtimes + Processes)"]
        RF["RemoteFleetCollector (Fleet API + DCGM + Direct Nodes)"]
        CU["CloudUsageCollector (Read-Only Local Logs + Passive Probes)"]

        AP["AllowlistPolicy (Fail-Closed URL & File Gate)"]
        HT["URLSessionHTTPTransport"]
        FS["LocalFileSystemReader + SQLiteReader"]
    end

    SB --> VM
    FP --> VM
    AD --> VM
    VM --> AN
    VM --> AE
    VM --> RA
    VM --> MC

    MC --> GPU
    MC --> LR
    MC --> RF
    MC --> CU

    LR --> HT
    RF --> HT
    CU --> HT
    CU --> FS
    RF --> FS
    HT --> AP
    FS --> AP
```

## Module Boundaries

| Target | Path | Responsibility |
| --- | --- | --- |
| `LLMMonitorCore` | `Sources/LLMMonitorCore/` | Actors, collectors, immutable `Sendable` telemetry models, security allowlists, HTTP/filesystem/SQLite transports, analytics, and `MonitorViewModel`. |
| `LLMMonitor` | `Sources/LLMMonitor/` | `NSApplication` lifecycle, menu bar status item, disposable popover panel, lazy floating HUD, Dashboard and Settings windows, notifications, and SwiftUI views. |
| `LLMMonitorTests` | `Tests/LLMMonitorTests/` | Deterministic XCTest suites using injected mock transports (`MockTransports.swift`) with zero live network or filesystem dependencies. |

## Concurrency and Adaptive Polling

All telemetry polling runs inside `MonitorCoordinator` (a Swift `actor`) on a detached `.utility` priority task so background work stays on Apple Silicon efficiency cores. Each poll fans out across active collectors concurrently with `withTaskGroup`, then publishes a single immutable `TelemetrySnapshot` back to `MonitorViewModel` on `@MainActor`.

### Activity Modes

`MonitorViewModel` automatically adjusts polling cadence and collector scope based on visible UI and macOS power state:

| Activity Mode | Trigger | Effective Interval (Normal) | Effective Interval (Low Power Mode) | Collectors Run |
| --- | --- | --- | --- | --- |
| `active` | Menu bar popover or visible pop-out Dashboard window open | `pollIntervalSeconds` (min `5s`, default `10s`) | `max(pollInterval * 2, 20s)` | All scopes (full GPU, runtimes, remote nodes, cloud) |
| `hudOnly` | Only the Floating HUD is visible | `max(pollInterval * 2, 20s)` | `max(pollInterval * 2, 45s)` | Local GPU, lightweight remote summary, cloud quotas |
| `menuBarOnly` | No popover, Dashboard, or HUD open | `max(pollInterval, 30s)` | `max(pollInterval, 60s)` | Local GPU and lightweight remote summary only |
| `paused` | System sleep, display sleep, or screen lock | Stopped | Stopped | None (refreshes 2s after system wake) |

Additional efficiency guardrails:
- `Task.sleep` uses timer coalescing tolerances of `20%` (normal) and `30%` (Low Power Mode), minimum `1s`.
- `RemoteFleetCollector` polls `/api/nodes` on the first poll, every 3rd poll, or explicit refresh, reusing cached host GPU cards between ticks.
- `CloudUsageCollector` and `ConfigDiscovery` cache parsed files by `mtime` and byte size so unchanged session logs are not re-parsed.
- `AppleSiliconGPUCollector` retains a rolling 30-sample utilization history rendered with SwiftUI `Canvas`.

## AppKit Window and Click Reliability Model

LLMMonitor runs as an `.accessory` app (`LSUIElement = true`) and avoids standard `NSPopover` and `isMovableByWindowBackground` pitfalls across multi-monitor macOS setups:

```mermaid
flowchart LR
    BTN["NSStatusBarButton (Item-0)"] -->|Left Click| SPP["StatusPopoverPanel (NSPanel, nonactivatingPanel)"]
    BTN -->|Right Click| MENU["NSMenu.popUp (Does Not Mutate statusItem.menu)"]
    SPP -->|Outside Click / Escape / Space Change| CLOSE["ignoresMouseEvents=true, orderOut, contentView=nil, close, nil"]
    HUD["FloatingPanel (Lazy NSPanel, level=.floating)"] -->|Hidden| DESTROY["Destroyed completely in WindowServer"]
    HUD -->|Drag anywhere on card| DRAG["Direct mouse-delta setFrameOrigin + constrainFrameRect override"]
    WIN["Dashboard / Settings NSWindow"] --> FM["FirstMouseHostingView (acceptsFirstMouse=true)"]
```

- **Disposable popover panel (`StatusBarController`)**: Opens a fresh `.nonactivatingPanel` borderless `NSPanel` (`NSGlassEffectView` with 16pt corner radius on macOS 26+, `NSVisualEffectView` on macOS 14 to 25) without calling `NSApp.activate()`. On close, it immediately sets `ignoresMouseEvents = true`, orders out, clears `contentView`, closes, and releases the instance so zero WindowServer windows remain.
- **Lazy free-drag Floating HUD (`FloatingPanelController`)**: Instantiated only while visible and destroyed when hidden. Uses `FloatingWidgetView`'s background `HUDDragArea` for direct screen-coordinate `setFrameOrigin` dragging across all displays, overrides `constrainFrameRect(_:to:)` to prevent edge or menu-bar snapping, and persists the exact frame to `UserDefaults` on mouse-up. Optional Click-Through mode (`ignoresMouseEvents = true`) supports holding Option (`⌥`) to temporarily grab and reposition the HUD.
- **First-click responsiveness (`FirstMouseHostingView`)**: Shared across popover, HUD, Dashboard, and Settings windows so buttons and tabs respond on the first click even when another application is frontmost.

## Security Enforcement Flow

Every outbound HTTP request (including HTTP redirects) and every local file read passes through `AllowlistPolicy`:

1. **Network requests (`URLSessionHTTPTransport` -> `AllowlistPolicy.isRequestAllowed`)**:
   - Rejects non-`http`/`https` schemes, embedded `user:pass@` URLs, and invalid ports.
   - Blocks cloud metadata and link-local ranges: `169.254.0.0/16` (including decimal, hex, and octal IPv4 literals), `fe80::/10`, `metadata.google.internal`, `metadata.goog`, and IPv4-mapped/IPv4-compatible IPv6 encodings.
   - Permits only loopback hosts (`127.0.0.1`, `localhost`, `::1`), the six passive cloud reachability hosts (`api.anthropic.com`, `api.openai.com`, `api.deepseek.com`, `api.x.ai`, `generativelanguage.googleapis.com`, `opencode.ai`), and hosts explicitly configured in `AppConfig`.
2. **Local file reads (`LocalFileSystemReader` / `SQLiteReader` -> `AllowlistPolicy.isAllowedFilePath`)**:
   - Canonicalizes symlinks via `realpath` before checking roots so symlinks cannot escape allowed telemetry directories.
   - Explicitly denies any path containing a `vaults` path component or matching `.env`, `.env.*`, `auth.json`, `.credentials.json`, `.anthropic_oauth.json`, `api-key`, `*.key`, or `*.pem`.

## Analytics and Alerting

- **`QuotaPaceAnalyzer`**: Compares elapsed window fraction against used quota fraction to classify burn rate as `On pace`, `Hot` (ahead of pace with projected early cap), or `Exhausted`.
- **`RouteAdvisor`**: Ranks available local runtimes, remote fleet models, and cloud quotas by remaining headroom and estimates 24-hour cloud spend avoided by local/fleet token volume.
- **`PowerCostCalculator`**: Converts live fleet power draw (watts) and `electricityRateCentsPerKWh` into hourly, daily, and monthly USD estimates.
- **`AlertEngine` + `AlertNotifier`**: Seeds a silent baseline on first snapshot, then delivers macOS notifications (with a 30-minute per-key cooldown) on quota resets (`>= 50%` or exhausted dropping to `<= 10%`), 80% quota warnings, 100% exhaustion, remote GPU temperature `>= 82 C`, and Apple Silicon `critical` thermal state.
