import Foundation

public struct CustomRemoteEndpoint: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable, Equatable, CaseIterable {
        case fleetDashboard
        case gateway
        case openAICompatible
        case ollama
        case vllm
        case prometheusGPU
        case hermesDashboard
        case healthJSON
    }

    public var id: UUID
    public var name: String
    public var kind: Kind
    public var baseURL: String
    public var enabled: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        kind: Kind = .openAICompatible,
        baseURL: String,
        enabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.baseURL = baseURL
        self.enabled = enabled
    }
}

public struct AppConfig: Codable, Sendable, Equatable {
    public var pollIntervalSeconds: TimeInterval
    public var requestTimeoutSeconds: TimeInterval
    public var enableLocalGPU: Bool
    public var enableLocalRuntimes: Bool
    public var enableRemoteFleet: Bool
    public var enableCloudUsage: Bool
    public var enableCloudReachabilityProbe: Bool
    public var showFloatingWidgetOnLaunch: Bool
    public var floatingWidgetCompact: Bool
    public var floatingWidgetClickThrough: Bool
    public var fleetDashboardURL: String
    public var customEndpoints: [CustomRemoteEndpoint]
    public var enableQuotaAlerts: Bool
    public var enableThermalAlerts: Bool
    public var electricityRateCentsPerKWh: Double

    public init(
        pollIntervalSeconds: TimeInterval = 10.0,
        requestTimeoutSeconds: TimeInterval = 3.0,
        enableLocalGPU: Bool = true,
        enableLocalRuntimes: Bool = true,
        enableRemoteFleet: Bool = true,
        enableCloudUsage: Bool = true,
        enableCloudReachabilityProbe: Bool = true,
        showFloatingWidgetOnLaunch: Bool = true,
        floatingWidgetCompact: Bool = false,
        floatingWidgetClickThrough: Bool = false,
        fleetDashboardURL: String = "",
        customEndpoints: [CustomRemoteEndpoint] = [],
        enableQuotaAlerts: Bool = true,
        enableThermalAlerts: Bool = true,
        electricityRateCentsPerKWh: Double = 16.84
    ) {
        self.pollIntervalSeconds = pollIntervalSeconds.isFinite ? min(max(pollIntervalSeconds, 5.0), 300.0) : 10.0
        self.requestTimeoutSeconds = requestTimeoutSeconds.isFinite ? min(max(requestTimeoutSeconds, 1.0), 15.0) : 3.0
        self.enableLocalGPU = enableLocalGPU
        self.enableLocalRuntimes = enableLocalRuntimes
        self.enableRemoteFleet = enableRemoteFleet
        self.enableCloudUsage = enableCloudUsage
        self.enableCloudReachabilityProbe = enableCloudReachabilityProbe
        self.showFloatingWidgetOnLaunch = showFloatingWidgetOnLaunch
        self.floatingWidgetCompact = floatingWidgetCompact
        self.floatingWidgetClickThrough = floatingWidgetClickThrough
        self.fleetDashboardURL = fleetDashboardURL
        self.customEndpoints = customEndpoints
        self.enableQuotaAlerts = enableQuotaAlerts
        self.enableThermalAlerts = enableThermalAlerts
        self.electricityRateCentsPerKWh = electricityRateCentsPerKWh.isFinite
            ? min(max(electricityRateCentsPerKWh, 0.0), 500.0)
            : 16.84
    }

