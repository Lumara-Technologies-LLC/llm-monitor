import Foundation

public enum ThermalLevel: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case nominal
    case fair
    case serious
    case critical
    case unknown
}

public enum MemoryPressureLevel: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case nominal
    case warning
    case critical
    case unknown
}

public struct LocalGPUStatus: Codable, Sendable, Equatable {
    public var name: String
    public var coreCount: Int
    public var deviceUtilizationPct: Double
    public var rendererUtilizationPct: Double?
    public var tilerUtilizationPct: Double?
    public var gpuAllocBytes: UInt64
    public var gpuInUseBytes: UInt64
    public var unifiedMemoryTotalBytes: UInt64
    public var unifiedMemoryUsedBytes: UInt64
    public var memoryPressure: MemoryPressureLevel
    public var thermalState: ThermalLevel
    public var recoveryCount: Int
    public var available: Bool

    public init(
        name: String = "Apple Silicon GPU",
        coreCount: Int = 0,
        deviceUtilizationPct: Double = 0,
        rendererUtilizationPct: Double? = nil,
        tilerUtilizationPct: Double? = nil,
        gpuAllocBytes: UInt64 = 0,
        gpuInUseBytes: UInt64 = 0,
        unifiedMemoryTotalBytes: UInt64 = 0,
        unifiedMemoryUsedBytes: UInt64 = 0,
        memoryPressure: MemoryPressureLevel = .unknown,
        thermalState: ThermalLevel = .unknown,
        recoveryCount: Int = 0,
        available: Bool = false
    ) {
        self.name = name
        self.coreCount = coreCount
        self.deviceUtilizationPct = deviceUtilizationPct
        self.rendererUtilizationPct = rendererUtilizationPct
        self.tilerUtilizationPct = tilerUtilizationPct
        self.gpuAllocBytes = gpuAllocBytes
        self.gpuInUseBytes = gpuInUseBytes
        self.unifiedMemoryTotalBytes = unifiedMemoryTotalBytes
        self.unifiedMemoryUsedBytes = unifiedMemoryUsedBytes
        self.memoryPressure = memoryPressure
        self.thermalState = thermalState
        self.recoveryCount = recoveryCount
        self.available = available
    }

    public static let empty = LocalGPUStatus()
}

public struct LocalRuntimeModel: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var runtime: String
    public var vramBytes: UInt64?
    public var contextLength: Int?
    public var isLoaded: Bool

    public init(
        id: String? = nil,
        name: String,
        runtime: String,
        vramBytes: UInt64? = nil,
        contextLength: Int? = nil,
        isLoaded: Bool = true
    ) {
        self.id = id ?? "\(runtime):\(name)"
        self.name = name
        self.runtime = runtime
        self.vramBytes = vramBytes
        self.contextLength = contextLength
        self.isLoaded = isLoaded
    }
}

public struct LocalRuntimeStatus: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var endpoint: String
    public var health: SourceHealth
    public var loadedModels: [LocalRuntimeModel]
    public var availableModels: [String]
    public var recentRequestCount24h: Int
    public var errorDetail: String?

    public init(
        id: String,
        name: String,
        endpoint: String,
        health: SourceHealth = .offline,
        loadedModels: [LocalRuntimeModel] = [],
        availableModels: [String] = [],
        recentRequestCount24h: Int = 0,
        errorDetail: String? = nil
    ) {
        self.id = id
        self.name = name
        self.endpoint = endpoint
        self.health = health
        self.loadedModels = loadedModels
        self.availableModels = availableModels
        self.recentRequestCount24h = recentRequestCount24h
        self.errorDetail = errorDetail
    }
}

public struct LocalProcessInfo: Codable, Sendable, Equatable, Identifiable {
    public var id: Int32
    public var name: String
    public var command: String
    public var category: String
    public var instanceCount: Int

    public init(
        id: Int32,
        name: String,
        command: String,
        category: String = "runtime",
        instanceCount: Int = 1
    ) {
        self.id = id
        self.name = name
        self.command = command
        self.category = category
        self.instanceCount = instanceCount
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case command
        case category
        case instanceCount
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(Int32.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.command = try container.decode(String.self, forKey: .command)
        self.category = try container.decodeIfPresent(String.self, forKey: .category) ?? "runtime"
        self.instanceCount = try container.decodeIfPresent(Int.self, forKey: .instanceCount) ?? 1
    }
}

public struct LocalRuntimeCollectionOutput: Sendable, Equatable {
    public let runtimes: [LocalRuntimeStatus]
    public let processes: [LocalProcessInfo]

    public init(
        runtimes: [LocalRuntimeStatus] = [],
        processes: [LocalProcessInfo] = []
    ) {
        self.runtimes = runtimes
        self.processes = processes
    }

    public static let empty = LocalRuntimeCollectionOutput()
}

public struct LocalTelemetry: Codable, Sendable, Equatable {
    public var gpu: LocalGPUStatus
    public var runtimes: [LocalRuntimeStatus]
    public var runningProcesses: [LocalProcessInfo]
    public var utilizationHistory: [Double]

    public init(
        gpu: LocalGPUStatus = .empty,
        runtimes: [LocalRuntimeStatus] = [],
        runningProcesses: [LocalProcessInfo] = [],
        utilizationHistory: [Double] = []
    ) {
        self.gpu = gpu
        self.runtimes = runtimes
        self.runningProcesses = runningProcesses
        self.utilizationHistory = utilizationHistory
    }

    public static let empty = LocalTelemetry()
}
