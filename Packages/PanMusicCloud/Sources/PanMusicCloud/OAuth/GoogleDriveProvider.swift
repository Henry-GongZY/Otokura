import Foundation
import PanMusicCore

/// `CloudProviderProtocol` implementation for Google Drive REST API v3.
///
/// Maps normalized slash-rooted paths (e.g. `"/Music/Album/track.flac"`) onto
/// Google Drive's ID-based hierarchy with an internal path-to-ID cache.
public actor GoogleDriveProvider: CloudProviderProtocol {
    public nonisolated let account: CloudAccount
    private let sessionManager: OAuthSessionManager
    private let apiBaseURL: URL

    private static let folderMimeType = "application/vnd.google-apps.folder"
    private static let providerLabel = "GoogleDrive"
    private static let defaultBaseURLString = "https://www.googleapis.com/drive/v3"

    /// Cache mapping normalized paths (e.g. `"/Music"`) to Drive file IDs.
    private var pathIDCache: [String: String] = ["/": "root"]

    public init(
        account: CloudAccount,
        sessionManager: OAuthSessionManager,
        apiBaseURL: URL? = nil
    ) {
        self.account = account
        self.sessionManager = sessionManager
        self.apiBaseURL = apiBaseURL
            ?? URL(string: Self.defaultBaseURLString)
            ?? URL(fileURLWithPath: "/")
    }

    // MARK: - CloudProviderProtocol

    public func testConnection() async throws {
        let url = try makeEndpointURL(path: "/about", queryItems: [
            URLQueryItem(name: "fields", value: "user(displayName,emailAddress)"),
        ])
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        _ = try await send(request, path: "/", expectedStatuses: [200])
    }

    public func listDirectory(at path: String) async throws -> [CloudItem] {
        let normalized = try OAuthPathNormalizer.normalize(path)
        let folderID = try await resolveID(for: normalized)

        var items: [CloudItem] = []
        var pageToken: String?

        repeat {
            var queryItems = [
                URLQueryItem(name: "q", value: "'\(Self.escapeQueryValue(folderID))' in parents and trashed = false"),
                URLQueryItem(name: "fields", value: "nextPageToken,files(id,name,mimeType,size,modifiedTime)"),
                URLQueryItem(name: "pageSize", value: "1000"),
                URLQueryItem(name: "supportsAllDrives", value: "true"),
                URLQueryItem(name: "includeItemsFromAllDrives", value: "true"),
            ]
            if let pageToken {
                queryItems.append(URLQueryItem(name: "pageToken", value: pageToken))
            }
            let url = try makeEndpointURL(path: "/files", queryItems: queryItems)
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            let (data, _) = try await send(request, path: normalized, expectedStatuses: [200])
            let response = try decodeJSON(DriveFileListResponse.self, from: data)

            for file in response.files {
                let childPath = OAuthPathNormalizer.childPath(parent: normalized, name: file.name)
                pathIDCache[childPath] = file.id
                let isDir = file.mimeType == Self.folderMimeType
                items.append(CloudItem(
                    id: childPath,
                    accountID: account.id,
                    name: file.name,
                    path: childPath,
                    isDirectory: isDir,
                    fileSizeBytes: isDir ? nil : file.size.flatMap(Int64.init),
                    modifiedAt: OAuthHTTPHelper.parseISO8601(file.modifiedTime),
                    fileExtension: OAuthPathNormalizer.fileExtension(forName: file.name, isDirectory: isDir)
                ))
            }
            pageToken = response.nextPageToken
        } while pageToken != nil

        return items.sorted { $0.path < $1.path }
    }

    public func fileInfo(at path: String) async throws -> CloudFileInfo {
        let normalized = try OAuthPathNormalizer.normalize(path)
        let fileID = try await resolveID(for: normalized)
        let url = try makeEndpointURL(path: "/files/\(fileID)", queryItems: [
            URLQueryItem(name: "fields", value: "id,name,mimeType,size,modifiedTime"),
            URLQueryItem(name: "supportsAllDrives", value: "true"),
        ])
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        let (data, _) = try await send(request, path: normalized, expectedStatuses: [200])
        let file = try decodeJSON(DriveFileResource.self, from: data)
        return CloudFileInfo(
            path: normalized,
            sizeBytes: file.size.flatMap(Int64.init) ?? 0,
            modificationDate: OAuthHTTPHelper.parseISO8601(file.modifiedTime),
            supportsByteRanges: true
        )
    }

    public func fetchBytes(at path: String, byteRange: Range<Int64>?) async throws -> Data {
        let normalized = try OAuthPathNormalizer.normalize(path)
        let fileID = try await resolveID(for: normalized)
        let url = try makeEndpointURL(path: "/files/\(fileID)", queryItems: [
            URLQueryItem(name: "alt", value: "media"),
            URLQueryItem(name: "supportsAllDrives", value: "true"),
        ])
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        let shouldFetch = try OAuthHTTPHelper.applyRangeHeader(byteRange, to: &request, path: normalized)
        guard shouldFetch else { return Data() }

        let (data, response) = try await sessionManager.authorizedData(for: request)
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
        let (parentPath, name) = try OAuthPathNormalizer.parentAndName(of: normalized)
        let parentID = try await resolveID(for: parentPath)

        let url = try makeEndpointURL(path: "/files", queryItems: [
            URLQueryItem(name: "fields", value: "id,name,mimeType"),
            URLQueryItem(name: "supportsAllDrives", value: "true"),
        ])
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload = DriveCreateFolderBody(name: name, mimeType: Self.folderMimeType, parents: [parentID])
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, _) = try await send(request, path: normalized, expectedStatuses: [200, 201])
        let created = try decodeJSON(DriveFileResource.self, from: data)
        pathIDCache[normalized] = created.id
    }

    public func deleteItem(at path: String) async throws {
        let normalized = try OAuthPathNormalizer.normalize(path)
        guard normalized != "/" else {
            throw CloudProviderError.unsupportedOperation(description: "Cannot delete Google Drive root")
        }
        let fileID = try await resolveID(for: normalized)
        let url = try makeEndpointURL(path: "/files/\(fileID)", queryItems: [
            URLQueryItem(name: "supportsAllDrives", value: "true"),
        ])
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        _ = try await send(request, path: normalized, expectedStatuses: [200, 204])
        evictCache(under: normalized)
    }

    public func moveItem(from sourcePath: String, to destinationPath: String) async throws {
        let normalizedSource = try OAuthPathNormalizer.normalize(sourcePath)
        let normalizedDest = try OAuthPathNormalizer.normalize(destinationPath)
        let (oldParent, _) = try OAuthPathNormalizer.parentAndName(of: normalizedSource)
        let (newParent, newName) = try OAuthPathNormalizer.parentAndName(of: normalizedDest)

        let fileID = try await resolveID(for: normalizedSource)
        var queryItems = [
            URLQueryItem(name: "fields", value: "id,name"),
            URLQueryItem(name: "supportsAllDrives", value: "true"),
        ]
        if oldParent != newParent {
            let oldParentID = try await resolveID(for: oldParent)
            let newParentID = try await resolveID(for: newParent)
            queryItems.append(URLQueryItem(name: "addParents", value: newParentID))
            queryItems.append(URLQueryItem(name: "removeParents", value: oldParentID))
        }

        let url = try makeEndpointURL(path: "/files/\(fileID)", queryItems: queryItems)
        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(DriveRenameBody(name: newName))

        _ = try await send(request, path: normalizedSource, expectedStatuses: [200])
        evictCache(under: normalizedSource)
        pathIDCache[normalizedDest] = fileID
    }

    // MARK: - Path-to-ID resolution & plumbing

    private func resolveID(for normalizedPath: String) async throws -> String {
        if let cached = pathIDCache[normalizedPath] {
            return cached
        }
        let segments = normalizedPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var currentID = "root"
        var currentPath = ""

        for segment in segments {
            currentPath += "/\(segment)"
            if let cached = pathIDCache[currentPath] {
                currentID = cached
                continue
            }
            let escapedParent = Self.escapeQueryValue(currentID)
            let escapedName = Self.escapeQueryValue(segment)
            let query = "'\(escapedParent)' in parents and name = '\(escapedName)' and trashed = false"
            let url = try makeEndpointURL(path: "/files", queryItems: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "fields", value: "files(id,name)"),
                URLQueryItem(name: "pageSize", value: "1"),
                URLQueryItem(name: "supportsAllDrives", value: "true"),
                URLQueryItem(name: "includeItemsFromAllDrives", value: "true"),
            ])
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            let (data, _) = try await send(request, path: currentPath, expectedStatuses: [200])
            let list = try decodeJSON(DriveFileListResponse.self, from: data)
            guard let match = list.files.first else {
                throw CloudProviderError.notFound(path: normalizedPath)
            }
            pathIDCache[currentPath] = match.id
            currentID = match.id
        }
        return currentID
    }

    private func evictCache(under normalizedPath: String) {
        let prefix = normalizedPath + "/"
        pathIDCache = pathIDCache.filter { key, _ in
            key != normalizedPath && !key.hasPrefix(prefix)
        }
    }

    private func makeEndpointURL(path: String, queryItems: [URLQueryItem] = []) throws -> URL {
        let base = apiBaseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let suffix = path.hasPrefix("/") ? path : "/\(path)"
        guard var components = URLComponents(string: base + suffix) else {
            throw CloudProviderError.unsupportedOperation(description: "Invalid Google Drive endpoint: \(path)")
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else {
            throw CloudProviderError.unsupportedOperation(description: "Invalid Google Drive URL: \(path)")
        }
        return url
    }

    private func send(
        _ request: URLRequest,
        path: String,
        expectedStatuses: [Int]
    ) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await sessionManager.authorizedData(for: request)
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

    private func decodeJSON<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw CloudProviderError.network(description: "GoogleDrive JSON decode failed: \(error)")
        }
    }

    private static func escapeQueryValue(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
    }
}

private struct DriveFileListResponse: Decodable {
    let nextPageToken: String?
    let files: [DriveFileResource]
}

private struct DriveFileResource: Decodable {
    let id: String
    let name: String
    let mimeType: String?
    let size: String?
    let modifiedTime: String?
}

private struct DriveCreateFolderBody: Encodable {
    let name: String
    let mimeType: String
    let parents: [String]
}

private struct DriveRenameBody: Encodable {
    let name: String
}
