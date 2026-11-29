import Foundation
import GRDB
import PanMusicCore

/// SQLite row of the `play_history` ledger.
struct PlayHistoryRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "play_history"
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
    var trackID: UUID
    var playedAt: Date

    init(id: UUID = UUID(), trackID: UUID, playedAt: Date) {
        self.id = id
        self.trackID = trackID
        self.playedAt = playedAt
    }

    var model: PlayHistoryEntry {
        PlayHistoryEntry(id: id, trackID: trackID, playedAt: playedAt)
    }
}
