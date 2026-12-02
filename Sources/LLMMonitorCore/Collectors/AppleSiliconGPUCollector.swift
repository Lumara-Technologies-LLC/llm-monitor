import Darwin
import Foundation
import IOKit
import os

public enum LocalHardwareReaderError: Error, Sendable, Equatable, LocalizedError {
    case gpuServiceUnavailable
    case gpuPropertiesUnavailable

    public var errorDescription: String? {
        switch self {
        case .gpuServiceUnavailable:
            return "Apple Silicon IOAccelerator service unavailable."
        case .gpuPropertiesUnavailable:
            return "Unable to read IOAccelerator GPU properties."
        }
    }
}

public struct SystemLocalHardwareReader: LocalHardwareReader {
    private static let cachedPageSize: UInt64 = {
        let hostPort = mach_host_self()
        defer {
            mach_port_deallocate(mach_task_self_, hostPort)
        }
        var pageSize: vm_size_t = 0
        let pageKR = host_page_size(hostPort, &pageSize)
        return (pageKR == KERN_SUCCESS && pageSize > 0) ? UInt64(pageSize) : 16_384
    }()

    private static let cachedCPUBrandString: String? = readCPUBrandString()

    private static let excludedNames: Set<String> = [
        "llmmonitor",
        "cursoruiviewservice",
        "mtlcompilerservice",
        "audiocomponentregistrar",
        "textcomposerd"
    ]

    private static let excludedPathTokens: [String] = [
        "/llmmonitor",
        "/cursoruiviewservice",
        "/mtlcompilerservice",
        "/audiocomponentregistrar",
        "/textcomposerd"
    ]

    private static let runtimeTokens: [String] = [
        "ollama",
        "mtplx",
        "llama-server",
        "vllm",
        "lm studio",
        "lm-studio",
        "lmstudio",
        "mlx_lm",
        "mlx-lm"
    ]

    private static let helperTokens: [String] = [
        "helper",
        "renderer",
        "gpu",
        "plugin",
        "crashpad"
    ]

    public init() {}

    private struct StaticGPUInfo: Sendable {
        let model: String
        let coreCount: Int
    }

    private static let cachedStaticGPUInfo = OSAllocatedUnfairLock<StaticGPUInfo?>(initialState: nil)

    public func readGPU() throws -> IOKitGPUReading {
        guard let matching = IOServiceMatching("IOAccelerator") else {
            throw LocalHardwareReaderError.gpuServiceUnavailable
        }

        var iterator: io_iterator_t = 0
        let status = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard status == KERN_SUCCESS, iterator != 0 else {
            throw LocalHardwareReaderError.gpuServiceUnavailable
        }
        defer { IOObjectRelease(iterator) }

        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 {
                break
            }
            defer { IOObjectRelease(service) }

            guard let perfRef = IORegistryEntryCreateCFProperty(
                service,
                "PerformanceStatistics" as CFString,
                kCFAllocatorDefault,
                0
            ) else {
                continue
            }
            guard let perf = perfRef.takeRetainedValue() as? [String: Any] else {
                continue
            }

            let staticInfo: StaticGPUInfo
            if let existing = Self.cachedStaticGPUInfo.withLock({ $0 }) {
                staticInfo = existing
            } else {
                let modelProp = IORegistryEntryCreateCFProperty(
                    service,
                    "model" as CFString,
                    kCFAllocatorDefault,
                    0
                )?.takeRetainedValue()
                let coreProp = IORegistryEntryCreateCFProperty(
                    service,
                    "gpu-core-count" as CFString,
                    kCFAllocatorDefault,
                    0
                )?.takeRetainedValue()

                let resolved = StaticGPUInfo(
                    model: Self.extractString(modelProp)
                        ?? Self.cachedCPUBrandString
                        ?? "Apple Silicon GPU",
                    coreCount: Self.extractInt(coreProp) ?? 0
                )
                Self.cachedStaticGPUInfo.withLock { $0 = resolved }
                staticInfo = resolved
            }

            let deviceUtil = Self.extractDouble(perf["Device Utilization %"]) ?? 0
            let rendererUtil = Self.extractDouble(perf["Renderer Utilization %"])
            let tilerUtil = Self.extractDouble(perf["Tiler Utilization %"])
            let allocBytes = Self.extractUInt64(perf["Alloc system memory"]) ?? 0
            let inUseBytes = Self.extractUInt64(perf["In use system memory"]) ?? 0
            let recoveryCount = Self.extractInt(perf["recoveryCount"]) ?? 0

            return IOKitGPUReading(
                model: staticInfo.model,
                coreCount: staticInfo.coreCount,
                deviceUtilizationPct: min(max(deviceUtil, 0), 100),
                rendererUtilizationPct: rendererUtil.map { min(max($0, 0), 100) },
                tilerUtilizationPct: tilerUtil.map { min(max($0, 0), 100) },
                allocMemoryBytes: allocBytes,
                inUseMemoryBytes: inUseBytes,
                recoveryCount: recoveryCount
            )
        }

