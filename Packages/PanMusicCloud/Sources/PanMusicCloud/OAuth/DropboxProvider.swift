import Foundation
import PanMusicCore

/// `CloudProviderProtocol` implementation for Dropbox HTTP API v2.
public actor DropboxProvider: CloudProviderProtocol {
    public nonisolated let account: CloudAccount
    private let sessionManager: OAuthSessionManager
    private let apiBaseURL: URL
    private let contentBaseURL: URL

    private static let providerLabel = "Dropbox"
    private static let defaultAPIBaseURLString = "https://api.dropboxapi.com/2"
    private static let defaultContentBaseURLString = "https://content.dropboxapi.com/2"

    public init(
        account: CloudAccount,
        sessionManager: OAuthSessionManager,
        apiBaseURL: URL? = nil,
        contentBaseURL: URL? = nil
    ) {
        self.account = account
        self.sessionManager = sessionManager
        self.apiBaseURL = apiBaseURL
            ?? URL(string: Self.defaultAPIBaseURLString)
            ?? URL(fileURLWithPath: "/")
        self.contentBaseURL = contentBaseURL
            ?? URL(string: Self.defaultContentBaseURLString)
            ?? URL(fileURLWithPath: "/")
    }

    // MARK: - CloudProviderProtocol

    public func testConnection() async throws {
        let url = try endpointURL(base: apiBaseURL, path: "/users/get_current_account")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        _ = try await send(request, path: "/", expectedStatuses: [200])
    }

    public func listDirectory(at path: String) async throws -> [CloudItem] {
        let normalized = try OAuthPathNormalizer.normalize(path)
        let dropboxPath = normalized == "/" ? "" : normalized

        let initialURL = try endpointURL(base: apiBaseURL, path: "/files/list_folder")
        var page = try await postJSON(
            DropboxListFolderBody(path: dropboxPath, recursive: false),
            to: initialURL,
            path: normalized,
            responseType: DropboxListFolderResponse.self
        )
        var allEntries = page.entries

        while page.hasMore {
            let continueURL = try endpointURL(base: apiBaseURL, path: "/files/list_folder/continue")
            page = try await postJSON(
                DropboxContinueBody(cursor: page.cursor),
                to: continueURL,
                path: normalized,
                responseType: DropboxListFolderResponse.self
            )
            allEntries.append(contentsOf: page.entries)
        }

        return allEntries.compactMap { entry -> CloudItem? in
            guard entry.tag == "file" || entry.tag == "folder" else { return nil }
            let isDir = entry.tag == "folder"
            let itemPath = entry.pathDisplay ?? OAuthPathNormalizer.childPath(parent: normalized, name: entry.name)
            return CloudItem(
                id: itemPath,
                accountID: account.id,
                name: entry.name,
                path: itemPath,
                isDirectory: isDir,
                fileSizeBytes: isDir ? nil : entry.size,
                modifiedAt: OAuthHTTPHelper.parseISO8601(entry.serverModified ?? entry.clientModified),
                fileExtension: OAuthPathNormalizer.fileExtension(forName: entry.name, isDirectory: isDir)
            )
        }
        .sorted { $0.path < $1.path }
    }

    public func fileInfo(at path: String) async throws -> CloudFileInfo {
        let normalized = try OAuthPathNormalizer.normalize(path)
        guard normalized != "/" else {
            return CloudFileInfo(path: "/", sizeBytes: 0, modificationDate: nil, supportsByteRanges: false)
        }
        let url = try endpointURL(base: apiBaseURL, path: "/files/get_metadata")
        let entry = try await postJSON(
            DropboxPathBody(path: normalized),
            to: url,
            path: normalized,
            responseType: DropboxMetadataEntry.self
        )
        return CloudFileInfo(
            path: normalized,
            sizeBytes: entry.size ?? 0,
            modificationDate: OAuthHTTPHelper.parseISO8601(entry.serverModified ?? entry.clientModified),
            supportsByteRanges: true
        )
    }

    public func fetchBytes(at path: String, byteRange: Range<Int64>?) async throws -> Data {
        let normalized = try OAuthPathNormalizer.normalize(path)
        guard normalized != "/" else {
            throw CloudProviderError.unsupportedOperation(description: "Cannot download Dropbox root")
        }
        let url = try endpointURL(base: contentBaseURL, path: "/files/download")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let apiArg = try OAuthHTTPHelper.asciiSafeJSONString(for: ["path": normalized])
        request.setValue(apiArg, forHTTPHeaderField: "Dropbox-API-Arg")

        let shouldFetch = try OAuthHTTPHelper.applyRangeHeader(byteRange, to: &request, path: normalized)
        guard shouldFetch else { return Data() }

        let (data, response) = try await sessionManager.authorizedData(for: request)
        if response.statusCode == 409, Self.isNotFoundConflict(body: data) {
            throw CloudProviderError.notFound(path: normalized)
        }
        return try OAuthHTTPHelper.extractRangedBytes(
            data: data,
            response: response,
            byteRange: byteRange,
            provider: Self.providerLabel,
            path: normalized
        )
    }

    public func downloadFile(at path: String, to destinationURL: URL) async throws {
        let data = try await fetchBytes(at: path, byteRange: nil)
        try OAuthHTTPHelper.writeDownloadedData(data, to: destinationURL)
    }

    public func createDirectory(at path: String) async throws {
        let normalized = try OAuthPathNormalizer.normalize(path)
        guard normalized != "/" else {
            throw CloudProviderError.unsupportedOperation(description: "Cannot create Dropbox root")
        }
        let url = try endpointURL(base: apiBaseURL, path: "/files/create_folder_v2")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(DropboxCreateFolderBody(path: normalized, autorename: false))
        _ = try await send(request, path: normalized, expectedStatuses: [200])
    }

    public func deleteItem(at path: String) async throws {
        let normalized = try OAuthPathNormalizer.normalize(path)
        guard normalized != "/" else {
            throw CloudProviderError.unsupportedOperation(description: "Cannot delete Dropbox root")
        }
        let url = try endpointURL(base: apiBaseURL, path: "/files/delete_v2")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(DropboxPathBody(path: normalized))
        _ = try await send(request, path: normalized, expectedStatuses: [200])
    }

    public func moveItem(from sourcePath: String, to destinationPath: String) async throws {
        let normalizedSource = try OAuthPathNormalizer.normalize(sourcePath)
        let normalizedDest = try OAuthPathNormalizer.normalize(destinationPath)
        guard normalizedSource != "/", normalizedDest != "/" else {
            throw CloudProviderError.unsupportedOperation(description: "Cannot move Dropbox root")
        }
        let url = try endpointURL(base: apiBaseURL, path: "/files/move_v2")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            DropboxMoveBody(fromPath: normalizedSource, toPath: normalizedDest, autorename: false)
        )
        _ = try await send(request, path: normalizedSource, expectedStatuses: [200])
    }

    // MARK: - Helpers

    private func endpointURL(base: URL, path: String) throws -> URL {
        let trimmed = base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let suffix = path.hasPrefix("/") ? path : "/\(path)"
        guard let url = URL(string: trimmed + suffix) else {
            throw CloudProviderError.unsupportedOperation(description: "Invalid Dropbox endpoint: \(path)")
        }
        return url
    }

    private func postJSON<Body: Encodable, Response: Decodable>(
        _ body: Body,
        to url: URL,
        path: String,
        responseType: Response.Type
    ) async throws -> Response {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let (data, _) = try await send(request, path: path, expectedStatuses: [200])
        do {
            return try JSONDecoder().decode(responseType, from: data)
        } catch {
            throw CloudProviderError.network(description: "Dropbox JSON decode failed: \(error)")
        }
    }

    private func send(
        _ request: URLRequest,
        path: String,
        expectedStatuses: [Int]
    ) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await sessionManager.authorizedData(for: request)
        if response.statusCode == 409, Self.isNotFoundConflict(body: data) {
            throw CloudProviderError.notFound(path: path)
        }
        guard expectedStatuses.contains(response.statusCode) else {
            throw OAuthHTTPHelper.error(
                forStatus: response.statusCode,
                provider: Self.providerLabel,
                path: path,
                body: data
            )
        }
        return (data, response)
    }

    private static func isNotFoundConflict(body: Data) -> Bool {
        guard let summary = String(data: body, encoding: .utf8) else { return false }
        return summary.contains("not_found")
    }
}

private struct DropboxListFolderBody: Encodable {
    let path: String
    let recursive: Bool
}

private struct DropboxContinueBody: Encodable {
    let cursor: String
}

private struct DropboxPathBody: Encodable {
    let path: String
}

private struct DropboxCreateFolderBody: Encodable {
    let path: String
    let autorename: Bool
}

private struct DropboxMoveBody: Encodable {
    let fromPath: String
    let toPath: String
    let autorename: Bool

    enum CodingKeys: String, CodingKey {
        case fromPath = "from_path"
        case toPath = "to_path"
        case autorename
    }
}

private struct DropboxListFolderResponse: Decodable {
    let entries: [DropboxMetadataEntry]
    let cursor: String
    let hasMore: Bool

    enum CodingKeys: String, CodingKey {
        case entries
        case cursor
        case hasMore = "has_more"
    }
}

private struct DropboxMetadataEntry: Decodable {
    let tag: String
    let name: String
    let pathDisplay: String?
    let size: Int64?
    let serverModified: String?
    let clientModified: String?

    enum CodingKeys: String, CodingKey {
        case tag = ".tag"
        case name
        case pathDisplay = "path_display"
        case size
        case serverModified = "server_modified"
        case clientModified = "client_modified"
    }
}
