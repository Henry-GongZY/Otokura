import Foundation
import Network
import PanMusicCore

/// Local HTTP server exposing cloud-backed audio files on `127.0.0.1`.
///
/// Remote tracks are registered with `register(provider:remotePath:)`, which
/// returns a loopback URL that native players (`AVAudioFile`, etc.) can open
/// like a local file. `Range` requests are answered from `ChunkCacheManager`,
/// falling back to provider byte fetches for cache misses.
public actor LocalStreamingProxy {
    /// One registered remote resource.
    struct ResourceEntry {
        let provider: any CloudProviderProtocol
        let remotePath: String
        let fileHash: String
        let totalBytes: Int64
    }

    private let cache: ChunkCacheManager
    private var listener: NWListener?
    private let connectionQueue = DispatchQueue(label: "panmusic.streaming-proxy")
    private(set) var resources: [String: ResourceEntry] = [:]
    private(set) var port: UInt16 = 0
    private var running = false

    /// Creates a proxy backed by `cache`; call `start()` before registering.
    public init(cache: ChunkCacheManager) {
        self.cache = cache
    }

    // MARK: - Lifecycle

    /// Binds a loopback TCP listener on a random port.
    public func start() throws {
        guard !running else { return }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let newListener = try NWListener(using: parameters, on: .any)
        let ready = DispatchSemaphore(value: 0)
        newListener.newConnectionHandler = { [weak self] connection in
            Task { await self?.accept(connection) }
        }
        newListener.stateUpdateHandler = { state in
            if case .ready = state { ready.signal() }
            if case .failed = state { ready.signal() }
        }
        newListener.start(queue: connectionQueue)
        _ = ready.wait(timeout: .now() + .seconds(3))
        port = newListener.port?.rawValue ?? 0
        listener = newListener
        running = port > 0
        guard running else {
            throw CloudProviderError.unsupportedOperation(description: "Proxy listener failed to start")
        }
    }

    /// Stops the listener and forgets all registrations.
    public func stop() {
        listener?.cancel()
        listener = nil
        resources.removeAll()
        port = 0
        running = false
    }

    // MARK: - Registration

    /// Registers `remotePath` on `provider` and returns its loopback URL.
    public func register(provider: any CloudProviderProtocol, remotePath: String) async throws -> URL {
        guard running else {
            throw CloudProviderError.unsupportedOperation(description: "Proxy not started")
        }
        let info = try await provider.fileInfo(at: remotePath)
        let token = UUID().uuidString
        resources[token] = ResourceEntry(
            provider: provider,
            remotePath: remotePath,
            fileHash: ChunkCacheManager.fileHash(for: remotePath),
            totalBytes: info.sizeBytes)
        return URL(string: "http://127.0.0.1:\(port)/\(token)")
            ?? URL(fileURLWithPath: "/invalid")
    }

    /// Removes one registration.
    public func unregister(token: String) {
        resources.removeValue(forKey: token)
    }

    // MARK: - Connection handling

    private func accept(_ connection: NWConnection) {
        connection.start(queue: connectionQueue)
        var buffer = Data()
        func receive() {
            let maxBytes = 65_000
            connection.receive(minimumIncompleteLength: 1, maximumLength: maxBytes) { [weak self] data, _, fin, error in
                if let data {
                    buffer.append(data)
                }
                if let request = Self.tryParse(buffer) {
                    Task { await self?.respond(to: request, on: connection) }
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

    private func respond(to request: HTTPRequest, on connection: NWConnection) async {
        let response = await buildResponse(for: request)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    /// Builds the HTTP response for one request (proxy state is actor-safe).
    private func buildResponse(for request: HTTPRequest) async -> Data {
        let token = request.target.split(separator: "/").last.map(String.init) ?? ""
        guard let entry = resources[String(token)] else {
            return Self.httpResponse(status: "404 Not Found", headers: [:], body: Data())
        }

        if request.method == "HEAD" {
            let headers = ["Accept-Ranges": "bytes", "Content-Length": "\(entry.totalBytes)"]
            return Self.httpResponse(status: "200 OK", headers: headers, body: Data())
        }
        guard request.method == "GET" else {
            return Self.httpResponse(status: "405 Method Not Allowed", headers: [:], body: Data())
        }

        let range = Self.requestRange(header: request.headers["range"], totalBytes: entry.totalBytes)
        do {
            let body = try await assembleBytes(entry: entry, range: range)
            let headers: [String: String]
            let status: String
            if request.headers["range"] != nil {
                status = "206 Partial Content"
                headers = [
                    "Accept-Ranges": "bytes",
                    "Content-Range": "bytes \(range.lowerBound)-\(range.upperBound)/\(entry.totalBytes)",
                ]
            } else {
                status = "200 OK"
                headers = ["Accept-Ranges": "bytes"]
            }
            return Self.httpResponse(status: status, headers: headers, body: body)
        } catch let error as CloudProviderError {
            switch error {
            case .notFound:
                return Self.httpResponse(status: "404 Not Found", headers: [:], body: Data())
            case .rangeNotSatisfiable:
                return Self.httpResponse(
                    status: "416 Range Not Satisfiable",
                    headers: ["Content-Range": "bytes */\(entry.totalBytes)"],
                    body: Data())
            default:
                return Self.httpResponse(status: "502 Bad Gateway", headers: [:], body: Data())
            }
        } catch {
            return Self.httpResponse(status: "500 Internal Server Error", headers: [:], body: Data())
        }
    }

    /// Assembles `[range.lowerBound, range.upperBound]` from cached chunks,
    /// fetching misses from the provider and storing them for reuse.
    private func assembleBytes(entry: ResourceEntry, range: ClosedRange<Int64>) async throws -> Data {
        let chunkSize = Int64(ChunkCacheManager.chunkSizeBytes)
        var output = Data()
        var offset = range.lowerBound
        while offset <= range.upperBound {
            let index = Int(offset / chunkSize)
            let chunkStart = Int64(index) * chunkSize
            let chunkEnd = min(chunkStart + chunkSize - 1, entry.totalBytes - 1)
            let chunk: Data
            if let cached = await cache.cachedChunk(fileHash: entry.fileHash, index: index) {
                chunk = cached
            } else {
                let fetched = try await entry.provider.fetchBytes(
                    at: entry.remotePath,
                    byteRange: chunkStart..<(chunkEnd + 1))
                try? await cache.storeChunk(fetched, fileHash: entry.fileHash, index: index)
                chunk = fetched
            }
            let lowerInChunk = Int(max(0, offset - chunkStart))
            let upperInChunk = min(chunk.count, Int(range.upperBound - chunkStart) + 1)
            if lowerInChunk < upperInChunk {
                output.append(chunk.subdata(in: lowerInChunk..<upperInChunk))
            }
            offset = chunkEnd + 1
        }
        return output
    }
}

// MARK: - HTTP plumbing

extension LocalStreamingProxy {
    struct HTTPRequest {
        var method: String
        var target: String
        var headers: [String: String]
    }

    /// Extracts a complete request once its headers are buffered (no bodies).
    static func tryParse(_ buffer: Data) -> HTTPRequest? {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerEnd = buffer.range(of: separator) else { return nil }
        let headerText = String(data: buffer[..<headerEnd.lowerBound], encoding: .utf8) ?? ""
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }
        return HTTPRequest(method: String(parts[0]), target: String(parts[1]), headers: headers)
    }

    /// Parses `bytes=a-b`, `bytes=a-` and `bytes=-suffix` into a closed range
    /// clamped to the file size.
    static func requestRange(header: String?, totalBytes: Int64) -> ClosedRange<Int64> {
        let last = max(totalBytes - 1, 0)
        guard let header, header.hasPrefix("bytes=") else { return 0...last }
        let spec = String(header.dropFirst("bytes=".count))
        if spec.hasPrefix("-"), let suffix = Int64(spec.dropFirst()) {
            let start = max(totalBytes - suffix, 0)
            return start...last
        }
        let parts = spec.split(separator: "-", omittingEmptySubsequences: false)
        guard let first = parts.first, let lower = Int64(first), lower <= last else { return 0...last }
        if parts.count >= 2, let upper = Int64(parts[1]), upper <= last {
            return lower...max(upper, lower)
        }
        return lower...last
    }

    /// Serializes an HTTP/1.1 response with `Connection: close`.
    static func httpResponse(status: String, headers: [String: String], body: Data) -> Data {
        var text = "HTTP/1.1 \(status)\r\n"
        var allHeaders = headers
        if allHeaders["Content-Length"] == nil {
            allHeaders["Content-Length"] = "\(body.count)"
        }
        allHeaders["Connection"] = "close"
        for (key, value) in allHeaders {
            text += "\(key): \(value)\r\n"
        }
        text += "\r\n"
        return Data(text.utf8) + body
    }
}
