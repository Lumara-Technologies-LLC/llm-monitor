import Foundation
import XCTest
@testable import LLMMonitorCore

final class AppleSiliconAndLocalTests: XCTestCase {
    private let fixedNow = Date(timeIntervalSince1970: 1_796_200_000)

    func testAppleSiliconGPUCollectorOnline() async {
        let hardware = MockLocalHardwareReader(
            gpuResult: .success(
                IOKitGPUReading(
                    model: "Apple M1 Max",
                    coreCount: 24,
                    deviceUtilizationPct: 42.5,
                    rendererUtilizationPct: 38.0,
                    tilerUtilizationPct: 14.0,
                    allocMemoryBytes: 10_737_418_240,
                    inUseMemoryBytes: 6_442_450_944,
                    recoveryCount: 1
                )
            ),
            memoryReading: SystemMemoryReading(
                totalBytes: 68_719_476_736,
                usedBytes: 40_000_000_000,
                pressure: .warning,
                thermalState: .fair
            )
        )

        let collector = AppleSiliconGPUCollector(hardwareReader: hardware)
        let (gpu, sources) = await collector.collect(config: .default, now: fixedNow)

        XCTAssertTrue(gpu.available)
        XCTAssertEqual(gpu.name, "Apple M1 Max")
        XCTAssertEqual(gpu.coreCount, 24)
        XCTAssertEqual(gpu.deviceUtilizationPct, 42.5, accuracy: 0.001)
        XCTAssertEqual(gpu.rendererUtilizationPct, 38.0)
        XCTAssertEqual(gpu.tilerUtilizationPct, 14.0)
        XCTAssertEqual(gpu.gpuAllocBytes, 10_737_418_240)
        XCTAssertEqual(gpu.gpuInUseBytes, 6_442_450_944)
        XCTAssertEqual(gpu.unifiedMemoryTotalBytes, 68_719_476_736)
        XCTAssertEqual(gpu.unifiedMemoryUsedBytes, 40_000_000_000)
        XCTAssertEqual(gpu.memoryPressure, .warning)
        XCTAssertEqual(gpu.thermalState, .fair)
        XCTAssertEqual(gpu.recoveryCount, 1)

        XCTAssertEqual(sources.count, 1)
        XCTAssertEqual(sources[0].id, "local-gpu")
        XCTAssertEqual(sources[0].scope, .local)
        XCTAssertEqual(sources[0].health, .online)
        XCTAssertEqual(sources[0].lastSuccessAt, fixedNow)
        XCTAssertTrue(sources[0].message?.contains("Apple M1 Max") == true)
    }

    func testAppleSiliconGPUCollectorDisabledReturnsUnconfigured() async {
        let hardware = MockLocalHardwareReader()
        let collector = AppleSiliconGPUCollector(hardwareReader: hardware)
        var config = AppConfig.default
        config.enableLocalGPU = false

        let (gpu, sources) = await collector.collect(config: config, now: fixedNow)

        XCTAssertFalse(gpu.available)
        XCTAssertEqual(gpu, .empty)
        XCTAssertEqual(sources.count, 1)
        XCTAssertEqual(sources[0].health, .unconfigured)
        XCTAssertEqual(sources[0].scope, .local)
    }

    func testAppleSiliconGPUCollectorHardwareErrorDegradedAndOffline() async {
        let hardware = MockLocalHardwareReader(
            gpuResult: .failure(LocalHardwareReaderError.gpuServiceUnavailable),
            memoryReading: SystemMemoryReading(
                totalBytes: 68_719_476_736,
                usedBytes: 24_000_000_000,
                pressure: .nominal,
                thermalState: .nominal
            )
        )
        let collector = AppleSiliconGPUCollector(hardwareReader: hardware)

        let (degradedGPU, degradedSources) = await collector.collect(config: .default, now: fixedNow)
        XCTAssertFalse(degradedGPU.available)
        XCTAssertEqual(degradedGPU.unifiedMemoryTotalBytes, 68_719_476_736)
        XCTAssertEqual(degradedGPU.unifiedMemoryUsedBytes, 24_000_000_000)
        XCTAssertEqual(degradedSources.first?.health, .degraded)

        hardware.setMemoryReading(
            SystemMemoryReading(
                totalBytes: 0,
                usedBytes: 0,
                pressure: .unknown,
                thermalState: .unknown
            )
        )
        let (offlineGPU, offlineSources) = await collector.collect(config: .default, now: fixedNow)
        XCTAssertFalse(offlineGPU.available)
        XCTAssertEqual(offlineSources.first?.health, .offline)
    }

