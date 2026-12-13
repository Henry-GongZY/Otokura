import Foundation
import OtokuraCore
import XCTest
@testable import OtokuraCloud

final class BaiduAndAliyunProviderTests: XCTestCase {
    func testBaiduImplicitOAuthXPanListFileInfoAndRangeWithMandatoryUA() async throws {
        let redirect = try OAuthTestFixtures.XCTUnwrapURL("otokura://oauth/callback")
        let config = OAuthProviderConfiguration.baiduNetdisk(clientID: "baidu-app-key", redirectURI: redirect)
        XCTAssertTrue(config.usesImplicitGrant)

        let account = CloudAccount(providerType: .baiduNetdisk, displayName: "百度网盘", clientID: "baidu-app-key")
        let audioBytes = Data("0123456789ABCDEF".utf8)
        let dlinkHits = CounterBox()
        let session = OAuthSessionManager(
            accountID: account.id,
            configuration: config,
            keychain: KeychainStore(storage: InMemoryKeychainStorage()),
            authenticator: makeBaiduAuthenticator(),
            transport: makeBaiduTransport(audioBytes: audioBytes, dlinkHits: dlinkHits)
        )
        let token = try await session.authorize(state: "bd-state")
        XCTAssertEqual(token.accessToken, "bd-tok-1")

        let provider = BaiduNetdiskProvider(account: account, sessionManager: session)
        try await provider.testConnection()

        let items = try await provider.listDirectory(at: "/Doujin")
        XCTAssertEqual(items.map(\.name), ["track01.flac"])

        let info = try await provider.fileInfo(at: "/Doujin/track01.flac")
        XCTAssertEqual(info.sizeBytes, Int64(audioBytes.count))
        XCTAssertTrue(info.supportsByteRanges)

        let slice = try await provider.fetchBytes(at: "/Doujin/track01.flac", byteRange: 2..<6)
        XCTAssertEqual(String(data: slice, encoding: .utf8), "2345")
        XCTAssertEqual(dlinkHits.value, 2)
    }

    func testAliyunDriveJSONOAuthPaginationAndSignedOSSRangeFetch() async throws {
        let redirect = try OAuthTestFixtures.XCTUnwrapURL("otokura://oauth/callback")
        let config = OAuthProviderConfiguration.aliyunDrive(clientID: "ali-client", redirectURI: redirect)
        XCTAssertEqual(config.scopeSeparator, ",")
        XCTAssertEqual(config.tokenRequestFormat, .json)

        let account = CloudAccount(providerType: .aliyunDrive, displayName: "阿里云盘", clientID: "ali-client")
        let fileBytes = Data("ABCDEFGHIJKLMNOP".utf8)
        let session = OAuthSessionManager(
            accountID: account.id,
            configuration: config,
            keychain: KeychainStore(storage: InMemoryKeychainStorage()),
            authenticator: makeAliyunAuthenticator(),
            transport: makeAliyunTransport(fileBytes: fileBytes)
        )
        _ = try await session.authorize(state: "ali-state")

        let provider = AliyunDriveProvider(account: account, sessionManager: session)
        try await provider.testConnection()

        let items = try await provider.listDirectory(at: "/")
        XCTAssertEqual(items.map(\.name), ["01.wav", "02.flac"])

        let slice = try await provider.fetchBytes(at: "/01.wav", byteRange: 4..<8)
        XCTAssertEqual(String(data: slice, encoding: .utf8), "EFGH")
    }

    func testOpenListWebDAVURLNormalization() {
        XCTAssertEqual(
            WebDAVConfiguration.normalizedOpenListURL(from: "http://192.168.1.10:5244")?.absoluteString,
            "http://192.168.1.10:5244/dav"
        )
        XCTAssertEqual(
            WebDAVConfiguration.normalizedOpenListURL(from: "https://alist.example.com/dav/quark")?.absoluteString,
            "https://alist.example.com/dav/quark"
        )
        XCTAssertNil(WebDAVConfiguration.normalizedOpenListURL(from: "not-a-url"))
    }

    // MARK: - Helpers

    private func makeBaiduAuthenticator() -> MockOAuthWebAuthenticator {
        MockOAuthWebAuthenticator { url, scheme in
            XCTAssertEqual(scheme, "otokura")
            let query = Dictionary(
                uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
                    .compactMap { item in item.value.map { (item.name, $0) } }
            )
            XCTAssertEqual(query["response_type"], "token")
            XCTAssertEqual(query["scope"], "basic netdisk")
            let state = query["state"] ?? ""
            return try OAuthTestFixtures.XCTUnwrapURL(
                "otokura://oauth/callback#access_token=bd-tok-1&expires_in=2592000&state=\(state)")
        }
    }

