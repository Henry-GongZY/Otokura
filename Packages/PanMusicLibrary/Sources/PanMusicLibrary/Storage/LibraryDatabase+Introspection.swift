import Foundation
import GRDB

// MARK: - Introspection helpers (test support, also useful for diagnostics)

extension LibraryDatabase {
    /// All user tables and virtual tables in the database.
    func tableNames() throws -> Set<String> {
        try queue.read { database in
            try String.fetchAll(
                database,
                sql: "SELECT name FROM sqlite_master WHERE type IN ('table', 'view')")
                .reduce(into: Set<String>()) { $0.insert($1) }
        }
    }

    /// All trigger names installed in the database.
    func triggerNames() throws -> Set<String> {
        try queue.read { database in
            try String.fetchAll(
                database,
                sql: "SELECT name FROM sqlite_master WHERE type = 'trigger'")
                .reduce(into: Set<String>()) { $0.insert($1) }
        }
    }

    /// Number of rows in the `tracks` table.
    func trackCount() throws -> Int {
        try queue.read { database in
            try Int.fetchOne(database, sql: "SELECT COUNT(*) FROM tracks") ?? 0
        }
    }

    /// Raw FTS match count, used to verify trigger-based index synchronization.
    func fullTextRowCount() throws -> Int {
        try queue.read { database in
            try Int.fetchOne(database, sql: "SELECT COUNT(*) FROM tracks_fts") ?? 0
        }
    }

    /// Direct access to the underlying queue for advanced diagnostics.
    func performRead<T: Sendable>(_ block: @Sendable (Database) throws -> T) async throws -> T {
        try await queue.read(block)
    }
}
