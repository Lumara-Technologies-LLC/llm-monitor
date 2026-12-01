import Foundation
import LLMMonitorCore

public final class MockHTTPTransport: HTTPTransport, @unchecked Sendable {
    public struct RecordedRequest: Sendable, Equatable {
        public let method: String
        public let url: URL
        public let timeout: TimeInterval

        public init(method: String, url: URL, timeout: TimeInterval) {
            self.method = method
            self.url = url
            self.timeout = timeout
        }
    }

    public typealias RouteHandler = @Sendable (URL, TimeInterval) async throws -> HTTPResponseData

    private let lock = NSLock()
    private var getRoutes: [String: RouteHandler] = [:]
    private var headRoutes: [String: RouteHandler] = [:]
    private var defaultGetHandler: RouteHandler?
    private var defaultHeadHandler: RouteHandler?
    private var requests: [RecordedRequest] = []

    public init() {}

    public func setRoute(_ urlString: String, handler: @escaping RouteHandler) {
        lock.lock()
        getRoutes[urlString] = handler
        lock.unlock()
    }

    public func setHeadRoute(_ urlString: String, handler: @escaping RouteHandler) {
        lock.lock()
        headRoutes[urlString] = handler
        lock.unlock()
    }

    public func setJSON(
        _ urlString: String,
        statusCode: Int = 200,
        latencyMs: Double = 4.0,
        json: String
    ) {
        let data = Data(json.utf8)
        setData(urlString, statusCode: statusCode, latencyMs: latencyMs, data: data)
    }

    public func setData(
        _ urlString: String,
        statusCode: Int = 200,
        latencyMs: Double = 4.0,
        data: Data = Data()
    ) {
        setRoute(urlString) { _, _ in
            HTTPResponseData(statusCode: statusCode, data: data, latencyMs: latencyMs)
        }
    }

    public func setStatus(_ urlString: String, statusCode: Int, latencyMs: Double = 2.0) {
        setData(urlString, statusCode: statusCode, latencyMs: latencyMs, data: Data())
    }

    public func setError(_ urlString: String, error: Error) {
        let sendableError = SendableErrorBox(error)
        setRoute(urlString) { _, _ in
            throw sendableError.error
        }
    }

    public func setTimeout(_ urlString: String) {
        let timeoutError = NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorTimedOut,
            userInfo: [NSLocalizedDescriptionKey: "The request timed out."]
        )
        setError(urlString, error: timeoutError)
    }

    public func setHeadStatus(_ urlString: String, statusCode: Int, latencyMs: Double = 2.0) {
        setHeadRoute(urlString) { _, _ in
            HTTPResponseData(statusCode: statusCode, data: Data(), latencyMs: latencyMs)
        }
    }

    public func setHeadTimeout(_ urlString: String) {
        let timeoutError = NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorTimedOut,
            userInfo: [NSLocalizedDescriptionKey: "The request timed out."]
        )
        let box = SendableErrorBox(timeoutError)
        setHeadRoute(urlString) { _, _ in
            throw box.error
        }
    }

    public func setDefaultGetHandler(_ handler: RouteHandler?) {
        lock.lock()
        defaultGetHandler = handler
        lock.unlock()
    }

    public func setDefaultHeadHandler(_ handler: RouteHandler?) {
        lock.lock()
        defaultHeadHandler = handler
        lock.unlock()
    }

    public func recordedRequests() -> [RecordedRequest] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    public func requestCount(matching substring: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return requests.filter { $0.url.absoluteString.contains(substring) }.count
    }

    public func clearRecordedRequests() {
        lock.lock()
        requests.removeAll()
        lock.unlock()
    }

    public func get(url: URL, timeout: TimeInterval) async throws -> HTTPResponseData {
        let (handler, fallback) = lock.withLock { () -> (RouteHandler?, RouteHandler?) in
            requests.append(RecordedRequest(method: "GET", url: url, timeout: timeout))
            let exact = getRoutes[url.absoluteString]
                ?? getRoutes[Self.normalizedURLString(url)]
            return (exact, defaultGetHandler)
        }

        if let handler {
            return try await handler(url, timeout)
        }
        if let fallback {
            return try await fallback(url, timeout)
        }
        throw NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorCannotConnectToHost,
            userInfo: [NSLocalizedDescriptionKey: "Connection refused (mock unconfigured for \(url.absoluteString))"]
        )
    }

    public func head(url: URL, timeout: TimeInterval) async throws -> HTTPResponseData {
        let (handler, getFallback, defaultHead) = lock.withLock { () -> (RouteHandler?, RouteHandler?, RouteHandler?) in
            requests.append(RecordedRequest(method: "HEAD", url: url, timeout: timeout))
            let key = url.absoluteString
            let normKey = Self.normalizedURLString(url)
            return (
                headRoutes[key] ?? headRoutes[normKey],
                getRoutes[key] ?? getRoutes[normKey],
                defaultHeadHandler
            )
        }

        if let handler {
            return try await handler(url, timeout)
        }
        if let defaultHead {
            return try await defaultHead(url, timeout)
        }
        if let getFallback {
            return try await getFallback(url, timeout)
        }
        throw NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorCannotConnectToHost,
            userInfo: [NSLocalizedDescriptionKey: "Connection refused (mock HEAD unconfigured for \(url.absoluteString))"]
        )
    }

    private static func normalizedURLString(_ url: URL) -> String {
        var str = url.absoluteString
        while str.hasSuffix("/") && str.count > 8 {
            str.removeLast()
        }
        return str
    }
}

