import Foundation
import GRDB

/// SQLite-backed storage engine for the PanMusic library.
///
/// `DatabaseQueue` provides the required safe synchronization; all mutating
/// and reading work goes through queued transactions, so instances are safe
/// to share across concurrency domains.
public final class LibraryDatabase: Sendable {
    /// Internal so module extensions can run queries; hidden from other modules.
    let queue: DatabaseQueue
    private static let migrator = LibraryMigrations.migrator()

    /// Opens (and migrates) the library database.
    /// - Parameters:
    ///   - inMemory: When `true`, uses a transient in-memory database.
    ///   - databaseURL: File URL of the SQLite database; defaults to the
    ///     standard Application Support location.
    public init(inMemory: Bool = false, databaseURL: URL? = nil) throws {
        if inMemory {
            queue = try DatabaseQueue()
        } else {
            let url = databaseURL ?? Self.defaultDatabaseURL()
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            queue = try DatabaseQueue(path: url.path)
        }
        try Self.migrator.migrate(queue)
    }

    /// Standard on-disk location: `<Application Support>/PanMusic/library.sqlite`.
    public static func defaultDatabaseURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support
            .appendingPathComponent("PanMusic", isDirectory: true)
            .appendingPathComponent("library.sqlite")
    }
}
