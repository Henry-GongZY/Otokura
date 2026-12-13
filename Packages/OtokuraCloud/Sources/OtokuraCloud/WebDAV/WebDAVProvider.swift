import Foundation
import OtokuraCore

/// Connection settings for a WebDAV mount.
public struct WebDAVConfiguration: Sendable {
    /// Base URL of the WebDAV root (e.g. `https://host/dav`).
    public var baseURL: URL
    public var username: String
    public var password: String
    public var authMethod: WebDAVAuthMethod
    /// When `true`, invalid/self-signed TLS certificates are accepted.
    public var trustSelfSigned: Bool

    public init(
        baseURL: URL,
        username: String = "",
        password: String = "",
        authMethod: WebDAVAuthMethod = .basic,
        trustSelfSigned: Bool = false
    ) {
        self.baseURL = baseURL
        self.username = username
        self.password = password
        self.authMethod = authMethod
        self.trustSelfSigned = trustSelfSigned
    }
    /// Normalizes a user-entered OpenList / AList server URL so it targets `/dav`.
    public static func normalizedOpenListURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var components = URLComponents(string: trimmed), components.scheme != nil else {
            return nil
        }
        let cleanedPath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if cleanedPath.isEmpty {
            components.path = "/dav"
        }
        return components.url
    }
}

/// `URLSessionDelegate` that optionally accepts self-signed certificates and
/// strips WebDAV `Authorization` headers when following cross-origin 302 redirects
/// (e.g. OpenList / AList redirecting to Quark, Aliyun Drive, or 115 CDNs).
final class WebDAVSessionDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    let trustSelfSigned: Bool

    init(trustSelfSigned: Bool) {
        self.trustSelfSigned = trustSelfSigned
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard trustSelfSigned, challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let originalHost = task.originalRequest?.url?.host?.lowercased(),
              let targetHost = request.url?.host?.lowercased(),
              originalHost != targetHost else {
            completionHandler(request)
            return
        }
        var sanitized = request
        sanitized.setValue(nil, forHTTPHeaderField: "Authorization")
        completionHandler(sanitized)
    }
}

/// `CloudProviderProtocol` implementation for WebDAV servers.
///
/// - Basic auth is sent on every request; digest auth follows the 401
///   challenge/retry flow (RFC 7616, MD5 and SHA-256).
/// - `PROPFIND` with `Depth: 1` drives listings; paths are percent-encoded so
///   CJK/space file names survive transport.
/// - `GET` supports byte ranges for the streaming proxy; servers that ignore
///   the `Range` header are handled by slicing the full body locally.
public final class WebDAVProvider: CloudProviderProtocol, @unchecked Sendable {
    public let account: CloudAccount
    private let configuration: WebDAVConfiguration
    private let session: URLSession
    private let digestLock = NSLock()
    private var digestNc = 0

