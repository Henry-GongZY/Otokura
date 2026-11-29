import Foundation
@testable import PanMusicCloud

struct LoggedRequest {
    var method: String
    var target: String
    var authorization: String?
}

/// Server identity for auth checks.
struct MockIdentity {
    var mode: MockWebDAVServer.AuthMode
    var username: String
    var password: String
}

/// One `<D:response>` entry rendered by the mock server.
struct PropfindEntry {
    var href: String
    var name: String
    var isDirectory: Bool
    var size: Int64?
}

// MARK: - HTTP plumbing shared by the mock server

extension MockWebDAVServer {
    /// Extracts a complete request once header + body are buffered.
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
        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = headerEnd.upperBound
        guard buffer.count - bodyStart >= contentLength else { return nil }
        let body = buffer[bodyStart..<(buffer.startIndex + bodyStart + contentLength)]
        return HTTPRequest(
            method: String(parts[0]),
            target: String(parts[1]),
            headers: headers,
            body: Data(body))
    }

    /// Parses an inclusive `bytes=a-b` range header.
    static func parseRange(_ header: String, total: Int64) -> ClosedRange<Int64>? {
        guard header.hasPrefix("bytes=") else { return nil }
        let spec = header.dropFirst("bytes=".count)
        let parts = spec.split(separator: "-")
        guard parts.count == 2,
              let lower = Int64(parts[0]),
              let upper = Int64(parts[1]),
              lower <= upper, lower < total else { return nil }
        return lower...min(upper, total - 1)
    }

    /// Serializes an HTTP/1.1 response with `Connection: close`.
    func httpResponse(status: String, headers: [String: String], body: Data) -> Data {
        var text = "HTTP/1.1 \(status)\r\n"
        var allHeaders = headers
        allHeaders["Content-Length"] = "\(body.count)"
        allHeaders["Connection"] = "close"
        for (key, value) in allHeaders {
            text += "\(key): \(value)\r\n"
        }
        text += "\r\n"
        return Data(text.utf8) + body
    }
}