private struct SendableErrorBox: @unchecked Sendable {
    let error: Error
    init(_ error: Error) {
        self.error = error
    }
}

public final class MockLocalHardwareReader: LocalHardwareReader, @unchecked Sendable {
    private let lock = NSLock()
    private var gpuResult: Result<IOKitGPUReading, Error>
    private var memoryReading: SystemMemoryReading
    private var llmProcesses: [LocalProcessInfo]

    public init(
        gpuResult: Result<IOKitGPUReading, Error> = .success(
            IOKitGPUReading(
                model: "Apple M1 Max",
                coreCount: 24,
                deviceUtilizationPct: 35.0,
                rendererUtilizationPct: 28.0,
                tilerUtilizationPct: 12.0,
                allocMemoryBytes: 8_589_934_592,
                inUseMemoryBytes: 4_294_967_296,
                recoveryCount: 0
            )
        ),
        memoryReading: SystemMemoryReading = SystemMemoryReading(
            totalBytes: 68_719_476_736,
            usedBytes: 34_359_738_368,
            pressure: .nominal,
            thermalState: .nominal
        ),
        llmProcesses: [LocalProcessInfo] = []
    ) {
        self.gpuResult = gpuResult
        self.memoryReading = memoryReading
        self.llmProcesses = llmProcesses
    }

    public func setGPUResult(_ result: Result<IOKitGPUReading, Error>) {
        lock.lock()
        gpuResult = result
        lock.unlock()
    }

    public func setMemoryReading(_ reading: SystemMemoryReading) {
        lock.lock()
        memoryReading = reading
        lock.unlock()
    }

    public func setProcesses(_ processes: [LocalProcessInfo]) {
        lock.lock()
        llmProcesses = processes
        lock.unlock()
    }

    public func readGPU() throws -> IOKitGPUReading {
        let current = lock.withLock { gpuResult }
        return try current.get()
    }

    public func readSystemMemoryAndThermal() -> SystemMemoryReading {
        lock.withLock { memoryReading }
    }

    public func listLLMProcesses() -> [LocalProcessInfo] {
        lock.withLock { llmProcesses }
    }
}

public final class MockSQLiteQuerying: SQLiteQuerying, @unchecked Sendable {
    public struct RecordedQuery: Sendable, Equatable {
        public let databasePath: String
        public let sql: String
    }

    private struct Route {
        let pathSubstring: String
        let sqlSubstring: String
        let outcome: Result<[[String: SQLiteValue]], Error>
    }

    private let lock = NSLock()
    private var routes: [Route] = []
    private var recorded: [RecordedQuery] = []

    public init() {}

    public func setRows(
        pathSubstring: String,
        sqlSubstring: String,
        rows: [[String: SQLiteValue]]
    ) {
        lock.lock()
        routes.append(Route(pathSubstring: pathSubstring, sqlSubstring: sqlSubstring, outcome: .success(rows)))
        lock.unlock()
    }

    public func setError(
        pathSubstring: String,
        sqlSubstring: String,
        error: SQLiteReaderError
    ) {
        lock.lock()
        routes.append(Route(pathSubstring: pathSubstring, sqlSubstring: sqlSubstring, outcome: .failure(error)))
        lock.unlock()
    }

    public func recordedQueries() -> [RecordedQuery] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    public func queryRows(databasePath: String, sql: String) throws -> [[String: SQLiteValue]] {
        let match = lock.withLock { () -> Result<[[String: SQLiteValue]], Error>? in
            recorded.append(RecordedQuery(databasePath: databasePath, sql: sql))
            return routes.last { route in
                databasePath.contains(route.pathSubstring) && sql.contains(route.sqlSubstring)
            }?.outcome
        }

        guard let match else {
            return []
        }
        return try match.get()
    }
}