    private func makeBaiduTransport(audioBytes: Data, dlinkHits: CounterBox) -> MockOAuthHTTPTransport {
        MockOAuthHTTPTransport { req in
            switch req.url.path {
            case "/rest/2.0/xpan/nas":
                return MockHTTPResponse(statusCode: 200, body: try OAuthTestFixtures.jsonData(["errno": 0]))
            case "/rest/2.0/xpan/file":
                return MockHTTPResponse(statusCode: 200, body: try OAuthTestFixtures.jsonData([
                    "errno": 0,
                    "list": [[
                        "fs_id": 8801,
                        "path": "/Doujin/track01.flac",
                        "server_filename": "track01.flac",
                        "size": audioBytes.count,
                        "isdir": 0,
                        "server_mtime": 1_750_000_000,
                    ]],
                ]))
            case "/rest/2.0/xpan/multimedia":
                let attempt = dlinkHits.increment()
                return MockHTTPResponse(statusCode: 200, body: try OAuthTestFixtures.jsonData([
                    "errno": 0,
                    "list": [[
                        "fs_id": 8801,
                        "size": audioBytes.count,
                        "server_mtime": 1_750_000_000,
                        "dlink": "https://d.pcs.baidu.com/file/v\(attempt)?fid=8801",
                    ]],
                ]))
            default:
                guard req.url.host == "d.pcs.baidu.com" else { return MockHTTPResponse(statusCode: 404) }
                XCTAssertEqual(req.headers["User-Agent"], "pan.baidu.com")
                XCTAssertTrue(req.url.absoluteString.contains("access_token=bd-tok-1"))
                if req.url.path == "/file/v1" { return MockHTTPResponse(statusCode: 403) }
                XCTAssertEqual(req.headers["Range"], "bytes=2-5")
                return MockHTTPResponse(statusCode: 206, body: audioBytes.subdata(in: 2..<6))
            }
        }
    }

    private func makeAliyunAuthenticator() -> MockOAuthWebAuthenticator {
        MockOAuthWebAuthenticator { url, _ in
            let query = Dictionary(
                uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
                    .compactMap { item in item.value.map { (item.name, $0) } }
            )
            XCTAssertEqual(query["scope"], "user:base,file:all:read")
            return try OAuthTestFixtures.XCTUnwrapURL("otokura://oauth/callback?code=ali-code&state=ali-state")
        }
    }

    private func makeAliyunTransport(fileBytes: Data) -> MockOAuthHTTPTransport {
        MockOAuthHTTPTransport { req in
            switch req.url.path {
            case "/oauth/access_token":
                XCTAssertEqual(req.headers["Content-Type"], "application/json")
                return MockHTTPResponse(statusCode: 200, body: try OAuthTestFixtures.jsonData([
                    "access_token": "ali-tok-1",
                    "refresh_token": "ali-rt-1",
                    "expires_in": 7200,
                ]))
            case "/adrive/v1.0/user/getDriveInfo":
                XCTAssertEqual(req.headers["Authorization"], "Bearer ali-tok-1")
                return MockHTTPResponse(statusCode: 200, body: try OAuthTestFixtures.jsonData([
                    "default_drive_id": "def-1",
                    "resource_drive_id": "res-9",
                ]))
            case "/adrive/v1.0/openFile/list":
                let json = (try? JSONSerialization.jsonObject(with: req.body ?? Data())) as? [String: Any]
                XCTAssertEqual(json?["drive_id"] as? String, "res-9")
                if json?["marker"] == nil {
                    return MockHTTPResponse(statusCode: 200, body: try OAuthTestFixtures.jsonData([
                        "items": [["file_id": "f1", "name": "01.wav", "type": "file", "size": fileBytes.count]],
                        "next_marker": "page-2",
                    ]))
                }
                return MockHTTPResponse(statusCode: 200, body: try OAuthTestFixtures.jsonData([
                    "items": [["file_id": "f2", "name": "02.flac", "type": "file", "size": 2048]],
                    "next_marker": "",
                ]))
            case "/adrive/v1.0/openFile/getDownloadUrl":
                return MockHTTPResponse(statusCode: 200, body: try OAuthTestFixtures.jsonData([
                    "url": "https://cn-beijing-data.aliyundrive.net/signed/f1?sig=ok",
                    "size": fileBytes.count,
                ]))
            default:
                guard req.url.host == "cn-beijing-data.aliyundrive.net" else {
                    return MockHTTPResponse(statusCode: 404)
                }
                XCTAssertNil(req.headers["Authorization"], "Signed OSS URL must not receive Bearer Authorization")
                XCTAssertEqual(req.headers["Range"], "bytes=4-7")
                return MockHTTPResponse(statusCode: 206, body: fileBytes.subdata(in: 4..<8))
            }
        }
    }
}

private final class CounterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.withLock { count }
    }

    func increment() -> Int {
        lock.withLock {
            count += 1
            return count
        }
    }
}
