import Foundation

public struct EndpointProbeResult: Sendable, Equatable {
    public let reachable: Bool
    public let statusCode: Int?
    public let latencyMs: Double?
    public let summary: String
    public let probedURL: String

    public init(
        reachable: Bool,
        statusCode: Int?,
        latencyMs: Double?,
        summary: String,
        probedURL: String
    ) {
        self.reachable = reachable
        self.statusCode = statusCode
        self.latencyMs = latencyMs
        self.summary = summary
        self.probedURL = probedURL
    }
}

public struct EndpointProbeService: Sendable {
    private let transportFactory: @Sendable (Set<String>) -> any HTTPTransport

    public init(
        transportFactory: @escaping @Sendable (Set<String>) -> any HTTPTransport = { allowedHosts in
            URLSessionHTTPTransport(customAllowedHostsProvider: { allowedHosts })
        }
    ) {
        self.transportFactory = transportFactory
    }

    public func probe(
        rawURL: String,
        kind: CustomRemoteEndpoint.Kind,
        timeout: TimeInterval = 3.5
    ) async -> EndpointProbeResult {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let parsed = URL(string: trimmed) else {
            return EndpointProbeResult(
                reachable: false,
                statusCode: nil,
                latencyMs: nil,
                summary: "Enter a valid http:// or https:// URL.",
                probedURL: trimmed
            )
        }

        let validatedURL: URL
        switch AllowlistPolicy.validateCustomEndpointURL(parsed) {
        case .success(let valid):
            validatedURL = valid
        case .failure(let error):
            return EndpointProbeResult(
                reachable: false,
                statusCode: nil,
                latencyMs: nil,
                summary: error.localizedDescription,
                probedURL: trimmed
            )
        }

        guard let host = AllowlistPolicy.normalizedHost(from: validatedURL) else {
            return EndpointProbeResult(
                reachable: false,
                statusCode: nil,
                latencyMs: nil,
                summary: "URL must include a valid host.",
                probedURL: validatedURL.absoluteString
            )
        }

        let transport = transportFactory([host])
        let probeURLs = candidateProbeURLs(for: validatedURL, kind: kind)
        var lastFailure: EndpointProbeResult?

        for candidate in probeURLs {
            do {
                let response = try await transport.get(url: candidate, timeout: max(1.0, min(timeout, 15.0)))
                let msText = String(format: "%.0f ms", response.latencyMs)

                if (200...299).contains(response.statusCode) {
                    let detail = summarizePayload(response.data, kind: kind)
                    let summary = detail.isEmpty
                        ? "Connected (HTTP \(response.statusCode) · \(msText))"
                        : "Connected · \(detail) · \(msText)"
                    return EndpointProbeResult(
                        reachable: true,
                        statusCode: response.statusCode,
                        latencyMs: response.latencyMs,
                        summary: summary,
                        probedURL: candidate.absoluteString
                    )
                }

                if response.statusCode == 401 || response.statusCode == 403 {
                    return EndpointProbeResult(
                        reachable: true,
                        statusCode: response.statusCode,
                        latencyMs: response.latencyMs,
                        summary: "Reachable (HTTP \(response.statusCode) auth required · \(msText))",
                        probedURL: candidate.absoluteString
                    )
                }

                lastFailure = EndpointProbeResult(
                    reachable: false,
                    statusCode: response.statusCode,
                    latencyMs: response.latencyMs,
                    summary: "HTTP \(response.statusCode) from \(candidate.path.isEmpty ? "/" : candidate.path) (\(msText))",
                    probedURL: candidate.absoluteString
                )
            } catch {
                lastFailure = EndpointProbeResult(
                    reachable: false,
                    statusCode: nil,
                    latencyMs: nil,
                    summary: friendlyErrorMessage(error),
                    probedURL: candidate.absoluteString
                )
            }
        }

        return lastFailure ?? EndpointProbeResult(
            reachable: false,
            statusCode: nil,
            latencyMs: nil,
            summary: "Unable to reach endpoint.",
            probedURL: validatedURL.absoluteString
        )
    }

