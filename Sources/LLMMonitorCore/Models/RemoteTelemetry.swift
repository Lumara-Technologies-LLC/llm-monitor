import Foundation

public struct RemoteGPUDevice: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var host: String
    public var index: Int
    public var name: String
    public var vramUsedMiB: Double
    public var vramTotalMiB: Double
    public var utilizationPct: Double?
    public var tempC: Double?
    public var powerDrawW: Double?
    public var powerCapW: Double?
    public var smClockMHz: Double?
    public var boundServices: [String]

    public init(
        id: String? = nil,
        host: String,
        index: Int,
        name: String,
        vramUsedMiB: Double = 0,
        vramTotalMiB: Double = 0,
        utilizationPct: Double? = nil,
        tempC: Double? = nil,
        powerDrawW: Double? = nil,
        powerCapW: Double? = nil,
        smClockMHz: Double? = nil,
        boundServices: [String] = []
    ) {
        self.id = id ?? "\(host)-\(index)"
        self.host = host
        self.index = index
        self.name = name
        self.vramUsedMiB = vramUsedMiB
        self.vramTotalMiB = vramTotalMiB
        self.utilizationPct = utilizationPct
        self.tempC = tempC
        self.powerDrawW = powerDrawW
        self.powerCapW = powerCapW
        self.smClockMHz = smClockMHz
        self.boundServices = boundServices
    }
}

public struct RemoteHostGPUSummary: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var host: String
    public var gpuCount: Int
    public var vramUsedMiB: Double
    public var vramTotalMiB: Double
    public var powerDrawW: Double
    public var powerCapW: Double
    public var maxTempC: Double
    public var devices: [RemoteGPUDevice]

    public init(
        id: String? = nil,
        host: String,
        gpuCount: Int = 0,
        vramUsedMiB: Double = 0,
        vramTotalMiB: Double = 0,
        powerDrawW: Double = 0,
        powerCapW: Double = 0,
        maxTempC: Double = 0,
        devices: [RemoteGPUDevice] = []
    ) {
        self.id = id ?? host
        self.host = host
        self.gpuCount = gpuCount
        self.vramUsedMiB = vramUsedMiB
        self.vramTotalMiB = vramTotalMiB
        self.powerDrawW = powerDrawW
        self.powerCapW = powerCapW
        self.maxTempC = maxTempC
        self.devices = devices
    }
}

public struct RemoteActiveModel: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var host: String
    public var service: String
    public var model: String
    public var port: Int
    public var status: String
    public var backend: String

    public init(
        id: String? = nil,
        host: String,
        service: String,
        model: String,
        port: Int,
        status: String = "online",
        backend: String = ""
    ) {
        self.id = id ?? "\(host):\(port):\(service):\(model)"
        self.host = host
        self.service = service
        self.model = model
        self.port = port
        self.status = status
        self.backend = backend
    }
}

public struct RemoteLaneStatus: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var active: Int
    public var queued: Int
    public var activeLimit: Int
    public var queueLimit: Int
    public var healthy: Bool?

    public init(
        id: String? = nil,
        name: String,
        active: Int = 0,
        queued: Int = 0,
        activeLimit: Int = 0,
        queueLimit: Int = 0,
        healthy: Bool? = nil
    ) {
        self.id = id ?? name
        self.name = name
        self.active = active
        self.queued = queued
        self.activeLimit = activeLimit
        self.queueLimit = queueLimit
        self.healthy = healthy
    }
}

public struct RemoteModelUsageRow: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var model: String
    public var requests: Int
    public var successCount: Int
    public var failureCount: Int
    public var promptTokens: Int64
    public var completionTokens: Int64
    public var avgDurationSeconds: Double?

    public init(
        id: String? = nil,
        model: String,
        requests: Int = 0,
        successCount: Int = 0,
        failureCount: Int = 0,
        promptTokens: Int64 = 0,
        completionTokens: Int64 = 0,
        avgDurationSeconds: Double? = nil
    ) {
        self.id = id ?? model
        self.model = model
        self.requests = requests
        self.successCount = successCount
        self.failureCount = failureCount
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.avgDurationSeconds = avgDurationSeconds
    }
}

