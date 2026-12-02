import Foundation
import XCTest
@testable import LLMMonitorCore

final class RemoteFleetCollectorTests: XCTestCase {
    private let fixedNow = Date(timeIntervalSince1970: 1_796_200_000)

    private func makeFleetTestConfig(extraEndpoints: [CustomRemoteEndpoint] = []) -> AppConfig {
        AppConfig(
            fleetDashboardURL: "http://192.0.2.10:8765",
            customEndpoints: [
                CustomRemoteEndpoint(name: "Primary Gateway", kind: .gateway, baseURL: "http://192.0.2.10:8081"),
                CustomRemoteEndpoint(name: "GPU Node vLLM", kind: .vllm, baseURL: "http://192.0.2.20:8090"),
                CustomRemoteEndpoint(name: "GPU Node Ollama", kind: .ollama, baseURL: "http://192.0.2.20:11434"),
                CustomRemoteEndpoint(name: "GPU Node Speech", kind: .healthJSON, baseURL: "http://192.0.2.20:8002"),
                CustomRemoteEndpoint(name: "Agent Dashboard", kind: .hermesDashboard, baseURL: "http://192.0.2.30:9119")
            ] + extraEndpoints
        )
    }

    func testDisabledRemoteFleetReturnsUnconfigured() async {
        let collector = RemoteFleetCollector(
            transport: MockHTTPTransport(),
            fileSystem: MockFileSystemReading(),
            homeDirectory: "/mock-home"
        )
        var config = AppConfig.default
        config.enableRemoteFleet = false

        let (telemetry, sources) = await collector.collect(config: config, now: fixedNow)
        XCTAssertEqual(telemetry, .empty)
        XCTAssertEqual(sources.count, 1)
        XCTAssertEqual(sources[0].health, .unconfigured)
    }

