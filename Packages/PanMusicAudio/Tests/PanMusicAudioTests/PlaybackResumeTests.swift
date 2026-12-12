import Foundation
import PanMusicCore
import PanMusicLibrary
import XCTest
@testable import PanMusicAudio

@MainActor
final class PlaybackResumeTests: XCTestCase {
    private func makeCoordinator(
        engine: MockPlaybackEngine = MockPlaybackEngine(),
        repository: GRDBLibraryRepository
    ) async -> PlaybackCoordinator {
        let coordinator = PlaybackCoordinator(
            engine: engine,
            repository: repository,
            trackURLResolver: { track in
                URL(fileURLWithPath: track.filePath ?? "/tmp/\(track.fileName)")
            }
        )
        await coordinator.waitForObservationStart()
        return coordinator
    }

    func testPolicyEligibilityAndPositionNormalization() {
        let policy = ResumePositionPolicy.default
        let music = Track(title: "Song", genre: "Pop", durationSeconds: 210, fileName: "song.mp3")
        let podcast = Track(title: "Episode", genre: "播客", durationSeconds: 300, fileName: "ep.m4a")
        let longMix = Track(title: "Live Set", durationSeconds: 3600, fileName: "mix.flac")

        XCTAssertFalse(policy.shouldTrackResume(for: music, durationSeconds: 210))
        XCTAssertTrue(policy.shouldTrackResume(for: podcast, durationSeconds: 300))
        XCTAssertTrue(policy.shouldTrackResume(for: longMix, durationSeconds: 3600))

        XCTAssertNil(policy.normalizedPositionToSave(currentSeconds: 3, durationSeconds: 3600))
        XCTAssertEqual(policy.normalizedPositionToSave(currentSeconds: 420, durationSeconds: 3600), 420)
        XCTAssertNil(policy.normalizedPositionToSave(currentSeconds: 3597, durationSeconds: 3600))
        XCTAssertEqual(policy.targetResumePosition(storedSeconds: 420, durationSeconds: 3600), 418)
    }

    func testAudiobookSavesOnPauseAndResumesAcrossSessions() async throws {
        let database = try LibraryDatabase(inMemory: true)
        let repository = GRDBLibraryRepository(database: database)
        let audiobook = Track(
            title: "Dune Chapter 1",
            genre: "Audiobook",
            durationSeconds: 1800,
            fileName: "dune1.m4b",
            filePath: "/books/dune1.m4b"
        )
        try await repository.upsert(track: audiobook)

        // Session 1: play, advance to 420s, pause -> position persisted.
        let engine1 = MockPlaybackEngine()
        await engine1.setDefaultDuration(1800)
        let coordinator1 = await makeCoordinator(engine: engine1, repository: repository)
        await coordinator1.setQueue([audiobook], startIndex: 0)
        await engine1.advance(to: 420)
        await coordinator1.pause()

        let persisted = try await repository.track(id: audiobook.id)
        XCTAssertEqual(persisted?.resumePositionSeconds, 420)

        // Session 2: fresh coordinator loads same audiobook -> seeks to 418s (2s rewind).
        let engine2 = MockPlaybackEngine()
        await engine2.setDefaultDuration(1800)
        let coordinator2 = await makeCoordinator(engine: engine2, repository: repository)
        await coordinator2.setQueue([audiobook], startIndex: 0)

        let resumedPos = await engine2.currentTimeSeconds
        XCTAssertEqual(resumedPos, 418)
    }

    func testPeriodicCheckpointAndClearOnNaturalFinish() async throws {
        let database = try LibraryDatabase(inMemory: true)
        let repository = GRDBLibraryRepository(database: database)
        let podcast = Track(
            title: "Swift Talk",
            genre: "Podcast",
            durationSeconds: 1200,
            fileName: "swift.mp3",
            filePath: "/podcasts/swift.mp3"
        )
        try await repository.upsert(track: podcast)

        let engine = MockPlaybackEngine()
        await engine.setDefaultDuration(1200)
        let coordinator = await makeCoordinator(engine: engine, repository: repository)
        coordinator.resumePolicy.periodicSaveIntervalSeconds = 15

        await coordinator.setQueue([podcast], startIndex: 0)
        await engine.advance(to: 60)

        let savedCheckpoint = await waitUntilMainActor {
            (try? await repository.track(id: podcast.id)?.resumePositionSeconds) == 60
        }
        XCTAssertTrue(savedCheckpoint)

        // Natural finish clears the saved resume position.
        await engine.finish()
        let cleared = await waitUntilMainActor {
            (try? await repository.track(id: podcast.id)?.resumePositionSeconds) == nil
        }
        XCTAssertTrue(cleared)
    }

    func testShortMusicTrackSkipsAutoResumeUnlessManuallyBookmarked() async throws {
        let database = try LibraryDatabase(inMemory: true)
        let repository = GRDBLibraryRepository(database: database)
        let song = Track(
            title: "Short Song",
            genre: "Rock",
            durationSeconds: 180,
            fileName: "rock.flac",
            filePath: "/music/rock.flac"
        )
        try await repository.upsert(track: song)

        let engine = MockPlaybackEngine()
        await engine.setDefaultDuration(180)
        let coordinator = await makeCoordinator(engine: engine, repository: repository)
        coordinator.resumePolicy.rewindOnResumeSeconds = 0

        await coordinator.setQueue([song], startIndex: 0)
        await engine.advance(to: 75)
        await coordinator.pause()

        let autoSaved = try await repository.track(id: song.id)?.resumePositionSeconds
        XCTAssertNil(autoSaved, "Short non-podcast track must not auto-save resume position")

        // Manual bookmark works on any track and resumes on next load.
        await coordinator.saveCurrentResumePosition()
        let bookmarked = try await repository.track(id: song.id)?.resumePositionSeconds
        XCTAssertEqual(bookmarked, 75)

        let engine2 = MockPlaybackEngine()
        await engine2.setDefaultDuration(180)
        let coordinator2 = await makeCoordinator(engine: engine2, repository: repository)
        coordinator2.resumePolicy.rewindOnResumeSeconds = 0
        await coordinator2.setQueue([song], startIndex: 0)

        let resumedPos = await engine2.currentTimeSeconds
        XCTAssertEqual(resumedPos, 75)
    }
}
