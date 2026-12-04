# Configuration and Endpoint Reference

LLMMonitor stores all user preferences in a single JSON file:

```text
~/Library/Application Support/LLMMonitor/config.json
```

You can edit settings in the macOS **Settings...** window (accessible from the popover gear button or right-clicking the menu bar item) or directly in `config.json`. All numeric fields are automatically clamped to safe bounds on load and save.

## `config.json` Schema

| Field | Type | Default | Range / Notes |
| --- | --- | --- | --- |
| `pollIntervalSeconds` | `Double` | `10.0` | Clamped to `5.0` through `300.0`. Scaled automatically in `hudOnly`, `menuBarOnly`, and Low Power Mode. |
| `requestTimeoutSeconds` | `Double` | `3.0` | Clamped to `1.0` through `15.0`. Remote fleet overview/nodes endpoints apply bounded multipliers (`4x` to `20s` max). |
| `enableLocalGPU` | `Bool` | `true` | Collect Apple Silicon `IOAccelerator` GPU utilization, unified memory pressure, and thermal state. |
| `enableLocalRuntimes` | `Bool` | `true` | Poll local Ollama, LM Studio, MTPLX, loopback OpenAI endpoints, and detect open AI apps. |
| `enableRemoteFleet` | `Bool` | `true` | Poll `fleetDashboardURL` and enabled entries in `customEndpoints`. |
| `enableCloudUsage` | `Bool` | `true` | Read local read-only AI CLI usage databases/logs and quota snapshots. |
| `enableCloudReachabilityProbe` | `Bool` | `true` | Passive reachability and latency probes to major cloud API hosts (no API keys sent). |
| `showFloatingWidgetOnLaunch` | `Bool` | `true` | Show the Floating HUD overlay when LLMMonitor starts. |
| `floatingWidgetCompact` | `Bool` | `false` | `false` = expanded HUD (`390x356`), `true` = compact 3-row HUD (`316x126`). |
| `floatingWidgetClickThrough` | `Bool` | `false` | When `true`, mouse clicks pass straight through the HUD; hold Option (`⌥`) to temporarily drag or click controls. |
| `fleetDashboardURL` | `String` | `""` | Optional base URL of a multi-host Fleet Dashboard API. |
| `customEndpoints` | `[CustomRemoteEndpoint]` | `[]` | Array of direct remote LLM servers, gateways, and GPU exporters. |
| `enableQuotaAlerts` | `Bool` | `true` | macOS notifications for quota resets, 80% warnings, and 100% exhaustion. |
| `enableThermalAlerts` | `Bool` | `true` | macOS notifications for remote GPU temp `>= 82 C` or Mac critical thermal pressure. |
| `electricityRateCentsPerKWh` | `Double` | `16.84` | Clamped to `0.0` through `500.0` (`0` hides power cost estimates). |

### Complete Example `config.json`

```json
{
  "pollIntervalSeconds": 10,
  "requestTimeoutSeconds": 3,
  "enableLocalGPU": true,
  "enableLocalRuntimes": true,
  "enableRemoteFleet": true,
  "enableCloudUsage": true,
  "enableCloudReachabilityProbe": true,
  "showFloatingWidgetOnLaunch": true,
  "floatingWidgetCompact": false,
  "floatingWidgetClickThrough": false,
  "fleetDashboardURL": "http://192.168.1.10:8765",
  "customEndpoints": [
    {
      "id": "11111111-1111-1111-1111-111111111101",
      "name": "vLLM Node",
      "kind": "vllm",
      "baseURL": "http://192.168.1.20:8000",
      "enabled": true
    },
    {
      "id": "11111111-1111-1111-1111-111111111102",
      "name": "GPU Rack DCGM",
      "kind": "prometheusGPU",
      "baseURL": "http://192.168.1.20:9400/metrics",
      "enabled": true
    }
  ],
  "enableQuotaAlerts": true,
  "enableThermalAlerts": true,
  "electricityRateCentsPerKWh": 16.84
}
```

## Supported Remote Endpoint Kinds (`customEndpoints[].kind`)

Use **Test** in Settings -> Remote Fleet to validate reachability and payload detection via `EndpointProbeService` before saving.

