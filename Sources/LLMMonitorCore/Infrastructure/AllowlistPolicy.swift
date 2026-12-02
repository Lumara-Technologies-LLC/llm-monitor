import Darwin
import Foundation

public enum EndpointValidationError: Error, Sendable, Equatable, LocalizedError {
    case invalidScheme
    case missingHost
    case embeddedCredentialsNotAllowed
    case blockedMetadataAddress
    case invalidPort

    public var errorDescription: String? {
        switch self {
        case .invalidScheme:
            return "Only http and https URLs are allowed."
        case .missingHost:
            return "Endpoint URL must include a host."
        case .embeddedCredentialsNotAllowed:
            return "Embedded credentials in URLs are not allowed."
        case .blockedMetadataAddress:
            return "Cloud metadata and link-local addresses are blocked."
        case .invalidPort:
            return "Endpoint URL port must be between 1 and 65535."
        }
    }
}

public enum AllowlistPolicy: Sendable {
    public static let loopbackHosts: Set<String> = [
        "127.0.0.1",
        "localhost",
        "::1"
    ]

    public static let cloudAPIHosts: Set<String> = [
        "api.anthropic.com",
        "api.openai.com",
        "api.deepseek.com",
        "api.x.ai",
        "generativelanguage.googleapis.com",
        "opencode.ai"
    ]

    private static let exactAutoDiscoveryHosts: Set<String> =
        loopbackHosts.union(cloudAPIHosts)

    private static let defaultTelemetryRootTemplates: [String] = [
        "~/.omp/agent",
        "~/.claude/projects",
        "~/.codex/sessions",
        "~/.hermes/state.db",
        "~/.local/share/opencode/opencode.db",
        "~/.local/state/ds-worker",
        "~/.mtplx/logs",
        "~/.mtplx/models",
        "~/.config/fleet-models/models.json",
        "~/.config/opencode/opencode.json"
    ]

    private static let canonicalDefaultTelemetryRoots: [String] = defaultTelemetryRootTemplates.map {
        canonicalFilePath($0)
    }

    public static func normalizedHost(from url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let rawHost = components.host else {
            return nil
        }
        return normalizeHostString(rawHost)
    }

