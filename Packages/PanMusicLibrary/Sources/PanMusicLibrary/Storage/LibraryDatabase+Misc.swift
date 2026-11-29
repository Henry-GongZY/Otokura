import Foundation
import GRDB
import PanMusicCore

// MARK: - Play history / download tasks / cloud accounts / EQ presets

extension LibraryDatabase {
    /// Most recent play history entries.
    public func fetchPlayHistory(limit: Int) async throws -> [PlayHistoryEntry] {
        try await queue.read { database in
            try PlayHistoryRecord
                .order(Column("playedAt").desc, Column("id").desc)
                .limit(limit)
                .fetchAll(database)
                .map { $0.model }
        }
    }

    /// Inserts or updates a download task row.
    public func upsertDownloadTask(_ task: DownloadTask) async throws {
        try await queue.write { database in
            try DownloadTaskRecord(model: task).upsert(database)
        }
    }

    /// Fetches every download task, newest first.
    public func fetchDownloadTasks() async throws -> [DownloadTask] {
        try await queue.read { database in
            try DownloadTaskRecord
                .order(Column("createdAt").desc, Column("id").desc)
                .fetchAll(database)
                .map { $0.model }
        }
    }

    /// Fetches one download task by identifier.
    public func fetchDownloadTask(id: UUID) async throws -> DownloadTask? {
        try await queue.read { database in
            try DownloadTaskRecord
                .filter(Column("id") == id.uuidString)
                .fetchOne(database)?
                .model
        }
    }

    /// Deletes a finished or cancelled download task row.
    @discardableResult
    public func deleteDownloadTask(id: UUID) async throws -> Bool {
        try await queue.write { database in
            try DownloadTaskRecord
                .filter(Column("id") == id.uuidString)
                .deleteAll(database) > 0
        }
    }

    /// Inserts or updates a mounted cloud account.
    public func upsertCloudAccount(_ account: CloudAccount) async throws {
        try await queue.write { database in
            try CloudAccountRecord(model: account).upsert(database)
        }
    }

    /// Fetches every mounted account, newest first.
    public func fetchCloudAccounts() async throws -> [CloudAccount] {
        try await queue.read { database in
            try CloudAccountRecord
                .order(Column("createdAt").desc, Column("id").desc)
                .fetchAll(database)
                .map { $0.model }
        }
    }

    /// Deletes a mounted account and unlinks its tracks (tracks are kept).
    @discardableResult
    public func deleteCloudAccount(id: UUID) async throws -> Bool {
        try await queue.write { database in
            try database.execute(
                sql: "UPDATE tracks SET cloudAccountID = NULL WHERE cloudAccountID = ?",
                arguments: [id.uuidString])
            let deleted = try CloudAccountRecord
                .filter(Column("id") == id.uuidString)
                .deleteAll(database)
            return deleted > 0
        }
    }

    /// Inserts or updates a user EQ preset.
    public func upsertEQPreset(_ preset: EQPreset) async throws {
        let record = try EQPresetRecord(model: preset)
        try await queue.write { database in
            try record.upsert(database)
        }
    }

    /// Built-in presets first, then user presets alphabetically.
    public func fetchEQPresets() async throws -> [EQPreset] {
        try await queue.read { database in
            try EQPresetRecord
                .order(sql: "isBuiltIn DESC, name COLLATE NOCASE ASC")
                .fetchAll(database)
                .compactMap { $0.model }
        }
    }

    /// Deletes a user EQ preset; built-in presets cannot be deleted.
    @discardableResult
    public func deleteEQPreset(id: UUID) async throws -> Bool {
        try await queue.write { database in
            try EQPresetRecord
                .filter(Column("id") == id.uuidString && Column("isBuiltIn") == false)
                .deleteAll(database) > 0
        }
    }
}
