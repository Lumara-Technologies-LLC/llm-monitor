import Foundation
import os

public struct LocalRuntimeCollector: TelemetryCollector {
    public typealias Output = LocalRuntimeCollectionOutput

    private struct CachedMTPLXCount: Sendable {
        var mtime: Date?
        var size: UInt64?
        var countedAt: Date
        var count: Int
    }

    private struct CachedPacks: Sendable {
        var dirMtime: Date?
        var cachedAt: Date
        var packs: [String]
    }

    private struct LocalCacheState: Sendable {
        var mtplxCounts: [Int: CachedMTPLXCount] = [:]
        var installedPacks: CachedPacks?
    }

    private let transport: any HTTPTransport
    private let fileSystem: any FileSystemReading
    private let hardwareReader: any LocalHardwareReader
    private let configDiscovery: ConfigDiscovery
    private let homeDirectory: String
    private let cacheLock = OSAllocatedUnfairLock(initialState: LocalCacheState())

    private static let builtInCanonicalKeys: Set<String> = [
        "127.0.0.1:11434",
        "127.0.0.1:8000",
        "127.0.0.1:8002",
        "127.0.0.1:1234"
    ]

    public init(
        transport: any HTTPTransport = URLSessionHTTPTransport(),
        fileSystem: any FileSystemReading = LocalFileSystemReader(),
        hardwareReader: any LocalHardwareReader = SystemLocalHardwareReader(),
        configDiscovery: ConfigDiscovery? = nil,
        homeDirectory: String = NSHomeDirectory()
    ) {
        self.transport = transport
        self.fileSystem = fileSystem
        self.hardwareReader = hardwareReader
        self.homeDirectory = homeDirectory
        self.configDiscovery = configDiscovery ?? ConfigDiscovery(
            fileSystem: fileSystem,
            homeDirectory: homeDirectory
        )
    }

    public func collect(config: AppConfig, now: Date) async -> (LocalRuntimeCollectionOutput, [SourceStatus]) {
        guard config.enableLocalRuntimes else {
            let status = SourceStatus(
                id: "local-runtimes",
                name: "Local Runtimes",
                scope: .local,
                health: .unconfigured,
                message: "Disabled in settings"
            )
            return (.empty, [status])
        }

        let probeTimeout = min(max(config.requestTimeoutSeconds, 0.5), 1.5)
        let processes = hardwareReader.listLLMProcesses()
        let allowedRoots: [String]? = (homeDirectory == NSHomeDirectory()) ? nil : [homeDirectory]

        let mtplxInstalledModels = readMTPLXInstalledPacks(now: now, allowedRoots: allowedRoots)
        let mtplx8000RequestCount = readMTPLXRequestCount24h(port: 8000, now: now, allowedRoots: allowedRoots)
        let mtplx8002RequestCount = readMTPLXRequestCount24h(port: 8002, now: now, allowedRoots: allowedRoots)

        let discovered = configDiscovery.discover(excludingCanonicalKeys: Self.builtInCanonicalKeys)
        let targets = buildTargets(
            discoveredLocalURLs: discovered.localOpenAIBaseURLs,
            mtplxInstalledModels: mtplxInstalledModels,
            mtplx8000Requests: mtplx8000RequestCount,
            mtplx8002Requests: mtplx8002RequestCount
        )

        var indexedResults: [(Int, LocalRuntimeStatus, SourceStatus)] = []
        indexedResults.reserveCapacity(targets.count)

        await withTaskGroup(of: (Int, LocalRuntimeStatus, SourceStatus).self) { group in
            for (index, target) in targets.enumerated() {
                group.addTask {
                    let (runtime, source) = await probeTarget(
                        target,
                        timeout: probeTimeout,
                        now: now,
                        processes: processes
                    )
                    return (index, runtime, source)
                }
            }

            for await result in group {
                indexedResults.append(result)
            }
        }

        indexedResults.sort { $0.0 < $1.0 }
        let runtimes = indexedResults.map(\.1)
        let sources = indexedResults.map(\.2)

        return (LocalRuntimeCollectionOutput(runtimes: runtimes, processes: processes), sources)
    }

