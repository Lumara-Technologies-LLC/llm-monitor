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
    private let alertEngine = AlertEngine()
    @ObservationIgnored public var onAlerts: (@MainActor ([MonitorAlert]) -> Void)?
    private var probeService: EndpointProbeService?
    private var pollingGeneration: UInt64 = 0
    private var configUpdateTask: Task<Void, Never>?
    private var isPopoverVisible: Bool = false
    private var isDashboardWindowVisible: Bool = false
    private var isSystemPaused: Bool = false
    private var lastSubmittedActivityMode: PollingActivityMode?
    private var lastSubmittedLowPowerMode: Bool?

    public var configFileURL: URL {
        configStore.fileURL
    }

    public var routeSummary: RouteSummary {
        RouteAdvisor.recommend(from: snapshot)
    }

    public init(
        coordinator: MonitorCoordinator = MonitorCoordinator.makeDefault(),
        configStore: ConfigStore = ConfigStore(),
        probeService: EndpointProbeService? = nil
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
        let service: EndpointProbeService
        if let existing = probeService {
            service = existing
        } else {
            let created = EndpointProbeService()
            probeService = created
            service = created
        }
        return await service.probe(
            rawURL: rawURL,
            kind: kind,
            timeout: max(2.0, config.requestTimeoutSeconds)
        )
    }

    public func start() {
        pollingGeneration &+= 1
        let generation = pollingGeneration
        setRefreshing(true)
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
                    self.setRefreshing(false)
                    self.evaluateAlerts(for: snapshot)
                }
            }
        }
    }

    public func stop() {
        pollingGeneration &+= 1
        setRefreshing(false)
        configUpdateTask?.cancel()
        configUpdateTask = nil

        let coordinator = self.coordinator
        Task {
            await coordinator.stopPolling()
        }
    }

    public func refreshNow() async {
        setRefreshing(true)
        defer { setRefreshing(false) }

        if let pendingUpdate = configUpdateTask {
            _ = await pendingUpdate.value
        }

        let updated = await coordinator.refreshNow(forceNodesRefresh: true)
        snapshot = updated
        lastUpdated = updated.generatedAt
        evaluateAlerts(for: updated)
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

    public func setFloatingWidgetClickThrough(_ clickThrough: Bool) {
        var updated = config
        updated.floatingWidgetClickThrough = clickThrough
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

    public func setLowPowerMode(_ enabled: Bool) {
        guard lastSubmittedLowPowerMode != enabled else { return }
        lastSubmittedLowPowerMode = enabled
        let coordinator = self.coordinator
        Task {
            await coordinator.setLowPowerMode(enabled)
        }
    }

    private func setRefreshing(_ refreshing: Bool) {
        if isRefreshing != refreshing {
            isRefreshing = refreshing
        }
    }

    private func evaluateAlerts(for snapshot: TelemetrySnapshot) {
        let engine = alertEngine
        let currentConfig = config
        Task.detached(priority: .utility) { [weak self] in
            let alerts = await engine.evaluate(snapshot: snapshot, config: currentConfig)
            guard !alerts.isEmpty else { return }
            await MainActor.run { [weak self] in
                self?.onAlerts?(alerts)
            }
        }
    }

    private func resolvedActivityMode() -> PollingActivityMode {
        if isSystemPaused {
            return .paused
        }
        if isPopoverVisible || isDashboardWindowVisible {
            return .active
        }
        if isFloatingWidgetVisible {
            return .hudOnly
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