public struct RemoteSidecarUsageRow: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var service: String
    public var host: String
    public var category: String
    public var requests: Int
    public var models: [String]
    public var lastSeenAt: String?

    public init(
        id: String? = nil,
        service: String,
        host: String,
        category: String,
        requests: Int = 0,
        models: [String] = [],
        lastSeenAt: String? = nil
    ) {
        self.id = id ?? "\(host):\(service)"
        self.service = service
        self.host = host
        self.category = category
        self.requests = requests
        self.models = models
        self.lastSeenAt = lastSeenAt
    }
}

public struct RemoteServerNodeStatus: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var baseURL: String
    public var health: SourceHealth
    public var latencyMs: Double?
    public var detail: String?
    public var loadedModels: [String]
    public var kvCacheUsagePct: Double?
    public var requestsRunning: Int?
    public var requestsWaiting: Int?

    public init(
        id: String,
        name: String,
        baseURL: String,
        health: SourceHealth = .offline,
        latencyMs: Double? = nil,
        detail: String? = nil,
        loadedModels: [String] = [],
        kvCacheUsagePct: Double? = nil,
        requestsRunning: Int? = nil,
        requestsWaiting: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.health = health
        self.latencyMs = latencyMs
        self.detail = detail
        self.loadedModels = loadedModels
        self.kvCacheUsagePct = kvCacheUsagePct
        self.requestsRunning = requestsRunning
        self.requestsWaiting = requestsWaiting
    }
}

public struct RemoteTelemetry: Codable, Sendable, Equatable {
    public var fleetMode: String?
    public var totalGPUs: Int
    public var totalVRAMUsedMiB: Double
    public var totalVRAMTotalMiB: Double
    public var totalPowerDrawW: Double
    public var totalPowerCapW: Double
    public var maxTempC: Double
    public var hosts: [RemoteHostGPUSummary]
    public var activeModels: [RemoteActiveModel]
    public var lanes: [RemoteLaneStatus]
    public var requests24h: Int
    public var requests7d: Int
    public var inputTokens24h: Int64
    public var outputTokens24h: Int64
    public var successRatePct: Double?
    public var gatewayCachedRatioPct: Double?
    public var usageByModel24h: [RemoteModelUsageRow]
    public var sidecarUsage24h: [RemoteSidecarUsageRow]
    public var directNodes: [RemoteServerNodeStatus]
    public var alertsCount: Int

    public init(
        fleetMode: String? = nil,
        totalGPUs: Int = 0,
        totalVRAMUsedMiB: Double = 0,
        totalVRAMTotalMiB: Double = 0,
        totalPowerDrawW: Double = 0,
        totalPowerCapW: Double = 0,
        maxTempC: Double = 0,
        hosts: [RemoteHostGPUSummary] = [],
        activeModels: [RemoteActiveModel] = [],
        lanes: [RemoteLaneStatus] = [],
        requests24h: Int = 0,
        requests7d: Int = 0,
        inputTokens24h: Int64 = 0,
        outputTokens24h: Int64 = 0,
        successRatePct: Double? = nil,
        gatewayCachedRatioPct: Double? = nil,
        usageByModel24h: [RemoteModelUsageRow] = [],
        sidecarUsage24h: [RemoteSidecarUsageRow] = [],
        directNodes: [RemoteServerNodeStatus] = [],
        alertsCount: Int = 0
    ) {
        self.fleetMode = fleetMode
        self.totalGPUs = totalGPUs
        self.totalVRAMUsedMiB = totalVRAMUsedMiB
        self.totalVRAMTotalMiB = totalVRAMTotalMiB
        self.totalPowerDrawW = totalPowerDrawW
        self.totalPowerCapW = totalPowerCapW
        self.maxTempC = maxTempC
        self.hosts = hosts
        self.activeModels = activeModels
        self.lanes = lanes
        self.requests24h = requests24h
        self.requests7d = requests7d
        self.inputTokens24h = inputTokens24h
        self.outputTokens24h = outputTokens24h
        self.successRatePct = successRatePct
        self.gatewayCachedRatioPct = gatewayCachedRatioPct
        self.usageByModel24h = usageByModel24h
        self.sidecarUsage24h = sidecarUsage24h
        self.directNodes = directNodes
        self.alertsCount = alertsCount
    }

    public static let empty = RemoteTelemetry()
}
