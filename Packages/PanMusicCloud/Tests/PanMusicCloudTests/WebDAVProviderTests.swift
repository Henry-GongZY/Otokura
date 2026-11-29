import XCTest
import PanMusicCore
@testable import PanMusicCloud

final class WebDAVProviderTests: XCTestCase {
    private var server: MockWebDAVServer!

    override func setUpWithError() throws {
        server = try MockWebDAVServer()
        server.seedFile("/dav/音乐/测试歌曲.mp3", content: "chinese-song-bytes")
        server.seedFile("/dav/Music/song one.flac", content: "0123456789abcdef")
        server.seedFile("/dav/Music/plain.mp3", content: "plain-bytes")
        server.seedDirectory("/dav/Music")
    }

    override func tearDownWithError() throws {
        server.stop()
    }

    private func makeProvider(
        authMethod: WebDAVAuthMethod = .basic,
        password: String = "密码123"
    ) throws -> WebDAVProvider {
        let baseURL = try XCTUnwrap(server.baseURL)
        let configuration = WebDAVConfiguration(
            baseURL: baseURL,
            username: "henry",
            password: password,
            authMethod: authMethod)
        return WebDAVProvider(
            account: CloudAccount(providerType: .webDAV, displayName: "NAS"),
            configuration: configuration)
    }

    func testBasicAuthListsDirectoryWithChineseNames() async throws {
        let provider = try makeProvider()
        let items = try await provider.listDirectory(at: "/")

        let names = items.map { $0.name }
        XCTAssertTrue(names.contains("音乐"), "CJK directory names must survive encoding")
        XCTAssertTrue(names.contains("Music"))

        let musicItems = try await provider.listDirectory(at: "/音乐")
        XCTAssertEqual(musicItems.map { $0.name }, ["测试歌曲.mp3"])
        XCTAssertEqual(musicItems.first?.path, "/dav/音乐/测试歌曲.mp3")
        XCTAssertEqual(musicItems.first?.fileSizeBytes, Int64("chinese-song-bytes".utf8.count))
        XCTAssertFalse(musicItems.first?.isDirectory ?? true)
    }

    func testFetchBytesWithRange() async throws {
        let provider = try makeProvider()

        let full = try await provider.fetchBytes(at: "/Music/song one.flac", byteRange: nil)
        XCTAssertEqual(full, Data("0123456789abcdef".utf8))

        let middle = try await provider.fetchBytes(at: "/Music/song one.flac", byteRange: 4..<8)
        XCTAssertEqual(middle, Data("4567".utf8))
    }

    func testFileInfoViaPropfind() async throws {
        let provider = try makeProvider()
        let info = try await provider.fileInfo(at: "/Music/plain.mp3")
        XCTAssertEqual(info.sizeBytes, Int64("plain-bytes".count))
        XCTAssertTrue(info.supportsByteRanges)
        XCTAssertNotNil(info.modificationDate)
    }

