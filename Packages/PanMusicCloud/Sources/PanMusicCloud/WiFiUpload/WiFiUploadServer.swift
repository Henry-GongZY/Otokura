import Foundation
import Network
import PanMusicCore

/// Embedded HTTP/1.1 server built on `Network.framework` for wireless LAN audio uploads.
///
/// Serves a drag-and-drop web UI at `GET /`, lists uploaded files at `GET /api/files`,
/// and accepts `multipart/form-data` (or raw `X-File-Name`) uploads at `POST /api/upload`,
/// persisting audio files to `uploadDirectory` and auto-indexing them into `repository`.
public actor WiFiUploadServer {
    private let uploadDirectory: URL
    private let repository: (any LibraryRepositoryProtocol)?
    private let preferredPort: UInt16
    private let loopbackOnly: Bool
    private let maxUploadBytes: Int64
    private let hostAddressProvider: @Sendable () -> String

    private let listenerQueue = DispatchQueue(label: "panmusic.wifi-upload.listener")
    private var listener: NWListener?
    private var activePort: UInt16 = 0
    private var running = false
    private var records: [WiFiUploadRecord] = []
    private var streamContinuations: [UUID: AsyncStream<WiFiUploadRecord>.Continuation] = [:]

    /// Creates a Wi-Fi upload server saving incoming tracks into `uploadDirectory`.
    /// Pass `port: 0` to let the OS assign an available ephemeral port.
    public init(
        uploadDirectory: URL,
        repository: (any LibraryRepositoryProtocol)? = nil,
        port: UInt16 = 0,
        loopbackOnly: Bool = false,
        maxUploadBytes: Int64 = 512 * 1024 * 1024,
        hostAddressProvider: @escaping @Sendable () -> String = WiFiNetworkAddressResolver.primaryLANIPv4
    ) {
        self.uploadDirectory = uploadDirectory
        self.repository = repository
        self.preferredPort = port
        self.loopbackOnly = loopbackOnly
        self.maxUploadBytes = maxUploadBytes
        self.hostAddressProvider = hostAddressProvider
    }

    // MARK: - Lifecycle

    /// Starts the HTTP listener and returns the LAN URL users can open in a browser.
    @discardableResult
    public func start() throws -> URL {
        if running, let existing = serverURL() {
            return existing
        }
        try FileManager.default.createDirectory(at: uploadDirectory, withIntermediateDirectories: true)

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        if loopbackOnly {
            parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        }

        let nwPort: NWEndpoint.Port = preferredPort == 0
            ? .any
            : (NWEndpoint.Port(rawValue: preferredPort) ?? .any)
        let newListener = try NWListener(using: parameters, on: nwPort)
        let ready = DispatchSemaphore(value: 0)

        newListener.newConnectionHandler = { [weak self] connection in
            Task { await self?.accept(connection) }
        }
        newListener.stateUpdateHandler = { state in
            if case .ready = state { ready.signal() }
            if case .failed = state { ready.signal() }
        }
        newListener.start(queue: listenerQueue)
        _ = ready.wait(timeout: .now() + .seconds(3))

        let boundPort = newListener.port?.rawValue ?? 0
        guard boundPort > 0 else {
            newListener.cancel()
            throw WiFiUploadError.listenerFailed("Unable to bind Wi-Fi upload HTTP port")
        }

        listener = newListener
        activePort = boundPort
        running = true
        guard let url = serverURL() else {
            throw WiFiUploadError.listenerFailed("Unable to construct server URL")
        }
        return url
    }

    /// Stops the HTTP listener and finishes active upload streams.
    public func stop() {
        listener?.cancel()
        listener = nil
        activePort = 0
        running = false
        let continuations = streamContinuations.values
        streamContinuations.removeAll()
        for continuation in continuations {
            continuation.finish()
        }
    }

    /// Returns whether the HTTP listener is currently accepting connections.
    public func isRunning() -> Bool {
        running
    }

    /// Returns the currently bound port (`0` when stopped).
    public func port() -> UInt16 {
        activePort
    }

    /// Returns the reachable browser URL (`http://<host>:<port>/`) while running.
    public func serverURL() -> URL? {
        guard running, activePort > 0 else { return nil }
        let host = loopbackOnly ? "127.0.0.1" : hostAddressProvider()
        return URL(string: "http://\(host):\(activePort)/")
    }

    /// Returns all records uploaded during the current server lifetime, newest first.
    public func uploadedRecords() -> [WiFiUploadRecord] {
        records
    }

    /// Returns a live stream emitting each `WiFiUploadRecord` as soon as it is saved and indexed.
    public func uploadsStream() -> AsyncStream<WiFiUploadRecord> {
        let token = UUID()
        return AsyncStream { continuation in
            streamContinuations[token] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeStream(token: token) }
            }
        }
    }

    // MARK: - Connection handling & routing

    private func removeStream(token: UUID) {
        streamContinuations.removeValue(forKey: token)
    }

    private func accept(_ connection: NWConnection) {
        let maxBytes = maxUploadBytes
        let reader = HTTPConnectionReader(connection: connection, maxBodyBytes: maxBytes)
        reader.readRequest { [weak self] result in
            Task {
                guard let self else {
                    connection.cancel()
                    return
                }
                let responseData = await self.handleConnectionResult(result)
                Self.sendResponse(responseData, over: connection)
            }
        }
    }

    private func handleConnectionResult(_ result: Result<ParsedHTTPRequest, any Error>) async -> Data {
        switch result {
        case .success(let request):
            return await route(request)
        case .failure(let error):
            if case WiFiUploadError.payloadTooLarge = error {
                return Self.jsonResponse(status: 413, reason: "Payload Too Large", body: ["error": "Payload too large"])
            }
            return Self.jsonResponse(status: 400, reason: "Bad Request", body: ["error": "\(error)"])
        }
    }

    private func route(_ request: ParsedHTTPRequest) async -> Data {
        if request.method == "OPTIONS" {
            return Self.httpResponse(status: 204, reason: "No Content", contentType: "text/plain", body: Data())
        }
        switch (request.method, request.path) {
        case ("GET", "/"), ("GET", "/index.html"):
            return Self.httpResponse(
                status: 200,
                reason: "OK",
                contentType: "text/html; charset=utf-8",
                body: WiFiUploadWebPage.htmlData
            )
        case ("GET", "/api/files"):
            let payload = (try? JSONEncoder().encode(records)) ?? Data("[]".utf8)
            return Self.httpResponse(status: 200, reason: "OK", contentType: "application/json", body: payload)
        case ("POST", "/api/upload"), ("POST", "/upload"):
            return await handleUpload(request)
        default:
            return Self.jsonResponse(status: 404, reason: "Not Found", body: ["error": "Not found"])
        }
    }

    private func handleUpload(_ request: ParsedHTTPRequest) async -> Data {
        do {
            let parts = try extractUploadedParts(from: request)
            guard !parts.isEmpty else {
                return Self.jsonResponse(status: 400, reason: "Bad Request", body: ["error": "No files uploaded"])
            }

            var savedRecords: [WiFiUploadRecord] = []
            for part in parts {
                let ext = URL(fileURLWithPath: part.filename).pathExtension.lowercased()
                guard AudioFormat(fileExtension: ext) != .unknown else {
                    throw WiFiUploadError.unsupportedFormat(part.filename)
                }
                let record = try await persistAndIndex(part)
                savedRecords.append(record)
                records.insert(record, at: 0)
                broadcast(record)
            }

            let responseBody = (try? JSONEncoder().encode(savedRecords)) ?? Data("[]".utf8)
            return Self.httpResponse(status: 200, reason: "OK", contentType: "application/json", body: responseBody)
        } catch let error as WiFiUploadError {
            if case .unsupportedFormat(let name) = error {
                return Self.jsonResponse(
                    status: 415,
                    reason: "Unsupported Media Type",
                    body: ["error": "Unsupported audio format: \(name)"]
                )
            }
            return Self.jsonResponse(status: 400, reason: "Bad Request", body: ["error": "\(error)"])
        } catch {
            return Self.jsonResponse(status: 500, reason: "Internal Server Error", body: ["error": "\(error)"])
        }
    }

    private func extractUploadedParts(from request: ParsedHTTPRequest) throws -> [UploadedFilePart] {
        if let contentType = request.headers["content-type"],
           let boundary = MultipartFormParser.extractBoundary(from: contentType) {
            return try MultipartFormParser.parseMultipartFiles(body: request.body, boundary: boundary)
        }
        if let rawName = request.headers["x-file-name"], !rawName.isEmpty {
            let filename = MultipartFormParser.sanitizeFilename(rawName)
            return [UploadedFilePart(
                fieldName: "file",
                filename: filename,
                contentType: request.headers["content-type"],
                data: request.body
            )]
        }
        throw WiFiUploadError.invalidRequest("Expected multipart/form-data or X-File-Name header")
    }

    private func persistAndIndex(_ part: UploadedFilePart) async throws -> WiFiUploadRecord {
        let destination = uniqueDestinationURL(for: part.filename)
        try FileManager.default.createDirectory(at: uploadDirectory, withIntermediateDirectories: true)
        try part.data.write(to: destination, options: .atomic)

        let actualName = destination.lastPathComponent
        let fileSize = Int64(part.data.count)
        let ext = destination.pathExtension.lowercased()
        let title = destination.deletingPathExtension().lastPathComponent
        var trackID: UUID?

        if let repository {
            let track = Track(
                title: title.isEmpty ? actualName : title,
                quality: AudioQualityInfo(format: AudioFormat(fileExtension: ext)),
                fileName: actualName,
                filePath: destination.path,
                fileSizeBytes: fileSize,
                addedAt: Date()
            )
            try await repository.upsert(track: track)
            trackID = track.id
        }

        return WiFiUploadRecord(
            fileName: actualName,
            savedURL: destination,
            fileSizeBytes: fileSize,
            trackID: trackID
        )
    }

    private func uniqueDestinationURL(for filename: String) -> URL {
        let candidate = uploadDirectory.appendingPathComponent(filename)
        guard FileManager.default.fileExists(atPath: candidate.path) else { return candidate }
        let base = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        for suffix in 1...999 {
            let nextName = ext.isEmpty ? "\(base) (\(suffix))" : "\(base) (\(suffix)).\(ext)"
            let nextURL = uploadDirectory.appendingPathComponent(nextName)
            if !FileManager.default.fileExists(atPath: nextURL.path) {
                return nextURL
            }
        }
        return uploadDirectory.appendingPathComponent("\(UUID().uuidString)-\(filename)")
    }

    private func broadcast(_ record: WiFiUploadRecord) {
        for continuation in streamContinuations.values {
            continuation.yield(record)
        }
    }

    // MARK: - HTTP response formatting

    private static func jsonResponse(status: Int, reason: String, body: [String: String]) -> Data {
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
        return httpResponse(status: status, reason: reason, contentType: "application/json", body: data)
    }

    private static func httpResponse(status: Int, reason: String, contentType: String, body: Data) -> Data {
        let header = [
            "HTTP/1.1 \(status) \(reason)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Access-Control-Allow-Origin: *",
            "Access-Control-Allow-Methods: GET, POST, OPTIONS",
            "Access-Control-Allow-Headers: Content-Type, X-File-Name",
            "Connection: close",
            "",
            "",
        ].joined(separator: "\r\n")
        var data = Data(header.utf8)
        data.append(body)
        return data
    }

    private static func sendResponse(_ data: Data, over connection: NWConnection) {
        connection.send(content: data, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
