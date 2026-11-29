import Foundation
import GRDB
import PanMusicCore

/// SQLite row of the `playlists` table.
struct PlaylistRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "playlists"
    static func databaseDateEncodingStrategy(for column: String) -> DatabaseDateEncodingStrategy {
        .timeIntervalSince1970
    }
    static func databaseDateDecodingStrategy(for column: String) -> DatabaseDateDecodingStrategy {
        .timeIntervalSince1970
    }
    static func databaseUUIDEncodingStrategy(for column: String) -> DatabaseUUIDEncodingStrategy {
        .uppercaseString
    }

    var id: UUID
    var name: String
    var isSmart: Bool
    var smartRuleJSON: String?
    var createdAt: Date
    var updatedAt: Date

    init(model: Playlist) {
        id = model.id
        name = model.name
        isSmart = model.isSmart
        smartRuleJSON = model.smartRuleJSON
        createdAt = model.createdAt
        updatedAt = model.updatedAt
    }

    var model: Playlist {
        Playlist(
            id: id,
            name: name,
            isSmart: isSmart,
            smartRuleJSON: smartRuleJSON,
            createdAt: createdAt,
            updatedAt: updatedAt)
    }
}

/// SQLite row of the `playlist_tracks` join table (ordered membership).
struct PlaylistTrackRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "playlist_tracks"
    static func databaseUUIDEncodingStrategy(for column: String) -> DatabaseUUIDEncodingStrategy {
        .uppercaseString
    }

    var playlistID: UUID
    var trackID: UUID
    var position: Int
}
