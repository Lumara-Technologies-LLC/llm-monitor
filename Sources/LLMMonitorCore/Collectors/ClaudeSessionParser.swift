import Darwin
import Foundation

public struct ClaudeAggregatedModelUsage: Sendable, Equatable {
    public var model: String
    public var requests24h: Int
    public var requests7d: Int
    public var inputTokens24h: Int64
    public var outputTokens24h: Int64
    public var cacheReadTokens24h: Int64

    public init(
        model: String,
        requests24h: Int = 0,
        requests7d: Int = 0,
        inputTokens24h: Int64 = 0,
        outputTokens24h: Int64 = 0,
        cacheReadTokens24h: Int64 = 0
    ) {
        self.model = model
        self.requests24h = requests24h
        self.requests7d = requests7d
        self.inputTokens24h = inputTokens24h
        self.outputTokens24h = outputTokens24h
        self.cacheReadTokens24h = cacheReadTokens24h
    }
}

private struct ParsedClaudeTurn: Sendable {
    var dedupeKey: String
    var model: String
    var timestamp: Date
    var inputTokens: Int64
    var outputTokens: Int64
    var cacheCreationInputTokens: Int64
    var cacheReadInputTokens: Int64
}

private struct CachedFileTurns: Sendable {
    var mtime: Date?
    var size: UInt64?
    var parsedByteOffset: UInt64
    var lineCount: Int
    var committedEntries: [ParsedClaudeTurn]
    var allEntries: [ParsedClaudeTurn]
}

private struct RawClaudeLine: Decodable {
    struct MessagePayload: Decodable {
        struct UsagePayload: Decodable {
            var input_tokens: Int64?
            var output_tokens: Int64?
            var cache_creation_input_tokens: Int64?
            var cache_read_input_tokens: Int64?
        }

        var id: String?
        var model: String?
        var usage: UsagePayload?
    }

    var timestamp: String?
    var requestId: String?
    var uuid: String?
    var isApiErrorMessage: Bool?
    var message: MessagePayload?
}