    private enum ProbeKind: Sendable {
        case ollama
        case openAICompatible(installedPacks: [String], recentRequestCount24h: Int, processKeywords: [String])
    }

    private struct ProbeTarget: Sendable {
        let id: String
        let name: String
        let baseURLString: String
        let kind: ProbeKind
    }

    private func buildTargets(
        discoveredLocalURLs: [URL],
        mtplxInstalledModels: [String],
        mtplx8000Requests: Int,
        mtplx8002Requests: Int
    ) -> [ProbeTarget] {
        var targets: [ProbeTarget] = [
            ProbeTarget(
                id: "ollama",
                name: "Ollama",
                baseURLString: "http://127.0.0.1:11434",
                kind: .ollama
            ),
            ProbeTarget(
                id: "mtplx-8000",
                name: "MTPLX (8000)",
                baseURLString: "http://127.0.0.1:8000",
                kind: .openAICompatible(
                    installedPacks: mtplxInstalledModels,
                    recentRequestCount24h: mtplx8000Requests,
                    processKeywords: ["mtplx"]
                )
            ),
            ProbeTarget(
                id: "mtplx-8002",
                name: "MTPLX (8002)",
                baseURLString: "http://127.0.0.1:8002",
                kind: .openAICompatible(
                    installedPacks: mtplxInstalledModels,
                    recentRequestCount24h: mtplx8002Requests,
                    processKeywords: ["mtplx"]
                )
            ),
            ProbeTarget(
                id: "lmstudio",
                name: "LM Studio",
                baseURLString: "http://127.0.0.1:1234",
                kind: .openAICompatible(
                    installedPacks: [],
                    recentRequestCount24h: 0,
                    processKeywords: ["lm studio", "lm-studio", "lmstudio"]
                )
            )
        ]

        for url in discoveredLocalURLs {
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let port = components?.port ?? (components?.scheme?.lowercased() == "https" ? 443 : 80)
            let host = AllowlistPolicy.canonicalHost(for: components?.host ?? "127.0.0.1")
            let id = "local-\(host)-\(port)"
            let name = "Local OpenAI (\(port))"
            targets.append(
                ProbeTarget(
                    id: id,
                    name: name,
                    baseURLString: url.absoluteString,
                    kind: .openAICompatible(
                        installedPacks: [],
                        recentRequestCount24h: 0,
                        processKeywords: ["llama-server", "vllm", "mtplx", "ollama"]
                    )
                )
            )
        }

        return targets
    }

    private func probeTarget(
        _ target: ProbeTarget,
        timeout: TimeInterval,
        now: Date,
        processes: [LocalProcessInfo]
    ) async -> (LocalRuntimeStatus, SourceStatus) {
        switch target.kind {
        case .ollama:
            return await probeOllama(target: target, timeout: timeout, now: now, processes: processes)
        case .openAICompatible(let installedPacks, let recentRequests24h, let processKeywords):
            return await probeOpenAICompatible(
                target: target,
                installedPacks: installedPacks,
                recentRequests24h: recentRequests24h,
                processKeywords: processKeywords,
                timeout: timeout,
                now: now,
                processes: processes
            )
        }
    }

