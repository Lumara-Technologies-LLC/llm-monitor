import Foundation

public enum FileSystemReaderError: Error, Sendable, Equatable, LocalizedError {
    case disallowedPath(String)
    case fileNotFound(String)
    case readFailed(String)

    public var errorDescription: String? {
        switch self {
        case .disallowedPath(let path):
            return "File path is disallowed by policy: \(path)."
        case .fileNotFound(let path):
            return "File not found at \(path)."
        case .readFailed(let message):
            return "Failed to read file: \(message)"
        }
    }
}

public struct FileMetadataEntry: Sendable, Equatable {
    public let path: String
    public let modificationDate: Date?
    public let fileSize: UInt64?

    public init(path: String, modificationDate: Date?, fileSize: UInt64?) {
        self.path = path
        self.modificationDate = modificationDate
        self.fileSize = fileSize
    }
}

public struct LocalFileSystemReader: FileSystemReading {
    private static let basicResourceKeys: [URLResourceKey] = [
        .isDirectoryKey,
        .isRegularFileKey,
        .isSymbolicLinkKey
    ]
    private static let basicResourceKeySet: Set<URLResourceKey> = Set(basicResourceKeys)

    private static let metadataResourceKeys: [URLResourceKey] = [
        .isDirectoryKey,
        .isRegularFileKey,
        .isSymbolicLinkKey,
        .contentModificationDateKey,
        .fileSizeKey
    ]
    private static let metadataResourceKeySet: Set<URLResourceKey> = Set(metadataResourceKeys)

    private let allowedRoots: [String]?

    public init(allowedRoots: [String]? = nil) {
        self.allowedRoots = allowedRoots
    }

    public func fileExists(atPath path: String) -> Bool {
        let resolved = expand(path)
        guard isPermitted(resolved) else { return false }
        return FileManager.default.fileExists(atPath: resolved)
    }

    public func modificationDate(atPath path: String) -> Date? {
        let resolved = expand(path)
        guard isPermitted(resolved) else { return nil }
        let attrs = try? FileManager.default.attributesOfItem(atPath: resolved)
        return attrs?[.modificationDate] as? Date
    }

    public func fileSize(atPath path: String) -> UInt64? {
        let resolved = expand(path)
        guard isPermitted(resolved) else { return nil }
        let attrs = try? FileManager.default.attributesOfItem(atPath: resolved)
        return (attrs?[.size] as? NSNumber)?.uint64Value
    }

    public func listFiles(inDirectory directory: String, matchingExtension ext: String?, maxDepth: Int) -> [String] {
        let resolvedDir = expand(directory)
        guard !AllowlistPolicy.isForbiddenPath(resolvedDir),
              maxDepth >= 1 else {
            return []
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolvedDir, isDirectory: &isDir),
              isDir.boolValue else {
            return []
        }

        let normalizedExt: String? = ext.map { raw in
            let lowered = raw.lowercased()
            return lowered.hasPrefix(".") ? String(lowered.dropFirst()) : lowered
        }
        let extSuffix: String? = normalizedExt.map { ".\($0)" }

        // If the directory itself is already verified allowed (or allowedRoots == nil),
        // non-symlink descendants with non-forbidden names do not need per-file symlink resolution.
        let rootAlreadyPermitted: Bool
        if let allowedRoots {
            rootAlreadyPermitted = AllowlistPolicy.isAllowedFilePath(resolvedDir, allowedRoots: allowedRoots)
        } else {
            rootAlreadyPermitted = true
        }

        var results: [String] = []
        let dirURL = URL(fileURLWithPath: resolvedDir, isDirectory: true)
        collectFiles(
            in: dirURL,
            currentDepth: 1,
            maxDepth: maxDepth,
            extSuffix: extSuffix,
            rootAlreadyPermitted: rootAlreadyPermitted,
            results: &results
        )
        results.sort()
        return results
    }

    public func listFilesWithMetadata(
        inDirectory directory: String,
        matchingExtension ext: String?,
        maxDepth: Int,
        modifiedSince cutoff: Date? = nil
    ) -> [FileMetadataEntry] {
        let resolvedDir = expand(directory)
        guard !AllowlistPolicy.isForbiddenPath(resolvedDir),
              maxDepth >= 1 else {
            return []
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolvedDir, isDirectory: &isDir),
              isDir.boolValue else {
            return []
        }

        let normalizedExt: String? = ext.map { raw in
            let lowered = raw.lowercased()
            return lowered.hasPrefix(".") ? String(lowered.dropFirst()) : lowered
        }
        let extSuffix: String? = normalizedExt.map { ".\($0)" }

        let rootAlreadyPermitted: Bool
        if let allowedRoots {
            rootAlreadyPermitted = AllowlistPolicy.isAllowedFilePath(resolvedDir, allowedRoots: allowedRoots)
        } else {
            rootAlreadyPermitted = true
        }

        var results: [FileMetadataEntry] = []
        let dirURL = URL(fileURLWithPath: resolvedDir, isDirectory: true)
        collectFilesWithMetadata(
            in: dirURL,
            currentDepth: 1,
            maxDepth: maxDepth,
            extSuffix: extSuffix,
            modifiedSince: cutoff,
            rootAlreadyPermitted: rootAlreadyPermitted,
            results: &results
        )
        results.sort { $0.path < $1.path }
        return results
    }

