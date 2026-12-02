import Foundation
import SQLite3
import XCTest
@testable import LLMMonitorCore

final class CloudUsageCollectorTests: XCTestCase {
    private let fixedNow = Date(timeIntervalSince1970: 1_796_200_000)

    func testRealSQLiteEndToEndOMPAndHermesAndOpenCodePrimary() async throws {
        let rawTempDir = try TestTempDirectory.make(prefix: "LLMMonitorSQLite")
        let tempDir = rawTempDir.resolvingSymlinksInPath()
        defer { TestTempDirectory.remove(tempDir) }

        let home = tempDir.path

        // 1. Real ~/.omp/agent/agent.db
        let ompDBPath = tempDir.appendingPathComponent(".omp/agent/agent.db").path
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000.0)
        let resetsSec = Int64(fixedNow.timeIntervalSince1970 + 7200)
        try createSQLiteDatabase(atPath: ompDBPath, statements: [
            """
            CREATE TABLE usage_history (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                provider TEXT,
                limit_id TEXT,
                label TEXT,
                window_label TEXT,
                used_fraction REAL,
                status TEXT,
                resets_at REAL,
                recorded_at REAL
            );
            """,
            // Older row that should be superseded by newer recorded_at
            """
            INSERT INTO usage_history (provider, limit_id, label, window_label, used_fraction, status, resets_at, recorded_at)
            VALUES ('xai-oauth', 'grok-weekly', 'SuperGrok Weekly', '7 days', 0.10, 'ok', \(resetsSec), \(nowMs - 60_000));
            """,
            // Latest row for xai-oauth
            """
            INSERT INTO usage_history (provider, limit_id, label, window_label, used_fraction, status, resets_at, recorded_at)
            VALUES ('xai-oauth', 'grok-weekly', 'SuperGrok Weekly', '7 days', 0.85, 'warning', \(resetsSec), \(nowMs));
            """,
            // Negative sentinel -1.0 -> nil usedFraction
            """
            INSERT INTO usage_history (provider, limit_id, label, window_label, used_fraction, status, resets_at, recorded_at)
            VALUES ('deepseek', 'balance', 'Balance (USD)', 'Balance', -1.0, 'ok', NULL, \(nowMs));
            """,
            // NULL used_fraction -> nil usedFraction
            """
            INSERT INTO usage_history (provider, limit_id, label, window_label, used_fraction, status, resets_at, recorded_at)
            VALUES ('cursor', 'cursor-models', 'Cursor Models', 'Monthly', NULL, 'exhausted', \(resetsSec * 1000), \(nowMs));
            """,
            """
            CREATE TABLE model_perf (
                model_key TEXT PRIMARY KEY,
                samples INTEGER,
                output_tokens INTEGER,
                gen_ms REAL,
                ttft_samples INTEGER,
                ttft_ms REAL,
                updated_at REAL
            );
            """,
            """
            INSERT INTO model_perf (model_key, samples, output_tokens, gen_ms, ttft_samples, ttft_ms, updated_at)
            VALUES ('anthropic/claude-sonnet-4-5', 10, 5000, 100000.0, 5, 2500.0, \(nowMs));
            """,
            """
            INSERT INTO model_perf (model_key, samples, output_tokens, gen_ms, ttft_samples, ttft_ms, updated_at)
            VALUES ('local-gateway/Qwen3.8-Flash-Next', 4, 2000, 10000.0, 4, 400.0, \(nowMs));
            """
        ])

        // 2. Real ~/.hermes/state.db
        let hermesDBPath = tempDir.appendingPathComponent(".hermes/state.db").path
        let hermesRecentSec = Int64(fixedNow.timeIntervalSince1970) - 1800
        let hermesWeekSec = Int64(fixedNow.timeIntervalSince1970) - (3 * 86_400)
        try createSQLiteDatabase(atPath: hermesDBPath, statements: [
            """
            CREATE TABLE session_model_usage (
                model TEXT,
                billing_provider TEXT,
                api_call_count INTEGER,
                input_tokens INTEGER,
                output_tokens INTEGER,
                cache_read_tokens INTEGER,
                cache_write_tokens INTEGER,
                reasoning_tokens INTEGER,
                estimated_cost_usd REAL,
                actual_cost_usd REAL,
                last_seen REAL
            );
            """,
            // Cloud row within 24h
            """
            INSERT INTO session_model_usage VALUES (
                'claude-sonnet-4-5', 'anthropic', 3, 1000, 400, 200, 50, 100, 0.25, 0.30, \(hermesRecentSec)
            );
            """,
            // Cloud row 3d ago (counted in 7d, NOT 24h)
            """
            INSERT INTO session_model_usage VALUES (
                'claude-sonnet-4-5', 'anthropic', 2, 800, 200, 0, 0, 0, 0.15, 0.0, \(hermesWeekSec)
            );
            """,
            // Self-hosted row within 24h -> must have isCloud == false and be excluded from Cloud KPI totals
            """
            INSERT INTO session_model_usage VALUES (
                'Qwen3.8-Flash-Next', 'local-gateway', 50, 90000, 10000, 0, 0, 0, 9.99, 9.99, \(hermesRecentSec)
            );
            """
        ])