        throw LocalHardwareReaderError.gpuPropertiesUnavailable
    }

    public func readSystemMemoryAndThermal() -> SystemMemoryReading {
        let totalBytes = ProcessInfo.processInfo.physicalMemory
        let thermalState = Self.mapThermalState(ProcessInfo.processInfo.thermalState)

        let hostPort = mach_host_self()
        defer {
            mach_port_deallocate(mach_task_self_, hostPort)
        }

        let resolvedPageSize = Self.cachedPageSize

        var vmStats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let statKR: kern_return_t = withUnsafeMutablePointer(to: &vmStats) { statsPtr in
            statsPtr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(hostPort, HOST_VM_INFO64, intPtr, &count)
            }
        }

        guard statKR == KERN_SUCCESS else {
            return SystemMemoryReading(
                totalBytes: totalBytes,
                usedBytes: 0,
                pressure: .unknown,
                thermalState: thermalState
            )
        }

        let active = UInt64(vmStats.active_count)
        let wired = UInt64(vmStats.wire_count)
        let compressed = UInt64(vmStats.compressor_page_count)
        let rawUsedBytes = (active &+ wired &+ compressed) &* resolvedPageSize
        let usedBytes = totalBytes > 0 ? min(rawUsedBytes, totalBytes) : rawUsedBytes

        let pressure = Self.readMemoryPressureLevel(usedBytes: usedBytes, totalBytes: totalBytes)

        return SystemMemoryReading(
            totalBytes: totalBytes,
            usedBytes: usedBytes,
            pressure: pressure,
            thermalState: thermalState
        )
    }

    struct RawProcessEntry: Sendable, Equatable {
        let pid: Int32
        let name: String
        let path: String
    }

    private struct CachedProcessEntry: Sendable {
        let name: String
        let path: String
        let isRelevant: Bool
    }

    private static let pidCache = OSAllocatedUnfairLock<[pid_t: CachedProcessEntry]>(initialState: [:])

    public func listLLMProcesses() -> [LocalProcessInfo] {
        let estimatedCount = Darwin.proc_listallpids(nil, 0)
        guard estimatedCount > 0 else {
            return []
        }

        let capacity = max(Int(estimatedCount) + 64, 512)
        var pids = [pid_t](repeating: 0, count: capacity)
        let bufferBytes = Int32(capacity * MemoryLayout<pid_t>.stride)
        let actualCount = pids.withUnsafeMutableBytes { rawBuffer -> Int32 in
            guard let baseAddress = rawBuffer.baseAddress else { return 0 }
            return Darwin.proc_listallpids(baseAddress, bufferBytes)
        }

        guard actualCount > 0 else {
            return []
        }

        let countToInspect = min(Int(actualCount), pids.count)
        let previousCache = Self.pidCache.withLock { $0 }
        var nextCache: [pid_t: CachedProcessEntry] = Dictionary(minimumCapacity: countToInspect)
        var rawEntries: [RawProcessEntry] = []
        rawEntries.reserveCapacity(64)

        var nameBuffer = [CChar](repeating: 0, count: 256)
        var pathBuffer = [CChar](repeating: 0, count: 4096)

        for index in 0..<countToInspect {
            let pid = pids[index]
            guard pid > 0 else { continue }

            let nameLen = nameBuffer.withUnsafeMutableBytes { rawBuffer -> Int32 in
                guard let baseAddress = rawBuffer.baseAddress else { return 0 }
                return Darwin.proc_name(pid, baseAddress, UInt32(rawBuffer.count))
            }
            let procName = nameLen > 0 ? Self.decodeCString(nameBuffer, length: Int(nameLen)) : ""

            if let cached = previousCache[pid], cached.name == procName {
                nextCache[pid] = cached
                if cached.isRelevant {
                    rawEntries.append(RawProcessEntry(pid: pid, name: procName, path: cached.path))
                }
                continue
            }

            let pathLen = pathBuffer.withUnsafeMutableBytes { rawBuffer -> Int32 in
                guard let baseAddress = rawBuffer.baseAddress else { return 0 }
                return Darwin.proc_pidpath(pid, baseAddress, UInt32(rawBuffer.count))
            }
            let procPath = pathLen > 0 ? Self.decodeCString(pathBuffer, length: Int(pathLen)) : ""

            let relevant = Self.isRelevantProcess(name: procName, path: procPath)
            nextCache[pid] = CachedProcessEntry(name: procName, path: procPath, isRelevant: relevant)
            if relevant {
                rawEntries.append(RawProcessEntry(pid: pid, name: procName, path: procPath))
            }
        }

        let finalizedCache = nextCache
        Self.pidCache.withLock { $0 = finalizedCache }
        return Self.classifyAndGroupProcesses(rawEntries)
    }

    private static func isRelevantProcess(name: String, path: String) -> Bool {
        guard !name.isEmpty || !path.isEmpty else { return false }
        let lowerName = name.lowercased()
        let lowerPath = path.lowercased()
        let lastComponent = fastLastPathComponent(path).lowercased()
        if isExcludedProcess(lowerName: lowerName, lastComponent: lastComponent, lowerPath: lowerPath) {
            return false
        }
        return matchesKnownRuntimeProcess(lowerName: lowerName, lastComponent: lastComponent, lowerPath: lowerPath)
            || normalizedAgentName(lowerName: lowerName, lastComponent: lastComponent, lowerPath: lowerPath) != nil
    }

    @inline(__always)
    private static func utf8Contains(_ haystack: String, _ needle: String) -> Bool {
        let h = haystack.utf8
        let n = needle.utf8
        let nCount = n.count
        guard nCount > 0 else { return true }
        let hCount = h.count
        guard hCount >= nCount else { return false }

        let first = n[n.startIndex]
        let nSecond = n.index(after: n.startIndex)
        let nEnd = n.endIndex
        let limit = hCount - nCount

        var hStart = h.startIndex
        var offset = 0
        while offset <= limit {
            if h[hStart] == first {
                var hi = h.index(after: hStart)
                var ni = nSecond
                var match = true
                while ni < nEnd {
                    if h[hi] != n[ni] {
                        match = false
                        break
                    }
                    hi = h.index(after: hi)
                    ni = n.index(after: ni)
                }
                if match { return true }
            }
            hStart = h.index(after: hStart)
            offset += 1
        }
        return false
    }

    private static func fastLastPathComponent(_ path: String) -> String {
        guard !path.isEmpty else { return "" }
        let trimmed = path.hasSuffix("/") ? path.dropLast() : path[...]
        guard let slashIdx = trimmed.lastIndex(of: "/") else {
            return String(trimmed)
        }
        return String(trimmed[trimmed.index(after: slashIdx)...])
    }

    static func classifyAndGroupProcesses(_ entries: [RawProcessEntry]) -> [LocalProcessInfo] {
        var runtimes: [LocalProcessInfo] = []
        var groupedAgents: [String: [RawProcessEntry]] = [:]

        for entry in entries {
            let command = entry.path.isEmpty ? entry.name : entry.path
            guard !command.isEmpty else { continue }

            let lowerName = entry.name.lowercased()
            let lowerPath = entry.path.lowercased()
            let rawLastComponent = fastLastPathComponent(entry.path)
            let lastComponent = rawLastComponent.lowercased()

            if isExcludedProcess(lowerName: lowerName, lastComponent: lastComponent, lowerPath: lowerPath) {
                continue
            }

            if matchesKnownRuntimeProcess(lowerName: lowerName, lastComponent: lastComponent, lowerPath: lowerPath) {
                let displayName = entry.name.isEmpty ? rawLastComponent : entry.name
                runtimes.append(
                    LocalProcessInfo(
                        id: entry.pid,
                        name: displayName,
                        command: command,
                        category: "runtime",
                        instanceCount: 1
                    )
                )
            } else if let agentName = normalizedAgentName(lowerName: lowerName, lastComponent: lastComponent, lowerPath: lowerPath) {
                groupedAgents[agentName, default: []].append(entry)
            }
        }

        var results = runtimes
        for (agentName, group) in groupedAgents {
            guard let representative = preferredRepresentative(in: group) else { continue }
            let repCommand = representative.path.isEmpty ? representative.name : representative.path
            results.append(
                LocalProcessInfo(
                    id: representative.pid,
                    name: agentName,
                    command: repCommand,
                    category: "agent",
                    instanceCount: group.count
                )
            )
        }

        return results.sorted {
            if $0.category != $1.category {
                return $0.category == "runtime"
            }
            if $0.name.caseInsensitiveCompare($1.name) != .orderedSame {
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            return $0.id < $1.id
        }
    }

    private static func isExcludedProcess(lowerName: String, lastComponent: String, lowerPath: String) -> Bool {
        if excludedNames.contains(lowerName) || excludedNames.contains(lastComponent) {
            return true
        }
        if utf8Contains(lowerPath, "/llmmonitor.app/") {
            return true
        }
        if lowerPath.hasPrefix("/system/library/") {
            return true
        }
        for token in excludedPathTokens where utf8Contains(lowerPath, token) {
            return true
        }
        return false
    }

    private static func matchesKnownRuntimeProcess(lowerName: String, lastComponent: String, lowerPath: String) -> Bool {
        for token in runtimeTokens {
            if utf8Contains(lowerName, token) || utf8Contains(lastComponent, token) {
                return true
            }
        }

        if lowerName == "tabby"
            || lowerName.hasPrefix("tabby")
            || lastComponent == "tabby"
            || lastComponent.hasPrefix("tabby")
            || utf8Contains(lowerPath, "tabbyapi") {
            return true
        }

        if utf8Contains(lowerPath, "/lm studio.app/")
            || utf8Contains(lowerPath, "/ollama.app/")
            || utf8Contains(lowerPath, "mlx_lm") {
            return true
        }

        return false
    }

    private static func normalizedAgentName(lowerName: String, lastComponent: String, lowerPath: String) -> String? {

        if utf8Contains(lowerPath, "/cursor.app/")
            || lowerName == "cursor"
            || lowerName.hasPrefix("cursor ")
            || lowerName.hasPrefix("cursor-")
            || lastComponent == "cursor"
            || lastComponent.hasPrefix("cursor ")
            || lastComponent.hasPrefix("cursor-") {
            return "Cursor"
        }

        if utf8Contains(lowerPath, "/codex.app/")
            || utf8Contains(lowerPath, "/chatgpt.app/")
            || utf8Contains(lowerName, "codex")
            || utf8Contains(lastComponent, "codex")
            || utf8Contains(lowerName, "chatgpt")
            || utf8Contains(lastComponent, "chatgpt") {
            return "Codex / ChatGPT"
        }

        if utf8Contains(lowerPath, "/claude.app/")
            || lowerName == "claude"
            || lowerName.hasPrefix("claude ")
            || lowerName.hasPrefix("claude-")
            || lastComponent == "claude"
            || lastComponent.hasPrefix("claude ")
            || lastComponent.hasPrefix("claude-") {
            return "Claude"
        }

        if utf8Contains(lowerPath, "/hermes.app/")
            || utf8Contains(lowerPath, "/hermes-agent/")
            || lowerName == "hermes"
            || lowerName.hasPrefix("hermes ")
            || lowerName.hasPrefix("hermes-")
            || lowerName.hasPrefix("hermes_")
            || lastComponent == "hermes"
            || lastComponent.hasPrefix("hermes ")
            || lastComponent.hasPrefix("hermes-")
            || lastComponent.hasPrefix("hermes_") {
            return "Hermes"
        }

        if lowerName == "omp"
            || lastComponent == "omp"
            || lowerName.hasPrefix("omp-")
            || lastComponent.hasPrefix("omp-")
            || lowerName.hasPrefix("omp ")
            || lastComponent.hasPrefix("omp ") {
            return "OMP"
        }

        if utf8Contains(lowerPath, "/opencode.app/")
            || utf8Contains(lowerName, "opencode")
            || utf8Contains(lastComponent, "opencode") {
            return "OpenCode"
        }

        if utf8Contains(lowerPath, "/antigravity.app/")
            || utf8Contains(lowerName, "antigravity")
            || utf8Contains(lastComponent, "antigravity") {
            return "Antigravity"
        }

        return nil
    }

    private static func preferredRepresentative(in group: [RawProcessEntry]) -> RawProcessEntry? {
        func isHelper(_ entry: RawProcessEntry) -> Bool {
            let lowerName = entry.name.lowercased()
            let lastComponent = fastLastPathComponent(entry.path).lowercased()
            return helperTokens.contains { utf8Contains(lowerName, $0) || utf8Contains(lastComponent, $0) }
        }

        return group.min { lhs, rhs in
            let lhsHelper = isHelper(lhs)
            let rhsHelper = isHelper(rhs)
            if lhsHelper != rhsHelper {
                return !lhsHelper
            }
            return lhs.pid < rhs.pid
        }
    }

    private static func readMemoryPressureLevel(usedBytes: UInt64, totalBytes: UInt64) -> MemoryPressureLevel {
        var pressureRaw: Int32 = 0
        var size = MemoryLayout<Int32>.stride
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressureRaw, &size, nil, 0) == 0 {
            switch pressureRaw {
            case 1:
                return .nominal
            case 2:
                return .warning
            case 4:
                return .critical
            default:
                break
            }
        }

        guard totalBytes > 0 else {
            return .unknown
        }
        let ratio = Double(usedBytes) / Double(totalBytes)
        if ratio >= 0.90 {
            return .critical
        } else if ratio >= 0.75 {
            return .warning
        } else {
            return .nominal
        }
    }

    private static func readCPUBrandString() -> String? {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else {
            return nil
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 else {
            return nil
        }
        let brand = decodeCString(buffer).trimmingCharacters(in: .whitespacesAndNewlines)
        return brand.isEmpty ? nil : brand
    }

    private static func decodeCString(_ buffer: [CChar], length: Int? = nil) -> String {
        let maxCount = length.map { min(max($0, 0), buffer.count) } ?? buffer.count
        guard maxCount > 0 else { return "" }
        return buffer.withUnsafeBytes { rawBuffer -> String in
            let bytes = rawBuffer.prefix(maxCount)
            if let nulIndex = bytes.firstIndex(of: 0) {
                return String(decoding: bytes[..<nulIndex], as: UTF8.self)
            }
            return String(decoding: bytes, as: UTF8.self)
        }
    }

    private static func mapThermalState(_ state: ProcessInfo.ThermalState) -> ThermalLevel {
        switch state {
        case .nominal:
            return .nominal
        case .fair:
            return .fair
        case .serious:
            return .serious
        case .critical:
            return .critical
        @unknown default:
            return .unknown
        }
    }

    private static func extractString(_ raw: Any?) -> String? {
        if let str = raw as? String {
            let trimmed = str.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
            return trimmed.isEmpty ? nil : trimmed
        }
        if let data = raw as? Data {
            let trimmedBytes = data.prefix(while: { $0 != 0 })
            let str = String(decoding: trimmedBytes, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return str.isEmpty ? nil : str
        }
        return nil
    }

    private static func extractInt(_ raw: Any?) -> Int? {
        if let value = raw as? Int {
            return value
        }
        if let value = raw as? NSNumber {
            return value.intValue
        }
        if let value = raw as? Double, value.isFinite {
            return Int(value)
        }
        return nil
    }

    private static func extractDouble(_ raw: Any?) -> Double? {
        if let value = raw as? Double, value.isFinite {
            return value
        }
        if let value = raw as? Int {
            return Double(value)
        }
        if let value = raw as? NSNumber {
            let dbl = value.doubleValue
            return dbl.isFinite ? dbl : nil
        }
        return nil
    }

    private static func extractUInt64(_ raw: Any?) -> UInt64? {
        if let value = raw as? UInt64 {
            return value
        }
        if let value = raw as? Int64 {
            return value >= 0 ? UInt64(value) : nil
        }
        if let value = raw as? Int {
            return value >= 0 ? UInt64(value) : nil
        }
        if let value = raw as? NSNumber {
            let int64 = value.int64Value
            return int64 >= 0 ? UInt64(int64) : nil
        }
        return nil
    }
}

public struct AppleSiliconGPUCollector: TelemetryCollector {
    public typealias Output = LocalGPUStatus

    private let hardwareReader: any LocalHardwareReader

    public init(hardwareReader: any LocalHardwareReader = SystemLocalHardwareReader()) {
        self.hardwareReader = hardwareReader
    }

    public func collect(config: AppConfig, now: Date) async -> (LocalGPUStatus, [SourceStatus]) {
        guard config.enableLocalGPU else {
            let status = SourceStatus(
                id: "local-gpu",
                name: "Apple Silicon GPU",
                scope: .local,
                health: .unconfigured,
                message: "Disabled in settings"
            )
            return (.empty, [status])
        }

        let clock = ContinuousClock()
        let start = clock.now
        let memoryReading = hardwareReader.readSystemMemoryAndThermal()

        do {
            let gpuReading = try hardwareReader.readGPU()
            let elapsed = start.duration(to: .now)
            let latencyMs = Double(elapsed.components.seconds) * 1000.0
                + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0

            let gpuStatus = LocalGPUStatus(
                name: gpuReading.model,
                coreCount: gpuReading.coreCount,
                deviceUtilizationPct: gpuReading.deviceUtilizationPct,
                rendererUtilizationPct: gpuReading.rendererUtilizationPct,
                tilerUtilizationPct: gpuReading.tilerUtilizationPct,
                gpuAllocBytes: gpuReading.allocMemoryBytes,
                gpuInUseBytes: gpuReading.inUseMemoryBytes,
                unifiedMemoryTotalBytes: memoryReading.totalBytes,
                unifiedMemoryUsedBytes: memoryReading.usedBytes,
                memoryPressure: memoryReading.pressure,
                thermalState: memoryReading.thermalState,
                recoveryCount: gpuReading.recoveryCount,
                available: true
            )

            let coreSummary = gpuReading.coreCount > 0 ? " (\(gpuReading.coreCount) cores)" : ""
            let sourceStatus = SourceStatus(
                id: "local-gpu",
                name: "Apple Silicon GPU",
                scope: .local,
                health: .online,
                latencyMs: latencyMs,
                lastSuccessAt: now,
                message: "\(gpuReading.model)\(coreSummary)"
            )
            return (gpuStatus, [sourceStatus])
        } catch {
            let fallbackGPU = LocalGPUStatus(
                name: "Apple Silicon GPU",
                coreCount: 0,
                deviceUtilizationPct: 0,
                rendererUtilizationPct: nil,
                tilerUtilizationPct: nil,
                gpuAllocBytes: 0,
                gpuInUseBytes: 0,
                unifiedMemoryTotalBytes: memoryReading.totalBytes,
                unifiedMemoryUsedBytes: memoryReading.usedBytes,
                memoryPressure: memoryReading.pressure,
                thermalState: memoryReading.thermalState,
                recoveryCount: 0,
                available: false
            )

            let health: SourceHealth = memoryReading.totalBytes > 0 ? .degraded : .offline
            let sourceStatus = SourceStatus(
                id: "local-gpu",
                name: "Apple Silicon GPU",
                scope: .local,
                health: health,
                message: error.localizedDescription
            )
            return (fallbackGPU, [sourceStatus])
        }
    }
}
