import Foundation

/// Builds safe FTS5 MATCH queries from raw user input.
///
/// Tokens are stripped down to letters/digits and turned into prefix matches,
/// so punctuation cannot inject FTS5 query syntax.
enum FTSQueryBuilder {
    /// Converts user input into an FTS5 prefix query.
    /// - Parameter rawQuery: raw user input.
    /// - Returns: e.g. `"night* cab*"`; empty when no usable token exists.
    static func query(from rawQuery: String) -> String {
        rawQuery
            .split(whereSeparator: \.isWhitespace)
            .compactMap { token -> String? in
                let sanitized = token.filter { $0.isLetter || $0.isNumber }
                return sanitized.isEmpty ? nil : sanitized + "*"
            }
            .joined(separator: " ")
    }
}
