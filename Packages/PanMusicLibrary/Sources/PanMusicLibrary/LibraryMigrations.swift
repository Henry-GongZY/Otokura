import Foundation
import GRDB
import PanMusicCore

/// Schema migrations for the PanMusic library database.
enum LibraryMigrations {
    /// Builds the full migration chain; append later steps at the bottom.
    static func migrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("001-initial-schema") { database in
            try createTracks(database)
            try createPlaylists(database)
            try createCloudAccounts(database)
            try createDownloadTasks(database)
            try createPlayHistory(database)
            try createEQPresets(database)
            try createTracksFullTextIndex(database)
        }

        migrator.registerMigration("002-performance-indexes") { database in
            try database.execute(sql: """
                CREATE INDEX IF NOT EXISTS idx_tracks_title_id
                ON tracks(title COLLATE NOCASE, id)
                """)
            try database.create(
                index: "idx_tracks_favorite_title",
                on: "tracks",
                columns: ["isFavorite", "title", "id"],
                ifNotExists: true
            )
            try database.create(
                index: "idx_tracks_album_artist",
                on: "tracks",
                columns: ["album", "artist"],
                ifNotExists: true
            )
        }

        return migrator
    }

    private static func createTracks(_ database: Database) throws {
        try database.create(table: "tracks") { table in
            table.primaryKey("id", .text)
            table.column("title", .text).notNull()
            table.column("artist", .text)
            table.column("albumArtist", .text)
            table.column("album", .text)
            table.column("genre", .text)
            table.column("trackNumber", .integer)
            table.column("discNumber", .integer)
            table.column("year", .integer)
            table.column("durationSeconds", .double)
            table.column("qualityFormat", .text)
            table.column("qualitySampleRateHz", .integer)
            table.column("qualityBitDepth", .integer)
            table.column("qualityBitrateKbps", .integer)
            table.column("qualityChannelCount", .integer)
            table.column("fileName", .text).notNull()
            table.column("filePath", .text)
            table.column("fileSizeBytes", .integer)
            table.column("cloudAccountID", .text)
            table.column("cloudPath", .text)
            table.column("artworkHash", .text)
            table.column("lrcFilePath", .text)
            table.column("isFavorite", .boolean).notNull().defaults(to: false)
            table.column("playCount", .integer).notNull().defaults(to: 0)
            table.column("resumePositionSeconds", .double)
            table.column("addedAt", .datetime).notNull()
            table.column("lastPlayedAt", .datetime)
        }
        try database.create(indexOn: "tracks", columns: ["artist"])
        try database.create(indexOn: "tracks", columns: ["album"])
        try database.create(indexOn: "tracks", columns: ["genre"])
        try database.create(indexOn: "tracks", columns: ["addedAt"])
        try database.create(indexOn: "tracks", columns: ["lastPlayedAt"])
        try database.create(indexOn: "tracks", columns: ["cloudAccountID"])
    }

    private static func createPlaylists(_ database: Database) throws {
        try database.create(table: "playlists") { table in
            table.primaryKey("id", .text)
            table.column("name", .text).notNull()
            table.column("isSmart", .boolean).notNull().defaults(to: false)
            table.column("smartRuleJSON", .text)
            table.column("createdAt", .datetime).notNull()
            table.column("updatedAt", .datetime).notNull()
        }
        try database.create(table: "playlist_tracks") { table in
            table.column("playlistID", .text).notNull().references("playlists", onDelete: .cascade)
            table.column("trackID", .text).notNull().references("tracks", onDelete: .cascade)
            table.column("position", .integer).notNull()
            table.primaryKey(["playlistID", "trackID"])
        }
        try database.create(indexOn: "playlist_tracks", columns: ["playlistID"])
    }

    private static func createCloudAccounts(_ database: Database) throws {
        try database.create(table: "cloud_accounts") { table in
            table.primaryKey("id", .text)
            table.column("providerType", .text).notNull()
            table.column("displayName", .text).notNull()
            table.column("serverURL", .text)
            table.column("username", .text)
            table.column("clientID", .text)
            table.column("createdAt", .datetime).notNull()
        }
    }

    private static func createDownloadTasks(_ database: Database) throws {
        try database.create(table: "download_tasks") { table in
            table.primaryKey("id", .text)
            table.column("trackID", .text)
            table.column("cloudAccountID", .text).notNull()
            table.column("remotePath", .text).notNull()
            table.column("fileName", .text).notNull()
            table.column("destinationFilePath", .text)
            table.column("state", .text).notNull().defaults(to: DownloadState.pending.rawValue)
            table.column("downloadedBytes", .integer).notNull().defaults(to: 0)
            table.column("totalBytes", .integer)
            table.column("errorMessage", .text)
            table.column("createdAt", .datetime).notNull()
            table.column("updatedAt", .datetime).notNull()
        }
        try database.create(indexOn: "download_tasks", columns: ["state"])
    }

    private static func createPlayHistory(_ database: Database) throws {
        try database.create(table: "play_history") { table in
            table.primaryKey("id", .text)
            table.column("trackID", .text).notNull().references("tracks", onDelete: .cascade)
            table.column("playedAt", .datetime).notNull()
        }
        try database.create(indexOn: "play_history", columns: ["playedAt"])
    }

    private static func createEQPresets(_ database: Database) throws {
        try database.create(table: "eq_presets") { table in
            table.primaryKey("id", .text)
            table.column("name", .text).notNull()
            table.column("gainsJSON", .text).notNull()
            table.column("isBuiltIn", .boolean).notNull().defaults(to: false)
        }
    }

    /// FTS5 full-text index over searchable track columns; `synchronize`
    /// installs the insert/update/delete triggers that keep it in sync.
    private static func createTracksFullTextIndex(_ database: Database) throws {
        try database.create(virtualTable: "tracks_fts", using: FTS5()) { table in
            table.column("title")
            table.column("artist")
            table.column("album")
            table.column("genre")
            table.synchronize(withTable: "tracks")
        }
    }
}
