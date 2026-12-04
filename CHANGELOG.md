# Changelog

All notable changes to LLMMonitor are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.3.2] - 2026-12-03

### Fixed
- Replaced reused `NSPopover` with a disposable, non-activating `StatusPopoverPanel` (`NSGlassEffectView` with 16pt corner radius on macOS 26+) so closed popovers and tooltips never linger in WindowServer, never steal active-app focus, and never mutate `statusItem.menu`.
- Created `FloatingPanel` lazily and destroyed it completely when hidden; attached `FloatingHUDContainerView` on panel creation even when AppKit initializes a fresh `NSPanel` with a default content view.
- Replaced `window?.performDrag(with:)` with direct mouse-delta `setFrameOrigin` dragging across the full HUD background plus a `constrainFrameRect` override and immediate `UserDefaults` persistence so the HUD moves freely across monitors without snapping back.
- Wired shared `FirstMouseHostingView` into popover, HUD, Dashboard, and Settings windows so controls respond on the first click when LLMMonitor is not frontmost, and added clean `windowWillClose` teardown.
- Preserved explicit reported quota durations (`1 Day`, `3 Day`, `15 Hour`) in `QuotaWindowBadge` and kept distinct secondary quota labels on Overview as reset approaches.

### Changed
- Simplified UI chrome across views: 1-word tabs (`Overview`, `Local`, `Fleet`, `Cloud`), calmer Liquid Glass surfaces, tighter `Best` route banner, borderless active-app chips, 4-column Fleet KPI strip, and removed redundant legend pills and duplicate buttons.

## [1.3.1] - 2026-12-02

### Added
- Optional Click-Through Floating HUD mode (`floatingWidgetClickThrough`) accessible from the HUD header, menu bar context menu, Dashboard More menu, and Settings.

### Fixed
- Disabled `isMovableByWindowBackground` on Floating HUD, Dashboard, and Settings windows to prevent missed button clicks during small pointer movements.
- Switched Floating HUD to a borderless non-activating panel with explicit hit shapes (`.contentShape`) across SwiftUI controls.

## [1.3.0] - 2026-12-02

### Added
- `QuotaPaceAnalyzer` burn-rate pacing markers (`On pace` / `Hot` early-cap indicators) on quota bars.
- `RouteAdvisor` ("Best Route Now") ranking local, fleet, and cloud headroom with estimated 24h local/fleet savings.
- `PowerCostCalculator` with configurable electricity rate (`electricityRateCentsPerKWh`, default `16.84` cents/kWh) for hourly, daily, and monthly GPU power estimates.
- `AlertEngine` and `AlertNotifier` for proactive macOS notifications on quota resets, 80%/100% quota limits, and GPU thermal thresholds (`>= 82 C` remote or `critical` local).

## [1.2.1] - 2026-12-02

### Changed
- Eliminated WindowServer compositing lag on the Floating HUD and shifted polling loops to `.utility` priority efficiency cores.
- Added adaptive polling intervals across `active`, `hudOnly`, `menuBarOnly`, and `paused` (sleep/lock) modes plus macOS Low Power Mode scaling.
- Added `mtime`/size caching across session log parsers and config discovery to cut idle CPU and memory usage.

## [1.2.0] - 2026-12-02

### Added
- Distinct `5H` (5-Hour) and `7D` (Weekly) quota window badges across Overview, Cloud, and Floating HUD views.
- Compact menu bar status readout (`GPU%` and active fleet GPU count) and interactive macOS demo on the download site.

## [1.1.0] - 2026-12-02

### Added
- Embedded `LLMMonitorGitCommit` provenance into `Info.plist` during `scripts/build_app.sh`.
- Redesigned Settings with a macOS 26 sidebar layout, Quick-Connect endpoint presets, and live `EndpointProbeService` connection testing.

## [1.0.0] - 2026-12-01

### Added
- Initial open-source release of LLMMonitor for macOS 14+ (Apple Silicon) with zero external SwiftPM dependencies.
- Local Apple Silicon GPU (`IOKit`), unified memory, thermal, local LLM runtime, and open AI app monitoring.
- Resilient remote Fleet Dashboard, Prometheus/DCGM GPU exporter, vLLM, Ollama, TabbyAPI, and gateway monitoring.
- Read-only, secret-free cloud AI usage and quota aggregation protected by fail-closed `AllowlistPolicy`.
