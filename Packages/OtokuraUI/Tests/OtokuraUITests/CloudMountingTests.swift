import Foundation
import OtokuraCloud
import OtokuraCore
import XCTest
@testable import OtokuraUI

private final class StubOAuthConnector: CloudOAuthConnecting, @unchecked Sendable {
    private let lock = NSLock()
    let rootURL: URL
    var lastRequest: OAuthMountRequest?
    var restoreCount = 0

    init(rootURL: URL) {
        self.rootURL = rootURL
    }

    func connect(request: OAuthMountRequest, keychain: KeychainStore) async throws -> any CloudProviderProtocol {
        lock.withLock {
            lastRequest = request
        }
        try keychain.save("stub-access", accountID: request.account.id, field: .accessToken)
        return LocalFilesProvider(account: request.account, baseURL: rootURL)
    }

    func restore(account: CloudAccount, redirectURI: URL, keychain: KeychainStore) -> (any CloudProviderProtocol)? {
        guard let clientID = account.clientID, !clientID.isEmpty else { return nil }
        lock.withLock {
            restoreCount += 1
        }
        return LocalFilesProvider(account: account, baseURL: rootURL)
    }
}

private final class StubSMBBuilder: SMBProviderBuilding, @unchecked Sendable {
    private let lock = NSLock()
    let rootURL: URL
    var lastConfiguration: SMBConfiguration?

    init(rootURL: URL) {
        self.rootURL = rootURL
    }

    func makeProvider(account: CloudAccount, configuration: SMBConfiguration) throws -> any CloudProviderProtocol {
        lock.withLock {
            lastConfiguration = configuration
        }
        return LocalFilesProvider(account: account, baseURL: rootURL)
    }

    func restoreProvider(account: CloudAccount, keychain: KeychainStore) throws -> any CloudProviderProtocol {
        LocalFilesProvider(account: account, baseURL: rootURL)
    }
}

private final class FakeBonjourBrowser: SMBBonjourBrowserProtocol, @unchecked Sendable {
    func startBrowsing(
        onUpdate: @Sendable @escaping ([DiscoveredSMBServer]) -> Void,
        onError: @Sendable @escaping (any Error) -> Void
    ) {
        onUpdate([DiscoveredSMBServer(name: "Synology-NAS", host: "192.168.1.50", port: 445)])
    }

    func stopBrowsing() {}

    func resolve(server: DiscoveredSMBServer, timeout: Duration) async throws -> DiscoveredSMBServer {
        var resolved = server
        resolved.host = resolved.host ?? "192.168.1.50"
        return resolved
    }
}

@MainActor
final class CloudMountingTests: XCTestCase {
    private var tempDir: URL!
    private var oauthRoot: URL!
    private var smbRoot: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cloud-mounting-\(UUID().uuidString)", isDirectory: true)
        oauthRoot = tempDir.appendingPathComponent("oauth", isDirectory: true)
        smbRoot = tempDir.appendingPathComponent("smb", isDirectory: true)
        try FileManager.default.createDirectory(at: oauthRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: smbRoot, withIntermediateDirectories: true)
        try Data("flac-bytes".utf8).write(to: oauthRoot.appendingPathComponent("song.flac"))
        try Data("mp3-bytes".utf8).write(to: smbRoot.appendingPathComponent("nas.mp3"))

        suiteName = "otokura.test.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDownWithError() throws {
        if let suiteName {
            defaults?.removePersistentDomain(forName: suiteName)
        }
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testMountCatalogCoversAllSupportedProviders() {
        let types = Set(CloudMountKind.allCases.map(\.providerType))
        XCTAssertEqual(types, Set(CloudProviderType.allCases))
    }

    func testOAuthConnectsGoogleDriveOneDriveAndDropbox() async throws {
        let appModel = try AppModelFactory.makeInMemory()
        let keychain = KeychainStore(storage: InMemoryKeychainStorage())
        let connector = StubOAuthConnector(rootURL: oauthRoot)
        let viewModel = CloudBrowserViewModel(
            appModel: appModel,
            keychain: keychain,
            oauthConnector: connector,
            bookmarkStore: DirectoryBookmarkStore(fileURL: tempDir.appendingPathComponent("bookmarks.json")),
            userDefaults: defaults)

        for (index, kind) in CloudMountKind.cloudDrives.enumerated() {
            viewModel.prepareOAuthForm(for: kind.providerType)
            viewModel.oauthClientID = "client-\(kind.rawValue)"
            viewModel.oauthDisplayName = "My \(kind.displayName)"

            let connected = await viewModel.addOAuthAccount(kind.providerType)
            XCTAssertTrue(connected, "Expected OAuth mount to succeed for \(kind.rawValue)")
            XCTAssertEqual(viewModel.accounts.count, index + 1)
            XCTAssertEqual(viewModel.items.map(\.name), ["song.flac"])

            viewModel.prepareOAuthForm(for: kind.providerType)
            XCTAssertEqual(viewModel.oauthClientID, "client-\(kind.rawValue)")
        }

        XCTAssertEqual(appModel.mountedProviders.count, CloudMountKind.cloudDrives.count)
        let scanned = await viewModel.scanCurrentAccountToLibrary()
        XCTAssertEqual(scanned?.added, 1)
        let libraryTracks = try await appModel.repository.allTracks()
        XCTAssertEqual(libraryTracks.map(\.title), ["song"])
    }