    public static func normalizeHostString(_ rawHost: String) -> String? {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") && host.count >= 2 {
            host = String(host.dropFirst().dropLast())
        }
        if host.hasSuffix(".") && host.count > 1 {
            host = String(host.dropLast())
        }
        return host.isEmpty ? nil : host
    }

    public static func isAllowedAutoDiscoveryURL(
        _ url: URL,
        additionalAllowedHosts: Set<String> = []
    ) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return false
        }
        if components.user != nil || components.password != nil {
            return false
        }
        if let port = components.port, !(1...65535).contains(port) {
            return false
        }
        guard let host = normalizedHost(from: url) else {
            return false
        }
        if isBlockedMetadataHost(host) {
            return false
        }
        if exactAutoDiscoveryHosts.contains(host) {
            return true
        }
        let normalizedExtra = Set(additionalAllowedHosts.compactMap { normalizeHostString($0) })
        return normalizedExtra.contains(host)
    }

    public static func validateCustomEndpointURL(_ url: URL) -> Result<URL, EndpointValidationError> {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return .failure(.invalidScheme)
        }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return .failure(.invalidPort)
        }
        if components.user != nil || components.password != nil {
            return .failure(.embeddedCredentialsNotAllowed)
        }
        guard let host = normalizedHost(from: url) else {
            return .failure(.missingHost)
        }
        if let port = components.port, !(1...65535).contains(port) {
            return .failure(.invalidPort)
        }
        if isBlockedMetadataHost(host) {
            return .failure(.blockedMetadataAddress)
        }
        return .success(url)
    }

    public static func isRequestAllowed(_ url: URL, customAllowedHosts: Set<String> = []) -> Bool {
        if isAllowedAutoDiscoveryURL(url) {
            return true
        }
        guard case .success = validateCustomEndpointURL(url),
              let host = normalizedHost(from: url) else {
            return false
        }
        let normalizedCustom = Set(customAllowedHosts.compactMap { normalizeHostString($0) })
        return normalizedCustom.contains(host)
    }

    public static func canonicalHost(for host: String) -> String {
        guard let normalized = normalizeHostString(host) else {
            return host.lowercased()
        }
        switch normalized {
        case "localhost", "::1", "127.0.0.1":
            return "127.0.0.1"
        default:
            return normalized
        }
    }

    public static func canonicalHostPortKey(for url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = normalizedHost(from: url) else {
            return nil
        }
        let defaultPort = (scheme == "https") ? 443 : 80
        let port = components.port ?? defaultPort
        return "\(canonicalHost(for: host)):\(port)"
    }

    public static func isLoopbackHost(_ host: String) -> Bool {
        guard let normalized = normalizeHostString(host) else { return false }
        return loopbackHosts.contains(normalized)
    }

    public static func isCloudAPIHost(_ host: String) -> Bool {
        guard let normalized = normalizeHostString(host) else { return false }
        return cloudAPIHosts.contains(normalized)
    }

    public static func isForbiddenComponentName(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower == "vaults" {
            return true
        }
        if lower == ".env" || lower.hasPrefix(".env.") {
            return true
        }
        if lower == "auth.json"
            || lower == ".credentials.json"
            || lower == ".anthropic_oauth.json"
            || lower == "api-key" {
            return true
        }
        if lower.hasSuffix(".key") || lower.hasSuffix(".pem") {
            return true
        }
        return false
    }

    public static func isForbiddenPath(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        let expanded = (trimmed as NSString).expandingTildeInPath
        let standardized = (expanded as NSString).standardizingPath
        if isLexicallyForbiddenPath(standardized) {
            return true
        }

        let resolved = canonicalFilePath(expanded)
        if resolved != standardized && isLexicallyForbiddenPath(resolved) {
            return true
        }
        return false
    }

    public static func isAllowedFilePath(_ path: String, allowedRoots: [String]? = nil) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let expanded = (trimmed as NSString).expandingTildeInPath
        let standardized = (expanded as NSString).standardizingPath
        guard !isLexicallyForbiddenPath(standardized) else {
            return false
        }

        let canonicalPath = canonicalFilePath(expanded)
        if canonicalPath != standardized && isLexicallyForbiddenPath(canonicalPath) {
            return false
        }

        let canonicalRoots: [String]
        if let allowedRoots {
            canonicalRoots = allowedRoots.map { canonicalFilePath($0) }
        } else {
            canonicalRoots = canonicalDefaultTelemetryRoots
        }

        for canonicalRoot in canonicalRoots {
            if canonicalPath == canonicalRoot {
                return true
            }
            let prefix = canonicalRoot == "/" ? "/" : canonicalRoot + "/"
            if canonicalPath.hasPrefix(prefix) {
                return true
            }
        }
        return false
    }

    private static func isLexicallyForbiddenPath(_ standardizedPath: String) -> Bool {
        guard !standardizedPath.isEmpty else { return true }
        var lastPart: Substring = ""
        for part in standardizedPath.split(separator: "/") {
            if part.caseInsensitiveCompare("vaults") == .orderedSame {
                return true
            }
            lastPart = part
        }
        guard !lastPart.isEmpty else { return false }
        let fileName = lastPart.lowercased()
        if fileName == ".env" || fileName.hasPrefix(".env.") {
            return true
        }
        if fileName == "auth.json"
            || fileName == ".credentials.json"
            || fileName == ".anthropic_oauth.json"
            || fileName == "api-key" {
            return true
        }
        if fileName.hasSuffix(".key") || fileName.hasSuffix(".pem") {
            return true
        }
        return false
    }

    private static func canonicalFilePath(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        if let cResolved = Darwin.realpath(expanded, nil) {
            defer { Darwin.free(cResolved) }
            return String(cString: cResolved)
        }
        return URL(fileURLWithPath: expanded, isDirectory: false)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
    }

    private static func isBlockedMetadataHost(_ host: String) -> Bool {
        if host == "169.254.169.254"
            || host == "metadata.google.internal"
            || host == "metadata.goog"
            || host.hasPrefix("169.254.") {
            return true
        }

        var ipv4Addr = in_addr()
        if inet_aton(host, &ipv4Addr) == 1 || inet_pton(AF_INET, host, &ipv4Addr) == 1 {
            let ip = UInt32(bigEndian: ipv4Addr.s_addr)
            // 169.254.0.0/16 (covers dotted, decimal, hex, and octal IPv4 literals)
            if (ip & 0xFFFF_0000) == 0xA9FE_0000 {
                return true
            }
        }

        let ipv6Candidate = host.split(separator: "%", maxSplits: 1).first.map(String.init) ?? host
        var ipv6Addr = in6_addr()
        if inet_pton(AF_INET6, ipv6Candidate, &ipv6Addr) == 1 {
            let bytes = withUnsafeBytes(of: &ipv6Addr) { Array($0) }
            if bytes.count == 16 {
                // fe80::/10 link-local
                if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 {
                    return true
                }
                // IPv4-mapped IPv6 ::ffff:0:0/96 (and IPv4-compatible ::/96)
                let isIPv4Mapped = bytes[0..<10].allSatisfy { $0 == 0 } && bytes[10] == 0xFF && bytes[11] == 0xFF
                let isIPv4Compatible = bytes[0..<12].allSatisfy { $0 == 0 }
                if isIPv4Mapped || isIPv4Compatible {
                    let embeddedIPv4 = (UInt32(bytes[12]) << 24)
                        | (UInt32(bytes[13]) << 16)
                        | (UInt32(bytes[14]) << 8)
                        | UInt32(bytes[15])
                    if (embeddedIPv4 & 0xFFFF_0000) == 0xA9FE_0000 {
                        return true
                    }
                }
            }
        }

        return false
    }
}