    func testFullFleetDashboardAndDirectNodesParsing() async throws {
        let home = "/mock-home"
        let transport = MockHTTPTransport()
        let fs = MockFileSystemReading()

        configureDefaultFleetRoutes(on: transport)

        // Direct endpoints
        transport.setJSON(
            "http://192.0.2.10:8081/engine",
            json: #"{"status":"ready","backend":"exl3","model":"Qwen3.8-Flash-Next"}"#
        )
        transport.setJSON(
            "http://192.0.2.10:8081/v1/models",
            json: #"{"data":[{"id":"Qwen3.8-Flash-Next"},{"id":"Model-B-3090x2"}]}"#
        )
        transport.setStatus("http://192.0.2.20:8090/health", statusCode: 200)
        transport.setData(
            "http://192.0.2.20:8090/metrics",
            statusCode: 200,
            data: Data("""
            # HELP vllm:num_requests_running Number of running requests
            # TYPE vllm:num_requests_running gauge
            vllm:num_requests_running{model_name="Model-B"} 2
            vllm:num_requests_running{model_name="Other"} 1
            vllm:num_requests_waiting{model_name="Model-B"} 4
            vllm:kv_cache_usage_perc{model_name="Model-B"} 0.375
            """.utf8)
        )
        transport.setJSON(
            "http://192.0.2.20:11434/api/ps",
            json: #"{"models":[{"name":"embed-model:latest"}]}"#
        )
        transport.setJSON(
            "http://192.0.2.20:11434/api/tags",
            json: #"{"models":[{"name":"embed-model:latest"}]}"#
        )
        transport.setJSON(
            "http://192.0.2.20:8002/health",
            json: #"{"status":"ok"}"#
        )
        transport.setJSON(
            "http://192.0.2.30:9119/api/health",
            json: #"{"ok":true,"version":"0.23.5"}"#
        )

        // ConfigDiscovery: duplicate 192.0.2.10:8081 ignored, 192.0.2.10:8445 discovered
        fs.addTextFile(
            atPath: "\(home)/.config/fleet-models/models.json",
            content: """
            {
              "providers": {
                "dup-gw": { "baseUrl": "http://192.0.2.10:8081/v1" },
                "secondary-llm": { "baseUrl": "http://192.0.2.10:8445/v1" }
              }
            }
            """
        )
        transport.setJSON(
            "http://192.0.2.10:8445/v1/models",
            json: #"{"data":[{"id":"secondary-model-1"}]}"#
        )

        // Custom endpoints covering openAICompatible, ollama, vllm, healthJSON
        let config = makeFleetTestConfig(extraEndpoints: [
            CustomRemoteEndpoint(name: "Custom OpenAI", kind: .openAICompatible, baseURL: "http://192.168.1.50:8000"),
            CustomRemoteEndpoint(name: "Custom Ollama", kind: .ollama, baseURL: "http://192.168.1.51:11434"),
            CustomRemoteEndpoint(name: "Custom vLLM", kind: .vllm, baseURL: "http://192.168.1.52:8090"),
            CustomRemoteEndpoint(name: "Custom Health", kind: .healthJSON, baseURL: "http://192.168.1.53:9000")
        ])
        transport.setStatus("http://192.168.1.50:8000/v1/models", statusCode: 401)
        transport.setJSON("http://192.168.1.51:11434/api/ps", json: #"{"models":[{"name":"llama3:8b"}]}"#)
        transport.setJSON("http://192.168.1.51:11434/api/tags", json: #"{"models":[{"name":"llama3:8b"}]}"#)
        transport.setStatus("http://192.168.1.52:8090/health", statusCode: 200)
        transport.setData("http://192.168.1.52:8090/metrics", data: Data("vllm:kv_cache_usage_perc 0.5\n".utf8))
        transport.setJSON("http://192.168.1.53:9000/health", json: #"{"ok":true}"#)

        let collector = RemoteFleetCollector(transport: transport, fileSystem: fs, homeDirectory: home)
        let (telemetry, sources) = await collector.collect(config: config, now: fixedNow)

        XCTAssertEqual(telemetry.fleetMode, "hybrid")
        XCTAssertEqual(telemetry.totalGPUs, 10)
        XCTAssertEqual(telemetry.totalVRAMUsedMiB, 218_700, accuracy: 0.1)
        XCTAssertEqual(telemetry.totalVRAMTotalMiB, 250_282, accuracy: 0.1)
        XCTAssertEqual(telemetry.totalPowerDrawW, 1850, accuracy: 0.1)
        XCTAssertEqual(telemetry.totalPowerCapW, 3200, accuracy: 0.1)
        XCTAssertEqual(telemetry.maxTempC, 72.0, accuracy: 0.1)
        XCTAssertEqual(telemetry.requests24h, 420)
        XCTAssertEqual(telemetry.requests7d, 2800)
        XCTAssertEqual(telemetry.inputTokens24h, 1_500_000)
        XCTAssertEqual(telemetry.outputTokens24h, 250_000)
        XCTAssertEqual(telemetry.successRatePct ?? 0, 99.1, accuracy: 0.01)
        XCTAssertEqual(telemetry.gatewayCachedRatioPct ?? 0, 64.5, accuracy: 0.01)
        XCTAssertEqual(telemetry.alertsCount, 1)

        XCTAssertEqual(telemetry.activeModels.count, 2)
        XCTAssertEqual(telemetry.lanes.count, 2)
        XCTAssertEqual(telemetry.lanes.first?.name, "worker")
        XCTAssertEqual(telemetry.lanes.first?.healthy, true)
        XCTAssertEqual(telemetry.usageByModel24h.count, 1)
        XCTAssertEqual(telemetry.usageByModel24h[0].avgDurationSeconds ?? 0, 3.4, accuracy: 0.01)
        XCTAssertEqual(telemetry.sidecarUsage24h.count, 1)
        XCTAssertEqual(telemetry.sidecarUsage24h[0].service, "speaches-stt")

        XCTAssertEqual(telemetry.hosts.count, 2)
        let primaryHost = try XCTUnwrap(telemetry.hosts.first { $0.host == "gpu-node-1" })
        XCTAssertEqual(primaryHost.gpuCount, 2)
        XCTAssertEqual(primaryHost.devices[0].smClockMHz ?? 0, 1785, accuracy: 0.1)
        XCTAssertEqual(primaryHost.devices[0].boundServices, ["tabby:8089"])

        let vllmNode = try XCTUnwrap(telemetry.directNodes.first { $0.name == "GPU Node vLLM" })
        XCTAssertEqual(vllmNode.health, .online)
        XCTAssertEqual(vllmNode.requestsRunning, 3)
        XCTAssertEqual(vllmNode.requestsWaiting, 4)
        XCTAssertEqual(vllmNode.kvCacheUsagePct ?? 0, 37.5, accuracy: 0.01)

        let agentNode = try XCTUnwrap(telemetry.directNodes.first { $0.name == "Agent Dashboard" })
        XCTAssertEqual(agentNode.health, .online)
        XCTAssertEqual(agentNode.detail, "v0.23.5")

        let ollamaNode = try XCTUnwrap(telemetry.directNodes.first { $0.name == "GPU Node Ollama" })
        XCTAssertEqual(ollamaNode.health, .online)
        XCTAssertEqual(ollamaNode.loadedModels, ["embed-model:latest"])

        let speechNode = try XCTUnwrap(telemetry.directNodes.first { $0.name == "GPU Node Speech" })
        XCTAssertEqual(speechNode.health, .online)

        // Discovered 192.0.2.10:8445 probed, duplicate 192.0.2.10:8081 NOT duplicated
        XCTAssertTrue(telemetry.directNodes.contains { $0.baseURL.contains("192.0.2.10:8445") && $0.health == .online })
        XCTAssertFalse(telemetry.directNodes.contains { $0.id.hasPrefix("discovered-192.0.2.10-8081") })

        // Custom endpoints
        XCTAssertEqual(telemetry.directNodes.first { $0.name == "Custom OpenAI" }?.health, .online)
        XCTAssertEqual(telemetry.directNodes.first { $0.name == "Custom Ollama" }?.health, .online)
        XCTAssertEqual(telemetry.directNodes.first { $0.name == "Custom vLLM" }?.kvCacheUsagePct, 50.0)
        XCTAssertEqual(telemetry.directNodes.first { $0.name == "Custom Health" }?.health, .online)

        XCTAssertEqual(sources.first { $0.id == "fleet-dashboard" }?.health, .online)
        XCTAssertEqual(sources.first { $0.id == "fleet-nodes" }?.health, .online)
    }

    func testNodesEveryThirdPollCadenceAndTimeoutFallbackToCachedHosts() async throws {
        let transport = MockHTTPTransport()
        configureDefaultFleetRoutes(on: transport)
        let collector = RemoteFleetCollector(
            transport: transport,
            fileSystem: MockFileSystemReading(),
            homeDirectory: "/mock-home"
        )
        let config = AppConfig(fleetDashboardURL: "http://192.0.2.10:8765")

        // Poll 1: polls /api/nodes
        let (t1, s1) = await collector.collect(config: config, now: fixedNow, forceNodesRefresh: false)
        XCTAssertEqual(t1.hosts.count, 2)
        XCTAssertEqual(transport.requestCount(matching: "/api/nodes"), 1)
        XCTAssertEqual(s1.first { $0.id == "fleet-nodes" }?.health, .online)

        // Poll 2: skips /api/nodes, reuses cached hosts
        let (t2, s2) = await collector.collect(config: config, now: fixedNow, forceNodesRefresh: false)
        XCTAssertEqual(t2.hosts.count, 2)
        XCTAssertEqual(transport.requestCount(matching: "/api/nodes"), 1)
        let nodesStatus2 = try XCTUnwrap(s2.first { $0.id == "fleet-nodes" })
        XCTAssertEqual(nodesStatus2.health, .online)
        XCTAssertTrue(nodesStatus2.message?.contains("Cached") == true)

        // Poll 3: pollCount % 3 == 0 -> polls /api/nodes again
        let (t3, _) = await collector.collect(config: config, now: fixedNow, forceNodesRefresh: false)
        XCTAssertEqual(t3.hosts.count, 2)
        XCTAssertEqual(transport.requestCount(matching: "/api/nodes"), 2)

        // Poll 4: skipped
        _ = await collector.collect(config: config, now: fixedNow, forceNodesRefresh: false)
        XCTAssertEqual(transport.requestCount(matching: "/api/nodes"), 2)

        // Poll 5: manual forceNodesRefresh -> polls /api/nodes immediately
        _ = await collector.collect(config: config, now: fixedNow, forceNodesRefresh: true)
        XCTAssertEqual(transport.requestCount(matching: "/api/nodes"), 3)

        // Poll 6: /api/nodes times out -> reuses cached hosts with .degraded status
        transport.setTimeout("http://192.0.2.10:8765/api/nodes")
        let (t6, s6) = await collector.collect(config: config, now: fixedNow, forceNodesRefresh: false)
        XCTAssertEqual(transport.requestCount(matching: "/api/nodes"), 4)
        XCTAssertEqual(t6.hosts.count, 2)
        let nodesStatus6 = try XCTUnwrap(s6.first { $0.id == "fleet-nodes" })
        XCTAssertEqual(nodesStatus6.health, .degraded)
        XCTAssertTrue(nodesStatus6.message?.contains("Timed out") == true)
    }

    func testPrometheusMetricsParserHandlesLabelsCommentsScientificNotationAndSumming() {
        let exposition = """
        # HELP vllm:prompt_tokens_total Number of prefill tokens processed.
        # TYPE vllm:prompt_tokens_total counter
        vllm:prompt_tokens_total{engine="0",model_name="Qwen/Qwen3-32B,fp8"} 1.796e+09 1796200000000
        vllm:prompt_tokens_total{engine="1",model_name="Model \\"Mini\\""} 2.04e+08
        vllm:num_requests_running{engine="0"} 3
        vllm:num_requests_running{engine="1"} 5
        vllm:kv_cache_usage_perc{engine="0"} 0.42
        malformed_line_without_value
        nan_metric NaN
        """

        let samples = PrometheusMetricsParser.parse(exposition)
        XCTAssertEqual(samples.count, 5)
        XCTAssertEqual(samples[0].labels["engine"], "0")
        XCTAssertEqual(samples[0].labels["model_name"], "Qwen/Qwen3-32B,fp8")
        XCTAssertEqual(samples[1].labels["model_name"], "Model \"Mini\"")

        let totalPromptTokens = PrometheusMetricsParser.sum(ofMetric: "vllm:prompt_tokens_total", in: samples)
        XCTAssertEqual(totalPromptTokens ?? 0, 2_000_000_000.0, accuracy: 1.0)

        let running = PrometheusMetricsParser.sum(ofMetric: "vllm:num_requests_running", in: samples)
        XCTAssertEqual(running, 8.0)

        let kv = PrometheusMetricsParser.firstValue(ofMetric: "vllm:kv_cache_usage_perc", in: samples)
        XCTAssertEqual(kv, 0.42)
    }

    func testPartialOfflineTimeoutAndMalformedJSONFaultIsolation() async {
        let transport = MockHTTPTransport()
        // Overview returns malformed JSON, usage returns 200, routing times out, nodes 500
        transport.setJSON("http://192.0.2.10:8765/api/overview", json: "{not-json")
        transport.setJSON(
            "http://192.0.2.10:8765/api/usage?window=24h",
            json: #"{"summary":{"total_requests":12,"prompt_tokens":100,"completion_tokens":50,"success_rate_pct":100.0},"by_model":[],"sidecar_usage":[]}"#
        )
        transport.setTimeout("http://192.0.2.10:8765/api/routing")
        transport.setStatus("http://192.0.2.10:8765/api/nodes", statusCode: 500)

        // Direct nodes: Agent healthy, vLLM offline
        transport.setJSON("http://192.0.2.30:9119/api/health", json: #"{"ok":true,"version":"0.23.5"}"#)
        transport.setTimeout("http://192.0.2.20:8090/health")
        transport.setTimeout("http://192.0.2.20:8090/metrics")

        let collector = RemoteFleetCollector(
            transport: transport,
            fileSystem: MockFileSystemReading(),
            homeDirectory: "/mock-home"
        )
        let (telemetry, sources) = await collector.collect(config: makeFleetTestConfig(), now: fixedNow)

        XCTAssertEqual(telemetry.requests24h, 12)
        XCTAssertEqual(sources.first { $0.id == "fleet-dashboard" }?.health, .degraded)
        XCTAssertEqual(sources.first { $0.id == "fleet-nodes" }?.health, .offline)
        XCTAssertEqual(telemetry.directNodes.first { $0.name == "Agent Dashboard" }?.health, .online)
        XCTAssertEqual(telemetry.directNodes.first { $0.name == "GPU Node vLLM" }?.health, .offline)
    }

    func testGatewayInvalidJSON200OverviewCacheOnTimeoutAndDiscoveredSystemStatsFallback() async throws {
        let home = "/mock-home"
        let transport = MockHTTPTransport()
        let fs = MockFileSystemReading()

        configureDefaultFleetRoutes(on: transport)

        // Gateway returns HTTP 200 with [1,2,3] JSON array instead of expected object -> .degraded
        transport.setJSON("http://192.0.2.10:8081/engine", statusCode: 200, json: "[1,2,3]")
        transport.setJSON("http://192.0.2.10:8081/v1/models", statusCode: 200, json: "[1,2,3]")

        // Discovered endpoint returning 404 on /v1/models and 200 JSON on /system_stats -> .online
        fs.addTextFile(
            atPath: "\(home)/.config/fleet-models/models.json",
            content: """
            {
              "providers": {
                "comfy": {
                  "baseUrl": "http://192.0.2.10:8188/v1"
                }
              }
            }
            """
        )
        transport.setStatus("http://192.0.2.10:8188/v1/models", statusCode: 404)
        transport.setJSON(
            "http://192.0.2.10:8188/system_stats",
            statusCode: 200,
            json: #"{"system":{"os":"posix"},"devices":[{"name":"RTX 3090"}]}"#
        )

        let collector = RemoteFleetCollector(transport: transport, fileSystem: fs, homeDirectory: home)
        let config = makeFleetTestConfig()

        // Poll 1: populates cached overview (including activeModels) & verifies gateway + discovered fallback
        let (t1, s1) = await collector.collect(config: config, now: fixedNow)
        XCTAssertEqual(t1.activeModels.count, 2)
        XCTAssertEqual(s1.first { $0.id == "fleet-dashboard" }?.health, .online)

        let gatewayNode = try XCTUnwrap(t1.directNodes.first { $0.name == "Primary Gateway" })
        XCTAssertEqual(gatewayNode.health, .degraded)
        XCTAssertEqual(s1.first { $0.name == "Primary Gateway" }?.health, .degraded)

        let discoveredNode = try XCTUnwrap(t1.directNodes.first { $0.id == "discovered-192.0.2.10-8188" })
        XCTAssertEqual(discoveredNode.health, .online)
        XCTAssertEqual(discoveredNode.detail, "Service healthy")

        // Poll 2: /api/overview times out -> preserves cached activeModels with fleet-dashboard .degraded
        transport.setTimeout("http://192.0.2.10:8765/api/overview")
        let (t2, s2) = await collector.collect(config: config, now: fixedNow)
        XCTAssertEqual(t2.activeModels.count, 2)
        XCTAssertEqual(s2.first { $0.id == "fleet-dashboard" }?.health, .degraded)
    }

    func testDCGMAndNvidiaSmiPrometheusGPUExporterParsingAndHostDeduplication() async throws {
        let transport = MockHTTPTransport()
        configureDefaultFleetRoutes(on: transport)

        let dcgmMetrics = """
        # HELP DCGM_FI_DEV_GPU_UTIL GPU utilization (in %).
        DCGM_FI_DEV_GPU_UTIL{gpu="0",modelName="NVIDIA RTX A6000",Hostname="gpu-node-3"} 78
        DCGM_FI_DEV_FB_USED{gpu="0",modelName="NVIDIA RTX A6000",Hostname="gpu-node-3"} 30000
        DCGM_FI_DEV_FB_FREE{gpu="0",modelName="NVIDIA RTX A6000",Hostname="gpu-node-3"} 19152
        DCGM_FI_DEV_GPU_TEMP{gpu="0",modelName="NVIDIA RTX A6000",Hostname="gpu-node-3"} 75
        DCGM_FI_DEV_POWER_USAGE{gpu="0",modelName="NVIDIA RTX A6000",Hostname="gpu-node-3"} 250.5
        DCGM_FI_DEV_SM_CLOCK{gpu="0",modelName="NVIDIA RTX A6000",Hostname="gpu-node-3"} 1815
        DCGM_FI_DEV_GPU_UTIL{gpu="1",modelName="NVIDIA RTX A6000",Hostname="gpu-node-3"} 40
        DCGM_FI_DEV_FB_USED{gpu="1",modelName="NVIDIA RTX A6000",Hostname="gpu-node-3"} 12000
        DCGM_FI_DEV_FB_FREE{gpu="1",modelName="NVIDIA RTX A6000",Hostname="gpu-node-3"} 37152
        DCGM_FI_DEV_GPU_TEMP{gpu="1",modelName="NVIDIA RTX A6000",Hostname="gpu-node-3"} 62
        DCGM_FI_DEV_POWER_USAGE{gpu="1",modelName="NVIDIA RTX A6000",Hostname="gpu-node-3"} 160.0
        DCGM_FI_DEV_SM_CLOCK{gpu="1",modelName="NVIDIA RTX A6000",Hostname="gpu-node-3"} 1600
        DCGM_FI_DEV_GPU_UTIL{gpu="0",modelName="NVIDIA GeForce RTX 3090",Hostname="gpu-node-1"} 99
        """
        transport.setData("http://192.0.2.40:9400/metrics", statusCode: 200, data: Data(dcgmMetrics.utf8))

        let nvidiaSmiMetrics = """
        nvidia_smi_utilization_gpu_ratio{index="0",name="NVIDIA L40S"} 0.55
        nvidia_smi_memory_used_bytes{index="0",name="NVIDIA L40S"} 21474836480
        nvidia_smi_memory_total_bytes{index="0",name="NVIDIA L40S"} 48318382080
        nvidia_smi_temperature_gpu{index="0",name="NVIDIA L40S"} 66
        nvidia_smi_power_draw_watts{index="0",name="NVIDIA L40S"} 210
        nvidia_smi_power_limit_watts{index="0",name="NVIDIA L40S"} 350
        nvidia_smi_clocks_current_sm_clock_hz{index="0",name="NVIDIA L40S"} 2100000000
        """
        transport.setData("http://192.0.2.41:9835/metrics", statusCode: 200, data: Data(nvidiaSmiMetrics.utf8))

        let config = AppConfig(
            fleetDashboardURL: "http://192.0.2.10:8765",
            customEndpoints: [
                CustomRemoteEndpoint(name: "DCGM Cluster", kind: .prometheusGPU, baseURL: "http://192.0.2.40:9400"),
                CustomRemoteEndpoint(name: "gpu-node-4", kind: .prometheusGPU, baseURL: "http://192.0.2.41:9835/metrics")
            ]
        )

        let collector = RemoteFleetCollector(
            transport: transport,
            fileSystem: MockFileSystemReading(),
            homeDirectory: "/mock-home"
        )
        let (telemetry, sources) = await collector.collect(config: config, now: fixedNow)

        // Hosts: gpu-node-1 & gpu-node-2 from /api/nodes + gpu-node-3 & gpu-node-4 from Prometheus (gpu-node-1 deduped)
        XCTAssertEqual(telemetry.hosts.map(\.host), ["gpu-node-1", "gpu-node-2", "gpu-node-3", "gpu-node-4"])

        let node3 = try XCTUnwrap(telemetry.hosts.first { $0.host == "gpu-node-3" })
        XCTAssertEqual(node3.gpuCount, 2)
        XCTAssertEqual(node3.vramUsedMiB, 42_000, accuracy: 0.1)
        XCTAssertEqual(node3.vramTotalMiB, 98_304, accuracy: 0.1)
        XCTAssertEqual(node3.powerDrawW, 410.5, accuracy: 0.1)
        XCTAssertEqual(node3.maxTempC, 75.0, accuracy: 0.1)
        XCTAssertEqual(node3.devices[0].name, "NVIDIA RTX A6000")
        XCTAssertEqual(node3.devices[0].utilizationPct ?? 0, 78.0, accuracy: 0.1)
        XCTAssertEqual(node3.devices[0].smClockMHz ?? 0, 1815.0, accuracy: 0.1)

        let node4 = try XCTUnwrap(telemetry.hosts.first { $0.host == "gpu-node-4" })
        XCTAssertEqual(node4.gpuCount, 1)
        XCTAssertEqual(node4.devices[0].name, "NVIDIA L40S")
        XCTAssertEqual(node4.devices[0].utilizationPct ?? 0, 55.0, accuracy: 0.1)
        XCTAssertEqual(node4.devices[0].vramUsedMiB, 20_480, accuracy: 0.1)
        XCTAssertEqual(node4.devices[0].vramTotalMiB, 46_080, accuracy: 0.1)
        XCTAssertEqual(node4.devices[0].powerCapW ?? 0, 350.0, accuracy: 0.1)
        XCTAssertEqual(node4.devices[0].smClockMHz ?? 0, 2100.0, accuracy: 0.1)

        // Totals include overview summary (10 GPUs) + 3 newly added Prometheus GPUs
        XCTAssertEqual(telemetry.totalGPUs, 13)
        XCTAssertEqual(telemetry.maxTempC, 75.0, accuracy: 0.1)
        XCTAssertEqual(sources.first { $0.name == "DCGM Cluster" }?.health, .online)
        XCTAssertEqual(sources.first { $0.name == "gpu-node-4" }?.health, .online)
    }

    func testNodesSucceedingWhenOverviewTimesOutPopulatesGPUsAndMarksDashboardDegraded() async throws {
        let transport = MockHTTPTransport()
        configureDefaultFleetRoutes(on: transport)

        // Simulate slow multi-host overview/usage/routing timing out while /api/nodes succeeds
        transport.setTimeout("http://192.0.2.10:8765/api/overview")
        transport.setTimeout("http://192.0.2.10:8765/api/usage?window=24h")
        transport.setTimeout("http://192.0.2.10:8765/api/routing")

        let collector = RemoteFleetCollector(
            transport: transport,
            fileSystem: MockFileSystemReading(),
            homeDirectory: "/mock-home"
        )
        let config = AppConfig(fleetDashboardURL: "http://192.0.2.10:8765")

        let (telemetry, sources) = await collector.collect(config: config, now: fixedNow)

        XCTAssertEqual(telemetry.hosts.count, 2)
        XCTAssertEqual(telemetry.totalGPUs, 3)
        XCTAssertEqual(telemetry.totalVRAMUsedMiB, 83_000, accuracy: 0.1)
        XCTAssertEqual(telemetry.totalVRAMTotalMiB, 98_304, accuracy: 0.1)
        XCTAssertEqual(telemetry.totalPowerDrawW, 770, accuracy: 0.1)
        XCTAssertEqual(telemetry.totalPowerCapW, 1000, accuracy: 0.1)
        XCTAssertEqual(telemetry.maxTempC, 72, accuracy: 0.1)

        XCTAssertEqual(sources.first { $0.id == "fleet-nodes" }?.health, .online)
        XCTAssertEqual(sources.first { $0.id == "fleet-dashboard" }?.health, .degraded)
    }

    func testOpenAIEndpointFallsBackToTabbySingleModelEndpointOn404() async throws {
        let transport = MockHTTPTransport()
        transport.setStatus("http://192.0.2.50:5000/v1/models", statusCode: 404)
        transport.setJSON(
            "http://192.0.2.50:5000/v1/model",
            statusCode: 200,
            json: #"{"id":"Tabby-Model-70B-exl3","object":"model"}"#
        )

        let config = AppConfig(
            customEndpoints: [
                CustomRemoteEndpoint(name: "Tabby Node", kind: .openAICompatible, baseURL: "http://192.0.2.50:5000")
            ]
        )

        let collector = RemoteFleetCollector(
            transport: transport,
            fileSystem: MockFileSystemReading(),
            homeDirectory: "/mock-home"
        )
        let (telemetry, _) = await collector.collect(config: config, now: fixedNow)

        let tabbyNode = try XCTUnwrap(telemetry.directNodes.first { $0.name == "Tabby Node" })
        XCTAssertEqual(tabbyNode.health, .online)
        XCTAssertEqual(tabbyNode.loadedModels, ["Tabby-Model-70B-exl3"])
    }

    func testMenuBarOnlySkipsUsageRoutingAndNonGPUDirectWhilePreservingCachedState() async throws {
        let transport = MockHTTPTransport()
        configureDefaultFleetRoutes(on: transport)

        transport.setJSON(
            "http://192.0.2.10:8081/engine",
            json: #"{"status":"ready","backend":"exl3","model":"Qwen3.8-Flash-Next"}"#
        )
        transport.setJSON(
            "http://192.0.2.10:8081/v1/models",
            json: #"{"data":[{"id":"Qwen3.8-Flash-Next"}]}"#
        )
        let dcgmMetrics = """
        DCGM_FI_DEV_GPU_UTIL{gpu="0",modelName="NVIDIA RTX A6000",Hostname="gpu-node-3"} 50
        DCGM_FI_DEV_FB_USED{gpu="0",modelName="NVIDIA RTX A6000",Hostname="gpu-node-3"} 10000
        DCGM_FI_DEV_FB_FREE{gpu="0",modelName="NVIDIA RTX A6000",Hostname="gpu-node-3"} 39152
        DCGM_FI_DEV_GPU_TEMP{gpu="0",modelName="NVIDIA RTX A6000",Hostname="gpu-node-3"} 65
        DCGM_FI_DEV_POWER_USAGE{gpu="0",modelName="NVIDIA RTX A6000",Hostname="gpu-node-3"} 180
        """
        transport.setData("http://192.0.2.40:9400/metrics", statusCode: 200, data: Data(dcgmMetrics.utf8))

        let config = AppConfig(
            fleetDashboardURL: "http://192.0.2.10:8765",
            customEndpoints: [
                CustomRemoteEndpoint(name: "Primary Gateway", kind: .gateway, baseURL: "http://192.0.2.10:8081"),
                CustomRemoteEndpoint(name: "DCGM Exporter", kind: .prometheusGPU, baseURL: "http://192.0.2.40:9400")
            ]
        )

        let collector = RemoteFleetCollector(
            transport: transport,
            fileSystem: MockFileSystemReading(),
            homeDirectory: "/mock-home"
        )

        // Poll 1: full active poll seeds caches
        let (t1, s1) = await collector.collect(config: config, now: fixedNow, forceNodesRefresh: true, menuBarOnly: false)
        XCTAssertEqual(t1.totalGPUs, 11)
        XCTAssertEqual(t1.usageByModel24h.count, 1)
        XCTAssertEqual(t1.lanes.count, 2)
        XCTAssertEqual(t1.directNodes.count, 2)
        XCTAssertEqual(s1.first { $0.id == "fleet-dashboard" }?.health, .online)

        let overviewAfter1 = transport.requestCount(matching: "/api/overview")
        let usageAfter1 = transport.requestCount(matching: "/api/usage")
        let routingAfter1 = transport.requestCount(matching: "/api/routing")
        let nodesAfter1 = transport.requestCount(matching: "/api/nodes")
        let gatewayAfter1 = transport.requestCount(matching: "192.0.2.10:8081")
        let promAfter1 = transport.requestCount(matching: "192.0.2.40:9400/metrics")

        // Poll 2: lightweight menuBarOnly poll skips /api/usage, /api/routing, /api/nodes, and non-GPU direct endpoints
        let (t2, s2) = await collector.collect(config: config, now: fixedNow.addingTimeInterval(30), forceNodesRefresh: false, menuBarOnly: true)
        XCTAssertEqual(transport.requestCount(matching: "/api/overview"), overviewAfter1 + 1)
        XCTAssertEqual(transport.requestCount(matching: "/api/usage"), usageAfter1)
        XCTAssertEqual(transport.requestCount(matching: "/api/routing"), routingAfter1)
        XCTAssertEqual(transport.requestCount(matching: "/api/nodes"), nodesAfter1)
        XCTAssertEqual(transport.requestCount(matching: "192.0.2.10:8081"), gatewayAfter1)
        XCTAssertEqual(transport.requestCount(matching: "192.0.2.40:9400/metrics"), promAfter1 + 1)

        // Preserves totalGPUs, cached usage/lanes, cached direct node, and keeps dashboard .online (not degraded)
        XCTAssertEqual(t2.totalGPUs, 11)
        XCTAssertEqual(t2.maxTempC, 72.0, accuracy: 0.1)
        XCTAssertEqual(t2.usageByModel24h.count, 1)
        XCTAssertEqual(t2.lanes.count, 2)
        XCTAssertEqual(t2.directNodes.count, 2)
        XCTAssertEqual(t2.directNodes.first { $0.name == "Primary Gateway" }?.health, .online)
        XCTAssertEqual(s2.first { $0.id == "fleet-dashboard" }?.health, .online)
    }

    private func configureDefaultFleetRoutes(on transport: MockHTTPTransport) {
        transport.setJSON(
            "http://192.0.2.10:8765/api/overview",
            json: """
            {
              "generated_at": "2026-12-01T22:00:00Z",
              "mode": "hybrid",
              "active_models": [
                {
                  "host": "gpu-node-1",
                  "service": "tabby",
                  "model": "Qwen3.8-Flash-Next",
                  "port": 8089,
                  "status": "online",
                  "backend": "exl3"
                },
                {
                  "host": "gpu-node-2",
                  "service": "vllm",
                  "model": "Model-B-A6000",
                  "port": 8090,
                  "status": "online",
                  "backend": "vllm"
                }
              ],
              "totals": {
                "requests_24h": 420,
                "requests_7d": 2800,
                "input_tokens": 1500000,
                "output_tokens": 250000,
                "success_rate_pct": 99.1
              },
              "gpu_summary": {
                "total_gpus": 10,
                "vram_used_mib": 218700,
                "vram_total_mib": 250282,
                "power_draw_w": 1850,
                "power_cap_w": 3200,
                "max_temp_c": 72.0,
                "by_host": [
                  { "host": "gpu-node-1", "gpu_count": 8, "vram_used_mib": 170835, "vram_total_mib": 192950, "power_draw_w": 1400, "power_cap_w": 2400, "max_temp_c": 72.0 }
                ]
              },
              "cache_summary": {
                "gateway_cached_ratio_pct": 64.5
              },
              "alerts_count": {
                "total": 1
              }
            }
            """
        )
        transport.setJSON(
            "http://192.0.2.10:8765/api/usage?window=24h",
            json: """
            {
              "summary": {
                "total_requests": 420,
                "prompt_tokens": 1500000,
                "completion_tokens": 250000,
                "success_rate_pct": 99.1
              },
              "by_model": [
                {
                  "model": "Qwen3.8-Flash-Next",
                  "requests": 300,
                  "success_count": 298,
                  "failure_count": 2,
                  "prompt_tokens": 1000000,
                  "completion_tokens": 180000,
                  "avg_duration_s": 3.4
                }
              ],
              "sidecar_usage": [
                {
                  "service": "speaches-stt",
                  "host": "gpu-node-2",
                  "category": "audio",
                  "requests": 24,
                  "models": ["whisper-large-v3"],
                  "last_seen_at": "2026-12-01T21:55:00Z"
                }
              ]
            }
            """
        )
        transport.setJSON(
            "http://192.0.2.10:8765/api/routing",
            json: """
            {
              "lanes": [
                { "name": "worker", "active": 2, "queued": 0, "active_limit": 8, "queue_limit": 32, "healthy": true },
                { "name": "fast", "active": 1, "queued": 1, "active_limit": 4, "queue_limit": 16, "healthy": true }
              ]
            }
            """
        )
        transport.setJSON(
            "http://192.0.2.10:8765/api/nodes",
            json: """
            {
              "nodes": [
                {
                  "hostname": "gpu-node-1",
                  "gpus": [
                    {
                      "index": 0,
                      "name": "NVIDIA GeForce RTX 3090",
                      "vram_used_mib": 21000,
                      "vram_total_mib": 24576,
                      "utilization_pct": 65,
                      "temp_c": 70,
                      "power_draw_w": 260,
                      "power_cap_w": 350,
                      "sm_clock_mhz": 1785,
                      "bound_services": ["tabby:8089"]
                    },
                    {
                      "index": 1,
                      "name": "NVIDIA GeForce RTX 3090",
                      "vram_used_mib": 20000,
                      "vram_total_mib": 24576,
                      "utilization_pct": 55,
                      "temp_c": 68,
                      "power_draw_w": 240,
                      "power_cap_w": 350,
                      "sm_clock_mhz": 1750,
                      "bound_services": ["tabby:8089"]
                    }
                  ]
                },
                {
                  "hostname": "gpu-node-2",
                  "gpus": [
                    {
                      "index": 0,
                      "name": "NVIDIA RTX A6000",
                      "vram_used_mib": 42000,
                      "vram_total_mib": 49152,
                      "utilization_pct": 80,
                      "temp_c": 72,
                      "power_draw_w": 270,
                      "power_cap_w": 300,
                      "sm_clock_mhz": 1800,
                      "bound_services": ["vllm:8090"]
                    }
                  ]
                }
              ]
            }
            """
        )
    }
}