    func testLocalRuntimeCollectorDisabledReturnsUnconfigured() async {
        let collector = LocalRuntimeCollector(
            transport: MockHTTPTransport(),
            fileSystem: MockFileSystemReading(),
            hardwareReader: MockLocalHardwareReader(),
            homeDirectory: "/mock-home"
        )
        var config = AppConfig.default
        config.enableLocalRuntimes = false

        let (output, sources) = await collector.collect(config: config, now: fixedNow)
        XCTAssertTrue(output.runtimes.isEmpty)
        XCTAssertTrue(output.processes.isEmpty)
        XCTAssertEqual(sources.count, 1)
        XCTAssertEqual(sources[0].health, .unconfigured)
    }

    func testOllamaMTPLXAuthRequiredLMStudioOfflineAndLocalDiscovery() async throws {
        let home = "/mock-home"
        let transport = MockHTTPTransport()
        let fs = MockFileSystemReading()
        let hardware = MockLocalHardwareReader(
            llmProcesses: [
                LocalProcessInfo(id: 4101, name: "mtplx", command: "/usr/local/bin/mtplx --port 8000")
            ]
        )

        // Ollama /api/ps + /api/tags
        transport.setJSON(
            "http://127.0.0.1:11434/api/ps",
            json: """
            {
              "models": [
                {
                  "name": "qwen3:8b",
                  "size_vram": 5368709120,
                  "context_length": 32768
                }
              ]
            }
            """
        )
        transport.setJSON(
            "http://127.0.0.1:11434/api/tags",
            json: """
            {
              "models": [
                { "name": "qwen3:8b" },
                { "name": "nomic-embed-text:latest" }
              ]
            }
            """
        )

        // MTPLX 8000 returns 401; MTPLX 8002 returns 403
        transport.setStatus("http://127.0.0.1:8000/v1/models", statusCode: 401, latencyMs: 3.0)
        transport.setStatus("http://127.0.0.1:8002/v1/models", statusCode: 403, latencyMs: 2.5)

        // LM Studio offline (timeout)
        transport.setTimeout("http://127.0.0.1:1234/v1/models")

        // MTPLX installed packs & 24h logs
        fs.addTextFile(atPath: "\(home)/.mtplx/models/qwen3-coder-pack/config.json", content: "{}", mtime: fixedNow)
        fs.addTextFile(atPath: "\(home)/.mtplx/models/llama3-pack/config.json", content: "{}", mtime: fixedNow)

        let recentTs = Int(fixedNow.timeIntervalSince1970) - 300
        let olderRecentTs = Int(fixedNow.timeIntervalSince1970) - 3600
        let staleTs = Int(fixedNow.timeIntervalSince1970) - 90_000
        let logContent = """
        {"logged_at_s": \(recentTs), "model": "qwen3-coder-pack"}
        {"ts": \(olderRecentTs * 1000), "model": "qwen3-coder-pack"}
        {"logged_at_s": \(staleTs), "model": "qwen3-coder-pack"}
        not-valid-json
        """
        fs.addTextFile(atPath: "\(home)/.mtplx/logs/request-log-8000.jsonl", content: logContent, mtime: fixedNow)

        // ConfigDiscovery discovers http://127.0.0.1:8645/v1
        fs.addTextFile(
            atPath: "\(home)/.config/fleet-models/models.json",
            content: """
            {
              "providers": {
                "local-llama": {
                  "baseUrl": "http://127.0.0.1:8645/v1"
                }
              }
            }
            """,
            mtime: fixedNow
        )
        transport.setJSON(
            "http://127.0.0.1:8645/v1/models",
            json: """
            {
              "data": [
                { "id": "local-qwen-8645" }
              ]
            }
            """
        )

        let collector = LocalRuntimeCollector(
            transport: transport,
            fileSystem: fs,
            hardwareReader: hardware,
            homeDirectory: home
        )

        let (output, sources) = await collector.collect(config: .default, now: fixedNow)
        XCTAssertEqual(output.processes.count, 1)
        XCTAssertEqual(output.runtimes.count, 5)

        let ollama = try XCTUnwrap(output.runtimes.first { $0.id == "ollama" })
        XCTAssertEqual(ollama.health, .online)
        XCTAssertEqual(ollama.loadedModels.count, 1)
        XCTAssertEqual(ollama.loadedModels[0].name, "qwen3:8b")
        XCTAssertEqual(ollama.loadedModels[0].vramBytes, 5_368_709_120)
        XCTAssertEqual(ollama.loadedModels[0].contextLength, 32_768)
        XCTAssertEqual(ollama.availableModels, ["qwen3:8b", "nomic-embed-text:latest"])

        let mtplx8000 = try XCTUnwrap(output.runtimes.first { $0.id == "mtplx-8000" })
        XCTAssertEqual(mtplx8000.health, .online)
        XCTAssertEqual(mtplx8000.errorDetail, "Running (auth required)")
        XCTAssertEqual(mtplx8000.recentRequestCount24h, 2)
        XCTAssertEqual(mtplx8000.availableModels, ["llama3-pack", "qwen3-coder-pack"])
        XCTAssertEqual(mtplx8000.loadedModels.map(\.name), ["llama3-pack", "qwen3-coder-pack"])

        let mtplx8002 = try XCTUnwrap(output.runtimes.first { $0.id == "mtplx-8002" })
        XCTAssertEqual(mtplx8002.health, .online)
        XCTAssertEqual(mtplx8002.errorDetail, "Running (auth required)")
        XCTAssertEqual(mtplx8002.recentRequestCount24h, 0)

        let lmStudio = try XCTUnwrap(output.runtimes.first { $0.id == "lmstudio" })
        XCTAssertEqual(lmStudio.health, .offline)
        XCTAssertEqual(lmStudio.errorDetail, "Timed out")

        let discovered = try XCTUnwrap(output.runtimes.first { $0.id == "local-127.0.0.1-8645" })
        XCTAssertEqual(discovered.health, .online)
        XCTAssertEqual(discovered.loadedModels.map(\.name), ["local-qwen-8645"])

        XCTAssertEqual(sources.count, 5)
    }

