import Foundation
import SQLite3

public enum SQLiteReaderError: Error, Sendable, Equatable, LocalizedError {
    case fileNotFound(String)
    case disallowedPath(String)
    case openFailed(path: String, code: Int32, message: String)
    case prepareFailed(sql: String, code: Int32, message: String)
    case stepFailed(sql: String, code: Int32, message: String)

    public var errorDescription: String? {
        switch self {
        case .fileNotFound(let path):
            return "SQLite database not found at \(path)."
        case .disallowedPath(let path):
            return "SQLite path is disallowed by policy: \(path)."
        case .openFailed(let path, let code, let message):
            return "Failed to open SQLite database at \(path) (code \(code)): \(message)"
        case .prepareFailed(_, let code, let message):
            return "Failed to prepare SQLite query (code \(code)): \(message)"
        case .stepFailed(_, let code, let message):
            return "Failed to execute SQLite query (code \(code)): \(message)"
        }
    }
}

public struct SQLiteReader: SQLiteQuerying {
    public init() {}

    public func queryRows(databasePath: String, sql: String) throws -> [[String: SQLiteValue]] {
        let expandedPath = (databasePath as NSString).expandingTildeInPath
        guard !AllowlistPolicy.isForbiddenPath(expandedPath) else {
            throw SQLiteReaderError.disallowedPath(expandedPath)
        }
        guard FileManager.default.fileExists(atPath: expandedPath) else {
            throw SQLiteReaderError.fileNotFound(expandedPath)
        }

        var db: OpaquePointer?
        let openResult = sqlite3_open_v2(expandedPath, &db, SQLITE_OPEN_READONLY, nil)
        defer {
            if let db {
                sqlite3_close(db)
            }
        }

        guard openResult == SQLITE_OK, let db else {
            let message = db.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "unknown error"
            throw SQLiteReaderError.openFailed(path: expandedPath, code: openResult, message: message)
        }

        sqlite3_busy_timeout(db, 200)

        var statement: OpaquePointer?
        let prepareResult = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard prepareResult == SQLITE_OK, let statement else {
            let message = String(cString: sqlite3_errmsg(db))
            throw SQLiteReaderError.prepareFailed(sql: sql, code: prepareResult, message: message)
        }
        defer {
            sqlite3_finalize(statement)
        }

        let columnCount = Int(sqlite3_column_count(statement))
        var columnNames: [String] = []
        columnNames.reserveCapacity(columnCount)
        for index in 0..<columnCount {
            if let cName = sqlite3_column_name(statement, Int32(index)) {
                columnNames.append(String(cString: cName))
            } else {
                columnNames.append("column_\(index)")
            }
        }

        var rows: [[String: SQLiteValue]] = []
        while true {
            let stepResult = sqlite3_step(statement)
            if stepResult == SQLITE_ROW {
                var row: [String: SQLiteValue] = Dictionary(minimumCapacity: columnCount)
                for index in 0..<columnCount {
                    let col = Int32(index)
                    let name = columnNames[index]
                    switch sqlite3_column_type(statement, col) {
                    case SQLITE_NULL:
                        row[name] = .null
                    case SQLITE_INTEGER:
                        row[name] = .int(sqlite3_column_int64(statement, col))
                    case SQLITE_FLOAT:
                        row[name] = .double(sqlite3_column_double(statement, col))
                    case SQLITE_TEXT:
                        if let textPtr = sqlite3_column_text(statement, col) {
                            row[name] = .text(String(cString: textPtr))
                        } else {
                            row[name] = .null
                        }
                    case SQLITE_BLOB:
                        if let bytes = sqlite3_column_blob(statement, col) {
                            let count = Int(sqlite3_column_bytes(statement, col))
                            let data = Data(bytes: bytes, count: count)
                            if let string = String(data: data, encoding: .utf8) {
                                row[name] = .text(string)
                            } else {
                                row[name] = .null
                            }
                        } else {
                            row[name] = .null
                        }
                    default:
                        row[name] = .null
                    }
                }
                rows.append(row)
            } else if stepResult == SQLITE_DONE {
                break
            } else {
                let message = String(cString: sqlite3_errmsg(db))
                throw SQLiteReaderError.stepFailed(sql: sql, code: stepResult, message: message)
            }
        }

        return rows
    }
}