    /// Creates a provider for `configuration`, bound to `account`.
    public init(account: CloudAccount, configuration: WebDAVConfiguration) {
        self.account = account
        self.configuration = configuration
        let delegate = WebDAVSessionDelegate(trustSelfSigned: configuration.trustSelfSigned)
        session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    // MARK: - CloudProviderProtocol

    public func testConnection() async throws {
        var request = try request(method: "PROPFIND", path: "/")
        request.setValue("0", forHTTPHeaderField: "Depth")
        request.httpBody = Self.propfindRequestBody
        _ = try await send(request, expectedStatuses: [207])
    }

    public func listDirectory(at path: String) async throws -> [CloudItem] {
        var request = try request(method: "PROPFIND", path: path)
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.propfindRequestBody
        let (data, _) = try await send(request, expectedStatuses: [207])

        let items = try MultistatusParser.parse(data)
        let selfTarget = try Self.requestTarget(baseURL: configuration.baseURL, path: path)
        let normalizedSelf = Self.withoutTrailingSlash(Self.normalize(Self.decodedHrefPath(selfTarget)))
        return items
            .filter { item in
                let normalizedItem = Self.withoutTrailingSlash(Self.normalize(Self.decodedHrefPath(item.href)))
                return normalizedItem != normalizedSelf
            }
            .map { item in
                let decodedPath = Self.decodedHrefPath(item.href)
                let name = decodedPath.split(separator: "/").last.map(String.init) ?? decodedPath
                return CloudItem(
                    id: decodedPath,
                    accountID: account.id,
                    name: item.displayName ?? name,
                    path: decodedPath,
                    isDirectory: item.isCollection,
                    fileSizeBytes: item.contentLength,
                    modifiedAt: item.lastModified,
                    fileExtension: item.isCollection ? nil : name.split(separator: ".").last.map(String.init))
            }
            .sorted { $0.path < $1.path }
    }

    public func fileInfo(at path: String) async throws -> CloudFileInfo {
        var request = try request(method: "PROPFIND", path: path)
        request.setValue("0", forHTTPHeaderField: "Depth")
        request.setValue("application/xml", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.propfindRequestBody
        let (data, _) = try await send(request, expectedStatuses: [207])
        guard let item = try MultistatusParser.parse(data).first else {
            throw CloudProviderError.notFound(path: path)
        }
        return CloudFileInfo(
            path: path,
            sizeBytes: item.contentLength ?? 0,
            modificationDate: item.lastModified,
            supportsByteRanges: true)
    }

    public func fetchBytes(at path: String, byteRange: Range<Int64>?) async throws -> Data {
        let request = try request(method: "GET", path: path)
        var ranged = request
        if let range = byteRange {
            ranged.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        }
        let (data, response) = try await send(ranged, expectedStatuses: [200, 206])
        if response.statusCode == 206 || byteRange == nil {
            return data
        }
        // Server ignored the Range header: slice the full body locally.
        let size = Int64(data.count)
        guard let range = byteRange, range.lowerBound >= 0, range.upperBound <= size else {
            throw CloudProviderError.rangeNotSatisfiable(path: path, sizeBytes: size)
        }
        return data.subdata(in: Int(range.lowerBound)..<Int(range.upperBound))
    }

    public func downloadFile(at path: String, to destinationURL: URL) async throws {
        let request = try request(method: "GET", path: path)
        let (data, _) = try await send(request, expectedStatuses: [200])
        try FileManager.default.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        try data.write(to: destinationURL, options: .atomic)
    }

    public func createDirectory(at path: String) async throws {
        let request = try request(method: "MKCOL", path: path)
        _ = try await send(request, expectedStatuses: [201, 405])
    }

    public func deleteItem(at path: String) async throws {
        let request = try request(method: "DELETE", path: path)
        _ = try await send(request, expectedStatuses: [204, 200])
    }

    public func moveItem(from sourcePath: String, to destinationPath: String) async throws {
        var request = try request(method: "MOVE", path: sourcePath)
        let destination = try Self.requestTarget(baseURL: configuration.baseURL, path: destinationPath)
        request.setValue(destination, forHTTPHeaderField: "Destination")
        _ = try await send(request, expectedStatuses: [201, 204])
    }

    // MARK: - Request plumbing

    private func request(method: String, path: String) throws -> URLRequest {
        let url = try Self.fullURL(baseURL: configuration.baseURL, path: path)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        if configuration.authMethod == .basic {
            let credentials = Data("\(configuration.username):\(configuration.password)".utf8)
            request.setValue("Basic \(credentials.base64EncodedString())", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private func send(_ original: URLRequest, expectedStatuses: [Int]) async throws -> (Data, HTTPURLResponse) {
        var request = original
        var (data, response) = try await perform(request)
        if response.statusCode == 401, configuration.authMethod == .digest {
            request = try digestRetryRequest(for: original, after: response)
            (data, response) = try await perform(request)
        }
        guard expectedStatuses.contains(response.statusCode) else {
            throw Self.error(forStatus: response.statusCode, path: request.url?.path ?? "")
        }
        return (data, response)
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw CloudProviderError.network(description: "Non-HTTP response")
            }
            return (data, http)
        } catch let error as CloudProviderError {
            throw error
        } catch {
            throw CloudProviderError.network(description: "\(error)")
        }
    }

    private func digestRetryRequest(for original: URLRequest, after response: HTTPURLResponse) throws -> URLRequest {
        guard let challengeHeader = response.value(forHTTPHeaderField: "WWW-Authenticate"),
              let challenge = DigestAuth.parseChallenge(challengeHeader) else {
            throw CloudProviderError.unauthorized(provider: "WebDAV")
        }
        var request = original
        request.setValue(nil, forHTTPHeaderField: "Authorization")
        let method = request.httpMethod ?? "GET"
        let target = request.url.flatMap {
            URLComponents(url: $0, resolvingAgainstBaseURL: false)?.percentEncodedPath
        } ?? "/"
        digestLock.lock()
        digestNc += 1
        let nonceCount = digestNc
        digestLock.unlock()
        let context = DigestRequestContext(
            method: method,
            requestTarget: target,
            username: configuration.username,
            password: configuration.password)
        let header = DigestAuth.authorizationHeader(
            for: context,
            challenge: challenge,
            nonceCount: nonceCount)
        request.setValue(header, forHTTPHeaderField: "Authorization")
        return request
    }

    private static func error(forStatus status: Int, path: String) -> CloudProviderError {
        switch status {
        case 401, 403:
            return .unauthorized(provider: "WebDAV")
        case 404:
            return .notFound(path: path)
        case 416:
            return .rangeNotSatisfiable(path: path, sizeBytes: 0)
        default:
            return .network(description: "HTTP \(status)")
        }
    }

    // MARK: - URL/path helpers

    static let propfindRequestBody = Data("""
    <?xml version="1.0"?>
    <d:propfind xmlns:d="DAV:"><d:prop><d:displayname/><d:resourcetype/>\
    <d:getcontentlength/><d:getlastmodified/></d:prop></d:propfind>
    """.utf8)

    static func fullURL(baseURL: URL, path: String) throws -> URL {
        let target = try requestTarget(baseURL: baseURL, path: path)
        guard let url = URL(string: target) else {
            throw CloudProviderError.unsupportedOperation(description: "Invalid path: \(path)")
        }
        return url
    }

    /// Absolute percent-encoded URL string for `path` under `baseURL`.
    static func requestTarget(baseURL: URL, path: String) throws -> String {
        let base = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let encoded = encodedPath(path)
        var target = base + encoded
        if path.hasSuffix("/") || path == "/" {
            target += "/"
        }
        return target
    }

    /// Percent-encodes every path segment (CJK/space safe).
    static func encodedPath(_ path: String) -> String {
        let segments = path.split(separator: "/", omittingEmptySubsequences: true)
        let encoded = segments.map { segment -> String in
            segment.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(segment)
        }
        let joined = encoded.joined(separator: "/")
        return path.hasPrefix("/") ? "/" + joined : joined
    }

    /// Decodes an href (absolute URL or path) into a normalized path.
    static func decodedHrefPath(_ href: String) -> String {
        let withoutScheme: String
        if let range = href.range(of: "://") {
            let after = href[range.upperBound...]
            if let slash = after.firstIndex(of: "/") {
                withoutScheme = String(after[slash...])
            } else {
                withoutScheme = "/"
            }
        } else {
            withoutScheme = href
        }
        let decoded = withoutScheme.removingPercentEncoding ?? withoutScheme
        let withoutQuery = decoded.split(separator: "?").first.map(String.init) ?? decoded
        return normalize(withoutQuery)
    }

    /// Collapses duplicate slashes and guarantees a leading slash.
    static func normalize(_ path: String) -> String {
        var collapsed = path.replacingOccurrences(of: "//", with: "/")
        while collapsed.contains("//") {
            collapsed = collapsed.replacingOccurrences(of: "//", with: "/")
        }
        guard collapsed.hasPrefix("/") else { return "/" + collapsed }
        return collapsed
    }

    /// Drops the trailing slash (except for the root path).
    static func withoutTrailingSlash(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}
