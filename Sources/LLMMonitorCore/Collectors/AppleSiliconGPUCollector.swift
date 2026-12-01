import Darwin
import Foundation
import IOKit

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
    public init() {}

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

            var propertiesRef: Unmanaged<CFMutableDictionary>?
            let propStatus = IORegistryEntryCreateCFProperties(service, &propertiesRef, kCFAllocatorDefault, 0)
            guard propStatus == KERN_SUCCESS,
                  let properties = propertiesRef?.takeRetainedValue() as? [String: Any] else {
                continue
            }

            let perf = properties["PerformanceStatistics"] as? [String: Any] ?? [:]
            let model = Self.extractString(properties["model"])
                ?? Self.readCPUBrandString()
                ?? "Apple Silicon GPU"
            let coreCount = Self.extractInt(properties["gpu-core-count"]) ?? 0
            let deviceUtil = Self.extractDouble(perf["Device Utilization %"]) ?? 0
            let rendererUtil = Self.extractDouble(perf["Renderer Utilization %"])
            let tilerUtil = Self.extractDouble(perf["Tiler Utilization %"])
            let allocBytes = Self.extractUInt64(perf["Alloc system memory"]) ?? 0
            let inUseBytes = Self.extractUInt64(perf["In use system memory"]) ?? 0
            let recoveryCount = Self.extractInt(perf["recoveryCount"]) ?? 0

            return IOKitGPUReading(
                model: model,
                coreCount: coreCount,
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

        var pageSize: vm_size_t = 0
        let pageKR = host_page_size(hostPort, &pageSize)
        let resolvedPageSize: UInt64 = (pageKR == KERN_SUCCESS && pageSize > 0) ? UInt64(pageSize) : 16_384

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
        var matches: [LocalProcessInfo] = []
        matches.reserveCapacity(8)

        for index in 0..<countToInspect {
            let pid = pids[index]
            guard pid > 0 else { continue }

            var nameBuffer = [CChar](repeating: 0, count: 256)
            let nameLen = nameBuffer.withUnsafeMutableBytes { rawBuffer -> Int32 in
                guard let baseAddress = rawBuffer.baseAddress else { return 0 }
                return Darwin.proc_name(pid, baseAddress, UInt32(rawBuffer.count))
            }
            let procName = nameLen > 0 ? Self.decodeCString(nameBuffer) : ""

            var pathBuffer = [CChar](repeating: 0, count: 4096)
            let pathLen = pathBuffer.withUnsafeMutableBytes { rawBuffer -> Int32 in
                guard let baseAddress = rawBuffer.baseAddress else { return 0 }
                return Darwin.proc_pidpath(pid, baseAddress, UInt32(rawBuffer.count))
            }
            let procPath = pathLen > 0 ? Self.decodeCString(pathBuffer) : ""

            let command = procPath.isEmpty ? procName : procPath
            guard !command.isEmpty else { continue }

            if Self.matchesKnownLLMProcess(name: procName, path: procPath) {
                let displayName = procName.isEmpty
                    ? URL(fileURLWithPath: procPath).lastPathComponent
                    : procName
                matches.append(LocalProcessInfo(id: pid, name: displayName, command: command))
            }
        }

        return matches.sorted {
            if $0.name.caseInsensitiveCompare($1.name) != .orderedSame {
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            return $0.id < $1.id
        }
    }

    private static func matchesKnownLLMProcess(name: String, path: String) -> Bool {
        let lowerName = name.lowercased()
        let lastComponent = URL(fileURLWithPath: path).lastPathComponent.lowercased()
        let lowerPath = path.lowercased()

        // Exclude this monitor app itself if somehow named similarly.
        if lowerName == "llmmonitor" || lastComponent == "llmmonitor" {
            return false
        }

        let exactOrPrefixTokens = [
            "ollama",
            "mtplx",
            "llama-server",
            "vllm",
            "lm studio",
            "lm-studio",
            "lmstudio"
        ]

        for token in exactOrPrefixTokens {
            if lowerName.contains(token) || lastComponent.contains(token) {
                return true
            }
        }

        if lowerPath.contains("/lm studio.app/") || lowerPath.contains("/ollama.app/") {
            return true
        }

        return false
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

    private static func decodeCString(_ buffer: [CChar]) -> String {
        let bytes = buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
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
