import Foundation

public enum SourceHealth: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case online
    case degraded
    case offline
    case unconfigured
}

public enum TelemetryScope: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case local
    case remote
    case cloud
}

public enum DashboardTab: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case overview
    case local
    case remote
    case cloud
}

public struct SourceStatus: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var scope: TelemetryScope
    public var health: SourceHealth
    public var latencyMs: Double?
    public var lastSuccessAt: Date?
    public var message: String?

    public init(
        id: String,
        name: String,
        scope: TelemetryScope,
        health: SourceHealth,
        latencyMs: Double? = nil,
        lastSuccessAt: Date? = nil,
        message: String? = nil
    ) {
        self.id = id
        self.name = name
        self.scope = scope
        self.health = health
        self.latencyMs = latencyMs
        self.lastSuccessAt = lastSuccessAt
        self.message = message
    }
}

public struct TelemetrySnapshot: Codable, Sendable, Equatable {
    public var generatedAt: Date
    public var local: LocalTelemetry
    public var remote: RemoteTelemetry
    public var cloud: CloudTelemetry
    public var sources: [SourceStatus]

    public init(
        generatedAt: Date = Date(),
        local: LocalTelemetry = .empty,
        remote: RemoteTelemetry = .empty,
        cloud: CloudTelemetry = .empty,
        sources: [SourceStatus] = []
    ) {
        self.generatedAt = generatedAt
        self.local = local
        self.remote = remote
        self.cloud = cloud
        self.sources = sources
    }

    public static let empty = TelemetrySnapshot(
        generatedAt: Date(timeIntervalSince1970: 0),
        local: .empty,
        remote: .empty,
        cloud: .empty,
        sources: []
    )

    public var overallHealth: SourceHealth {
        let configured = sources.filter { $0.health != .unconfigured }
        guard !configured.isEmpty else {
            return .unconfigured
        }
        if configured.allSatisfy({ $0.health == .online }) {
            return .online
        }
        if configured.allSatisfy({ $0.health == .offline }) {
            return .offline
        }
        return .degraded
    }

    public var activeLocalModelsCount: Int {
        local.runtimes.reduce(0) { count, runtime in
            count + runtime.loadedModels.filter(\.isLoaded).count
        }
    }

    public var activeRemoteModelsCount: Int {
        remote.activeModels.count
    }

    public var exhaustedQuotaCount: Int {
        cloud.providers.reduce(0) { count, provider in
            count + provider.quotas.filter { $0.status == .exhausted }.count
        }
    }
}