    private enum CodingKeys: String, CodingKey {
        case pollIntervalSeconds
        case requestTimeoutSeconds
        case enableLocalGPU
        case enableLocalRuntimes
        case enableRemoteFleet
        case enableCloudUsage
        case enableCloudReachabilityProbe
        case showFloatingWidgetOnLaunch
        case floatingWidgetCompact
        case floatingWidgetClickThrough
        case fleetDashboardURL
        case customEndpoints
        case enableQuotaAlerts
        case enableThermalAlerts
        case electricityRateCentsPerKWh
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let poll = try container.decodeIfPresent(TimeInterval.self, forKey: .pollIntervalSeconds) ?? 10.0
        let timeout = try container.decodeIfPresent(TimeInterval.self, forKey: .requestTimeoutSeconds) ?? 3.0
        self.pollIntervalSeconds = poll.isFinite ? min(max(poll, 5.0), 300.0) : 10.0
        self.requestTimeoutSeconds = timeout.isFinite ? min(max(timeout, 1.0), 15.0) : 3.0
        self.enableLocalGPU = try container.decodeIfPresent(Bool.self, forKey: .enableLocalGPU) ?? true
        self.enableLocalRuntimes = try container.decodeIfPresent(Bool.self, forKey: .enableLocalRuntimes) ?? true
        self.enableRemoteFleet = try container.decodeIfPresent(Bool.self, forKey: .enableRemoteFleet) ?? true
        self.enableCloudUsage = try container.decodeIfPresent(Bool.self, forKey: .enableCloudUsage) ?? true
        self.enableCloudReachabilityProbe = try container.decodeIfPresent(Bool.self, forKey: .enableCloudReachabilityProbe) ?? true
        self.showFloatingWidgetOnLaunch = try container.decodeIfPresent(Bool.self, forKey: .showFloatingWidgetOnLaunch) ?? true
        self.floatingWidgetCompact = try container.decodeIfPresent(Bool.self, forKey: .floatingWidgetCompact) ?? false
        self.floatingWidgetClickThrough = try container.decodeIfPresent(Bool.self, forKey: .floatingWidgetClickThrough) ?? false
        self.fleetDashboardURL = try container.decodeIfPresent(String.self, forKey: .fleetDashboardURL) ?? ""
        self.customEndpoints = try container.decodeIfPresent([CustomRemoteEndpoint].self, forKey: .customEndpoints) ?? []
        self.enableQuotaAlerts = try container.decodeIfPresent(Bool.self, forKey: .enableQuotaAlerts) ?? true
        self.enableThermalAlerts = try container.decodeIfPresent(Bool.self, forKey: .enableThermalAlerts) ?? true
        let rate = try container.decodeIfPresent(Double.self, forKey: .electricityRateCentsPerKWh) ?? 16.84
        self.electricityRateCentsPerKWh = rate.isFinite ? min(max(rate, 0.0), 500.0) : 16.84
    }

    public static let `default` = AppConfig()

    public func clamped() -> AppConfig {
        var copy = self
        copy.pollIntervalSeconds = pollIntervalSeconds.isFinite ? min(max(pollIntervalSeconds, 5.0), 300.0) : 10.0
        copy.requestTimeoutSeconds = requestTimeoutSeconds.isFinite ? min(max(requestTimeoutSeconds, 1.0), 15.0) : 3.0
        copy.electricityRateCentsPerKWh = electricityRateCentsPerKWh.isFinite
            ? min(max(electricityRateCentsPerKWh, 0.0), 500.0)
            : 16.84
        return copy
    }

    public func customAllowedHosts() -> Set<String> {
        var hosts: Set<String> = []
        let candidateURLStrings = customEndpoints
            .filter(\.enabled)
            .map(\.baseURL)
            + [fleetDashboardURL]

        for raw in candidateURLStrings {
            guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let host = AllowlistPolicy.normalizedHost(from: url) else {
                continue
            }
            if case .success = AllowlistPolicy.validateCustomEndpointURL(url) {
                hosts.insert(host)
            }
        }
        return hosts
    }
}

public final class ConfigStore: @unchecked Sendable {
    public let fileURL: URL
    private let lock = NSLock()

    public static func defaultFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("LLMMonitor", isDirectory: true)
            .appendingPathComponent("config.json", isDirectory: false)
    }

    public init(fileURL: URL = ConfigStore.defaultFileURL()) {
        self.fileURL = fileURL
    }

    public func load() -> AppConfig {
        lock.lock()
        defer { lock.unlock() }

        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            return AppConfig()
        }
        return decoded.clamped()
    }

    public func save(_ config: AppConfig) throws {
        lock.lock()
        defer { lock.unlock() }

        let sanitized = config.clamped()
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(sanitized)
        try data.write(to: fileURL, options: .atomic)
    }
}
