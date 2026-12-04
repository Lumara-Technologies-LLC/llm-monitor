# LLMMonitor

[![CI](https://github.com/Lumara-Technologies-LLC/llm-monitor/actions/workflows/ci.yml/badge.svg)](https://github.com/Lumara-Technologies-LLC/llm-monitor/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Lumara-Technologies-LLC/llm-monitor)](https://github.com/Lumara-Technologies-LLC/llm-monitor/releases/latest)
[![Platform](https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-0a84ff)](https://llm-monitor.lumaratechnologies.com)
[![Swift](https://img.shields.io/badge/Swift-6.0-f05138)](Package.swift)
[![License: MIT](https://img.shields.io/badge/License-MIT-22c55e)](LICENSE)

A native macOS menu bar app and floating HUD widget for monitoring local Apple Silicon GPUs, local and remote LLM servers, and cloud AI tool usage in one lightweight window.

Built in Swift 6 with SwiftUI, AppKit, and IOKit. Zero external SwiftPM dependencies.

![LLMMonitor macOS menu bar dashboard and floating HUD preview](site/og-image.png)

- **Download & Interactive Demo:** [llm-monitor.lumaratechnologies.com](https://llm-monitor.lumaratechnologies.com)
- **Releases:** [github.com/Lumara-Technologies-LLC/llm-monitor/releases](https://github.com/Lumara-Technologies-LLC/llm-monitor/releases)
- **License:** [MIT](LICENSE)

## Documentation

| Guide | What It Covers |
| --- | --- |
| [Architecture](docs/ARCHITECTURE.md) | System diagram, Swift 6 actor concurrency, adaptive E-core polling modes, AppKit window lifecycle, and security enforcement. |
| [Configuration & Endpoints](docs/CONFIGURATION.md) | Full `config.json` schema, all 8 remote endpoint kinds (`fleetDashboard`, `prometheusGPU`, `vllm`, `ollama`, `openAICompatible`, `gateway`, `hermesDashboard`, `healthJSON`), and allowlisted local telemetry paths. |
| [Changelog](CHANGELOG.md) | Release history from `v1.0.0` through `v1.3.2`. |
| [Security Policy](SECURITY.md) | Fail-closed allowlist model, SSRF/metadata protections, zero-secret file rules, and vulnerability reporting. |
| [Contributing](CONTRIBUTING.md) | Local dev setup, Swift 6 concurrency and mock-test rules, and PR guidelines. |
| [CLAUDE.md](CLAUDE.md) | Coding-agent safety rails, key-file map, and verified local commands. |

## Features

### Menu Bar + Floating HUD
- **Menu bar status item:** Compact live readout (`GPU%` and active fleet GPUs) backed by a disposable non-activating popover panel (`StatusPopoverPanel`) that never steals active-app focus and leaves zero lingering windows on close.
- **Dashboard views:** `Overview`, `Local`, `Fleet` (2-column per-GPU cards), and `Cloud` tabs, plus a resizable pop-out macOS window and a **Best Route Now** advisor (`RouteAdvisor`) estimating 24h local/fleet savings.
- **Floating HUD panel:** Lazy translucent overlay (`FloatingPanelController`) you can drag freely from anywhere on the card across monitors without snapping back, with persistent placement, GPU sparkline, per-GPU micro-grid, open AI apps strip, model limits, compact 3-row mode, and optional Click-Through mode (hold Option `⌥` to move when locked).
- **Power cost & proactive alerts:** Configurable electricity rate (`electricityRateCentsPerKWh`, default `16.84` cents/kWh) via `PowerCostCalculator` (`$/hr`, `$/day`, `$/mo`), `QuotaPaceAnalyzer` (`On pace` / `Hot` early-cap markers), and `AlertEngine` + `AlertNotifier` notifications for quota resets, 80%/100% quota thresholds, and GPU thermals `>= 82 C`.
- **Efficient polling:** `mtime`/size caching across session logs and config discovery, `Canvas`-rendered sparklines, `.utility` efficiency-core scheduling, macOS Low Power Mode scaling, and automatic pause on sleep or screen lock.

### Three Telemetry Scopes
1. **Local (Apple Silicon + local runtimes & AI apps):**
   - Non-sudo `IOKit` `IOAccelerator` GPU utilization and core count, unified memory pressure (`host_statistics64`), thermal state, and grouped open AI apps/coding agents (Cursor, Codex, Claude, Hermes, OMP, OpenCode, Antigravity).
   - Local Ollama (`:11434`), LM Studio (`:1234`), MTPLX (`:8000`, `:8002`), and loopback OpenAI-compatible endpoints.
2. **Remote / Networked GPU & LLM Servers:**
   - Optional Fleet Dashboard (`/api/overview`, `/api/usage`, `/api/routing`, `/api/nodes`) with resilient per-endpoint fallback.
   - Direct custom endpoints for Prometheus/DCGM GPU exporters (`DCGM_FI_DEV_*` / `nvidia_smi_*`), vLLM (including Prometheus `/metrics` for running/waiting queues and KV cache), Ollama, TabbyAPI (`/v1/model`), LLM Gateways (`/engine` + `/v1/models`), OpenAI-compatible servers, Agent Dashboards (`/api/health`), and generic health JSON endpoints, configured via Quick-Connect presets and live `EndpointProbeService` testing in Settings.
3. **Cloud & Model Limits (Read-Only, Secret-Free):**
   - Unified provider quota windows preserving explicit durations (`5H`, `24H` Daily, `7D` Weekly, `30D`, or custom N-Day/N-Hour windows) from Claude Code (`~/.claude/projects`), Codex CLI (`~/.codex/sessions`), OpenCode (`~/.local/share/opencode/opencode.db`), OMP (`~/.omp/agent/agent.db`), Hermes (`~/.hermes/state.db`), and DeepSeek worker logs (`~/.local/state/ds-worker`).
   - Optional passive API reachability checks (Anthropic, OpenAI, DeepSeek, xAI, Google Gemini, OpenCode) without reading or transmitting API keys.

### Security and Privacy Model
- **Fail-closed host allowlist:** Only loopback, well-known cloud reachability hosts, and endpoints you explicitly add in Settings are queried. No blind network scanning.
- **Metadata protection:** Blocks `169.254.0.0/16`, `fe80::/10`, IPv4-mapped IPv6, and integer/hex/octal metadata bypass literals on both initial requests and HTTP redirects.
- **Zero secret reads:** Explicitly blocks `.env*`, `auth.json`, `.credentials.json`, `.anthropic_oauth.json`, `api-key`, `*.key`, `*.pem`, and `vaults` path segments even across symlinks. See [SECURITY.md](SECURITY.md).

## Install

### Prebuilt Binary (Apple Silicon, macOS 14+)
1. Download `LLMMonitor-v1.3.2-macos-arm64.dmg` (or `.zip`) from [llm-monitor.lumaratechnologies.com](https://llm-monitor.lumaratechnologies.com) or the [latest GitHub Release](https://github.com/Lumara-Technologies-LLC/llm-monitor/releases/latest).
2. Drag `LLMMonitor.app` into `/Applications`.
3. Because release builds are currently ad-hoc signed rather than Apple Developer notarized, clear macOS quarantine once before opening:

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

Settings are saved locally at `~/Library/Application Support/LLMMonitor/config.json`. Open **Settings...** from the popover gear button or by right-clicking the menu bar item, or see [docs/CONFIGURATION.md](docs/CONFIGURATION.md) for the full JSON schema and endpoint payload contracts.

## Troubleshooting

- **"LLMMonitor is damaged and can't be opened" or Gatekeeper warning:** Release binaries are ad-hoc signed. Run `xattr -cr /Applications/LLMMonitor.app` once, then open the app normally.
- **Menu bar icon hidden on a notched MacBook or with Thaw / Ice / Bartender:** LLMMonitor registers with `statusItem.isVisible = true` and default autosave key `com.lumaratechnologies.LLMMonitor:Item-0`. Open your menu bar manager's layout settings and move `LLMMonitor` into the visible section.
- **Remote LAN / Tailscale nodes show offline on macOS 15+:** Ensure LLMMonitor is allowed in **System Settings -> Privacy & Security -> Local Network**, then click **Test** in LLMMonitor Settings -> Remote Fleet.
- **Moving or unlocking the Floating HUD:** Drag directly from anywhere on the HUD card to place it on any display. If you enabled **Click-Through Floating HUD**, hold Option (`⌥`) while dragging or toggle Click-Through off from the menu bar right-click menu or Settings.
- **Resetting saved HUD position:** Run `defaults delete com.lumaratechnologies.LLMMonitor LLMMonitor.FloatingPanelFrame` and relaunch LLMMonitor to return the HUD to the top-right default corner.

## Project Layout

- `README.md`, `CHANGELOG.md`, `CONTRIBUTING.md`, `SECURITY.md`, `CLAUDE.md` - User, contributor, security, release, and coding-agent docs.
- `docs/` - Architecture overview (`ARCHITECTURE.md`) and configuration/endpoint reference (`CONFIGURATION.md`).
- `Sources/LLMMonitorCore/` - Collectors, models (`QuotaPaceAnalyzer`, `RouteAdvisor`, `PowerCostCalculator`), allowlist policy, SQLite/HTTP/filesystem infrastructure, and `MonitorCoordinator`.
- `Sources/LLMMonitor/` - SwiftUI dashboard, floating HUD panel (`FloatingPanelController`), disposable status popover (`StatusBarController`), `FirstMouseHostingView`, notifications (`AlertNotifier`), and Settings UI.
- `Tests/LLMMonitorTests/` - Deterministic XCTest suites covering local, remote, cloud, fault isolation, signature features, and security allowlist rules.
- `scripts/` - Release `.app` builder (`build_app.sh`) and `.dmg`/`.zip`/SHA-256 packager (`package_release.sh`).
- `site/` - Static download page and interactive macOS demo deployed to Cloudflare Pages.
- `.github/` - macOS Swift CI workflow (`workflows/ci.yml`), PR template, and issue templates.

## Maintainer

Built and open-sourced by [Lumara Technologies LLC](https://lumaratechnologies.com).
