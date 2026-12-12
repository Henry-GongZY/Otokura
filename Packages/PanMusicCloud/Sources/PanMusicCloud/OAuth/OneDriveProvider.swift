import Foundation
import PanMusicCore

/// `CloudProviderProtocol` implementation for Microsoft OneDrive via Microsoft Graph API v1.0.
public actor OneDriveProvider: CloudProviderProtocol {
    public nonisolated let account: CloudAccount
    private let sessionManager: OAuthSessionManager
    private let driveBaseURL: URL

    private static let providerLabel = "OneDrive"
    private static let defaultDriveBaseURLString = "https://graph.microsoft.com/v1.0/me/drive"
    private static let itemSelectFields = "id,name,size,lastModifiedDateTime,folder,file"

    public init(
        account: CloudAccount,
        sessionManager: OAuthSessionManager,
        driveBaseURL: URL? = nil
    ) {
        self.account = account
        self.sessionManager = sessionManager
        self.driveBaseURL = driveBaseURL
            ?? URL(string: Self.defaultDriveBaseURLString)
            ?? URL(fileURLWithPath: "/")
    }

    // MARK: - CloudProviderProtocol

    public func testConnection() async throws {
        var request = URLRequest(url: driveBaseURL)
        request.httpMethod = "GET"
        _ = try await send(request, path: "/", expectedStatuses: [200])
    }

    public func listDirectory(at path: String) async throws -> [CloudItem] {
        let normalized = try OAuthPathNormalizer.normalize(path)
        var nextURL: URL? = try childrenURL(for: normalized)
        var items: [CloudItem] = []

        while let url = nextURL {
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            let (data, _) = try await send(request, path: normalized, expectedStatuses: [200])
            let page = try decodeJSON(OneDriveChildrenResponse.self, from: data)

            for entry in page.value {
                let childPath = OAuthPathNormalizer.childPath(parent: normalized, name: entry.name)
                let isDir = entry.folder != nil
                items.append(CloudItem(
                    id: childPath,
                    accountID: account.id,
                    name: entry.name,
                    path: childPath,
                    isDirectory: isDir,
                    fileSizeBytes: isDir ? nil : entry.size,
                    modifiedAt: OAuthHTTPHelper.parseISO8601(entry.lastModifiedDateTime),
                    fileExtension: OAuthPathNormalizer.fileExtension(forName: entry.name, isDirectory: isDir)
                ))
            }
            nextURL = page.nextLink.flatMap(URL.init(string:))
        }

        return items.sorted { $0.path < $1.path }
    }

    public func fileInfo(at path: String) async throws -> CloudFileInfo {
        let normalized = try OAuthPathNormalizer.normalize(path)
        let url = try itemURL(for: normalized, suffix: "", selectFields: Self.itemSelectFields)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        let (data, _) = try await send(request, path: normalized, expectedStatuses: [200])
        let entry = try decodeJSON(OneDriveItemResource.self, from: data)
        return CloudFileInfo(
            path: normalized,
            sizeBytes: entry.size ?? 0,
            modificationDate: OAuthHTTPHelper.parseISO8601(entry.lastModifiedDateTime),
            supportsByteRanges: true
        )
    }

    public func fetchBytes(at path: String, byteRange: Range<Int64>?) async throws -> Data {
        let normalized = try OAuthPathNormalizer.normalize(path)
        let url = try itemURL(for: normalized, suffix: "/content")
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
        let url = try childrenURL(for: parentPath, includeSelect: false)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(OneDriveCreateFolderBody(name: name))
        _ = try await send(request, path: normalized, expectedStatuses: [200, 201])
    }

    public func deleteItem(at path: String) async throws {
        let normalized = try OAuthPathNormalizer.normalize(path)
        guard normalized != "/" else {
            throw CloudProviderError.unsupportedOperation(description: "Cannot delete OneDrive root")
        }
        let url = try itemURL(for: normalized, suffix: "")
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        _ = try await send(request, path: normalized, expectedStatuses: [200, 204])
    }

    public func moveItem(from sourcePath: String, to destinationPath: String) async throws {
        let normalizedSource = try OAuthPathNormalizer.normalize(sourcePath)
        let normalizedDest = try OAuthPathNormalizer.normalize(destinationPath)
        let (newParent, newName) = try OAuthPathNormalizer.parentAndName(of: normalizedDest)

        let url = try itemURL(for: normalizedSource, suffix: "")
        let parentRefPath = newParent == "/" ? "/drive/root:" : "/drive/root:\(newParent)"
        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            OneDriveMoveBody(name: newName, parentReference: .init(path: parentRefPath))
        )
        _ = try await send(request, path: normalizedSource, expectedStatuses: [200])
    }

    // MARK: - Graph URL builders & helpers

    private func childrenURL(for normalizedPath: String, includeSelect: Bool = true) throws -> URL {
        let select = includeSelect ? Self.itemSelectFields : nil
        return try itemURL(for: normalizedPath, suffix: "/children", selectFields: select)
    }

    private func itemURL(
        for normalizedPath: String,
        suffix: String,
        selectFields: String? = nil
    ) throws -> URL {
        let base = driveBaseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let itemSegment: String
        if normalizedPath == "/" {
            itemSegment = "/root\(suffix)"
        } else {
            let encoded = OAuthPathNormalizer.percentEncodedPath(normalizedPath)
            itemSegment = "/root:\(encoded):\(suffix)"
        }
        var urlString = base + itemSegment
        if let selectFields {
            urlString += "?$select=\(selectFields)"
        }
        guard let url = URL(string: urlString) else {
            throw CloudProviderError.unsupportedOperation(description: "Invalid OneDrive path: \(normalizedPath)")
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
            throw CloudProviderError.network(description: "OneDrive JSON decode failed: \(error)")
        }
    }
}

private struct OneDriveChildrenResponse: Decodable {
    let value: [OneDriveItemResource]
    let nextLink: String?

    enum CodingKeys: String, CodingKey {
        case value
        case nextLink = "@odata.nextLink"
    }
}

private struct OneDriveItemResource: Decodable {
    struct FolderFacet: Decodable {}

    let id: String
    let name: String
    let size: Int64?
    let lastModifiedDateTime: String?
    let folder: FolderFacet?
}

private struct OneDriveCreateFolderBody: Encodable {
    struct EmptyObject: Encodable {}

    let name: String
    let folder = EmptyObject()
    let conflictBehavior = "fail"

    enum CodingKeys: String, CodingKey {
        case name
        case folder
        case conflictBehavior = "@microsoft.graph.conflictBehavior"
    }
}

private struct OneDriveMoveBody: Encodable {
    struct ParentReference: Encodable {
        let path: String
    }

    let name: String
    let parentReference: ParentReference
}
