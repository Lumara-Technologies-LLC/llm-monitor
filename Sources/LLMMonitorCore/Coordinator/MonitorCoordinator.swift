import Foundation

public enum PollingActivityMode: Sendable, Equatable {
    case active
    case hudOnly
    case menuBarOnly
    case paused
}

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
    private static let minimumPollIntervalSeconds: TimeInterval = 5.0
    private static let hudOnlyMinIntervalSeconds: TimeInterval = 20.0
    private static let menuBarOnlyMinIntervalSeconds: TimeInterval = 30.0
    private static let resumeRefreshThresholdSeconds: TimeInterval = 5.0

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
    private var activityMode: PollingActivityMode = .active
    private var isLowPowerMode: Bool = false
    private var lastFullRefreshAt: Date?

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

    public func currentActivityMode() -> PollingActivityMode {
        activityMode
    }

    public func currentLowPowerMode() -> Bool {
        isLowPowerMode
    }

    public func setLowPowerMode(_ enabled: Bool) {
        guard enabled != isLowPowerMode else { return }
        isLowPowerMode = enabled
        guard activityMode != .paused, let handler = snapshotHandler else { return }
        schedulePollingLoop(onSnapshot: handler, immediateRefresh: false)
    }

    public func latestSnapshot() -> TelemetrySnapshot {
        lastSnapshot
    }

    public func setActivityMode(_ mode: PollingActivityMode) {
        guard mode != activityMode else { return }
        let previous = activityMode
        activityMode = mode

        guard let handler = snapshotHandler else { return }

        switch mode {
        case .paused:
            pollingTask?.cancel()
            pollingTask = nil
        case .active:
            let needsImmediate: Bool
            if previous == .paused || previous == .menuBarOnly || previous == .hudOnly {
                if let lastFullRefreshAt {
                    needsImmediate = Date().timeIntervalSince(lastFullRefreshAt) >= Self.resumeRefreshThresholdSeconds
                } else {
                    needsImmediate = true
                }
            } else {
                needsImmediate = false
            }
            schedulePollingLoop(onSnapshot: handler, immediateRefresh: needsImmediate)
        case .hudOnly:
            let needsImmediate = (previous == .paused)
            schedulePollingLoop(onSnapshot: handler, immediateRefresh: needsImmediate)
        case .menuBarOnly:
            let needsImmediate = (previous == .paused)
            schedulePollingLoop(onSnapshot: handler, immediateRefresh: needsImmediate)
        }
    }

    public func refreshNow(forceNodesRefresh: Bool = true) async -> TelemetrySnapshot {
        let activeConfig = config
        customHostsBox.update(activeConfig.customAllowedHosts())
        let now = Date()
        let includeDetailedCollectors = forceNodesRefresh || activityMode == .active || lastFullRefreshAt == nil
        let includeCloudForHUD = includeDetailedCollectors || activityMode == .hudOnly

        enum ScopeResult: Sendable {
            case gpu(LocalGPUStatus, [SourceStatus])
            case runtimes(LocalRuntimeCollectionOutput, [SourceStatus])
            case remote(RemoteTelemetry, [SourceStatus])
            case cloud(CloudTelemetry, [SourceStatus])
        }

        var gpuStatus = LocalGPUStatus.empty
        var gpuSources: [SourceStatus] = []
        var runtimeOutput = includeDetailedCollectors
            ? LocalRuntimeCollectionOutput.empty
            : LocalRuntimeCollectionOutput(
                runtimes: lastSnapshot.local.runtimes,
                processes: lastSnapshot.local.runningProcesses
            )
        var runtimeSources: [SourceStatus] = includeDetailedCollectors
            ? []
            : lastSnapshot.sources.filter { $0.scope == .local && $0.id != "local-gpu" }
        var remoteTelemetry = RemoteTelemetry.empty
        var remoteSources: [SourceStatus] = []
        var cloudTelemetry = includeCloudForHUD ? CloudTelemetry.empty : lastSnapshot.cloud
        var cloudSources: [SourceStatus] = includeCloudForHUD
            ? []
            : lastSnapshot.sources.filter { $0.scope == .cloud }

        let gpuCollector = self.gpuCollector
        let localRuntimeCollector = self.localRuntimeCollector
        let remoteCollector = self.remoteCollector
        let cloudCollector = self.cloudCollector

        await withTaskGroup(of: ScopeResult.self) { group in
            group.addTask {
                let (gpu, sources) = await gpuCollector.collect(config: activeConfig, now: now)
                return .gpu(gpu, sources)
            }
            if includeDetailedCollectors {
                group.addTask {
                    let (runtimes, sources) = await localRuntimeCollector.collect(config: activeConfig, now: now)
                    return .runtimes(runtimes, sources)
                }
            }
            group.addTask {
                let (remote, sources) = await remoteCollector.collect(
                    config: activeConfig,
                    now: now,
                    forceNodesRefresh: forceNodesRefresh,
                    menuBarOnly: !includeDetailedCollectors
                )
                return .remote(remote, sources)
            }
            if includeCloudForHUD {
                group.addTask {
                    let (cloud, sources) = await cloudCollector.collect(
                        config: activeConfig,
                        now: now,
                        forceRefresh: forceNodesRefresh
                    )
                    return .cloud(cloud, sources)
                }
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

        if includeDetailedCollectors {
            lastFullRefreshAt = now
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
        snapshotHandler = onSnapshot
        guard activityMode != .paused else {
            pollingTask?.cancel()
            pollingTask = nil
            return
        }
        schedulePollingLoop(onSnapshot: onSnapshot, immediateRefresh: true)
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

    private func effectivePollIntervalSeconds() -> TimeInterval {
        let rawInterval = config.pollIntervalSeconds
        let safeInterval = rawInterval.isFinite ? rawInterval : 10.0
        let clampedInterval = min(max(safeInterval, Self.minimumPollIntervalSeconds), 300.0)
        switch activityMode {
        case .active:
            if isLowPowerMode {
                return min(max(clampedInterval * 2.0, 20.0), 300.0)
            }
            return clampedInterval
        case .hudOnly:
            let base = max(clampedInterval * 2.0, Self.hudOnlyMinIntervalSeconds)
            if isLowPowerMode {
                return min(max(base, 45.0), 300.0)
            }
            return min(base, 300.0)
        case .menuBarOnly, .paused:
            let base = max(clampedInterval, Self.menuBarOnlyMinIntervalSeconds)
            if isLowPowerMode {
                return min(max(base, 60.0), 300.0)
            }
            return base
        }
    }

    private func schedulePollingLoop(
        onSnapshot: @escaping @Sendable (TelemetrySnapshot) -> Void,
        immediateRefresh: Bool
    ) {
        pollingTask?.cancel()
        pollingTask = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }

            if immediateRefresh {
                let initial = await self.refreshNow(forceNodesRefresh: true)
                guard !Task.isCancelled else { return }
                onSnapshot(initial)
            }

            while !Task.isCancelled {
                let mode = await self.currentActivityMode()
                if mode == .paused {
                    break
                }

                let sleepSeconds = await self.effectivePollIntervalSeconds()
                let lowPower = await self.currentLowPowerMode()
                let toleranceSeconds = max(1.0, sleepSeconds * (lowPower ? 0.30 : 0.20))
                try? await Task.sleep(for: .seconds(sleepSeconds), tolerance: .seconds(toleranceSeconds))
                guard !Task.isCancelled else { break }

                let currentMode = await self.currentActivityMode()
                if currentMode == .paused {
                    break
                }

                let tickSnapshot = await self.refreshNow(forceNodesRefresh: false)
                guard !Task.isCancelled else { break }
                onSnapshot(tickSnapshot)
            }
        }
    }
}
