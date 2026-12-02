import Foundation

public actor RemoteFleetCollector: TelemetryCollector {
    public typealias Output = RemoteTelemetry

    private let transport: any HTTPTransport
    private let fileSystem: any FileSystemReading
    private let homeDirectory: String
    private let configDiscovery: ConfigDiscovery

    private struct CachedOverview {
        let fleetMode: String?
        let gpuSummary: FleetSummaryStats?
        let overviewHostsFallback: [RemoteHostGPUSummary]
        let activeModels: [RemoteActiveModel]
        let requests24h: Int
        let requests7d: Int
        let inputTokens24h: Int64
        let outputTokens24h: Int64
        let successRatePct: Double?
        let gatewayCachedRatioPct: Double?
        let alertsCount: Int
    }

    private struct CachedUsage {
        let requests24h: Int
        let inputTokens24h: Int64
        let outputTokens24h: Int64
        let successRatePct: Double?
        let usageByModel24h: [RemoteModelUsageRow]
        let sidecarUsage24h: [RemoteSidecarUsageRow]
    }

    private struct CachedRouting {
        let lanes: [RemoteLaneStatus]
    }

    private var pollCount: Int = 0
    private var cachedHosts: [RemoteHostGPUSummary] = []
    private var lastNodesSuccessAt: Date?
    private var cachedOverview: CachedOverview?
    private var cachedUsage: CachedUsage?
    private var cachedRouting: CachedRouting?
    private var cachedDirectNodes: [String: RemoteServerNodeStatus] = [:]
    private var cachedDirectSources: [String: SourceStatus] = [:]
    private var lastDashboardSuccessAt: Date?

    public init(
        transport: any HTTPTransport = URLSessionHTTPTransport(),
        fileSystem: any FileSystemReading = LocalFileSystemReader(),
        homeDirectory: String = NSHomeDirectory()
    ) {
        self.transport = transport
        self.fileSystem = fileSystem
        self.homeDirectory = homeDirectory
        self.configDiscovery = ConfigDiscovery(fileSystem: fileSystem, homeDirectory: homeDirectory)
    }

    public func collect(config: AppConfig, now: Date) async -> (RemoteTelemetry, [SourceStatus]) {
        await collect(config: config, now: now, forceNodesRefresh: false, menuBarOnly: false)
    }

    public func collect(
        config: AppConfig,
        now: Date,
        forceNodesRefresh: Bool,
        menuBarOnly: Bool = false
    ) async -> (RemoteTelemetry, [SourceStatus]) {
        guard config.enableRemoteFleet else {
            let status = SourceStatus(
                id: "remote-fleet",
                name: "Remote Fleet",
                scope: .remote,
                health: .unconfigured,
                message: "Disabled in settings"
            )
            return (.empty, [status])
        }

        pollCount += 1
        let lightweightPoll = menuBarOnly && !forceNodesRefresh
        let shouldPollNodes: Bool
        if lightweightPoll {
            shouldPollNodes = cachedHosts.isEmpty
        } else {
            shouldPollNodes = (pollCount == 1) || forceNodesRefresh || (pollCount % 3 == 0)
        }

        let baseTimeout = config.requestTimeoutSeconds
        let overviewTimeout = min(max(baseTimeout * 4.0, 12.0), 20.0)
        let usageTimeout = min(max(baseTimeout * 2.5, 8.0), 15.0)
        let routingTimeout = min(max(baseTimeout * 2.0, 6.0), 12.0)
        let nodesTimeout = min(max(baseTimeout * 3.0, 10.0), 15.0)
        let directTimeout = min(max(baseTimeout * 1.5, 4.0), 8.0)

        let builtInKeys = builtInCanonicalHostPortKeys(config: config)
        let discovered = configDiscovery.discover(
            excludingCanonicalKeys: builtInKeys,
            additionalAllowedHosts: config.customAllowedHosts()
        )

        async let fleetResult = pollFleetDashboard(
            baseURLString: config.fleetDashboardURL,
            shouldPollNodes: shouldPollNodes,
            skipDetailedEndpoints: lightweightPoll,
            overviewTimeout: overviewTimeout,
            usageTimeout: usageTimeout,
            routingTimeout: routingTimeout,
            nodesTimeout: nodesTimeout,
            now: now
        )
        async let directResult = pollDirectAndDiscoveredNodes(
            config: config,
            discoveredRemoteURLs: discovered.remoteOpenAIBaseURLs,
            timeout: directTimeout,
            now: now,
            menuBarOnly: lightweightPoll
        )

        let fleet = await fleetResult
        let direct = await directResult

        if let nodes = fleet.freshHosts {
            cachedHosts = nodes
            lastNodesSuccessAt = now
        }

        let baseHosts: [RemoteHostGPUSummary]
        if !cachedHosts.isEmpty {
            baseHosts = cachedHosts
        } else if !fleet.overviewHostsFallback.isEmpty {
            baseHosts = fleet.overviewHostsFallback
        } else {
            baseHosts = []
        }

        var seenHostKeys = Set(baseHosts.map { $0.host.lowercased() })
        var addedPromHosts: [RemoteHostGPUSummary] = []
        for promHost in direct.prometheusHosts {
            let key = promHost.host.lowercased()
            if seenHostKeys.insert(key).inserted {
                addedPromHosts.append(promHost)
            }
        }
        let resolvedHosts = baseHosts + addedPromHosts

        let totalGPUs: Int
        let totalVRAMUsedMiB: Double
        let totalVRAMTotalMiB: Double
        let totalPowerDrawW: Double
        let totalPowerCapW: Double
        let maxTempC: Double

        if let summary = fleet.gpuSummary, summary.totalGPUs > 0 || resolvedHosts.isEmpty {
            totalGPUs = summary.totalGPUs + addedPromHosts.reduce(0) { $0 + $1.gpuCount }
            totalVRAMUsedMiB = summary.vramUsedMiB + addedPromHosts.reduce(0) { $0 + $1.vramUsedMiB }
            totalVRAMTotalMiB = summary.vramTotalMiB + addedPromHosts.reduce(0) { $0 + $1.vramTotalMiB }
            totalPowerDrawW = summary.powerDrawW + addedPromHosts.reduce(0) { $0 + $1.powerDrawW }
            totalPowerCapW = summary.powerCapW + addedPromHosts.reduce(0) { $0 + $1.powerCapW }
            maxTempC = max(summary.maxTempC, addedPromHosts.map(\.maxTempC).max() ?? 0)
        } else {
            totalGPUs = resolvedHosts.reduce(0) { $0 + $1.gpuCount }
            totalVRAMUsedMiB = resolvedHosts.reduce(0) { $0 + $1.vramUsedMiB }
            totalVRAMTotalMiB = resolvedHosts.reduce(0) { $0 + $1.vramTotalMiB }
            totalPowerDrawW = resolvedHosts.reduce(0) { $0 + $1.powerDrawW }
            totalPowerCapW = resolvedHosts.reduce(0) { $0 + $1.powerCapW }
            maxTempC = resolvedHosts.map(\.maxTempC).max() ?? 0
        }

        let telemetry = RemoteTelemetry(
            fleetMode: fleet.fleetMode,
            totalGPUs: totalGPUs,
            totalVRAMUsedMiB: totalVRAMUsedMiB,
            totalVRAMTotalMiB: totalVRAMTotalMiB,
            totalPowerDrawW: totalPowerDrawW,
            totalPowerCapW: totalPowerCapW,
            maxTempC: maxTempC,
            hosts: resolvedHosts,
            activeModels: fleet.activeModels,
            lanes: fleet.lanes,
            requests24h: fleet.requests24h,
            requests7d: fleet.requests7d,
            inputTokens24h: fleet.inputTokens24h,
            outputTokens24h: fleet.outputTokens24h,
            successRatePct: fleet.successRatePct,
            gatewayCachedRatioPct: fleet.gatewayCachedRatioPct,
            usageByModel24h: fleet.usageByModel24h,
            sidecarUsage24h: fleet.sidecarUsage24h,
            directNodes: direct.nodes + fleet.customDashboardNodes,
            alertsCount: fleet.alertsCount
        )

        var sources: [SourceStatus] = []
        sources.append(contentsOf: fleet.sources)
        sources.append(contentsOf: direct.sources)
        return (telemetry, sources)
    }

    // MARK: - Fleet Dashboard Polling

    private struct FleetSummaryStats {
        let totalGPUs: Int
        let vramUsedMiB: Double
        let vramTotalMiB: Double
        let powerDrawW: Double
        let powerCapW: Double
        let maxTempC: Double
    }

    private struct FleetPollResult {
        var fleetMode: String?
        var gpuSummary: FleetSummaryStats?
        var overviewHostsFallback: [RemoteHostGPUSummary] = []
        var freshHosts: [RemoteHostGPUSummary]?
        var activeModels: [RemoteActiveModel] = []
        var lanes: [RemoteLaneStatus] = []
        var requests24h: Int = 0
        var requests7d: Int = 0
        var inputTokens24h: Int64 = 0
        var outputTokens24h: Int64 = 0
        var successRatePct: Double?
        var gatewayCachedRatioPct: Double?
        var usageByModel24h: [RemoteModelUsageRow] = []
        var sidecarUsage24h: [RemoteSidecarUsageRow] = []
        var customDashboardNodes: [RemoteServerNodeStatus] = []
        var alertsCount: Int = 0
        var sources: [SourceStatus] = []
    }

    private func pollFleetDashboard(
        baseURLString: String,
        shouldPollNodes: Bool,
        skipDetailedEndpoints: Bool,
        overviewTimeout: TimeInterval,
        usageTimeout: TimeInterval,
        routingTimeout: TimeInterval,
        nodesTimeout: TimeInterval,
        now: Date
    ) async -> FleetPollResult {
        let trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return FleetPollResult(sources: [
                SourceStatus(
                    id: "fleet-dashboard",
                    name: "Fleet Dashboard",
                    scope: .remote,
                    health: .unconfigured,
                    message: "No fleet dashboard URL configured"
                )
            ])
        }

        guard let baseURL = URL(string: trimmed),
              let overviewURL = Self.endpointURL(baseURL: baseURL, path: "/api/overview"),
              let usageURL = Self.endpointURL(baseURL: baseURL, path: "/api/usage", queryItems: [URLQueryItem(name: "window", value: "24h")]),
              let routingURL = Self.endpointURL(baseURL: baseURL, path: "/api/routing"),
              let nodesURL = Self.endpointURL(baseURL: baseURL, path: "/api/nodes") else {
            return FleetPollResult(sources: [
                SourceStatus(
                    id: "fleet-dashboard",
                    name: "Fleet Dashboard",
                    scope: .remote,
                    health: .offline,
                    message: "Invalid fleet dashboard URL"
                )
            ])
        }

        async let overviewOutcome = fetchResponse(url: overviewURL, timeout: overviewTimeout)
        async let usageOutcome: Result<HTTPResponseData, Error>? = skipDetailedEndpoints
            ? nil
            : fetchResponse(url: usageURL, timeout: usageTimeout)
        async let routingOutcome: Result<HTTPResponseData, Error>? = skipDetailedEndpoints
            ? nil
            : fetchResponse(url: routingURL, timeout: routingTimeout)
        async let nodesOutcome: Result<HTTPResponseData, Error>? = shouldPollNodes
            ? fetchResponse(url: nodesURL, timeout: nodesTimeout)
            : nil

        let overviewRes = await overviewOutcome
        let usageRes = await usageOutcome
        let routingRes = await routingOutcome
        let nodesRes = await nodesOutcome

        var result = FleetPollResult()
        var subFailures: [String] = []
        var anySubSuccess = false
        var usedCachedFallback = false
        var latencies: [Double] = []

        // Parse /api/overview
        switch overviewRes {
        case .success(let response):
            latencies.append(response.latencyMs)
            if response.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any] {
                anySubSuccess = true
                result.fleetMode = json["mode"] as? String
                result.activeModels = Self.parseOverviewActiveModels(json["active_models"])
                if let totals = json["totals"] as? [String: Any] {
                    result.requests24h = Self.intValue(totals["requests_24h"]) ?? 0
                    result.requests7d = Self.intValue(totals["requests_7d"]) ?? 0
                    result.inputTokens24h = Self.int64Value(totals["input_tokens"]) ?? 0
                    result.outputTokens24h = Self.int64Value(totals["output_tokens"]) ?? 0
                    result.successRatePct = Self.doubleValue(totals["success_rate_pct"])
                }
                if let gpuSummary = json["gpu_summary"] as? [String: Any] {
                    result.gpuSummary = FleetSummaryStats(
                        totalGPUs: Self.intValue(gpuSummary["total_gpus"]) ?? 0,
                        vramUsedMiB: Self.doubleValue(gpuSummary["vram_used_mib"]) ?? 0,
                        vramTotalMiB: Self.doubleValue(gpuSummary["vram_total_mib"]) ?? 0,
                        powerDrawW: Self.doubleValue(gpuSummary["power_draw_w"]) ?? 0,
                        powerCapW: Self.doubleValue(gpuSummary["power_cap_w"]) ?? 0,
                        maxTempC: Self.doubleValue(gpuSummary["max_temp_c"]) ?? 0
                    )
                    result.overviewHostsFallback = Self.parseOverviewByHost(gpuSummary["by_host"])
                }
                if let cacheSummary = json["cache_summary"] as? [String: Any] {
                    result.gatewayCachedRatioPct = Self.doubleValue(cacheSummary["gateway_cached_ratio_pct"])
                }
                if let alerts = json["alerts_count"] as? [String: Any] {
                    result.alertsCount = Self.intValue(alerts["total"]) ?? 0
                }
                cachedOverview = CachedOverview(
                    fleetMode: result.fleetMode,
                    gpuSummary: result.gpuSummary,
                    overviewHostsFallback: result.overviewHostsFallback,
                    activeModels: result.activeModels,
                    requests24h: result.requests24h,
                    requests7d: result.requests7d,
                    inputTokens24h: result.inputTokens24h,
                    outputTokens24h: result.outputTokens24h,
                    successRatePct: result.successRatePct,
                    gatewayCachedRatioPct: result.gatewayCachedRatioPct,
                    alertsCount: result.alertsCount
                )
            } else {
                let msg = response.statusCode == 200
                    ? "Malformed /api/overview JSON"
                    : "/api/overview HTTP \(response.statusCode)"
                subFailures.append(msg)
                if let cached = cachedOverview {
                    usedCachedFallback = true
                    result.fleetMode = cached.fleetMode
                    result.gpuSummary = cached.gpuSummary
                    result.overviewHostsFallback = cached.overviewHostsFallback
                    result.activeModels = cached.activeModels
                    result.requests24h = cached.requests24h
                    result.requests7d = cached.requests7d
                    result.inputTokens24h = cached.inputTokens24h
                    result.outputTokens24h = cached.outputTokens24h
                    result.successRatePct = cached.successRatePct
                    result.gatewayCachedRatioPct = cached.gatewayCachedRatioPct
                    result.alertsCount = cached.alertsCount
                }
            }
        case .failure(let error):
            subFailures.append("overview: \(Self.conciseError(error))")
            if let cached = cachedOverview {
                usedCachedFallback = true
                result.fleetMode = cached.fleetMode
                result.gpuSummary = cached.gpuSummary
                result.overviewHostsFallback = cached.overviewHostsFallback
                result.activeModels = cached.activeModels
                result.requests24h = cached.requests24h
                result.requests7d = cached.requests7d
                result.inputTokens24h = cached.inputTokens24h
                result.outputTokens24h = cached.outputTokens24h
                result.successRatePct = cached.successRatePct
                result.gatewayCachedRatioPct = cached.gatewayCachedRatioPct
                result.alertsCount = cached.alertsCount
            }
        }

        // Parse /api/usage?window=24h (or reuse cached usage in lightweight menuBarOnly mode)
        if let usageRes {
            switch usageRes {
            case .success(let response):
                latencies.append(response.latencyMs)
                if response.statusCode == 200,
                   let json = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any] {
                    anySubSuccess = true
                    let summary = json["summary"] as? [String: Any]
                    let summaryRequests = summary.flatMap { Self.intValue($0["total_requests"]) } ?? 0
                    let summaryInput = summary.flatMap { Self.int64Value($0["prompt_tokens"]) } ?? 0
                    let summaryOutput = summary.flatMap { Self.int64Value($0["completion_tokens"]) } ?? 0
                    let summarySuccessRate = summary.flatMap { Self.doubleValue($0["success_rate_pct"]) }

                    if result.requests24h == 0 {
                        result.requests24h = summaryRequests
                    }
                    if result.inputTokens24h == 0 {
                        result.inputTokens24h = summaryInput
                    }
                    if result.outputTokens24h == 0 {
                        result.outputTokens24h = summaryOutput
                    }
                    if result.successRatePct == nil {
                        result.successRatePct = summarySuccessRate
                    }
                    result.usageByModel24h = Self.parseUsageByModel(json["by_model"])
                    result.sidecarUsage24h = Self.parseSidecarUsage(json["sidecar_usage"])

                    cachedUsage = CachedUsage(
                        requests24h: summaryRequests,
                        inputTokens24h: summaryInput,
                        outputTokens24h: summaryOutput,
                        successRatePct: summarySuccessRate,
                        usageByModel24h: result.usageByModel24h,
                        sidecarUsage24h: result.sidecarUsage24h
                    )
                } else {
                    let msg = response.statusCode == 200
                        ? "Malformed /api/usage JSON"
                        : "/api/usage HTTP \(response.statusCode)"
                    subFailures.append(msg)
                    if let cached = cachedUsage {
                        usedCachedFallback = true
                        if result.requests24h == 0 {
                            result.requests24h = cached.requests24h
                        }
                        if result.inputTokens24h == 0 {
                            result.inputTokens24h = cached.inputTokens24h
                        }
                        if result.outputTokens24h == 0 {
                            result.outputTokens24h = cached.outputTokens24h
                        }
                        if result.successRatePct == nil {
                            result.successRatePct = cached.successRatePct
                        }
                        result.usageByModel24h = cached.usageByModel24h
                        result.sidecarUsage24h = cached.sidecarUsage24h
                    }
                }
            case .failure(let error):
                subFailures.append("usage: \(Self.conciseError(error))")
                if let cached = cachedUsage {
                    usedCachedFallback = true
                    if result.requests24h == 0 {
                        result.requests24h = cached.requests24h
                    }
                    if result.inputTokens24h == 0 {
                        result.inputTokens24h = cached.inputTokens24h
                    }
                    if result.outputTokens24h == 0 {
                        result.outputTokens24h = cached.outputTokens24h
                    }
                    if result.successRatePct == nil {
                        result.successRatePct = cached.successRatePct
                    }
                    result.usageByModel24h = cached.usageByModel24h
                    result.sidecarUsage24h = cached.sidecarUsage24h
                }
            }
        } else if let cached = cachedUsage {
            if result.requests24h == 0 {
                result.requests24h = cached.requests24h
            }
            if result.inputTokens24h == 0 {
                result.inputTokens24h = cached.inputTokens24h
            }
            if result.outputTokens24h == 0 {
                result.outputTokens24h = cached.outputTokens24h
            }
            if result.successRatePct == nil {
                result.successRatePct = cached.successRatePct
            }
            result.usageByModel24h = cached.usageByModel24h
            result.sidecarUsage24h = cached.sidecarUsage24h
        }

        // Parse /api/routing (or reuse cached routing in lightweight menuBarOnly mode)
        if let routingRes {
            switch routingRes {
            case .success(let response):
                latencies.append(response.latencyMs)
                if response.statusCode == 200,
                   let json = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any] {
                    anySubSuccess = true
                    result.lanes = Self.parseRoutingLanes(json["lanes"])
                    cachedRouting = CachedRouting(lanes: result.lanes)
                } else {
                    let msg = response.statusCode == 200
                        ? "Malformed /api/routing JSON"
                        : "/api/routing HTTP \(response.statusCode)"
                    subFailures.append(msg)
                    if let cached = cachedRouting {
                        usedCachedFallback = true
                        result.lanes = cached.lanes
                    }
                }
            case .failure(let error):
                subFailures.append("routing: \(Self.conciseError(error))")
                if let cached = cachedRouting {
                    usedCachedFallback = true
                    result.lanes = cached.lanes
                }
            }
        } else if let cached = cachedRouting {
            result.lanes = cached.lanes
        }

        // Parse /api/nodes (when polled) or emit cached nodes status before finalizing dashboard health
        var nodesSucceeded = false
        let nodesSource: SourceStatus
        if let nodesRes {
            switch nodesRes {
            case .success(let response):
                if response.statusCode == 200,
                   let json = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any],
                   let nodes = Self.parseNodes(json["nodes"]) {
                    nodesSucceeded = true
                    latencies.append(response.latencyMs)
                    result.freshHosts = nodes
                    nodesSource = SourceStatus(
                        id: "fleet-nodes",
                        name: "Fleet GPU Nodes",
                        scope: .remote,
                        health: .online,
                        latencyMs: response.latencyMs,
                        lastSuccessAt: now,
                        message: "\(nodes.count) hosts"
                    )
                } else {
                    let msg = response.statusCode == 200
                        ? "Malformed /api/nodes JSON"
                        : "/api/nodes HTTP \(response.statusCode)"
                    let health: SourceHealth = cachedHosts.isEmpty ? .offline : .degraded
                    let suffix = cachedHosts.isEmpty ? "" : " (using cached hosts)"
                    nodesSource = SourceStatus(
                        id: "fleet-nodes",
                        name: "Fleet GPU Nodes",
                        scope: .remote,
                        health: health,
                        latencyMs: response.latencyMs,
                        lastSuccessAt: lastNodesSuccessAt,
                        message: "\(msg)\(suffix)"
                    )
                }
            case .failure(let error):
                let detail = Self.conciseError(error)
                let health: SourceHealth = cachedHosts.isEmpty ? .offline : .degraded
                let suffix = cachedHosts.isEmpty ? "" : " (cached \(cachedHosts.count) hosts)"
                nodesSource = SourceStatus(
                    id: "fleet-nodes",
                    name: "Fleet GPU Nodes",
                    scope: .remote,
                    health: health,
                    lastSuccessAt: lastNodesSuccessAt,
                    message: "\(detail)\(suffix)"
                )
            }
        } else {
            let health: SourceHealth = cachedHosts.isEmpty ? .degraded : .online
            let message = cachedHosts.isEmpty
                ? "Awaiting next nodes refresh"
                : "Cached (\(cachedHosts.count) hosts)"
            nodesSource = SourceStatus(
                id: "fleet-nodes",
                name: "Fleet GPU Nodes",
                scope: .remote,
                health: health,
                lastSuccessAt: lastNodesSuccessAt,
                message: message
            )
        }

        if anySubSuccess || nodesSucceeded {
            lastDashboardSuccessAt = now
        }

        let dashboardAvgLatency: Double? = latencies.isEmpty
            ? nil
            : latencies.reduce(0, +) / Double(latencies.count)

        let dashboardHealth: SourceHealth
        let dashboardMessage: String?
        if anySubSuccess && subFailures.isEmpty {
            dashboardHealth = .online
            dashboardMessage = "\(result.activeModels.count) active models"
        } else if anySubSuccess || usedCachedFallback || nodesSucceeded {
            dashboardHealth = .degraded
            let baseMessage = subFailures.joined(separator: "; ")
            if usedCachedFallback {
                dashboardMessage = "\(baseMessage) (using cached data)"
            } else if !anySubSuccess && nodesSucceeded {
                dashboardMessage = baseMessage.isEmpty ? "Nodes online" : "\(baseMessage) (nodes online)"
            } else {
                dashboardMessage = baseMessage
            }
        } else {
            dashboardHealth = .offline
            dashboardMessage = subFailures.first ?? "Unreachable"
        }

        result.sources.append(
            SourceStatus(
                id: "fleet-dashboard",
                name: "Fleet Dashboard",
                scope: .remote,
                health: dashboardHealth,
                latencyMs: dashboardAvgLatency,
                lastSuccessAt: (anySubSuccess || nodesSucceeded) ? now : (usedCachedFallback ? lastDashboardSuccessAt : nil),
                message: dashboardMessage
            )
        )
        result.sources.append(nodesSource)

        return result
    }

    // MARK: - Direct, Discovered & Custom Endpoints

    private enum DirectTargetKind: Sendable {
        case gateway
        case vllm
        case ollama
        case prometheusGPU
        case speaches
        case hermesDashboard
        case openAICompatible
        case discoveredOpenAI
        case customFleetDashboard
        case healthJSON
    }

    private struct DirectTarget: Sendable {
        let id: String
        let name: String
        let baseURLString: String
        let kind: DirectTargetKind
    }

    private struct DirectProbeOutput: Sendable {
        let node: RemoteServerNodeStatus
        let source: SourceStatus
        let gpuHosts: [RemoteHostGPUSummary]
    }

    private func pollDirectAndDiscoveredNodes(
        config: AppConfig,
        discoveredRemoteURLs: [URL],
        timeout: TimeInterval,
        now: Date,
        menuBarOnly: Bool
    ) async -> (nodes: [RemoteServerNodeStatus], sources: [SourceStatus], prometheusHosts: [RemoteHostGPUSummary]) {
        var targets: [DirectTarget] = []
        var seenKeys = builtInCanonicalHostPortKeys(config: config)
        for endpoint in config.customEndpoints where endpoint.enabled {
            let trimmedURL = endpoint.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedURL.isEmpty else { continue }
            if let url = URL(string: trimmedURL),
               let key = AllowlistPolicy.canonicalHostPortKey(for: url) {
                seenKeys.insert(key)
            }
            let kind: DirectTargetKind
            switch endpoint.kind {
            case .fleetDashboard:
                kind = .customFleetDashboard
            case .gateway:
                kind = .gateway
            case .openAICompatible:
                kind = .openAICompatible
            case .ollama:
                kind = .ollama
            case .vllm:
                kind = .vllm
            case .prometheusGPU:
                kind = .prometheusGPU
            case .hermesDashboard:
                kind = .hermesDashboard
            case .healthJSON:
                kind = .healthJSON
            }
            targets.append(
                DirectTarget(
                    id: "custom-\(endpoint.id.uuidString)",
                    name: endpoint.name,
                    baseURLString: trimmedURL,
                    kind: kind
                )
            )
        }

        for url in discoveredRemoteURLs {
            if let key = AllowlistPolicy.canonicalHostPortKey(for: url) {
                guard seenKeys.insert(key).inserted else { continue }
            }
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let host = components?.host ?? url.host ?? "remote"
            let port = components?.port ?? (components?.scheme?.lowercased() == "https" ? 443 : 80)
            targets.append(
                DirectTarget(
                    id: "discovered-\(AllowlistPolicy.canonicalHost(for: host))-\(port)",
                    name: "\(host):\(port)",
                    baseURLString: url.absoluteString,
                    kind: .discoveredOpenAI
                )
            )
        }

        let validTargetIDs = Set(targets.map(\.id))
        cachedDirectNodes = cachedDirectNodes.filter { validTargetIDs.contains($0.key) }
        cachedDirectSources = cachedDirectSources.filter { validTargetIDs.contains($0.key) }

        var indexed: [(Int, DirectProbeOutput)] = []
        indexed.reserveCapacity(targets.count)
        var targetsToProbe: [(Int, DirectTarget)] = []
        targetsToProbe.reserveCapacity(targets.count)

        for (index, target) in targets.enumerated() {
            if menuBarOnly && target.kind != .prometheusGPU && target.kind != .customFleetDashboard {
                if let cachedNode = cachedDirectNodes[target.id],
                   let cachedSource = cachedDirectSources[target.id] {
                    indexed.append((index, DirectProbeOutput(node: cachedNode, source: cachedSource, gpuHosts: [])))
                }
                continue
            }
            targetsToProbe.append((index, target))
        }

        await withTaskGroup(of: (Int, String, DirectProbeOutput).self) { group in
            for (index, target) in targetsToProbe {
                group.addTask {
                    let output = await self.probeDirectTarget(target, timeout: timeout, now: now)
                    return (index, target.id, output)
                }
            }

            for await (index, targetID, output) in group {
                cachedDirectNodes[targetID] = output.node
                cachedDirectSources[targetID] = output.source
                indexed.append((index, output))
            }
        }

        indexed.sort { $0.0 < $1.0 }
        let nodes = indexed.map(\.1.node)
        let sources = indexed.map(\.1.source)
        let promHosts = indexed.flatMap(\.1.gpuHosts)
        return (nodes, sources, promHosts)
    }

    private func probeDirectTarget(
        _ target: DirectTarget,
        timeout: TimeInterval,
        now: Date
    ) async -> DirectProbeOutput {
        guard let baseURL = URL(string: target.baseURLString) else {
            let node = RemoteServerNodeStatus(
                id: target.id,
                name: target.name,
                baseURL: target.baseURLString,
                health: .offline,
                detail: "Invalid URL"
            )
            let source = SourceStatus(
                id: target.id,
                name: target.name,
                scope: .remote,
                health: .offline,
                message: "Invalid URL"
            )
            return DirectProbeOutput(node: node, source: source, gpuHosts: [])
        }

        switch target.kind {
        case .gateway:
            let (node, source) = await probeGateway(target: target, baseURL: baseURL, timeout: timeout, now: now)
            return DirectProbeOutput(node: node, source: source, gpuHosts: [])
        case .vllm:
            let (node, source) = await probeVLLM(target: target, baseURL: baseURL, timeout: timeout, now: now)
            return DirectProbeOutput(node: node, source: source, gpuHosts: [])
        case .ollama:
            let (node, source) = await probeRemoteOllama(target: target, baseURL: baseURL, timeout: timeout, now: now)
            return DirectProbeOutput(node: node, source: source, gpuHosts: [])
        case .prometheusGPU:
            return await probePrometheusGPU(target: target, baseURL: baseURL, timeout: timeout, now: now)
        case .speaches:
            let (node, source) = await probeSimpleHealth(target: target, baseURL: baseURL, path: "/health", timeout: timeout, now: now)
            return DirectProbeOutput(node: node, source: source, gpuHosts: [])
        case .hermesDashboard:
            let (node, source) = await probeHermesHealth(target: target, baseURL: baseURL, timeout: timeout, now: now)
            return DirectProbeOutput(node: node, source: source, gpuHosts: [])
        case .openAICompatible:
            let (node, source) = await probeOpenAIModels(target: target, baseURL: baseURL, timeout: timeout, now: now)
            return DirectProbeOutput(node: node, source: source, gpuHosts: [])
        case .discoveredOpenAI:
            let (node, source) = await probeDiscoveredOpenAI(target: target, baseURL: baseURL, timeout: timeout, now: now)
            return DirectProbeOutput(node: node, source: source, gpuHosts: [])
        case .customFleetDashboard:
            let (node, source) = await probeCustomFleetDashboard(target: target, baseURL: baseURL, timeout: timeout, now: now)
            return DirectProbeOutput(node: node, source: source, gpuHosts: [])
        case .healthJSON:
            let (node, source) = await probeSimpleHealth(target: target, baseURL: baseURL, path: "/health", timeout: timeout, now: now)
            return DirectProbeOutput(node: node, source: source, gpuHosts: [])
        }
    }

    private func probeGateway(
        target: DirectTarget,
        baseURL: URL,
        timeout: TimeInterval,
        now: Date
    ) async -> (RemoteServerNodeStatus, SourceStatus) {
        guard let engineURL = Self.endpointURL(baseURL: baseURL, path: "/engine"),
              let modelsURL = Self.openAIModelsURL(from: baseURL) else {
            return invalidURLResult(target: target)
        }

        async let engineRes = fetchResponse(url: engineURL, timeout: timeout)
        async let modelsRes = fetchResponse(url: modelsURL, timeout: timeout)
        let engineOutcome = await engineRes
        let modelsOutcome = await modelsRes

        var latencies: [Double] = []
        var loadedModels: [String] = []
        var details: [String] = []
        var healthyCount = 0
        var sawInvalidJSON200 = false
        var errors: [String] = []

        switch engineOutcome {
        case .success(let resp):
            latencies.append(resp.latencyMs)
            if resp.statusCode == 200 {
                if let json = try? JSONSerialization.jsonObject(with: resp.data) as? [String: Any] {
                    healthyCount += 1
                    if let status = json["status"] as? String {
                        details.append("engine: \(status)")
                    } else if let backend = json["backend"] as? String {
                        details.append("backend: \(backend)")
                    }
                    if let model = json["model"] as? String, !model.isEmpty {
                        loadedModels.append(model)
                    }
                } else {
                    sawInvalidJSON200 = true
                    errors.append("/engine: Invalid JSON response")
                }
            } else {
                errors.append("/engine HTTP \(resp.statusCode)")
            }
        case .failure(let error):
            errors.append("/engine: \(Self.conciseError(error))")
        }

        switch modelsOutcome {
        case .success(let resp):
            latencies.append(resp.latencyMs)
            if resp.statusCode == 200 {
                if let ids = Self.parseOpenAIModelIDs(data: resp.data) {
                    healthyCount += 1
                    for id in ids where !loadedModels.contains(id) {
                        loadedModels.append(id)
                    }
                } else {
                    sawInvalidJSON200 = true
                    errors.append("/v1/models: Invalid JSON response")
                }
            } else if resp.statusCode == 401 || resp.statusCode == 403 {
                healthyCount += 1
                details.append("models auth required")
            } else {
                errors.append("/v1/models HTTP \(resp.statusCode)")
            }
        case .failure(let error):
            errors.append("/v1/models: \(Self.conciseError(error))")
        }

        let health: SourceHealth = (healthyCount == 2)
            ? .online
            : ((healthyCount == 1 || sawInvalidJSON200) ? .degraded : .offline)
        let avgLatency = latencies.isEmpty ? nil : latencies.reduce(0, +) / Double(latencies.count)
        let detail = errors.isEmpty
            ? (details.isEmpty ? "\(loadedModels.count) models" : details.joined(separator: " · "))
            : errors.joined(separator: "; ")

        let node = RemoteServerNodeStatus(
            id: target.id,
            name: target.name,
            baseURL: target.baseURLString,
            health: health,
            latencyMs: avgLatency,
            detail: detail,
            loadedModels: loadedModels
        )
        let source = SourceStatus(
            id: target.id,
            name: target.name,
            scope: .remote,
            health: health,
            latencyMs: avgLatency,
            lastSuccessAt: (health == .online || health == .degraded) ? now : nil,
            message: detail
        )
        return (node, source)
    }

    private func probeVLLM(
        target: DirectTarget,
        baseURL: URL,
        timeout: TimeInterval,
        now: Date
    ) async -> (RemoteServerNodeStatus, SourceStatus) {
        guard let healthURL = Self.endpointURL(baseURL: baseURL, path: "/health"),
              let metricsURL = Self.endpointURL(baseURL: baseURL, path: "/metrics") else {
            return invalidURLResult(target: target)
        }

        async let healthRes = fetchResponse(url: healthURL, timeout: timeout)
        async let metricsRes = fetchResponse(url: metricsURL, timeout: timeout)
        let healthOutcome = await healthRes
        let metricsOutcome = await metricsRes

        var latencies: [Double] = []
        var healthOK = false
        var metricsOK = false
        var errors: [String] = []

        var kvCacheUsagePct: Double?
        var requestsRunning: Int?
        var requestsWaiting: Int?

        switch healthOutcome {
        case .success(let resp):
            latencies.append(resp.latencyMs)
            if resp.statusCode == 200 {
                healthOK = true
            } else {
                errors.append("/health HTTP \(resp.statusCode)")
            }
        case .failure(let error):
            errors.append("/health: \(Self.conciseError(error))")
        }

        switch metricsOutcome {
        case .success(let resp):
            latencies.append(resp.latencyMs)
            if resp.statusCode == 200 {
                metricsOK = true
                let text = String(decoding: resp.data, as: UTF8.self)
                let samples = PrometheusMetricsParser.parse(text)
                if let running = PrometheusMetricsParser.sum(ofMetric: "vllm:num_requests_running", in: samples) {
                    requestsRunning = Int(running.rounded())
                }
                if let waiting = PrometheusMetricsParser.sum(ofMetric: "vllm:num_requests_waiting", in: samples) {
                    requestsWaiting = Int(waiting.rounded())
                }
                if let rawKV = PrometheusMetricsParser.firstValue(ofMetric: "vllm:kv_cache_usage_perc", in: samples) {
                    kvCacheUsagePct = rawKV <= 1.0 ? rawKV * 100.0 : rawKV
                }
            } else {
                errors.append("/metrics HTTP \(resp.statusCode)")
            }
        case .failure(let error):
            errors.append("/metrics: \(Self.conciseError(error))")
        }

        let health: SourceHealth = (healthOK && metricsOK)
            ? .online
            : ((healthOK || metricsOK) ? .degraded : .offline)
        let avgLatency = latencies.isEmpty ? nil : latencies.reduce(0, +) / Double(latencies.count)

        var detailParts: [String] = []
        if let requestsRunning {
            detailParts.append("running: \(requestsRunning)")
        }
        if let requestsWaiting {
            detailParts.append("waiting: \(requestsWaiting)")
        }
        if let kvCacheUsagePct {
            detailParts.append(String(format: "KV %.1f%%", kvCacheUsagePct))
        }
        let detail = !errors.isEmpty
            ? errors.joined(separator: "; ")
            : (detailParts.isEmpty ? "Online" : detailParts.joined(separator: " · "))

        let node = RemoteServerNodeStatus(
            id: target.id,
            name: target.name,
            baseURL: target.baseURLString,
            health: health,
            latencyMs: avgLatency,
            detail: detail,
            loadedModels: [],
            kvCacheUsagePct: kvCacheUsagePct,
            requestsRunning: requestsRunning,
            requestsWaiting: requestsWaiting
        )
        let source = SourceStatus(
            id: target.id,
            name: target.name,
            scope: .remote,
            health: health,
            latencyMs: avgLatency,
            lastSuccessAt: (health == .online || health == .degraded) ? now : nil,
            message: detail
        )
        return (node, source)
    }

    private func probeRemoteOllama(
        target: DirectTarget,
        baseURL: URL,
        timeout: TimeInterval,
        now: Date
    ) async -> (RemoteServerNodeStatus, SourceStatus) {
        guard let psURL = Self.endpointURL(baseURL: baseURL, path: "/api/ps"),
              let tagsURL = Self.endpointURL(baseURL: baseURL, path: "/api/tags") else {
            return invalidURLResult(target: target)
        }

        async let psRes = fetchResponse(url: psURL, timeout: timeout)
        async let tagsRes = fetchResponse(url: tagsURL, timeout: timeout)
        let psOutcome = await psRes
        let tagsOutcome = await tagsRes

        var latencies: [Double] = []
        var loadedModels: [String] = []
        var installedCount = 0
        var psOK = false
        var tagsOK = false
        var errors: [String] = []

        switch psOutcome {
        case .success(let resp):
            latencies.append(resp.latencyMs)
            if resp.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: resp.data) as? [String: Any] {
                psOK = true
                let models = json["models"] as? [[String: Any]] ?? []
                loadedModels = models.compactMap { ($0["name"] as? String) ?? ($0["model"] as? String) }
            } else {
                errors.append(resp.statusCode == 200 ? "Malformed /api/ps" : "/api/ps HTTP \(resp.statusCode)")
            }
        case .failure(let error):
            errors.append("/api/ps: \(Self.conciseError(error))")
        }

        switch tagsOutcome {
        case .success(let resp):
            latencies.append(resp.latencyMs)
            if resp.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: resp.data) as? [String: Any] {
                tagsOK = true
                let models = json["models"] as? [[String: Any]] ?? []
                installedCount = models.count
            } else {
                errors.append(resp.statusCode == 200 ? "Malformed /api/tags" : "/api/tags HTTP \(resp.statusCode)")
            }
        case .failure(let error):
            errors.append("/api/tags: \(Self.conciseError(error))")
        }

        let health: SourceHealth = (psOK && tagsOK)
            ? .online
            : ((psOK || tagsOK) ? .degraded : .offline)
        let avgLatency = latencies.isEmpty ? nil : latencies.reduce(0, +) / Double(latencies.count)
        let detail = errors.isEmpty
            ? (loadedModels.isEmpty ? "\(installedCount) installed" : "\(loadedModels.count) loaded")
            : errors.joined(separator: "; ")

        let node = RemoteServerNodeStatus(
            id: target.id,
            name: target.name,
            baseURL: target.baseURLString,
            health: health,
            latencyMs: avgLatency,
            detail: detail,
            loadedModels: loadedModels
        )
        let source = SourceStatus(
            id: target.id,
            name: target.name,
            scope: .remote,
            health: health,
            latencyMs: avgLatency,
            lastSuccessAt: (health == .online || health == .degraded) ? now : nil,
            message: detail
        )
        return (node, source)
    }

    private func probeHermesHealth(
        target: DirectTarget,
        baseURL: URL,
        timeout: TimeInterval,
        now: Date
    ) async -> (RemoteServerNodeStatus, SourceStatus) {
        guard let healthURL = Self.endpointURL(baseURL: baseURL, path: "/api/health") else {
            return invalidURLResult(target: target)
        }

        switch await fetchResponse(url: healthURL, timeout: timeout) {
        case .success(let resp):
            if resp.statusCode == 200 {
                var detail = "Online"
                var health: SourceHealth = .online
                if let json = try? JSONSerialization.jsonObject(with: resp.data) as? [String: Any] {
                    let ok = (json["ok"] as? Bool) ?? true
                    let version = json["version"] as? String
                    if !ok {
                        health = .degraded
                    }
                    if let version, !version.isEmpty {
                        detail = ok ? "v\(version)" : "v\(version) (degraded)"
                    } else {
                        detail = ok ? "OK" : "Not OK"
                    }
                } else {
                    health = .degraded
                    detail = "Malformed health JSON"
                }

                let node = RemoteServerNodeStatus(
                    id: target.id,
                    name: target.name,
                    baseURL: target.baseURLString,
                    health: health,
                    latencyMs: resp.latencyMs,
                    detail: detail
                )
                let source = SourceStatus(
                    id: target.id,
                    name: target.name,
                    scope: .remote,
                    health: health,
                    latencyMs: resp.latencyMs,
                    lastSuccessAt: now,
                    message: detail
                )
                return (node, source)
            } else {
                let detail = "HTTP \(resp.statusCode)"
                return offlineResult(target: target, latencyMs: resp.latencyMs, detail: detail)
            }
        case .failure(let error):
            return offlineResult(target: target, latencyMs: nil, detail: Self.conciseError(error))
        }
    }

    private func probeSimpleHealth(
        target: DirectTarget,
        baseURL: URL,
        path: String,
        timeout: TimeInterval,
        now: Date
    ) async -> (RemoteServerNodeStatus, SourceStatus) {
        guard let healthURL = Self.endpointURL(baseURL: baseURL, path: path) else {
            return invalidURLResult(target: target)
        }

        switch await fetchResponse(url: healthURL, timeout: timeout) {
        case .success(let resp):
            if resp.statusCode == 200 {
                var detail = "OK"
                if let json = try? JSONSerialization.jsonObject(with: resp.data) as? [String: Any] {
                    if let status = json["status"] as? String, !status.isEmpty {
                        detail = status
                    } else if let ok = json["ok"] as? Bool {
                        detail = ok ? "OK" : "Degraded"
                    }
                }
                let node = RemoteServerNodeStatus(
                    id: target.id,
                    name: target.name,
                    baseURL: target.baseURLString,
                    health: .online,
                    latencyMs: resp.latencyMs,
                    detail: detail
                )
                let source = SourceStatus(
                    id: target.id,
                    name: target.name,
                    scope: .remote,
                    health: .online,
                    latencyMs: resp.latencyMs,
                    lastSuccessAt: now,
                    message: detail
                )
                return (node, source)
            } else {
                return offlineResult(target: target, latencyMs: resp.latencyMs, detail: "HTTP \(resp.statusCode)")
            }
        case .failure(let error):
            return offlineResult(target: target, latencyMs: nil, detail: Self.conciseError(error))
        }
    }

    private func probeOpenAIModels(
        target: DirectTarget,
        baseURL: URL,
        timeout: TimeInterval,
        now: Date
    ) async -> (RemoteServerNodeStatus, SourceStatus) {
        await probeOpenAIEndpoint(
            target: target,
            baseURL: baseURL,
            fallbackToOriginHealthOn404: false,
            timeout: timeout,
            now: now
        )
    }

    private func probeDiscoveredOpenAI(
        target: DirectTarget,
        baseURL: URL,
        timeout: TimeInterval,
        now: Date
    ) async -> (RemoteServerNodeStatus, SourceStatus) {
        await probeOpenAIEndpoint(
            target: target,
            baseURL: baseURL,
            fallbackToOriginHealthOn404: true,
            timeout: timeout,
            now: now
        )
    }

    private func probeOpenAIEndpoint(
        target: DirectTarget,
        baseURL: URL,
        fallbackToOriginHealthOn404: Bool,
        timeout: TimeInterval,
        now: Date
    ) async -> (RemoteServerNodeStatus, SourceStatus) {
        guard let modelsURL = Self.openAIModelsURL(from: baseURL) else {
            return invalidURLResult(target: target)
        }

        switch await fetchResponse(url: modelsURL, timeout: timeout) {
        case .success(let resp):
            if resp.statusCode == 200 {
                if let modelIDs = Self.parseOpenAIModelIDs(data: resp.data) {
                    let detail = "\(modelIDs.count) models"
                    let node = RemoteServerNodeStatus(
                        id: target.id,
                        name: target.name,
                        baseURL: target.baseURLString,
                        health: .online,
                        latencyMs: resp.latencyMs,
                        detail: detail,
                        loadedModels: modelIDs
                    )
                    let source = SourceStatus(
                        id: target.id,
                        name: target.name,
                        scope: .remote,
                        health: .online,
                        latencyMs: resp.latencyMs,
                        lastSuccessAt: now,
                        message: detail
                    )
                    return (node, source)
                } else {
                    let detail = "Malformed /v1/models JSON"
                    let node = RemoteServerNodeStatus(
                        id: target.id,
                        name: target.name,
                        baseURL: target.baseURLString,
                        health: .degraded,
                        latencyMs: resp.latencyMs,
                        detail: detail
                    )
                    let source = SourceStatus(
                        id: target.id,
                        name: target.name,
                        scope: .remote,
                        health: .degraded,
                        latencyMs: resp.latencyMs,
                        lastSuccessAt: now,
                        message: detail
                    )
                    return (node, source)
                }
            } else if resp.statusCode == 401 || resp.statusCode == 403 {
                let detail = "Online (auth required)"
                let node = RemoteServerNodeStatus(
                    id: target.id,
                    name: target.name,
                    baseURL: target.baseURLString,
                    health: .online,
                    latencyMs: resp.latencyMs,
                    detail: detail
                )
                let source = SourceStatus(
                    id: target.id,
                    name: target.name,
                    scope: .remote,
                    health: .online,
                    latencyMs: resp.latencyMs,
                    lastSuccessAt: now,
                    message: detail
                )
                return (node, source)
            } else if resp.statusCode == 404 {
                // Fallback to TabbyAPI single-model endpoint (/v1/model)
                if let singleModelURL = Self.openAISingleModelURL(from: baseURL),
                   case .success(let singleResp) = await fetchResponse(url: singleModelURL, timeout: timeout) {
                    if singleResp.statusCode == 200,
                       let modelIDs = Self.parseSingleOpenAIModelIDs(data: singleResp.data) {
                        let detail = modelIDs.isEmpty ? "Online (0 models)" : "\(modelIDs.count) models"
                        let node = RemoteServerNodeStatus(
                            id: target.id,
                            name: target.name,
                            baseURL: target.baseURLString,
                            health: .online,
                            latencyMs: singleResp.latencyMs,
                            detail: detail,
                            loadedModels: modelIDs
                        )
                        let source = SourceStatus(
                            id: target.id,
                            name: target.name,
                            scope: .remote,
                            health: .online,
                            latencyMs: singleResp.latencyMs,
                            lastSuccessAt: now,
                            message: detail
                        )
                        return (node, source)
                    } else if singleResp.statusCode == 401 || singleResp.statusCode == 403 {
                        let detail = "Online (auth required)"
                        let node = RemoteServerNodeStatus(
                            id: target.id,
                            name: target.name,
                            baseURL: target.baseURLString,
                            health: .online,
                            latencyMs: singleResp.latencyMs,
                            detail: detail
                        )
                        let source = SourceStatus(
                            id: target.id,
                            name: target.name,
                            scope: .remote,
                            health: .online,
                            latencyMs: singleResp.latencyMs,
                            lastSuccessAt: now,
                            message: detail
                        )
                        return (node, source)
                    }
                }

                if fallbackToOriginHealthOn404,
                   let origin = Self.originURL(from: baseURL) {
                    for fallbackPath in ["/system_stats", "/health"] {
                        guard let fallbackURL = Self.endpointURL(baseURL: origin, path: fallbackPath) else {
                            continue
                        }
                        if case .success(let fallbackResp) = await fetchResponse(url: fallbackURL, timeout: timeout),
                           fallbackResp.statusCode == 200,
                           Self.isValidJSONPayload(fallbackResp.data) {
                            let detail = "Service healthy"
                            let node = RemoteServerNodeStatus(
                                id: target.id,
                                name: target.name,
                                baseURL: target.baseURLString,
                                health: .online,
                                latencyMs: fallbackResp.latencyMs,
                                detail: detail
                            )
                            let source = SourceStatus(
                                id: target.id,
                                name: target.name,
                                scope: .remote,
                                health: .online,
                                latencyMs: fallbackResp.latencyMs,
                                lastSuccessAt: now,
                                message: detail
                            )
                            return (node, source)
                        }
                    }
                }
                return offlineResult(target: target, latencyMs: resp.latencyMs, detail: "HTTP 404")
            } else {
                return offlineResult(target: target, latencyMs: resp.latencyMs, detail: "HTTP \(resp.statusCode)")
            }
        case .failure(let error):
            return offlineResult(target: target, latencyMs: nil, detail: Self.conciseError(error))
        }
    }

    private func probePrometheusGPU(
        target: DirectTarget,
        baseURL: URL,
        timeout: TimeInterval,
        now: Date
    ) async -> DirectProbeOutput {
        guard let metricsURL = Self.endpointURL(baseURL: baseURL, path: "/metrics") else {
            let (node, source) = invalidURLResult(target: target)
            return DirectProbeOutput(node: node, source: source, gpuHosts: [])
        }

        switch await fetchResponse(url: metricsURL, timeout: timeout) {
        case .success(let resp):
            if resp.statusCode == 200 {
                let text = String(decoding: resp.data, as: UTF8.self)
                let samples = PrometheusMetricsParser.parse(text)
                let fallbackHost = target.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? (baseURL.host ?? "prometheus-gpu")
                    : target.name
                let hosts = Self.parsePrometheusGPUHosts(from: samples, defaultHost: fallbackHost)
                let totalGPUs = hosts.reduce(0) { $0 + $1.gpuCount }

                let health: SourceHealth = totalGPUs > 0 ? .online : .degraded
                let detail: String
                if totalGPUs > 0 {
                    let vramUsed = hosts.reduce(0.0) { $0 + $1.vramUsedMiB }
                    let vramTotal = hosts.reduce(0.0) { $0 + $1.vramTotalMiB }
                    if vramTotal > 0 {
                        detail = String(
                            format: "%d GPUs · %.1f/%.1f GiB",
                            totalGPUs,
                            vramUsed / 1024.0,
                            vramTotal / 1024.0
                        )
                    } else {
                        detail = "\(totalGPUs) GPUs"
                    }
                } else {
                    detail = "No GPU metrics found"
                }

                let node = RemoteServerNodeStatus(
                    id: target.id,
                    name: target.name,
                    baseURL: target.baseURLString,
                    health: health,
                    latencyMs: resp.latencyMs,
                    detail: detail
                )
                let source = SourceStatus(
                    id: target.id,
                    name: target.name,
                    scope: .remote,
                    health: health,
                    latencyMs: resp.latencyMs,
                    lastSuccessAt: now,
                    message: detail
                )
                return DirectProbeOutput(node: node, source: source, gpuHosts: hosts)
            } else {
                let (node, source) = offlineResult(target: target, latencyMs: resp.latencyMs, detail: "HTTP \(resp.statusCode)")
                return DirectProbeOutput(node: node, source: source, gpuHosts: [])
            }
        case .failure(let error):
            let (node, source) = offlineResult(target: target, latencyMs: nil, detail: Self.conciseError(error))
            return DirectProbeOutput(node: node, source: source, gpuHosts: [])
        }
    }

    private func probeCustomFleetDashboard(
        target: DirectTarget,
        baseURL: URL,
        timeout: TimeInterval,
        now: Date
    ) async -> (RemoteServerNodeStatus, SourceStatus) {
        guard let overviewURL = Self.endpointURL(baseURL: baseURL, path: "/api/overview") else {
            return invalidURLResult(target: target)
        }

        switch await fetchResponse(url: overviewURL, timeout: timeout) {
        case .success(let resp):
            if resp.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: resp.data) as? [String: Any] {
                let models = Self.parseOverviewActiveModels(json["active_models"]).map(\.model)
                let detail = "\(models.count) active models"
                let node = RemoteServerNodeStatus(
                    id: target.id,
                    name: target.name,
                    baseURL: target.baseURLString,
                    health: .online,
                    latencyMs: resp.latencyMs,
                    detail: detail,
                    loadedModels: models
                )
                let source = SourceStatus(
                    id: target.id,
                    name: target.name,
                    scope: .remote,
                    health: .online,
                    latencyMs: resp.latencyMs,
                    lastSuccessAt: now,
                    message: detail
                )
                return (node, source)
            } else if resp.statusCode == 200 {
                let detail = "Malformed /api/overview JSON"
                let node = RemoteServerNodeStatus(
                    id: target.id,
                    name: target.name,
                    baseURL: target.baseURLString,
                    health: .degraded,
                    latencyMs: resp.latencyMs,
                    detail: detail
                )
                let source = SourceStatus(
                    id: target.id,
                    name: target.name,
                    scope: .remote,
                    health: .degraded,
                    latencyMs: resp.latencyMs,
                    lastSuccessAt: now,
                    message: detail
                )
                return (node, source)
            } else {
                return offlineResult(target: target, latencyMs: resp.latencyMs, detail: "HTTP \(resp.statusCode)")
            }
        case .failure(let error):
            return offlineResult(target: target, latencyMs: nil, detail: Self.conciseError(error))
        }
    }

    private func invalidURLResult(target: DirectTarget) -> (RemoteServerNodeStatus, SourceStatus) {
        offlineResult(target: target, latencyMs: nil, detail: "Invalid URL")
    }

    private func offlineResult(
        target: DirectTarget,
        latencyMs: Double?,
        detail: String
    ) -> (RemoteServerNodeStatus, SourceStatus) {
        let node = RemoteServerNodeStatus(
            id: target.id,
            name: target.name,
            baseURL: target.baseURLString,
            health: .offline,
            latencyMs: latencyMs,
            detail: detail
        )
        let source = SourceStatus(
            id: target.id,
            name: target.name,
            scope: .remote,
            health: .offline,
            latencyMs: latencyMs,
            message: detail
        )
        return (node, source)
    }

    private func fetchResponse(url: URL, timeout: TimeInterval) async -> Result<HTTPResponseData, Error> {
        do {
            let response = try await transport.get(url: url, timeout: timeout)
            return .success(response)
        } catch {
            return .failure(error)
        }
    }

    private func builtInCanonicalHostPortKeys(config: AppConfig) -> Set<String> {
        let rawStrings = [config.fleetDashboardURL]
        var keys: Set<String> = []
        for raw in rawStrings {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  let url = URL(string: trimmed),
                  let key = AllowlistPolicy.canonicalHostPortKey(for: url) else {
                continue
            }
            keys.insert(key)
        }
        return keys
    }

    // MARK: - JSON Parsing Helpers

    private static func parseOverviewActiveModels(_ raw: Any?) -> [RemoteActiveModel] {
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let model = item["model"] as? String, !model.isEmpty else {
                return nil
            }
            let host = (item["host"] as? String) ?? "unknown"
            let service = (item["service"] as? String) ?? ""
            let port = intValue(item["port"]) ?? 0
            let status = (item["status"] as? String) ?? "online"
            let backend = (item["backend"] as? String) ?? ""
            return RemoteActiveModel(
                host: host,
                service: service,
                model: model,
                port: port,
                status: status,
                backend: backend
            )
        }
    }

    private static func parseOverviewByHost(_ raw: Any?) -> [RemoteHostGPUSummary] {
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let host = item["host"] as? String, !host.isEmpty else {
                return nil
            }
            return RemoteHostGPUSummary(
                host: host,
                gpuCount: intValue(item["gpu_count"]) ?? 0,
                vramUsedMiB: doubleValue(item["vram_used_mib"]) ?? 0,
                vramTotalMiB: doubleValue(item["vram_total_mib"]) ?? 0,
                powerDrawW: doubleValue(item["power_draw_w"]) ?? 0,
                powerCapW: doubleValue(item["power_cap_w"]) ?? 0,
                maxTempC: doubleValue(item["max_temp_c"]) ?? 0,
                devices: []
            )
        }
    }

    private static func parseUsageByModel(_ raw: Any?) -> [RemoteModelUsageRow] {
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let model = item["model"] as? String, !model.isEmpty else {
                return nil
            }
            return RemoteModelUsageRow(
                model: model,
                requests: intValue(item["requests"]) ?? 0,
                successCount: intValue(item["success_count"]) ?? 0,
                failureCount: intValue(item["failure_count"]) ?? 0,
                promptTokens: int64Value(item["prompt_tokens"]) ?? 0,
                completionTokens: int64Value(item["completion_tokens"]) ?? 0,
                avgDurationSeconds: doubleValue(item["avg_duration_s"])
            )
        }
    }

    private static func parseSidecarUsage(_ raw: Any?) -> [RemoteSidecarUsageRow] {
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let service = item["service"] as? String, !service.isEmpty else {
                return nil
            }
            let host = (item["host"] as? String) ?? "unknown"
            let category = (item["category"] as? String) ?? ""
            let requests = intValue(item["requests"]) ?? 0
            let models = (item["models"] as? [String]) ?? []
            let lastSeenAt = item["last_seen_at"] as? String
            return RemoteSidecarUsageRow(
                service: service,
                host: host,
                category: category,
                requests: requests,
                models: models,
                lastSeenAt: lastSeenAt
            )
        }
    }

    private static func parseRoutingLanes(_ raw: Any?) -> [RemoteLaneStatus] {
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let name = item["name"] as? String, !name.isEmpty else {
                return nil
            }
            return RemoteLaneStatus(
                name: name,
                active: intValue(item["active"]) ?? 0,
                queued: intValue(item["queued"]) ?? 0,
                activeLimit: intValue(item["active_limit"]) ?? 0,
                queueLimit: intValue(item["queue_limit"]) ?? 0,
                healthy: item["healthy"] as? Bool
            )
        }
    }

    private static func parseNodes(_ raw: Any?) -> [RemoteHostGPUSummary]? {
        guard let list = raw as? [[String: Any]] else { return nil }
        return list.compactMap { node in
            let hostname = (node["hostname"] as? String)
                ?? (node["id"] as? String)
                ?? (node["ip"] as? String)
            guard let host = hostname, !host.isEmpty else {
                return nil
            }

            let rawGPUs = node["gpus"] as? [[String: Any]] ?? []
            let devices: [RemoteGPUDevice] = rawGPUs.enumerated().map { offset, gpu in
                let index = intValue(gpu["index"]) ?? offset
                let name = (gpu["name"] as? String) ?? "GPU \(index)"
                let boundServices = (gpu["bound_services"] as? [String]) ?? []
                return RemoteGPUDevice(
                    host: host,
                    index: index,
                    name: name,
                    vramUsedMiB: doubleValue(gpu["vram_used_mib"]) ?? 0,
                    vramTotalMiB: doubleValue(gpu["vram_total_mib"]) ?? 0,
                    utilizationPct: doubleValue(gpu["utilization_pct"]),
                    tempC: doubleValue(gpu["temp_c"]),
                    powerDrawW: doubleValue(gpu["power_draw_w"]),
                    powerCapW: doubleValue(gpu["power_cap_w"]),
                    smClockMHz: doubleValue(gpu["sm_clock_mhz"]),
                    boundServices: boundServices
                )
            }

            let vramUsed = devices.reduce(0) { $0 + $1.vramUsedMiB }
            let vramTotal = devices.reduce(0) { $0 + $1.vramTotalMiB }
            let powerDraw = devices.reduce(0) { $0 + ($1.powerDrawW ?? 0) }
            let powerCap = devices.reduce(0) { $0 + ($1.powerCapW ?? 0) }
            let maxTemp = devices.compactMap(\.tempC).max() ?? 0

            return RemoteHostGPUSummary(
                host: host,
                gpuCount: devices.count,
                vramUsedMiB: vramUsed,
                vramTotalMiB: vramTotal,
                powerDrawW: powerDraw,
                powerCapW: powerCap,
                maxTempC: maxTemp,
                devices: devices
            )
        }
    }

    static func parsePrometheusGPUHosts(
        from samples: [PrometheusSample],
        defaultHost: String
    ) -> [RemoteHostGPUSummary] {
        struct DeviceKey: Hashable {
            let host: String
            let index: Int
        }

        struct DeviceAccumulator {
            var name: String?
            var fbUsedMiB: Double?
            var fbFreeMiB: Double?
            var fbTotalMiB: Double?
            var utilizationPct: Double?
            var tempC: Double?
            var powerDrawW: Double?
            var powerCapW: Double?
            var smClockMHz: Double?
        }

        let recognizedMetrics: Set<String> = [
            "DCGM_FI_DEV_GPU_UTIL",
            "DCGM_FI_DEV_FB_USED",
            "DCGM_FI_DEV_FB_FREE",
            "DCGM_FI_DEV_FB_TOTAL",
            "DCGM_FI_DEV_GPU_TEMP",
            "DCGM_FI_DEV_POWER_USAGE",
            "DCGM_FI_DEV_POWER_MGMT_LIMIT",
            "DCGM_FI_DEV_ENFORCED_POWER_LIMIT",
            "DCGM_FI_DEV_SM_CLOCK",
            "nvidia_smi_gpu_info",
            "nvidia_smi_utilization_gpu_ratio",
            "nvidia_smi_utilization_gpu_percent",
            "nvidia_smi_gpu_utilization",
            "nvidia_smi_memory_used_bytes",
            "nvidia_smi_memory_free_bytes",
            "nvidia_smi_memory_total_bytes",
            "nvidia_smi_memory_used_mib",
            "nvidia_smi_memory_free_mib",
            "nvidia_smi_memory_total_mib",
            "nvidia_smi_fb_memory_usage_used",
            "nvidia_smi_fb_memory_usage_free",
            "nvidia_smi_fb_memory_usage_total",
            "nvidia_smi_temperature_gpu",
            "nvidia_smi_gpu_temp",
            "nvidia_smi_power_draw_watts",
            "nvidia_smi_power_usage",
            "nvidia_smi_power_limit_watts",
            "nvidia_smi_enforced_power_limit_watts",
            "nvidia_smi_power_default_limit_watts",
            "nvidia_smi_clocks_current_sm_clock_hz",
            "nvidia_smi_clocks_current_sm_hz",
            "nvidia_smi_clocks_current_sm_clock_mhz",
            "nvidia_smi_sm_clock_mhz"
        ]

        var byDevice: [DeviceKey: DeviceAccumulator] = [:]

        for sample in samples where recognizedMetrics.contains(sample.name) {
            let rawHost = sample.labels["Hostname"]
                ?? sample.labels["hostname"]
            let host: String
            if let rawHost, !rawHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                host = defaultHost
            }

            let indexRaw = sample.labels["gpu"]
                ?? sample.labels["index"]
                ?? sample.labels["minor_number"]
            let gpuIndex = indexRaw.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0

            let key = DeviceKey(host: host, index: gpuIndex)
            var acc = byDevice[key, default: DeviceAccumulator()]

            if acc.name == nil {
                let candidateName = sample.labels["modelName"]
                    ?? sample.labels["name"]
                    ?? sample.labels["gpu_name"]
                if let candidateName, !candidateName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    acc.name = candidateName.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }

            switch sample.name {
            case "DCGM_FI_DEV_GPU_UTIL",
                 "nvidia_smi_utilization_gpu_percent",
                 "nvidia_smi_gpu_utilization":
                acc.utilizationPct = sample.value
            case "nvidia_smi_utilization_gpu_ratio":
                acc.utilizationPct = sample.value <= 1.0 ? sample.value * 100.0 : sample.value
            case "DCGM_FI_DEV_FB_USED",
                 "nvidia_smi_memory_used_mib",
                 "nvidia_smi_fb_memory_usage_used":
                acc.fbUsedMiB = sample.value
            case "DCGM_FI_DEV_FB_FREE",
                 "nvidia_smi_memory_free_mib",
                 "nvidia_smi_fb_memory_usage_free":
                acc.fbFreeMiB = sample.value
            case "DCGM_FI_DEV_FB_TOTAL",
                 "nvidia_smi_memory_total_mib",
                 "nvidia_smi_fb_memory_usage_total":
                acc.fbTotalMiB = sample.value
            case "nvidia_smi_memory_used_bytes":
                acc.fbUsedMiB = sample.value / (1024.0 * 1024.0)
            case "nvidia_smi_memory_free_bytes":
                acc.fbFreeMiB = sample.value / (1024.0 * 1024.0)
            case "nvidia_smi_memory_total_bytes":
                acc.fbTotalMiB = sample.value / (1024.0 * 1024.0)
            case "DCGM_FI_DEV_GPU_TEMP",
                 "nvidia_smi_temperature_gpu",
                 "nvidia_smi_gpu_temp":
                acc.tempC = sample.value
            case "DCGM_FI_DEV_POWER_USAGE",
                 "nvidia_smi_power_draw_watts",
                 "nvidia_smi_power_usage":
                acc.powerDrawW = sample.value
            case "DCGM_FI_DEV_POWER_MGMT_LIMIT",
                 "DCGM_FI_DEV_ENFORCED_POWER_LIMIT",
                 "nvidia_smi_power_limit_watts",
                 "nvidia_smi_enforced_power_limit_watts",
                 "nvidia_smi_power_default_limit_watts":
                acc.powerCapW = sample.value
            case "DCGM_FI_DEV_SM_CLOCK",
                 "nvidia_smi_clocks_current_sm_clock_mhz",
                 "nvidia_smi_sm_clock_mhz":
                acc.smClockMHz = sample.value
            case "nvidia_smi_clocks_current_sm_clock_hz",
                 "nvidia_smi_clocks_current_sm_hz":
                acc.smClockMHz = sample.value / 1_000_000.0
            case "nvidia_smi_gpu_info":
                break
            default:
                break
            }

            byDevice[key] = acc
        }

        var devicesByHost: [String: [RemoteGPUDevice]] = [:]
        for (key, acc) in byDevice {
            let usedMiB = max(0, acc.fbUsedMiB ?? 0)
            let totalMiB: Double
            if let explicitTotal = acc.fbTotalMiB {
                totalMiB = max(0, explicitTotal)
            } else if let used = acc.fbUsedMiB, let free = acc.fbFreeMiB {
                totalMiB = max(0, used + free)
            } else {
                totalMiB = usedMiB
            }

            let device = RemoteGPUDevice(
                host: key.host,
                index: key.index,
                name: acc.name ?? "GPU \(key.index)",
                vramUsedMiB: usedMiB,
                vramTotalMiB: totalMiB,
                utilizationPct: acc.utilizationPct,
                tempC: acc.tempC,
                powerDrawW: acc.powerDrawW,
                powerCapW: acc.powerCapW,
                smClockMHz: acc.smClockMHz,
                boundServices: []
            )
            devicesByHost[key.host, default: []].append(device)
        }

        return devicesByHost.keys.sorted().map { host in
            let sortedDevices = (devicesByHost[host] ?? []).sorted { $0.index < $1.index }
            let vramUsed = sortedDevices.reduce(0) { $0 + $1.vramUsedMiB }
            let vramTotal = sortedDevices.reduce(0) { $0 + $1.vramTotalMiB }
            let powerDraw = sortedDevices.reduce(0) { $0 + ($1.powerDrawW ?? 0) }
            let powerCap = sortedDevices.reduce(0) { $0 + ($1.powerCapW ?? 0) }
            let maxTemp = sortedDevices.compactMap(\.tempC).max() ?? 0
            return RemoteHostGPUSummary(
                host: host,
                gpuCount: sortedDevices.count,
                vramUsedMiB: vramUsed,
                vramTotalMiB: vramTotal,
                powerDrawW: powerDraw,
                powerCapW: powerCap,
                maxTempC: maxTemp,
                devices: sortedDevices
            )
        }
    }

    private static func parseOpenAIModelIDs(data: Data) -> [String]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["data"] as? [[String: Any]] else {
            return nil
        }
        return entries.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty else { return nil }
            return id
        }
    }

    private static func parseSingleOpenAIModelIDs(data: Data) -> [String]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let candidate = (root["id"] as? String)
            ?? (root["model"] as? String)
            ?? (root["model_name"] as? String)
        if let candidate, !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return [candidate.trimmingCharacters(in: .whitespacesAndNewlines)]
        }
        return []
    }

    private static func openAISingleModelURL(from baseURL: URL) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        var path = components.path
        while path.hasSuffix("/") && path.count > 1 {
            path.removeLast()
        }
        if path == "/" {
            path = ""
        }
        if path.hasSuffix("/v1/models") {
            components.path = String(path.dropLast(1))
        } else if path.hasSuffix("/v1/model") {
            components.path = path
        } else if path.hasSuffix("/v1") {
            components.path = "\(path)/model"
        } else {
            components.path = "\(path)/v1/model"
        }
        components.query = nil
        components.fragment = nil
        return components.url
    }

    private static func originURL(from url: URL) -> URL? {
        guard let source = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = source.scheme,
              let host = source.host else {
            return nil
        }
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = source.port
        return components.url
    }

    private static func isValidJSONPayload(_ data: Data) -> Bool {
        guard !data.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: data) else {
            return false
        }
        return obj is [String: Any] || obj is [Any]
    }

    private static func openAIModelsURL(from baseURL: URL) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        var path = components.path
        while path.hasSuffix("/") && path.count > 1 {
            path.removeLast()
        }
        if path == "/" {
            path = ""
        }
        if path.hasSuffix("/v1") {
            components.path = "\(path)/models"
        } else if path.hasSuffix("/v1/models") {
            components.path = path
        } else {
            components.path = "\(path)/v1/models"
        }
        components.query = nil
        components.fragment = nil
        return components.url
    }

    private static func endpointURL(
        baseURL: URL,
        path: String,
        queryItems: [URLQueryItem]? = nil
    ) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        var basePath = components.path
        while basePath.hasSuffix("/") {
            basePath.removeLast()
        }
        let suffix = path.hasPrefix("/") ? path : "/\(path)"
        if basePath.hasSuffix(suffix) {
            components.path = basePath
        } else {
            components.path = "\(basePath)\(suffix)"
        }
        components.queryItems = queryItems
        components.fragment = nil
        return components.url
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let v = raw as? Int { return v }
        if let v = raw as? Int64 { return Int(v) }
        if let v = raw as? Double, v.isFinite { return Int(v) }
        if let v = raw as? NSNumber { return v.intValue }
        return nil
    }

    private static func int64Value(_ raw: Any?) -> Int64? {
        if let v = raw as? Int64 { return v }
        if let v = raw as? Int { return Int64(v) }
        if let v = raw as? Double, v.isFinite { return Int64(v) }
        if let v = raw as? NSNumber { return v.int64Value }
        return nil
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if let v = raw as? Double, v.isFinite { return v }
        if let v = raw as? Int { return Double(v) }
        if let v = raw as? Int64 { return Double(v) }
        if let v = raw as? NSNumber {
            let dbl = v.doubleValue
            return dbl.isFinite ? dbl : nil
        }
        return nil
    }

    private static func conciseError(_ error: Error) -> String {
        if let httpError = error as? HTTPClientError {
            return httpError.localizedDescription
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorTimedOut:
                return "Timed out"
            case NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost:
                return "Connection refused"
            default:
                break
            }
        }
        return error.localizedDescription
    }
}