| `kind` | Typical Server | Probe Paths | Telemetry Extracted |
| --- | --- | --- | --- |
| `fleetDashboard` | Aggregated multi-host Fleet Dashboard | `/api/nodes`, `/api/overview`, `/api/usage`, `/api/routing` | Multi-host GPUs, VRAM, temperature, power draw/cap, active models, gateway lanes, 24h/7d request and token totals. |
| `prometheusGPU` | NVIDIA DCGM Exporter, `nvidia_smi_exporter` | `/metrics` (or exact URL if path contains `metrics`) | Per-GPU utilization, VRAM used/total, temperature, power draw/cap, SM clock from `DCGM_FI_DEV_*`, `nvidia_smi_*`, or `nvidia_gpu_*` metrics. |
| `vllm` | vLLM OpenAI server | `/v1/models`, `/metrics`, `/health` | Loaded model IDs plus running requests, waiting queue depth, and KV-cache usage percentage from Prometheus `/metrics`. |
| `ollama` | Remote Ollama server | `/api/tags`, `/api/ps` | Available and currently loaded models, VRAM footprint, and context length. |
| `openAICompatible` | TabbyAPI, llama.cpp, LM Studio, generic OpenAI API | `/v1/models`, `/v1/model`, `/health` | Loaded model IDs (automatically falls back to TabbyAPI's single-model `/v1/model` endpoint on HTTP 404). |
| `gateway` | LiteLLM / custom LLM routing gateway | `/v1/models`, `/engine`, `/health` | Available routed models, gateway health, and engine status. |
| `hermesDashboard` | Agent gateway / dashboard | `/api/health`, `/health`, `/` | Service reachability, latency, and status summary. |
| `healthJSON` | Any HTTP health endpoint | `/health`, `/` (or exact path if supplied) | HTTP reachability, latency, and top-level JSON status string. |

## Expected Endpoint Formats

### Prometheus / DCGM GPU Exporter (`prometheusGPU`)

Expose standard Prometheus text metrics at `/metrics`. Recognized metric families include:
- `DCGM_FI_DEV_GPU_UTIL`, `DCGM_FI_DEV_FB_USED`, `DCGM_FI_DEV_FB_FREE`, `DCGM_FI_DEV_GPU_TEMP`, `DCGM_FI_DEV_POWER_USAGE`, `DCGM_FI_DEV_SM_CLOCK`
- `nvidia_smi_*` and `nvidia_gpu_*` equivalents labeled with `gpu`, `minor_number`, `uuid`, or `index`

### Fleet Dashboard API (`fleetDashboard`)

All four endpoints are optional and degrade gracefully if one times out:
- `GET /api/nodes`: `{ "nodes": [ { "host": "gpu-1", "gpus": [ { "index": 0, "name": "RTX 4090", "vram_used_mib": 12288, "vram_total_mib": 24576, "utilization_pct": 45, "temp_c": 61, "power_draw_w": 210, "power_cap_w": 450 } ] } ] }`
- `GET /api/overview`: Fleet mode, aggregate GPU summary, active serving models, and 24h/7d request/token counters.
- `GET /api/usage`: Per-model 24h usage rows and sidecar service counts.
- `GET /api/routing`: Active gateway lanes with `name`, `active`, `active_limit`, `queued`, `queue_limit`, and `healthy`.

## Local Read-Only Telemetry Roots

When `enableCloudUsage` or `enableLocalRuntimes` is enabled, LLMMonitor only reads from these allowlisted local paths (all secret files are unconditionally blocked):

- `~/.claude/projects` (Claude Code session JSONL logs)
- `~/.codex/sessions` (Codex CLI session and rate-limit snapshots)
- `~/.omp/agent` (OMP SQLite usage database and quota caches)
- `~/.local/share/opencode/opencode.db` (OpenCode SQLite usage database)
- `~/.hermes/state.db` (Hermes SQLite state database)
- `~/.local/state/ds-worker` (DeepSeek worker usage logs)
- `~/.mtplx/logs`, `~/.mtplx/models` (MTPLX local runtime logs)
- `~/.config/fleet-models/models.json`, `~/.config/opencode/opencode.json` (read-only endpoint discovery; filtered through `AllowlistPolicy`)

## URL Validation Guardrails

All custom URLs must satisfy `AllowlistPolicy.validateCustomEndpointURL`:
- Scheme must be `http` or `https`.
- Host must be present and non-empty; port (if specified) must be `1` to `65535`.
- Embedded credentials (`http://user:pass@host`) are rejected.
- Cloud metadata and link-local addresses (`169.254.0.0/16`, `fe80::/10`, `metadata.google.internal`, `metadata.goog`, and encoded equivalents) are blocked on both initial requests and redirects.
