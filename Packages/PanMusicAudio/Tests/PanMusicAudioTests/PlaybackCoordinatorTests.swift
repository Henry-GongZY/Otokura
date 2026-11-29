import XCTest
import PanMusicCore
import PanMusicLibrary
@testable import PanMusicAudio

@MainActor
final class PlaybackCoordinatorTests: XCTestCase {
    private var engine: MockPlaybackEngine!
    private var repository: GRDBLibraryRepository!
    private var coordinator: PlaybackCoordinator!

    override func setUp() async throws {
        engine = MockPlaybackEngine()
        let database = try LibraryDatabase(inMemory: true)
        repository = GRDBLibraryRepository(database: database)
        coordinator = PlaybackCoordinator(engine: engine, repository: repository)
        await coordinator.waitForObservationStart()
    }

    private func makeTrack(title: String) -> Track {
        Track(
            title: title,
            artist: "Artist",
            album: "Album",
            fileName: "\(title).mp3",
            filePath: "/local/\(title).mp3")
    }

    private func seedQueue(_ titles: [String]) async throws {
        let tracks = titles.map(makeTrack)
        try await repository.upsertTracks(tracks)
        await coordinator.setQueue(tracks)
    }

    func testSetQueueAndPlayRecordsHistory() async throws {
        try await seedQueue(["A", "B", "C"])

        await coordinator.play(at: 0)
        XCTAssertTrue(coordinator.isPlaying)
        XCTAssertEqual(coordinator.currentIndex, 0)
        XCTAssertEqual(coordinator.currentTrack?.title, "A")

        let played = await waitUntilMainActor { self.coordinator.currentSnapshot.status == .playing }
        XCTAssertTrue(played)

        let history = try await repository.playHistory(limit: 5)
        XCTAssertEqual(history.count, 1)
        let trackOpt = try await repository.track(id: coordinator.currentTrack?.id ?? UUID())
        let track = try XCTUnwrap(trackOpt)
        XCTAssertEqual(track.playCount, 1)
    }

    func testNextWrapsAroundQueue() async throws {
        try await seedQueue(["A", "B", "C"])
        await coordinator.play(at: 2)
        await coordinator.next()
        XCTAssertEqual(coordinator.currentIndex, 0)
        XCTAssertEqual(coordinator.currentTrack?.title, "A")
    }

    func testAutoAdvanceOnFinishWithoutRepeat() async throws {
        try await seedQueue(["A", "B"])
        await coordinator.play(at: 0)
        let started = await waitUntilMainActor { self.coordinator.isPlaying }
        XCTAssertTrue(started)

        await engine.finish()
        let advanced = await waitUntilMainActor {
            self.coordinator.currentIndex == 1 && self.coordinator.isPlaying
        }
        XCTAssertTrue(advanced, "Finish at index 0 advances to index 1")
    }

    func testAutoAdvanceStopsAtEndWhenRepeatOff() async throws {
        try await seedQueue(["A", "B"])
        await coordinator.play(at: 1)
        let started = await waitUntilMainActor { self.coordinator.isPlaying }
        XCTAssertTrue(started)

        await engine.finish()
        let stopped = await waitUntilMainActor { !self.coordinator.isPlaying }
        XCTAssertTrue(stopped, "Repeat off stops at the end of the queue")
        XCTAssertEqual(coordinator.currentIndex, 1)
    }

    func testRepeatAllWrapsOnFinish() async throws {
        try await seedQueue(["A", "B"])
        await coordinator.play(at: 1)
        let started = await waitUntilMainActor { self.coordinator.isPlaying }
        XCTAssertTrue(started)

        coordinator.cycleRepeatMode()
        XCTAssertEqual(coordinator.repeatMode, .all)

        await engine.finish()
        let wrapped = await waitUntilMainActor { self.coordinator.currentIndex == 0 }
        XCTAssertTrue(wrapped)
    }

    func testRepeatOneReplaysCurrentTrack() async throws {
        try await seedQueue(["A", "B"])
        await coordinator.play(at: 0)
        let started = await waitUntilMainActor { self.coordinator.isPlaying }
        XCTAssertTrue(started)

        coordinator.cycleRepeatMode()
        coordinator.cycleRepeatMode()
        XCTAssertEqual(coordinator.repeatMode, .one)

        await engine.finish()
        let replayed = await waitUntilMainActor(timeout: 2) { (await self.engine.seekCount) >= 1 }
        XCTAssertTrue(replayed, "Repeat-one seeks back to the start")
        XCTAssertTrue(coordinator.isPlaying)
        XCTAssertEqual(coordinator.currentIndex, 0)
    }

