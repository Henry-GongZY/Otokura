import Foundation
import PanMusicCore
import XCTest
@testable import PanMusicLibrary

final class SmartPlaylistTests: XCTestCase {
    private let referenceNow = Date(timeIntervalSince1970: 1_750_000_000)

    private func makeSeededRepository() async throws -> GRDBLibraryRepository {
        let repository = GRDBLibraryRepository(database: try LibraryDatabase(inMemory: true))
        let cloudID = UUID()
        let tracks: [Track] = [
            Track(
                title: "Hi-Res Symphony", artist: "Philharmonic", genre: "Classical", durationSeconds: 320,
                quality: AudioQualityInfo(format: .flac, sampleRateHz: 96_000, bitDepth: 24, bitrateKbps: 2800),
                fileName: "symphony.flac", filePath: "/local/symphony.flac", isFavorite: true, playCount: 12,
                addedAt: referenceNow.addingTimeInterval(-2 * 86_400),
                lastPlayedAt: referenceNow.addingTimeInterval(-3600)
            ),
            Track(
                title: "CD Lossless Jazz", artist: "Miles_Band", genre: "Jazz", durationSeconds: 240,
                quality: AudioQualityInfo(format: .alac, sampleRateHz: 44_100, bitDepth: 16, bitrateKbps: 900),
                fileName: "jazz.m4a", cloudAccountID: cloudID, cloudPath: "/Jazz/jazz.m4a", playCount: 5,
                addedAt: referenceNow.addingTimeInterval(-20 * 86_400),
                lastPlayedAt: referenceNow.addingTimeInterval(-5 * 86_400)
            ),
            Track(
                title: "Daily Commute MP3", artist: "Pop Artist", genre: "Pop", durationSeconds: 200,
                quality: AudioQualityInfo(format: .mp3, sampleRateHz: 44_100, bitrateKbps: 320),
                fileName: "pop.mp3", filePath: "/local/pop.mp3", isFavorite: true, playCount: 30,
                addedAt: referenceNow.addingTimeInterval(-45 * 86_400),
                lastPlayedAt: referenceNow.addingTimeInterval(-40 * 86_400)
            ),
            Track(
                title: "Deep Tech Podcast Ep.1", artist: "Host", genre: "Podcast", durationSeconds: 3600,
                quality: AudioQualityInfo(format: .aac, sampleRateHz: 44_100, bitrateKbps: 128),
                fileName: "ep1.m4a", filePath: "/local/ep1.m4a", playCount: 1, resumePositionSeconds: 1245.5,
                addedAt: referenceNow.addingTimeInterval(-1 * 86_400),
                lastPlayedAt: referenceNow.addingTimeInterval(-600)
            ),
        ]
        try await repository.upsertTracks(tracks)
        return repository
    }

    func testRuleJSONRoundTrip() throws {
        let rule = SmartPlaylistRule(
            matchMode: .any,
            conditions: [.isFavorite(true), .losslessOnly, .artistContains("Miles_Band")],
            sortOrder: .highestQuality,
            limit: 25
        )
        let json = try rule.encodedJSON()
        let decoded = try SmartPlaylistRule.decode(from: json)
        XCTAssertEqual(decoded, rule)
    }

    func testBuiltInSmartPlaylistPresets() async throws {
        let repository = try await makeSeededRepository()

        let mostPlayed = try await repository.smartPlaylistTracks(
            rule: .mostPlayed(limit: 2),
            now: referenceNow
        )
        XCTAssertEqual(mostPlayed.map(\.title), ["Daily Commute MP3", "Hi-Res Symphony"])

        let highQuality = try await repository.smartPlaylistTracks(
            rule: .highQuality(),
            now: referenceNow
        )
        XCTAssertEqual(highQuality.map(\.title), ["Hi-Res Symphony", "CD Lossless Jazz"])

        let hiRes = try await repository.smartPlaylistTracks(
            rule: .hiRes(),
            now: referenceNow
        )
        XCTAssertEqual(hiRes.map(\.title), ["Hi-Res Symphony"])

        let cached = try await repository.smartPlaylistTracks(
            rule: .cachedOffline(),
            now: referenceNow
        )
        XCTAssertEqual(
            Set(cached.map(\.title)),
            Set(["Hi-Res Symphony", "Daily Commute MP3", "Deep Tech Podcast Ep.1"])
        )

        let audiobooks = try await repository.smartPlaylistTracks(
            rule: .inProgressAudiobooks(),
            now: referenceNow
        )
        XCTAssertEqual(audiobooks.map(\.title), ["Deep Tech Podcast Ep.1"])
    }

    func testDynamicPlaylistTracksEvaluatesSmartRuleAndPreservesManualPlaylists() async throws {
        let repository = try await makeSeededRepository()

        let smartPlaylist = try await repository.createSmartPlaylist(
            name: "高音质离线",
            rule: SmartPlaylistRule(
                matchMode: .all,
                conditions: [.losslessOnly, .cachedOfflineOnly],
                sortOrder: .titleAscending
            )
        )
        let initial = try await repository.playlistTracks(playlistID: smartPlaylist.id)
        XCTAssertEqual(initial.map(\.title), ["Hi-Res Symphony"])

        // Adding a new matching track automatically shows up in the smart playlist.
        let newLossless = Track(
            title: "Acoustic Live",
            quality: AudioQualityInfo(format: .wav, sampleRateHz: 48_000, bitDepth: 24),
            fileName: "live.wav",
            filePath: "/local/live.wav"
        )
        try await repository.upsert(track: newLossless)

        let refreshed = try await repository.playlistTracks(playlistID: smartPlaylist.id)
        XCTAssertEqual(refreshed.map(\.title), ["Acoustic Live", "Hi-Res Symphony"])

        // Manual playlist still returns only explicitly added tracks.
        let manual = try await repository.createPlaylist(name: "Manual")
        try await repository.addTrack(trackID: newLossless.id, toPlaylist: manual.id)
        let manualTracks = try await repository.playlistTracks(playlistID: manual.id)
        XCTAssertEqual(manualTracks.map(\.title), ["Acoustic Live"])
    }

    func testAnyMatchModeDateWindowsAndEscapedLike() async throws {
        let repository = try await makeSeededRepository()

        let recentRule = SmartPlaylistRule(
            matchMode: .all,
            conditions: [.playedWithinDays(7)],
            sortOrder: .recentlyPlayed
        )
        let recent = try await repository.smartPlaylistTracks(rule: recentRule, now: referenceNow)
        XCTAssertEqual(recent.map(\.title), ["Deep Tech Podcast Ep.1", "Hi-Res Symphony", "CD Lossless Jazz"])

        // Underscore in "Miles_Band" must match literally rather than acting as a SQL wildcard.
        let underscoreRule = SmartPlaylistRule(
            matchMode: .any,
            conditions: [.artistContains("Miles_Band"), .genreEquals("classical")],
            sortOrder: .titleAscending
        )
        let matched = try await repository.smartPlaylistTracks(rule: underscoreRule, now: referenceNow)
        XCTAssertEqual(matched.map(\.title), ["CD Lossless Jazz", "Hi-Res Symphony"])
    }
}
