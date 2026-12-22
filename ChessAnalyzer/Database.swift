import Foundation
import SQLite3

/// A small SQLite3 wrapper for the app's single database — the source of
/// truth for games and analyses.
///
/// The library used to be one small JSON file per record, which is the
/// wrong shape for reading: a 172k-game library meant 172k file opens at
/// launch (mitigated, then superseded, by bundled decode caches). One
/// database replaces that layout outright: loads are a single query, a
/// sync write is a transaction of row upserts, and there is no per-record
/// file to enumerate, stat, or cache.
///
/// The wrapper is deliberately tiny: parameterised execute for writes and
/// a row-streaming query for reads. Everything runs on the Store actor, so
/// no internal locking is needed.
final class Database {
    enum DatabaseError: Error, LocalizedError {
        case cannotOpen(String)
        case statementFailed(String)

        var errorDescription: String? {
            switch self {
            case .cannotOpen(let path): return "cannot open \(path)"
            case .statementFailed(let message): return "statement failed: \(message)"
            }
        }
    }

    /// A bound SQL parameter.
    enum Parameter {
        case text(String)
        case blob(Data)
        case int(Int64)
    }

    private var handle: OpaquePointer?

    init(url: URL) throws {
        guard sqlite3_open_v2(
            url.path, &handle,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil
        ) == SQLITE_OK, handle != nil else {
            throw DatabaseError.cannotOpen(url.path)
        }
        // WAL: readers never block the writer during long syncs.
        try execute("PRAGMA journal_mode = WAL;")
        try execute("""
            CREATE TABLE IF NOT EXISTS games (
                platform TEXT NOT NULL,
                username TEXT NOT NULL,
                game_id  TEXT NOT NULL,
                data     BLOB NOT NULL,
                PRIMARY KEY (platform, username, game_id)
            ) WITHOUT ROWID;
            """)
        try execute("""
            CREATE TABLE IF NOT EXISTS analyses (
                platform TEXT NOT NULL,
                username TEXT NOT NULL,
                game_id  TEXT NOT NULL,
                data     BLOB NOT NULL,
                PRIMARY KEY (platform, username, game_id)
            ) WITHOUT ROWID;
            """)
    }

    deinit {
        sqlite3_close_v2(handle)
    }

    /// Close the database explicitly (checkpointing the WAL sidecars).
    /// The deinit closes too; this exists so callers that delete the
    /// database's directory (tests) don't unlink open files — SQLite logs
    /// a "vnode unlinked while in use" complaint otherwise.
    func close() {
        guard handle != nil else { return }
        sqlite3_close_v2(handle)
        handle = nil
    }

    /// Runs `body` inside one transaction; any throw rolls the whole thing
    /// back, so a batch write is all-or-nothing even across a crash.
    func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE;")
        do {
            try body()
            try execute("COMMIT;")
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    /// Executes one parameterised statement (writes, or anything whose
    /// result is not needed).
    func execute(_ sql: String, _ parameters: [Parameter] = []) throws {
        guard let handle else { throw DatabaseError.cannotOpen("closed") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
            throw DatabaseError.statementFailed(String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }
        for (offset, parameter) in parameters.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32
            switch parameter {
            case .text(let value):
                result = sqlite3_bind_text(statement, index, value, -1, SQLITE_TRANSIENT)
            case .blob(let value):
                result = value.withUnsafeBytes { raw in
                    sqlite3_bind_blob(statement, index, raw.baseAddress,
                                      Int32(raw.count), SQLITE_TRANSIENT)
                }
            case .int(let value):
                result = sqlite3_bind_int64(statement, index, value)
            }
            guard result == SQLITE_OK else {
                throw DatabaseError.statementFailed(String(cString: sqlite3_errmsg(handle)))
            }
        }
        // SQLITE_ROW is acceptable: some statements (e.g. the WAL pragma)
        // return a result row instead of nothing.
        let stepped = sqlite3_step(statement)
        guard stepped == SQLITE_DONE || stepped == SQLITE_ROW else {
            throw DatabaseError.statementFailed(String(cString: sqlite3_errmsg(handle)))
        }
    }

    /// Streams every row of a parameterised query into `consume`.
    func query(_ sql: String, _ parameters: [Parameter] = [],
               _ consume: (Statement) -> Void) throws {
        guard let handle else { throw DatabaseError.cannotOpen("closed") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
            throw DatabaseError.statementFailed(String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }
        for (offset, parameter) in parameters.enumerated() {
            let index = Int32(offset + 1)
            switch parameter {
            case .text(let value):
                sqlite3_bind_text(statement, index, value, -1, SQLITE_TRANSIENT)
            case .blob(let value):
                value.withUnsafeBytes { raw in
                    sqlite3_bind_blob(statement, index, raw.baseAddress,
                                      Int32(raw.count), SQLITE_TRANSIENT)
                }
            case .int(let value):
                sqlite3_bind_int64(statement, index, value)
            }
        }
        while sqlite3_step(statement) == SQLITE_ROW {
            consume(Statement(stmt: statement!))
        }
    }
}

/// One prepared statement while a query streams; column accessors are
/// 0-based and copy out of the row buffer.
struct Statement {
    fileprivate let stmt: OpaquePointer

    func text(_ column: Int32) -> String? {
        guard let cString = sqlite3_column_text(stmt, column) else { return nil }
        return String(cString: cString)
    }

    func blob(_ column: Int32) -> Data? {
        guard let bytes = sqlite3_column_blob(stmt, column) else { return nil }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, column)))
    }

    func int64(_ column: Int32) -> Int64 {
        sqlite3_column_int64(stmt, column)
    }
}

// SQLITE_TRANSIENT is a macro in the C API; re-declare it for Swift.
private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)