    private func probeOllama(
        target: ProbeTarget,
        timeout: TimeInterval,
        now: Date,
        processes: [LocalProcessInfo]
    ) async -> (LocalRuntimeStatus, SourceStatus) {
        guard let baseURL = URL(string: target.baseURLString),
              let psURL = Self.endpointURL(baseURL: baseURL, path: "/api/ps"),
              let tagsURL = Self.endpointURL(baseURL: baseURL, path: "/api/tags") else {
            let runtime = LocalRuntimeStatus(
                id: target.id,
                name: target.name,
                endpoint: target.baseURLString,
                health: .offline,
                errorDetail: "Invalid endpoint URL"
            )
            let source = SourceStatus(
                id: target.id,
                name: target.name,
                scope: .local,
                health: .offline,
                message: "Invalid endpoint URL"
            )
            return (runtime, source)
        }

        async let psResult = fetchResponse(url: psURL, timeout: timeout)
        async let tagsResult = fetchResponse(url: tagsURL, timeout: timeout)

        let psOutcome = await psResult
        let tagsOutcome = await tagsResult

        var loadedModels: [LocalRuntimeModel] = []
        var availableModels: [String] = []
        var psHealthy = false
        var tagsHealthy = false
        var authRequired = false
        var latencies: [Double] = []
        var errorMessages: [String] = []

        switch psOutcome {
        case .success(let response):
            latencies.append(response.latencyMs)
            if response.statusCode == 200 {
                if let parsed = Self.parseOllamaPS(data: response.data, runtimeID: target.id) {
                    loadedModels = parsed
                    psHealthy = true
                } else {
                    errorMessages.append("Malformed /api/ps JSON")
                }
            } else if response.statusCode == 401 || response.statusCode == 403 {
                authRequired = true
                psHealthy = true
            } else {
                errorMessages.append("/api/ps HTTP \(response.statusCode)")
            }
        case .failure(let error):
            errorMessages.append(Self.conciseError(error))
        }

        switch tagsOutcome {
        case .success(let response):
            latencies.append(response.latencyMs)
            if response.statusCode == 200 {
                if let parsed = Self.parseOllamaTags(data: response.data) {
                    availableModels = parsed
                    tagsHealthy = true
                } else {
                    errorMessages.append("Malformed /api/tags JSON")
                }
            } else if response.statusCode == 401 || response.statusCode == 403 {
                authRequired = true
                tagsHealthy = true
            } else {
                errorMessages.append("/api/tags HTTP \(response.statusCode)")
            }
        case .failure(let error):
            errorMessages.append(Self.conciseError(error))
        }

        let avgLatency: Double? = latencies.isEmpty
            ? nil
            : latencies.reduce(0, +) / Double(latencies.count)

        let health: SourceHealth
        let errorDetail: String?
        if authRequired {
            health = .online
            errorDetail = "Running (auth required)"
        } else if psHealthy && tagsHealthy {
            health = .online
            errorDetail = nil
        } else if psHealthy || tagsHealthy {
            health = .degraded
            errorDetail = errorMessages.first
        } else {
            health = .offline
            let hasProcess = processes.contains { $0.name.lowercased().contains("ollama") }
            errorDetail = hasProcess ? "Process running; API unreachable" : (errorMessages.first ?? "Offline")
        }

        let runtime = LocalRuntimeStatus(
            id: target.id,
            name: target.name,
            endpoint: target.baseURLString,
            health: health,
            loadedModels: loadedModels,
            availableModels: availableModels,
            recentRequestCount24h: 0,
            errorDetail: errorDetail
        )
        let sourceMessage: String? = errorDetail ?? (loadedModels.isEmpty
            ? "\(availableModels.count) installed"
            : "\(loadedModels.count) loaded")
        let source = SourceStatus(
            id: target.id,
            name: target.name,
            scope: .local,
            health: health,
            latencyMs: avgLatency,
            lastSuccessAt: (health == .online || health == .degraded) ? now : nil,
            message: sourceMessage
        )
        return (runtime, source)
    }

