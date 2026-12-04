# Contributing to LLMMonitor

Contributions are welcome. LLMMonitor is intentionally lightweight, native Swift 6, and zero-dependency.

## Development Setup

Requirements:
- macOS 14+ on Apple Silicon (macOS 26+ recommended to preview Liquid Glass surfaces)
- Xcode / Swift 6 toolchain

Clone, test, and run locally:

```bash
git clone https://github.com/Lumara-Technologies-LLC/llm-monitor.git
cd llm-monitor
swift test
bash scripts/build_app.sh
open build/LLMMonitor.app
```

## Architecture and Design Principles

Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) and [CLAUDE.md](CLAUDE.md) before making structural changes:

1. **Zero external SwiftPM dependencies**: Keep `Package.swift` dependency-free using Apple system frameworks (`SwiftUI`, `AppKit`, `IOKit`, `SQLite3`, `UserNotifications`).
2. **Swift 6 strict concurrency**: All models and collectors in `LLMMonitorCore` must remain `Sendable` and isolated cleanly with actors or `@MainActor`.
3. **Fail-closed security (`AllowlistPolicy`)**: Never bypass host allowlists, metadata IP/CIDR/redirect checks, or secret-file exclusions. Every new collector or network transport must pass through `AllowlistPolicy` and include unit tests in `Tests/LLMMonitorTests/`.
4. **Deterministic unit tests**: Inject `HTTPTransport` and `FileSystemReading` mocks from `Tests/LLMMonitorTests/Mocks/MockTransports.swift`. Tests must never require live LAN/cloud servers or real user home files.
5. **Public repo hygiene**: Never commit personal hostnames, private IP addresses (use RFC 5737 `192.0.2.x` or RFC 1918 `192.168.1.x` examples), local usernames, or credentials.

## Branching and Pull Requests

- Create a branch prefixed with `feature/`, `fix/`, or `hotfix/`.
- Use conventional commit messages (`feat:`, `fix:`, `docs:`, `perf:`, `refactor:`, `test:`, `chore:`).
- Run `swift test` and verify `bash scripts/build_app.sh` succeeds before opening a pull request.
- Fill out the PR template (`## ELI5`, `## Before & After`, testing notes, and screenshots for visual UI changes).
