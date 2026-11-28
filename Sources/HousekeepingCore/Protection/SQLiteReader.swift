import Darwin
import Foundation
import SQLite3

public enum SQLiteReadError: Error, Equatable, Sendable {
    case missing
    case permissionDenied
    case failed(String)
}

/// Strictly read-only SQLite access (SQLite3 C API). Databases are opened with
/// `SQLITE_OPEN_READONLY` and `immutable=1`, so SQLite never writes, locks, or creates the
/// `-wal`/`-shm` side files. Uncheckpointed WAL pages are ignored, so counts may lag slightly.
public enum SQLiteReader {
    public typealias Row = [SQLiteValue]

    public enum SQLiteValue: Sendable, Equatable {
        case int(Int64)
        case text(String)
        case null

        public var int: Int64? { if case .int(let value) = self { value } else { nil } }
        public var text: String? { if case .text(let value) = self { value } else { nil } }
    }

    public static func query(_ url: URL, _ sql: String) -> Result<[Row], SQLiteReadError> {
        // Check access with a plain read-only open first: SQLite reports EPERM as a generic error.
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW)
        if fd < 0 {
            let code = errno
            if code == ENOENT || code == ENOTDIR { return .failure(.missing) }
            if PathUtils.isPermissionError(code) { return .failure(.permissionDenied) }
            return .failure(.failed(String(cString: strerror(code))))
        }
        close(fd)

        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(uri(for: url), &db, flags, nil) == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "can't open"
            sqlite3_close(db)
            return .failure(.failed(message))
        }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            let code = sqlite3_errcode(db)
            if code == SQLITE_AUTH || code == SQLITE_PERM { return .failure(.permissionDenied) }
            return .failure(.failed(String(cString: sqlite3_errmsg(db))))
        }
        defer { sqlite3_finalize(statement) }
        var rows: [Row] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { return .failure(.failed(String(cString: sqlite3_errmsg(db)))) }
            rows.append((0..<sqlite3_column_count(statement)).map { column in
                switch sqlite3_column_type(statement, column) {
                case SQLITE_INTEGER: .int(sqlite3_column_int64(statement, column))
                case SQLITE_NULL: .null
                default: sqlite3_column_text(statement, column).map { .text(String(cString: $0)) } ?? .null
                }
            })
        }
        return .success(rows)
    }

    /// `SELECT COUNT(*) …` → the number, or nil when the file or table isn't there.
    public static func count(_ url: URL, _ sql: String) -> Int? {
        guard case .success(let rows) = query(url, sql), let value = rows.first?.first?.int else { return nil }
        return Int(value)
    }

    /// `file:` URI with every byte outside the unreserved set percent-encoded, plus `immutable=1`.
    static func uri(for url: URL) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "/-._~")
        let path = url.path.addingPercentEncoding(withAllowedCharacters: allowed) ?? url.path
        return "file:\(path)?mode=ro&immutable=1"
    }
}
