import Foundation

private final class CustomHostsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var hosts: Set<String>

    init(initialHosts: Set<String> = []) {
        self.hosts = initialHosts
    }

    func currentHosts() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return hosts
    }

    func update(_ newHosts: Set<String>) {
        lock.lock()
        self.hosts = newHosts
        lock.unlock()
    }
}

public actor MonitorCoordinator {
    private static let maxUtilizationHistorySamples = 30

    private var config: AppConfig
    private let gpuCollector: AppleSiliconGPUCollector
    private let localRuntimeCollector: LocalRuntimeCollector
    private let remoteCollector: RemoteFleetCollector
    private let cloudCollector: CloudUsageCollector
    private let configStore: ConfigStore
    private let customHostsBox: CustomHostsBox

    private var utilizationHistory: [Double] = []
    private var lastSnapshot: TelemetrySnapshot = .empty
    private var pollingTask: Task<Void, Never>?
    private var snapshotHandler: (@Sendable (TelemetrySnapshot) -> Void)?

    public static func makeDefault(configStore: ConfigStore = ConfigStore()) -> MonitorCoordinator {
        let initialConfig = configStore.load()
        return MonitorCoordinator(config: initialConfig, configStore: configStore)
    }

    public init(
        config: AppConfig = ConfigStore().load(),
        gpuCollector: AppleSiliconGPUCollector? = nil,
        localRuntimeCollector: LocalRuntimeCollector? = nil,
        remoteCollector: RemoteFleetCollector? = nil,
        cloudCollector: CloudUsageCollector? = nil,
        configStore: ConfigStore = ConfigStore()
    ) {
        let clampedConfig = config.clamped()
        let hostsBox = CustomHostsBox(initialHosts: clampedConfig.customAllowedHosts())
        let sharedTransport = URLSessionHTTPTransport(customAllowedHostsProvider: {
            hostsBox.currentHosts()
        })

        self.config = clampedConfig
        self.customHostsBox = hostsBox
        self.gpuCollector = gpuCollector ?? AppleSiliconGPUCollector()
        self.localRuntimeCollector = localRuntimeCollector ?? LocalRuntimeCollector(transport: sharedTransport)
        self.remoteCollector = remoteCollector ?? RemoteFleetCollector(transport: sharedTransport)
        self.cloudCollector = cloudCollector ?? CloudUsageCollector(transport: sharedTransport)
        self.configStore = configStore
    }

    public func currentConfig() -> AppConfig {
        config
    }

    public func latestSnapshot() -> TelemetrySnapshot {
        lastSnapshot
    }

    public func refreshNow(forceNodesRefresh: Bool = true) async -> TelemetrySnapshot {
        let activeConfig = config
        customHostsBox.update(activeConfig.customAllowedHosts())
        let now = Date()

        enum ScopeResult: Sendable {
            case gpu(LocalGPUStatus, [SourceStatus])
            case runtimes(LocalRuntimeCollectionOutput, [SourceStatus])
            case remote(RemoteTelemetry, [SourceStatus])
            case cloud(CloudTelemetry, [SourceStatus])
        }

        var gpuStatus = LocalGPUStatus.empty
        var gpuSources: [SourceStatus] = []
        var runtimeOutput = LocalRuntimeCollectionOutput.empty
        var runtimeSources: [SourceStatus] = []
        var remoteTelemetry = RemoteTelemetry.empty
        var remoteSources: [SourceStatus] = []
        var cloudTelemetry = CloudTelemetry.empty
        var cloudSources: [SourceStatus] = []

        let gpuCollector = self.gpuCollector
        let localRuntimeCollector = self.localRuntimeCollector
        let remoteCollector = self.remoteCollector
        let cloudCollector = self.cloudCollector

        await withTaskGroup(of: ScopeResult.self) { group in
            group.addTask {
                let (gpu, sources) = await gpuCollector.collect(config: activeConfig, now: now)
                return .gpu(gpu, sources)
            }
            group.addTask {
                let (runtimes, sources) = await localRuntimeCollector.collect(config: activeConfig, now: now)
                return .runtimes(runtimes, sources)
            }
            group.addTask {
                let (remote, sources) = await remoteCollector.collect(
                    config: activeConfig,
                    now: now,
                    forceNodesRefresh: forceNodesRefresh
                )
                return .remote(remote, sources)
            }
            group.addTask {
                let (cloud, sources) = await cloudCollector.collect(config: activeConfig, now: now)
                return .cloud(cloud, sources)
            }

            for await result in group {
                switch result {
                case .gpu(let gpu, let sources):
                    gpuStatus = gpu
                    gpuSources = sources
                case .runtimes(let runtimes, let sources):
                    runtimeOutput = runtimes
                    runtimeSources = sources
                case .remote(let remote, let sources):
                    remoteTelemetry = remote
                    remoteSources = sources
                case .cloud(let cloud, let sources):
                    cloudTelemetry = cloud
                    cloudSources = sources
                }
            }
        }

        if gpuStatus.available {
            let clampedUtil = min(max(gpuStatus.deviceUtilizationPct, 0), 100)
            utilizationHistory.append(clampedUtil)
            if utilizationHistory.count > Self.maxUtilizationHistorySamples {
                utilizationHistory.removeFirst(utilizationHistory.count - Self.maxUtilizationHistorySamples)
            }
        }

        let localTelemetry = LocalTelemetry(
            gpu: gpuStatus,
            runtimes: runtimeOutput.runtimes,
            runningProcesses: runtimeOutput.processes,
            utilizationHistory: utilizationHistory
        )

        let combinedSources = gpuSources + runtimeSources + remoteSources + cloudSources
        let snapshot = TelemetrySnapshot(
            generatedAt: now,
            local: localTelemetry,
            remote: remoteTelemetry,
            cloud: cloudTelemetry,
            sources: combinedSources
        )
        lastSnapshot = snapshot
        return snapshot
    }

    public func startPolling(onSnapshot: @escaping @Sendable (TelemetrySnapshot) -> Void) {
        pollingTask?.cancel()
        snapshotHandler = onSnapshot

        pollingTask = Task { [weak self] in
            guard let self else { return }

            let initial = await self.refreshNow(forceNodesRefresh: true)
            guard !Task.isCancelled else { return }
            onSnapshot(initial)

            while !Task.isCancelled {
                let rawInterval = await self.currentConfig().pollIntervalSeconds
                let safeInterval = rawInterval.isFinite ? rawInterval : 10.0
                let clampedInterval = min(max(safeInterval, 3.0), 300.0)
                let sleepSeconds = clampedInterval.isFinite ? clampedInterval : 10.0
                try? await Task.sleep(for: .seconds(sleepSeconds))
                guard !Task.isCancelled else { break }

                let tickSnapshot = await self.refreshNow(forceNodesRefresh: false)
                guard !Task.isCancelled else { break }
                onSnapshot(tickSnapshot)
            }
        }
    }

    public func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
        snapshotHandler = nil
    }

    public func updateConfig(_ newConfig: AppConfig) {
        let sanitized = newConfig.clamped()
        self.config = sanitized
        customHostsBox.update(sanitized.customAllowedHosts())
        try? configStore.save(sanitized)

        if let handler = snapshotHandler {
            startPolling(onSnapshot: handler)
        }
    }
}
