import Foundation
import PanMusicCore
import XCTest
@testable import PanMusicCloud

final class OneDriveAndDropboxProviderTests: XCTestCase {
    // MARK: - OneDriveProvider

    func testOneDrivePaginationRangeFetchAndCRUD() async throws {
        let payload = Data("ONEDRIVE-LOSSLESS-BYTES".utf8)
        let transport = makeOneDriveTransport(payload: payload)
        let manager = try await OAuthTestFixtures.makeSessionManager(provider: "OneDrive", transport: transport)
        let account = CloudAccount(providerType: .oneDrive, displayName: "OneDrive")
        let provider = OneDriveProvider(account: account, sessionManager: manager)

        try await provider.testConnection()
        let items = try await provider.listDirectory(at: "/")
        XCTAssertEqual(items.map(\.path), ["/Jazz", "/Track 01.m4a"])
        XCTAssertEqual(items.last?.fileExtension, "m4a")

        let info = try await provider.fileInfo(at: "/Track 01.m4a")
        XCTAssertEqual(info.sizeBytes, Int64(payload.count))

        let chunk = try await provider.fetchBytes(at: "/Track 01.m4a", byteRange: 9..<17)
        XCTAssertEqual(String(data: chunk, encoding: .utf8), "LOSSLESS")

        try await provider.createDirectory(at: "/Jazz/Live")
        try await provider.moveItem(from: "/Track 01.m4a", to: "/Jazz/Live/Renamed.m4a")
        try await provider.deleteItem(at: "/Jazz/Live/Renamed.m4a")
    }

    // MARK: - DropboxProvider

    func testDropboxPaginationChineseAPIArgRangeAndNotFound() async throws {
        let payload = Data("DROPBOX-AUDIO-STREAM".utf8)
        let transport = makeDropboxTransport(payload: payload)
        let manager = try await OAuthTestFixtures.makeSessionManager(provider: "Dropbox", transport: transport)
        let account = CloudAccount(providerType: .dropbox, displayName: "Dropbox")
        let provider = DropboxProvider(account: account, sessionManager: manager)

        try await provider.testConnection()
        let items = try await provider.listDirectory(at: "/")
        XCTAssertEqual(items.map(\.path), ["/中文歌单", "/晴天.flac"])
        XCTAssertEqual(items.last?.fileExtension, "flac")

        let info = try await provider.fileInfo(at: "/晴天.flac")
        XCTAssertEqual(info.sizeBytes, Int64(payload.count))

        let slice = try await provider.fetchBytes(at: "/晴天.flac", byteRange: 8..<13)
        XCTAssertEqual(String(data: slice, encoding: .utf8), "AUDIO")

        do {
            _ = try await provider.fetchBytes(at: "/missing.mp3", byteRange: nil)
            XCTFail("Expected notFound for Dropbox 409 path/not_found")
        } catch let error as CloudProviderError {
            XCTAssertEqual(error, .notFound(path: "/missing.mp3"))
        }

        try await provider.createDirectory(at: "/中文歌单/精选")
        try await provider.moveItem(from: "/晴天.flac", to: "/中文歌单/精选/晴天.flac")
        try await provider.deleteItem(at: "/中文歌单/精选/晴天.flac")
    }

    // MARK: - Scripted Mock Transports

