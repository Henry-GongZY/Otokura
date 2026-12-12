import Foundation
import Network

/// Parsed HTTP/1.1 request received by `WiFiUploadServer`.
struct ParsedHTTPRequest: Sendable {
    let method: String
    let path: String
    /// Lowercased header names mapped to trimmed values.
    let headers: [String: String]
    let body: Data
}

/// One uploaded file extracted from a `multipart/form-data` or raw upload request.
struct UploadedFilePart: Equatable, Sendable {
    let fieldName: String
    let filename: String
    let contentType: String?
    let data: Data
}

/// Parsed HTTP request head (request line + headers + start offset of the body).
struct ParsedHTTPHead: Sendable {
    let method: String
    let path: String
    let headers: [String: String]
    let bodyOffset: Int
}

/// Binary-safe HTTP header and `multipart/form-data` parser for Wi-Fi audio uploads.
enum MultipartFormParser {
    private static let headerDelimiter = Data("\r\n\r\n".utf8)
    private static let crlf = Data("\r\n".utf8)

    /// Parses request line and headers from `buffer` when `\r\n\r\n` has arrived.
    /// Returns `nil` if headers are still incomplete.
    static func parseHead(from buffer: Data) throws -> ParsedHTTPHead? {
        guard let separatorRange = buffer.range(of: headerDelimiter) else {
            return nil
        }
        let headerData = buffer.subdata(in: 0..<separatorRange.lowerBound)
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            throw WiFiUploadError.invalidRequest("Non-UTF8 HTTP headers")
        }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            throw WiFiUploadError.invalidRequest("Empty request line")
        }
        let tokens = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard tokens.count >= 2 else {
            throw WiFiUploadError.invalidRequest("Malformed request line: \(requestLine)")
        }
        let method = String(tokens[0]).uppercased()
        let rawTarget = String(tokens[1])
        let path = rawTarget.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawTarget

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        return ParsedHTTPHead(method: method, path: path, headers: headers, bodyOffset: separatorRange.upperBound)
    }

    /// Extracts the `boundary` parameter from a `multipart/form-data` `Content-Type` header.
    static func extractBoundary(from contentType: String) -> String? {
        let parts = contentType.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.first?.lowercased() == "multipart/form-data" else { return nil }
        for part in parts.dropFirst() {
            let lower = part.lowercased()
            if lower.hasPrefix("boundary=") {
                var value = String(part.dropFirst("boundary=".count)).trimmingCharacters(in: .whitespaces)
                if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                    value = String(value.dropFirst().dropLast())
                }
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    /// Parses all file parts from a `multipart/form-data` body using binary boundary matching.
    static func parseMultipartFiles(body: Data, boundary: String) throws -> [UploadedFilePart] {
        let delimiter = Data("--\(boundary)".utf8)
        var parts: [UploadedFilePart] = []
        var searchStart = body.startIndex

        while let boundaryRange = body.range(of: delimiter, in: searchStart..<body.endIndex) {
            let afterBoundary = boundaryRange.upperBound
            if afterBoundary + 2 <= body.endIndex,
               body[afterBoundary] == UInt8(ascii: "-"),
               body[afterBoundary + 1] == UInt8(ascii: "-") {
                break
            }

            var partStart = afterBoundary
            if partStart + 2 <= body.endIndex, body.subdata(in: partStart..<(partStart + 2)) == crlf {
                partStart += 2
            }

            guard let nextBoundary = body.range(of: delimiter, in: partStart..<body.endIndex) else {
                break
            }
            var partEnd = nextBoundary.lowerBound
            if partEnd >= partStart + 2, body.subdata(in: (partEnd - 2)..<partEnd) == crlf {
                partEnd -= 2
            }

            let rawPart = body.subdata(in: partStart..<partEnd)
            if let filePart = parseSinglePart(rawPart) {
                parts.append(filePart)
            }
            searchStart = nextBoundary.lowerBound
        }

        return parts
    }

    /// Sanitizes an uploaded filename so it cannot escape `uploadDirectory`.
    static func sanitizeFilename(_ raw: String) -> String {
        let decoded = raw.removingPercentEncoding ?? raw
        let normalized = decoded.replacingOccurrences(of: "\\", with: "/")
        let lastComponent = normalized
            .split(separator: "/", omittingEmptySubsequences: true)
            .last
            .map(String.init) ?? ""
        let trimmed = lastComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\0", with: "")
        if trimmed.isEmpty || trimmed == "." || trimmed == ".." {
            return "upload-\(UUID().uuidString.prefix(8)).bin"
        }
        return trimmed
    }

    // MARK: - Internals

    private static func parseSinglePart(_ partData: Data) -> UploadedFilePart? {
        guard let split = partData.range(of: headerDelimiter) else { return nil }
        let headerBytes = partData.subdata(in: 0..<split.lowerBound)
        guard let headerText = String(data: headerBytes, encoding: .utf8) else { return nil }

        var headers: [String: String] = [:]
        for line in headerText.components(separatedBy: "\r\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        guard let disposition = headers["content-disposition"],
              let filename = extractDispositionParameter("filename", from: disposition),
              !filename.isEmpty else {
            return nil
        }
        let fieldName = extractDispositionParameter("name", from: disposition) ?? "file"
        let payload = partData.subdata(in: split.upperBound..<partData.endIndex)
        return UploadedFilePart(
            fieldName: fieldName,
            filename: sanitizeFilename(filename),
            contentType: headers["content-type"],
            data: payload
        )
    }

    private static func extractDispositionParameter(_ name: String, from header: String) -> String? {
        let prefix = "\(name)="
        for segment in header.split(separator: ";") {
            let trimmed = segment.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix(prefix.lowercased()) {
                var value = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                    value = String(value.dropFirst().dropLast())
                }
                return value
            }
        }
        return nil
    }
}

/// Serialized per-connection HTTP/1.1 reader handling incremental TCP reads safely under Swift 6.
final class HTTPConnectionReader: @unchecked Sendable {
    private let connection: NWConnection
    private let maxBodyBytes: Int64
    private let queue = DispatchQueue(label: "panmusic.wifi-upload.conn")
    private var buffer = Data()
    private var parsedHead: ParsedHTTPHead?
    private var expectedContentLength: Int = 0
    private var completion: (@Sendable (Result<ParsedHTTPRequest, any Error>) -> Void)?

    init(connection: NWConnection, maxBodyBytes: Int64) {
        self.connection = connection
        self.maxBodyBytes = maxBodyBytes
    }

    func readRequest(completion: @escaping @Sendable (Result<ParsedHTTPRequest, any Error>) -> Void) {
        self.completion = completion
        connection.start(queue: queue)
        receiveChunk()
    }

    private func receiveChunk() {
        connection.receive(
            minimumIncompleteLength: 1,
            maximumLength: 64 * 1024
        ) { data, _, isComplete, err in
            if let data {
                self.buffer.append(data)
            }
            if let err {
                self.finish(.failure(WiFiUploadError.invalidRequest("Read failed: \(err)")))
                return
            }
            self.evaluateBuffer(isComplete: isComplete)
        }
    }

    private func evaluateBuffer(isComplete: Bool) {
        do {
            if parsedHead == nil, let head = try MultipartFormParser.parseHead(from: buffer) {
                parsedHead = head
                let length = Int(head.headers["content-length"] ?? "0") ?? 0
                if Int64(length) > maxBodyBytes {
                    finish(.failure(WiFiUploadError.payloadTooLarge(Int64(length))))
                    return
                }
                expectedContentLength = max(0, length)
            }

            if let head = parsedHead {
                let receivedBodyCount = buffer.count - head.bodyOffset
                if receivedBodyCount >= expectedContentLength || isComplete {
                    let endIndex = min(buffer.count, head.bodyOffset + expectedContentLength)
                    let body = buffer.subdata(in: head.bodyOffset..<endIndex)
                    let request = ParsedHTTPRequest(
                        method: head.method,
                        path: head.path,
                        headers: head.headers,
                        body: body
                    )
                    finish(.success(request))
                    return
                }
            } else if isComplete {
                finish(.failure(WiFiUploadError.invalidRequest("Connection closed before HTTP headers")))
                return
            }
            receiveChunk()
        } catch {
            finish(.failure(error))
        }
    }

    private func finish(_ result: Result<ParsedHTTPRequest, any Error>) {
        let handler = completion
        completion = nil
        handler?(result)
    }
}
