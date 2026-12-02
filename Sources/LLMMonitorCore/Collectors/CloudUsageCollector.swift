import Darwin
import Foundation

public actor CloudUsageCollector: TelemetryCollector {
    public typealias Output = CloudTelemetry

    private static let sevenDaysSeconds: TimeInterval = 7 * 24 * 60 * 60
    private static let twentyFourHoursSeconds: TimeInterval = 24 * 60 * 60
    private static let maxDSWorkerFiles = 100
    private static let maxCodexSessionFiles = 12
    private static let maxCodexTailBytes = 128 * 1024
    private static let maxFileReadBytes = 8 * 1024 * 1024

    private static let selfHostedProviderAliases: Set<String> = [
        "local-gateway",
        "self-hosted",
        "ollama",
        "vllm",
        "tabby",
        "lmstudio",
        "mtplx",
        "mtplx-uncensored",
        "mtplx-quality",
        "mac-local",
        "llamacpp-local",
        "custom",
        "qwenlocal",
        "qwenbackground",
        "local-speech",
        "strata-remote",
        "nous",
        "shared-model-gateway"
    ]

    private static let localModelPrefixes: [String] = [
        "local-",
        "qwen3.8-",
        "inkling-",
        "qwen3.6-",
        "harrier-"
    ]

    private static let defaultReachabilityTargets: [(id: String, name: String, url: URL)] = [
        ("anthropic", "Claude (Anthropic)", URL(string: "https://api.anthropic.com")!),
        ("openai", "OpenAI & Codex", URL(string: "https://api.openai.com")!),
        ("deepseek", "DeepSeek", URL(string: "https://api.deepseek.com")!),
        ("xai", "xAI & Grok", URL(string: "https://api.x.ai")!),
        ("google", "Google Gemini", URL(string: "https://generativelanguage.googleapis.com")!),
        ("opencode", "OpenCode Go", URL(string: "https://opencode.ai")!)
    ]

    private static let localCloudMinIntervalSeconds: TimeInterval = 30.0
    private static let reachabilityMinIntervalSeconds: TimeInterval = 120.0
    private static let sourceCacheTTLSeconds: TimeInterval = 60.0
    private static let codexTokenCountBytes: [UInt8] = Array("token_count".utf8)
    private static let codexTurnContextBytes: [UInt8] = Array("turn_context".utf8)
    private static let codexSessionMetaBytes: [UInt8] = Array("session_meta".utf8)

    private struct FileSignature: Equatable, Sendable {
        var mtime: Date?
        var size: UInt64?
        var walMtime: Date?
        var walSize: UInt64?
    }

    private struct CachedOMPResult {
        var signature: FileSignature
        var cachedAt: Date
        var quotas: [CloudQuotaWindow]
        var models: [CloudModelUsageSummary]
        var status: SourceStatus
    }

    private struct CachedBridgeResult {
        var usageSignature: FileSignature?
        var ledgerSignature: FileSignature?
        var cachedAt: Date
        var quotas: [CloudQuotaWindow]
        var models: [CloudModelUsageSummary]
        var status: SourceStatus
    }

    private struct CachedModelsResult {
        var signature: FileSignature
        var cachedAt: Date
        var models: [CloudModelUsageSummary]
        var status: SourceStatus
    }

    private struct CachedDSWorkersResult {
        var signatures: [String: FileSignature]
        var cachedAt: Date
        var models: [CloudModelUsageSummary]
        var status: SourceStatus
    }

    private struct CachedCodexResult {
        var signatures: [String: FileSignature]
        var cachedAt: Date
        var quotas: [CloudQuotaWindow]
        var models: [CloudModelUsageSummary]
        var status: SourceStatus
    }

    private struct CachedReachability {
        var probedAt: Date
        var results: [String: (displayName: String, health: SourceHealth, latencyMs: Double?)]
        var status: SourceStatus
    }

    private struct CachedCloudSnapshot {
        var collectedAt: Date
        var reachabilityEnabled: Bool
        var telemetry: CloudTelemetry
        var statuses: [SourceStatus]
    }

    private let transport: any HTTPTransport
    private let sqlite: any SQLiteQuerying
    private let fileSystem: any FileSystemReading
    private let homeDirectory: String
    private let claudeSessionParser: ClaudeSessionParser
    private let decoder = JSONDecoder()
    private let fractionalFormatter: ISO8601DateFormatter
    private let standardFormatter: ISO8601DateFormatter

    private var cachedSnapshot: CachedCloudSnapshot?
    private var cachedReachability: CachedReachability?
    private var cachedOMP: CachedOMPResult?
    private var cachedBridge: CachedBridgeResult?
    private var cachedHermes: CachedModelsResult?
    private var cachedOpenCode: CachedModelsResult?
    private var cachedDSWorkers: CachedDSWorkersResult?
    private var cachedCodex: CachedCodexResult?

    public init(
        transport: any HTTPTransport = URLSessionHTTPTransport(),
        sqlite: any SQLiteQuerying = SQLiteReader(),
        fileSystem: any FileSystemReading = LocalFileSystemReader(),
        homeDirectory: String = NSHomeDirectory()
    ) {
        self.transport = transport
        self.sqlite = sqlite
        self.fileSystem = fileSystem
        self.homeDirectory = homeDirectory
        self.claudeSessionParser = ClaudeSessionParser(
            fileSystem: fileSystem,
            homeDirectory: homeDirectory
        )
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.fractionalFormatter = fractional

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        self.standardFormatter = standard
    }

    public func collect(config: AppConfig, now: Date = Date()) async -> (CloudTelemetry, [SourceStatus]) {
        await collect(config: config, now: now, forceRefresh: true)
    }

    public func collect(
        config: AppConfig,
        now: Date = Date(),
        forceRefresh: Bool
    ) async -> (CloudTelemetry, [SourceStatus]) {
        guard config.enableCloudUsage else {
            cachedSnapshot = nil
            let disabledStatus = SourceStatus(
                id: "cloud-usage",
                name: "Cloud Usage",
                scope: .cloud,
                health: .unconfigured,
                message: "Disabled in settings"
            )
            return (.empty, [disabledStatus])
        }

        if !forceRefresh,
           let cached = cachedSnapshot,
           cached.reachabilityEnabled == config.enableCloudReachabilityProbe,
           now.timeIntervalSince(cached.collectedAt) >= 0,
           now.timeIntervalSince(cached.collectedAt) < Self.localCloudMinIntervalSeconds {
            return (cached.telemetry, cached.statuses)
        }

        let allowedRoots: [String]? = (homeDirectory == NSHomeDirectory()) ? nil : [homeDirectory]
        var statuses: [SourceStatus] = []

        // 1. OMP agent.db (usage_history + model_perf)
        let ompResult = collectOMPDatabase(now: now, allowedRoots: allowedRoots)
        statuses.append(ompResult.status)

        // 2. Claude Bridge (usage.json + usage-ledger.jsonl)
        let bridgeResult = collectClaudeBridge(now: now, allowedRoots: allowedRoots)
        statuses.append(bridgeResult.status)

        // 3. Claude Code session logs (~/.claude/projects)
        let claudeResult = await collectClaudeCodeSessions(now: now, allowedRoots: allowedRoots)
        statuses.append(claudeResult.status)

        // 4. Hermes state.db
        let hermesResult = collectHermesDatabase(now: now, allowedRoots: allowedRoots)
        statuses.append(hermesResult.status)

        // 5. OpenCode opencode.db
        let openCodeResult = collectOpenCodeDatabase(now: now, allowedRoots: allowedRoots)
        statuses.append(openCodeResult.status)

        // 6. DeepSeek worker JSON state files
        let dsWorkerResult = collectDSWorkers(now: now, allowedRoots: allowedRoots)
        statuses.append(dsWorkerResult.status)

        // 7. Codex session logs (~/.codex/sessions)
        let codexResult = collectCodexSessions(now: now, allowedRoots: allowedRoots)
        statuses.append(codexResult.status)

        // 8. Passive Cloud Reachability (throttled to 120s on background polls)
        let reachability: [String: (displayName: String, health: SourceHealth, latencyMs: Double?)]
        if config.enableCloudReachabilityProbe {
            if !forceRefresh,
               let cached = cachedReachability,
               now.timeIntervalSince(cached.probedAt) >= 0,
               now.timeIntervalSince(cached.probedAt) < Self.reachabilityMinIntervalSeconds {
                reachability = cached.results
                statuses.append(cached.status)
            } else {
                let probeOutput = await probeCloudReachability(timeout: config.requestTimeoutSeconds, now: now)
                reachability = probeOutput.results
                statuses.append(probeOutput.status)
                cachedReachability = CachedReachability(
                    probedAt: now,
                    results: probeOutput.results,
                    status: probeOutput.status
                )
            }
        } else {
            cachedReachability = nil
            reachability = [:]
            statuses.append(SourceStatus(
                id: "cloud-reachability",
                name: "Cloud API Reachability",
                scope: .cloud,
                health: .unconfigured,
                message: "Reachability probes disabled"
            ))
        }

        // Merge quotas (agent.db usage_history + claude-bridge usage.json + codex sessions)
        let mergedQuotas = mergeQuotas(
            ompQuotas: ompResult.quotas,
            bridgeQuotas: bridgeResult.quotas,
            codexQuotas: codexResult.quotas
        )

        // Combine model breakdowns
        let modelBreakdown = (
            ompResult.models
            + bridgeResult.models
            + claudeResult.models
            + hermesResult.models
            + openCodeResult.models
            + dsWorkerResult.models
            + codexResult.models
        ).sorted { lhs, rhs in
            if lhs.requests24h != rhs.requests24h {
                return lhs.requests24h > rhs.requests24h
            }
            if lhs.estimatedCostUSD24h != rhs.estimatedCostUSD24h {
                return lhs.estimatedCostUSD24h > rhs.estimatedCostUSD24h
            }
            if lhs.sourceTool != rhs.sourceTool {
                return lhs.sourceTool < rhs.sourceTool
            }
            return lhs.model < rhs.model
        }

        // Strictly exclude isCloud == false from KPI totals and provider aggregations
        let cloudOnlyModels = modelBreakdown.filter(\.isCloud)

        var totalRequests24h = 0
        var totalInputTokens24h: Int64 = 0
        var totalOutputTokens24h: Int64 = 0
        var totalEstimatedCostUSD24h = 0.0
        var totalEstimatedCostUSD7d = 0.0

        for row in cloudOnlyModels {
            totalRequests24h += row.requests24h
            totalInputTokens24h += row.inputTokens24h
            totalOutputTokens24h += row.outputTokens24h
            totalEstimatedCostUSD24h += row.estimatedCostUSD24h
            totalEstimatedCostUSD7d += row.estimatedCostUSD7d
        }

        let providers = buildProviderSummaries(
            quotas: mergedQuotas,
            cloudModels: cloudOnlyModels,
            reachability: reachability
        )

        let telemetry = CloudTelemetry(
            providers: providers,
            modelBreakdown: modelBreakdown,
            totalRequests24h: totalRequests24h,
            totalInputTokens24h: totalInputTokens24h,
            totalOutputTokens24h: totalOutputTokens24h,
            totalEstimatedCostUSD24h: totalEstimatedCostUSD24h,
            totalEstimatedCostUSD7d: totalEstimatedCostUSD7d
        )

        cachedSnapshot = CachedCloudSnapshot(
            collectedAt: now,
            reachabilityEnabled: config.enableCloudReachabilityProbe,
            telemetry: telemetry,
            statuses: statuses
        )

        return (telemetry, statuses)
    }

    public static func isCloudModel(provider: String, model: String) -> Bool {
        let normalizedProvider = provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedModel = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if selfHostedProviderAliases.contains(normalizedProvider) || normalizedProvider.hasPrefix("custom:") {
            return false
        }

        for prefix in localModelPrefixes where normalizedModel.hasPrefix(prefix) {
            return false
        }

        return true
    }

    // MARK: - 1. OMP SQLite (agent.db)

    private func collectOMPDatabase(
        now: Date,
        allowedRoots: [String]?
    ) -> (quotas: [CloudQuotaWindow], models: [CloudModelUsageSummary], status: SourceStatus) {
        let dbPath = homePath(".omp/agent/agent.db")
        guard AllowlistPolicy.isAllowedFilePath(dbPath, allowedRoots: allowedRoots),
              fileSystem.fileExists(atPath: dbPath) else {
            cachedOMP = nil
            return ([], [], SourceStatus(
                id: "cloud-omp-db",
                name: "OMP Telemetry DB",
                scope: .cloud,
                health: .unconfigured,
                message: "agent.db not found"
            ))
        }

        let isLocalFS = fileSystem is LocalFileSystemReader
        let dbSig: FileSignature? = isLocalFS ? fileSignature(atPath: dbPath, includeWAL: true) : nil
        if let dbSig,
           let cached = cachedOMP,
           cached.signature == dbSig,
           isCacheFresh(cached.cachedAt, now: now) {
            return (cached.quotas, cached.models, cached.status)
        }

        var quotas: [CloudQuotaWindow] = []
        var models: [CloudModelUsageSummary] = []
        var errors: [String] = []

        // usage_history — never select email, account_id, or auth_*
        let quotaSQL = """
            SELECT provider, limit_id, label, window_label, used_fraction, status, resets_at, recorded_at
            FROM (
                SELECT provider, limit_id, label, window_label, used_fraction, status, resets_at, recorded_at,
                       ROW_NUMBER() OVER (PARTITION BY provider, limit_id ORDER BY recorded_at DESC, id DESC) AS rn
                FROM usage_history
            )
            WHERE rn = 1
            ORDER BY recorded_at DESC
            """
        do {
            let rows = try sqlite.queryRows(databasePath: dbPath, sql: quotaSQL)
            var seenKeys: Set<String> = []
            for row in rows {
                guard let provider = row["provider"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !provider.isEmpty,
                      let limitId = row["limit_id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !limitId.isEmpty else {
                    continue
                }
                let dedupeKey = "\(provider):\(limitId)"
                guard seenKeys.insert(dedupeKey).inserted else {
                    continue
                }

                let rawLabel = row["label"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
                let rawWindow = row["window_label"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
                let label = (rawLabel?.isEmpty == false) ? rawLabel! : limitId
                let windowLabel = (rawWindow?.isEmpty == false) ? rawWindow! : label

                let rawFraction = row["used_fraction"]?.doubleValue
                let usedFraction: Double? = (rawFraction.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil })

                let rawStatus = row["status"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let status: QuotaStatus
                switch rawStatus {
                case "ok":
                    status = .ok
                case "warning":
                    status = .warning
                case "exhausted":
                    status = .exhausted
                default:
                    status = .unknown
                }

                let resetsAt = normalizeEpochTimestamp(row["resets_at"]?.doubleValue)
                let recordedAt = normalizeEpochTimestamp(row["recorded_at"]?.doubleValue)

                quotas.append(CloudQuotaWindow(
                    id: dedupeKey,
                    provider: provider,
                    limitId: limitId,
                    label: label,
                    windowLabel: windowLabel,
                    usedFraction: usedFraction,
                    status: status,
                    resetsAt: resetsAt,
                    recordedAt: recordedAt
                ))
            }
        } catch {
            errors.append("usage_history: \(error.localizedDescription)")
        }

        // model_perf
        let perfSQL = """
            SELECT model_key, samples, output_tokens, gen_ms, ttft_samples, ttft_ms, updated_at
            FROM model_perf
            """
        do {
            let rows = try sqlite.queryRows(databasePath: dbPath, sql: perfSQL)
            let cutoff7d = now.addingTimeInterval(-Self.sevenDaysSeconds)
            for row in rows {
                guard let modelKey = row["model_key"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !modelKey.isEmpty else {
                    continue
                }
                let (provider, model) = splitModelKey(modelKey, defaultProvider: "omp")
                let samples = row["samples"]?.doubleValue ?? 0
                let outputTokens = row["output_tokens"]?.doubleValue ?? 0
                let genMs = row["gen_ms"]?.doubleValue ?? 0
                let ttftSamples = row["ttft_samples"]?.doubleValue ?? 0
                let ttftMs = row["ttft_ms"]?.doubleValue ?? 0
                let updatedAt = normalizeEpochTimestamp(row["updated_at"]?.doubleValue)

                let avgTokensPerSec: Double? = (genMs > 0 && outputTokens >= 0) ? (outputTokens / (genMs / 1000.0)) : nil
                let avgTTFTMs: Double? = (ttftSamples > 0 && ttftMs >= 0) ? (ttftMs / ttftSamples) : nil
                let within7d = updatedAt.map { $0 >= cutoff7d } ?? false
                let requests7d = within7d ? max(0, Int(samples.rounded())) : 0

                models.append(CloudModelUsageSummary(
                    id: "omp:\(provider):\(model)",
                    sourceTool: "omp",
                    provider: provider,
                    model: model,
                    isCloud: Self.isCloudModel(provider: provider, model: model),
                    requests24h: 0,
                    requests7d: requests7d,
                    avgTokensPerSec: avgTokensPerSec,
                    avgTTFTMs: avgTTFTMs
                ))
            }
        } catch {
            errors.append("model_perf: \(error.localizedDescription)")
        }

        let status: SourceStatus
        if errors.isEmpty {
            status = SourceStatus(
                id: "cloud-omp-db",
                name: "OMP Telemetry DB",
                scope: .cloud,
                health: .online,
                lastSuccessAt: now,
                message: "\(quotas.count) quotas, \(models.count) perf models"
            )
        } else if !quotas.isEmpty || !models.isEmpty {
            status = SourceStatus(
                id: "cloud-omp-db",
                name: "OMP Telemetry DB",
                scope: .cloud,
                health: .degraded,
                lastSuccessAt: now,
                message: errors.joined(separator: "; ")
            )
        } else {
            status = SourceStatus(
                id: "cloud-omp-db",
                name: "OMP Telemetry DB",
                scope: .cloud,
                health: .degraded,
                message: errors.joined(separator: "; ")
            )
        }

        if let dbSig {
            cachedOMP = CachedOMPResult(
                signature: dbSig,
                cachedAt: now,
                quotas: quotas,
                models: models,
                status: status
            )
        }
        return (quotas, models, status)
    }

    // MARK: - 2. Claude Bridge (usage.json + usage-ledger.jsonl)

    private struct RawBridgeUsageFile: Decodable {
        struct WindowEntry: Decodable {
            var utilization: Double?
            var resetsAt: Double?
            var seenAt: Double?
        }

        var windows: [String: WindowEntry]?
    }

    private struct RawBridgeLedgerLine: Decodable {
        var ts: Double?
        var kind: String?
        var model: String?
        var input: Int64?
        var cacheRead: Int64?
        var cacheWrite: Int64?
        var output: Int64?
    }

    private func collectClaudeBridge(
        now: Date,
        allowedRoots: [String]?
    ) -> (quotas: [CloudQuotaWindow], models: [CloudModelUsageSummary], status: SourceStatus) {
        let usagePath = homePath(".omp/agent/claude-bridge/usage.json")
        let ledgerPath = homePath(".omp/agent/claude-bridge/usage-ledger.jsonl")

        let hasUsage = AllowlistPolicy.isAllowedFilePath(usagePath, allowedRoots: allowedRoots) && fileSystem.fileExists(atPath: usagePath)
        let hasLedger = AllowlistPolicy.isAllowedFilePath(ledgerPath, allowedRoots: allowedRoots) && fileSystem.fileExists(atPath: ledgerPath)

        guard hasUsage || hasLedger else {
            cachedBridge = nil
            return ([], [], SourceStatus(
                id: "cloud-bridge",
                name: "Claude Bridge",
                scope: .cloud,
                health: .unconfigured,
                message: "Claude Bridge files not found"
            ))
        }

        let isLocalFS = fileSystem is LocalFileSystemReader
        let usageSig: FileSignature? = (isLocalFS && hasUsage) ? fileSignature(atPath: usagePath) : nil
        let ledgerSig: FileSignature? = (isLocalFS && hasLedger) ? fileSignature(atPath: ledgerPath) : nil
        if isLocalFS,
           let cached = cachedBridge,
           cached.usageSignature == usageSig,
           cached.ledgerSignature == ledgerSig,
           isCacheFresh(cached.cachedAt, now: now) {
            return (cached.quotas, cached.models, cached.status)
        }

        var quotas: [CloudQuotaWindow] = []
        var models: [CloudModelUsageSummary] = []
        var errors: [String] = []

        if hasUsage {
            do {
                let data = try fileSystem.readData(atPath: usagePath, maxBytes: 1_048_576)
                let decoded = try decoder.decode(RawBridgeUsageFile.self, from: data)
                if let windows = decoded.windows {
                    for key in windows.keys.sorted() {
                        guard let entry = windows[key] else { continue }
                        let (limitId, label, windowLabel) = mapBridgeWindowKey(key)
                        let usedFraction: Double? = entry.utilization.flatMap { val in
                            (val.isFinite && val >= 0) ? val : nil
                        }
                        let quotaStatus: QuotaStatus
                        if let used = usedFraction {
                            if used >= 1.0 {
                                quotaStatus = .exhausted
                            } else if used >= 0.8 {
                                quotaStatus = .warning
                            } else {
                                quotaStatus = .ok
                            }
                        } else {
                            quotaStatus = .unknown
                        }

                        quotas.append(CloudQuotaWindow(
                            id: "claude-bridge:\(limitId)",
                            provider: "claude-bridge",
                            limitId: limitId,
                            label: label,
                            windowLabel: windowLabel,
                            usedFraction: usedFraction,
                            status: quotaStatus,
                            resetsAt: normalizeEpochTimestamp(entry.resetsAt),
                            recordedAt: normalizeEpochTimestamp(entry.seenAt)
                        ))
                    }
                }
            } catch {
                errors.append("usage.json: \(error.localizedDescription)")
            }
        }

        if hasLedger {
            do {
                let data = try fileSystem.readData(atPath: ledgerPath, maxBytes: Self.maxFileReadBytes)
                let cutoff7d = now.addingTimeInterval(-Self.sevenDaysSeconds)
                let cutoff24h = now.addingTimeInterval(-Self.twentyFourHoursSeconds)

                struct Accumulator {
                    var requests24h = 0
                    var requests7d = 0
                    var inputTokens24h: Int64 = 0
                    var outputTokens24h: Int64 = 0
                    var cacheReadTokens24h: Int64 = 0
                }

                var byModel: [String: Accumulator] = [:]

                enumerateJSONLLines(in: data) { slice in
                    guard let row = try? decoder.decode(RawBridgeLedgerLine.self, from: slice),
                          let ts = normalizeEpochTimestamp(row.ts),
                          ts >= cutoff7d,
                          let model = row.model?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !model.isEmpty else {
                        return
                    }
                    var acc = byModel[model, default: Accumulator()]
                    acc.requests7d += 1
                    if ts >= cutoff24h {
                        acc.requests24h += 1
                        acc.inputTokens24h += max(0, row.input ?? 0) + max(0, row.cacheWrite ?? 0)
                        acc.outputTokens24h += max(0, row.output ?? 0)
                        acc.cacheReadTokens24h += max(0, row.cacheRead ?? 0)
                    }
                    byModel[model] = acc
                }

                models = byModel.keys.sorted().map { model in
                    let acc = byModel[model]!
                    return CloudModelUsageSummary(
                        id: "claude-bridge:anthropic:\(model)",
                        sourceTool: "claude-bridge",
                        provider: "anthropic",
                        model: model,
                        isCloud: Self.isCloudModel(provider: "anthropic", model: model),
                        requests24h: acc.requests24h,
                        requests7d: acc.requests7d,
                        inputTokens24h: acc.inputTokens24h,
                        outputTokens24h: acc.outputTokens24h,
                        cacheReadTokens24h: acc.cacheReadTokens24h
                    )
                }
            } catch {
                errors.append("usage-ledger.jsonl: \(error.localizedDescription)")
            }
        }

        let status: SourceStatus
        if errors.isEmpty {
            status = SourceStatus(
                id: "cloud-bridge",
                name: "Claude Bridge",
                scope: .cloud,
                health: .online,
                lastSuccessAt: now,
                message: "\(quotas.count) windows, \(models.count) models"
            )
        } else {
            status = SourceStatus(
                id: "cloud-bridge",
                name: "Claude Bridge",
                scope: .cloud,
                health: .degraded,
                lastSuccessAt: (!quotas.isEmpty || !models.isEmpty) ? now : nil,
                message: errors.joined(separator: "; ")
            )
        }

        if isLocalFS {
            cachedBridge = CachedBridgeResult(
                usageSignature: usageSig,
                ledgerSignature: ledgerSig,
                cachedAt: now,
                quotas: quotas,
                models: models,
                status: status
            )
        }
        return (quotas, models, status)
    }

    // MARK: - 3. Claude Code JSONL Sessions

    private func collectClaudeCodeSessions(
        now: Date,
        allowedRoots: [String]?
    ) async -> (models: [CloudModelUsageSummary], status: SourceStatus) {
        let projectsDir = homePath(".claude/projects")
        guard AllowlistPolicy.isAllowedFilePath(projectsDir, allowedRoots: allowedRoots),
              fileSystem.fileExists(atPath: projectsDir) else {
            return ([], SourceStatus(
                id: "cloud-claude-code",
                name: "Claude Code Logs",
                scope: .cloud,
                health: .unconfigured,
                message: "No Claude Code project logs"
            ))
        }

        let aggregated = await claudeSessionParser.parseUsage(now: now)
        let models = aggregated.map { entry in
            CloudModelUsageSummary(
                id: "claude-code:anthropic:\(entry.model)",
                sourceTool: "claude-code",
                provider: "anthropic",
                model: entry.model,
                isCloud: Self.isCloudModel(provider: "anthropic", model: entry.model),
                requests24h: entry.requests24h,
                requests7d: entry.requests7d,
                inputTokens24h: entry.inputTokens24h,
                outputTokens24h: entry.outputTokens24h,
                cacheReadTokens24h: entry.cacheReadTokens24h
            )
        }

        let status = SourceStatus(
            id: "cloud-claude-code",
            name: "Claude Code Logs",
            scope: .cloud,
            health: .online,
            lastSuccessAt: now,
            message: "\(models.count) active models (7d)"
        )
        return (models, status)
    }

    // MARK: - 4. Hermes state.db

    private func collectHermesDatabase(
        now: Date,
        allowedRoots: [String]?
    ) -> (models: [CloudModelUsageSummary], status: SourceStatus) {
        let dbPath = homePath(".hermes/state.db")
        guard AllowlistPolicy.isAllowedFilePath(dbPath, allowedRoots: allowedRoots),
              fileSystem.fileExists(atPath: dbPath) else {
            cachedHermes = nil
            return ([], SourceStatus(
                id: "cloud-hermes-db",
                name: "Hermes State DB",
                scope: .cloud,
                health: .unconfigured,
                message: "state.db not found"
            ))
        }

        let isLocalFS = fileSystem is LocalFileSystemReader
        let dbSig: FileSignature? = isLocalFS ? fileSignature(atPath: dbPath, includeWAL: true) : nil
        if let dbSig,
           let cached = cachedHermes,
           cached.signature == dbSig,
           isCacheFresh(cached.cachedAt, now: now) {
            return (cached.models, cached.status)
        }

        let cutoff7d = now.addingTimeInterval(-Self.sevenDaysSeconds)
        let cutoff24h = now.addingTimeInterval(-Self.twentyFourHoursSeconds)
        let cutoff7dSec = Int64(cutoff7d.timeIntervalSince1970)

        let sql = """
            SELECT model, billing_provider, api_call_count, input_tokens, output_tokens,
                   cache_read_tokens, cache_write_tokens, reasoning_tokens,
                   estimated_cost_usd, actual_cost_usd, last_seen
            FROM session_model_usage
            WHERE last_seen >= \(cutoff7dSec)
            """
        do {
            let rows = try sqlite.queryRows(databasePath: dbPath, sql: sql)

            struct Key: Hashable {
                var provider: String
                var model: String
            }
            struct Accumulator {
                var requests24h = 0
                var requests7d = 0
                var inputTokens24h: Int64 = 0
                var outputTokens24h: Int64 = 0
                var cacheReadTokens24h: Int64 = 0
                var cost24h = 0.0
                var cost7d = 0.0
            }

            var grouped: [Key: Accumulator] = [:]

            for row in rows {
                guard let model = row["model"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !model.isEmpty else {
                    continue
                }
                let rawProvider = row["billing_provider"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
                let provider = (rawProvider?.isEmpty == false) ? rawProvider! : "hermes"

                guard let lastSeen = normalizeEpochTimestamp(row["last_seen"]?.doubleValue),
                      lastSeen >= cutoff7d else {
                    continue
                }

                let calls = max(0, Int(row["api_call_count"]?.intValue ?? 0))
                let inputTokens = max(0, row["input_tokens"]?.intValue ?? 0)
                let cacheWriteTokens = max(0, row["cache_write_tokens"]?.intValue ?? 0)
                let outputTokens = max(0, row["output_tokens"]?.intValue ?? 0)
                    + max(0, row["reasoning_tokens"]?.intValue ?? 0)
                let cacheReadTokens = max(0, row["cache_read_tokens"]?.intValue ?? 0)

                let actualCost = row["actual_cost_usd"]?.doubleValue ?? 0
                let estimatedCost = row["estimated_cost_usd"]?.doubleValue ?? 0
                let rowCost = actualCost > 0 ? actualCost : max(0, estimatedCost)

                let key = Key(provider: provider, model: model)
                var acc = grouped[key, default: Accumulator()]
                acc.requests7d += calls
                acc.cost7d += rowCost

                if lastSeen >= cutoff24h {
                    acc.requests24h += calls
                    acc.inputTokens24h += inputTokens + cacheWriteTokens
                    acc.outputTokens24h += outputTokens
                    acc.cacheReadTokens24h += cacheReadTokens
                    acc.cost24h += rowCost
                }
                grouped[key] = acc
            }

            let models = grouped.keys.sorted { ($0.provider, $0.model) < ($1.provider, $1.model) }.map { key in
                let acc = grouped[key]!
                return CloudModelUsageSummary(
                    id: "hermes:\(key.provider):\(key.model)",
                    sourceTool: "hermes",
                    provider: key.provider,
                    model: key.model,
                    isCloud: Self.isCloudModel(provider: key.provider, model: key.model),
                    requests24h: acc.requests24h,
                    requests7d: acc.requests7d,
                    inputTokens24h: acc.inputTokens24h,
                    outputTokens24h: acc.outputTokens24h,
                    cacheReadTokens24h: acc.cacheReadTokens24h,
                    estimatedCostUSD24h: acc.cost24h,
                    estimatedCostUSD7d: acc.cost7d
                )
            }

            let status = SourceStatus(
                id: "cloud-hermes-db",
                name: "Hermes State DB",
                scope: .cloud,
                health: .online,
                lastSuccessAt: now,
                message: "\(models.count) model rows (7d)"
            )
            if let dbSig {
                cachedHermes = CachedModelsResult(
                    signature: dbSig,
                    cachedAt: now,
                    models: models,
                    status: status
                )
            }
            return (models, status)
        } catch {
            return ([], SourceStatus(
                id: "cloud-hermes-db",
                name: "Hermes State DB",
                scope: .cloud,
                health: .degraded,
                message: error.localizedDescription
            ))
        }
    }

    // MARK: - 5. OpenCode DB

    private struct OpenCodeMessageData: Decodable {
        struct ModelRef: Decodable {
            var id: String?
            var providerID: String?
        }

        struct TokensPayload: Decodable {
            struct CachePayload: Decodable {
                var read: Int64?
                var write: Int64?
            }

            var input: Int64?
            var output: Int64?
            var reasoning: Int64?
            var cache: CachePayload?
        }

        var model: ModelRef?
        var modelID: String?
        var providerID: String?
        var tokens: TokensPayload?
        var cost: Double?
    }

    private func collectOpenCodeDatabase(
        now: Date,
        allowedRoots: [String]?
    ) -> (models: [CloudModelUsageSummary], status: SourceStatus) {
        let dbPath = homePath(".local/share/opencode/opencode.db")
        guard AllowlistPolicy.isAllowedFilePath(dbPath, allowedRoots: allowedRoots),
              fileSystem.fileExists(atPath: dbPath) else {
            cachedOpenCode = nil
            return ([], SourceStatus(
                id: "cloud-opencode-db",
                name: "OpenCode DB",
                scope: .cloud,
                health: .unconfigured,
                message: "opencode.db not found"
            ))
        }

        let isLocalFS = fileSystem is LocalFileSystemReader
        let dbSig: FileSignature? = isLocalFS ? fileSignature(atPath: dbPath, includeWAL: true) : nil
        if let dbSig,
           let cached = cachedOpenCode,
           cached.signature == dbSig,
           isCacheFresh(cached.cachedAt, now: now) {
            return (cached.models, cached.status)
        }

        let cutoff7d = now.addingTimeInterval(-Self.sevenDaysSeconds)
        let cutoff24h = now.addingTimeInterval(-Self.twentyFourHoursSeconds)
        let cutoff7dMs = Int64(cutoff7d.timeIntervalSince1970 * 1000.0)

        struct Key: Hashable {
            var provider: String
            var model: String
        }
        struct Accumulator {
            var requests24h = 0
            var requests7d = 0
            var inputTokens24h: Int64 = 0
            var outputTokens24h: Int64 = 0
            var cacheReadTokens24h: Int64 = 0
            var cost24h = 0.0
            var cost7d = 0.0
        }

        var grouped: [Key: Accumulator] = [:]
        var usedFallback = false
        var primaryError: Error?

        let messageSQL = """
            SELECT time_updated, data
            FROM session_message
            WHERE type = 'assistant' AND time_updated >= \(cutoff7dMs)
            """

        do {
            let rows = try sqlite.queryRows(databasePath: dbPath, sql: messageSQL)
            if !rows.isEmpty {
                for row in rows {
                    guard let updatedAt = normalizeEpochTimestamp(row["time_updated"]?.doubleValue),
                          updatedAt >= cutoff7d,
                          let dataString = row["data"]?.stringValue,
                          let jsonData = dataString.data(using: .utf8),
                          let payload = try? decoder.decode(OpenCodeMessageData.self, from: jsonData) else {
                        continue
                    }

                    let rawModel = payload.model?.id ?? payload.modelID
                    let rawProvider = payload.model?.providerID ?? payload.providerID
                    guard let model = rawModel?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !model.isEmpty else {
                        continue
                    }
                    let provider = (rawProvider?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                        ? rawProvider!.trimmingCharacters(in: .whitespacesAndNewlines)
                        : "opencode"

                    let inputTokens = max(0, payload.tokens?.input ?? 0)
                        + max(0, payload.tokens?.cache?.write ?? 0)
                    let outputTokens = max(0, payload.tokens?.output ?? 0)
                        + max(0, payload.tokens?.reasoning ?? 0)
                    let cacheReadTokens = max(0, payload.tokens?.cache?.read ?? 0)
                    let cost = max(0, payload.cost ?? 0)

                    let key = Key(provider: provider, model: model)
                    var acc = grouped[key, default: Accumulator()]
                    acc.requests7d += 1
                    acc.cost7d += cost
                    if updatedAt >= cutoff24h {
                        acc.requests24h += 1
                        acc.inputTokens24h += inputTokens
                        acc.outputTokens24h += outputTokens
                        acc.cacheReadTokens24h += cacheReadTokens
                        acc.cost24h += cost
                    }
                    grouped[key] = acc
                }
            } else {
                usedFallback = true
            }
        } catch {
            primaryError = error
            usedFallback = true
        }

        if usedFallback {
            let fallbackSQL = """
                SELECT model, cost, tokens_input, tokens_output, tokens_reasoning,
                       tokens_cache_read, tokens_cache_write, time_updated
                FROM session
                WHERE time_updated >= \(cutoff7dMs)
                """
            do {
                let rows = try sqlite.queryRows(databasePath: dbPath, sql: fallbackSQL)
                for row in rows {
                    guard let updatedAt = normalizeEpochTimestamp(row["time_updated"]?.doubleValue),
                          updatedAt >= cutoff7d else {
                        continue
                    }
                    let rawModelField = row["model"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let (provider, model) = parseOpenCodeLegacyModel(rawModelField)
                    guard !model.isEmpty else { continue }

                    let inputTokens = max(0, row["tokens_input"]?.intValue ?? 0)
                        + max(0, row["tokens_cache_write"]?.intValue ?? 0)
                    let outputTokens = max(0, row["tokens_output"]?.intValue ?? 0)
                        + max(0, row["tokens_reasoning"]?.intValue ?? 0)
                    let cacheReadTokens = max(0, row["tokens_cache_read"]?.intValue ?? 0)
                    let cost = max(0, row["cost"]?.doubleValue ?? 0)

                    let key = Key(provider: provider, model: model)
                    var acc = grouped[key, default: Accumulator()]
                    acc.requests7d += 1
                    acc.cost7d += cost
                    if updatedAt >= cutoff24h {
                        acc.requests24h += 1
                        acc.inputTokens24h += inputTokens
                        acc.outputTokens24h += outputTokens
                        acc.cacheReadTokens24h += cacheReadTokens
                        acc.cost24h += cost
                    }
                    grouped[key] = acc
                }
            } catch {
                if let primaryError {
                    return ([], SourceStatus(
                        id: "cloud-opencode-db",
                        name: "OpenCode DB",
                        scope: .cloud,
                        health: .degraded,
                        message: "\(primaryError.localizedDescription); fallback: \(error.localizedDescription)"
                    ))
                }
                return ([], SourceStatus(
                    id: "cloud-opencode-db",
                    name: "OpenCode DB",
                    scope: .cloud,
                    health: .degraded,
                    message: error.localizedDescription
                ))
            }
        }

        let models = grouped.keys.sorted { ($0.provider, $0.model) < ($1.provider, $1.model) }.map { key in
            let acc = grouped[key]!
            return CloudModelUsageSummary(
                id: "opencode:\(key.provider):\(key.model)",
                sourceTool: "opencode",
                provider: key.provider,
                model: key.model,
                isCloud: Self.isCloudModel(provider: key.provider, model: key.model),
                requests24h: acc.requests24h,
                requests7d: acc.requests7d,
                inputTokens24h: acc.inputTokens24h,
                outputTokens24h: acc.outputTokens24h,
                cacheReadTokens24h: acc.cacheReadTokens24h,
                estimatedCostUSD24h: acc.cost24h,
                estimatedCostUSD7d: acc.cost7d
            )
        }

        let status = SourceStatus(
            id: "cloud-opencode-db",
            name: "OpenCode DB",
            scope: .cloud,
            health: .online,
            lastSuccessAt: now,
            message: "\(models.count) models (7d)"
        )
        if let dbSig {
            cachedOpenCode = CachedModelsResult(
                signature: dbSig,
                cachedAt: now,
                models: models,
                status: status
            )
        }
        return (models, status)
    }

    // MARK: - 6. DeepSeek Worker JSON State

    private struct RawDSWorkerFile: Decodable {
        struct ResultPayload: Decodable {
            struct UsagePayload: Decodable {
                var input_tokens: Int64?
                var output_tokens: Int64?
                var cache_creation_input_tokens: Int64?
                var cache_read_input_tokens: Int64?
            }

            struct ModelUsageEntry: Decodable {
                var inputTokens: Int64?
                var outputTokens: Int64?
                var cacheReadInputTokens: Int64?
                var cacheCreationInputTokens: Int64?
                var costUSD: Double?
                var canonicalModel: String?
                var provider: String?
            }

            var total_cost_usd: Double?
            var usage: UsagePayload?
            var modelUsage: [String: ModelUsageEntry]?
        }

        var name: String?
        var seconds: Double?
        var exit_code: Int?
        var result: ResultPayload?
    }

    private func collectDSWorkers(
        now: Date,
        allowedRoots: [String]?
    ) -> (models: [CloudModelUsageSummary], status: SourceStatus) {
        let dirPath = homePath(".local/state/ds-worker")
        guard AllowlistPolicy.isAllowedFilePath(dirPath, allowedRoots: allowedRoots),
              fileSystem.fileExists(atPath: dirPath) else {
            cachedDSWorkers = nil
            return ([], SourceStatus(
                id: "cloud-ds-worker",
                name: "DeepSeek Workers",
                scope: .cloud,
                health: .unconfigured,
                message: "ds-worker directory not found"
            ))
        }

        let cutoff7d = now.addingTimeInterval(-Self.sevenDaysSeconds)
        let cutoff24h = now.addingTimeInterval(-Self.twentyFourHoursSeconds)

        struct Candidate {
            var path: String
            var mtime: Date
            var size: UInt64?
        }

        let isLocalFS = fileSystem is LocalFileSystemReader
        var candidates: [Candidate] = []

        if let localFS = fileSystem as? LocalFileSystemReader {
            let entries = localFS.listFilesWithMetadata(
                inDirectory: dirPath,
                matchingExtension: "json",
                maxDepth: 1,
                modifiedSince: cutoff7d
            )
            guard !entries.isEmpty else {
                cachedDSWorkers = nil
                return ([], SourceStatus(
                    id: "cloud-ds-worker",
                    name: "DeepSeek Workers",
                    scope: .cloud,
                    health: .unconfigured,
                    message: "No ds-worker runs"
                ))
            }
            candidates.reserveCapacity(min(entries.count, Self.maxDSWorkerFiles))
            for entry in entries {
                guard AllowlistPolicy.isAllowedFilePath(entry.path, allowedRoots: allowedRoots) else {
                    continue
                }
                let mtime = entry.modificationDate ?? now
                guard mtime >= cutoff7d else {
                    continue
                }
                candidates.append(Candidate(path: entry.path, mtime: mtime, size: entry.fileSize))
            }
        } else {
            let files = fileSystem.listFiles(inDirectory: dirPath, matchingExtension: "json", maxDepth: 1)
            guard !files.isEmpty else {
                cachedDSWorkers = nil
                return ([], SourceStatus(
                    id: "cloud-ds-worker",
                    name: "DeepSeek Workers",
                    scope: .cloud,
                    health: .unconfigured,
                    message: "No ds-worker runs"
                ))
            }
            for path in files {
                guard AllowlistPolicy.isAllowedFilePath(path, allowedRoots: allowedRoots) else {
                    continue
                }
                let mtime = fileSystem.modificationDate(atPath: path) ?? now
                guard mtime >= cutoff7d else {
                    continue
                }
                candidates.append(Candidate(path: path, mtime: mtime, size: nil))
            }
        }

        candidates.sort { lhs, rhs in
            if lhs.mtime != rhs.mtime {
                return lhs.mtime > rhs.mtime
            }
            return lhs.path < rhs.path
        }
        if candidates.count > Self.maxDSWorkerFiles {
            candidates = Array(candidates.prefix(Self.maxDSWorkerFiles))
        }

        var currentSignatures: [String: FileSignature] = [:]
        if isLocalFS {
            currentSignatures.reserveCapacity(candidates.count)
            for candidate in candidates {
                currentSignatures[candidate.path] = FileSignature(
                    mtime: candidate.mtime,
                    size: candidate.size,
                    walMtime: nil,
                    walSize: nil
                )
            }
            if let cached = cachedDSWorkers,
               cached.signatures == currentSignatures,
               isCacheFresh(cached.cachedAt, now: now) {
                return (cached.models, cached.status)
            }
        }

        struct Key: Hashable {
            var provider: String
            var model: String
        }
        struct Accumulator {
            var requests24h = 0
            var requests7d = 0
            var inputTokens24h: Int64 = 0
            var outputTokens24h: Int64 = 0
            var cacheReadTokens24h: Int64 = 0
            var cost24h = 0.0
            var cost7d = 0.0
        }

        var grouped: [Key: Accumulator] = [:]

        for candidate in candidates {
            guard let data = try? fileSystem.readData(atPath: candidate.path, maxBytes: 2 * 1024 * 1024),
                  let parsed = try? decoder.decode(RawDSWorkerFile.self, from: data),
                  let result = parsed.result else {
                continue
            }

            let isWithin24h = candidate.mtime >= cutoff24h

            if let modelUsage = result.modelUsage, !modelUsage.isEmpty {
                for (rawModelKey, entry) in modelUsage {
                    let model = (entry.canonicalModel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                        ? entry.canonicalModel!.trimmingCharacters(in: .whitespacesAndNewlines)
                        : rawModelKey
                    let rawProvider = entry.provider?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let provider = normalizeDSWorkerProvider(rawProvider, model: model)
                    let cost = max(0, entry.costUSD ?? 0)

                    let key = Key(provider: provider, model: model)
                    var acc = grouped[key, default: Accumulator()]
                    acc.requests7d += 1
                    acc.cost7d += cost
                    if isWithin24h {
                        acc.requests24h += 1
                        acc.inputTokens24h += max(0, entry.inputTokens ?? 0) + max(0, entry.cacheCreationInputTokens ?? 0)
                        acc.outputTokens24h += max(0, entry.outputTokens ?? 0)
                        acc.cacheReadTokens24h += max(0, entry.cacheReadInputTokens ?? 0)
                        acc.cost24h += cost
                    }
                    grouped[key] = acc
                }
            } else if let usage = result.usage {
                let model = "deepseek-flash"
                let provider = "deepseek"
                let cost = max(0, result.total_cost_usd ?? 0)

                let key = Key(provider: provider, model: model)
                var acc = grouped[key, default: Accumulator()]
                acc.requests7d += 1
                acc.cost7d += cost
                if isWithin24h {
                    acc.requests24h += 1
                    acc.inputTokens24h += max(0, usage.input_tokens ?? 0) + max(0, usage.cache_creation_input_tokens ?? 0)
                    acc.outputTokens24h += max(0, usage.output_tokens ?? 0)
                    acc.cacheReadTokens24h += max(0, usage.cache_read_input_tokens ?? 0)
                    acc.cost24h += cost
                }
                grouped[key] = acc
            }
        }

        let models = grouped.keys.sorted { ($0.provider, $0.model) < ($1.provider, $1.model) }.map { key in
            let acc = grouped[key]!
            return CloudModelUsageSummary(
                id: "ds-worker:\(key.provider):\(key.model)",
                sourceTool: "ds-worker",
                provider: key.provider,
                model: key.model,
                isCloud: Self.isCloudModel(provider: key.provider, model: key.model),
                requests24h: acc.requests24h,
                requests7d: acc.requests7d,
                inputTokens24h: acc.inputTokens24h,
                outputTokens24h: acc.outputTokens24h,
                cacheReadTokens24h: acc.cacheReadTokens24h,
                estimatedCostUSD24h: acc.cost24h,
                estimatedCostUSD7d: acc.cost7d
            )
        }

        let status = SourceStatus(
            id: "cloud-ds-worker",
            name: "DeepSeek Workers",
            scope: .cloud,
            health: .online,
            lastSuccessAt: now,
            message: "\(candidates.count) recent runs"
        )
        if isLocalFS {
            cachedDSWorkers = CachedDSWorkersResult(
                signatures: currentSignatures,
                cachedAt: now,
                models: models,
                status: status
            )
        }
        return (models, status)
    }

    // MARK: - 7. Codex Sessions (~/.codex/sessions)

    private enum FlexibleCodexTimestamp: Decodable {
        case number(Double)
        case string(String)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let num = try? container.decode(Double.self) {
                self = .number(num)
            } else if let str = try? container.decode(String.self) {
                self = .string(str)
            } else {
                throw DecodingError.typeMismatch(
                    FlexibleCodexTimestamp.self,
                    DecodingError.Context(
                        codingPath: decoder.codingPath,
                        debugDescription: "Expected epoch number or ISO-8601 string"
                    )
                )
            }
        }
    }

    private struct RawCodexLine: Decodable {
        struct TokenUsage: Decodable {
            var input_tokens: Int64?
            var cached_input_tokens: Int64?
            var output_tokens: Int64?
            var reasoning_output_tokens: Int64?
            var total_tokens: Int64?
        }

        struct TokenInfo: Decodable {
            var total_token_usage: TokenUsage?
            var last_token_usage: TokenUsage?
            var model: String?
        }

        struct RateLimitWindow: Decodable {
            var used_percent: Double?
            var window_minutes: Double?
            var resets_at: FlexibleCodexTimestamp?
        }

        struct RateLimits: Decodable {
            var primary: RateLimitWindow?
            var secondary: RateLimitWindow?
            var plan_type: String?
        }

        struct Payload: Decodable {
            var type: String?
            var model: String?
            var info: TokenInfo?
            var total_token_usage: TokenUsage?
            var last_token_usage: TokenUsage?
            var rate_limits: RateLimits?
        }

        var timestamp: FlexibleCodexTimestamp?
        var type: String?
        var payload: Payload?
    }

    private func collectCodexSessions(
        now: Date,
        allowedRoots: [String]?
    ) -> (quotas: [CloudQuotaWindow], models: [CloudModelUsageSummary], status: SourceStatus) {
        let sessionsDir = homePath(".codex/sessions")
        guard AllowlistPolicy.isAllowedFilePath(sessionsDir, allowedRoots: allowedRoots),
              fileSystem.fileExists(atPath: sessionsDir) else {
            cachedCodex = nil
            return ([], [], SourceStatus(
                id: "cloud-codex-sessions",
                name: "Codex Sessions",
                scope: .cloud,
                health: .unconfigured,
                message: "No Codex sessions found"
            ))
        }

        struct Candidate {
            var path: String
            var mtime: Date
            var size: UInt64?
        }

        let isLocalFS = fileSystem is LocalFileSystemReader
        var candidates: [Candidate] = []

        if let localFS = fileSystem as? LocalFileSystemReader {
            let entries = localFS.listFilesWithMetadata(
                inDirectory: sessionsDir,
                matchingExtension: "jsonl",
                maxDepth: 6
            )
            guard !entries.isEmpty else {
                cachedCodex = nil
                return ([], [], SourceStatus(
                    id: "cloud-codex-sessions",
                    name: "Codex Sessions",
                    scope: .cloud,
                    health: .unconfigured,
                    message: "No Codex session logs"
                ))
            }
            candidates.reserveCapacity(entries.count)
            for entry in entries {
                guard AllowlistPolicy.isAllowedFilePath(entry.path, allowedRoots: allowedRoots) else {
                    continue
                }
                let mtime = entry.modificationDate ?? now
                candidates.append(Candidate(path: entry.path, mtime: mtime, size: entry.fileSize))
            }
        } else {
            let files = fileSystem.listFiles(inDirectory: sessionsDir, matchingExtension: "jsonl", maxDepth: 6)
            guard !files.isEmpty else {
                cachedCodex = nil
                return ([], [], SourceStatus(
                    id: "cloud-codex-sessions",
                    name: "Codex Sessions",
                    scope: .cloud,
                    health: .unconfigured,
                    message: "No Codex session logs"
                ))
            }
            for path in files {
                guard AllowlistPolicy.isAllowedFilePath(path, allowedRoots: allowedRoots) else {
                    continue
                }
                let mtime = fileSystem.modificationDate(atPath: path) ?? now
                candidates.append(Candidate(path: path, mtime: mtime, size: nil))
            }
        }

        candidates.sort { lhs, rhs in
            if lhs.mtime != rhs.mtime {
                return lhs.mtime > rhs.mtime
            }
            return lhs.path > rhs.path
        }
        if candidates.count > Self.maxCodexSessionFiles {
            candidates = Array(candidates.prefix(Self.maxCodexSessionFiles))
        }

        var currentSignatures: [String: FileSignature] = [:]
        if isLocalFS {
            currentSignatures.reserveCapacity(candidates.count)
            for candidate in candidates {
                currentSignatures[candidate.path] = FileSignature(
                    mtime: candidate.mtime,
                    size: candidate.size,
                    walMtime: nil,
                    walSize: nil
                )
            }
            if let cached = cachedCodex,
               cached.signatures == currentSignatures,
               isCacheFresh(cached.cachedAt, now: now) {
                return (cached.quotas, cached.models, cached.status)
            }
        }

        let cutoff7d = now.addingTimeInterval(-Self.sevenDaysSeconds)
        let cutoff24h = now.addingTimeInterval(-Self.twentyFourHoursSeconds)

        let fractionalFormatter = self.fractionalFormatter
        let standardFormatter = self.standardFormatter

        struct ModelAccumulator {
            var requests24h = 0
            var requests7d = 0
            var inputTokens24h: Int64 = 0
            var outputTokens24h: Int64 = 0
            var cacheReadTokens24h: Int64 = 0
        }

        var latestPrimary: CloudQuotaWindow?
        var latestSecondary: CloudQuotaWindow?
        var byModel: [String: ModelAccumulator] = [:]

        for candidate in candidates {
            guard let rawTail = try? fileSystem.readTailData(atPath: candidate.path, maxBytes: Self.maxCodexTailBytes),
                  !rawTail.isEmpty else {
                continue
            }

            let totalSize = candidate.size ?? fileSystem.fileSize(atPath: candidate.path) ?? UInt64(rawTail.count)
            let dataToParse: Data
            if totalSize > UInt64(Self.maxCodexTailBytes),
               let firstNewline = rawTail.firstIndex(of: 0x0A) {
                dataToParse = Data(rawTail[rawTail.index(after: firstNewline)...])
            } else {
                dataToParse = rawTail
            }

            var currentFileModel: String?
            var prevTotal: (input: Int64, output: Int64, cached: Int64)?

            enumerateJSONLSlices(in: dataToParse) { slice in
                guard Self.sliceContainsASCIIBytes(slice, needle: Self.codexTokenCountBytes)
                    || Self.sliceContainsASCIIBytes(slice, needle: Self.codexTurnContextBytes)
                    || Self.sliceContainsASCIIBytes(slice, needle: Self.codexSessionMetaBytes) else {
                    return
                }
                guard let row = try? decoder.decode(RawCodexLine.self, from: Data(slice)),
                      let payload = row.payload else {
                    return
                }

                if (row.type == "turn_context" || row.type == "session_meta"),
                   let model = payload.model?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !model.isEmpty {
                    currentFileModel = model
                    return
                }

                guard row.type == "event_msg", payload.type == "token_count" else {
                    return
                }

                let eventDate = Self.parseCodexTimestamp(
                    row.timestamp,
                    fractionalFormatter: fractionalFormatter,
                    standardFormatter: standardFormatter
                ) ?? candidate.mtime

                if let rateLimits = payload.rate_limits {
                    let planType = rateLimits.plan_type?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let nonEmptyPlan = (planType?.isEmpty == false) ? planType : nil

                    if let primary = rateLimits.primary {
                        let window = Self.buildCodexQuotaWindow(
                            limitId: "codex:primary",
                            window: primary,
                            fallbackWindowLabel: "5 Hour",
                            planType: nonEmptyPlan,
                            recordedAt: eventDate,
                            fractionalFormatter: fractionalFormatter,
                            standardFormatter: standardFormatter
                        )
                        let existingDate = latestPrimary?.recordedAt ?? .distantPast
                        if eventDate >= existingDate {
                            latestPrimary = window
                        }
                    }

                    if let secondary = rateLimits.secondary {
                        let window = Self.buildCodexQuotaWindow(
                            limitId: "codex:secondary",
                            window: secondary,
                            fallbackWindowLabel: "7 Day",
                            planType: nonEmptyPlan,
                            recordedAt: eventDate,
                            fractionalFormatter: fractionalFormatter,
                            standardFormatter: standardFormatter
                        )
                        let existingDate = latestSecondary?.recordedAt ?? .distantPast
                        if eventDate >= existingDate {
                            latestSecondary = window
                        }
                    }
                }

                let totalUsage = payload.info?.total_token_usage ?? payload.total_token_usage
                let lastUsage = payload.info?.last_token_usage ?? payload.last_token_usage

                let delta: (input: Int64, output: Int64, cached: Int64)
                if let total = totalUsage {
                    let curInput = max(0, total.input_tokens ?? 0)
                    let curOutput = max(0, total.output_tokens ?? total.reasoning_output_tokens ?? 0)
                    let curCached = max(0, total.cached_input_tokens ?? 0)
                    let cur = (input: curInput, output: curOutput, cached: curCached)

                    if let prev = prevTotal {
                        if cur.input == prev.input && cur.output == prev.output && cur.cached == prev.cached {
                            return
                        } else if cur.input >= prev.input && cur.output >= prev.output {
                            delta = (
                                input: cur.input - prev.input,
                                output: cur.output - prev.output,
                                cached: max(0, cur.cached - prev.cached)
                            )
                        } else if let last = lastUsage {
                            delta = (
                                input: max(0, last.input_tokens ?? 0),
                                output: max(0, last.output_tokens ?? last.reasoning_output_tokens ?? 0),
                                cached: max(0, last.cached_input_tokens ?? 0)
                            )
                        } else {
                            delta = cur
                        }
                    } else if let last = lastUsage {
                        delta = (
                            input: max(0, last.input_tokens ?? 0),
                            output: max(0, last.output_tokens ?? last.reasoning_output_tokens ?? 0),
                            cached: max(0, last.cached_input_tokens ?? 0)
                        )
                    } else {
                        delta = cur
                    }
                    prevTotal = cur
                } else if let last = lastUsage {
                    delta = (
                        input: max(0, last.input_tokens ?? 0),
                        output: max(0, last.output_tokens ?? last.reasoning_output_tokens ?? 0),
                        cached: max(0, last.cached_input_tokens ?? 0)
                    )
                } else {
                    return
                }

                guard eventDate >= cutoff7d,
                      (delta.input > 0 || delta.output > 0 || delta.cached > 0) else {
                    return
                }

                let rawModel = payload.info?.model ?? payload.model ?? currentFileModel
                let modelName: String
                if let rawModel, !rawModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    modelName = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    modelName = "codex"
                }

                var acc = byModel[modelName, default: ModelAccumulator()]
                acc.requests7d += 1
                if eventDate >= cutoff24h {
                    acc.requests24h += 1
                    acc.inputTokens24h += delta.input
                    acc.outputTokens24h += delta.output
                    acc.cacheReadTokens24h += delta.cached
                }
                byModel[modelName] = acc
            }
        }

        var quotas: [CloudQuotaWindow] = []
        if let latestPrimary {
            quotas.append(latestPrimary)
        }
        if let latestSecondary {
            quotas.append(latestSecondary)
        }

        let models = byModel.keys.sorted().map { model in
            let acc = byModel[model]!
            return CloudModelUsageSummary(
                id: "codex:openai:\(model)",
                sourceTool: "codex",
                provider: "openai",
                model: model,
                isCloud: Self.isCloudModel(provider: "openai", model: model),
                requests24h: acc.requests24h,
                requests7d: acc.requests7d,
                inputTokens24h: acc.inputTokens24h,
                outputTokens24h: acc.outputTokens24h,
                cacheReadTokens24h: acc.cacheReadTokens24h
            )
        }

        let status = SourceStatus(
            id: "cloud-codex-sessions",
            name: "Codex Sessions",
            scope: .cloud,
            health: .online,
            lastSuccessAt: now,
            message: "\(quotas.count) quotas, \(candidates.count) sessions"
        )
        if isLocalFS {
            cachedCodex = CachedCodexResult(
                signatures: currentSignatures,
                cachedAt: now,
                quotas: quotas,
                models: models,
                status: status
            )
        }
        return (quotas, models, status)
    }

    private static func buildCodexQuotaWindow(
        limitId: String,
        window: RawCodexLine.RateLimitWindow,
        fallbackWindowLabel: String,
        planType: String?,
        recordedAt: Date,
        fractionalFormatter: ISO8601DateFormatter,
        standardFormatter: ISO8601DateFormatter
    ) -> CloudQuotaWindow {
        let usedFraction: Double? = window.used_percent.flatMap { pct in
            (pct.isFinite && pct >= 0) ? (pct / 100.0) : nil
        }

        let status: QuotaStatus
        if let used = usedFraction {
            if used >= 1.0 {
                status = .exhausted
            } else if used >= 0.8 {
                status = .warning
            } else {
                status = .ok
            }
        } else {
            status = .unknown
        }

        let windowLabel = formatCodexWindowMinutes(window.window_minutes, fallback: fallbackWindowLabel)
        let label: String
        if let planType {
            label = "Codex \(windowLabel) (\(planType))"
        } else {
            label = "Codex \(windowLabel)"
        }

        let resetsAt = parseCodexTimestamp(
            window.resets_at,
            fractionalFormatter: fractionalFormatter,
            standardFormatter: standardFormatter
        )

        return CloudQuotaWindow(
            id: "openai:\(limitId)",
            provider: "openai",
            limitId: limitId,
            label: label,
            windowLabel: windowLabel,
            usedFraction: usedFraction,
            status: status,
            resetsAt: resetsAt,
            recordedAt: recordedAt
        )
    }

    private static func formatCodexWindowMinutes(_ rawMinutes: Double?, fallback: String) -> String {
        guard let rawMinutes, rawMinutes.isFinite, rawMinutes > 0 else {
            return fallback
        }
        let minutes = Int(rawMinutes.rounded())
        if minutes == 300 {
            return "5 Hour"
        }
        if minutes == 10_080 {
            return "7 Day"
        }
        if minutes >= 1440 && minutes % 1440 == 0 {
            return "\(minutes / 1440) Day"
        }
        if minutes >= 60 && minutes % 60 == 0 {
            return "\(minutes / 60) Hour"
        }
        return "\(minutes) Min"
    }

    private static func parseCodexTimestamp(
        _ raw: FlexibleCodexTimestamp?,
        fractionalFormatter: ISO8601DateFormatter,
        standardFormatter: ISO8601DateFormatter
    ) -> Date? {
        guard let raw else { return nil }
        switch raw {
        case .number(let num):
            return normalizeEpochTimestamp(num)
        case .string(let str):
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if let date = fractionalFormatter.date(from: trimmed) ?? standardFormatter.date(from: trimmed) {
                return date
            }
            if let num = Double(trimmed) {
                return normalizeEpochTimestamp(num)
            }
            return nil
        }
    }

    // MARK: - 8. Passive Cloud Reachability

    private func probeCloudReachability(
        timeout: TimeInterval,
        now: Date
    ) async -> (results: [String: (displayName: String, health: SourceHealth, latencyMs: Double?)], status: SourceStatus) {
        var targets: [(id: String, name: String, url: URL)] = Self.defaultReachabilityTargets
        var seenHosts = Set(targets.compactMap { AllowlistPolicy.normalizedHost(from: $0.url) })

        let discovered = ConfigDiscovery(fileSystem: fileSystem, homeDirectory: homeDirectory).discover()
        for url in discovered.cloudBaseURLs {
            guard let host = AllowlistPolicy.normalizedHost(from: url),
                  seenHosts.insert(host).inserted else {
                continue
            }
            let id = Self.providerID(forCloudHost: host)
            let name = Self.displayName(forProviderID: id)
            targets.append((id, name, url))
        }

        let transport = self.transport

        struct ProbeResult: Sendable {
            var id: String
            var name: String
            var health: SourceHealth
            var latencyMs: Double?
        }

        var results: [String: (displayName: String, health: SourceHealth, latencyMs: Double?)] = [:]
        var onlineCount = 0
        var offlineCount = 0

        await withTaskGroup(of: ProbeResult.self) { group in
            for target in targets {
                group.addTask {
                    do {
                        let response: HTTPResponseData
                        do {
                            response = try await transport.head(url: target.url, timeout: timeout)
                        } catch {
                            response = try await transport.get(url: target.url, timeout: timeout)
                        }

                        let health: SourceHealth
                        switch response.statusCode {
                        case 200, 401, 403, 404, 405:
                            health = .online
                        case 200..<500:
                            health = .online
                        default:
                            health = .degraded
                        }
                        return ProbeResult(
                            id: target.id,
                            name: target.name,
                            health: health,
                            latencyMs: response.latencyMs
                        )
                    } catch {
                        return ProbeResult(
                            id: target.id,
                            name: target.name,
                            health: .offline,
                            latencyMs: nil
                        )
                    }
                }
            }

            for await item in group {
                results[item.id] = (item.name, item.health, item.latencyMs)
                if item.health == .online {
                    onlineCount += 1
                } else if item.health == .offline {
                    offlineCount += 1
                }
            }
        }

        let aggregateHealth: SourceHealth
        if onlineCount == targets.count {
            aggregateHealth = .online
        } else if offlineCount == targets.count {
            aggregateHealth = .offline
        } else {
            aggregateHealth = .degraded
        }

        let status = SourceStatus(
            id: "cloud-reachability",
            name: "Cloud API Reachability",
            scope: .cloud,
            health: aggregateHealth,
            lastSuccessAt: onlineCount > 0 ? now : nil,
            message: "\(onlineCount)/\(targets.count) endpoints reachable"
        )

        return (results, status)
    }

    // MARK: - Aggregation & Normalization Helpers

    private func mergeQuotas(
        ompQuotas: [CloudQuotaWindow],
        bridgeQuotas: [CloudQuotaWindow],
        codexQuotas: [CloudQuotaWindow]
    ) -> [CloudQuotaWindow] {
        var byCanonicalKey: [String: CloudQuotaWindow] = [:]

        func canonicalQuotaKey(_ q: CloudQuotaWindow) -> String {
            let provider = Self.canonicalProviderID(q.provider)
            let lowerLimit = q.limitId.lowercased()
            let lowerWindow = q.windowLabel.lowercased()
            let lowerLabel = q.label.lowercased()

            if provider == "anthropic" {
                if lowerLimit.contains("overage") || lowerLabel.contains("overage") || lowerWindow.contains("overage") {
                    return "anthropic:7d_overage"
                }
                if lowerLimit.contains("five_hour")
                    || lowerLimit == "5h"
                    || lowerLimit.hasSuffix(":5h")
                    || lowerWindow.contains("5 hour")
                    || lowerWindow == "5h" {
                    return "anthropic:5h"
                }
                if lowerLimit.contains("seven_day")
                    || lowerLimit == "7d"
                    || lowerLimit.hasSuffix(":7d")
                    || lowerWindow.contains("7 day")
                    || lowerWindow == "7d" {
                    return "anthropic:7d"
                }
            }

            if provider == "openai" {
                if lowerWindow.contains("5 hour")
                    || lowerWindow.contains("5h")
                    || lowerWindow == "5hr"
                    || lowerLabel.contains("5 hour")
                    || lowerLabel.contains("5h")
                    || lowerLimit.contains("5h")
                    || lowerLimit.contains("five_hour") {
                    return "openai:5h"
                }
                if lowerWindow.contains("7 day")
                    || lowerWindow.contains("7d")
                    || lowerWindow.contains("week")
                    || lowerLabel.contains("7 day")
                    || lowerLabel.contains("7d")
                    || lowerLabel.contains("week")
                    || lowerLimit.contains("7d")
                    || lowerLimit.contains("seven_day")
                    || lowerLimit.contains("week") {
                    return "openai:7d"
                }
            }

            return "\(provider):\(q.limitId)"
        }

        for batch in [ompQuotas, bridgeQuotas, codexQuotas] {
            for quota in batch {
                let unifiedProvider = Self.canonicalProviderID(quota.provider)
                var normalized = quota
                normalized.provider = unifiedProvider
                normalized.id = "\(unifiedProvider):\(quota.limitId)"

                let key = canonicalQuotaKey(normalized)
                if let existing = byCanonicalKey[key] {
                    let existingDate = existing.recordedAt ?? .distantPast
                    let newDate = normalized.recordedAt ?? .distantPast
                    if newDate >= existingDate {
                        byCanonicalKey[key] = normalized
                    }
                } else {
                    byCanonicalKey[key] = normalized
                }
            }
        }

        return byCanonicalKey.values.sorted { lhs, rhs in
            if lhs.provider != rhs.provider {
                return lhs.provider < rhs.provider
            }
            return lhs.limitId < rhs.limitId
        }
    }

    private func buildProviderSummaries(
        quotas: [CloudQuotaWindow],
        cloudModels: [CloudModelUsageSummary],
        reachability: [String: (displayName: String, health: SourceHealth, latencyMs: Double?)]
    ) -> [CloudProviderSummary] {
        var quotasByProvider: [String: [CloudQuotaWindow]] = [:]
        for quota in quotas {
            let provider = Self.canonicalProviderID(quota.provider)
            quotasByProvider[provider, default: []].append(quota)
        }

        var usageByProvider: [String: (requests24h: Int, tokens24h: Int64, cost24h: Double)] = [:]
        for row in cloudModels {
            let provider = Self.canonicalProviderID(row.provider)
            var current = usageByProvider[provider, default: (0, 0, 0.0)]
            current.requests24h += row.requests24h
            current.tokens24h += row.inputTokens24h + row.outputTokens24h
            current.cost24h += row.estimatedCostUSD24h
            usageByProvider[provider] = current
        }

        var canonicalReachability: [String: (displayName: String, health: SourceHealth, latencyMs: Double?)] = [:]
        for (rawKey, value) in reachability {
            canonicalReachability[Self.canonicalProviderID(rawKey)] = value
        }

        var allProviderIDs = Set(quotasByProvider.keys)
        allProviderIDs.formUnion(usageByProvider.keys)
        allProviderIDs.formUnion(canonicalReachability.keys)

        let summaries = allProviderIDs.map { providerID -> CloudProviderSummary in
            let providerQuotas = quotasByProvider[providerID] ?? []
            let usage = usageByProvider[providerID] ?? (0, 0, 0.0)

            let probeKey = Self.reachabilityKey(forProviderID: providerID)
            let probe = canonicalReachability[providerID] ?? probeKey.flatMap { canonicalReachability[$0] }

            let health: SourceHealth
            if let probe {
                if probe.health == .online && providerQuotas.contains(where: { $0.status == .exhausted }) {
                    health = .degraded
                } else {
                    health = probe.health
                }
            } else if providerQuotas.contains(where: { $0.status == .exhausted }) {
                health = .degraded
            } else if !providerQuotas.isEmpty || usage.requests24h > 0 || usage.tokens24h > 0 {
                health = .online
            } else {
                health = .unconfigured
            }

            let mappedName = Self.displayName(forProviderID: providerID)
            let name = (mappedName != providerID) ? mappedName : (probe?.displayName ?? mappedName)

            return CloudProviderSummary(
                id: providerID,
                displayName: name,
                health: health,
                reachabilityLatencyMs: probe?.latencyMs,
                quotas: providerQuotas,
                requests24h: usage.requests24h,
                tokens24h: usage.tokens24h,
                estimatedCostUSD24h: usage.cost24h
            )
        }

        return summaries.sorted { lhs, rhs in
            let lhsHasQuotas = !lhs.quotas.isEmpty
            let rhsHasQuotas = !rhs.quotas.isEmpty
            if lhsHasQuotas != rhsHasQuotas {
                return lhsHasQuotas
            }
            if lhs.requests24h != rhs.requests24h {
                return lhs.requests24h > rhs.requests24h
            }
            if lhs.tokens24h != rhs.tokens24h {
                return lhs.tokens24h > rhs.tokens24h
            }
            let nameOrder = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if nameOrder != .orderedSame {
                return nameOrder == .orderedAscending
            }
            return lhs.id < rhs.id
        }
    }

    private static func canonicalProviderID(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "claude-bridge", "anthropic":
            return "anthropic"
        case "openai-codex", "openai":
            return "openai"
        case "xai-oauth", "xai":
            return "xai"
        case "opencode-go", "opencode":
            return "opencode"
        case "antigravity-cli", "antigravity":
            return "antigravity"
        case "cursor":
            return "cursor"
        case "deepseek":
            return "deepseek"
        case "google":
            return "google"
        default:
            return lower
        }
    }

    private static func reachabilityKey(forProviderID providerID: String) -> String? {
        switch canonicalProviderID(providerID) {
        case "anthropic":
            return "anthropic"
        case "openai":
            return "openai"
        case "xai":
            return "xai"
        case "opencode":
            return "opencode"
        default:
            return nil
        }
    }

    private static func providerID(forCloudHost host: String) -> String {
        switch host {
        case "api.anthropic.com":
            return "anthropic"
        case "api.openai.com":
            return "openai"
        case "api.deepseek.com":
            return "deepseek"
        case "api.x.ai":
            return "xai"
        case "generativelanguage.googleapis.com":
            return "google"
        case "opencode.ai":
            return "opencode"
        default:
            return host
        }
    }

    private static func displayName(forProviderID id: String) -> String {
        switch canonicalProviderID(id) {
        case "anthropic":
            return "Claude (Anthropic)"
        case "openai":
            return "OpenAI & Codex"
        case "deepseek":
            return "DeepSeek"
        case "xai":
            return "xAI & Grok"
        case "google":
            return "Google Gemini"
        case "antigravity":
            return "Antigravity (Gemini & 3P)"
        case "opencode":
            return "OpenCode Go"
        case "cursor":
            return "Cursor"
        default:
            return id
        }
    }

    private func mapBridgeWindowKey(_ key: String) -> (limitId: String, label: String, windowLabel: String) {
        switch key {
        case "five_hour":
            return ("5h", "Claude 5h", "5 hours")
        case "seven_day":
            return ("7d", "Claude 7d", "7 days")
        case "seven_day_overage_included":
            return ("7d_overage", "Claude 7d Overage", "7 days (overage)")
        default:
            return (key, key, key)
        }
    }

    private func splitModelKey(_ modelKey: String, defaultProvider: String) -> (provider: String, model: String) {
        if let slashIndex = modelKey.firstIndex(of: "/") {
            let provider = String(modelKey[..<slashIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            let model = String(modelKey[modelKey.index(after: slashIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !provider.isEmpty && !model.isEmpty {
                return (provider, model)
            }
        }
        return (defaultProvider, modelKey)
    }

    private func parseOpenCodeLegacyModel(_ raw: String) -> (provider: String, model: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("opencode", "") }
        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let modelID = (json["modelID"] as? String) ?? (json["id"] as? String) ?? ""
            let providerID = (json["providerID"] as? String) ?? "opencode"
            return (providerID, modelID)
        }
        return splitModelKey(trimmed, defaultProvider: "opencode")
    }

    private func normalizeDSWorkerProvider(_ rawProvider: String, model: String) -> String {
        let lower = rawProvider.lowercased()
        if lower.isEmpty || lower == "firstparty" || lower == "first_party" {
            if model.lowercased().contains("claude") {
                return "anthropic"
            }
            return "deepseek"
        }
        return rawProvider
    }

    private func enumerateJSONLLines(in data: Data, _ body: (Data) -> Void) {
        enumerateJSONLSlices(in: data) { slice in
            body(Data(slice))
        }
    }

    private func enumerateJSONLSlices(in data: Data, _ body: (Data.SubSequence) -> Void) {
        var lineStart = data.startIndex
        while lineStart < data.endIndex {
            let lineEnd = data[lineStart...].firstIndex(of: 0x0A) ?? data.endIndex
            var slice = data[lineStart..<lineEnd]
            if slice.last == 0x0D {
                slice = slice.dropLast()
            }
            lineStart = (lineEnd < data.endIndex) ? data.index(after: lineEnd) : data.endIndex
            guard !slice.isEmpty else { continue }
            body(slice)
        }
    }

    @inline(__always)
    private static func sliceContainsASCIIBytes(_ slice: Data.SubSequence, needle: [UInt8]) -> Bool {
        let needleCount = needle.count
        guard needleCount > 0 else { return true }
        guard slice.count >= needleCount else { return false }

        return slice.withUnsafeBytes { rawBuffer -> Bool in
            guard let base = rawBuffer.baseAddress else {
                return false
            }
            return needle.withUnsafeBytes { needleBuffer -> Bool in
                guard let needleBase = needleBuffer.baseAddress else {
                    return false
                }
                return Darwin.memmem(base, rawBuffer.count, needleBase, needleCount) != nil
            }
        }
    }

    private func fileSignature(atPath path: String, includeWAL: Bool = false) -> FileSignature {
        let mtime = fileSystem.modificationDate(atPath: path)
        let size = fileSystem.fileSize(atPath: path)
        if includeWAL {
            let walPath = path + "-wal"
            if fileSystem.fileExists(atPath: walPath) {
                return FileSignature(
                    mtime: mtime,
                    size: size,
                    walMtime: fileSystem.modificationDate(atPath: walPath),
                    walSize: fileSystem.fileSize(atPath: walPath)
                )
            }
        }
        return FileSignature(mtime: mtime, size: size, walMtime: nil, walSize: nil)
    }

    private func isCacheFresh(_ cachedAt: Date, now: Date) -> Bool {
        let elapsed = now.timeIntervalSince(cachedAt)
        return elapsed >= 0 && elapsed < Self.sourceCacheTTLSeconds
    }

    private func homePath(_ relative: String) -> String {
        URL(fileURLWithPath: homeDirectory, isDirectory: true)
            .appendingPathComponent(relative, isDirectory: false)
            .path
    }
}