    private func makeOneDriveTransport(payload: Data) -> MockOAuthHTTPTransport {
        MockOAuthHTTPTransport { req in
            let urlString = req.url.absoluteString
            if req.method == "GET", urlString == "https://graph.microsoft.com/v1.0/me/drive" {
                return MockHTTPResponse(statusCode: 200, body: try OAuthTestFixtures.jsonData(["id": "drive-1"]))
            }
            if req.method == "GET", urlString.contains("/root/children"), !urlString.contains("page=2") {
                let body = try OAuthTestFixtures.jsonData([
                    "value": [["id": "i1", "name": "Jazz", "folder": [String: String]()]],
                    "@odata.nextLink": "https://graph.microsoft.com/v1.0/me/drive/root/children?page=2",
                ])
                return MockHTTPResponse(statusCode: 200, body: body)
            }
            if req.method == "GET", urlString.contains("page=2") {
                let body = try OAuthTestFixtures.jsonData([
                    "value": [[
                        "id": "i2", "name": "Track 01.m4a",
                        "size": payload.count, "lastModifiedDateTime": "2026-03-01T12:00:00Z",
                    ]],
                ])
                return MockHTTPResponse(statusCode: 200, body: body)
            }
            if req.method == "GET", urlString.contains("/content") {
                if req.headers["Range"] == "bytes=9-16" {
                    return MockHTTPResponse(statusCode: 206, body: Data("LOSSLESS".utf8))
                }
                return MockHTTPResponse(statusCode: 200, body: payload)
            }
            if req.method == "GET", urlString.contains("/root:/Track%2001.m4a:") {
                let body = try OAuthTestFixtures.jsonData([
                    "id": "i2", "name": "Track 01.m4a",
                    "size": payload.count, "lastModifiedDateTime": "2026-03-01T12:00:00Z",
                ])
                return MockHTTPResponse(statusCode: 200, body: body)
            }
            let statusByMethod = ["POST": 201, "PATCH": 200, "DELETE": 204]
            return MockHTTPResponse(statusCode: statusByMethod[req.method] ?? 404)
        }
    }

    private func makeDropboxTransport(payload: Data) -> MockOAuthHTTPTransport {
        MockOAuthHTTPTransport { req in
            switch req.url.path {
            case "/2/users/get_current_account":
                return MockHTTPResponse(statusCode: 200, body: try OAuthTestFixtures.jsonData(["account_id": "dbid:1"]))
            case "/2/files/list_folder":
                let body = try OAuthTestFixtures.jsonData([
                    "entries": [[".tag": "folder", "name": "中文歌单", "path_display": "/中文歌单"]],
                    "cursor": "cur-1", "has_more": true,
                ])
                return MockHTTPResponse(statusCode: 200, body: body)
            case "/2/files/list_folder/continue":
                let body = try OAuthTestFixtures.jsonData([
                    "entries": [[
                        ".tag": "file", "name": "晴天.flac", "path_display": "/晴天.flac",
                        "size": payload.count, "server_modified": "2026-04-01T08:00:00Z",
                    ]],
                    "cursor": "cur-2", "has_more": false,
                ])
                return MockHTTPResponse(statusCode: 200, body: body)
            case "/2/files/get_metadata":
                let body = try OAuthTestFixtures.jsonData([
                    ".tag": "file", "name": "晴天.flac", "path_display": "/晴天.flac",
                    "size": payload.count, "server_modified": "2026-04-01T08:00:00Z",
                ])
                return MockHTTPResponse(statusCode: 200, body: body)
            case "/2/files/download":
                return try Self.dropboxDownloadResponse(req: req, payload: payload)
            case "/2/files/create_folder_v2", "/2/files/move_v2", "/2/files/delete_v2":
                return MockHTTPResponse(statusCode: 200, body: Data("{}".utf8))
            default:
                return MockHTTPResponse(statusCode: 404)
            }
        }
    }

    private static func dropboxDownloadResponse(
        req: RecordedHTTPRequest,
        payload: Data
    ) throws -> MockHTTPResponse {
        let argHeader = req.headers["Dropbox-API-Arg"] ?? ""
        if argHeader.contains("missing") {
            let body = try OAuthTestFixtures.jsonData(["error_summary": "path/not_found/."])
            return MockHTTPResponse(statusCode: 409, body: body)
        }
        // Verify non-ASCII Chinese characters are escaped as ASCII \uXXXX.
        XCTAssertTrue(argHeader.allSatisfy(\.isASCII))
        XCTAssertTrue(argHeader.contains("\\u"))
        if req.headers["Range"] == "bytes=8-12" {
            return MockHTTPResponse(statusCode: 206, body: Data("AUDIO".utf8))
        }
        return MockHTTPResponse(statusCode: 200, body: payload)
    }
}