    func testOAuthRejectsMissingClientIDAndInvalidRedirectURI() async throws {
        let appModel = try AppModelFactory.makeInMemory()
        let viewModel = CloudBrowserViewModel(
            appModel: appModel,
            keychain: KeychainStore(storage: InMemoryKeychainStorage()),
            oauthConnector: StubOAuthConnector(rootURL: oauthRoot),
            bookmarkStore: DirectoryBookmarkStore(fileURL: tempDir.appendingPathComponent("bookmarks.json")),
            userDefaults: defaults)

        viewModel.prepareOAuthForm(for: .googleDrive)
        viewModel.oauthClientID = "   "
        let missingClientResult = await viewModel.addOAuthAccount(.googleDrive)
        XCTAssertFalse(missingClientResult)
        XCTAssertNotNil(viewModel.statusMessage)

        viewModel.oauthClientID = "valid-client"
        viewModel.oauthRedirectURI = "not a redirect"
        let badRedirectResult = await viewModel.addOAuthAccount(.googleDrive)
        XCTAssertFalse(badRedirectResult)
        XCTAssertNotNil(viewModel.statusMessage)
    }

    func testSMBBonjourDiscoveryConnectsAndPersistsCredentials() async throws {
        let appModel = try AppModelFactory.makeInMemory()
        let keychain = KeychainStore(storage: InMemoryKeychainStorage())
        let smbBuilder = StubSMBBuilder(rootURL: smbRoot)
        let discovery = SMBBonjourDiscovery(browser: FakeBonjourBrowser())
        let viewModel = CloudBrowserViewModel(
            appModel: appModel,
            keychain: keychain,
            smbDiscovery: discovery,
            smbBuilder: smbBuilder,
            bookmarkStore: DirectoryBookmarkStore(fileURL: tempDir.appendingPathComponent("bookmarks.json")),
            userDefaults: defaults)

        viewModel.startSMBDiscovery()
        for _ in 0..<20 where viewModel.discoveredSMBServers.isEmpty {
            try? await Task.sleep(for: .milliseconds(15))
        }
        XCTAssertEqual(viewModel.discoveredSMBServers.map(\.name), ["Synology-NAS"])

        let firstServer = try XCTUnwrap(viewModel.discoveredSMBServers.first)
        await viewModel.selectDiscoveredSMB(firstServer)
        XCTAssertEqual(viewModel.smbName, "Synology-NAS")
        XCTAssertEqual(viewModel.smbHost, "192.168.1.50")

        viewModel.smbShareName = "Music"
        viewModel.smbUsername = "nasuser"
        viewModel.smbPassword = "secret"
        let added = await viewModel.addSMBAccount()
        await viewModel.stopSMBDiscovery()

        XCTAssertTrue(added)
        XCTAssertEqual(smbBuilder.lastConfiguration?.shareName, "Music")
        XCTAssertEqual(viewModel.items.map(\.name), ["nas.mp3"])
        let savedAccount = try XCTUnwrap(viewModel.accounts.first)
        XCTAssertEqual(try keychain.read(accountID: savedAccount.id, field: .password), "secret")
    }

