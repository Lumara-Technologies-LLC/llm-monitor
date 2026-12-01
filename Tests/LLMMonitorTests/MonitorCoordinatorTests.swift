import Foundation
import XCTest
@testable import LLMMonitorCore

final class MonitorCoordinatorTests: XCTestCase {
    func testConcurrentRefreshAndUtilizationHistoryRingBufferCapAt30() async throws {
        let tempDir = try TestTempDirectory.make(prefix: "LLMMonitorCoordinator")
        defer { TestTempDirectory.remove(tempDir) }

        let configURL = tempDir.appendingPathComponent("config.json")
        let store = ConfigStore(fileURL: configURL)

        let hardware = MockLocalHardwareReader()
        let transport = MockHTTPTransport()
        let fs = MockFileSystemReading()
        let sqlite = MockSQLiteQuerying()

        transport.setJSON(
            "http://192.0.2.10:8765/api/overview",
            json: #"{"mode":"live","active_models":[{"host":"gpu-node-1","service":"tabby","model":"Qwen3.8-Flash","port":8089,"status":"online","backend":"exl3"}]}"#
        )
        transport.setJSON("http://192.0.2.10:8765/api/usage?window=24h", json: #"{"summary":{"total_requests":10}}"#)
        transport.setJSON("http://192.0.2.10:8765/api/routing", json: #"{"lanes":[]}"#)
        transport.setJSON("http://192.0.2.10:8765/api/nodes", json: #"{"nodes":[]}"#)
        transport.setStatus("https://api.anthropic.com", statusCode: 401)
        transport.setStatus("https://api.openai.com", statusCode: 401)
        transport.setStatus("https://api.deepseek.com", statusCode: 401)
        transport.setStatus("https://api.x.ai", statusCode: 401)
        transport.setStatus("https://generativelanguage.googleapis.com", statusCode: 404)
        transport.setStatus("https://opencode.ai", statusCode: 200)

        let coordinator = MonitorCoordinator(
            config: AppConfig(fleetDashboardURL: "http://192.0.2.10:8765"),
            gpuCollector: AppleSiliconGPUCollector(hardwareReader: hardware),
            localRuntimeCollector: LocalRuntimeCollector(
                transport: transport,
                fileSystem: fs,
                hardwareReader: hardware,
                homeDirectory: "/mock-home"
            ),
            remoteCollector: RemoteFleetCollector(
                transport: transport,
                fileSystem: fs,
                homeDirectory: "/mock-home"
            ),
            cloudCollector: CloudUsageCollector(
                transport: transport,
                sqlite: sqlite,
                fileSystem: fs,
                homeDirectory: "/mock-home"
            ),
            configStore: store
        )

        var latest = TelemetrySnapshot.empty
        for sampleIndex in 1...35 {
            hardware.setGPUResult(.success(
                IOKitGPUReading(
                    model: "Apple M1 Max",
                    coreCount: 24,
                    deviceUtilizationPct: Double(sampleIndex)
                )
            ))
            latest = await coordinator.refreshNow()
        }

        XCTAssertTrue(latest.local.gpu.available)
        XCTAssertEqual(latest.local.utilizationHistory.count, 30)
        XCTAssertEqual(latest.local.utilizationHistory.first, 6.0)
        XCTAssertEqual(latest.local.utilizationHistory.last, 35.0)
        XCTAssertEqual(latest.remote.activeModels.count, 1)
        XCTAssertEqual(latest.sources.first { $0.id == "cloud-reachability" }?.health, .online)

        // Unavailable GPU does not append to ring buffer
        hardware.setGPUResult(.failure(LocalHardwareReaderError.gpuServiceUnavailable))
        let afterError = await coordinator.refreshNow()
        XCTAssertFalse(afterError.local.gpu.available)
        XCTAssertEqual(afterError.local.utilizationHistory.count, 30)
        XCTAssertEqual(afterError.local.utilizationHistory.last, 35.0)
    }

    func testPartialFailureIsolationDoesNotBlockOtherScopes() async throws {
        let tempDir = try TestTempDirectory.make(prefix: "LLMMonitorIsolation")
        defer { TestTempDirectory.remove(tempDir) }

        let store = ConfigStore(fileURL: tempDir.appendingPathComponent("config.json"))
        let hardware = MockLocalHardwareReader(
            gpuResult: .failure(LocalHardwareReaderError.gpuServiceUnavailable)
        )
        let transport = MockHTTPTransport()
        let fs = MockFileSystemReading()
        let sqlite = MockSQLiteQuerying()

        // Local Ollama online, remote completely offline, cloud bridge online
        transport.setJSON("http://127.0.0.1:11434/api/ps", json: #"{"models":[{"name":"qwen3:8b"}]}"#)
        transport.setJSON("http://127.0.0.1:11434/api/tags", json: #"{"models":[{"name":"qwen3:8b"}]}"#)
        transport.setTimeout("http://192.0.2.10:8765/api/overview")
        transport.setTimeout("http://192.0.2.10:8765/api/usage?window=24h")
        transport.setTimeout("http://192.0.2.10:8765/api/routing")
        transport.setTimeout("http://192.0.2.10:8765/api/nodes")
        transport.setStatus("https://api.anthropic.com", statusCode: 401)

        fs.addTextFile(
            atPath: "/mock-home/.omp/agent/claude-bridge/usage.json",
            content: #"{"windows":{"five_hour":{"utilization":0.25,"resetsAt":1796250000,"seenAt":1796200000000}}}"#
        )

        let coordinator = MonitorCoordinator(
            config: AppConfig(fleetDashboardURL: "http://192.0.2.10:8765"),
            gpuCollector: AppleSiliconGPUCollector(hardwareReader: hardware),
            localRuntimeCollector: LocalRuntimeCollector(
                transport: transport,
                fileSystem: fs,
                hardwareReader: hardware,
                homeDirectory: "/mock-home"
            ),
            remoteCollector: RemoteFleetCollector(
                transport: transport,
                fileSystem: fs,
                homeDirectory: "/mock-home"
            ),
            cloudCollector: CloudUsageCollector(
                transport: transport,
                sqlite: sqlite,
                fileSystem: fs,
                homeDirectory: "/mock-home"
            ),
            configStore: store
        )

        let snapshot = await coordinator.refreshNow()

        XCTAssertEqual(snapshot.sources.first { $0.id == "local-gpu" }?.health, .degraded)
        XCTAssertEqual(snapshot.sources.first { $0.id == "ollama" }?.health, .online)
        XCTAssertEqual(snapshot.activeLocalModelsCount, 1)
        XCTAssertEqual(snapshot.sources.first { $0.id == "fleet-dashboard" }?.health, .offline)
        XCTAssertEqual(snapshot.sources.first { $0.id == "cloud-bridge" }?.health, .online)
        XCTAssertEqual(snapshot.cloud.providers.first { $0.id == "anthropic" }?.quotas.first?.usedFraction, 0.25)
    }

    func testConfigStoreSaveLoadRoundTripAndClamping() throws {
        let tempDir = try TestTempDirectory.make(prefix: "LLMMonitorConfig")
        defer { TestTempDirectory.remove(tempDir) }

        let fileURL = tempDir.appendingPathComponent("nested/config.json")
        let store = ConfigStore(fileURL: fileURL)

        let endpoint = CustomRemoteEndpoint(
            name: "Lab vLLM",
            kind: .vllm,
            baseURL: "http://192.168.1.99:8090",
            enabled: true
        )
        let config = AppConfig(
            pollIntervalSeconds: 1.0, // clamped to 3.0
            requestTimeoutSeconds: 99.0, // clamped to 15.0
            enableLocalGPU: true,
            enableLocalRuntimes: false,
            enableRemoteFleet: true,
            enableCloudUsage: true,
            enableCloudReachabilityProbe: false,
            showFloatingWidgetOnLaunch: false,
            floatingWidgetCompact: true,
            customEndpoints: [endpoint]
        )

        try store.save(config)
        let loaded = store.load()

        XCTAssertEqual(loaded.pollIntervalSeconds, 3.0)
        XCTAssertEqual(loaded.requestTimeoutSeconds, 15.0)
        XCTAssertFalse(loaded.enableLocalRuntimes)
        XCTAssertFalse(loaded.enableCloudReachabilityProbe)
        XCTAssertFalse(loaded.showFloatingWidgetOnLaunch)
        XCTAssertTrue(loaded.floatingWidgetCompact)
        XCTAssertEqual(loaded.customEndpoints, [endpoint])
    }

    @MainActor
    func testMonitorViewModelActions() async throws {
        let tempDir = try TestTempDirectory.make(prefix: "LLMMonitorViewModel")
        defer { TestTempDirectory.remove(tempDir) }

        let store = ConfigStore(fileURL: tempDir.appendingPathComponent("config.json"))
        let initialConfig = AppConfig(
            showFloatingWidgetOnLaunch: true,
            floatingWidgetCompact: false
        )
        try store.save(initialConfig)

        let hardware = MockLocalHardwareReader()
        let transport = MockHTTPTransport()
        let fs = MockFileSystemReading()
        let sqlite = MockSQLiteQuerying()

        let coordinator = MonitorCoordinator(
            config: initialConfig,
            gpuCollector: AppleSiliconGPUCollector(hardwareReader: hardware),
            localRuntimeCollector: LocalRuntimeCollector(
                transport: transport,
                fileSystem: fs,
                hardwareReader: hardware,
                homeDirectory: "/mock-home"
            ),
            remoteCollector: RemoteFleetCollector(
                transport: transport,
                fileSystem: fs,
                homeDirectory: "/mock-home"
            ),
            cloudCollector: CloudUsageCollector(
                transport: transport,
                sqlite: sqlite,
                fileSystem: fs,
                homeDirectory: "/mock-home"
            ),
            configStore: store
        )

        let viewModel = MonitorViewModel(coordinator: coordinator, configStore: store)
        XCTAssertTrue(viewModel.isFloatingWidgetVisible)
        XCTAssertFalse(viewModel.config.floatingWidgetCompact)

        viewModel.toggleFloatingWidget()
        XCTAssertFalse(viewModel.isFloatingWidgetVisible)

        viewModel.setFloatingWidgetCompact(true)
        XCTAssertTrue(viewModel.config.floatingWidgetCompact)
        XCTAssertTrue(store.load().floatingWidgetCompact)

        var updatedConfig = viewModel.config
        updatedConfig.pollIntervalSeconds = 15.0
        viewModel.updateConfig(updatedConfig)
        XCTAssertEqual(viewModel.config.pollIntervalSeconds, 15.0)
        XCTAssertEqual(store.load().pollIntervalSeconds, 15.0)

        await viewModel.refreshNow()
        XCTAssertFalse(viewModel.isRefreshing)
        XCTAssertNotNil(viewModel.lastUpdated)
        XCTAssertTrue(viewModel.snapshot.local.gpu.available)

        // Allow detached updateConfig task to settle cleanly
        try? await Task.sleep(for: .milliseconds(20))
        let coordinatorConfig = await coordinator.currentConfig()
        XCTAssertEqual(coordinatorConfig.pollIntervalSeconds, 15.0)
    }

    func testCoordinatorStartPollingAndImmediateStopWithNaNConfig() async throws {
        let tempDir = try TestTempDirectory.make(prefix: "LLMMonitorNaNPolling")
        defer { TestTempDirectory.remove(tempDir) }

        let store = ConfigStore(fileURL: tempDir.appendingPathComponent("config.json"))
        let nanConfig = AppConfig(
            pollIntervalSeconds: .nan,
            requestTimeoutSeconds: .nan,
            enableLocalGPU: false,
            enableLocalRuntimes: false,
            enableRemoteFleet: false,
            enableCloudUsage: false
        )

        let coordinator = MonitorCoordinator(
            config: nanConfig,
            gpuCollector: AppleSiliconGPUCollector(hardwareReader: MockLocalHardwareReader()),
            localRuntimeCollector: LocalRuntimeCollector(
                transport: MockHTTPTransport(),
                fileSystem: MockFileSystemReading(),
                hardwareReader: MockLocalHardwareReader(),
                homeDirectory: "/mock-home"
            ),
            remoteCollector: RemoteFleetCollector(
                transport: MockHTTPTransport(),
                fileSystem: MockFileSystemReading(),
                homeDirectory: "/mock-home"
            ),
            cloudCollector: CloudUsageCollector(
                transport: MockHTTPTransport(),
                sqlite: MockSQLiteQuerying(),
                fileSystem: MockFileSystemReading(),
                homeDirectory: "/mock-home"
            ),
            configStore: store
        )

        let current = await coordinator.currentConfig()
        XCTAssertEqual(current.pollIntervalSeconds, 10.0)
        XCTAssertEqual(current.requestTimeoutSeconds, 3.0)

        await coordinator.startPolling { _ in }
        await coordinator.stopPolling()
    }

    func testOverallHealthIgnoresOfflineOptionalLocalRuntimes() {
        let healthySnapshot = TelemetrySnapshot(
            sources: [
                SourceStatus(id: "local-gpu", name: "Apple Silicon GPU", scope: .local, health: .online),
                SourceStatus(id: "ollama", name: "Ollama", scope: .local, health: .offline),
                SourceStatus(id: "mtplx-8000", name: "MTPLX (8000)", scope: .local, health: .offline),
                SourceStatus(id: "mtplx-8002", name: "MTPLX (8002)", scope: .local, health: .offline),
                SourceStatus(id: "lmstudio", name: "LM Studio", scope: .local, health: .offline),
                SourceStatus(id: "local-discovered-8645", name: "Local Discovered", scope: .local, health: .offline),
                SourceStatus(id: "fleet-dashboard", name: "Fleet Dashboard", scope: .remote, health: .unconfigured),
                SourceStatus(id: "cloud-reachability", name: "Cloud Reachability", scope: .cloud, health: .online)
            ]
        )
        XCTAssertEqual(healthySnapshot.overallHealth, .online)

        let degradedCustomSnapshot = TelemetrySnapshot(
            sources: [
                SourceStatus(id: "local-gpu", name: "Apple Silicon GPU", scope: .local, health: .online),
                SourceStatus(id: "ollama", name: "Ollama", scope: .local, health: .offline),
                SourceStatus(id: "custom-endpoint-1", name: "GPU Node", scope: .remote, health: .offline)
            ]
        )
        XCTAssertEqual(degradedCustomSnapshot.overallHealth, .degraded)

        let degradedCloudDBSnapshot = TelemetrySnapshot(
            sources: [
                SourceStatus(id: "local-gpu", name: "Apple Silicon GPU", scope: .local, health: .online),
                SourceStatus(id: "cloud-omp-db", name: "OMP Telemetry DB", scope: .cloud, health: .degraded)
            ]
        )
        XCTAssertEqual(degradedCloudDBSnapshot.overallHealth, .degraded)
    }
}
