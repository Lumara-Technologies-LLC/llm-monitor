import Foundation

public struct RouteOption: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable, Equatable {
        case cloudQuota
        case localRuntime
        case remoteFleet
    }

    public let id: String
    public let kind: Kind
    public let title: String
    public let detail: String
    public let copyValue: String
    public let score: Double
    public let isTight: Bool

    public init(
        id: String,
        kind: Kind,
        title: String,
        detail: String,
        copyValue: String,
        score: Double,
        isTight: Bool
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.detail = detail
        self.copyValue = copyValue
        self.score = score
        self.isTight = isTight
    }
}

public struct RouteSummary: Sendable, Equatable {
    public let best: RouteOption?
    public let runnersUp: [RouteOption]
    public let estimatedLocalFleetSavingsUSD24h: Double
    public let headline: String

    public init(
        best: RouteOption?,
        runnersUp: [RouteOption],
        estimatedLocalFleetSavingsUSD24h: Double,
        headline: String
    ) {
        self.best = best
        self.runnersUp = runnersUp
        self.estimatedLocalFleetSavingsUSD24h = estimatedLocalFleetSavingsUSD24h
        self.headline = headline
    }
}

public struct PowerCostEstimate: Sendable, Equatable {
    public let watts: Double
    public let centsPerKWh: Double
    public let usdPerHour: Double
    public let usdPerDay: Double
    public let usdPerMonth: Double

    public init(watts: Double, centsPerKWh: Double) {
        let safeWatts = (watts.isFinite && watts > 0) ? watts : 0
        let safeRate = (centsPerKWh.isFinite && centsPerKWh >= 0) ? centsPerKWh : 0
        self.watts = safeWatts
        self.centsPerKWh = safeRate
        let hourly = (safeWatts / 1000.0) * (safeRate / 100.0)
        self.usdPerHour = hourly
        self.usdPerDay = hourly * 24.0
        self.usdPerMonth = hourly * 24.0 * 30.0
    }
}

public enum PowerCostCalculator: Sendable {
    public static func estimate(watts: Double, centsPerKWh: Double) -> PowerCostEstimate {
        PowerCostEstimate(watts: watts, centsPerKWh: centsPerKWh)
    }

    public static func formatHourly(_ usdPerHour: Double) -> String {
        if usdPerHour >= 1.0 {
            return String(format: "$%.2f/hr", usdPerHour)
        }
        if usdPerHour >= 0.01 || usdPerHour == 0 {
            return String(format: "$%.2f/hr", usdPerHour)
        }
        return String(format: "$%.3f/hr", usdPerHour)
    }

    public static func formatDaily(_ usdPerDay: Double) -> String {
        String(format: "$%.2f/d", usdPerDay)
    }

    public static func formatMonthly(_ usdPerMonth: Double) -> String {
        String(format: "$%.0f/mo", usdPerMonth)
    }
}

public enum RouteAdvisor: Sendable {
    public static func recommend(from snapshot: TelemetrySnapshot, now: Date = Date()) -> RouteSummary {
        var candidates: [RouteOption] = []

        // 1. Cloud quotas
        for provider in snapshot.cloud.providers where provider.health != .offline {
            if let option = bestCloudOption(for: provider, now: now) {
                candidates.append(option)
            }
        }

        // 2. Online local runtimes
        let localUnderStress = snapshot.local.gpu.deviceUtilizationPct > 85.0
            || snapshot.local.gpu.memoryPressure == .critical

        for runtime in snapshot.local.runtimes where runtime.health == .online {
            let loadedModel = runtime.loadedModels.first(where: \.isLoaded)?.name
                ?? runtime.loadedModels.first?.name
            let selectedModel = loadedModel ?? runtime.availableModels.first
            var score = runtime.loadedModels.isEmpty ? 45.0 : 78.0
            if localUnderStress {
                score -= 20.0
            }

            let title: String
            if let selectedModel, !selectedModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                title = "\(runtime.name) · \(selectedModel)"
            } else {
                title = runtime.name
            }

            candidates.append(RouteOption(
                id: "local:\(runtime.id)",
                kind: .localRuntime,
                title: title,
                detail: "Free · Local",
                copyValue: runtime.endpoint,
                score: score,
                isTight: localUnderStress
            ))
        }

        // 3. Remote fleet active models (pick best 1 healthy model)
        if let healthyRemote = snapshot.remote.activeModels.first(where: { isHealthyRemoteStatus($0.status) }) {
            let remoteHot = snapshot.remote.maxTempC >= 82.0
            let score = remoteHot ? 55.0 : 82.0
            candidates.append(RouteOption(
                id: "remote:\(healthyRemote.id)",
                kind: .remoteFleet,
                title: "Fleet · \(healthyRemote.model)",
                detail: "Free · \(healthyRemote.host)",
                copyValue: "\(healthyRemote.model) (\(healthyRemote.host):\(healthyRemote.port))",
                score: score,
                isTight: remoteHot
            ))
        }

