import Foundation
import PanMusicCore

/// Declarative rule payload stored as JSON in `Playlist.smartRuleJSON`.
///
/// Evaluated directly into parameterized SQLite queries by `LibraryDatabase`.
public struct SmartPlaylistRule: Codable, Hashable, Sendable {
    /// How multiple conditions are combined.
    public enum MatchMode: String, Codable, Hashable, Sendable {
        case all
        case any
    }

    /// Individual filter predicate over columns in the `tracks` table.
    public enum Condition: Codable, Hashable, Sendable {
        case isFavorite(Bool)
        case minPlayCount(Int)
        case maxPlayCount(Int)
        case losslessOnly
        case hiResOnly
        case cachedOfflineOnly
        case cloudOnly
        case hasResumePosition
        case minDurationSeconds(Double)
        case maxDurationSeconds(Double)
        case genreEquals(String)
        case artistContains(String)
        case addedWithinDays(Int)
        case playedWithinDays(Int)
        case formatIn([AudioFormat])
    }

    /// Output ordering for smart playlist tracks.
    public enum SortOrder: String, Codable, Hashable, Sendable {
        case mostPlayed
        case recentlyPlayed
        case recentlyAdded
        case titleAscending
        case durationDescending
        case highestQuality
    }

    public var matchMode: MatchMode
    public var conditions: [Condition]
    public var sortOrder: SortOrder
    public var limit: Int?

    public init(
        matchMode: MatchMode = .all,
        conditions: [Condition],
        sortOrder: SortOrder = .recentlyAdded,
        limit: Int? = nil
    ) {
        self.matchMode = matchMode
        self.conditions = conditions
        self.sortOrder = sortOrder
        self.limit = limit
    }

    // MARK: - JSON serialization

    /// Serializes this rule to a compact UTF-8 JSON string for `Playlist.smartRuleJSON`.
    public func encodedJSON() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(self)
        guard let json = String(data: data, encoding: .utf8) else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(codingPath: [], debugDescription: "Invalid UTF-8 JSON")
            )
        }
        return json
    }

    /// Decodes a `SmartPlaylistRule` from `Playlist.smartRuleJSON`.
    public static func decode(from json: String) throws -> SmartPlaylistRule {
        let data = Data(json.utf8)
        return try JSONDecoder().decode(SmartPlaylistRule.self, from: data)
    }

    // MARK: - Built-in presets

    /// Tracks played at least once, ranked by play count ("最近常听").
    public static func mostPlayed(limit: Int = 50) -> SmartPlaylistRule {
        SmartPlaylistRule(
            matchMode: .all,
            conditions: [.minPlayCount(1)],
            sortOrder: .mostPlayed,
            limit: limit
        )
    }

    /// Tracks played within the last `days` days, most recent first.
    public static func recentlyPlayed(days: Int = 30, limit: Int = 50) -> SmartPlaylistRule {
        SmartPlaylistRule(
            matchMode: .all,
            conditions: [.playedWithinDays(days)],
            sortOrder: .recentlyPlayed,
            limit: limit
        )
    }

    /// Lossless tracks ("高音质"), ordered by bit depth and sample rate.
    public static func highQuality(limit: Int? = nil) -> SmartPlaylistRule {
        SmartPlaylistRule(
            matchMode: .all,
            conditions: [.losslessOnly],
            sortOrder: .highestQuality,
            limit: limit
        )
    }

    /// Hi-Res lossless tracks (>48kHz or >=24-bit).
    public static func hiRes(limit: Int? = nil) -> SmartPlaylistRule {
        SmartPlaylistRule(
            matchMode: .all,
            conditions: [.hiResOnly],
            sortOrder: .highestQuality,
            limit: limit
        )
    }

    /// Tracks stored locally or downloaded offline ("已缓存").
    public static func cachedOffline(limit: Int? = nil) -> SmartPlaylistRule {
        SmartPlaylistRule(
            matchMode: .all,
            conditions: [.cachedOfflineOnly],
            sortOrder: .recentlyAdded,
            limit: limit
        )
    }

    /// Long-form audiobooks/podcasts that currently have a saved resume position.
    public static func inProgressAudiobooks(minDurationSeconds: Double = 600) -> SmartPlaylistRule {
        SmartPlaylistRule(
            matchMode: .all,
            conditions: [.hasResumePosition, .minDurationSeconds(minDurationSeconds)],
            sortOrder: .recentlyPlayed
        )
    }
}
