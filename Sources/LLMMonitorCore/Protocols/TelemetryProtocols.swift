import Foundation

public struct HTTPResponseData: Sendable, Equatable {
    public var statusCode: Int
    public var data: Data
    public var latencyMs: Double

    public init(statusCode: Int, data: Data = Data(), latencyMs: Double = 0) {
        self.statusCode = statusCode
        self.data = data
        self.latencyMs = latencyMs
    }
}

public protocol HTTPTransport: Sendable {
    func get(url: URL, timeout: TimeInterval) async throws -> HTTPResponseData
    func head(url: URL, timeout: TimeInterval) async throws -> HTTPResponseData
}

public struct IOKitGPUReading: Sendable, Equatable {
    public var model: String
    public var coreCount: Int
    public var deviceUtilizationPct: Double
    public var rendererUtilizationPct: Double?
    public var tilerUtilizationPct: Double?
    public var allocMemoryBytes: UInt64
    public var inUseMemoryBytes: UInt64
    public var recoveryCount: Int

    public init(
        model: String,
        coreCount: Int,
        deviceUtilizationPct: Double,
        rendererUtilizationPct: Double? = nil,
        tilerUtilizationPct: Double? = nil,
        allocMemoryBytes: UInt64 = 0,
        inUseMemoryBytes: UInt64 = 0,
        recoveryCount: Int = 0
    ) {
        self.model = model
        self.coreCount = coreCount
        self.deviceUtilizationPct = deviceUtilizationPct
        self.rendererUtilizationPct = rendererUtilizationPct
        self.tilerUtilizationPct = tilerUtilizationPct
        self.allocMemoryBytes = allocMemoryBytes
        self.inUseMemoryBytes = inUseMemoryBytes
        self.recoveryCount = recoveryCount
    }
}

public struct SystemMemoryReading: Sendable, Equatable {
    public var totalBytes: UInt64
    public var usedBytes: UInt64
    public var pressure: MemoryPressureLevel
    public var thermalState: ThermalLevel

    public init(
        totalBytes: UInt64,
        usedBytes: UInt64,
        pressure: MemoryPressureLevel,
        thermalState: ThermalLevel
    ) {
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.pressure = pressure
        self.thermalState = thermalState
    }
}

public protocol LocalHardwareReader: Sendable {
    func readGPU() throws -> IOKitGPUReading
    func readSystemMemoryAndThermal() -> SystemMemoryReading
    func listLLMProcesses() -> [LocalProcessInfo]
}

public enum SQLiteValue: Sendable, Equatable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)

    public var intValue: Int64? {
        switch self {
        case .int(let value):
            return value
        case .double(let value):
            guard value.isFinite else { return nil }
            return Int64(value)
        case .text, .null:
            return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let value):
            return value
        case .int(let value):
            return Double(value)
        case .text, .null:
            return nil
        }
    }

    public var stringValue: String? {
        switch self {
        case .text(let value):
            return value
        case .null, .int, .double:
            return nil
        }
    }
}

public protocol SQLiteQuerying: Sendable {
    func queryRows(databasePath: String, sql: String) throws -> [[String: SQLiteValue]]
}

public protocol FileSystemReading: Sendable {
    func fileExists(atPath: String) -> Bool
    func modificationDate(atPath: String) -> Date?
    func fileSize(atPath: String) -> UInt64?
    func listFiles(inDirectory: String, matchingExtension: String?, maxDepth: Int) -> [String]
    func readData(atPath: String, maxBytes: Int?) throws -> Data
}

public extension FileSystemReading {
    func readTailData(atPath path: String, maxBytes: Int) throws -> Data {
        let data = try readData(atPath: path, maxBytes: nil)
        guard maxBytes > 0, data.count > maxBytes else {
            return maxBytes <= 0 ? Data() : data
        }
        return Data(data.suffix(maxBytes))
    }
}

public protocol TelemetryCollector: Sendable {
    associatedtype Output: Sendable
    func collect(config: AppConfig, now: Date) async -> (Output, [SourceStatus])
}
