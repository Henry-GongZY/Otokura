import Foundation
import PanMusicCore
import XCTest
@testable import PanMusicLibrary

final class TenThousandTrackBenchmarkTests: XCTestCase {
    private static let totalTrackCount = 10_000
    private static let maxAllowedLatencyMs = 50.0

    private func makeSeeded10kRepository() async throws -> GRDBLibraryRepository {
        let database = try LibraryDatabase(inMemory: true)
        let repository = GRDBLibraryRepository(database: database)
        let baseDate = Date(timeIntervalSince1970: 1_750_000_000)
        let genres = [
            "Classical", "Jazz", "Rock", "Pop", "Electronic",
            "Folk", "Soundtrack", "Ambient", "Blues", "Podcast",
        ]

        var batch: [Track] = []
        batch.reserveCapacity(Self.totalTrackCount)
        for index in 0..<Self.totalTrackCount {
            let artistIndex = index % 200
            let albumIndex = index % 1_000
            let genre = genres[index % genres.count]
            let isLossless = index % 3 == 0
            let format: AudioFormat = isLossless ? .flac : .mp3
            let titlePrefix = index % 5 == 0 ? "夜曲乐章" : "Symphony Movement"
            batch.append(Track(
                title: "\(titlePrefix) #\(index)",
                artist: "Artist \(artistIndex)",
                album: "Album \(albumIndex)",
                genre: genre,
                trackNumber: (index % 12) + 1,
                durationSeconds: Double(180 + (index % 240)),
                quality: AudioQualityInfo(
                    format: format,
                    sampleRateHz: isLossless ? 96_000 : 44_100,
                    bitDepth: isLossless ? 24 : nil,
                    bitrateKbps: isLossless ? 2_400 : 320
                ),
                fileName: "track-\(index).\(format.rawValue)",
                filePath: "/library/track-\(index).\(format.rawValue)",
                isFavorite: index % 20 == 0,
                playCount: index % 25,
                addedAt: baseDate.addingTimeInterval(TimeInterval(index)),
                lastPlayedAt: index % 2 == 0 ? baseDate.addingTimeInterval(TimeInterval(index + 100)) : nil
            ))
        }
        try await repository.upsertTracks(batch)
        return repository
    }

    func testTenThousandTrackFTS5SearchAndScrollPagingStayUnder50ms() async throws {
        let repository = try await makeSeeded10kRepository()
        let count = try await repository.trackCount()
        XCTAssertEqual(count, Self.totalTrackCount)

        // 1. Warmup + English & CJK FTS5 search latency (< 50 ms each).
        _ = try await repository.searchTracks(query: "Symphony")
        for query in ["Movement", "Artist 42", "夜曲", "夜曲乐章"] {
            let elapsedMs = try await measureMilliseconds {
                let hits = try await repository.searchTracks(query: query)
                XCTAssertFalse(hits.isEmpty, "Expected hits for '\(query)'")
            }
            XCTAssertLessThan(
                elapsedMs,
                Self.maxAllowedLatencyMs,
                "FTS5 query '\(query)' took \(elapsedMs) ms"
            )
        }

        // 2. Scroll window paging across top, middle, and bottom of 10k tracks (< 50 ms each).
        for offset in [0, 2_500, 5_000, 9_950] {
            let elapsedMs = try await measureMilliseconds {
                let page = try await repository.tracksPage(offset: offset, limit: 50)
                XCTAssertEqual(page.count, 50)
            }
            XCTAssertLessThan(
                elapsedMs,
                Self.maxAllowedLatencyMs,
                "Scroll page at offset \(offset) took \(elapsedMs) ms"
            )
        }

        // 3. Smart playlist evaluation over 10k tracks (< 50 ms).
        let smartMs = try await measureMilliseconds {
            let topHiRes = try await repository.smartPlaylistTracks(rule: .highQuality(limit: 100))
            XCTAssertEqual(topHiRes.count, 100)
        }
        XCTAssertLessThan(smartMs, Self.maxAllowedLatencyMs, "Smart playlist took \(smartMs) ms")

        // 4. Album aggregation across 1,000 albums from 10k tracks (< 50 ms).
        let albumMs = try await measureMilliseconds {
            let albums = try await repository.albums()
            XCTAssertEqual(albums.count, 1_000)
        }
        XCTAssertLessThan(albumMs, Self.maxAllowedLatencyMs, "Album aggregation took \(albumMs) ms")
    }

    private func measureMilliseconds(_ work: () async throws -> Void) async throws -> Double {
        let start = ContinuousClock.now
        try await work()
        let duration = ContinuousClock.now - start
        let components = duration.components
        return Double(components.seconds) * 1_000.0 + Double(components.attoseconds) / 1e15
    }
}
