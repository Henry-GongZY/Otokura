import Foundation
import GRDB
import PanMusicCore

/// SQLite row of the `download_tasks` table.
struct DownloadTaskRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "download_tasks"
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
    var trackID: UUID?
    var cloudAccountID: UUID
    var remotePath: String
    var fileName: String
    var destinationFilePath: String?
    var state: String
    var downloadedBytes: Int64
    var totalBytes: Int64?
    var errorMessage: String?
    var createdAt: Date
    var updatedAt: Date

    init(model: DownloadTask) {
        id = model.id
        trackID = model.trackID
        cloudAccountID = model.cloudAccountID
        remotePath = model.remotePath
        fileName = model.fileName
        destinationFilePath = model.destinationFilePath
        state = model.state.rawValue
        downloadedBytes = model.downloadedBytes
        totalBytes = model.totalBytes
        errorMessage = model.errorMessage
        createdAt = model.createdAt
        updatedAt = model.updatedAt
    }

    var model: DownloadTask {
        DownloadTask(
            id: id,
            trackID: trackID,
            cloudAccountID: cloudAccountID,
            remotePath: remotePath,
            fileName: fileName,
            destinationFilePath: destinationFilePath,
            state: DownloadState(rawValue: state) ?? .failed,
            downloadedBytes: downloadedBytes,
            totalBytes: totalBytes,
            errorMessage: errorMessage,
            createdAt: createdAt,
            updatedAt: updatedAt)
    }
}