    func testLocalRuntimeMalformedJSONAndPartialFailures() async {
        let transport = MockHTTPTransport()
        let fs = MockFileSystemReading()
        let hardware = MockLocalHardwareReader()

        // Ollama: /api/ps malformed, /api/tags valid -> .degraded
        transport.setJSON("http://127.0.0.1:11434/api/ps", json: "{broken")
        transport.setJSON("http://127.0.0.1:11434/api/tags", json: #"{"models":[{"name":"llama3:8b"}]}"#)

        // MTPLX 8000: 200 with malformed /v1/models JSON -> .degraded
        transport.setJSON("http://127.0.0.1:8000/v1/models", json: "not-json")

        // MTPLX 8002: HTTP 500 -> .offline
        transport.setStatus("http://127.0.0.1:8002/v1/models", statusCode: 500)

        let collector = LocalRuntimeCollector(
            transport: transport,
            fileSystem: fs,
            hardwareReader: hardware,
            homeDirectory: "/mock-home"
        )

        let (output, _) = await collector.collect(config: .default, now: fixedNow)

        let ollama = output.runtimes.first { $0.id == "ollama" }
        XCTAssertEqual(ollama?.health, .degraded)
        XCTAssertEqual(ollama?.availableModels, ["llama3:8b"])
        XCTAssertEqual(ollama?.errorDetail, "Malformed /api/ps JSON")

        let mtplx8000 = output.runtimes.first { $0.id == "mtplx-8000" }
        XCTAssertEqual(mtplx8000?.health, .degraded)
        XCTAssertEqual(mtplx8000?.errorDetail, "Malformed /v1/models JSON")

        let mtplx8002 = output.runtimes.first { $0.id == "mtplx-8002" }
        XCTAssertEqual(mtplx8002?.health, .offline)
        XCTAssertEqual(mtplx8002?.errorDetail, "HTTP 500")
    }

    func testSystemLocalHardwareReaderRepeatedMemoryAndThermalCallsSucceed() {
        let reader = SystemLocalHardwareReader()
        for _ in 0..<100 {
            let reading = reader.readSystemMemoryAndThermal()
            XCTAssertGreaterThan(reading.totalBytes, 0)
            XCTAssertLessThanOrEqual(reading.usedBytes, reading.totalBytes)
            XCTAssertNotEqual(reading.pressure, .unknown)
        }
    }
}