    private func probeOpenAICompatible(
        target: ProbeTarget,
        installedPacks: [String],
        recentRequests24h: Int,
        processKeywords: [String],
        timeout: TimeInterval,
        now: Date,
        processes: [LocalProcessInfo]
    ) async -> (LocalRuntimeStatus, SourceStatus) {
        guard let baseURL = URL(string: target.baseURLString),
              let modelsURL = Self.openAIModelsURL(from: baseURL) else {
            let runtime = LocalRuntimeStatus(
                id: target.id,
                name: target.name,
                endpoint: target.baseURLString,
                health: .offline,
                availableModels: installedPacks,
                recentRequestCount24h: recentRequests24h,
                errorDetail: "Invalid endpoint URL"
            )
            let source = SourceStatus(
                id: target.id,
                name: target.name,
                scope: .local,
                health: .offline,
                message: "Invalid endpoint URL"
            )
            return (runtime, source)
        }

        let matchingProcess = processes.contains { proc in
            let lowerName = proc.name.lowercased()
            let lowerCmd = proc.command.lowercased()
            return processKeywords.contains { lowerName.contains($0) || lowerCmd.contains($0) }
        }

        let outcome = await fetchResponse(url: modelsURL, timeout: timeout)
        switch outcome {
        case .success(let response):
            if response.statusCode == 200 {
                if let modelIDs = Self.parseOpenAIModels(data: response.data) {
                    let loaded = modelIDs.map {
                        LocalRuntimeModel(name: $0, runtime: target.id, isLoaded: true)
                    }
                    let available = Array(Set(modelIDs + installedPacks)).sorted()
                    let runtime = LocalRuntimeStatus(
                        id: target.id,
                        name: target.name,
                        endpoint: target.baseURLString,
                        health: .online,
                        loadedModels: loaded,
                        availableModels: available,
                        recentRequestCount24h: recentRequests24h,
                        errorDetail: nil
                    )
                    let source = SourceStatus(
                        id: target.id,
                        name: target.name,
                        scope: .local,
                        health: .online,
                        latencyMs: response.latencyMs,
                        lastSuccessAt: now,
                        message: loaded.isEmpty ? "Online (0 models)" : "\(loaded.count) models"
                    )
                    return (runtime, source)
                } else {
                    let runtime = LocalRuntimeStatus(
                        id: target.id,
                        name: target.name,
                        endpoint: target.baseURLString,
                        health: .degraded,
                        loadedModels: [],
                        availableModels: installedPacks,
                        recentRequestCount24h: recentRequests24h,
                        errorDetail: "Malformed /v1/models JSON"
                    )
                    let source = SourceStatus(
                        id: target.id,
                        name: target.name,
                        scope: .local,
                        health: .degraded,
                        latencyMs: response.latencyMs,
                        lastSuccessAt: now,
                        message: "Malformed /v1/models JSON"
                    )
                    return (runtime, source)
                }
            } else if response.statusCode == 401 || response.statusCode == 403 {
                let fallbackLoaded: [LocalRuntimeModel] = matchingProcess
                    ? installedPacks.map { LocalRuntimeModel(name: $0, runtime: target.id, isLoaded: true) }
                    : []
                let detail = "Running (auth required)"
                let runtime = LocalRuntimeStatus(
                    id: target.id,
                    name: target.name,
                    endpoint: target.baseURLString,
                    health: .online,
                    loadedModels: fallbackLoaded,
                    availableModels: installedPacks,
                    recentRequestCount24h: recentRequests24h,
                    errorDetail: detail
                )
                let source = SourceStatus(
                    id: target.id,
                    name: target.name,
                    scope: .local,
                    health: .online,
                    latencyMs: response.latencyMs,
                    lastSuccessAt: now,
                    message: detail
                )
                return (runtime, source)
            } else {
                let detail = "HTTP \(response.statusCode)"
                let runtime = LocalRuntimeStatus(
                    id: target.id,
                    name: target.name,
                    endpoint: target.baseURLString,
                    health: .offline,
                    loadedModels: [],
                    availableModels: installedPacks,
                    recentRequestCount24h: recentRequests24h,
                    errorDetail: detail
                )
                let source = SourceStatus(
                    id: target.id,
                    name: target.name,
                    scope: .local,
                    health: .offline,
                    latencyMs: response.latencyMs,
                    message: detail
                )
                return (runtime, source)
            }

        case .failure(let error):
            let detail = Self.conciseError(error)
            let runtime = LocalRuntimeStatus(
                id: target.id,
                name: target.name,
                endpoint: target.baseURLString,
                health: .offline,
                loadedModels: [],
                availableModels: installedPacks,
                recentRequestCount24h: recentRequests24h,
                errorDetail: detail
            )
            let source = SourceStatus(
                id: target.id,
                name: target.name,
                scope: .local,
                health: .offline,
                message: detail
            )
            return (runtime, source)
        }
    }

    private func fetchResponse(url: URL, timeout: TimeInterval) async -> Result<HTTPResponseData, Error> {
        do {
            let response = try await transport.get(url: url, timeout: timeout)
            return .success(response)
        } catch {
            return .failure(error)
        }
    }