    func testWrongPasswordThrowsUnauthorized() async throws {
        let provider = try makeProvider(password: "wrong")
        do {
            _ = try await provider.listDirectory(at: "/")
            XCTFail("Expected unauthorized")
        } catch let error as CloudProviderError {
            guard case .unauthorized = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testDigestAuthChallengeRetrySucceeds() async throws {
        server.setAuthMode(.digest)
        let provider = try makeProvider(authMethod: .digest)

        let items = try await provider.listDirectory(at: "/")
        XCTAssertFalse(items.isEmpty, "Digest challenge/retry must succeed")

        let log = requestLog()
        let authHeaders = log.compactMap { $0.authorization }
        XCTAssertTrue(authHeaders.contains { $0.hasPrefix("Digest ") }, "Retry must use Digest header")
        let unauthorized = log.filter { $0.authorization == nil || $0.authorization?.hasPrefix("Digest ") == false }
        XCTAssertTrue(unauthorized.count >= 1, "First unauthenticated attempt must be logged")
    }

    func testDigestAuthWrongPasswordFails() async throws {
        server.setAuthMode(.digest)
        let provider = try makeProvider(authMethod: .digest, password: "nope")
        do {
            _ = try await provider.listDirectory(at: "/")
            XCTFail("Expected unauthorized")
        } catch let error as CloudProviderError {
            guard case .unauthorized = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testNotFoundForMissingFiles() async throws {
        let provider = try makeProvider()
        do {
            _ = try await provider.fetchBytes(at: "/Music/ghost.mp3", byteRange: nil)
            XCTFail("Expected notFound")
        } catch let error as CloudProviderError {
            guard case .notFound = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testCreateMoveDeleteLifecycle() async throws {
        let provider = try makeProvider()
        try await provider.createDirectory(at: "/NewFolder")

        let listed = try await provider.listDirectory(at: "/")
        XCTAssertTrue(listed.contains { $0.name == "NewFolder" && $0.isDirectory })

        try await provider.moveItem(from: "/Music/plain.mp3", to: "/NewFolder/moved.mp3")
        let moved = try await provider.fetchBytes(at: "/NewFolder/moved.mp3", byteRange: nil)
        XCTAssertEqual(moved, Data("plain-bytes".utf8))

        try await provider.deleteItem(at: "/NewFolder")
        do {
            _ = try await provider.listDirectory(at: "/NewFolder")
            XCTFail("Expected notFound after delete")
        } catch let error as CloudProviderError {
            guard case .notFound = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testDownloadFileWritesContent() async throws {
        let provider = try makeProvider()
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("webdav-\(UUID().uuidString).mp3")
        defer { try? FileManager.default.removeItem(at: destination) }

        try await provider.downloadFile(at: "/Music/song one.flac", to: destination)
        let data = try Data(contentsOf: destination)
        XCTAssertEqual(data, Data("0123456789abcdef".utf8))
    }

    func testDigestAuthorizationHeaderShape() throws {
        let challenge = DigestChallenge(
            realm: "panmusic", nonce: "abc123", qop: "auth", algorithm: "MD5", opaque: nil)
        let context = DigestRequestContext(
            method: "GET", requestTarget: "/dav/a.mp3", username: "henry", password: "pw")
        let header = DigestAuth.authorizationHeader(
            for: context,
            challenge: challenge,
            nonceCount: 1)
        XCTAssertTrue(header.hasPrefix("Digest "))
        XCTAssertTrue(header.contains("username=\"henry\""))
        XCTAssertTrue(header.contains("nc=00000001"))
        XCTAssertTrue(header.contains("qop=auth"))
        XCTAssertTrue(header.contains("response=\""))

        let parameters = DigestAuth.parseParameters(String(header.dropFirst("Digest ".count)))
        XCTAssertEqual(parameters["username"], "henry")
        XCTAssertEqual(parameters["nc"], "00000001")
    }

    func testMultistatusParserToleratesNamespaceVariants() throws {
        let xml = """
        <?xml version="1.0"?>
        <d:multistatus xmlns:d="DAV:">
          <d:response>
            <d:href>/dav/</d:href>
            <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
          </d:response>
          <d:response>
            <d:href>/dav/song.mp3</d:href>
            <d:propstat><d:prop>
              <d:getcontentlength>42</d:getcontentlength>
              <d:getlastmodified>Wed, 21 Oct 2026 07:28:00 GMT</d:getlastmodified>
            </d:prop></d:propstat>
          </d:response>
        </d:multistatus>
        """
        let items = try MultistatusParser.parse(Data(xml.utf8))
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items[0].isCollection)
        XCTAssertFalse(items[1].isCollection)
        XCTAssertEqual(items[1].contentLength, 42)
        XCTAssertNotNil(items[1].lastModified)
    }

    private func requestLog() -> [LoggedRequest] {
        server.requestLog
    }
}
