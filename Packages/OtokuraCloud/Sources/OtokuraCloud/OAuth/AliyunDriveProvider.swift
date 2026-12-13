import Foundation
import OtokuraCore

/// `CloudProviderProtocol` implementation for official Aliyun Drive OpenAPI (`openapi.alipan.com`).
///
/// Resolves `resource_drive_id` / `default_drive_id` via `getDriveInfo`, caches path-to-`file_id`
/// mappings and pre-signed download URLs (`openFile/getDownloadUrl`), and streams via HTTP `Range`.
public actor AliyunDriveProvider: CloudProviderProtocol {
    public nonisolated let account: CloudAccount
    private let sessionManager: OAuthSessionManager
    private let apiBaseURL: URL
    private let now: @Sendable () -> Date

    private static let providerLabel = "AliyunDrive"
    private static let defaultBaseURLString = "https://openapi.alipan.com"
    private static let defaultSignedURLTTL: TimeInterval = 3_600

    private struct CachedSignedURL {
        let url: URL
        let sizeBytes: Int64
        let modifiedAt: Date?
        let expiresAt: Date
    }

    private var driveID: String?
    private var pathFileIDCache: [String: String] = ["/": "root"]
    private var signedURLCache: [String: CachedSignedURL] = [:]

    public init(
        account: CloudAccount,
        sessionManager: OAuthSessionManager,
        driveID: String? = nil,
        apiBaseURL: URL? = nil,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.account = account
        self.sessionManager = sessionManager
        self.driveID = driveID
        self.apiBaseURL = apiBaseURL
            ?? URL(string: Self.defaultBaseURLString)
            ?? URL(fileURLWithPath: "/")
        self.now = now
    }

    // MARK: - CloudProviderProtocol

    public func testConnection() async throws {
        _ = try await resolveDriveID()
    }

    public func listDirectory(at path: String) async throws -> [CloudItem] {
        let normalized = try OAuthPathNormalizer.normalize(path)
        let activeDriveID = try await resolveDriveID()
        let parentID = try await resolveFileID(for: normalized, driveID: activeDriveID)

        var items: [CloudItem] = []
        var marker: String?

        repeat {
            let body = AliyunListRequest(
                driveID: activeDriveID,
                parentFileID: parentID,
                limit: 100,
                marker: marker
            )
            let page: AliyunListResponse = try await postJSON(
                body,
                endpointPath: "/adrive/v1.0/openFile/list",
                logicalPath: normalized
            )
            for entry in page.items {
                let childPath = OAuthPathNormalizer.childPath(parent: normalized, name: entry.name)
                pathFileIDCache[childPath] = entry.fileID
                let isDir = entry.type == "folder"
                items.append(CloudItem(
                    id: childPath,
                    accountID: account.id,
                    name: entry.name,
                    path: childPath,
                    isDirectory: isDir,
                    fileSizeBytes: isDir ? nil : entry.size,
                    modifiedAt: OAuthHTTPHelper.parseISO8601(entry.updatedAt ?? entry.createdAt),
                    fileExtension: OAuthPathNormalizer.fileExtension(forName: entry.name, isDirectory: isDir)
                ))
            }
            marker = (page.nextMarker?.isEmpty == false) ? page.nextMarker : nil
        } while marker != nil

        return items.sorted { $0.path < $1.path }
    }

    public func fileInfo(at path: String) async throws -> CloudFileInfo {
        let normalized = try OAuthPathNormalizer.normalize(path)
        let activeDriveID = try await resolveDriveID()
        let entry: AliyunFileEntry = try await postJSON(
            AliyunGetByPathRequest(driveID: activeDriveID, filePath: normalized),
            endpointPath: "/adrive/v1.0/openFile/get_by_path",
            logicalPath: normalized
        )
        pathFileIDCache[normalized] = entry.fileID
        return CloudFileInfo(
            path: normalized,
            sizeBytes: entry.size ?? 0,
            modificationDate: OAuthHTTPHelper.parseISO8601(entry.updatedAt ?? entry.createdAt),
            supportsByteRanges: true
        )
    }

    public func fetchBytes(at path: String, byteRange: Range<Int64>?) async throws -> Data {
        let normalized = try OAuthPathNormalizer.normalize(path)
        if let byteRange, byteRange.isEmpty { return Data() }

        let (data, response) = try await fetchFromSignedURL(path: normalized, byteRange: byteRange, allowRetry: true)
        return try OAuthHTTPHelper.extractRangedBytes(
            data: data,
            response: response,
            byteRange: byteRange,
            provider: Self.providerLabel,
            path: normalized)
    }

    public func downloadFile(
        at path: String,
        to localURL: URL,
        progress: (@Sendable (Double) -> Void)?
    ) async throws {
        let data = try await fetchBytes(at: path, byteRange: nil)
        try OAuthHTTPHelper.writeDownloadedData(data, to: localURL)
        progress?(1.0)
    }

    public func createDirectory(at path: String) async throws {
        throw CloudProviderError.unsupportedOperation(description: "阿里云盘当前仅支持只读浏览与音频播放")
    }

    public func moveItem(from source: String, to destination: String) async throws {
        throw CloudProviderError.unsupportedOperation(description: "阿里云盘当前仅支持只读浏览与音频播放")
    }

    public func deleteItem(at path: String) async throws {
        throw CloudProviderError.unsupportedOperation(description: "阿里云盘当前仅支持只读浏览与音频播放")
    }

    // MARK: - Internals

    private func resolveDriveID() async throws -> String {
        if let existing = driveID, !existing.isEmpty {
            return existing
        }
        let info: AliyunDriveInfoResponse = try await postJSON(
            AliyunEmptyRequest(),
            endpointPath: "/adrive/v1.0/user/getDriveInfo",
            logicalPath: "/"
        )
        let resolved = info.resourceDriveID ?? info.defaultDriveID ?? info.backupDriveID
        guard let resolved, !resolved.isEmpty else {
            throw CloudProviderError.network(description: "Aliyun Drive returned no drive_id")
        }
        driveID = resolved
        return resolved
    }

    private func resolveFileID(for normalizedPath: String, driveID: String) async throws -> String {
        if let cached = pathFileIDCache[normalizedPath] {
            return cached
        }
        let entry: AliyunFileEntry = try await postJSON(
            AliyunGetByPathRequest(driveID: driveID, filePath: normalizedPath),
            endpointPath: "/adrive/v1.0/openFile/get_by_path",
            logicalPath: normalizedPath
        )
        pathFileIDCache[normalizedPath] = entry.fileID
        return entry.fileID
    }

    private func fetchFromSignedURL(
        path: String,
        byteRange: Range<Int64>?,
        allowRetry: Bool
    ) async throws -> (Data, HTTPURLResponse) {
        let signed = try await resolveSignedURL(for: path, forceRefresh: !allowRetry)
        var request = URLRequest(url: signed.url)
        request.httpMethod = "GET"
        request.timeoutInterval = 60
        _ = try OAuthHTTPHelper.applyRangeHeader(byteRange, to: &request, path: path)

        let (data, response) = try await sessionManager.rawData(for: request)
        if allowRetry && (response.statusCode == 401 || response.statusCode == 403) {
            signedURLCache.removeValue(forKey: path)
            return try await fetchFromSignedURL(path: path, byteRange: byteRange, allowRetry: false)
        }
        guard response.statusCode == 200 || response.statusCode == 206 else {
            throw OAuthHTTPHelper.error(
                forStatus: response.statusCode,
                provider: Self.providerLabel,
                path: path,
                body: data)
        }
        return (data, response)
    }

    private func resolveSignedURL(for normalizedPath: String, forceRefresh: Bool) async throws -> CachedSignedURL {
        if !forceRefresh, let cached = signedURLCache[normalizedPath], cached.expiresAt > now() {
            return cached
        }
        let activeDriveID = try await resolveDriveID()
        let fileID = try await resolveFileID(for: normalizedPath, driveID: activeDriveID)
        let response: AliyunDownloadURLResponse = try await postJSON(
            AliyunDownloadURLRequest(driveID: activeDriveID, fileID: fileID, expireSec: 14_400),
            endpointPath: "/adrive/v1.0/openFile/getDownloadUrl",
            logicalPath: normalizedPath
        )
        guard let url = URL(string: response.url) else {
            throw CloudProviderError.network(description: "Invalid Aliyun download URL")
        }
        let expiry = OAuthHTTPHelper.parseISO8601(response.expiration)
            ?? now().addingTimeInterval(Self.defaultSignedURLTTL)
        let cached = CachedSignedURL(
            url: url,
            sizeBytes: response.size ?? 0,
            modifiedAt: nil,
            expiresAt: expiry.addingTimeInterval(-60)
        )
        signedURLCache[normalizedPath] = cached
        return cached
    }

    private func postJSON<Body: Encodable, Response: Decodable>(
        _ body: Body,
        endpointPath: String,
        logicalPath: String
    ) async throws -> Response {
        guard var components = URLComponents(url: apiBaseURL, resolvingAgainstBaseURL: false) else {
            throw CloudProviderError.unsupportedOperation(description: "Invalid Aliyun Drive API URL")
        }
        components.path = endpointPath
        guard let url = components.url else {
            throw CloudProviderError.unsupportedOperation(description: "Failed to build Aliyun Drive URL")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await sessionManager.authorizedData(for: request)
        guard (200..<300).contains(response.statusCode) else {
            throw OAuthHTTPHelper.error(
                forStatus: response.statusCode,
                provider: Self.providerLabel,
                path: logicalPath,
                body: data)
        }
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw CloudProviderError.network(description: "Aliyun JSON decode failed: \(error.localizedDescription)")
        }
    }
}

