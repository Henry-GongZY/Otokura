import Foundation
import GRDB
import PanMusicCore

/// SQLite row of the `cloud_accounts` table. Only non-secret connection
/// metadata is persisted here; credentials live in the Keychain.
struct CloudAccountRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "cloud_accounts"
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
    var providerType: String
    var displayName: String
    var serverURL: String?
    var username: String?
    var clientID: String?
    var createdAt: Date

    init(model: CloudAccount) {
        id = model.id
        providerType = model.providerType.rawValue
        displayName = model.displayName
        serverURL = model.serverURL?.absoluteString
        username = model.username
        clientID = model.clientID
        createdAt = model.createdAt
    }

    var model: CloudAccount {
        CloudAccount(
            id: id,
            providerType: CloudProviderType(rawValue: providerType) ?? .localFiles,
            displayName: displayName,
            serverURL: serverURL.flatMap(URL.init(string:)),
            username: username,
            clientID: clientID,
            createdAt: createdAt)
    }
}
