# Security Policy

## Security Model

LLMMonitor is designed to run safely on developer workstations with strict fail-closed network and filesystem boundaries enforced in `Sources/LLMMonitorCore/Infrastructure/AllowlistPolicy.swift`:

- **Outbound network allowlist**: Only loopback addresses (`127.0.0.1`, `localhost`, `::1`), six passive cloud reachability hosts (without sending credentials), and endpoints explicitly configured by the user in `config.json` may be contacted.
- **SSRF and metadata protection**: Blocks `169.254.0.0/16` (including decimal, hex, and octal IPv4 encodings), `fe80::/10`, `metadata.google.internal`, `metadata.goog`, and IPv4-mapped/IPv4-compatible IPv6 encodings on both initial requests and HTTP redirects.
- **Read-only local telemetry**: Only allowlisted local AI tool log/database roots are read after `realpath` symlink resolution. Secret files (`.env`, `.env.*`, `auth.json`, `.credentials.json`, `.anthropic_oauth.json`, `api-key`, `*.key`, `*.pem`) and `vaults` path segments are unconditionally blocked.
- **No telemetry or analytics**: LLMMonitor never phones home and never sends user metrics, prompts, or credentials to any third party.

## Supported Versions

Security fixes are applied to the latest `1.x` release on `main`.

## Reporting a Vulnerability

Please do not open a public GitHub issue for security vulnerabilities.

Instead, report vulnerabilities privately through [GitHub Security Advisories](https://github.com/Lumara-Technologies-LLC/llm-monitor/security/advisories/new) on `Lumara-Technologies-LLC/llm-monitor`. Include:
- Affected version or commit hash
- Reproduction steps or proof of concept
- Expected impact (for example, allowlist bypass, redirect bypass, or local file read outside telemetry roots)

We will acknowledge receipt and coordinate a fix and release advisory before public disclosure.
