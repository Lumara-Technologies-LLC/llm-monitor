import Foundation
import os

public struct DiscoveredEndpoints: Sendable, Equatable {
    public var localOpenAIBaseURLs: [URL]
    public var remoteOpenAIBaseURLs: [URL]
    public var cloudBaseURLs: [URL]

    public init(
        localOpenAIBaseURLs: [URL] = [],
        remoteOpenAIBaseURLs: [URL] = [],
        cloudBaseURLs: [URL] = []
    ) {
        self.localOpenAIBaseURLs = localOpenAIBaseURLs
        self.remoteOpenAIBaseURLs = remoteOpenAIBaseURLs
        self.cloudBaseURLs = cloudBaseURLs
    }

    public static let empty = DiscoveredEndpoints()
}

public struct ConfigDiscovery: Sendable {
    private struct CachedURLsEntry: Sendable {
        let mtime: Date?
        let size: UInt64?
        let urls: [String]
    }

    private static let parsedFileCache = OSAllocatedUnfairLock<[String: CachedURLsEntry]>(initialState: [:])

    private let fileSystem: any FileSystemReading
    private let homeDirectory: String

    public init(
        fileSystem: any FileSystemReading = LocalFileSystemReader(),
        homeDirectory: String = NSHomeDirectory()
    ) {
        self.fileSystem = fileSystem
        self.homeDirectory = homeDirectory
    }

    public func discover(
        excludingCanonicalKeys: Set<String> = [],
        additionalAllowedHosts: Set<String> = []
    ) -> DiscoveredEndpoints {
        var result = DiscoveredEndpoints()
        var seenKeys = excludingCanonicalKeys

        let allowedRoots: [String]? = (homeDirectory == NSHomeDirectory()) ? nil : [homeDirectory]
        var candidateStrings: [String] = []

        let fleetModelsPath = URL(fileURLWithPath: homeDirectory, isDirectory: true)
            .appendingPathComponent(".config/fleet-models/models.json", isDirectory: false).path
        if AllowlistPolicy.isAllowedFilePath(fleetModelsPath, allowedRoots: allowedRoots) {
            candidateStrings.append(
                contentsOf: loadExtractedURLs(atPath: fleetModelsPath, extractor: extractFleetModelsURLs)
            )
        }

        let opencodePath = URL(fileURLWithPath: homeDirectory, isDirectory: true)
            .appendingPathComponent(".config/opencode/opencode.json", isDirectory: false).path
        if AllowlistPolicy.isAllowedFilePath(opencodePath, allowedRoots: allowedRoots) {
            candidateStrings.append(
                contentsOf: loadExtractedURLs(atPath: opencodePath, extractor: extractOpenCodeURLs)
            )
        }

        for rawURL in candidateStrings {
            let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  let url = URL(string: trimmed),
                  AllowlistPolicy.isAllowedAutoDiscoveryURL(url, additionalAllowedHosts: additionalAllowedHosts),
                  let canonicalKey = AllowlistPolicy.canonicalHostPortKey(for: url),
                  let host = AllowlistPolicy.normalizedHost(from: url) else {
                continue
            }

            guard seenKeys.insert(canonicalKey).inserted else {
                continue
            }

            if AllowlistPolicy.isLoopbackHost(host) {
                result.localOpenAIBaseURLs.append(url)
            } else if AllowlistPolicy.isCloudAPIHost(host) {
                result.cloudBaseURLs.append(url)
            } else {
                result.remoteOpenAIBaseURLs.append(url)
            }
        }

        return result
    }

    private func loadExtractedURLs(atPath path: String, extractor: (Data) -> [String]) -> [String] {
        if fileSystem is LocalFileSystemReader {
            guard fileSystem.fileExists(atPath: path) else {
                Self.parsedFileCache.withLock { cache in
                    _ = cache.removeValue(forKey: path)
                }
                return []
            }

            let mtime = fileSystem.modificationDate(atPath: path)
            let size = fileSystem.fileSize(atPath: path)
            if mtime != nil || size != nil,
               let cached = Self.parsedFileCache.withLock({ $0[path] }),
               cached.mtime == mtime,
               cached.size == size {
                return cached.urls
            }

            guard let data = try? fileSystem.readData(atPath: path, maxBytes: 1_048_576) else {
                return []
            }
            let urls = extractor(data)
            if mtime != nil || size != nil {
                Self.parsedFileCache.withLock { cache in
                    cache[path] = CachedURLsEntry(mtime: mtime, size: size, urls: urls)
                }
            }
            return urls
        }

        guard fileSystem.fileExists(atPath: path),
              let data = try? fileSystem.readData(atPath: path, maxBytes: 1_048_576) else {
            return []
        }
        return extractor(data)
    }

    private func extractFleetModelsURLs(from data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let providers = root["providers"] as? [String: Any] else {
            return []
        }

        var urls: [String] = []
        for providerKey in providers.keys.sorted() {
            guard let providerConfig = providers[providerKey] as? [String: Any] else {
                continue
            }
            if let baseUrl = providerConfig["baseUrl"] as? String {
                urls.append(baseUrl)
            } else if let baseURL = providerConfig["baseURL"] as? String {
                urls.append(baseURL)
            }
        }
        return urls
    }

    private func extractOpenCodeURLs(from data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let providers = root["provider"] as? [String: Any] else {
            return []
        }

        var urls: [String] = []
        for providerKey in providers.keys.sorted() {
            guard let providerConfig = providers[providerKey] as? [String: Any],
                  let options = providerConfig["options"] as? [String: Any] else {
                continue
            }
            if let baseURL = options["baseURL"] as? String {
                urls.append(baseURL)
            } else if let baseUrl = options["baseUrl"] as? String {
                urls.append(baseUrl)
            }
        }
        return urls
    }
}
