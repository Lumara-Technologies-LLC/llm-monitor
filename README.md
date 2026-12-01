# LLMMonitor

A native macOS menu bar app and floating HUD widget for monitoring local Apple Silicon GPUs, local and remote LLM servers, and cloud AI tool usage in one lightweight window.

Built in Swift 6 with SwiftUI, AppKit, and IOKit. Zero external SwiftPM dependencies.

- **Download page:** https://llm-monitor.lumaratechnologies.com
- **Releases:** https://github.com/Lumara-Technologies-LLC/llm-monitor/releases
- **License:** MIT

## Features

### Menu Bar + Floating HUD
- **Menu bar status item:** Live readout showing local GPU utilization and active model count.
- **Popover dashboard:** Overview, Local, Remote, and Cloud tabs with an expandable source health strip.
- **Floating HUD panel:** Non-activating translucent overlay with persistent position, GPU sparkline, per-host GPU bars, active models, and compact 3-row mode.

### Three Telemetry Scopes
1. **Local (Apple Silicon + local runtimes):**
   - Non-sudo `IOKit` `IOAccelerator` GPU utilization and core count, unified memory pressure (`host_statistics64`), thermal state, and active GPU processes.
   - Local Ollama (`:11434`), LM Studio (`:1234`), MTPLX (`:8000`, `:8002`), and loopback OpenAI-compatible endpoints.
2. **Remote / Networked GPU & LLM Servers:**
   - Optional Fleet Dashboard (`/api/overview`, `/api/usage`, `/api/routing`, `/api/nodes`).
   - Direct custom endpoints for vLLM (with Prometheus `/metrics` parsing for running/waiting requests and KV cache), Ollama, LLM Gateways (`/engine` + `/v1/models`), OpenAI-compatible servers, Agent Dashboards (`/api/health`), and generic health JSON endpoints.
3. **Cloud & Local AI Tool Usage (Read-Only, Secret-Free):**
   - Reads local usage databases and logs from Claude Code (`~/.claude/projects`), OpenCode (`~/.local/share/opencode/opencode.db`), OMP (`~/.omp/agent/agent.db`), Hermes (`~/.hermes/state.db`), and DeepSeek worker logs (`~/.local/state/ds-worker`).
   - Optional passive API reachability checks (Anthropic, OpenAI, DeepSeek, xAI, Google Gemini, OpenCode) without touching API keys or credentials.

### Security and Privacy Model
- **Fail-closed host allowlist:** Only loopback, well-known cloud reachability hosts, and endpoints you explicitly add in Settings are queried. No blind network scanning.
- **Metadata protection:** Blocks `169.254.0.0/16`, `fe80::/10`, IPv4-mapped IPv6, and integer/hex/octal metadata bypass literals on both initial requests and HTTP redirects.
- **Zero secret reads:** Explicitly blocks `.env*`, `auth.json`, `.credentials.json`, `.anthropic_oauth.json`, `api-key`, `*.key`, and `*.pem`.

## Install

### Prebuilt Binary (Apple Silicon, macOS 14+)
1. Download `LLMMonitor-v1.0.0-macos-arm64.dmg` (or `.zip`) from [llm-monitor.lumaratechnologies.com](https://llm-monitor.lumaratechnologies.com) or the [latest GitHub Release](https://github.com/Lumara-Technologies-LLC/llm-monitor/releases/latest).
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

Use **Settings...** from the menu bar right-click menu to configure polling intervals, timeouts, scope toggles, an optional Fleet Dashboard URL, and any number of custom remote LLM/GPU endpoints.

## Project Layout

- `Sources/LLMMonitorCore/` - Collectors, models, allowlist policy, SQLite/HTTP/filesystem infrastructure, and `MonitorCoordinator`.
- `Sources/LLMMonitor/` - SwiftUI dashboard, floating HUD panel, status bar controller, and Settings UI.
- `Tests/LLMMonitorTests/` - XCTest suites covering local, remote, cloud, fault isolation, and security allowlist rules.
- `scripts/build_app.sh` - Release build and `.app` bundle script.
- `scripts/package_release.sh` - `.dmg`, `.zip`, and SHA-256 release packaging script.
- `site/` - Static download page deployed to Cloudflare Pages.

## Maintainer

Built and open-sourced by [Lumara Technologies LLC](https://lumaratechnologies.com).