    func testPreviousRestartsWhenMoreThanThreeSecondsPlayed() async throws {
        try await seedQueue(["A", "B"])
        await coordinator.play(at: 1)
        let started = await waitUntilMainActor { self.coordinator.isPlaying }
        XCTAssertTrue(started)

        await engine.advance(to: 8)
        await coordinator.previous()
        let restarted = await waitUntilMainActor { (await self.engine.position) == 0 }
        XCTAssertTrue(restarted, "Position > 3s restarts the current track")
        XCTAssertEqual(coordinator.currentIndex, 1)
    }

    func testPreviousSwitchesTrackWhenAtStart() async throws {
        try await seedQueue(["A", "B"])
        await coordinator.play(at: 1)
        let started = await waitUntilMainActor { self.coordinator.isPlaying }
        XCTAssertTrue(started)

        await engine.advance(to: 2)
        await coordinator.previous()
        let switched = await waitUntilMainActor { self.coordinator.currentIndex == 0 }
        XCTAssertTrue(switched, "Position <= 3s jumps to the previous track")
    }

    func testShuffleKeepsCurrentAndRestoresOrder() async throws {
        try await seedQueue(["A", "B", "C", "D", "E", "F"])
        await coordinator.play(at: 2)
        let currentID = coordinator.currentTrack?.id

        coordinator.toggleShuffle()
        XCTAssertTrue(coordinator.isShuffled)
        XCTAssertEqual(coordinator.currentTrack?.id, currentID, "Current track survives shuffle")
        let shuffledTitles = coordinator.queue.map { $0.track.title }
        XCTAssertEqual(Set(shuffledTitles), Set(["A", "B", "C", "D", "E", "F"]))
        XCTAssertEqual(coordinator.queue.first?.track.title, "C", "Current track moves to front")

        coordinator.toggleShuffle()
        XCTAssertFalse(coordinator.isShuffled)
        XCTAssertEqual(coordinator.queue.map { $0.track.title }, ["A", "B", "C", "D", "E", "F"])
        XCTAssertEqual(coordinator.currentTrack?.id, currentID)
        XCTAssertEqual(coordinator.currentIndex, 2)
    }

    func testSleepTimerPausesWhenElapsed() async throws {
        try await seedQueue(["A"])
        await coordinator.play(at: 0)
        let started = await waitUntilMainActor { self.coordinator.isPlaying }
        XCTAssertTrue(started)

        coordinator.startSleepTimer(duration: 0.2)
        XCTAssertNotNil(coordinator.sleepTimerEndDate)

        let paused = await waitUntilMainActor(timeout: 2) { !self.coordinator.isPlaying }
        XCTAssertTrue(paused, "Sleep timer must pause playback")
        XCTAssertNil(coordinator.sleepTimerEndDate)
    }

    func testCancelSleepTimerKeepsPlaying() async throws {
        try await seedQueue(["A"])
        await coordinator.play(at: 0)
        let started = await waitUntilMainActor { self.coordinator.isPlaying }
        XCTAssertTrue(started)

        coordinator.startSleepTimer(duration: 0.2)
        coordinator.cancelSleepTimer()
        XCTAssertNil(coordinator.sleepTimerEndDate)
        try await Task.sleep(nanoseconds: 350_000_000)
        XCTAssertTrue(coordinator.isPlaying, "Cancelled timer must not pause")
    }

    func testQueueManipulation() async throws {
        try await seedQueue(["A", "B"])
        await coordinator.play(at: 0)

        coordinator.playNext(makeTrack(title: "X"))
        XCTAssertEqual(coordinator.queue.map { $0.track.title }, ["A", "X", "B"])

        coordinator.addToQueue(makeTrack(title: "Y"))
        XCTAssertEqual(coordinator.queue.count, 4)

        coordinator.removeFromQueue(at: 1)
        XCTAssertEqual(coordinator.queue.map { $0.track.title }, ["A", "B", "Y"])

        await coordinator.clearQueue()
        XCTAssertTrue(coordinator.queue.isEmpty)
        XCTAssertNil(coordinator.currentIndex)
        XCTAssertFalse(coordinator.isPlaying)
    }

    func testTogglePlayPauseAndSeek() async throws {
        try await seedQueue(["A"])
        await coordinator.play(at: 0)
        let started = await waitUntilMainActor { self.coordinator.isPlaying }
        XCTAssertTrue(started)

        await coordinator.pause()
        XCTAssertFalse(coordinator.isPlaying)

        await coordinator.togglePlayPause()
        XCTAssertTrue(coordinator.isPlaying)

        await coordinator.seek(to: 4)
        let position = await engine.position
        XCTAssertEqual(position, 4, accuracy: 1e-6)
    }
}
