import Foundation

public enum HTTPClientError: Error, Sendable, Equatable, LocalizedError {
    case disallowedURL(String)
    case disallowedRedirect(String)
    case invalidResponse
    case responseTooLarge(Int)
    case transportError(String)

    public var errorDescription: String? {
        switch self {
        case .disallowedURL(let url):
            return "Blocked request to non-allowlisted URL: \(url)"
        case .disallowedRedirect(let url):
            return "Blocked redirect to non-allowlisted URL: \(url)"
        case .invalidResponse:
            return "Invalid non-HTTP response received."
        case .responseTooLarge(let bytes):
            return "Response exceeded maximum allowed size (\(bytes) bytes)."
        case .transportError(let message):
            return "HTTP transport error: \(message)"
        }
    }
}

public final class URLSessionHTTPTransport: NSObject, HTTPTransport, URLSessionTaskDelegate, @unchecked Sendable {
    public static let defaultMaxResponseBytes: Int = 4 * 1024 * 1024

    private let maxResponseBytes: Int
    private let customAllowedHostsProvider: @Sendable () -> Set<String>
    private let session: URLSession
    private let lock = NSLock()
    private var blockedRedirectURLs: [Int: String] = [:]

    public init(
        maxResponseBytes: Int = URLSessionHTTPTransport.defaultMaxResponseBytes,
        customAllowedHostsProvider: @escaping @Sendable () -> Set<String> = { [] }
    ) {
        self.maxResponseBytes = maxResponseBytes
        self.customAllowedHostsProvider = customAllowedHostsProvider

        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 15.0
        configuration.timeoutIntervalForResource = 30.0
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.httpMaximumConnectionsPerHost = 4

        let delegateQueue = OperationQueue()
        delegateQueue.name = "com.lumaratechnologies.LLMMonitor.http"
        delegateQueue.qualityOfService = .utility
        delegateQueue.maxConcurrentOperationCount = 4

        self.session = URLSession(configuration: configuration, delegate: nil, delegateQueue: delegateQueue)
        super.init()
    }

    deinit {
        session.invalidateAndCancel()
    }

    public func get(url: URL, timeout: TimeInterval) async throws -> HTTPResponseData {
        try await performRequest(method: "GET", url: url, timeout: timeout)
    }

    public func head(url: URL, timeout: TimeInterval) async throws -> HTTPResponseData {
        try await performRequest(method: "HEAD", url: url, timeout: timeout)
    }

    private func performRequest(method: String, url: URL, timeout: TimeInterval) async throws -> HTTPResponseData {
        let customHosts = customAllowedHostsProvider()
        guard AllowlistPolicy.isRequestAllowed(url, customAllowedHosts: customHosts) else {
            throw HTTPClientError.disallowedURL(url.absoluteString)
        }

        let boundedTimeout = max(0.2, timeout)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = boundedTimeout
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let clock = ContinuousClock()
        let start = clock.now
        let dataTaskHolder = LockedTaskHolder()

        do {
            let (data, response) = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Data, URLResponse), Error>) in
                    let task = session.dataTask(with: request) { [weak self] data, response, error in
                        if let self, let taskID = dataTaskHolder.taskIdentifier,
                           let blockedURL = self.consumeBlockedRedirectURL(for: taskID) {
                            continuation.resume(throwing: HTTPClientError.disallowedRedirect(blockedURL))
                            return
                        }
                        if let error {
                            continuation.resume(throwing: error)
                            return
                        }
                        guard let response else {
                            continuation.resume(throwing: HTTPClientError.invalidResponse)
                            return
                        }
                        continuation.resume(returning: (data ?? Data(), response))
                    }
                    task.delegate = self
                    dataTaskHolder.setTask(task)
                    task.resume()
                }
            } onCancel: {
                dataTaskHolder.cancel()
            }

            let elapsed = start.duration(to: .now)
            let latencyMs = Double(elapsed.components.seconds) * 1000.0
                + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0

            guard let httpResponse = response as? HTTPURLResponse else {
                throw HTTPClientError.invalidResponse
            }

            if data.count > maxResponseBytes {
                throw HTTPClientError.responseTooLarge(data.count)
            }

            return HTTPResponseData(
                statusCode: httpResponse.statusCode,
                data: data,
                latencyMs: latencyMs
            )
        } catch let error as HTTPClientError {
            throw error
        } catch {
            throw HTTPClientError.transportError(error.localizedDescription)
        }
    }

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        let customHosts = customAllowedHostsProvider()
        guard let targetURL = request.url,
              AllowlistPolicy.isRequestAllowed(targetURL, customAllowedHosts: customHosts) else {
            let blockedTarget = request.url?.absoluteString ?? ""
            recordBlockedRedirectURL(blockedTarget, for: task.taskIdentifier)
            task.cancel()
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    private func recordBlockedRedirectURL(_ urlString: String, for taskIdentifier: Int) {
        lock.lock()
        blockedRedirectURLs[taskIdentifier] = urlString
        lock.unlock()
    }

    private func consumeBlockedRedirectURL(for taskIdentifier: Int) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return blockedRedirectURLs.removeValue(forKey: taskIdentifier)
    }
}

private final class LockedTaskHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var cancelled = false

    var taskIdentifier: Int? {
        lock.lock()
        defer { lock.unlock() }
        return task?.taskIdentifier
    }

    func setTask(_ newTask: URLSessionTask) {
        lock.lock()
        let shouldCancel = cancelled
        self.task = newTask
        lock.unlock()
        if shouldCancel {
            newTask.cancel()
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let currentTask = task
        lock.unlock()
        currentTask?.cancel()
    }
}
