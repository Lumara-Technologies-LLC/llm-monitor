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

    func testProcessClassificationAndAgentGrouping() throws {
        let rawEntries: [SystemLocalHardwareReader.RawProcessEntry] = [
            // Runtimes
            .init(pid: 101, name: "ollama", path: "/usr/local/bin/ollama"),
            .init(pid: 102, name: "llama-server", path: "/opt/homebrew/bin/llama-server"),
            .init(pid: 103, name: "mlx_lm.server", path: "/opt/venv/bin/mlx_lm.server"),
            .init(pid: 104, name: "tabby", path: "/usr/local/bin/tabby"),
            // Agents with helper subprocesses
            .init(pid: 205, name: "Cursor Helper (Renderer)", path: "/Applications/Cursor.app/Contents/Frameworks/Cursor Helper (Renderer).app/Contents/MacOS/Cursor Helper (Renderer)"),
            .init(pid: 201, name: "Cursor", path: "/Applications/Cursor.app/Contents/MacOS/Cursor"),
            .init(pid: 206, name: "Cursor Helper (GPU)", path: "/Applications/Cursor.app/Contents/Frameworks/Cursor Helper (GPU).app/Contents/MacOS/Cursor Helper (GPU)"),
            .init(pid: 301, name: "Claude", path: "/Applications/Claude.app/Contents/MacOS/Claude"),
            .init(pid: 302, name: "Claude Helper (Renderer)", path: "/Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper"),
            .init(pid: 401, name: "Codex", path: "/Applications/Codex.app/Contents/MacOS/Codex"),
            .init(pid: 402, name: "ChatGPT", path: "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT"),
            .init(pid: 501, name: "omp", path: "/usr/local/bin/omp"),
            // Excluded system helpers and self
            .init(pid: 901, name: "LLMMonitor", path: "/Applications/LLMMonitor.app/Contents/MacOS/LLMMonitor"),
            .init(pid: 902, name: "CursorUIViewService", path: "/System/Library/CoreServices/CursorUIViewService.app/Contents/MacOS/CursorUIViewService"),
            .init(pid: 903, name: "MTLCompilerService", path: "/System/Library/Frameworks/Metal.framework/Versions/A/XPCServices/MTLCompilerService.xpc/Contents/MacOS/MTLCompilerService"),
            .init(pid: 904, name: "AudioComponentRegistrar", path: "/System/Library/Frameworks/AudioToolbox.framework/XPCServices/AudioComponentRegistrar.xpc/Contents/MacOS/AudioComponentRegistrar"),
            .init(pid: 905, name: "textcomposerd", path: "/usr/libexec/textcomposerd")
        ]

        let grouped = SystemLocalHardwareReader.classifyAndGroupProcesses(rawEntries)

        let runtimes = grouped.filter { $0.category == "runtime" }
        XCTAssertEqual(runtimes.count, 4)
        XCTAssertTrue(runtimes.allSatisfy { $0.instanceCount == 1 })

        let agents = grouped.filter { $0.category == "agent" }
        XCTAssertEqual(agents.count, 4)

        let cursor = try XCTUnwrap(agents.first { $0.name == "Cursor" })
        XCTAssertEqual(cursor.category, "agent")
        XCTAssertEqual(cursor.id, 201)
        XCTAssertEqual(cursor.instanceCount, 3)

        let claude = try XCTUnwrap(agents.first { $0.name == "Claude" })
        XCTAssertEqual(claude.category, "agent")
        XCTAssertEqual(claude.id, 301)
        XCTAssertEqual(claude.instanceCount, 2)

        let codex = try XCTUnwrap(agents.first { $0.name == "Codex / ChatGPT" })
        XCTAssertEqual(codex.category, "agent")
        XCTAssertEqual(codex.instanceCount, 2)

        let omp = try XCTUnwrap(agents.first { $0.name == "OMP" })
        XCTAssertEqual(omp.category, "agent")
        XCTAssertEqual(omp.id, 501)
        XCTAssertEqual(omp.instanceCount, 1)

        // None of the excluded processes should appear
        let excludedPIDs: Set<Int32> = [901, 902, 903, 904, 905]
        XCTAssertTrue(grouped.allSatisfy { !excludedPIDs.contains($0.id) })
    }

    func testLocalFileSystemReaderListFilesWithMetadataFiltersByExtensionAndModifiedSince() throws {
        let rawTempDir = try TestTempDirectory.make(prefix: "LLMMonitorMetaWalk")
        let tempDir = rawTempDir.resolvingSymlinksInPath()
        defer { TestTempDirectory.remove(tempDir) }

        let nestedDir = tempDir.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)

        let recentJSONL = nestedDir.appendingPathComponent("recent.jsonl")
        let oldJSONL = nestedDir.appendingPathComponent("old.jsonl")
        let recentTXT = nestedDir.appendingPathComponent("notes.txt")

        let recentContent = Data("{\"hello\":\"world\"}\n".utf8)
        let oldContent = Data("{\"old\":true}\n".utf8)
        try recentContent.write(to: recentJSONL)
        try oldContent.write(to: oldJSONL)
        try Data("plain".utf8).write(to: recentTXT)

        let now = Date()
        let oldDate = now.addingTimeInterval(-10 * 86_400)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: oldJSONL.path)

        let fs = LocalFileSystemReader(allowedRoots: [tempDir.path])
        let cutoff = now.addingTimeInterval(-7 * 86_400)

        let filtered = fs.listFilesWithMetadata(
            inDirectory: tempDir.path,
            matchingExtension: "jsonl",
            maxDepth: 3,
            modifiedSince: cutoff
        )
        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(URL(fileURLWithPath: filtered[0].path).resolvingSymlinksInPath().path, recentJSONL.path)
        XCTAssertNotNil(filtered[0].modificationDate)
        XCTAssertEqual(filtered[0].fileSize, UInt64(recentContent.count))

        let allJSONL = fs.listFilesWithMetadata(
            inDirectory: tempDir.path,
            matchingExtension: ".jsonl",
            maxDepth: 3,
            modifiedSince: nil
        )
        XCTAssertEqual(
            allJSONL.map { URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path },
            [oldJSONL.path, recentJSONL.path]
        )
    }

    func testConfigDiscoveryCacheReturnsIdenticalResultsOnRepeatedReads() throws {
        let rawTempDir = try TestTempDirectory.make(prefix: "LLMMonitorDiscoveryCache")
        let tempDir = rawTempDir.resolvingSymlinksInPath()
        defer { TestTempDirectory.remove(tempDir) }

        let fleetDir = tempDir.appendingPathComponent(".config/fleet-models", isDirectory: true)
        let opencodeDir = tempDir.appendingPathComponent(".config/opencode", isDirectory: true)
        try FileManager.default.createDirectory(at: fleetDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: opencodeDir, withIntermediateDirectories: true)

        let modelsURL = fleetDir.appendingPathComponent("models.json")
        let opencodeURL = opencodeDir.appendingPathComponent("opencode.json")

        try """
        {
          "providers": {
            "local-llama": { "baseUrl": "http://127.0.0.1:8645/v1" },
            "lan-vllm": { "baseUrl": "http://192.168.1.40:8090/v1" }
          }
        }
        """.write(to: modelsURL, atomically: true, encoding: .utf8)

        try """
        {
          "provider": {
            "anthropic": { "options": { "baseURL": "https://api.anthropic.com/v1" } }
          }
        }
        """.write(to: opencodeURL, atomically: true, encoding: .utf8)

        let fs = LocalFileSystemReader(allowedRoots: [tempDir.path])
        let discoveryA = ConfigDiscovery(fileSystem: fs, homeDirectory: tempDir.path)
        let discoveryB = ConfigDiscovery(fileSystem: fs, homeDirectory: tempDir.path)

        let first = discoveryA.discover(additionalAllowedHosts: ["192.168.1.40"])
        let second = discoveryB.discover(additionalAllowedHosts: ["192.168.1.40"])

        XCTAssertEqual(first, second)
        XCTAssertEqual(first.localOpenAIBaseURLs.map(\.absoluteString), ["http://127.0.0.1:8645/v1"])
        XCTAssertEqual(first.remoteOpenAIBaseURLs.map(\.absoluteString), ["http://192.168.1.40:8090/v1"])
        XCTAssertEqual(first.cloudBaseURLs.map(\.absoluteString), ["https://api.anthropic.com/v1"])

        // Updating models.json with a new entry invalidates cache via mtime/size change
        try """
        {
          "providers": {
            "local-llama": { "baseUrl": "http://127.0.0.1:8645/v1" },
            "local-extra": { "baseUrl": "http://127.0.0.1:8646/v1" },
            "lan-vllm": { "baseUrl": "http://192.168.1.40:8090/v1" }
          }
        }
        """.write(to: modelsURL, atomically: true, encoding: .utf8)

        let updated = discoveryA.discover(additionalAllowedHosts: ["192.168.1.40"])
        XCTAssertEqual(
            updated.localOpenAIBaseURLs.map(\.absoluteString),
            ["http://127.0.0.1:8646/v1", "http://127.0.0.1:8645/v1"]
        )
    }
}