        // 3. Real ~/.local/share/opencode/opencode.db (primary session_message)
        let opencodeDBPath = tempDir.appendingPathComponent(".local/share/opencode/opencode.db").path
        let msgJSON = #"{"model":{"id":"deepseek-chat","providerID":"deepseek"},"tokens":{"input":500,"output":250,"reasoning":50,"cache":{"read":100,"write":25}},"cost":0.02}"#
        let localMsgJSON = #"{"model":{"id":"local-qwen","providerID":"mtplx"},"tokens":{"input":10000,"output":2000},"cost":1.50}"#
        try createSQLiteDatabase(atPath: opencodeDBPath, statements: [
            """
            CREATE TABLE session_message (
                id INTEGER PRIMARY KEY,
                type TEXT,
                time_updated INTEGER,
                data TEXT
            );
            """,
            "INSERT INTO session_message VALUES (1, 'assistant', \(nowMs - 3_600_000), '\(msgJSON)');",
            "INSERT INTO session_message VALUES (2, 'assistant', \(nowMs - 3_600_000), '\(localMsgJSON)');",
            "INSERT INTO session_message VALUES (3, 'user', \(nowMs - 3_600_000), '\(msgJSON)');"
        ])

        let transport = MockHTTPTransport()
        var config = AppConfig.default
        config.enableCloudReachabilityProbe = false

        let collector = CloudUsageCollector(
            transport: transport,
            sqlite: SQLiteReader(),
            fileSystem: LocalFileSystemReader(allowedRoots: [home]),
            homeDirectory: home
        )
        let (telemetry, sources) = await collector.collect(config: config, now: fixedNow)

        XCTAssertEqual(sources.first { $0.id == "cloud-omp-db" }?.health, .online)
        XCTAssertEqual(sources.first { $0.id == "cloud-hermes-db" }?.health, .online)
        XCTAssertEqual(sources.first { $0.id == "cloud-opencode-db" }?.health, .online)

        // Check OMP quotas (unified under canonical provider IDs)
        let xaiProvider = try XCTUnwrap(telemetry.providers.first { $0.id == "xai" })
        XCTAssertEqual(xaiProvider.displayName, "xAI & Grok")
        XCTAssertEqual(xaiProvider.quotas.count, 1)
        XCTAssertEqual(xaiProvider.quotas[0].provider, "xai")
        XCTAssertEqual(xaiProvider.quotas[0].usedFraction ?? -1, 0.85, accuracy: 0.001)
        XCTAssertEqual(xaiProvider.quotas[0].status, .warning)
        XCTAssertEqual(xaiProvider.quotas[0].resetsAt, Date(timeIntervalSince1970: Double(resetsSec)))

        let deepseekProvider = try XCTUnwrap(telemetry.providers.first { $0.id == "deepseek" })
        XCTAssertNil(deepseekProvider.quotas.first?.usedFraction)

        let cursorProvider = try XCTUnwrap(telemetry.providers.first { $0.id == "cursor" })
        XCTAssertNil(cursorProvider.quotas.first?.usedFraction)
        XCTAssertEqual(cursorProvider.quotas.first?.status, .exhausted)
        XCTAssertEqual(cursorProvider.quotas.first?.resetsAt, Date(timeIntervalSince1970: Double(resetsSec)))

        // Check OMP model_perf ttft_samples denominator and gen_ms TPS
        let ompSonnet = try XCTUnwrap(telemetry.modelBreakdown.first { $0.id == "omp:anthropic:claude-sonnet-4-5" })
        XCTAssertEqual(ompSonnet.avgTokensPerSec ?? 0, 50.0, accuracy: 0.001)
        XCTAssertEqual(ompSonnet.avgTTFTMs ?? 0, 500.0, accuracy: 0.001)
        XCTAssertTrue(ompSonnet.isCloud)

        let ompLocalGateway = try XCTUnwrap(telemetry.modelBreakdown.first { $0.id == "omp:local-gateway:Qwen3.8-Flash-Next" })
        XCTAssertFalse(ompLocalGateway.isCloud)

