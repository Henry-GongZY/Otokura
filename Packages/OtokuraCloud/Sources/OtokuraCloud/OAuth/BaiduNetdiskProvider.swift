import Foundation
import OtokuraCore

/// `CloudProviderProtocol` implementation for Baidu Netdisk official `xpan` OpenAPI (`pan.baidu.com`).
///
/// Handles `fs_id` caching, `filemetas` `dlink` caching (~7.5h TTL), mandatory
/// `User-Agent: pan.baidu.com` download headers, and HTTP `Range` byte streaming.
public actor BaiduNetdiskProvider: CloudProviderProtocol {
    public nonisolated let account: CloudAccount
    private let sessionManager: OAuthSessionManager
    private let apiBaseURL: URL
    private let now: @Sendable () -> Date

    private static let providerLabel = "BaiduNetdisk"
    private static let defaultBaseURLString = "https://pan.baidu.com"
    private static let requiredDownloadUserAgent = "pan.baidu.com"
    private static let dlinkTTLSeconds: TimeInterval = 7.5 * 3600

    private struct CachedDownloadMeta {
        let dlink: String
        let sizeBytes: Int64
        let modifiedAt: Date?
        let expiresAt: Date
    }

    private var pathFSIDCache: [String: Int64] = [:]
    private var dlinkCache: [String: CachedDownloadMeta] = [:]

    public init(
        account: CloudAccount,
        sessionManager: OAuthSessionManager,
        apiBaseURL: URL? = nil,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.account = account
        self.sessionManager = sessionManager
        self.apiBaseURL = apiBaseURL
            ?? URL(string: Self.defaultBaseURLString)
            ?? URL(fileURLWithPath: "/")
        self.now = now
    }

    // MARK: - CloudProviderProtocol

    public func testConnection() async throws {
        let data = try await sendXPanGET(
            path: "/rest/2.0/xpan/nas",
            queryItems: [URLQueryItem(name: "method", value: "uinfo")],
            logicalPath: "/"
        )
        let response = try decodeJSON(BaiduUserInfoResponse.self, from: data)
        try validateErrno(response.errno, path: "/")
    }

    public func listDirectory(at path: String) async throws -> [CloudItem] {
        let normalized = try OAuthPathNormalizer.normalize(path)
        var start = 0
        let pageSize = 1_000
        var items: [CloudItem] = []

        while true {
            let data = try await sendXPanGET(
                path: "/rest/2.0/xpan/file",
                queryItems: [
                    URLQueryItem(name: "method", value: "list"),
                    URLQueryItem(name: "dir", value: normalized),
                    URLQueryItem(name: "order", value: "name"),
                    URLQueryItem(name: "start", value: String(start)),
                    URLQueryItem(name: "limit", value: String(pageSize)),
                ],
                logicalPath: normalized
            )
            let page = try decodeJSON(BaiduListResponse.self, from: data)
            try validateErrno(page.errno, path: normalized)
            let entries = page.list ?? []
            for entry in entries {
                let itemPath = (try? OAuthPathNormalizer.normalize(entry.path))
                    ?? OAuthPathNormalizer.childPath(parent: normalized, name: entry.serverFilename)
                pathFSIDCache[itemPath] = entry.fsID
                let isDir = entry.isDir != 0
                items.append(CloudItem(
                    id: itemPath,
                    accountID: account.id,
                    name: entry.serverFilename,
                    path: itemPath,
                    isDirectory: isDir,
                    fileSizeBytes: isDir ? nil : entry.size,
                    modifiedAt: entry.serverMtime.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                    fileExtension: OAuthPathNormalizer.fileExtension(forName: entry.serverFilename, isDirectory: isDir)
                ))
            }
            if entries.count < pageSize { break }
            start += entries.count
        }
        return items.sorted { $0.path < $1.path }
    }

    public func fileInfo(at path: String) async throws -> CloudFileInfo {
        let normalized = try OAuthPathNormalizer.normalize(path)
        let meta = try await resolveDownloadMeta(for: normalized, forceRefresh: false)
        return CloudFileInfo(
            path: normalized,
            sizeBytes: meta.sizeBytes,
            modificationDate: meta.modifiedAt,
            supportsByteRanges: true
        )
    }

    public func fetchBytes(at path: String, byteRange: Range<Int64>?) async throws -> Data {
        let normalized = try OAuthPathNormalizer.normalize(path)
        if let byteRange, byteRange.isEmpty { return Data() }

        let (data, response) = try await fetchFromDLink(path: normalized, byteRange: byteRange, allowRetry: true)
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
        throw CloudProviderError.unsupportedOperation(description: "百度网盘当前仅支持只读浏览与音频播放")
    }

    public func moveItem(from source: String, to destination: String) async throws {
        throw CloudProviderError.unsupportedOperation(description: "百度网盘当前仅支持只读浏览与音频播放")
    }

    public func deleteItem(at path: String) async throws {
        throw CloudProviderError.unsupportedOperation(description: "百度网盘当前仅支持只读浏览与音频播放")
    }

    // MARK: - Internals

    private func fetchFromDLink(
        path: String,
        byteRange: Range<Int64>?,
        allowRetry: Bool
    ) async throws -> (Data, HTTPURLResponse) {
        let meta = try await resolveDownloadMeta(for: path, forceRefresh: !allowRetry)
        let token = try await sessionManager.validAccessToken(forceRefresh: false)
        let downloadURL = try makeSignedDLinkURL(dlink: meta.dlink, accessToken: token)

        var request = URLRequest(url: downloadURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 60
        request.setValue(Self.requiredDownloadUserAgent, forHTTPHeaderField: "User-Agent")
        _ = try OAuthHTTPHelper.applyRangeHeader(byteRange, to: &request, path: path)

        let (data, response) = try await sessionManager.rawData(for: request)
        if allowRetry && (response.statusCode == 401 || response.statusCode == 403) {
            dlinkCache.removeValue(forKey: path)
            return try await fetchFromDLink(path: path, byteRange: byteRange, allowRetry: false)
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

    private func resolveDownloadMeta(
        for normalizedPath: String,
        forceRefresh: Bool
    ) async throws -> CachedDownloadMeta {
        if !forceRefresh, let cached = dlinkCache[normalizedPath], cached.expiresAt > now() {
            return cached
        }
        let fsid = try await resolveFSID(for: normalizedPath)
        let data = try await sendXPanGET(
            path: "/rest/2.0/xpan/multimedia",
            queryItems: [
                URLQueryItem(name: "method", value: "filemetas"),
                URLQueryItem(name: "fsids", value: "[\(fsid)]"),
                URLQueryItem(name: "dlink", value: "1"),
            ],
            logicalPath: normalizedPath
        )
        let response = try decodeJSON(BaiduFileMetasResponse.self, from: data)
        try validateErrno(response.errno, path: normalizedPath)
        guard let meta = response.list?.first, let dlink = meta.dlink, !dlink.isEmpty else {
            throw CloudProviderError.notFound(path: normalizedPath)
        }
        let cached = CachedDownloadMeta(
            dlink: dlink,
            sizeBytes: meta.size ?? 0,
            modifiedAt: meta.serverMtime.map { Date(timeIntervalSince1970: TimeInterval($0)) },
            expiresAt: now().addingTimeInterval(Self.dlinkTTLSeconds)
        )
        dlinkCache[normalizedPath] = cached
        return cached
    }

    private func resolveFSID(for normalizedPath: String) async throws -> Int64 {
        if let cached = pathFSIDCache[normalizedPath] {
            return cached
        }
        let (parent, _) = try OAuthPathNormalizer.parentAndName(of: normalizedPath)
        _ = try await listDirectory(at: parent)
        guard let resolved = pathFSIDCache[normalizedPath] else {
            throw CloudProviderError.notFound(path: normalizedPath)
        }
        return resolved
    }

    private func sendXPanGET(
        path: String,
        queryItems: [URLQueryItem],
        logicalPath: String
    ) async throws -> Data {
        let token = try await sessionManager.validAccessToken(forceRefresh: false)
        var allItems = queryItems
        allItems.append(URLQueryItem(name: "access_token", value: token))

        guard var components = URLComponents(url: apiBaseURL, resolvingAgainstBaseURL: false) else {
            throw CloudProviderError.unsupportedOperation(description: "Invalid Baidu API base URL")
        }
        components.path = path
        components.queryItems = allItems
        guard let url = components.url else {
            throw CloudProviderError.unsupportedOperation(description: "Failed to build Baidu API URL")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.setValue(Self.requiredDownloadUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await sessionManager.rawData(for: request)
        guard response.statusCode == 200 else {
            throw OAuthHTTPHelper.error(
                forStatus: response.statusCode,
                provider: Self.providerLabel,
                path: logicalPath,
                body: data)
        }
        return data
    }

    private func makeSignedDLinkURL(dlink: String, accessToken: String) throws -> URL {
        let unescaped = dlink.replacingOccurrences(of: "\\u0026", with: "&")
        guard var components = URLComponents(string: unescaped) else {
            throw CloudProviderError.network(description: "Invalid Baidu dlink URL")
        }
        var items = components.queryItems ?? []
        if !items.contains(where: { $0.name == "access_token" }) {
            items.append(URLQueryItem(name: "access_token", value: accessToken))
            components.queryItems = items
        }
        guard let url = components.url else {
            throw CloudProviderError.network(description: "Failed to sign Baidu dlink URL")
        }
        return url
    }

    private func validateErrno(_ errno: Int?, path: String) throws {
        guard let code = errno, code != 0 else { return }
        switch code {
        case -6, 111, 31_045:
            throw CloudProviderError.unauthorized(provider: Self.providerLabel)
        case -9, 31_066:
            throw CloudProviderError.notFound(path: path)
        default:
            throw CloudProviderError.network(description: "Baidu xpan error \(code)")
        }
    }

    private func decodeJSON<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw CloudProviderError.network(description: "Baidu JSON decode failed: \(error.localizedDescription)")
        }
    }
}

private struct BaiduUserInfoResponse: Decodable {
    let errno: Int?
}

private struct BaiduListResponse: Decodable {
    let errno: Int?
    let list: [BaiduFileEntry]?
}

private struct BaiduFileEntry: Decodable {
    let fsID: Int64
    let path: String
    let serverFilename: String
    let size: Int64
    let isDir: Int
    let serverMtime: Int64?

    enum CodingKeys: String, CodingKey {
        case fsID = "fs_id"
        case path
        case serverFilename = "server_filename"
        case size
        case isDir = "isdir"
        case serverMtime = "server_mtime"
    }
}

private struct BaiduFileMetasResponse: Decodable {
    let errno: Int?
    let list: [BaiduFileMetaEntry]?
}

private struct BaiduFileMetaEntry: Decodable {
    let fsID: Int64?
    let size: Int64?
    let serverMtime: Int64?
    let dlink: String?

    enum CodingKeys: String, CodingKey {
        case fsID = "fs_id"
        case size
        case serverMtime = "server_mtime"
        case dlink
    }
}