private struct AliyunEmptyRequest: Encodable {}

private struct AliyunDriveInfoResponse: Decodable {
    let defaultDriveID: String?
    let resourceDriveID: String?
    let backupDriveID: String?

    enum CodingKeys: String, CodingKey {
        case defaultDriveID = "default_drive_id"
        case resourceDriveID = "resource_drive_id"
        case backupDriveID = "backup_drive_id"
    }
}

private struct AliyunListRequest: Encodable {
    let driveID: String
    let parentFileID: String
    let limit: Int
    let marker: String?

    enum CodingKeys: String, CodingKey {
        case driveID = "drive_id"
        case parentFileID = "parent_file_id"
        case limit
        case marker
    }
}

private struct AliyunListResponse: Decodable {
    let items: [AliyunFileEntry]
    let nextMarker: String?

    enum CodingKeys: String, CodingKey {
        case items
        case nextMarker = "next_marker"
    }
}

private struct AliyunGetByPathRequest: Encodable {
    let driveID: String
    let filePath: String

    enum CodingKeys: String, CodingKey {
        case driveID = "drive_id"
        case filePath = "file_path"
    }
}

private struct AliyunFileEntry: Decodable {
    let fileID: String
    let name: String
    let type: String
    let size: Int64?
    let createdAt: String?
    let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case fileID = "file_id"
        case name
        case type
        case size
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

private struct AliyunDownloadURLRequest: Encodable {
    let driveID: String
    let fileID: String
    let expireSec: Int

    enum CodingKeys: String, CodingKey {
        case driveID = "drive_id"
        case fileID = "file_id"
        case expireSec = "expire_sec"
    }
}

private struct AliyunDownloadURLResponse: Decodable {
    let url: String
    let expiration: String?
    let size: Int64?
}