        candidates.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.title < rhs.title
        }

        let best = candidates.first
        let runnersUp = Array(candidates.dropFirst().prefix(2))
        let savings = estimateLocalFleetSavingsUSD24h(from: snapshot)
        let headline = best.map { "\($0.title) (\($0.detail))" } ?? "All local & cloud routes idle"

        return RouteSummary(
            best: best,
            runnersUp: runnersUp,
            estimatedLocalFleetSavingsUSD24h: savings,
            headline: headline
        )
    }

    private struct EvaluatedQuota {
        let quota: CloudQuotaWindow
        let remainingPct: Double
        let pace: QuotaPaceAnalysis?
        let score: Double
        let selectionRank: Double
    }

    private static func bestCloudOption(for provider: CloudProviderSummary, now: Date) -> RouteOption? {
        var bestEval: EvaluatedQuota?

        for quota in provider.quotas {
            guard quota.status != .exhausted,
                  let used = quota.usedFraction,
                  used.isFinite,
                  used >= 0 else {
                continue
            }

            let remainingPct = min(max((1.0 - used) * 100.0, 0), 100)
            guard remainingPct >= 15.0 else {
                continue
            }

            let pace = QuotaPaceAnalyzer.analyze(quota, now: now)
            var score = remainingPct
            if let pace {
                switch pace.status {
                case .onPace:
                    score += 10.0
                case .aheadOfPace:
                    score -= 15.0
                case .exhausted, .unknown:
                    break
                }
            }

            // Prefer 5H/24H over 7D/30D when headroom is similar
            let inferredDuration = QuotaPaceAnalyzer.inferWindowDurationSeconds(for: quota)
            let shortWindowBias: Double
            if let inferredDuration, inferredDuration <= 24 * 3600 {
                shortWindowBias = 5.0
            } else {
                shortWindowBias = 0.0
            }

            let eval = EvaluatedQuota(
                quota: quota,
                remainingPct: remainingPct,
                pace: pace,
                score: score,
                selectionRank: remainingPct + shortWindowBias
            )

            if let currentBest = bestEval {
                if eval.selectionRank > currentBest.selectionRank
                    || (eval.selectionRank == currentBest.selectionRank && eval.score > currentBest.score) {
                    bestEval = eval
                }
            } else {
                bestEval = eval
            }
        }

        guard let chosen = bestEval else {
            return nil
        }

        let providerName = shortProviderName(for: provider)
        let code = shortWindowCode(for: chosen.quota)
        let title = code.isEmpty ? providerName : "\(providerName) \(code)"

        var detail = "\(Int(chosen.remainingPct.rounded()))% left"
        if let pace = chosen.pace {
            switch pace.status {
            case .onPace:
                detail += " · On pace"
            case .aheadOfPace:
                detail += " · Hot"
            case .exhausted, .unknown:
                break
            }
        }

        return RouteOption(
            id: "cloud:\(provider.id):\(chosen.quota.id)",
            kind: .cloudQuota,
            title: title,
            detail: detail,
            copyValue: provider.id,
            score: chosen.score,
            isTight: chosen.remainingPct < 35.0
        )
    }

    private static func estimateLocalFleetSavingsUSD24h(from snapshot: TelemetrySnapshot) -> Double {
        let nonCloudBreakdown = snapshot.cloud.modelBreakdown.filter { !$0.isCloud }
        let inputTokens = max(Int64(0), snapshot.remote.inputTokens24h)
            + nonCloudBreakdown.reduce(Int64(0)) { $0 + max(Int64(0), $1.inputTokens24h) }
        let outputTokens = max(Int64(0), snapshot.remote.outputTokens24h)
            + nonCloudBreakdown.reduce(Int64(0)) { $0 + max(Int64(0), $1.outputTokens24h) }

        let inputUSD = (Double(inputTokens) / 1_000_000.0) * 3.0
        let outputUSD = (Double(outputTokens) / 1_000_000.0) * 15.0
        return inputUSD + outputUSD
    }

    private static func isHealthyRemoteStatus(_ status: String) -> Bool {
        let normalized = status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized == "active"
            || normalized == "online"
            || normalized == "running"
            || normalized == "ready"
    }

    private static func shortProviderName(for provider: CloudProviderSummary) -> String {
        let key = "\(provider.id) \(provider.displayName)".lowercased()
        if key.contains("claude") || key.contains("anthropic") {
            return "Claude"
        }
        if key.contains("codex") {
            return "Codex"
        }
        if key.contains("openai") || key.contains("chatgpt") {
            return "OpenAI"
        }
        if key.contains("opencode") || key.contains("omp") {
            return "OpenCode"
        }
        if key.contains("gemini") || key.contains("google") {
            return "Gemini"
        }
        if key.contains("deepseek") {
            return "DeepSeek"
        }
        if key.contains("xai") || key.contains("grok") {
            return "xAI"
        }
        if key.contains("cursor") {
            return "Cursor"
        }
        if key.contains("antigravity") {
            return "Antigravity"
        }
        let trimmed = provider.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? provider.id.capitalized : trimmed
    }

    private static func shortWindowCode(for quota: CloudQuotaWindow) -> String {
        if let duration = QuotaPaceAnalyzer.inferWindowDurationSeconds(for: quota) {
            switch duration {
            case 5 * 3600:
                return "5H"
            case 24 * 3600:
                return "24H"
            case 7 * 24 * 3600:
                return "7D"
            case 30 * 24 * 3600:
                return "30D"
            default:
                break
            }
        }
        let trimmedWindow = quota.windowLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedWindow.isEmpty {
            return trimmedWindow.count <= 6 ? trimmedWindow.uppercased() : trimmedWindow
        }
        return quota.label.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