public final class MockFileSystemReading: FileSystemReading, @unchecked Sendable {
    private struct StoredFile {
        var data: Data
        var mtime: Date
    }

    private let lock = NSLock()
    private var files: [String: StoredFile] = [:]
    private var directories: Set<String> = []
    private var readErrors: [String: Error] = [:]
    private var readCounts: [String: Int] = [:]

    public init() {}

    public func addFile(atPath path: String, data: Data, mtime: Date = Date()) {
        let normalized = Self.normalizePath(path)
        lock.lock()
        files[normalized] = StoredFile(data: data, mtime: mtime)
        registerParentDirectoriesLocked(for: normalized)
        lock.unlock()
    }

    public func addTextFile(atPath path: String, content: String, mtime: Date = Date()) {
        addFile(atPath: path, data: Data(content.utf8), mtime: mtime)
    }

    public func addDirectory(atPath path: String) {
        let normalized = Self.normalizePath(path)
        lock.lock()
        directories.insert(normalized)
        registerParentDirectoriesLocked(for: normalized)
        lock.unlock()
    }

    public func setReadError(atPath path: String, error: Error) {
        let normalized = Self.normalizePath(path)
        lock.lock()
        readErrors[normalized] = error
        lock.unlock()
    }

    public func readCount(atPath path: String) -> Int {
        let normalized = Self.normalizePath(path)
        return lock.withLock { readCounts[normalized, default: 0] }
    }

    public func fileExists(atPath path: String) -> Bool {
        let normalized = Self.normalizePath(path)
        return lock.withLock {
            files[normalized] != nil || directories.contains(normalized)
        }
    }

    public func modificationDate(atPath path: String) -> Date? {
        let normalized = Self.normalizePath(path)
        return lock.withLock { files[normalized]?.mtime }
    }

    public func fileSize(atPath path: String) -> UInt64? {
        let normalized = Self.normalizePath(path)
        return lock.withLock { files[normalized].map { UInt64($0.data.count) } }
    }

    public func listFiles(inDirectory directory: String, matchingExtension ext: String?, maxDepth: Int) -> [String] {
        let basePath = Self.normalizePath(directory)
        guard maxDepth >= 1 else { return [] }

        let normalizedExt: String? = ext.map { raw in
            let lowered = raw.lowercased()
            return lowered.hasPrefix(".") ? String(lowered.dropFirst()) : lowered
        }

        let baseComponents = URL(fileURLWithPath: basePath).standardizedFileURL.pathComponents

        return lock.withLock {
            var matched: [String] = []
            for filePath in files.keys {
                let prefix = basePath == "/" ? "/" : basePath + "/"
                guard filePath.hasPrefix(prefix) else { continue }
                let fileURL = URL(fileURLWithPath: filePath)
                let components = fileURL.standardizedFileURL.pathComponents
                let depth = components.count - baseComponents.count
                guard depth >= 1 && depth <= maxDepth else { continue }
                if let normalizedExt {
                    guard fileURL.pathExtension.lowercased() == normalizedExt else { continue }
                }
                matched.append(filePath)
            }
            return matched.sorted()
        }
    }

    public func readData(atPath path: String, maxBytes: Int?) throws -> Data {
        let normalized = Self.normalizePath(path)
        let (stored, injectedError) = lock.withLock { () -> (StoredFile?, Error?) in
            readCounts[normalized, default: 0] += 1
            return (files[normalized], readErrors[normalized])
        }

        if let injectedError {
            throw injectedError
        }
        guard let stored else {
            throw FileSystemReaderError.fileNotFound(normalized)
        }
        if let maxBytes {
            if maxBytes <= 0 {
                return Data()
            }
            return Data(stored.data.prefix(maxBytes))
        }
        return stored.data
    }

    private func registerParentDirectoriesLocked(for filePath: String) {
        var current = URL(fileURLWithPath: filePath).deletingLastPathComponent()
        while current.path.count > 1 {
            let p = Self.normalizePath(current.path)
            if !directories.insert(p).inserted {
                break
            }
            current = current.deletingLastPathComponent()
        }
        directories.insert("/")
    }

    private static func normalizePath(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }
}

public enum TestTempDirectory {
    public static func make(prefix: String = "LLMMonitorTests") throws -> URL {
        let base = FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}