    public func candidateProbeURLs(for baseURL: URL, kind: CustomRemoteEndpoint.Kind) -> [URL] {
        switch kind {
        case .fleetDashboard:
            return [
                resolved(baseURL, path: "/api/nodes"),
                resolved(baseURL, path: "/api/overview")
            ]
        case .prometheusGPU:
            if baseURL.path.lowercased().contains("metrics") {
                return [baseURL]
            }
            return [resolved(baseURL, path: "/metrics"), baseURL]
        case .vllm:
            return [
                resolved(baseURL, path: "/v1/models"),
                resolved(baseURL, path: "/health")
            ]
        case .ollama:
            return [
                resolved(baseURL, path: "/api/tags"),
                resolved(baseURL, path: "/api/ps")
            ]
        case .gateway:
            return [
                resolved(baseURL, path: "/v1/models"),
                resolved(baseURL, path: "/health")
            ]
        case .openAICompatible:
            return [
                resolved(baseURL, path: "/v1/models"),
                resolved(baseURL, path: "/v1/model"),
                resolved(baseURL, path: "/health")
            ]
        case .hermesDashboard:
            if !baseURL.path.isEmpty && baseURL.path != "/" {
                return [baseURL]
            }
            return [
                resolved(baseURL, path: "/api/health"),
                resolved(baseURL, path: "/health"),
                baseURL
            ]
        case .healthJSON:
            if !baseURL.path.isEmpty && baseURL.path != "/" {
                return [baseURL]
            }
            return [resolved(baseURL, path: "/health"), baseURL]
        }
    }

    private func resolved(_ baseURL: URL, path: String) -> URL {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return baseURL
        }
        let existing = components.path
        if existing.isEmpty || existing == "/" {
            components.path = path
        } else if !existing.hasSuffix(path) {
            components.path = existing.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            components.path = "/" + components.path + path
        }
        return components.url ?? baseURL
    }

    private func summarizePayload(_ data: Data, kind: CustomRemoteEndpoint.Kind) -> String {
        switch kind {
        case .prometheusGPU:
            if let text = String(data: data, encoding: .utf8) {
                let samples = PrometheusMetricsParser.parse(text)
                let gpuIDs = Set(samples.compactMap { sample -> String? in
                    let lower = sample.name.lowercased()
                    guard lower.hasPrefix("dcgm_") || lower.hasPrefix("nvidia_smi_") || lower.hasPrefix("nvidia_gpu_") else {
                        return nil
                    }
                    return sample.labels["gpu"] ?? sample.labels["minor_number"] ?? sample.labels["uuid"] ?? sample.labels["index"]
                })
                if !gpuIDs.isEmpty {
                    return "\(gpuIDs.count) GPU\(gpuIDs.count == 1 ? "" : "s") detected"
                }
                if !samples.isEmpty || text.contains("# HELP") || text.contains("# TYPE") {
                    return "Prometheus metrics OK"
                }
            }
            return ""
        case .fleetDashboard:
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let nodes = obj["nodes"] as? [[String: Any]] {
                    let gpuCount = nodes.reduce(0) { acc, node in
                        acc + ((node["gpus"] as? [Any])?.count ?? 0)
                    }
                    if gpuCount > 0 {
                        return "\(nodes.count) node\(nodes.count == 1 ? "" : "s"), \(gpuCount) GPUs"
                    }
                    return "\(nodes.count) node\(nodes.count == 1 ? "" : "s")"
                }
                if let status = obj["status"] as? String {
                    return "status: \(status)"
                }
            }
            return "JSON OK"
        case .ollama:
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let models = obj["models"] as? [Any] {
                return "\(models.count) model\(models.count == 1 ? "" : "s")"
            }
            return ""
        case .vllm, .gateway, .openAICompatible:
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let list = obj["data"] as? [Any] {
                    return "\(list.count) model\(list.count == 1 ? "" : "s")"
                }
                if let id = obj["id"] as? String, !id.isEmpty {
                    return "model: \(id)"
                }
            }
            return ""
        case .hermesDashboard, .healthJSON:
            return "Healthy"
        }
    }

    private func friendlyErrorMessage(_ error: Error) -> String {
        let message = error.localizedDescription
        if message.localizedCaseInsensitiveContains("timed out") {
            return "Connection timed out"
        }
        if message.localizedCaseInsensitiveContains("Could not connect") {
            return "Connection refused or host unreachable"
        }
        return message
    }
}
