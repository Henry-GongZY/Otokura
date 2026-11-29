import Foundation
import Network
import PanMusicCore
@testable import PanMusicCloud

/// Minimal in-process WebDAV server used to exercise `WebDAVProvider`
/// end-to-end (PROPFIND, GET+Range, Basic/Digest auth) without real servers.
final class MockWebDAVServer: @unchecked Sendable {
    enum AuthMode {
        case none
        case basic
        case digest
    }

    struct HTTPRequest {
        var method: String
        var target: String
        var headers: [String: String]
        var body: Data
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "mock.webdav.server")
    private let lock = NSLock()
    private var files: [String: Data] = [:]
    private var directories: Set<String> = []
    private(set) var authMode: AuthMode = .basic
    private(set) var username = "henry"
    private(set) var password = "密码123"
    private(set) var requestLog: [LoggedRequest] = []
    private let readySemaphore = DispatchSemaphore(value: 0)
    private let realm = "panmusic"
    private let nonce = "dcd98b7152d2d312a3f4b6d1a1f3c4d5"

    var port: UInt16 { listener.port?.rawValue ?? 0 }
    var baseURL: URL? {
        URL(string: "http://127.0.0.1:\(port)/dav")
    }

    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready, .failed:
                self?.readySemaphore.signal()
            default:
                break
            }
        }
        listener.start(queue: queue)
        _ = readySemaphore.wait(timeout: .now() + .seconds(3))
    }

    func stop() {
        listener.cancel()
    }

    // MARK: - Fixtures

    func seedFile(_ path: String, content: String) {
        lock.lock()
        defer { lock.unlock() }
        files[normalized(path)] = Data(content.utf8)
    }

    func seedDirectory(_ path: String) {
        lock.lock()
        defer { lock.unlock() }
        directories.insert(normalized(path))
    }

    func setAuthMode(_ mode: AuthMode) {
        lock.lock()
        defer { lock.unlock() }
        authMode = mode
    }

    // MARK: - Connection handling

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        var buffer = Data()
        func receive() {
            let maxBytes = 65_000
            connection.receive(minimumIncompleteLength: 1, maximumLength: maxBytes) { [weak self] data, _, fin, error in
                guard let self else {
                    connection.cancel()
                    return
                }
                if let data {
                    buffer.append(data)
                }
                if let request = Self.tryParse(buffer) {
                    let response = self.route(request)
                    connection.send(content: response, completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                    return
                }
                if error == nil, !fin {
                    receive()
                } else {
                    connection.cancel()
                }
            }
        }
        receive()
    }

    // MARK: - Routing

    private func route(_ request: HTTPRequest) -> Data {
        lock.lock()
        requestLog.append(LoggedRequest(
            method: request.method,
            target: request.target,
            authorization: request.headers["authorization"]))
        let auth = authMode
        let user = username
        let pass = password
        lock.unlock()

        let identity = MockIdentity(mode: auth, username: user, password: pass)
        switch checkAuth(request.headers["authorization"], request: request, identity: identity) {
        case .failure(let challenge):
            return httpResponse(status: "401 Unauthorized", headers: ["WWW-Authenticate": challenge], body: Data())
        case .success:
            break
        }

        let path = request.target.removingPercentEncoding ?? request.target
        switch request.method {
        case "PROPFIND":
            let depth = Int(request.headers["depth"] ?? "1") ?? 1
            return propfindResponse(path: path, depth: depth)
        case "GET", "HEAD":
            return getResponse(
                path: path,
                rangeHeader: request.headers["range"],
                includeBody: request.method == "GET")
        case "MKCOL":
            lock.lock()
            directories.insert(normalized(path))
            lock.unlock()
            return httpResponse(status: "201 Created", headers: [:], body: Data())
        case "DELETE":
            let target = normalized(path)
            lock.lock()
            files.removeValue(forKey: target)
            files = files.filter { !$0.key.hasPrefix(target + "/") }
            directories.remove(target)
            directories = directories.filter { !$0.hasPrefix(target + "/") }
            lock.unlock()
            return httpResponse(status: "204 No Content", headers: [:], body: Data())
        case "MOVE":
            let destination = request.headers["destination"] ?? ""
            let destinationPath = WebDAVProvider.decodedHrefPath(destination)
            lock.lock()
            if let data = files.removeValue(forKey: normalized(path)) {
                files[normalized(destinationPath)] = data
            }
            lock.unlock()
            return httpResponse(status: "201 Created", headers: [:], body: Data())
        default:
            return httpResponse(status: "405 Method Not Allowed", headers: [:], body: Data())
        }
    }

    // MARK: - Auth

    private enum AuthResult {
        case success
        case failure(challengeHeader: String)
    }

    private func checkAuth(
        _ authorization: String?,
        request: HTTPRequest,
        identity: MockIdentity
    ) -> AuthResult {
        switch identity.mode {
        case .none:
            return .success
        case .basic:
            let expected = "Basic "
                + Data("\(identity.username):\(identity.password)".utf8).base64EncodedString()
            return authorization == expected
                ? .success
                : .failure(challengeHeader: "Basic realm=\"\(realm)\"")
        case .digest:
            let challengeHeader = "Digest realm=\"\(realm)\", nonce=\"\(nonce)\", qop=\"auth\", algorithm=MD5"
            guard let authorization, authorization.hasPrefix("Digest ") else {
                return .failure(challengeHeader: challengeHeader)
            }
            let params = DigestAuth.parseParameters(String(authorization.dropFirst("Digest ".count)))
            guard params["username"] == identity.username,
                  let response = params["response"],
                  let ncValue = params["nc"],
                  let cnonce = params["cnonce"] else {
                return .failure(challengeHeader: challengeHeader)
            }
            let challenge = DigestChallenge(realm: realm, nonce: nonce, qop: "auth", algorithm: "MD5")
            let context = DigestRequestContext(
                method: request.method,
                requestTarget: request.target,
                username: identity.username,
                password: identity.password)
            let expected = DigestAuth.expectedResponse(
                context: context,
                challenge: challenge,
                ncValue: ncValue,
                cnonce: cnonce)
            return response == expected ? .success : .failure(challengeHeader: challengeHeader)
        }
    }

    // MARK: - PROPFIND

    private func propfindResponse(path: String, depth: Int) -> Data {
        lock.lock()
        let targetExists = isDirectoryPath(normalized(path)) || files[normalized(path)] != nil
        let entries = self.entries(under: path, depth: depth)
        lock.unlock()
        guard targetExists, !entries.isEmpty else {
            return httpResponse(status: "404 Not Found", headers: [:], body: Data())
        }

        var xml = "<?xml version=\"1.0\" encoding=\"utf-8\"?><D:multistatus xmlns:D=\"DAV:\">"
        for entry in entries {
            xml += "<D:response><D:href>\(entry.href)</D:href><D:propstat><D:prop>"
            xml += "<D:displayname>\(entry.name)</D:displayname>"
            if entry.isDirectory {
                xml += "<D:resourcetype><D:collection/></D:resourcetype>"
            } else {
                xml += "<D:resourcetype/>"
                if let size = entry.size {
                    xml += "<D:getcontentlength>\(size)</D:getcontentlength>"
                }
            }
            xml += "<D:getlastmodified>Wed, 21 Oct 2026 07:28:00 GMT</D:getlastmodified>"
            xml += "</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>"
        }
        xml += "</D:multistatus>"
        return httpResponse(
            status: "207 Multi-Status",
            headers: ["Content-Type": "application/xml"],
            body: Data(xml.utf8))
    }

    private func entries(under path: String, depth: Int) -> [PropfindEntry] {
        let normalized = normalized(path)
        let isDir = isDirectoryPath(normalized)
        var results: [PropfindEntry] = []

        let selfHref = isDir ? normalized + "/" : normalized
        let selfName = normalized.split(separator: "/").last.map(String.init) ?? "/"
        let selfSize = isDir ? nil : files[normalized].map { Int64($0.count) }
        results.append(PropfindEntry(href: selfHref, name: selfName, isDirectory: isDir, size: selfSize))

        guard depth >= 1, isDir else { return results }
        let prefix = normalized.hasSuffix("/") ? normalized : normalized + "/"

        var impliedDirectories = Set(directories)
        for filePath in files.keys {
            var components = filePath.split(separator: "/").map(String.init)
            components.removeLast()
            var accumulated = ""
            for component in components {
                accumulated += "/" + component
                impliedDirectories.insert(accumulated)
            }
        }

        for (filePath, data) in files where filePath.hasPrefix(prefix) {
            let remainder = String(filePath.dropFirst(prefix.count))
            if !remainder.contains("/") {
                let entry = PropfindEntry(
                    href: filePath, name: lastComponent(of: filePath),
                    isDirectory: false, size: Int64(data.count))
                results.append(entry)
            }
        }
        for dirPath in impliedDirectories where dirPath.hasPrefix(prefix) && dirPath != normalized {
            let remainder = String(dirPath.dropFirst(prefix.count))
            if !remainder.contains("/") {
                let entry = PropfindEntry(
                    href: dirPath + "/", name: lastComponent(of: dirPath),
                    isDirectory: true, size: nil)
                results.append(entry)
            }
        }
        return results
    }

    // MARK: - GET/HEAD

    private func getResponse(path: String, rangeHeader: String?, includeBody: Bool) -> Data {
        lock.lock()
        let data = files[normalized(path)]
        lock.unlock()
        guard let data else {
            return httpResponse(status: "404 Not Found", headers: [:], body: Data())
        }

        var status = "200 OK"
        var body = data
        var headers: [String: String] = ["Content-Type": "application/octet-stream"]
        if let rangeHeader,
           let range = Self.parseRange(rangeHeader, total: Int64(data.count)) {
            let slice = data.subdata(in: Int(range.lowerBound)..<Int(range.upperBound + 1))
            status = "206 Partial Content"
            body = slice
            headers["Content-Range"] = "bytes \(range.lowerBound)-\(range.upperBound)/\(data.count)"
        }
        if !includeBody {
            body = Data()
        }
        return httpResponse(status: status, headers: headers, body: body)
    }

    // MARK: - Helpers

    private func isDirectoryPath(_ path: String) -> Bool {
        if directories.contains(path) { return true }
        let prefix = path.hasSuffix("/") ? path : path + "/"
        if files.keys.contains { $0.hasPrefix(prefix) } { return true }
        return directories.contains { $0.hasPrefix(prefix) }
    }

    private func lastComponent(of path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? "/"
    }

    private func normalized(_ path: String) -> String {
        var collapsed = WebDAVProvider.normalize(path)
        while collapsed.count > 1 && collapsed.hasSuffix("/") {
            collapsed.removeLast()
        }
        return collapsed
    }
}
