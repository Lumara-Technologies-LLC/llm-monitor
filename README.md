<div align="center">

<img src="site/apple-touch-icon.png" alt="LLMMonitor App Icon" width="76" height="76" />

# LLMMonitor

**Your Apple Silicon GPU, remote NVIDIA clusters, local LLMs, and cloud AI quotas. Right in the macOS menu bar.**

Zero Electron. Zero API keys. One `~2 MB` native Swift 6 app with macOS 26 Liquid Glass styling.

[Download v1.3.2 (.dmg)](https://github.com/Lumara-Technologies-LLC/llm-monitor/releases/download/v1.3.2/LLMMonitor-v1.3.2-macos-arm64.dmg) &middot; [Try Interactive Demo](https://llm-monitor.lumaratechnologies.com) &middot; [Configuration Guide](docs/CONFIGURATION.md) &middot; [Architecture](docs/ARCHITECTURE.md)

[![CI](https://github.com/Lumara-Technologies-LLC/llm-monitor/actions/workflows/ci.yml/badge.svg)](https://github.com/Lumara-Technologies-LLC/llm-monitor/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Lumara-Technologies-LLC/llm-monitor?color=0a84ff)](https://github.com/Lumara-Technologies-LLC/llm-monitor/releases/latest)
[![Platform](https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-111827?logo=apple&logoColor=white)](https://llm-monitor.lumaratechnologies.com)
[![Swift](https://img.shields.io/badge/Swift-6.0%20Zero%20Deps-f05138?logo=swift&logoColor=white)](Package.swift)
[![License: MIT](https://img.shields.io/badge/License-MIT-22c55e)](LICENSE)

<br />

<img src="site/og-image.png" alt="LLMMonitor macOS menu bar dashboard and floating HUD preview" width="840" />

</div>

---

## Why Developers Use LLMMonitor

If you run local models on Apple Silicon, host vLLM or Ollama on a GPU box, and bounce between Claude, Codex, Gemini, and DeepSeek all day, your telemetry is scattered across five terminal tabs, browser dashboards, and surprise rate-limit errors. **LLMMonitor unifies all of it into one quiet menu bar item and optional floating HUD:**

- **Never get blindsided by 5H or 7D rate limits:** Track live `5H` session, `24H` daily, and `7D` weekly quota windows side by side with burn-rate pace markers (`On pace` vs `Hot` early-cap warnings) and macOS notifications the moment a quota resets.
- **Pick the best model before hitting send:** **Best Route Now** (`RouteAdvisor`) ranks local Apple Silicon, remote GPU clusters, and cloud quota headroom in real time, and estimates how much cloud spend your local and fleet inference saves every 24 hours.
- **See real GPU power cost and thermals:** Monitor remote NVIDIA VRAM, utilization, temperatures, and wattage alongside live `$/hr`, `$/day`, and `$/mo` electricity cost at your local utility rate, with thermal alerts at `>= 82 C`.
- **Native speed, zero bloat, zero API keys:** Built in pure Swift 6 (`SwiftUI`, `AppKit`, `IOKit`) with zero SwiftPM dependencies, `.utility` efficiency-core polling, macOS Low Power Mode scaling, and a fail-closed security allowlist that never touches `.env` files, tokens, or credentials.

---

## Works With Your Entire AI Stack

### Cloud AI & Coding Harnesses (Read-Only, Zero API Keys)

![Claude](https://img.shields.io/badge/Claude%20%2F%20Anthropic-D97757?style=for-the-badge&logo=claude&logoColor=white)
![OpenAI and Codex](https://img.shields.io/badge/OpenAI%20%2F%20Codex%20%2F%20ChatGPT-10A37F?style=for-the-badge)
![Google Gemini](https://img.shields.io/badge/Google%20Gemini-4285F4?style=for-the-badge&logo=googlegemini&logoColor=white)
![DeepSeek](https://img.shields.io/badge/DeepSeek-4D6BFE?style=for-the-badge&logo=deepseek&logoColor=white)
![xAI Grok](https://img.shields.io/badge/xAI%20%2F%20Grok-111827?style=for-the-badge&logo=x&logoColor=white)
![Cursor](https://img.shields.io/badge/Cursor-18181B?style=for-the-badge&logo=cursor&logoColor=white)
![OpenCode](https://img.shields.io/badge/OpenCode-EA580C?style=for-the-badge&logo=gnubash&logoColor=white)
![Antigravity and OMP](https://img.shields.io/badge/Antigravity%20%26%20OMP-6366F1?style=for-the-badge)

### Remote GPU Clusters & LLM Servers

![NVIDIA DCGM](https://img.shields.io/badge/NVIDIA%20DCGM-76B900?style=for-the-badge&logo=nvidia&logoColor=white)
![Prometheus](https://img.shields.io/badge/Prometheus%20%2Fmetrics-E6522C?style=for-the-badge&logo=prometheus&logoColor=white)
![vLLM](https://img.shields.io/badge/vLLM-2563EB?style=for-the-badge)
![Ollama](https://img.shields.io/badge/Ollama-111827?style=for-the-badge&logo=ollama&logoColor=white)
![OpenAI Compatible and TabbyAPI](https://img.shields.io/badge/TabbyAPI%20%2F%20OpenAI%20API-059669?style=for-the-badge&logo=openapiinitiative&logoColor=white)
![LiteLLM and Gateways](https://img.shields.io/badge/LiteLLM%20%2F%20Gateways-7C3AED?style=for-the-badge)
![Tailscale and LAN](https://img.shields.io/badge/Tailscale%20%26%20LAN-242424?style=for-the-badge&logo=tailscale&logoColor=white)

### Local Apple Silicon & On-Device Runtimes

![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon%20M1--M4-111827?style=for-the-badge&logo=apple&logoColor=white)
![macOS Liquid Glass](https://img.shields.io/badge/macOS%2014%2B%20%2F%20Liquid%20Glass-0A84FF?style=for-the-badge&logo=macos&logoColor=white)
![Ollama Local](https://img.shields.io/badge/Ollama%20Local-111827?style=for-the-badge&logo=ollama&logoColor=white)
![LM Studio](https://img.shields.io/badge/LM%20Studio-4F46E5?style=for-the-badge&logo=lmstudio&logoColor=white)
![MTPLX and llama.cpp](https://img.shields.io/badge/MTPLX%20%2F%20llama.cpp-0284C7?style=for-the-badge&logo=gnubash&logoColor=white)

---

## How LLMMonitor Compares

| Capability | LLMMonitor | macOS Activity Monitor | Grafana / Web Dashboards | Electron AI Trackers |
| --- | --- | --- | --- | --- |
| App size & idle footprint | **~2 MB native Swift 6** (E-core polling) | Built-in | Requires browser tab + server | 150 to 400 MB + Chromium RAM |
| Apple Silicon GPU + local LLMs | **Yes** (`IOKit` + Ollama / LM Studio / apps) | GPU % only | Manual exporter setup | Usually no |
| Remote NVIDIA GPU clusters | **Yes** (DCGM, Prometheus, vLLM, Fleet API) | No | Yes | No |
| 5H / 24H / 7D cloud quota pace & reset alerts | **Yes** (read-only local logs) | No | No | Partial (often requires API keys) |
| Live GPU electricity cost (`$/hr`, `$/mo`) | **Yes** | No | Manual PromQL | No |
| Zero API keys & fail-closed allowlist | **Yes** | N/A | Depends on setup | Varies |

---

## Install in 30 Seconds

### Prebuilt Binary (Apple Silicon, macOS 14+)

1. Download **`LLMMonitor-v1.3.2-macos-arm64.dmg`** (or `.zip`) from [llm-monitor.lumaratechnologies.com](https://llm-monitor.lumaratechnologies.com) or the [latest GitHub Release](https://github.com/Lumara-Technologies-LLC/llm-monitor/releases/latest).
2. Drag **`LLMMonitor.app`** into `/Applications`.
3. Because release builds are ad-hoc signed rather than Apple Developer notarized, clear macOS quarantine once before opening:

```bash
xattr -cr /Applications/LLMMonitor.app
open /Applications/LLMMonitor.app
```

### Build from Source

Requirements: macOS 14+ (Apple Silicon), Xcode / Swift 6 toolchain. Zero third-party packages to fetch.

```bash
git clone https://github.com/Lumara-Technologies-LLC/llm-monitor.git
cd llm-monitor
swift test
bash scripts/build_app.sh
open build/LLMMonitor.app
```

### Quick Setup With Your AI Assistant

Paste this prompt into Claude Code, Codex, Cursor, OpenCode, or Antigravity to auto-detect your local runtimes, probe your remote GPU/LLM endpoints safely, and write `~/Library/Application Support/LLMMonitor/config.json` (also available as a one-click copy button in **Settings -> Remote Fleet**):

```text
Help me set up LLMMonitor on my Mac.

1. Read my existing config at ~/Library/Application Support/LLMMonitor/config.json (if present) and preserve any working settings.
2. Check which local LLM runtimes are running on localhost (Ollama on :11434, LM Studio on :1234, llama.cpp/OpenAI-compatible servers) and ask me for any remote GPU or LLM server URLs on my LAN or Tailscale (vLLM, TabbyAPI, Ollama, LiteLLM/gateway, NVIDIA DCGM/Prometheus /metrics, or a Fleet Dashboard).
3. Test each candidate endpoint with read-only HTTP GET requests (/v1/models, /api/tags, /metrics, /api/nodes, or /health) before adding it. Never read or store API keys, .env files, tokens, or auth.json.
4. Optionally ask for my local electricity rate in cents/kWh (default 16.84) for GPU power cost estimates.
5. Update ~/Library/Application Support/LLMMonitor/config.json using only valid LLMMonitor fields:
   - fleetDashboardURL (optional string)
   - customEndpoints: array of { "id": "<UUID>", "name": "<label>", "kind": "<kind>", "baseURL": "http(s)://...", "enabled": true }
   - Valid kind values: fleetDashboard, gateway, openAICompatible, ollama, vllm, prometheusGPU, hermesDashboard, healthJSON
   - electricityRateCentsPerKWh (number, 0 to 500)
   - showFloatingWidgetOnLaunch, floatingWidgetCompact, floatingWidgetClickThrough, enableQuotaAlerts, enableThermalAlerts (booleans)
6. Summarize what you connected and remind me to click Refresh (or relaunch LLMMonitor) so the new endpoints appear immediately.
```

---

## Key Features

### Menu Bar + Free-Drag Floating HUD
- **Disposable non-activating popover (`StatusPopoverPanel`):** Opens cleanly below the menu bar icon with Liquid Glass styling on macOS 26+, never steals active-app focus, and destroys its WindowServer window immediately on close.
- **Four focused tabs:** `Overview`, `Local`, `Fleet` (2-column per-GPU cards with VRAM, temp, power, and SM clocks), and `Cloud`, plus a resizable pop-out macOS window.
- **Free-drag Floating HUD (`FloatingPanelController`):** Grab anywhere on the HUD card to place it on any display without snapping back, toggle Compact 3-row mode (`316x126`), or enable optional Click-Through mode (hold Option `⌥` to move when locked).
- **Adaptive polling & Low Power Mode:** Automatically slows polling in `hudOnly` and `menuBarOnly` modes, scales intervals in macOS Low Power Mode, and pauses completely on sleep or screen lock.

### Security and Privacy by Default
- **Fail-closed network allowlist (`AllowlistPolicy`):** Only loopback hosts, six passive cloud reachability endpoints (without sending credentials), and servers you explicitly configure in Settings are ever contacted.
- **SSRF & metadata protection:** Blocks `169.254.0.0/16` (including decimal, hex, and octal encodings), `fe80::/10`, `metadata.google.internal`, `metadata.goog`, and IPv4-mapped IPv6 addresses on both initial requests and HTTP redirects.
- **Zero secret reads:** Canonicalizes symlinks via `realpath` and unconditionally blocks `.env*`, `auth.json`, `.credentials.json`, `.anthropic_oauth.json`, `api-key`, `*.key`, `*.pem`, and `vaults` path segments. See [SECURITY.md](SECURITY.md).

---

## Documentation

| Guide | What It Covers |
| --- | --- |
| [Architecture](docs/ARCHITECTURE.md) | System and AppKit window diagrams, Swift 6 actor concurrency, adaptive E-core polling modes, and security enforcement. |
| [Configuration & Endpoints](docs/CONFIGURATION.md) | Full `config.json` schema, all 8 remote endpoint kinds (`fleetDashboard`, `prometheusGPU`, `vllm`, `ollama`, `openAICompatible`, `gateway`, `hermesDashboard`, `healthJSON`), and allowlisted local telemetry paths. |
| [Changelog](CHANGELOG.md) | Release history from `v1.0.0` through `v1.3.2`. |
| [Security Policy](SECURITY.md) | Fail-closed allowlist model, SSRF/metadata protections, zero-secret file rules, and vulnerability reporting. |
| [Contributing](CONTRIBUTING.md) | Local dev setup, Swift 6 concurrency and mock-test rules, and PR guidelines. |
| [CLAUDE.md](CLAUDE.md) | Coding-agent safety rails, key-file map, and verified local commands. |

---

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