    public func readData(atPath path: String, maxBytes: Int?) throws -> Data {
        let resolved = expand(path)
        guard isPermitted(resolved) else {
            throw FileSystemReaderError.disallowedPath(resolved)
        }
        guard FileManager.default.fileExists(atPath: resolved) else {
            throw FileSystemReaderError.fileNotFound(resolved)
        }

        let url = URL(fileURLWithPath: resolved, isDirectory: false)
        if let maxBytes {
            if maxBytes <= 0 {
                return Data()
            }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            return try handle.read(upToCount: maxBytes) ?? Data()
        }

        do {
            return try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw FileSystemReaderError.readFailed(error.localizedDescription)
        }
    }

    public func readTailData(atPath path: String, maxBytes: Int) throws -> Data {
        let resolved = expand(path)
        guard isPermitted(resolved) else {
            throw FileSystemReaderError.disallowedPath(resolved)
        }
        guard FileManager.default.fileExists(atPath: resolved) else {
            throw FileSystemReaderError.fileNotFound(resolved)
        }
        if maxBytes <= 0 {
            return Data()
        }

        let url = URL(fileURLWithPath: resolved, isDirectory: false)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        let attrs = try? FileManager.default.attributesOfItem(atPath: resolved)
        let totalBytes = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
        let maxUInt = UInt64(maxBytes)
        if totalBytes > maxUInt {
            try handle.seek(toOffset: totalBytes - maxUInt)
        }
        return try handle.readToEnd() ?? Data()
    }

    public func readData(atPath path: String, fromOffset offset: UInt64) throws -> Data {
        let resolved = expand(path)
        guard isPermitted(resolved) else {
            throw FileSystemReaderError.disallowedPath(resolved)
        }
        guard FileManager.default.fileExists(atPath: resolved) else {
            throw FileSystemReaderError.fileNotFound(resolved)
        }

        let url = URL(fileURLWithPath: resolved, isDirectory: false)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        if offset > 0 {
            try handle.seek(toOffset: offset)
        }
        return try handle.readToEnd() ?? Data()
    }

    private func collectFiles(
        in dirURL: URL,
        currentDepth: Int,
        maxDepth: Int,
        extSuffix: String?,
        rootAlreadyPermitted: Bool,
        results: inout [String]
    ) {
        guard currentDepth <= maxDepth else { return }
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: Self.basicResourceKeys,
            options: []
        ) else {
            return
        }

        for entryURL in entries {
            let entryName = entryURL.lastPathComponent
            guard !AllowlistPolicy.isForbiddenComponentName(entryName) else {
                continue
            }

            let values = try? entryURL.resourceValues(forKeys: Self.basicResourceKeySet)
            if values?.isSymbolicLink == true {
                continue
            }

            if values?.isDirectory == true {
                if currentDepth < maxDepth {
                    collectFiles(
                        in: entryURL,
                        currentDepth: currentDepth + 1,
                        maxDepth: maxDepth,
                        extSuffix: extSuffix,
                        rootAlreadyPermitted: rootAlreadyPermitted,
                        results: &results
                    )
                }
            } else if values?.isRegularFile == true {
                if let extSuffix {
                    guard entryName.lowercased().hasSuffix(extSuffix) else { continue }
                }
                let entryPath = entryURL.path
                if !rootAlreadyPermitted {
                    guard isPermitted(entryPath) else { continue }
                }
                results.append(entryPath)
            }
        }
    }

    private func collectFilesWithMetadata(
        in dirURL: URL,
        currentDepth: Int,
        maxDepth: Int,
        extSuffix: String?,
        modifiedSince cutoff: Date?,
        rootAlreadyPermitted: Bool,
        results: inout [FileMetadataEntry]
    ) {
        guard currentDepth <= maxDepth else { return }
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: Self.metadataResourceKeys,
            options: []
        ) else {
            return
        }

        for entryURL in entries {
            let entryName = entryURL.lastPathComponent
            guard !AllowlistPolicy.isForbiddenComponentName(entryName) else {
                continue
            }

            let values = try? entryURL.resourceValues(forKeys: Self.metadataResourceKeySet)
            if values?.isSymbolicLink == true {
                continue
            }

            if values?.isDirectory == true {
                if currentDepth < maxDepth {
                    collectFilesWithMetadata(
                        in: entryURL,
                        currentDepth: currentDepth + 1,
                        maxDepth: maxDepth,
                        extSuffix: extSuffix,
                        modifiedSince: cutoff,
                        rootAlreadyPermitted: rootAlreadyPermitted,
                        results: &results
                    )
                }
            } else if values?.isRegularFile == true {
                if let extSuffix {
                    guard entryName.lowercased().hasSuffix(extSuffix) else { continue }
                }
                let mtime = values?.contentModificationDate
                if let cutoff, let mtime, mtime < cutoff {
                    continue
                }
                let entryPath = entryURL.path
                if !rootAlreadyPermitted {
                    guard isPermitted(entryPath) else { continue }
                }
                let size: UInt64? = values?.fileSize.flatMap { $0 >= 0 ? UInt64($0) : nil }
                results.append(
                    FileMetadataEntry(
                        path: entryPath,
                        modificationDate: mtime,
                        fileSize: size
                    )
                )
            }
        }
    }

    private func expand(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }

    private func isPermitted(_ path: String) -> Bool {
        if let allowedRoots {
            return AllowlistPolicy.isAllowedFilePath(path, allowedRoots: allowedRoots)
        }
        return !AllowlistPolicy.isForbiddenPath(path)
    }
}
