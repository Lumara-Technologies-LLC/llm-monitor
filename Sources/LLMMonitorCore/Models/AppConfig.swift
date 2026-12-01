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
    public var fleetDashboardURL: String
    public var customEndpoints: [CustomRemoteEndpoint]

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
        fleetDashboardURL: String = "",
        customEndpoints: [CustomRemoteEndpoint] = []
    ) {
        self.pollIntervalSeconds = pollIntervalSeconds.isFinite ? min(max(pollIntervalSeconds, 3.0), 300.0) : 10.0
        self.requestTimeoutSeconds = requestTimeoutSeconds.isFinite ? min(max(requestTimeoutSeconds, 1.0), 15.0) : 3.0
        self.enableLocalGPU = enableLocalGPU
        self.enableLocalRuntimes = enableLocalRuntimes
        self.enableRemoteFleet = enableRemoteFleet
        self.enableCloudUsage = enableCloudUsage
        self.enableCloudReachabilityProbe = enableCloudReachabilityProbe
        self.showFloatingWidgetOnLaunch = showFloatingWidgetOnLaunch
        self.floatingWidgetCompact = floatingWidgetCompact
        self.fleetDashboardURL = fleetDashboardURL
        self.customEndpoints = customEndpoints
    }

    public static let `default` = AppConfig()

    public func clamped() -> AppConfig {
        var copy = self
        copy.pollIntervalSeconds = pollIntervalSeconds.isFinite ? min(max(pollIntervalSeconds, 3.0), 300.0) : 10.0
        copy.requestTimeoutSeconds = requestTimeoutSeconds.isFinite ? min(max(requestTimeoutSeconds, 1.0), 15.0) : 3.0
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
