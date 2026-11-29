import XCTest
@testable import PanMusicLibrary

final class LibraryMigrationTests: XCTestCase {
    func testInMemoryDatabaseMigratesAllTables() throws {
        let database = try LibraryDatabase(inMemory: true)
        let tables = try database.tableNames()
        for expected in ["tracks", "playlists", "playlist_tracks", "cloud_accounts",
                         "download_tasks", "play_history", "eq_presets", "tracks_fts"] {
            XCTAssertTrue(tables.contains(expected), "Missing table \(expected)")
        }
    }

    func testFullTextSyncTriggersAreInstalled() throws {
        let database = try LibraryDatabase(inMemory: true)
        let triggers = try database.triggerNames()
        for suffix in ["_ai", "_au", "_ad"] {
            XCTAssertTrue(triggers.contains { $0.hasPrefix("__tracks_fts") && $0.hasSuffix(suffix) },
                          "Missing sync trigger \(suffix)")
        }
    }

    func testMigrationIsIdempotentAcrossReopens() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("panmusic-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }

        _ = try LibraryDatabase(inMemory: false, databaseURL: url)
        _ = try LibraryDatabase(inMemory: false, databaseURL: url)
        let third = try LibraryDatabase(inMemory: false, databaseURL: url)
        XCTAssertEqual(try third.trackCount(), 0)
    }
}
