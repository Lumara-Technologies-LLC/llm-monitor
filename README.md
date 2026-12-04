# LLMMonitor

A native macOS menu bar app and floating HUD widget for monitoring local Apple Silicon GPUs, local and remote LLM servers, and cloud AI tool usage in one lightweight window.

Built in Swift 6 with SwiftUI, AppKit, and IOKit. Zero external SwiftPM dependencies.

- **Download page:** https://llm-monitor.lumaratechnologies.com
- **Releases:** https://github.com/Lumara-Technologies-LLC/llm-monitor/releases
- **License:** MIT

## Features

### Menu Bar + Floating HUD
- **Menu bar status item:** Compact live readout (`GPU%` and active GPUs/models) with `isVisible = true` and reliable popover click handling.
- **Popover + pop-out dashboard:** Overview, Local, Fleet (expanded 2-column GPU tiles), and Cloud tabs, plus an optional resizable pop-out macOS window and a **Best Route Now** advisor (`RouteAdvisor`) estimating 24h local/fleet savings.
- **Floating HUD panel:** Non-activating translucent overlay (`FloatingPanelController`) with free multi-monitor dragging and persistent exact placement, GPU sparkline, visual per-GPU micro-grid, open AI apps strip, model limits, compact 3-row mode, and optional Click-Through HUD mode.
- **Power cost & proactive alerts:** Configurable electricity rate (`electricityRateCentsPerKWh`, default `16.84` cents/kWh) via `PowerCostCalculator` (`$/hr`, `$/day`, `$/mo`), `QuotaPaceAnalyzer` (`On pace` / `Hot` early-cap markers), and `AlertEngine` + `AlertNotifier` notifications for quota resets, 80%/100% quota thresholds, and GPU thermals >= 82 C.
- **Efficient polling:** `mtime`/size caching across session logs and config discovery, `Canvas`-rendered sparklines, macOS Low Power Mode interval scaling, and pause on sleep/hidden windows.

### Three Telemetry Scopes
1. **Local (Apple Silicon + local runtimes & AI apps):**
   - Non-sudo `IOKit` `IOAccelerator` GPU utilization and core count, unified memory pressure (`host_statistics64`), thermal state, and grouped open AI apps/coding agents (Cursor, Codex, Claude, Hermes, OMP, OpenCode, Antigravity).
   - Local Ollama (`:11434`), LM Studio (`:1234`), MTPLX (`:8000`, `:8002`), and loopback OpenAI-compatible endpoints.
2. **Remote / Networked GPU & LLM Servers:**
   - Optional Fleet Dashboard (`/api/overview`, `/api/usage`, `/api/routing`, `/api/nodes`) with resilient per-endpoint fallback.
   - Direct custom endpoints for Prometheus/DCGM GPU exporters (`DCGM_FI_DEV_*` / `nvidia_smi_*`), vLLM (with Prometheus `/metrics` parsing for running/waiting requests and KV cache), Ollama, TabbyAPI (`/v1/model`), LLM Gateways (`/engine` + `/v1/models`), OpenAI-compatible servers, Agent Dashboards (`/api/health`), and generic health JSON endpoints, configured via Quick-Connect presets and live `EndpointProbeService` testing in Settings.
3. **Cloud & Model Limits (Read-Only, Secret-Free):**
   - Unified provider quota windows with distinct `5H` (5-Hour) and `7D` (Weekly) badges (`QuotaWindowBadge`) and local usage from Claude Code (`~/.claude/projects`), Codex CLI (`~/.codex/sessions`), OpenCode (`~/.local/share/opencode/opencode.db`), OMP (`~/.omp/agent/agent.db`), Hermes (`~/.hermes/state.db`), and DeepSeek worker logs (`~/.local/state/ds-worker`).
   - Optional passive API reachability checks (Anthropic, OpenAI, DeepSeek, xAI, Google Gemini, OpenCode) without touching API keys or credentials.

### Security and Privacy Model
- **Fail-closed host allowlist:** Only loopback, well-known cloud reachability hosts, and endpoints you explicitly add in Settings are queried. No blind network scanning.
- **Metadata protection:** Blocks `169.254.0.0/16`, `fe80::/10`, IPv4-mapped IPv6, and integer/hex/octal metadata bypass literals on both initial requests and HTTP redirects.
- **Zero secret reads:** Explicitly blocks `.env*`, `auth.json`, `.credentials.json`, `.anthropic_oauth.json`, `api-key`, `*.key`, and `*.pem`.

## Install

### Prebuilt Binary (Apple Silicon, macOS 14+)
1. Download `LLMMonitor-v1.3.2-macos-arm64.dmg` (or `.zip`) from [llm-monitor.lumaratechnologies.com](https://llm-monitor.lumaratechnologies.com) or the [latest GitHub Release](https://github.com/Lumara-Technologies-LLC/llm-monitor/releases/latest).
2. Drag `LLMMonitor.app` to `/Applications`.
3. Because release builds are currently ad-hoc signed rather than Apple Developer notarized, clear quarantine on first launch:

```bash
xattr -cr /Applications/LLMMonitor.app
open /Applications/LLMMonitor.app
```

### Build from Source
Requirements: macOS 14+ (Apple Silicon), Xcode / Swift 6 toolchain.

```bash
git clone https://github.com/Lumara-Technologies-LLC/llm-monitor.git
cd llm-monitor
swift test
bash scripts/build_app.sh
open build/LLMMonitor.app
```

## Configuration

Settings are saved locally at:

```text
~/Library/Application Support/LLMMonitor/config.json
```

Use **Settings...** from the menu bar header or right-click menu to configure polling intervals, timeouts, HUD compact/click-through modes, quota/thermal alerts, electricity rate (`cents/kWh`), scope toggles, an optional Fleet Dashboard URL, and any number of custom remote LLM/GPU endpoints with live connection testing.

## Project Layout

- `CLAUDE.md` - Agent instructions, safety rails, key-file map, and verified local commands.
- `Sources/LLMMonitorCore/` - Collectors, models (`QuotaPaceAnalyzer`, `RouteAdvisor`, `PowerCostCalculator`), allowlist policy, SQLite/HTTP/filesystem infrastructure, and `MonitorCoordinator`.
- `Sources/LLMMonitor/` - SwiftUI dashboard, floating HUD panel (`FloatingPanelController`), status bar controller, notifications (`AlertNotifier`), and Settings UI.
- `Tests/LLMMonitorTests/` - XCTest suites covering local, remote, cloud, fault isolation, signature features, and security allowlist rules.
- `scripts/build_app.sh` - Release build and `.app` bundle script.
- `scripts/package_release.sh` - `.dmg`, `.zip`, and SHA-256 release packaging script.
- `site/` - Static download page deployed to Cloudflare Pages.

## Maintainer

Built and open-sourced by [Lumara Technologies LLC](https://lumaratechnologies.com).
