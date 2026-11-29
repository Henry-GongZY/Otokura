import Foundation
import GRDB
import PanMusicCore

/// SQLite row of the `eq_presets` table; gains are stored as a JSON array.
struct EQPresetRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "eq_presets"
    static func databaseUUIDEncodingStrategy(for column: String) -> DatabaseUUIDEncodingStrategy {
        .uppercaseString
    }

    var id: UUID
    var name: String
    var gainsJSON: String
    var isBuiltIn: Bool

    init(model: EQPreset) throws {
        id = model.id
        name = model.name
        let data = try JSONEncoder().encode(model.gains)
        gainsJSON = String(data: data, encoding: .utf8) ?? "[]"
        isBuiltIn = model.isBuiltIn
    }

    /// Decodes the stored row; `nil` when the gain payload is malformed.
    var model: EQPreset? {
        guard let data = gainsJSON.data(using: .utf8),
              let gains = try? JSONDecoder().decode([Float].self, from: data) else { return nil }
        return try? EQPreset(id: id, name: name, gains: gains, isBuiltIn: isBuiltIn)
    }
}
