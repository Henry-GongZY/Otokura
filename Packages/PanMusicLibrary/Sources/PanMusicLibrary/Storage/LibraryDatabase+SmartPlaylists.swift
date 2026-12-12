import Foundation
import GRDB
import PanMusicCore

// MARK: - Smart playlist SQL evaluation

extension LibraryDatabase {
    /// Creates a smart playlist by serializing `rule` into `smartRuleJSON`.
    public func createSmartPlaylist(name: String, rule: SmartPlaylistRule) async throws -> Playlist {
        let json = try rule.encodedJSON()
        return try await createSmartPlaylist(name: name, ruleJSON: json)
    }

    /// Evaluates `rule` against the `tracks` table using parameterized SQLite queries.
    public func fetchSmartPlaylistTracks(
        rule: SmartPlaylistRule,
        now: Date = Date()
    ) async throws -> [Track] {
        let compiled = SmartPlaylistSQLBuilder.build(rule: rule, now: now)
        return try await queue.read { database in
            try SQLRequest<TrackRecord>(sql: compiled.sql, arguments: compiled.arguments)
                .fetchAll(database)
                .map { $0.model }
        }
    }
}

extension GRDBLibraryRepository {
    /// Creates a smart playlist with a typed `SmartPlaylistRule`.
    public func createSmartPlaylist(name: String, rule: SmartPlaylistRule) async throws -> Playlist {
        try await database.createSmartPlaylist(name: name, rule: rule)
    }

    /// Evaluates `rule` directly against the library database.
    public func smartPlaylistTracks(
        rule: SmartPlaylistRule,
        now: Date = Date()
    ) async throws -> [Track] {
        try await database.fetchSmartPlaylistTracks(rule: rule, now: now)
    }
}

/// Compiles `SmartPlaylistRule` into a parameterized SQLite `SELECT` statement.
enum SmartPlaylistSQLBuilder {
    struct CompiledQuery {
        let sql: String
        let arguments: StatementArguments
    }

    private static let losslessFormats: [String] = AudioFormat.allCases
        .filter(\.isLossless)
        .map(\.rawValue)

    static func build(rule: SmartPlaylistRule, now: Date) -> CompiledQuery {
        var clauses: [String] = []
        var values: [any DatabaseValueConvertible] = []

        for condition in rule.conditions {
            let fragment = compile(condition: condition, now: now)
            clauses.append(fragment.clause)
            values.append(contentsOf: fragment.values)
        }

        var sql = "SELECT * FROM tracks"
        if !clauses.isEmpty {
            let joiner = rule.matchMode == .all ? " AND " : " OR "
            sql += " WHERE " + clauses.map { "(\($0))" }.joined(separator: joiner)
        }
        sql += " ORDER BY \(orderByClause(for: rule.sortOrder))"
        if let limit = rule.limit, limit > 0 {
            sql += " LIMIT ?"
            values.append(limit)
        }
        return CompiledQuery(sql: sql, arguments: StatementArguments(values))
    }

    private static func compile(
        condition: SmartPlaylistRule.Condition,
        now: Date
    ) -> (clause: String, values: [any DatabaseValueConvertible]) {
        if let fragment = compileQualityAndStorage(condition: condition) {
            return fragment
        }
        return compilePlaybackAndMetadata(condition: condition, now: now)
    }

    private static func compileQualityAndStorage(
        condition: SmartPlaylistRule.Condition
    ) -> (clause: String, values: [any DatabaseValueConvertible])? {
        switch condition {
        case .losslessOnly:
            return inClause(column: "qualityFormat", values: losslessFormats)
        case .hiResOnly:
            let lossless = inClause(column: "qualityFormat", values: losslessFormats)
            let clause = "\(lossless.clause) AND (COALESCE(qualitySampleRateHz, 0) > 48000 "
                + "OR COALESCE(qualityBitDepth, 0) >= 24)"
            return (clause, lossless.values)
        case .cachedOfflineOnly:
            return ("filePath IS NOT NULL AND filePath != ''", [])
        case .cloudOnly:
            return ("cloudAccountID IS NOT NULL", [])
        case .hasResumePosition:
            return ("resumePositionSeconds IS NOT NULL AND resumePositionSeconds > 0", [])
        case .formatIn(let formats):
            return inClause(column: "qualityFormat", values: formats.map(\.rawValue))
        default:
            return nil
        }
    }

    private static func compilePlaybackAndMetadata(
        condition: SmartPlaylistRule.Condition,
        now: Date
    ) -> (clause: String, values: [any DatabaseValueConvertible]) {
        switch condition {
        case .isFavorite(let expected):
            return ("isFavorite = ?", [expected])
        case .minPlayCount(let count):
            return ("playCount >= ?", [count])
        case .maxPlayCount(let count):
            return ("playCount <= ?", [count])
        case .minDurationSeconds(let seconds):
            return ("COALESCE(durationSeconds, 0) >= ?", [seconds])
        case .maxDurationSeconds(let seconds):
            return ("durationSeconds IS NOT NULL AND durationSeconds <= ?", [seconds])
        case .genreEquals(let genre):
            return ("genre COLLATE NOCASE = ?", [genre])
        case .artistContains(let substring):
            return ("COALESCE(artist, '') LIKE ? ESCAPE '\\'", ["%\(escapeLike(substring))%"])
        case .addedWithinDays(let days):
            let cutoff = now.addingTimeInterval(-Double(max(days, 0)) * 86_400).timeIntervalSince1970
            return ("addedAt >= ?", [cutoff])
        case .playedWithinDays(let days):
            let cutoff = now.addingTimeInterval(-Double(max(days, 0)) * 86_400).timeIntervalSince1970
            return ("lastPlayedAt IS NOT NULL AND lastPlayedAt >= ?", [cutoff])
        default:
            return ("1 = 1", [])
        }
    }

    private static func inClause(
        column: String,
        values: [String]
    ) -> (clause: String, values: [any DatabaseValueConvertible]) {
        guard !values.isEmpty else {
            return ("1 = 0", [])
        }
        let placeholders = Array(repeating: "?", count: values.count).joined(separator: ", ")
        return ("\(column) IN (\(placeholders))", values)
    }

    private static func orderByClause(for sortOrder: SmartPlaylistRule.SortOrder) -> String {
        switch sortOrder {
        case .mostPlayed:
            return "playCount DESC, COALESCE(lastPlayedAt, 0) DESC, title COLLATE NOCASE ASC"
        case .recentlyPlayed:
            return "COALESCE(lastPlayedAt, 0) DESC, addedAt DESC, title COLLATE NOCASE ASC"
        case .recentlyAdded:
            return "addedAt DESC, title COLLATE NOCASE ASC"
        case .titleAscending:
            return "title COLLATE NOCASE ASC, id ASC"
        case .durationDescending:
            return "COALESCE(durationSeconds, 0) DESC, title COLLATE NOCASE ASC"
        case .highestQuality:
            return "COALESCE(qualityBitDepth, 0) DESC, COALESCE(qualitySampleRateHz, 0) DESC, "
                + "COALESCE(qualityBitrateKbps, 0) DESC, title COLLATE NOCASE ASC"
        }
    }

    private static func escapeLike(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }
}
