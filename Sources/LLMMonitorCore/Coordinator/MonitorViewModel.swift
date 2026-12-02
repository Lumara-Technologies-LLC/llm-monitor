import Foundation
import Observation

@MainActor
@Observable
public final class MonitorViewModel {
    public private(set) var snapshot: TelemetrySnapshot = .empty
    public private(set) var isRefreshing: Bool = false
    public private(set) var lastUpdated: Date?
    public var config: AppConfig
    public var isFloatingWidgetVisible: Bool {
        didSet {
            if oldValue != isFloatingWidgetVisible {
                syncPollingActivityMode()
            }
        }
    }
    public var selectedTab: DashboardTab = .overview

    private let coordinator: MonitorCoordinator
    private let configStore: ConfigStore
    private let probeService: EndpointProbeService
    private var pollingGeneration: UInt64 = 0
    private var configUpdateTask: Task<Void, Never>?
    private var isPopoverVisible: Bool = false
    private var isDashboardWindowVisible: Bool = false
    private var isSystemPaused: Bool = false
    private var lastSubmittedActivityMode: PollingActivityMode?

    public var configFileURL: URL {
        configStore.fileURL
    }

    public init(
        coordinator: MonitorCoordinator = MonitorCoordinator.makeDefault(),
        configStore: ConfigStore = ConfigStore(),
        probeService: EndpointProbeService = EndpointProbeService()
    ) {
        let loadedConfig = configStore.load()
        self.coordinator = coordinator
        self.configStore = configStore
        self.probeService = probeService
        self.config = loadedConfig
        self.isFloatingWidgetVisible = loadedConfig.showFloatingWidgetOnLaunch
    }

    public func testEndpointConnection(
        rawURL: String,
        kind: CustomRemoteEndpoint.Kind
    ) async -> EndpointProbeResult {
        await probeService.probe(
            rawURL: rawURL,
            kind: kind,
            timeout: max(2.0, config.requestTimeoutSeconds)
        )
    }

    public func start() {
        pollingGeneration &+= 1
        let generation = pollingGeneration
        isRefreshing = true
        let initialMode = resolvedActivityMode()
        lastSubmittedActivityMode = initialMode

        Task { [weak self] in
            guard let self else { return }
            await coordinator.setActivityMode(initialMode)
            await coordinator.startPolling { [weak self] snapshot in
                Task { @MainActor [weak self] in
                    guard let self, self.pollingGeneration == generation else { return }
                    self.snapshot = snapshot
                    self.lastUpdated = snapshot.generatedAt
                    self.isRefreshing = false
                }
            }
        }
    }

    public func stop() {
        pollingGeneration &+= 1
        isRefreshing = false
        configUpdateTask?.cancel()
        configUpdateTask = nil

        let coordinator = self.coordinator
        Task {
            await coordinator.stopPolling()
        }
    }

    public func refreshNow() async {
        isRefreshing = true
        defer { isRefreshing = false }

        if let pendingUpdate = configUpdateTask {
            _ = await pendingUpdate.value
        }

        let updated = await coordinator.refreshNow(forceNodesRefresh: true)
        snapshot = updated
        lastUpdated = updated.generatedAt
    }

    public func updateConfig(_ newConfig: AppConfig) {
        updateConfig(newConfig, triggerRefresh: false)
    }

    public func updateConfig(_ newConfig: AppConfig, triggerRefresh: Bool) {
        let sanitized = newConfig.clamped()
        config = sanitized
        try? configStore.save(sanitized)

        configUpdateTask?.cancel()
        let coordinator = self.coordinator
        configUpdateTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            await coordinator.updateConfig(sanitized)
            guard triggerRefresh, !Task.isCancelled, let self else { return }
            await self.refreshNow()
        }
    }

    public func toggleFloatingWidget() {
        isFloatingWidgetVisible.toggle()
    }

    public func setFloatingWidgetCompact(_ compact: Bool) {
        var updated = config
        updated.floatingWidgetCompact = compact
        updateConfig(updated)
    }

    public func setPopoverVisible(_ visible: Bool) {
        guard isPopoverVisible != visible else { return }
        isPopoverVisible = visible
        syncPollingActivityMode()
    }

    public func setDashboardWindowVisible(_ visible: Bool) {
        guard isDashboardWindowVisible != visible else { return }
        isDashboardWindowVisible = visible
        syncPollingActivityMode()
    }

    public func setSystemPaused(_ paused: Bool) {
        guard isSystemPaused != paused else { return }
        isSystemPaused = paused
        syncPollingActivityMode()
    }

    private func resolvedActivityMode() -> PollingActivityMode {
        if isSystemPaused {
            return .paused
        }
        if isFloatingWidgetVisible || isPopoverVisible || isDashboardWindowVisible {
            return .active
        }
        return .menuBarOnly
    }

    private func syncPollingActivityMode() {
        let mode = resolvedActivityMode()
        guard mode != lastSubmittedActivityMode else { return }
        lastSubmittedActivityMode = mode
        let coordinator = self.coordinator
        Task {
            await coordinator.setActivityMode(mode)
        }
    }
}