public actor ClaudeSessionParser {
    private static let maxRecentFiles = 200
    private static let sevenDaysSeconds: TimeInterval = 7 * 24 * 60 * 60
    private static let twentyFourHoursSeconds: TimeInterval = 24 * 60 * 60
    private static let usageMarkerBytes: [UInt8] = Array("\"usage\"".utf8)

    private let fileSystem: any FileSystemReading
    private let homeDirectory: String
    private var fileCache: [String: CachedFileTurns] = [:]
    private let decoder = JSONDecoder()
    private let fractionalFormatter: ISO8601DateFormatter
    private let standardFormatter: ISO8601DateFormatter

    public init(
        fileSystem: any FileSystemReading = LocalFileSystemReader(),
        homeDirectory: String = NSHomeDirectory()
    ) {
        self.fileSystem = fileSystem
        self.homeDirectory = homeDirectory

        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.fractionalFormatter = fractional

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        self.standardFormatter = standard
    }

    public func parseUsage(now: Date = Date()) -> [ClaudeAggregatedModelUsage] {
        let projectsDir = URL(fileURLWithPath: homeDirectory, isDirectory: true)
            .appendingPathComponent(".claude/projects", isDirectory: true).path
        let allowedRoots: [String]? = (homeDirectory == NSHomeDirectory()) ? nil : [homeDirectory]
        let isLocalFS = fileSystem is LocalFileSystemReader
        let projectsDirAllowed = AllowlistPolicy.isAllowedFilePath(projectsDir, allowedRoots: allowedRoots)
        guard projectsDirAllowed || !isLocalFS else {
            fileCache.removeAll()
            return []
        }

        let cutoff7d = now.addingTimeInterval(-Self.sevenDaysSeconds)
        let cutoff24h = now.addingTimeInterval(-Self.twentyFourHoursSeconds)

        struct FileCandidate {
            var path: String
            var mtime: Date?
            var size: UInt64?
        }

        var candidates: [FileCandidate] = []

        if let localFS = fileSystem as? LocalFileSystemReader {
            let entries = localFS.listFilesWithMetadata(
                inDirectory: projectsDir,
                matchingExtension: "jsonl",
                maxDepth: 4,
                modifiedSince: cutoff7d
            )
            guard !entries.isEmpty else {
                fileCache.removeAll()
                return []
            }
            candidates.reserveCapacity(min(entries.count, Self.maxRecentFiles))
            for entry in entries {
                if !projectsDirAllowed {
                    guard AllowlistPolicy.isAllowedFilePath(entry.path, allowedRoots: allowedRoots) else {
                        continue
                    }
                }
                if let mtime = entry.modificationDate, mtime < cutoff7d {
                    continue
                }
                candidates.append(
                    FileCandidate(
                        path: entry.path,
                        mtime: entry.modificationDate,
                        size: entry.fileSize
                    )
                )
            }
        } else {
            let allFiles = fileSystem.listFiles(
                inDirectory: projectsDir,
                matchingExtension: "jsonl",
                maxDepth: 4
            )
            guard !allFiles.isEmpty else {
                fileCache.removeAll()
                return []
            }
            candidates.reserveCapacity(min(allFiles.count, Self.maxRecentFiles))
            for path in allFiles {
                guard AllowlistPolicy.isAllowedFilePath(path, allowedRoots: allowedRoots) else {
                    continue
                }
                let mtime = fileSystem.modificationDate(atPath: path)
                if let mtime, mtime < cutoff7d {
                    continue
                }
                let size = fileSystem.fileSize(atPath: path)
                candidates.append(FileCandidate(path: path, mtime: mtime, size: size))
            }
        }

        candidates.sort { lhs, rhs in
            let lDate = lhs.mtime ?? now
            let rDate = rhs.mtime ?? now
            if lDate != rDate {
                return lDate > rDate
            }
            return lhs.path < rhs.path
        }

        if candidates.count > Self.maxRecentFiles {
            candidates = Array(candidates.prefix(Self.maxRecentFiles))
        }

        let activePaths = Set(candidates.map(\.path))
        fileCache = fileCache.filter { activePaths.contains($0.key) }

        var deduplicatedTurns: [String: ParsedClaudeTurn] = [:]

        for candidate in candidates {
            let turns: [ParsedClaudeTurn]
            if let cached = fileCache[candidate.path],
               let mtime = candidate.mtime,
               let size = candidate.size,
               cached.mtime == mtime,
               cached.size == size {
                turns = cached.allEntries
            } else if let localFS = fileSystem as? LocalFileSystemReader,
                      let cached = fileCache[candidate.path],
                      let size = candidate.size,
                      let cachedSize = cached.size,
                      size > cachedSize,
                      cached.parsedByteOffset > 0,
                      cached.parsedByteOffset <= size,
                      let deltaData = try? localFS.readData(atPath: candidate.path, fromOffset: cached.parsedByteOffset) {
                // Append-only incremental parse: only decode newly written bytes.
                let committedDelta: Data
                let transientTail: Data
                let nextOffset: UInt64
                if deltaData.last == 0x0A {
                    committedDelta = deltaData
                    transientTail = Data()
                    nextOffset = cached.parsedByteOffset + UInt64(deltaData.count)
                } else if let lastNL = deltaData.lastIndex(of: 0x0A) {
                    let splitEnd = deltaData.index(after: lastNL)
                    committedDelta = Data(deltaData[..<splitEnd])
                    transientTail = Data(deltaData[splitEnd...])
                    nextOffset = cached.parsedByteOffset + UInt64(committedDelta.count)
                } else {
                    committedDelta = Data()
                    transientTail = deltaData
                    nextOffset = cached.parsedByteOffset
                }

                let (committedNewTurns, committedLines) = parseFileData(
                    committedDelta,
                    filePath: candidate.path,
                    startingLineIndex: cached.lineCount,
                    cutoff7d: cutoff7d
                )
                let mergedCommitted = mergeTurns(cached.committedEntries, with: committedNewTurns, cutoff7d: cutoff7d)
                let updatedLineCount = cached.lineCount + committedLines

                if transientTail.isEmpty {
                    turns = mergedCommitted
                } else {
                    let (tailTurns, _) = parseFileData(
                        transientTail,
                        filePath: candidate.path,
                        startingLineIndex: updatedLineCount,
                        cutoff7d: cutoff7d
                    )
                    turns = mergeTurns(mergedCommitted, with: tailTurns, cutoff7d: cutoff7d)
                }

                if candidate.mtime != nil || candidate.size != nil {
                    fileCache[candidate.path] = CachedFileTurns(
                        mtime: candidate.mtime,
                        size: candidate.size,
                        parsedByteOffset: nextOffset,
                        lineCount: updatedLineCount,
                        committedEntries: mergedCommitted,
                        allEntries: turns
                    )
                }
            } else {
                guard let data = try? fileSystem.readData(atPath: candidate.path, maxBytes: nil) else {
                    continue
                }
                let committedOffset: UInt64
                let committedData: Data
                let transientTail: Data
                if data.last == 0x0A {
                    committedData = data
                    transientTail = Data()
                    committedOffset = UInt64(data.count)
                } else if let lastNL = data.lastIndex(of: 0x0A) {
                    let splitEnd = data.index(after: lastNL)
                    committedData = Data(data[..<splitEnd])
                    transientTail = Data(data[splitEnd...])
                    committedOffset = UInt64(committedData.count)
                } else {
                    committedData = Data()
                    transientTail = data
                    committedOffset = 0
                }

                let (parsedCommitted, committedLines) = parseFileData(
                    committedData,
                    filePath: candidate.path,
                    startingLineIndex: 0,
                    cutoff7d: cutoff7d
                )
                if transientTail.isEmpty {
                    turns = parsedCommitted
                } else {
                    let (tailTurns, _) = parseFileData(
                        transientTail,
                        filePath: candidate.path,
                        startingLineIndex: committedLines,
                        cutoff7d: cutoff7d
                    )
                    turns = mergeTurns(parsedCommitted, with: tailTurns, cutoff7d: cutoff7d)
                }

                if candidate.mtime != nil || candidate.size != nil {
                    fileCache[candidate.path] = CachedFileTurns(
                        mtime: candidate.mtime,
                        size: candidate.size,
                        parsedByteOffset: committedOffset,
                        lineCount: committedLines,
                        committedEntries: parsedCommitted,
                        allEntries: turns
                    )
                }
            }

            for turn in turns {
                if let existing = deduplicatedTurns[turn.dedupeKey] {
                    if turn.timestamp >= existing.timestamp {
                        deduplicatedTurns[turn.dedupeKey] = turn
                    }
                } else {
                    deduplicatedTurns[turn.dedupeKey] = turn
                }
            }
        }

        struct ModelAccumulator {
            var requests24h: Int = 0
            var requests7d: Int = 0
            var inputTokens24h: Int64 = 0
            var outputTokens24h: Int64 = 0
            var cacheReadTokens24h: Int64 = 0
        }

        var byModel: [String: ModelAccumulator] = [:]
        for turn in deduplicatedTurns.values {
            guard turn.timestamp >= cutoff7d else {
                continue
            }
            var acc = byModel[turn.model, default: ModelAccumulator()]
            acc.requests7d += 1
            if turn.timestamp >= cutoff24h {
                acc.requests24h += 1
                acc.inputTokens24h += turn.inputTokens + turn.cacheCreationInputTokens
                acc.outputTokens24h += turn.outputTokens
                acc.cacheReadTokens24h += turn.cacheReadInputTokens
            }
            byModel[turn.model] = acc
        }

        return byModel.keys.sorted().map { model in
            let acc = byModel[model]!
            return ClaudeAggregatedModelUsage(
                model: model,
                requests24h: acc.requests24h,
                requests7d: acc.requests7d,
                inputTokens24h: acc.inputTokens24h,
                outputTokens24h: acc.outputTokens24h,
                cacheReadTokens24h: acc.cacheReadTokens24h
            )
        }
    }

    private func mergeTurns(
        _ existing: [ParsedClaudeTurn],
        with incoming: [ParsedClaudeTurn],
        cutoff7d: Date
    ) -> [ParsedClaudeTurn] {
        var byKey: [String: ParsedClaudeTurn] = Dictionary(minimumCapacity: existing.count + incoming.count)
        var orderedKeys: [String] = []
        orderedKeys.reserveCapacity(existing.count + incoming.count)

        for turn in existing where turn.timestamp >= cutoff7d {
            if byKey[turn.dedupeKey] == nil {
                orderedKeys.append(turn.dedupeKey)
            }
            byKey[turn.dedupeKey] = turn
        }
        for turn in incoming where turn.timestamp >= cutoff7d {
            if let prev = byKey[turn.dedupeKey] {
                if turn.timestamp >= prev.timestamp {
                    byKey[turn.dedupeKey] = turn
                }
            } else {
                orderedKeys.append(turn.dedupeKey)
                byKey[turn.dedupeKey] = turn
            }
        }
        return orderedKeys.compactMap { byKey[$0] }
    }

    private func parseFileData(
        _ data: Data,
        filePath: String,
        startingLineIndex: Int,
        cutoff7d: Date
    ) -> (turns: [ParsedClaudeTurn], lineCount: Int) {
        guard !data.isEmpty else { return ([], 0) }

        var byDedupeKey: [String: ParsedClaudeTurn] = [:]
        var orderedKeys: [String] = []
        var lineIndex = startingLineIndex
        var parsedLines = 0

        var lineStart = data.startIndex
        while lineStart < data.endIndex {
            let lineEnd = data[lineStart...].firstIndex(of: 0x0A) ?? data.endIndex
            var slice = data[lineStart..<lineEnd]
            if slice.last == 0x0D {
                slice = slice.dropLast()
            }
            lineStart = (lineEnd < data.endIndex) ? data.index(after: lineEnd) : data.endIndex
            lineIndex += 1
            parsedLines += 1

            guard !slice.isEmpty else { continue }
            guard Self.sliceContainsASCIIBytes(slice, needle: Self.usageMarkerBytes) else {
                continue
            }
            guard let row = try? decoder.decode(RawClaudeLine.self, from: Data(slice)) else {
                continue
            }
            if row.isApiErrorMessage == true {
                continue
            }
            guard let message = row.message,
                  let model = message.model?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !model.isEmpty,
                  model != "<synthetic>",
                  let usage = message.usage,
                  let timestampRaw = row.timestamp,
                  let timestamp = parseISO8601(timestampRaw),
                  timestamp >= cutoff7d else {
                continue
            }

            let dedupeKey: String
            if let reqId = row.requestId?.trimmingCharacters(in: .whitespacesAndNewlines), !reqId.isEmpty {
                dedupeKey = "req:\(reqId)"
            } else if let msgId = message.id?.trimmingCharacters(in: .whitespacesAndNewlines), !msgId.isEmpty {
                dedupeKey = "msg:\(msgId)"
            } else if let uuid = row.uuid?.trimmingCharacters(in: .whitespacesAndNewlines), !uuid.isEmpty {
                dedupeKey = "uuid:\(uuid)"
            } else {
                dedupeKey = "line:\(filePath):\(lineIndex)"
            }

            let turn = ParsedClaudeTurn(
                dedupeKey: dedupeKey,
                model: model,
                timestamp: timestamp,
                inputTokens: max(0, usage.input_tokens ?? 0),
                outputTokens: max(0, usage.output_tokens ?? 0),
                cacheCreationInputTokens: max(0, usage.cache_creation_input_tokens ?? 0),
                cacheReadInputTokens: max(0, usage.cache_read_input_tokens ?? 0)
            )

            if byDedupeKey[dedupeKey] == nil {
                orderedKeys.append(dedupeKey)
            }
            byDedupeKey[dedupeKey] = turn
        }

        return (orderedKeys.compactMap { byDedupeKey[$0] }, parsedLines)
    }

    @inline(__always)
    private static func sliceContainsASCIIBytes(_ slice: Data.SubSequence, needle: [UInt8]) -> Bool {
        let needleCount = needle.count
        guard needleCount > 0 else { return true }
        guard slice.count >= needleCount else { return false }

        return slice.withUnsafeBytes { rawBuffer -> Bool in
            guard let base = rawBuffer.baseAddress else {
                return false
            }
            return needle.withUnsafeBytes { needleBuffer -> Bool in
                guard let needleBase = needleBuffer.baseAddress else {
                    return false
                }
                return Darwin.memmem(base, rawBuffer.count, needleBase, needleCount) != nil
            }
        }
    }

    private func parseISO8601(_ raw: String) -> Date? {
        if let date = fractionalFormatter.date(from: raw) {
            return date
        }
        return standardFormatter.date(from: raw)
    }
}