    private func readMTPLXInstalledPacks(now: Date, allowedRoots: [String]?) -> [String] {
        let modelsDir = URL(fileURLWithPath: homeDirectory, isDirectory: true)
            .appendingPathComponent(".mtplx/models", isDirectory: true).path
        guard AllowlistPolicy.isAllowedFilePath(modelsDir, allowedRoots: allowedRoots) else {
            return []
        }

        let dirMtime = fileSystem.modificationDate(atPath: modelsDir)
        if fileSystem is LocalFileSystemReader {
            let cached: [String]? = cacheLock.withLock { state in
                guard let entry = state.installedPacks,
                      entry.dirMtime == dirMtime,
                      abs(now.timeIntervalSince(entry.cachedAt)) < 60.0 else {
                    return nil
                }
                return entry.packs
            }
            if let cached {
                return cached
            }
        }

        var packs = Set<String>()
        let files = fileSystem.listFiles(inDirectory: modelsDir, matchingExtension: nil, maxDepth: 2)
        let baseComponents = (modelsDir as NSString).standardizingPath.split(separator: "/")
        for filePath in files {
            let components = (filePath as NSString).standardizingPath.split(separator: "/")
            if components.count > baseComponents.count {
                let candidate = String(components[baseComponents.count])
                if !candidate.hasPrefix(".") {
                    packs.insert(candidate)
                }
            }
        }

        if packs.isEmpty, fileSystem is LocalFileSystemReader,
           let entries = try? FileManager.default.contentsOfDirectory(atPath: modelsDir) {
            for entry in entries where !entry.hasPrefix(".") {
                if !AllowlistPolicy.isForbiddenComponentName(entry) {
                    packs.insert(entry)
                }
            }
        }

        let sorted = packs.sorted()
        if fileSystem is LocalFileSystemReader {
            cacheLock.withLock { state in
                state.installedPacks = CachedPacks(dirMtime: dirMtime, cachedAt: now, packs: sorted)
            }
        }
        return sorted
    }

    private func readMTPLXRequestCount24h(port: Int, now: Date, allowedRoots: [String]?) -> Int {
        let logPath = URL(fileURLWithPath: homeDirectory, isDirectory: true)
            .appendingPathComponent(".mtplx/logs/request-log-\(port).jsonl", isDirectory: false).path
        guard AllowlistPolicy.isAllowedFilePath(logPath, allowedRoots: allowedRoots),
              fileSystem.fileExists(atPath: logPath) else {
            return 0
        }

        let cutoff = now.addingTimeInterval(-86_400)
        let mtime = fileSystem.modificationDate(atPath: logPath)
        if let mtime, mtime < cutoff {
            return 0
        }
        let size = fileSystem.fileSize(atPath: logPath)

        if let mtime, let size {
            let cachedCount: Int? = cacheLock.withLock { state in
                guard let entry = state.mtplxCounts[port],
                      entry.mtime == mtime,
                      entry.size == size,
                      abs(now.timeIntervalSince(entry.countedAt)) < 60.0 else {
                    return nil
                }
                return entry.count
            }
            if let cachedCount {
                return cachedCount
            }
        }

        let maxTailBytes = 512 * 1024
        guard let data = try? fileSystem.readTailData(atPath: logPath, maxBytes: maxTailBytes),
              !data.isEmpty else {
            return 0
        }

        let totalSize = size ?? UInt64(data.count)
        let text: String
        if totalSize > UInt64(maxTailBytes), let firstNewline = data.firstIndex(of: 0x0A) {
            let sliced = data[data.index(after: firstNewline)...]
            text = String(decoding: sliced, as: UTF8.self)
        } else {
            text = String(decoding: data, as: UTF8.self)
        }

        let fractionalFormatter = ISO8601DateFormatter()
        fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let standardFormatter = ISO8601DateFormatter()
        standardFormatter.formatOptions = [.withInternetDateTime]

        var count = 0
        text.enumerateLines { rawLine, _ in
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty,
                  let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                return
            }

            if let ts = Self.extractLogTimestamp(
                from: obj,
                fractionalFormatter: fractionalFormatter,
                standardFormatter: standardFormatter
            ) {
                if ts >= cutoff && ts <= now.addingTimeInterval(60) {
                    count += 1
                }
            }
        }