    func testRehydrateAndRemoveAccountLifecycle() async throws {
        let appModel = try AppModelFactory.makeInMemory()
        let keychain = KeychainStore(storage: InMemoryKeychainStorage())
        let oauthConnector = StubOAuthConnector(rootURL: oauthRoot)
        let smbBuilder = StubSMBBuilder(rootURL: smbRoot)
        let folder = tempDir.appendingPathComponent("MusicFolder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let googleAccount = CloudAccount(
            providerType: .googleDrive,
            displayName: "Google Drive",
            clientID: "gid")
        let smbAccount = CloudAccount(
            providerType: .smb,
            displayName: "Home NAS",
            serverURL: URL(string: "smb://192.168.1.10/Music"))
        let localAccount = CloudAccount(
            providerType: .localFiles,
            displayName: "Local Folder",
            serverURL: folder)

        try await appModel.repository.upsert(cloudAccount: googleAccount)
        try await appModel.repository.upsert(cloudAccount: smbAccount)
        try await appModel.repository.upsert(cloudAccount: localAccount)

        await appModel.rehydrateCloudProviders(
            keychain: keychain,
            oauthConnector: oauthConnector,
            smbBuilder: smbBuilder,
            bookmarkStore: DirectoryBookmarkStore(fileURL: tempDir.appendingPathComponent("bookmarks.json")))

        XCTAssertEqual(appModel.mountedProviders.count, 3)
        XCTAssertEqual(oauthConnector.restoreCount, 1)

        let viewModel = CloudBrowserViewModel(
            appModel: appModel,
            keychain: keychain,
            oauthConnector: oauthConnector,
            smbBuilder: smbBuilder,
            bookmarkStore: DirectoryBookmarkStore(fileURL: tempDir.appendingPathComponent("bookmarks.json")),
            userDefaults: defaults)
        await viewModel.loadAccounts()
        XCTAssertEqual(viewModel.accounts.count, 3)

        await viewModel.removeAccount(googleAccount)
        XCTAssertEqual(viewModel.accounts.count, 2)
        XCTAssertNil(appModel.mountedProviders[googleAccount.id])
    }

    func testBuiltInOAuthConfigParsesPlistAndSupportsQuickConnect() async throws {
        let info: [String: Any] = [
            "OtokuraOAuthConfig": [
                "GoogleDriveClientID": "999-xyz.apps.googleusercontent.com",
                "GoogleReversedClientID": "com.googleusercontent.apps.unconfigured",
                "OneDriveClientID": "ms-client-id",
                "OneDriveTenant": "consumers",
                "DropboxClientID": "$(OTOKURA_DROPBOX_CLIENT_ID)",
                "BaiduClientID": "baidu-app-key",
                "AliyunClientID": "aliyun-app-id",
                "AliyunTokenEndpoint": "https://relay.example.com/alipan/token",
            ],
        ]
        let config = OAuthBuiltInConfig.fromInfoDictionary(info)
        XCTAssertEqual(config.googleDrive?.redirectURI, "com.googleusercontent.apps.999-xyz:/oauth2redirect")
        XCTAssertEqual(config.oneDrive?.clientID, "ms-client-id")
        XCTAssertEqual(config.oneDrive?.tenant, "consumers")
        XCTAssertNil(config.dropbox)
        XCTAssertEqual(config.baiduNetdisk?.clientID, "baidu-app-key")
        XCTAssertEqual(config.aliyunDrive?.clientID, "aliyun-app-id")
        XCTAssertEqual(config.aliyunDrive?.tokenEndpoint, "https://relay.example.com/alipan/token")

        let appModel = try AppModelFactory.makeInMemory()
        let connector = StubOAuthConnector(rootURL: oauthRoot)
        let viewModel = CloudBrowserViewModel(
            appModel: appModel,
            keychain: KeychainStore(storage: InMemoryKeychainStorage()),
            oauthConnector: connector,
            bookmarkStore: DirectoryBookmarkStore(fileURL: tempDir.appendingPathComponent("bookmarks.json")),
            userDefaults: defaults,
            oauthConfig: config)

        XCTAssertTrue(viewModel.hasBuiltInOAuth(for: .googleDrive))
        XCTAssertTrue(viewModel.hasBuiltInOAuth(for: .oneDrive))
        XCTAssertTrue(viewModel.hasBuiltInOAuth(for: .baiduNetdisk))
        XCTAssertTrue(viewModel.hasBuiltInOAuth(for: .aliyunDrive))
        XCTAssertFalse(viewModel.hasBuiltInOAuth(for: .dropbox))

        let connected = await viewModel.quickConnectOAuth(.googleDrive)
        XCTAssertTrue(connected)
        XCTAssertEqual(
            connector.lastRequest?.redirectURI.absoluteString,
            "com.googleusercontent.apps.999-xyz:/oauth2redirect")

        let baiduConnected = await viewModel.quickConnectOAuth(.baiduNetdisk)
        XCTAssertTrue(baiduConnected)

        let aliyunConnected = await viewModel.quickConnectOAuth(.aliyunDrive)
        XCTAssertTrue(aliyunConnected)
        XCTAssertEqual(
            connector.lastRequest?.tokenEndpoint?.absoluteString,
            "https://relay.example.com/alipan/token")

        let dropboxConnected = await viewModel.quickConnectOAuth(.dropbox)
        XCTAssertFalse(dropboxConnected)
    }
}
