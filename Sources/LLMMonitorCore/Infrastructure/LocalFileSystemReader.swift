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

public struct LocalFileSystemReader: FileSystemReading {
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

        var results: [String] = []
        collectFiles(
            in: resolvedDir,
            currentDepth: 1,
            maxDepth: maxDepth,
            matchingExtension: normalizedExt,
            results: &results
        )
        results.sort()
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

        let url = URL(fileURLWithPath: resolved)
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

        let url = URL(fileURLWithPath: resolved)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        let totalBytes = fileSize(atPath: resolved) ?? 0
        let maxUInt = UInt64(maxBytes)
        if totalBytes > maxUInt {
            try handle.seek(toOffset: totalBytes - maxUInt)
        }
        return try handle.readToEnd() ?? Data()
    }

    private func collectFiles(
        in directory: String,
        currentDepth: Int,
        maxDepth: Int,
        matchingExtension: String?,
        results: inout [String]
    ) {
        guard currentDepth <= maxDepth else { return }
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: directory) else {
            return
        }

        let dirURL = URL(fileURLWithPath: directory, isDirectory: true)
        for entry in entries {
            let entryURL = dirURL.appendingPathComponent(entry)
            let entryPath = entryURL.path
            guard !AllowlistPolicy.isForbiddenPath(entryPath) else {
                continue
            }

            let values = try? entryURL.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                continue
            }

            if values?.isDirectory == true {
                if currentDepth < maxDepth {
                    collectFiles(
                        in: entryPath,
                        currentDepth: currentDepth + 1,
                        maxDepth: maxDepth,
                        matchingExtension: matchingExtension,
                        results: &results
                    )
                }
            } else if values?.isRegularFile == true {
                guard isPermitted(entryPath) else { continue }
                if let matchingExtension {
                    if entryURL.pathExtension.lowercased() == matchingExtension {
                        results.append(entryPath)
                    }
                } else {
                    results.append(entryPath)
                }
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
