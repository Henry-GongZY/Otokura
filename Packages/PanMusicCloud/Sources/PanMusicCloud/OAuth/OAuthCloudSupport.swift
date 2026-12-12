import Foundation
import PanMusicCore

/// Shared path normalization utilities for OAuth cloud storage providers.
enum OAuthPathNormalizer {
    /// Normalizes `rawPath` to a slash-rooted path without trailing slash (except `"/"`),
    /// rejecting any `..` path traversal segment.
    static func normalize(_ rawPath: String) throws -> String {
        let unified = rawPath.replacingOccurrences(of: "\\", with: "/")
        let rawSegments = unified.split(separator: "/", omittingEmptySubsequences: true)
        var clean: [String] = []
        for segment in rawSegments {
            if segment == "." { continue }
            if segment == ".." {
                throw CloudProviderError.unsupportedOperation(
                    description: "Path traversal is not permitted: \(rawPath)"
                )
            }
            clean.append(String(segment))
        }
        return clean.isEmpty ? "/" : "/" + clean.joined(separator: "/")
    }

    /// Splits a non-root normalized path into its parent directory path and final entry name.
    static func parentAndName(of normalizedPath: String) throws -> (parent: String, name: String) {
        let segments = normalizedPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let name = segments.last, !name.isEmpty else {
            throw CloudProviderError.unsupportedOperation(
                description: "Operation cannot target root directory"
            )
        }
        let parentSegments = segments.dropLast()
        let parent = parentSegments.isEmpty ? "/" : "/" + parentSegments.joined(separator: "/")
        return (parent, name)
    }

    /// Joins a normalized parent directory path and child entry name.
    static func childPath(parent: String, name: String) -> String {
        parent == "/" ? "/\(name)" : "\(parent)/\(name)"
    }

    /// Percent-encodes each path segment individually for REST URL construction.
    static func percentEncodedPath(_ normalizedPath: String) -> String {
        let segments = normalizedPath.split(separator: "/", omittingEmptySubsequences: true)
        guard !segments.isEmpty else { return "/" }
        let encoded = segments.map { segment -> String in
            var allowed = CharacterSet.urlPathAllowed
            allowed.remove(charactersIn: "/:?#[]@!$&'()*+,;=")
            return String(segment).addingPercentEncoding(withAllowedCharacters: allowed) ?? String(segment)
        }
        return "/" + encoded.joined(separator: "/")
    }

    /// Extracts a file extension for non-directory items (`nil` for directories or extensionless files).
    static func fileExtension(forName name: String, isDirectory: Bool) -> String? {
        guard !isDirectory else { return nil }
        let ext = URL(fileURLWithPath: name).pathExtension
        return ext.isEmpty ? nil : ext
    }
}

/// Shared HTTP request, Range-handling, date-parsing, and atomic-write helpers
/// used by `GoogleDriveProvider`, `OneDriveProvider`, and `DropboxProvider`.
enum OAuthHTTPHelper {
    /// Parses RFC 3339 / ISO 8601 timestamps with or without fractional seconds.
    static func parseISO8601(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: string) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: string)
    }

    /// Maps an unexpected HTTP status code to `CloudProviderError`.
    static func error(
        forStatus status: Int,
        provider: String,
        path: String,
        body: Data = Data()
    ) -> CloudProviderError {
        switch status {
        case 401, 403:
            return .unauthorized(provider: provider)
        case 404:
            return .notFound(path: path)
        case 408, 504:
            return .timedOut
        case 416:
            return .rangeNotSatisfiable(path: path, sizeBytes: 0)
        default:
            let snippet = String(data: body.prefix(200), encoding: .utf8) ?? ""
            let suffix = snippet.isEmpty ? "" : ": \(snippet)"
            return .network(description: "\(provider) HTTP \(status)\(suffix)")
        }
    }

    /// Applies an HTTP `Range` header when `byteRange` is non-empty and returns `nil` for empty ranges.
    static func applyRangeHeader(
        _ byteRange: Range<Int64>?,
        to request: inout URLRequest,
        path: String
    ) throws -> Bool {
        guard let range = byteRange else { return true }
        guard range.lowerBound >= 0, range.lowerBound <= range.upperBound else {
            throw CloudProviderError.rangeNotSatisfiable(path: path, sizeBytes: 0)
        }
        if range.isEmpty {
            return false
        }
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        return true
    }

    /// Validates a ranged download response, slicing locally if the server ignored `Range` and returned `200`.
    static func extractRangedBytes(
        data: Data,
        response: HTTPURLResponse,
        byteRange: Range<Int64>?,
        provider: String,
        path: String
    ) throws -> Data {
        guard response.statusCode == 200 || response.statusCode == 206 else {
            throw error(forStatus: response.statusCode, provider: provider, path: path, body: data)
        }
        if response.statusCode == 206 || byteRange == nil {
            return data
        }
        let size = Int64(data.count)
        guard let range = byteRange, range.lowerBound >= 0, range.upperBound <= size else {
            throw CloudProviderError.rangeNotSatisfiable(path: path, sizeBytes: size)
        }
        return data.subdata(in: Int(range.lowerBound)..<Int(range.upperBound))
    }

    /// Writes `data` atomically to `destinationURL`, creating intermediate parent directories.
    static func writeDownloadedData(_ data: Data, to destinationURL: URL) throws {
        let directory = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporaryURL = directory.appendingPathComponent(UUID().uuidString + ".part")
        do {
            try data.write(to: temporaryURL, options: .atomic)
            do {
                _ = try FileManager.default.replaceItemAt(destinationURL, withItemAt: temporaryURL)
            } catch {
                try FileManager.default.moveItem(at: temporaryURL, to: destinationURL)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw error
        }
    }

    /// Encodes a JSON object into an ASCII-safe header value (escaping non-ASCII scalars as `\uXXXX`),
    /// required by Dropbox's `Dropbox-API-Arg` HTTP header specification.
    static func asciiSafeJSONString(for object: [String: Any]) throws -> String {
        let jsonData = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        guard let raw = String(data: jsonData, encoding: .utf8) else {
            throw CloudProviderError.unsupportedOperation(description: "Unable to encode JSON header")
        }
        var escaped = ""
        escaped.reserveCapacity(raw.count)
        for scalar in raw.unicodeScalars {
            if scalar.value >= 0x7F {
                for unit in String(scalar).utf16 {
                    escaped += String(format: "\\u%04x", unit)
                }
            } else {
                escaped.unicodeScalars.append(scalar)
            }
        }
        return escaped
    }
}
