import Foundation
import PanMusicCore

/// One timed lyric line of a parsed LRC file.
public struct LRCLine: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    /// Offset from the start of the track, in seconds (after `offset` tag).
    public var timeSeconds: Double
    public var text: String

    public init(id: UUID = UUID(), timeSeconds: Double, text: String) {
        self.id = id
        self.timeSeconds = timeSeconds
        self.text = text
    }
}

/// Parsed content of an LRC lyrics file.
public struct LRCContent: Codable, Hashable, Sendable {
    /// Meta tags keyed by lowercase name (`ti`, `ar`, `al`, `offset`, ...).
    public var metadata: [String: String]
    /// Timed lines sorted ascending by `timeSeconds`.
    public var lines: [LRCLine]

    public init(metadata: [String: String], lines: [LRCLine]) {
        self.metadata = metadata
        self.lines = lines
    }

    /// Index of the line active at `seconds` (the last line whose time is
    /// `<= seconds`), located via binary search; `nil` before the first line.
    public func currentLineIndex(at seconds: Double) -> Int? {
        guard let first = lines.first, seconds >= first.timeSeconds else { return nil }
        var low = 0
        var high = lines.count - 1
        var candidate = 0
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].timeSeconds <= seconds {
                candidate = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return candidate
    }

    /// Convenience accessor for the active line at `seconds`.
    public func currentLine(at seconds: Double) -> LRCLine? {
        currentLineIndex(at: seconds).map { lines[$0] }
    }
}

/// Parser for `.lrc` synchronized lyrics.
///
/// Supports `[mm:ss]`, `[mm:ss.xx]` and `[mm:ss.xxx]` timestamps (multiple
/// per line), meta tags such as `[ti:...]`/`[offset:...]`, CJK text, and
/// unsorted input. A positive `offset` (milliseconds) makes lyrics appear
/// earlier, i.e. every timestamp is reduced by the offset.
public enum LRCParser {
    /// Intermediate result of stripping one raw LRC line.
    private struct ParsedLine {
        var metas: [(String, String)]
        var times: [Double]
        var text: String
    }

    /// Compile-time-validated patterns, instantiated per parse call because
    /// `Regex` is not `Sendable`.
    private struct Patterns {
        /// `[mm:ss]`, `[mm:ss.xx]`, `[mm:ss.xxx]`; the fraction is optional.
        let timestamp = /\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]/
        /// `[key:value]` with an alphabetic key.
        let meta = /\[([A-Za-z][A-Za-z0-9+#-]*):([^\]]*)\]/
    }

    /// Parses LRC content; returns `nil` when no timed lines exist.
    public static func parse(_ content: String) -> LRCContent? {
        let patterns = Patterns()
        var metadata: [String: String] = [:]
        var rawEntries: [(time: Double, text: String)] = []

        // NB: "\r\n" forms a single Character grapheme cluster, so it must
        // be matched explicitly alongside the lone "\r" and "\n".
        let rawLines = content.split(whereSeparator: { $0 == "\n" || $0 == "\r" || $0 == "\r\n" })
        for rawLine in rawLines {
            guard let parsed = parseLine(String(rawLine), patterns: patterns) else { continue }
            for (key, value) in parsed.metas {
                metadata[key.lowercased()] = value
            }
            for time in parsed.times {
                rawEntries.append((time, parsed.text))
            }
        }
        guard !rawEntries.isEmpty else { return nil }

        let offsetSeconds = metadata["offset"].flatMap { Double($0) }.map { $0 / 1000 } ?? 0
        let lines = rawEntries
            .enumerated()
            .sorted { lhs, rhs in
                if lhs.element.time == rhs.element.time {
                    return lhs.offset < rhs.offset
                }
                return lhs.element.time < rhs.element.time
            }
            .map { LRCLine(timeSeconds: $0.element.time - offsetSeconds, text: $0.element.text) }

        return LRCContent(metadata: metadata, lines: lines)
    }

    /// Strips leading meta tags and timestamps from one raw line.
    private static func parseLine(_ line: String, patterns: Patterns) -> ParsedLine? {
        var index = line.startIndex
        var metas: [(String, String)] = []
        var times: [Double] = []

        while index < line.endIndex,
              let match = line[index...].prefixMatch(of: patterns.meta) {
            let key = String(match.output.1)
            let value = String(match.output.2).trimmingCharacters(in: .whitespaces)
            metas.append((key, value))
            index = match.range.upperBound
        }

        while index < line.endIndex,
              let match = line[index...].prefixMatch(of: patterns.timestamp) {
            let minutes = Double(match.output.1) ?? 0
            let seconds = Double(match.output.2) ?? 0
            let fraction = match.output.3.map { Double("0." + $0) ?? 0 } ?? 0
            times.append(minutes * 60 + seconds + fraction)
            index = match.range.upperBound
        }

        guard !metas.isEmpty || !times.isEmpty else { return nil }
        let text = String(line[index...]).trimmingCharacters(in: .whitespaces)
        return ParsedLine(metas: metas, times: times, text: text)
    }
}