        let finalCount = count
        if mtime != nil || size != nil {
            cacheLock.withLock { state in
                state.mtplxCounts[port] = CachedMTPLXCount(
                    mtime: mtime,
                    size: size,
                    countedAt: now,
                    count: finalCount
                )
            }
        }
        return count
    }

    private static func extractLogTimestamp(
        from obj: [String: Any],
        fractionalFormatter: ISO8601DateFormatter,
        standardFormatter: ISO8601DateFormatter
    ) -> Date? {
        let numericKeys = ["logged_at_s", "completed_at_s", "ts", "timestamp", "time", "created_at"]
        for key in numericKeys {
            if let rawDouble = obj[key] as? Double, rawDouble.isFinite, rawDouble > 0 {
                return rawDouble < 10_000_000_000
                    ? Date(timeIntervalSince1970: rawDouble)
                    : Date(timeIntervalSince1970: rawDouble / 1000.0)
            }
            if let rawInt = obj[key] as? Int64, rawInt > 0 {
                let rawDouble = Double(rawInt)
                return rawDouble < 10_000_000_000
                    ? Date(timeIntervalSince1970: rawDouble)
                    : Date(timeIntervalSince1970: rawDouble / 1000.0)
            }
            if let rawStr = obj[key] as? String,
               let parsed = fractionalFormatter.date(from: rawStr) ?? standardFormatter.date(from: rawStr) {
                return parsed
            }
        }
        return nil
    }

    private static func parseOllamaPS(data: Data, runtimeID: String) -> [LocalRuntimeModel]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let rawModels = root["models"] as? [[String: Any]] ?? []
        return rawModels.compactMap { item in
            guard let name = (item["name"] as? String) ?? (item["model"] as? String), !name.isEmpty else {
                return nil
            }
            let vramBytes: UInt64?
            if let vram = item["size_vram"] as? Int64, vram >= 0 {
                vramBytes = UInt64(vram)
            } else if let vram = item["size_vram"] as? UInt64 {
                vramBytes = vram
            } else if let size = item["size"] as? Int64, size >= 0 {
                vramBytes = UInt64(size)
            } else {
                vramBytes = nil
            }
            let contextLength = item["context_length"] as? Int
            return LocalRuntimeModel(
                name: name,
                runtime: runtimeID,
                vramBytes: vramBytes,
                contextLength: contextLength,
                isLoaded: true
            )
        }
    }

    private static func parseOllamaTags(data: Data) -> [String]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let rawModels = root["models"] as? [[String: Any]] ?? []
        return rawModels.compactMap { item in
            let name = (item["name"] as? String) ?? (item["model"] as? String)
            return (name?.isEmpty == false) ? name : nil
        }
    }

    private static func parseOpenAIModels(data: Data) -> [String]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["data"] as? [[String: Any]] else {
            return nil
        }
        return entries.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty else { return nil }
            return id
        }
    }

    private static func openAIModelsURL(from baseURL: URL) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        var path = components.path
        while path.hasSuffix("/") && path.count > 1 {
            path.removeLast()
        }
        if path == "/" {
            path = ""
        }
        if path.hasSuffix("/v1") {
            components.path = "\(path)/models"
        } else if path.hasSuffix("/v1/models") {
            components.path = path
        } else {
            components.path = "\(path)/v1/models"
        }
        components.query = nil
        components.fragment = nil
        return components.url
    }

    private static func endpointURL(baseURL: URL, path: String) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        var basePath = components.path
        while basePath.hasSuffix("/") {
            basePath.removeLast()
        }
        let suffix = path.hasPrefix("/") ? path : "/\(path)"
        components.path = "\(basePath)\(suffix)"
        components.query = nil
        components.fragment = nil
        return components.url
    }

    private static func conciseError(_ error: Error) -> String {
        if let httpError = error as? HTTPClientError {
            return httpError.localizedDescription
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorTimedOut:
                return "Timed out"
            case NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost:
                return "Connection refused"
            default:
                break
            }
        }
        return error.localizedDescription
    }
}
