import Foundation
import PanMusicCore
import XCTest
@testable import PanMusicCloud

final class GoogleDriveProviderTests: XCTestCase {
    private let account = CloudAccount(providerType: .googleDrive, displayName: "My Google Drive")

    func testListDirectoryPaginatesAndResolvesNestedPaths() async throws {
        let transport = makeListingTransport()
        let manager = try await OAuthTestFixtures.makeSessionManager(provider: "GoogleDrive", transport: transport)
        let provider = GoogleDriveProvider(account: account, sessionManager: manager)

        try await provider.testConnection()
        let rootItems = try await provider.listDirectory(at: "/")
        XCTAssertEqual(rootItems.map(\.path), ["/Intro.flac", "/音乐"])
        XCTAssertEqual(rootItems.first(where: { $0.name == "Intro.flac" })?.fileSizeBytes, 1024)
        XCTAssertEqual(rootItems.first(where: { $0.name == "Intro.flac" })?.fileExtension, "flac")
        XCTAssertTrue(rootItems.first(where: { $0.name == "音乐" })?.isDirectory == true)

        // "/音乐" ID is cached from root listing; no extra resolution query needed.
        let musicItems = try await provider.listDirectory(at: "/音乐")
        XCTAssertEqual(musicItems.map(\.path), ["/音乐/夜曲.mp3"])
        XCTAssertEqual(musicItems[0].fileExtension, "mp3")
    }

    func testFileInfoRangeFetchDownloadAndMutations() async throws {
        let payload = Data("GOOGLE-DRIVE-AUDIO-DATA".utf8)
        let transport = makeMutationTransport(payload: payload)
        let manager = try await OAuthTestFixtures.makeSessionManager(provider: "GoogleDrive", transport: transport)
        let provider = GoogleDriveProvider(account: account, sessionManager: manager)

        let info = try await provider.fileInfo(at: "/song.flac")
        XCTAssertEqual(info.sizeBytes, Int64(payload.count))
        XCTAssertTrue(info.supportsByteRanges)

        let ranged = try await provider.fetchBytes(at: "/song.flac", byteRange: 7..<12)
        XCTAssertEqual(String(data: ranged, encoding: .utf8), "DRIVE")

        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("panmusic-gd-\(UUID().uuidString)")
            .appendingPathComponent("song.flac")
        defer { try? FileManager.default.removeItem(at: dest.deletingLastPathComponent()) }
        try await provider.downloadFile(at: "/song.flac", to: dest)
        XCTAssertEqual(try Data(contentsOf: dest), payload)

        try await provider.createDirectory(at: "/Playlists")
        try await provider.moveItem(from: "/song.flac", to: "/Playlists/renamed.flac")
        try await provider.deleteItem(at: "/Playlists/renamed.flac")
    }

    // MARK: - Scripted Transports

    private func makeListingTransport() -> MockOAuthHTTPTransport {
        MockOAuthHTTPTransport { req in
            let params = Self.queryParams(from: req.url)
            if req.url.path.hasSuffix("/about") {
                let body = try OAuthTestFixtures.jsonData(["user": ["displayName": "Tester"]])
                return MockHTTPResponse(statusCode: 200, body: body)
            }
            if req.url.path.hasSuffix("/files"), params["q"]?.contains("'root' in parents") == true {
                if params["pageToken"] == nil {
                    let body = try OAuthTestFixtures.jsonData([
                        "nextPageToken": "page-2",
                        "files": [[
                            "id": "folder-music", "name": "音乐",
                            "mimeType": "application/vnd.google-apps.folder",
                            "modifiedTime": "2026-01-15T10:00:00Z",
                        ]],
                    ])
                    return MockHTTPResponse(statusCode: 200, body: body)
                }
                let body = try OAuthTestFixtures.jsonData([
                    "files": [[
                        "id": "file-1", "name": "Intro.flac", "mimeType": "audio/flac",
                        "size": "1024", "modifiedTime": "2026-01-15T11:00:00.500Z",
                    ]],
                ])
                return MockHTTPResponse(statusCode: 200, body: body)
            }
            if req.url.path.hasSuffix("/files"), params["q"]?.contains("'folder-music' in parents") == true {
                let body = try OAuthTestFixtures.jsonData([
                    "files": [["id": "file-cn", "name": "夜曲.mp3", "mimeType": "audio/mpeg", "size": "2048"]],
                ])
                return MockHTTPResponse(statusCode: 200, body: body)
            }
            return MockHTTPResponse(statusCode: 404)
        }
    }

    private func makeMutationTransport(payload: Data) -> MockOAuthHTTPTransport {
        MockOAuthHTTPTransport { req in
            let params = Self.queryParams(from: req.url)
            if req.method == "GET", req.url.path.hasSuffix("/files"), params["q"]?.contains("song.flac") == true {
                let body = try OAuthTestFixtures.jsonData(["files": [["id": "f-song", "name": "song.flac"]]])
                return MockHTTPResponse(statusCode: 200, body: body)
            }
            if req.method == "GET", req.url.path.hasSuffix("/files/f-song"), params["alt"] == "media" {
                if req.headers["Range"] == "bytes=7-11" {
                    return MockHTTPResponse(statusCode: 206, body: Data("DRIVE".utf8))
                }
                return MockHTTPResponse(statusCode: 200, body: payload)
            }
            if req.method == "GET", req.url.path.hasSuffix("/files/f-song") {
                let body = try OAuthTestFixtures.jsonData([
                    "id": "f-song", "name": "song.flac",
                    "size": "\(payload.count)", "modifiedTime": "2026-02-01T00:00:00Z",
                ])
                return MockHTTPResponse(statusCode: 200, body: body)
            }
            if req.method == "POST", req.url.path.hasSuffix("/files") {
                let body = try OAuthTestFixtures.jsonData(["id": "dir-new", "name": "Playlists"])
                return MockHTTPResponse(statusCode: 201, body: body)
            }
            if req.method == "PATCH", req.url.path.hasSuffix("/files/f-song") {
                XCTAssertEqual(params["addParents"], "dir-new")
                XCTAssertEqual(params["removeParents"], "root")
                let body = try OAuthTestFixtures.jsonData(["id": "f-song", "name": "renamed.flac"])
                return MockHTTPResponse(statusCode: 200, body: body)
            }
            if req.method == "DELETE", req.url.path.hasSuffix("/files/f-song") {
                return MockHTTPResponse(statusCode: 204)
            }
            return MockHTTPResponse(statusCode: 404)
        }
    }

    private static func queryParams(from url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.compactMap { item in
            item.value.map { (item.name, $0) }
        })
    }
}
