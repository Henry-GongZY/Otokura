import Foundation
import PanMusicCore
import XCTest
@testable import PanMusicCloud

final class SMBProviderTests: XCTestCase {
    private let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)

    private func makeAccount(urlString: String = "smb://nas.local/Music", username: String? = "admin") -> CloudAccount {
        CloudAccount(
            providerType: .smb,
            displayName: "Home NAS",
            serverURL: URL(string: urlString),
            username: username
        )
    }

    private func makeSeededClient() -> MockSMBClient {
        let flacPayload = Data("FLAC-AUDIO-PAYLOAD-0123456789".utf8)
        let chinesePayload = Data("无损音乐数据".utf8)
        let musicTree: [String: MockSMBClient.Node] = [
            "Albums": .init(isDirectory: true, data: Data(), modifiedAt: fixedDate),
            "Albums/01 Track.flac": .init(isDirectory: false, data: flacPayload, modifiedAt: fixedDate),
            "中文专辑": .init(isDirectory: true, data: Data(), modifiedAt: fixedDate),
            "中文专辑/夜曲.flac": .init(isDirectory: false, data: chinesePayload, modifiedAt: fixedDate),
            "README": .init(isDirectory: false, data: Data("notes".utf8), modifiedAt: fixedDate),
        ]
        let backupTree: [String: MockSMBClient.Node] = [
            "Archive.mp3": .init(isDirectory: false, data: Data("MP3DATA".utf8), modifiedAt: fixedDate),
        ]
        return MockSMBClient(
            shares: [
                SMBShareInfo(name: "Music", comment: "Hi-Res Audio"),
                SMBShareInfo(name: "Backup", comment: "Archive"),
            ],
            hiddenShares: [SMBShareInfo(name: "IPC$", comment: "IPC")],
            trees: ["Music": musicTree, "Backup": backupTree]
        )
    }

    // MARK: - Configuration & Keychain

    func testConfigurationParsesAccountURLAndShare() throws {
        let account = makeAccount(urlString: "smb://192.168.1.10:1445/Lossless", username: "listener")
        let config = try XCTUnwrap(SMBConfiguration(account: account, password: "secret", domain: "WORKGROUP"))

        XCTAssertEqual(config.host, "192.168.1.10")
        XCTAssertEqual(config.port, 1445)
        XCTAssertEqual(config.shareName, "Lossless")
        XCTAssertEqual(config.username, "listener")
        XCTAssertEqual(config.password, "secret")
        XCTAssertEqual(config.domain, "WORKGROUP")
        XCTAssertEqual(config.serverURL?.absoluteString, "smb://192.168.1.10:1445")
        XCTAssertEqual(config.shareURL?.absoluteString, "smb://192.168.1.10:1445/Lossless")
    }

    func testConfigurationRejectsNonSMBScheme() {
        let webdavAccount = CloudAccount(
            providerType: .webDAV,
            displayName: "DAV",
            serverURL: URL(string: "https://nas.local/dav")
        )
        XCTAssertNil(SMBConfiguration(account: webdavAccount))
    }

    func testProviderInitWithKeychainReadsStoredPassword() throws {
        let keychain = KeychainStore(storage: InMemoryKeychainStorage())
        let account = makeAccount(urlString: "smb://nas.local/Music", username: "admin")
        try keychain.save("s3cr3t", accountID: account.id, field: .password)

        let provider = try SMBProvider(
            account: account,
            keychain: keychain,
            domain: "HOME",
            requireEncryption: true
        )
        XCTAssertEqual(provider.configuration.host, "nas.local")
        XCTAssertEqual(provider.configuration.shareName, "Music")
        XCTAssertEqual(provider.configuration.password, "s3cr3t")
        XCTAssertEqual(provider.configuration.domain, "HOME")
        XCTAssertTrue(provider.configuration.requireEncryption)
    }

    // MARK: - Share-scoped operations

    func testConnectionConnectsEncryptedShareAndEchoes() async throws {
        let client = makeSeededClient()
        let account = makeAccount()
        let config = SMBConfiguration(host: "nas.local", shareName: "Music", username: "admin", requireEncryption: true)
        let provider = SMBProvider(account: account, configuration: config, client: client)

        try await provider.testConnection()

        let history = await client.connectionHistory
        let echoCount = await client.echoCount
        XCTAssertEqual(history, [.init(shareName: "Music", encrypted: true)])
        XCTAssertEqual(echoCount, 1)
    }

    func testListDirectoryHandlesChineseNamesAndExtensions() async throws {
        let client = makeSeededClient()
        let account = makeAccount()
        let config = SMBConfiguration(host: "nas.local", shareName: "Music")
        let provider = SMBProvider(account: account, configuration: config, client: client)

        let rootItems = try await provider.listDirectory(at: "/")
        XCTAssertEqual(rootItems.map(\.path), ["/Albums", "/README", "/中文专辑"])
        XCTAssertNil(rootItems.first(where: { $0.name == "Albums" })?.fileExtension)
        XCTAssertNil(rootItems.first(where: { $0.name == "README" })?.fileExtension)

        let chineseItems = try await provider.listDirectory(at: "/中文专辑")
        XCTAssertEqual(chineseItems.count, 1)
        XCTAssertEqual(chineseItems[0].path, "/中文专辑/夜曲.flac")
        XCTAssertEqual(chineseItems[0].fileExtension, "flac")
        XCTAssertEqual(chineseItems[0].fileSizeBytes, Int64(Data("无损音乐数据".utf8).count))
    }

    func testFileInfoAndRangeFetch() async throws {
        let client = makeSeededClient()
        let config = SMBConfiguration(host: "nas.local", shareName: "Music")
        let provider = SMBProvider(account: makeAccount(), configuration: config, client: client)

        let info = try await provider.fileInfo(at: "/Albums/01 Track.flac")
        XCTAssertEqual(info.path, "/Albums/01 Track.flac")
        XCTAssertEqual(info.sizeBytes, Int64("FLAC-AUDIO-PAYLOAD-0123456789".utf8.count))
        XCTAssertEqual(info.modificationDate, fixedDate)
        XCTAssertTrue(info.supportsByteRanges)

        let slice = try await provider.fetchBytes(at: "/Albums/01 Track.flac", byteRange: 5..<10)
        XCTAssertEqual(String(data: slice, encoding: .utf8), "AUDIO")

        let emptySlice = try await provider.fetchBytes(at: "/Albums/01 Track.flac", byteRange: 5..<5)
        XCTAssertTrue(emptySlice.isEmpty)

        let full = try await provider.fetchBytes(at: "/Albums/01 Track.flac", byteRange: nil)
        XCTAssertEqual(String(data: full, encoding: .utf8), "FLAC-AUDIO-PAYLOAD-0123456789")

        do {
            _ = try await provider.fetchBytes(at: "/Albums/01 Track.flac", byteRange: 0..<999)
            XCTFail("Expected rangeNotSatisfiable")
        } catch let error as CloudProviderError {
            XCTAssertEqual(error, .rangeNotSatisfiable(path: "/Albums/01 Track.flac", sizeBytes: info.sizeBytes))
        }
    }

    func testDownloadFileWritesPayloadToDisk() async throws {
        let client = makeSeededClient()
        let config = SMBConfiguration(host: "nas.local", shareName: "Music")
        let provider = SMBProvider(account: makeAccount(), configuration: config, client: client)

        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("panmusic-smb-\(UUID().uuidString)")
            .appendingPathComponent("song.flac")
        defer { try? FileManager.default.removeItem(at: dest.deletingLastPathComponent()) }

        try await provider.downloadFile(at: "/Albums/01 Track.flac", to: dest)
        let written = try Data(contentsOf: dest)
        XCTAssertEqual(String(data: written, encoding: .utf8), "FLAC-AUDIO-PAYLOAD-0123456789")
    }

    func testCreateMoveDeleteLifecycleAndTraversalGuard() async throws {
        let client = makeSeededClient()
        let config = SMBConfiguration(host: "nas.local", shareName: "Music")
        let provider = SMBProvider(account: makeAccount(), configuration: config, client: client)

        try await provider.createDirectory(at: "/Playlists")
        try await provider.moveItem(from: "/Albums/01 Track.flac", to: "/Playlists/Renamed.flac")

        let moved = try await provider.listDirectory(at: "/Playlists")
        XCTAssertEqual(moved.map(\.path), ["/Playlists/Renamed.flac"])

        try await provider.deleteItem(at: "/Playlists/Renamed.flac")
        let afterDelete = try await provider.listDirectory(at: "/Playlists")
        XCTAssertTrue(afterDelete.isEmpty)

        do {
            _ = try await provider.listDirectory(at: "/Albums/../../etc")
            XCTFail("Expected traversal rejection")
        } catch let error as CloudProviderError {
            if case .unsupportedOperation = error {
                // expected
            } else {
                XCTFail("Unexpected error: \(error)")
            }
        }
    }

    // MARK: - Host-scoped browsing & multi-share routing

    func testHostScopedMountEnumeratesSharesAndRoutesPaths() async throws {
        let client = makeSeededClient()
        let account = makeAccount(urlString: "smb://nas.local")
        let config = SMBConfiguration(host: "nas.local", shareName: "")
        let provider = SMBProvider(account: account, configuration: config, client: client)

        try await provider.testConnection()

        let shares = try await provider.listDirectory(at: "/")
        XCTAssertEqual(shares.map(\.path), ["/Backup", "/Music"])
        XCTAssertTrue(shares.allSatisfy(\.isDirectory))

        let backupFiles = try await provider.listDirectory(at: "/Backup")
        XCTAssertEqual(backupFiles.map(\.path), ["/Backup/Archive.mp3"])

        let bytes = try await provider.fetchBytes(at: "/Backup/Archive.mp3", byteRange: 0..<3)
        XCTAssertEqual(String(data: bytes, encoding: .utf8), "MP3")

        // Switching to another share reconnects automatically.
        let musicFiles = try await provider.listDirectory(at: "/Music/Albums")
        XCTAssertEqual(musicFiles.map(\.path), ["/Music/Albums/01 Track.flac"])

        do {
            try await provider.moveItem(from: "/Music/README", to: "/Backup/README")
            XCTFail("Expected cross-share move rejection")
        } catch let error as CloudProviderError {
            if case .unsupportedOperation = error {
                // expected
            } else {
                XCTFail("Unexpected error: \(error)")
            }
        }
    }

    // MARK: - Reconnect & error mapping

    func testDroppedConnectionReconnectsOnceAndSucceeds() async throws {
        let client = makeSeededClient()
        let config = SMBConfiguration(host: "nas.local", shareName: "Music")
        let provider = SMBProvider(account: makeAccount(), configuration: config, client: client)

        // Establish initial connection.
        _ = try await provider.listDirectory(at: "/")
        // Simulate server idle disconnect on next call.
        await client.setDropNextOperationError(POSIXError(.ENOTCONN))

        let items = try await provider.listDirectory(at: "/Albums")
        XCTAssertEqual(items.map(\.name), ["01 Track.flac"])
        let connects = await client.connectionHistory
        XCTAssertEqual(connects.count, 2)
    }

    func testErrorMappingCoversAuthNotFoundTimeoutAndCancel() async throws {
        let client = makeSeededClient()
        await client.setAuthError(POSIXError(.EACCES))
        let config = SMBConfiguration(host: "nas.local", shareName: "Music")
        let provider = SMBProvider(account: makeAccount(), configuration: config, client: client)

        do {
            try await provider.testConnection()
            XCTFail("Expected unauthorized")
        } catch let error as CloudProviderError {
            XCTAssertEqual(error, .unauthorized(provider: "SMB"))
        }

        XCTAssertEqual(SMBErrorMapper.map(POSIXError(.ENOENT), path: "/missing.mp3"), .notFound(path: "/missing.mp3"))
        XCTAssertEqual(SMBErrorMapper.map(POSIXError(.ETIMEDOUT)), .timedOut)
        XCTAssertEqual(SMBErrorMapper.map(POSIXError(.ECANCELED)), .cancelled)
        XCTAssertEqual(SMBErrorMapper.map(CancellationError()), .cancelled)
    }

    func testAMSMB2AdapterRejectsEmptyHostAndParsesAttributes() throws {
        let invalid = SMBConfiguration(host: "   ", shareName: "Music")
        XCTAssertThrowsError(try AMSMB2ClientAdapter(configuration: invalid))

        let attrs: [URLResourceKey: any Sendable] = [
            .nameKey: "Track.flac",
            .isDirectoryKey: false,
            .fileSizeKey: Int64(4096),
            .contentModificationDateKey: fixedDate,
        ]
        let entry = try XCTUnwrap(AMSMB2ClientAdapter.entry(from: attrs, parentRelativePath: "Albums"))
        XCTAssertEqual(entry.name, "Track.flac")
        XCTAssertEqual(entry.relativePath, "Albums/Track.flac")
        XCTAssertFalse(entry.isDirectory)
        XCTAssertEqual(entry.fileSizeBytes, 4096)
        XCTAssertEqual(entry.modifiedAt, fixedDate)
    }
}