        // Check Scope 2 vs Scope 3 no-double-counting
        // Hermes cloud row: 3 reqs 24h, input=1050, output=500, cost24h=0.30, cost7d=0.45
        // OpenCode cloud row: 1 req 24h, input=525, output=300, cost24h=0.02, cost7d=0.02
        // Self-hosted (local-gateway / mtplx) rows MUST be excluded from KPI totals
        XCTAssertEqual(telemetry.totalRequests24h, 4)
        XCTAssertEqual(telemetry.totalInputTokens24h, 1575)
        XCTAssertEqual(telemetry.totalOutputTokens24h, 800)
        XCTAssertEqual(telemetry.totalEstimatedCostUSD24h, 0.32, accuracy: 0.0001)
        XCTAssertEqual(telemetry.totalEstimatedCostUSD7d, 0.47, accuracy: 0.0001)
        XCTAssertFalse(telemetry.providers.contains { $0.id == "local-gateway" || $0.id == "mtplx" })
    }

    func testRealSQLiteOpenCodeLegacySessionFallback() async throws {
        let rawTempDir = try TestTempDirectory.make(prefix: "LLMMonitorOpenCodeLegacy")
        let tempDir = rawTempDir.resolvingSymlinksInPath()
        defer { TestTempDirectory.remove(tempDir) }

        let home = tempDir.path
        let opencodeDBPath = tempDir.appendingPathComponent(".local/share/opencode/opencode.db").path
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000.0)

        // Only legacy `session` table exists (no `session_message` table) -> triggers fallback
        try createSQLiteDatabase(atPath: opencodeDBPath, statements: [
            """
            CREATE TABLE session (
                model TEXT,
                cost REAL,
                tokens_input INTEGER,
                tokens_output INTEGER,
                tokens_reasoning INTEGER,
                tokens_cache_read INTEGER,
                tokens_cache_write INTEGER,
                time_updated INTEGER
            );
            """,
            """
            INSERT INTO session VALUES (
                '{"providerID":"openai","modelID":"gpt-5.2"}', 0.12, 400, 150, 25, 80, 20, \(nowMs - 1000)
            );
            """
        ])

        var config = AppConfig.default
        config.enableCloudReachabilityProbe = false

        let collector = CloudUsageCollector(
            transport: MockHTTPTransport(),
            sqlite: SQLiteReader(),
            fileSystem: LocalFileSystemReader(allowedRoots: [home]),
            homeDirectory: home
        )

        let (telemetry, sources) = await collector.collect(config: config, now: fixedNow)
        XCTAssertEqual(sources.first { $0.id == "cloud-opencode-db" }?.health, .online)
        XCTAssertEqual(telemetry.totalRequests24h, 1)
        XCTAssertEqual(telemetry.totalInputTokens24h, 420)
        XCTAssertEqual(telemetry.totalOutputTokens24h, 175)
        XCTAssertEqual(telemetry.totalEstimatedCostUSD24h, 0.12, accuracy: 0.0001)
    }

    func testClaudeBridgeUsageAndLedgerAndOmittedAccountEmail() async throws {
        let home = "/mock-home"
        let fs = MockFileSystemReading()

        let resetsEpochSec = Int(fixedNow.timeIntervalSince1970) + 3600
        let seenEpochMs = Int64(fixedNow.timeIntervalSince1970 * 1000.0)
        fs.addTextFile(
            atPath: "\(home)/.omp/agent/claude-bridge/usage.json",
            content: """
            {
              "account": {
                "email": "private-user@example.com",
                "orgId": "secret-org"
              },
              "windows": {
                "five_hour": { "utilization": 0.45, "resetsAt": \(resetsEpochSec), "seenAt": \(seenEpochMs) },
                "seven_day": { "utilization": 0.85, "resetsAt": \(resetsEpochSec + 86400), "seenAt": \(seenEpochMs) },
                "seven_day_overage_included": { "utilization": 1.0, "resetsAt": \(resetsEpochSec + 86400), "seenAt": \(seenEpochMs) }
              }
            }
            """,
            mtime: fixedNow
        )

        let recentMs = Int64(fixedNow.timeIntervalSince1970 * 1000.0) - 600_000
        let old3dMs = Int64(fixedNow.timeIntervalSince1970 * 1000.0) - (3 * 86_400_000)
        let stale10dMs = Int64(fixedNow.timeIntervalSince1970 * 1000.0) - (10 * 86_400_000)
        fs.addTextFile(
            atPath: "\(home)/.omp/agent/claude-bridge/usage-ledger.jsonl",
            content: """
            {"ts": \(recentMs), "kind": "turn", "model": "claude-opus-4-5", "input": 100, "cacheWrite": 50, "cacheRead": 200, "output": 80}
            {"ts": \(old3dMs), "kind": "turn", "model": "claude-opus-4-5", "input": 999, "cacheWrite": 0, "cacheRead": 0, "output": 999}
            {"ts": \(stale10dMs), "kind": "turn", "model": "claude-opus-4-5", "input": 999, "cacheWrite": 0, "cacheRead": 0, "output": 999}
            """,
            mtime: fixedNow
        )

        var config = AppConfig.default
        config.enableCloudReachabilityProbe = false

        let collector = CloudUsageCollector(
            transport: MockHTTPTransport(),
            sqlite: MockSQLiteQuerying(),
            fileSystem: fs,
            homeDirectory: home
        )
        let (telemetry, sources) = await collector.collect(config: config, now: fixedNow)

        XCTAssertEqual(sources.first { $0.id == "cloud-bridge" }?.health, .online)

        let anthropicProvider = try XCTUnwrap(telemetry.providers.first { $0.id == "anthropic" })
        XCTAssertEqual(anthropicProvider.displayName, "Claude (Anthropic)")
        XCTAssertEqual(anthropicProvider.quotas.count, 3)
        XCTAssertTrue(anthropicProvider.quotas.allSatisfy { $0.provider == "anthropic" })
        // Exhausted 7d_overage makes provider health .degraded
        XCTAssertEqual(anthropicProvider.health, .degraded)
        // Ledger usage is unified onto the same Anthropic provider card
        XCTAssertEqual(anthropicProvider.requests24h, 1)
        XCTAssertEqual(anthropicProvider.tokens24h, 230)

        let fiveHour = try XCTUnwrap(anthropicProvider.quotas.first { $0.limitId == "5h" })
        XCTAssertEqual(fiveHour.status, .ok)
        XCTAssertEqual(fiveHour.resetsAt, Date(timeIntervalSince1970: Double(resetsEpochSec)))
        XCTAssertEqual(fiveHour.recordedAt, fixedNow)

        let encodedSnapshot = try JSONEncoder().encode(telemetry)
        let encodedText = String(decoding: encodedSnapshot, as: UTF8.self)
        XCTAssertFalse(encodedText.contains("private-user@example.com"))
        XCTAssertFalse(encodedText.contains("secret-org"))

        let opusRow = try XCTUnwrap(telemetry.modelBreakdown.first { $0.id == "claude-bridge:anthropic:claude-opus-4-5" })
        XCTAssertEqual(opusRow.requests24h, 1)
        XCTAssertEqual(opusRow.requests7d, 2)
        XCTAssertEqual(opusRow.inputTokens24h, 150)
        XCTAssertEqual(opusRow.outputTokens24h, 80)
        XCTAssertEqual(opusRow.cacheReadTokens24h, 200)
    }

    func testClaudeSessionParserFractionalISO8601FilteringDedupeAndWarmCacheHit() async throws {
        let home = "/mock-home"
        let fs = MockFileSystemReading()
        let sessionPath = "\(home)/.claude/projects/demo-proj/session-1.jsonl"
        let subagentPath = "\(home)/.claude/projects/demo-proj/session-1/subagents/agent-a1.jsonl"

        // Reference time: 2026-12-01T22:00:00Z
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let now = try XCTUnwrap(formatter.date(from: "2026-12-01T22:00:00.000Z"))

        let sessionContent = """
        {"timestamp":"2026-12-01T21:47:01.784Z","requestId":"req-1","message":{"id":"msg-1","model":"claude-sonnet-4-5","usage":{"input_tokens":100,"output_tokens":20,"cache_creation_input_tokens":10,"cache_read_input_tokens":50}}}
        {"timestamp":"2026-12-01T21:47:02.100Z","requestId":"req-1","message":{"id":"msg-1","model":"claude-sonnet-4-5","usage":{"input_tokens":100,"output_tokens":75,"cache_creation_input_tokens":10,"cache_read_input_tokens":50}}}
        {"timestamp":"2026-12-01T21:48:00.000Z","requestId":"req-synth","message":{"model":"<synthetic>","usage":{"input_tokens":999,"output_tokens":999}}}
        {"timestamp":"2026-12-01T21:49:00.000Z","requestId":"req-err","isApiErrorMessage":true,"message":{"model":"claude-sonnet-4-5","usage":{"input_tokens":999,"output_tokens":999}}}
        {"timestamp":"2026-12-01T21:50:00Z","requestId":"req-2","message":{"model":"claude-haiku-4-5","usage":{"input_tokens":40,"output_tokens":15}}}
        """
        let subagentContent = """
        {"timestamp":"2026-12-01T21:51:00.500Z","requestId":"req-sub","message":{"model":"claude-sonnet-4-5","usage":{"input_tokens":200,"output_tokens":60}}}
        """

        fs.addTextFile(atPath: sessionPath, content: sessionContent, mtime: now)
        fs.addTextFile(atPath: subagentPath, content: subagentContent, mtime: now)

        let parser = ClaudeSessionParser(fileSystem: fs, homeDirectory: home)
        let firstRun = await parser.parseUsage(now: now)

        XCTAssertEqual(fs.readCount(atPath: sessionPath), 1)
        XCTAssertEqual(fs.readCount(atPath: subagentPath), 1)

        let sonnet = try XCTUnwrap(firstRun.first { $0.model == "claude-sonnet-4-5" })
        // req-1 (latest output=75, input=100+10, cacheRead=50) + req-sub (input=200, output=60)
        XCTAssertEqual(sonnet.requests24h, 2)
        XCTAssertEqual(sonnet.inputTokens24h, 310)
        XCTAssertEqual(sonnet.outputTokens24h, 135)
        XCTAssertEqual(sonnet.cacheReadTokens24h, 50)

        let haiku = try XCTUnwrap(firstRun.first { $0.model == "claude-haiku-4-5" })
        XCTAssertEqual(haiku.requests24h, 1)
        XCTAssertEqual(haiku.inputTokens24h, 40)
        XCTAssertEqual(haiku.outputTokens24h, 15)

        // Second call with unchanged mtime & size -> warm cache hit, zero new file reads!
        let secondRun = await parser.parseUsage(now: now)
        XCTAssertEqual(secondRun, firstRun)
        XCTAssertEqual(fs.readCount(atPath: sessionPath), 1)
        XCTAssertEqual(fs.readCount(atPath: subagentPath), 1)
    }

    func testClaudeSessionParserSkipsNonUsageLinesAndMatchesSpacedUsageKey() async throws {
        let home = "/mock-home"
        let fs = MockFileSystemReading()
        let sessionPath = "\(home)/.claude/projects/demo-proj/mixed-lines.jsonl"

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let now = try XCTUnwrap(formatter.date(from: "2026-12-01T22:00:00.000Z"))

        let largePayload = String(repeating: "x", count: 4096)
        let sessionContent = """
        {"type":"user","timestamp":"2026-12-01T21:40:00.000Z","message":{"role":"user","content":"\(largePayload)"}}
        {"type":"tool_result","timestamp":"2026-12-01T21:41:00.000Z","content":"\(largePayload)"}
        {"timestamp":"2026-12-01T21:42:00.000Z","requestId":"req-spaced","message":{"id":"m1","model":"claude-sonnet-4-5","usage" : {"input_tokens":120,"output_tokens":30}}}
        {"type":"progress","timestamp":"2026-12-01T21:43:00.000Z","data":{"status":"running"}}
        {"timestamp":"2026-12-01T21:44:00.000Z","requestId":"req-compact","message":{"id":"m2","model":"claude-sonnet-4-5","usage":{"input_tokens":80,"output_tokens":20}}}
        """
        fs.addTextFile(atPath: sessionPath, content: sessionContent, mtime: now)

        let parser = ClaudeSessionParser(fileSystem: fs, homeDirectory: home)
        let result = await parser.parseUsage(now: now)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].model, "claude-sonnet-4-5")
        XCTAssertEqual(result[0].requests24h, 2)
        XCTAssertEqual(result[0].inputTokens24h, 200)
        XCTAssertEqual(result[0].outputTokens24h, 50)
    }

    func testDSWorkersAndPassiveReachabilityAndFaultTolerance() async throws {
        let home = "/mock-home"
        let fs = MockFileSystemReading()
        let transport = MockHTTPTransport()
        let sqlite = MockSQLiteQuerying()

        // DS worker state files
        fs.addTextFile(
            atPath: "\(home)/.local/state/ds-worker/run-1.json",
            content: """
            {
              "name": "worker-1",
              "seconds": 12.5,
              "exit_code": 0,
              "result": {
                "total_cost_usd": 0.04,
                "modelUsage": {
                  "deepseek-flash": {
                    "inputTokens": 2000,
                    "outputTokens": 500,
                    "cacheReadInputTokens": 300,
                    "cacheCreationInputTokens": 100,
                    "costUSD": 0.04,
                    "canonicalModel": "deepseek-chat",
                    "provider": "firstParty"
                  }
                }
              }
            }
            """,
            mtime: fixedNow
        )

        // Corrupt usage.json -> degraded cloud-bridge without crashing
        fs.addTextFile(atPath: "\(home)/.omp/agent/claude-bridge/usage.json", content: "{corrupt", mtime: fixedNow)

        // Locked/failing OMP sqlite DB -> degraded without crashing
        fs.addTextFile(atPath: "\(home)/.omp/agent/agent.db", content: "sqlite", mtime: fixedNow)
        sqlite.setError(
            pathSubstring: "agent.db",
            sqlSubstring: "usage_history",
            error: .openFailed(path: "\(home)/.omp/agent/agent.db", code: 5, message: "database is locked")
        )
        sqlite.setError(
            pathSubstring: "agent.db",
            sqlSubstring: "model_perf",
            error: .openFailed(path: "\(home)/.omp/agent/agent.db", code: 5, message: "database is locked")
        )

        // Passive cloud reachability: 200 & 401 -> .online, timeout -> .offline
        transport.setHeadStatus("https://api.anthropic.com", statusCode: 401, latencyMs: 12.0)
        transport.setHeadStatus("https://api.openai.com", statusCode: 200, latencyMs: 15.0)
        transport.setHeadTimeout("https://api.deepseek.com")
        transport.setTimeout("https://api.deepseek.com")
        transport.setHeadStatus("https://api.x.ai", statusCode: 403, latencyMs: 20.0)
        transport.setHeadStatus("https://generativelanguage.googleapis.com", statusCode: 404, latencyMs: 18.0)
        transport.setHeadStatus("https://opencode.ai", statusCode: 200, latencyMs: 22.0)

        let collector = CloudUsageCollector(
            transport: transport,
            sqlite: sqlite,
            fileSystem: fs,
            homeDirectory: home
        )
        let (telemetry, sources) = await collector.collect(config: .default, now: fixedNow)

        XCTAssertEqual(sources.first { $0.id == "cloud-ds-worker" }?.health, .online)
        XCTAssertEqual(sources.first { $0.id == "cloud-bridge" }?.health, .degraded)
        XCTAssertEqual(sources.first { $0.id == "cloud-omp-db" }?.health, .degraded)
        XCTAssertEqual(sources.first { $0.id == "cloud-reachability" }?.health, .degraded)

        XCTAssertEqual(telemetry.providers.first { $0.id == "anthropic" }?.health, .online)
        XCTAssertEqual(telemetry.providers.first { $0.id == "openai" }?.health, .online)
        XCTAssertEqual(telemetry.providers.first { $0.id == "deepseek" }?.health, .offline)

        let dsRow = try XCTUnwrap(telemetry.modelBreakdown.first { $0.id == "ds-worker:deepseek:deepseek-chat" })
        XCTAssertEqual(dsRow.requests24h, 1)
        XCTAssertEqual(dsRow.inputTokens24h, 2100)
        XCTAssertEqual(dsRow.outputTokens24h, 500)
        XCTAssertEqual(dsRow.estimatedCostUSD24h, 0.04, accuracy: 0.0001)
    }

    func testCodexSessionsRateLimitsAndUsageAndDedupeWithOMPOpenAICodex() async throws {
        let home = "/mock-home"
        let fs = MockFileSystemReading()
        let sqlite = MockSQLiteQuerying()

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let now = try XCTUnwrap(formatter.date(from: "2026-12-01T22:00:00.000Z"))
        let resetsPrimary = Int(now.timeIntervalSince1970) + 10_800
        let resetsSecondary = Int(now.timeIntervalSince1970) + 400_000

        // Older OMP openai-codex 7-day quota should be superseded by newer Codex secondary 7-day quota
        fs.addTextFile(atPath: "\(home)/.omp/agent/agent.db", content: "sqlite", mtime: now)
        sqlite.setRows(
            pathSubstring: "agent.db",
            sqlSubstring: "usage_history",
            rows: [
                [
                    "provider": .text("openai-codex"),
                    "limit_id": .text("primary"),
                    "label": .text("Codex Weekly"),
                    "window_label": .text("7 days"),
                    "used_fraction": .double(0.15),
                    "status": .text("ok"),
                    "resets_at": .double(Double(resetsSecondary)),
                    "recorded_at": .double((now.timeIntervalSince1970 - 3600) * 1000.0)
                ]
            ]
        )

        let sessionPath = "\(home)/.codex/sessions/2026/12/01/rollout-2026-12-01.jsonl"
        let sessionContent = """
        {"timestamp":"2026-12-01T21:40:00.000Z","type":"turn_context","payload":{"model":"gpt-5.3-codex"}}
        {"timestamp":"2026-12-01T21:45:00.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":2000,"cached_input_tokens":500,"output_tokens":300},"last_token_usage":{"input_tokens":2000,"cached_input_tokens":500,"output_tokens":300}},"rate_limits":{"plan_type":"pro","primary":{"used_percent":42.5,"window_minutes":300,"resets_at":\(resetsPrimary)},"secondary":{"used_percent":85.0,"window_minutes":10080,"resets_at":\(resetsSecondary)}}}}
        {"timestamp":"2026-12-01T21:45:01.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":2000,"cached_input_tokens":500,"output_tokens":300},"last_token_usage":{"input_tokens":2000,"cached_input_tokens":500,"output_tokens":300}},"rate_limits":{"plan_type":"pro","primary":{"used_percent":42.5,"window_minutes":300,"resets_at":\(resetsPrimary)},"secondary":{"used_percent":85.0,"window_minutes":10080,"resets_at":\(resetsSecondary)}}}}
        {"timestamp":"2026-12-01T21:55:00.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":3500,"cached_input_tokens":900,"output_tokens":750},"last_token_usage":{"input_tokens":1500,"cached_input_tokens":400,"output_tokens":450}},"rate_limits":{"plan_type":"pro","primary":{"used_percent":100.0,"window_minutes":300,"resets_at":\(resetsPrimary)},"secondary":{"used_percent":86.0,"window_minutes":10080,"resets_at":\(resetsSecondary)}}}}
        """
        fs.addTextFile(atPath: sessionPath, content: sessionContent, mtime: now)

        var config = AppConfig.default
        config.enableCloudReachabilityProbe = false

        let collector = CloudUsageCollector(
            transport: MockHTTPTransport(),
            sqlite: sqlite,
            fileSystem: fs,
            homeDirectory: home
        )
        let (telemetry, sources) = await collector.collect(config: config, now: now)

        XCTAssertEqual(sources.first { $0.id == "cloud-codex-sessions" }?.health, .online)

        let openai = try XCTUnwrap(telemetry.providers.first { $0.id == "openai" })
        XCTAssertEqual(openai.displayName, "OpenAI & Codex")
        XCTAssertEqual(openai.quotas.count, 2)
        XCTAssertEqual(openai.health, .degraded)

        let primary = try XCTUnwrap(openai.quotas.first { $0.limitId == "codex:primary" })
        XCTAssertEqual(primary.provider, "openai")
        XCTAssertEqual(primary.windowLabel, "5 Hour")
        XCTAssertEqual(primary.usedFraction ?? -1, 1.0, accuracy: 0.001)
        XCTAssertEqual(primary.status, .exhausted)
        XCTAssertEqual(primary.resetsAt, Date(timeIntervalSince1970: Double(resetsPrimary)))

        let secondary = try XCTUnwrap(openai.quotas.first { $0.limitId == "codex:secondary" })
        XCTAssertEqual(secondary.provider, "openai")
        XCTAssertEqual(secondary.windowLabel, "7 Day")
        XCTAssertEqual(secondary.usedFraction ?? -1, 0.86, accuracy: 0.001)
        XCTAssertEqual(secondary.status, .warning)
        XCTAssertEqual(secondary.resetsAt, Date(timeIntervalSince1970: Double(resetsSecondary)))

        // Duplicate total_token_usage snapshot must not double count: 2 turns total (2000+1500 input, 300+450 output)
        let codexRow = try XCTUnwrap(telemetry.modelBreakdown.first { $0.sourceTool == "codex" && $0.provider == "openai" })
        XCTAssertEqual(codexRow.model, "gpt-5.3-codex")
        XCTAssertEqual(codexRow.requests24h, 2)
        XCTAssertEqual(codexRow.inputTokens24h, 3500)
        XCTAssertEqual(codexRow.outputTokens24h, 750)
        XCTAssertEqual(codexRow.cacheReadTokens24h, 900)
    }

    func testProviderUnificationMergesAnthropicQuotasUsageAndSortsQuotaProvidersFirst() async throws {
        let home = "/mock-home"
        let fs = MockFileSystemReading()
        let sqlite = MockSQLiteQuerying()
        let transport = MockHTTPTransport()

        let nowMs = fixedNow.timeIntervalSince1970 * 1000.0
        let resetsSec = fixedNow.timeIntervalSince1970 + 7200

        // OMP DB has older claude-bridge five_hour + opencode-go + antigravity-cli quotas
        fs.addTextFile(atPath: "\(home)/.omp/agent/agent.db", content: "sqlite", mtime: fixedNow)
        sqlite.setRows(
            pathSubstring: "agent.db",
            sqlSubstring: "usage_history",
            rows: [
                [
                    "provider": .text("claude-bridge"),
                    "limit_id": .text("five_hour"),
                    "label": .text("Claude 5h"),
                    "window_label": .text("5 hours"),
                    "used_fraction": .double(0.20),
                    "status": .text("ok"),
                    "resets_at": .double(resetsSec),
                    "recorded_at": .double(nowMs - 120_000)
                ],
                [
                    "provider": .text("opencode-go"),
                    "limit_id": .text("weekly"),
                    "label": .text("OpenCode Weekly"),
                    "window_label": .text("7 days"),
                    "used_fraction": .double(0.30),
                    "status": .text("ok"),
                    "resets_at": .double(resetsSec),
                    "recorded_at": .double(nowMs)
                ],
                [
                    "provider": .text("antigravity-cli"),
                    "limit_id": .text("daily"),
                    "label": .text("Antigravity Daily"),
                    "window_label": .text("24h"),
                    "used_fraction": .double(0.40),
                    "status": .text("ok"),
                    "resets_at": .double(resetsSec),
                    "recorded_at": .double(nowMs)
                ]
            ]
        )

        // Newer claude-bridge usage.json should supersede older five_hour and add seven_day
        fs.addTextFile(
            atPath: "\(home)/.omp/agent/claude-bridge/usage.json",
            content: """
            {
              "windows": {
                "five_hour": { "utilization": 0.55, "resetsAt": \(Int(resetsSec)), "seenAt": \(Int64(nowMs)) },
                "seven_day": { "utilization": 0.70, "resetsAt": \(Int(resetsSec + 86400)), "seenAt": \(Int64(nowMs)) }
              }
            }
            """,
            mtime: fixedNow
        )

        // Bridge ledger usage under anthropic
        fs.addTextFile(
            atPath: "\(home)/.omp/agent/claude-bridge/usage-ledger.jsonl",
            content: """
            {"ts": \(Int64(nowMs) - 60_000), "kind": "turn", "model": "claude-sonnet-4-5", "input": 1000, "cacheWrite": 0, "cacheRead": 0, "output": 500}
            """,
            mtime: fixedNow
        )

        // Reachability online for all cloud endpoints
        transport.setHeadStatus("https://api.anthropic.com", statusCode: 401, latencyMs: 11.0)
        transport.setHeadStatus("https://api.openai.com", statusCode: 401, latencyMs: 12.0)
        transport.setHeadStatus("https://api.deepseek.com", statusCode: 401, latencyMs: 13.0)
        transport.setHeadStatus("https://api.x.ai", statusCode: 401, latencyMs: 14.0)
        transport.setHeadStatus("https://generativelanguage.googleapis.com", statusCode: 404, latencyMs: 15.0)
        transport.setHeadStatus("https://opencode.ai", statusCode: 200, latencyMs: 16.0)

        let collector = CloudUsageCollector(
            transport: transport,
            sqlite: sqlite,
            fileSystem: fs,
            homeDirectory: home
        )
        let (telemetry, _) = await collector.collect(config: .default, now: fixedNow)

        // No split alias provider IDs should exist
        XCTAssertFalse(telemetry.providers.contains { $0.id == "claude-bridge" || $0.id == "opencode-go" || $0.id == "antigravity-cli" })

        let anthropic = try XCTUnwrap(telemetry.providers.first { $0.id == "anthropic" })
        XCTAssertEqual(anthropic.displayName, "Claude (Anthropic)")
        XCTAssertEqual(anthropic.quotas.count, 2)
        XCTAssertEqual(anthropic.quotas.first { $0.limitId == "5h" }?.usedFraction ?? -1, 0.55, accuracy: 0.001)
        XCTAssertEqual(anthropic.requests24h, 1)
        XCTAssertEqual(anthropic.tokens24h, 1500)
        XCTAssertEqual(anthropic.reachabilityLatencyMs ?? -1, 11.0, accuracy: 0.01)

        let opencode = try XCTUnwrap(telemetry.providers.first { $0.id == "opencode" })
        XCTAssertEqual(opencode.displayName, "OpenCode Go")
        XCTAssertEqual(opencode.quotas.count, 1)

        let antigravity = try XCTUnwrap(telemetry.providers.first { $0.id == "antigravity" })
        XCTAssertEqual(antigravity.displayName, "Antigravity (Gemini & 3P)")
        XCTAssertEqual(antigravity.quotas.count, 1)

        // Providers with active quota windows must be sorted first (and anthropic with 24h usage before 0-req quota providers)
        let firstThreeIDs = Array(telemetry.providers.prefix(3).map(\.id))
        XCTAssertEqual(firstThreeIDs[0], "anthropic")
        XCTAssertEqual(Set(firstThreeIDs), Set(["anthropic", "antigravity", "opencode"]))
        let remaining = telemetry.providers.dropFirst(3)
        XCTAssertTrue(remaining.allSatisfy { $0.quotas.isEmpty })
    }

    // MARK: - SQLite Fixture Helper

    private func createSQLiteDatabase(atPath path: String, statements: [String]) throws {
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        var db: OpaquePointer?
        let openCode = sqlite3_open_v2(
            path,
            &db,
            SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE,
            nil
        )
        guard openCode == SQLITE_OK, let db else {
            let msg = db.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "open error"
            if let db { sqlite3_close(db) }
            XCTFail("Failed to create test SQLite DB at \(path): \(msg)")
            return
        }
        defer { sqlite3_close(db) }

        for sql in statements {
            var errMsg: UnsafeMutablePointer<CChar>?
            let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
            if rc != SQLITE_OK {
                let message = errMsg.map { String(cString: $0) } ?? "unknown error"
                if let errMsg { sqlite3_free(errMsg) }
                XCTFail("SQLite exec failed (\(rc)): \(message)\nSQL: \(sql)")
            }
        }
    }
}
