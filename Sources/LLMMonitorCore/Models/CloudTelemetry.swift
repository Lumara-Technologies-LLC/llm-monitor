import Foundation

public func normalizeEpochTimestamp(_ raw: Double?) -> Date? {
    guard let raw, raw.isFinite, raw > 0 else {
        return nil
    }
    if raw < 10_000_000_000 {
        return Date(timeIntervalSince1970: raw)
    }
    return Date(timeIntervalSince1970: raw / 1000.0)
}

public enum QuotaStatus: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case ok
    case warning
    case exhausted
    case unknown
}

public struct CloudQuotaWindow: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var provider: String
    public var limitId: String
    public var label: String
    public var windowLabel: String
    public var usedFraction: Double?
    public var status: QuotaStatus
    public var resetsAt: Date?
    public var recordedAt: Date?

    public init(
        id: String? = nil,
        provider: String,
        limitId: String,
        label: String,
        windowLabel: String,
        usedFraction: Double? = nil,
        status: QuotaStatus = .unknown,
        resetsAt: Date? = nil,
        recordedAt: Date? = nil
    ) {
        self.id = id ?? "\(provider):\(limitId)"
        self.provider = provider
        self.limitId = limitId
        self.label = label
        self.windowLabel = windowLabel
        self.usedFraction = usedFraction
        self.status = status
        self.resetsAt = resetsAt
        self.recordedAt = recordedAt
    }
}

public struct CloudModelUsageSummary: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var sourceTool: String
    public var provider: String
    public var model: String
    public var isCloud: Bool
    public var requests24h: Int
    public var requests7d: Int
    public var inputTokens24h: Int64
    public var outputTokens24h: Int64
    public var cacheReadTokens24h: Int64
    public var estimatedCostUSD24h: Double
    public var estimatedCostUSD7d: Double
    public var avgTokensPerSec: Double?
    public var avgTTFTMs: Double?

    public init(
        id: String? = nil,
        sourceTool: String,
        provider: String,
        model: String,
        isCloud: Bool = true,
        requests24h: Int = 0,
        requests7d: Int = 0,
        inputTokens24h: Int64 = 0,
        outputTokens24h: Int64 = 0,
        cacheReadTokens24h: Int64 = 0,
        estimatedCostUSD24h: Double = 0,
        estimatedCostUSD7d: Double = 0,
        avgTokensPerSec: Double? = nil,
        avgTTFTMs: Double? = nil
    ) {
        self.id = id ?? "\(sourceTool):\(provider):\(model)"
        self.sourceTool = sourceTool
        self.provider = provider
        self.model = model
        self.isCloud = isCloud
        self.requests24h = requests24h
        self.requests7d = requests7d
        self.inputTokens24h = inputTokens24h
        self.outputTokens24h = outputTokens24h
        self.cacheReadTokens24h = cacheReadTokens24h
        self.estimatedCostUSD24h = estimatedCostUSD24h
        self.estimatedCostUSD7d = estimatedCostUSD7d
        self.avgTokensPerSec = avgTokensPerSec
        self.avgTTFTMs = avgTTFTMs
    }
}

public struct CloudProviderSummary: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var displayName: String
    public var health: SourceHealth
    public var reachabilityLatencyMs: Double?
    public var quotas: [CloudQuotaWindow]
    public var requests24h: Int
    public var tokens24h: Int64
    public var estimatedCostUSD24h: Double

    public init(
        id: String,
        displayName: String,
        health: SourceHealth = .unconfigured,
        reachabilityLatencyMs: Double? = nil,
        quotas: [CloudQuotaWindow] = [],
        requests24h: Int = 0,
        tokens24h: Int64 = 0,
        estimatedCostUSD24h: Double = 0
    ) {
        self.id = id
        self.displayName = displayName
        self.health = health
        self.reachabilityLatencyMs = reachabilityLatencyMs
        self.quotas = quotas
        self.requests24h = requests24h
        self.tokens24h = tokens24h
        self.estimatedCostUSD24h = estimatedCostUSD24h
    }
}

public struct CloudTelemetry: Codable, Sendable, Equatable {
    public var providers: [CloudProviderSummary]
    public var modelBreakdown: [CloudModelUsageSummary]
    public var totalRequests24h: Int
    public var totalInputTokens24h: Int64
    public var totalOutputTokens24h: Int64
    public var totalEstimatedCostUSD24h: Double
    public var totalEstimatedCostUSD7d: Double

    public init(
        providers: [CloudProviderSummary] = [],
        modelBreakdown: [CloudModelUsageSummary] = [],
        totalRequests24h: Int = 0,
        totalInputTokens24h: Int64 = 0,
        totalOutputTokens24h: Int64 = 0,
        totalEstimatedCostUSD24h: Double = 0,
        totalEstimatedCostUSD7d: Double = 0
    ) {
        self.providers = providers
        self.modelBreakdown = modelBreakdown
        self.totalRequests24h = totalRequests24h
        self.totalInputTokens24h = totalInputTokens24h
        self.totalOutputTokens24h = totalOutputTokens24h
        self.totalEstimatedCostUSD24h = totalEstimatedCostUSD24h
        self.totalEstimatedCostUSD7d = totalEstimatedCostUSD7d
    }

    public static let empty = CloudTelemetry()
}
