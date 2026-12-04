# CLAUDE.md

LLMMonitor is a native macOS Swift 6 / SwiftUI / AppKit / IOKit menu bar app and non-activating floating HUD for monitoring Apple Silicon GPUs, local and remote LLM servers, and read-only cloud AI quota windows. It uses zero third-party SwiftPM dependencies (macOS 14+, Liquid Glass on macOS 26+) and ships alongside a static Three.js and interactive macOS demo download site under `site/`.

## Safety rails

1. **Public MIT repo hygiene:** Never commit personal homelab hostnames, Tailscale IPs or domains, local usernames or home paths, client domains, or credentials anywhere in source, docs, tests, or `site/`.
2. **Preserve `AllowlistPolicy` fail-closed security:** Only loopback (`127.0.0.1`, `localhost`, `::1`), explicit `cloudAPIHosts`, and user-configured endpoints in `AppConfig` may be contacted. Keep metadata IP/CIDR/encoded-literal blocking active on both initial requests and HTTP redirects, and never relax secret-file exclusions (`.env*`, `auth.json`, `.credentials.json`, `.anthropic_oauth.json`, `api-key`, `*.key`, `*.pem`).
3. **Preserve menu bar visibility and click reliability:** Keep `statusItem.isVisible = true`, default `Item-0` autosave identifier (so menu bar managers such as Thaw can track it), compact menu bar readout, disposable non-activating `StatusPopoverPanel` (destroyed on close, no `NSApp.activate()` focus stealing, `menu.popUp` for context menu), `FirstMouseHostingView` across all windows, lazy disposable `FloatingPanel` with direct mouse-delta free-dragging (`HUDDragArea` + `constrainFrameRect` override), and optional Click-Through HUD mode (`floatingWidgetClickThrough`).
4. **Release builds and safe cleanup:** `scripts/package_release.sh <version>` builds an ad-hoc signed `.app`, `.zip`, `.dmg`, and `SHA256SUMS.txt` (downloaded copies require `xattr -cr /Applications/LLMMonitor.app`). Avoid `rm -rf` in manual commands; use Python `shutil.rmtree` or `os.remove` for scratch cleanup.

## Key files

| Area | Path | Responsibility |
| --- | --- | --- |
| Package & bundle | `Package.swift`, `Resources/Info.plist` | Swift 6.0 package (`LLMMonitorCore`, `LLMMonitor`, `LLMMonitorTests`) and app bundle metadata (`1.3.2`, build `7`) |
| Collectors | `Sources/LLMMonitorCore/Collectors/` | `AppleSiliconGPUCollector`, `LocalRuntimeCollector`, `RemoteFleetCollector`, `PrometheusMetricsParser`, `CloudUsageCollector`, `ClaudeSessionParser` |
| Coordination & alerts | `Sources/LLMMonitorCore/Coordinator/` | `MonitorCoordinator`, `MonitorViewModel`, `AlertEngine` (quota reset, 80%/100% quota, thermal >= 82 C) |
| Infrastructure & security | `Sources/LLMMonitorCore/Infrastructure/` | `AllowlistPolicy`, `ConfigDiscovery`, `EndpointProbeService`, `HTTPClient`, `LocalFileSystemReader`, `SQLiteReader` |
| Models | `Sources/LLMMonitorCore/Models/` | `AppConfig`, `LocalTelemetry`, `RemoteTelemetry`, `CloudTelemetry`, `QuotaPaceAnalyzer`, `RouteAdvisor`, `PowerCostCalculator`, `TelemetrySnapshot` |
| AppKit shell | `Sources/LLMMonitor/App/` | `LLMMonitorApp`, `AppDelegate`, `FirstMouseHostingView`, `StatusBarController`, `FloatingPanelController`, `AlertNotifier` |
| SwiftUI views | `Sources/LLMMonitor/Views/` | `DashboardView`, `LocalSectionView`, `RemoteFleetSectionView`, `CloudUsageSectionView`, `FloatingWidgetView`, `SettingsView`, `Theme` (`QuotaWindowBadge`) |
| Tests | `Tests/LLMMonitorTests/` | XCTest suites (`AllowlistPolicyTests`, `AppleSiliconAndLocalTests`, `CloudUsageCollectorTests`, `EndpointProbeServiceTests`, `MonitorCoordinatorTests`, `RemoteFleetCollectorTests`, `SignatureFeaturesTests`) and `Mocks/MockTransports.swift` |
| Build & release | `scripts/build_app.sh`, `scripts/package_release.sh` | Release `.app` bundle + ad-hoc codesign, `.zip`/`.dmg` packaging, and SHA-256 sums |
| Docs & CI | `README.md`, `CHANGELOG.md`, `CONTRIBUTING.md`, `SECURITY.md`, `docs/`, `.github/` | Architecture and endpoint docs, release history, security policy, PR/issue templates, and macOS `swift test` CI workflow |
| Download site | `site/` | Static Cloudflare Pages site (`index.html`, `styles.css`, `demo.js`, `scene.js`, `og-image.png`, `favicon.svg`, `apple-touch-icon.png`) |

## Verified local commands

```bash
swift test
bash scripts/build_app.sh
bash scripts/package_release.sh 1.3.2
ditto build/LLMMonitor.app /Applications/LLMMonitor.app
codesign --verify --deep --strict /Applications/LLMMonitor.app
```

## Conventions

- Swift 6 strict concurrency (`Sendable` models/collectors) with zero external SwiftPM dependencies.
- Conventional commits (`docs:`, `feat:`, `fix:`, `perf:`) on `feature/` or `fix/` branches for PRs.
- Every PR opens with `## ELI5` and `## Before & After` (plus `## Screenshots` for UI PRs), written in plain prose with no emojis, no em dashes, and no AI attribution.
