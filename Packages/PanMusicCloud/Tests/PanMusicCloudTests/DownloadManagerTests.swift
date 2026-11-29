import XCTest
import PanMusicCore
@testable import PanMusicCloud

final class DownloadManagerTests: XCTestCase {
    private var destinationDirectory: URL!
    private var repository: MockLibraryRepository!

    override func setUpWithError() throws {
        destinationDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("downloads-\(UUID().uuidString)", isDirectory: true)
        repository = MockLibraryRepository()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: destinationDirectory)
    }

    private func makeManager() -> DownloadManager {
        DownloadManager(repository: repository, destinationDirectory: destinationDirectory)
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return await condition()
    }

    func testEnqueueDownloadsAndCompletes() async throws {
        let provider = MockCloudProvider(files: ["/dav/song.mp3": "complete-bytes"])
        let manager = makeManager()

        let task = try await manager.enqueue(
            trackID: nil,
            cloudAccountID: provider.account.id,
            provider: provider,
            remotePath: "/dav/song.mp3",
            fileName: "song.mp3")

        let completed = await waitUntil {
            (await manager.task(id: task.id))?.state == .completed
        }
        XCTAssertTrue(completed, "Small download must complete")

        let finalOpt = try await manager.task(id: task.id)
        let final = try XCTUnwrap(finalOpt)
        let destination = try XCTUnwrap(final.destinationFilePath)
        let data = try Data(contentsOf: URL(fileURLWithPath: destination))
        XCTAssertEqual(data, Data("complete-bytes".utf8))
        XCTAssertEqual(final.downloadedBytes, Int64("complete-bytes".count))
    }

    func testCompletionLinksTrackFilePath() async throws {
        let track = Track(title: "Remote", fileName: "remote.mp3", cloudPath: "/dav/remote.mp3")
        await repository.seedTrack(track)
        let provider = MockCloudProvider(files: ["/dav/remote.mp3": "linked"])
        let manager = makeManager()

        let task = try await manager.enqueue(
            trackID: track.id,
            cloudAccountID: provider.account.id,
            provider: provider,
            remotePath: "/dav/remote.mp3",
            fileName: "remote.mp3")

        let linked = await waitUntil {
            (try? await self.repository.track(id: track.id))??.filePath != nil
        }
        XCTAssertTrue(linked)
        let updatedOpt = try await repository.track(id: track.id)
        let updated = try XCTUnwrap(updatedOpt)
        let taskFinalOpt = try await manager.task(id: task.id)
        let taskFinal = try XCTUnwrap(taskFinalOpt)
        XCTAssertEqual(updated.filePath, taskFinal.destinationFilePath)
    }

    func testTaskRowIsPersistedToRepository() async throws {
        let provider = MockCloudProvider(files: ["/dav/a.mp3": "x"])
        let manager = makeManager()

        let task = try await manager.enqueue(
            trackID: nil,
            cloudAccountID: provider.account.id,
            provider: provider,
            remotePath: "/dav/a.mp3",
            fileName: "a.mp3")

        _ = await waitUntil {
            (try? await self.repository.downloadTask(id: task.id))??.state == .completed
        }
        let storedOpt = try await repository.downloadTask(id: task.id)
        let stored = try XCTUnwrap(storedOpt)
        XCTAssertEqual(stored.state, .completed)
    }

    func testPauseAndResumeKeepsBytes() async throws {
        // Larger than one chunk so progress lands between chunk fetches.
        let provider = MockCloudProvider(files: ["/dav/slow.flac": String(repeating: "z", count: 1_600_000)])
        provider.chunkDelayNanoseconds = 150_000_000
        let manager = makeManager()

        let task = try await manager.enqueue(
            trackID: nil,
            cloudAccountID: provider.account.id,
            provider: provider,
            remotePath: "/dav/slow.flac",
            fileName: "slow.flac")

        // Pause shortly after the first chunk lands.
        _ = await waitUntil {
            (await manager.task(id: task.id))?.downloadedBytes ?? 0 > 0
        }
        await manager.pause(id: task.id)
        let paused = await waitUntil {
            (await manager.task(id: task.id))?.state == .paused
        }
        XCTAssertTrue(paused)
        let pausedTaskOpt = try await manager.task(id: task.id)
        let pausedBytes = try XCTUnwrap(pausedTaskOpt).downloadedBytes
        XCTAssertGreaterThan(pausedBytes, 0)

        try await Task.sleep(nanoseconds: 200_000_000)
        let stillPausedOpt = try await manager.task(id: task.id)
        let stillPaused = try XCTUnwrap(stillPausedOpt)
        XCTAssertEqual(stillPaused.state, .paused, "Task stays paused while sleeping")
        // Pause takes effect at a chunk boundary, so bytes may advance past
        // the snapshot taken right after pause() once the in-flight chunk lands.
        XCTAssertGreaterThanOrEqual(stillPaused.downloadedBytes, pausedBytes)

        await manager.resume(id: task.id)
        let finished = await waitUntil {
            (await manager.task(id: task.id))?.state == .completed
        }
        XCTAssertTrue(finished, "Resume must complete the download")

        let finalOpt = try await manager.task(id: task.id)
        let final = try XCTUnwrap(finalOpt)
        let destination = try XCTUnwrap(final.destinationFilePath)
        let data = try Data(contentsOf: URL(fileURLWithPath: destination))
        XCTAssertEqual(data.count, 1_600_000, "Resumed download must be complete")
        XCTAssertEqual(Set(data.prefix(1024)), Set([UInt8(ascii: "z")]))
    }

    func testCancelStopsTask() async throws {
        let provider = MockCloudProvider(files: ["/dav/slow.mp3": String(repeating: "y", count: 8192)])
        provider.chunkDelayNanoseconds = 80_000_000
        let manager = makeManager()

        let task = try await manager.enqueue(
            trackID: nil,
            cloudAccountID: provider.account.id,
            provider: provider,
            remotePath: "/dav/slow.mp3",
            fileName: "slow.mp3")

        await manager.cancel(id: task.id)
        let cancelled = await waitUntil {
            (await manager.task(id: task.id))?.state == .cancelled
        }
        XCTAssertTrue(cancelled)

        let finalOpt = try await manager.task(id: task.id)
        let final = try XCTUnwrap(finalOpt)
        let temporaryURL = destinationDirectory.appendingPathComponent("\(task.id.uuidString).part")
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporaryURL.path), "Temp file cleaned up")
        XCTAssertNil(final.destinationFilePath)
    }

    func testRetryAfterFailureSucceeds() async throws {
        let provider = MockCloudProvider(files: ["/dav/fragile.mp3": "retry-ok"])
        provider.failingPaths = ["/dav/fragile.mp3"]
        let manager = makeManager()

        let task = try await manager.enqueue(
            trackID: nil,
            cloudAccountID: provider.account.id,
            provider: provider,
            remotePath: "/dav/fragile.mp3",
            fileName: "fragile.mp3")

        let failed = await waitUntil {
            (await manager.task(id: task.id))?.state == .failed
        }
        XCTAssertTrue(failed)
        let failedTaskOpt = try await manager.task(id: task.id)
        let failedTask = try XCTUnwrap(failedTaskOpt)
        XCTAssertNotNil(failedTask.errorMessage)

        provider.failingPaths = []
        _ = await manager.retry(id: task.id)
        let completed = await waitUntil {
            (await manager.task(id: task.id))?.state == .completed
        }
        XCTAssertTrue(completed, "Retry after fixing provider must succeed")
    }

    func testMaxConcurrencyIsEnforced() async throws {
        let provider = MockCloudProvider(files: [
            "/dav/1.mp3": String(repeating: "1", count: 1024),
            "/dav/2.mp3": String(repeating: "2", count: 1024),
            "/dav/3.mp3": String(repeating: "3", count: 1024),
            "/dav/4.mp3": String(repeating: "4", count: 1024),
            "/dav/5.mp3": String(repeating: "5", count: 1024),
        ])
        provider.chunkDelayNanoseconds = 100_000_000
        let manager = makeManager()

        for index in 1...5 {
            _ = try await manager.enqueue(
                trackID: nil,
                cloudAccountID: provider.account.id,
                provider: provider,
                remotePath: "/dav/\(index).mp3",
                fileName: "\(index).mp3")
        }

        var observedPeak = 0
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            let running = await manager.runningCount()
            observedPeak = max(observedPeak, running)
            let tasks = await manager.allTasks()
            if tasks.allSatisfy({ $0.state == .completed }) { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertLessThanOrEqual(observedPeak, DownloadManager.maxConcurrentDownloads)

        let allCompleted = await waitUntil {
            await manager.allTasks().allSatisfy { $0.state == .completed }
        }
        XCTAssertTrue(allCompleted, "All five downloads must eventually complete")
    }

    func testProgressStreamReportsTransitions() async throws {
        let provider = MockCloudProvider(files: ["/dav/stream.mp3": "stream-bytes"])
        let manager = makeManager()

        actor StateCollector {
            var states: Set<DownloadState> = []
            func insert(_ state: DownloadState) {
                states.insert(state)
            }
            func has(_ state: DownloadState) -> Bool {
                states.contains(state)
            }
        }
        let collector = StateCollector()
        let stream = await manager.progressStream()
        let consumer = Task {
            for await task in stream {
                await collector.insert(task.state)
                if task.state == .completed { break }
            }
        }

        let task = try await manager.enqueue(
            trackID: nil,
            cloudAccountID: provider.account.id,
            provider: provider,
            remotePath: "/dav/stream.mp3",
            fileName: "stream.mp3")

        let done = await waitUntil {
            (await manager.task(id: task.id))?.state == .completed
        }
        XCTAssertTrue(done)
        _ = await consumer.value
        let sawRunning = await collector.has(.running)
        XCTAssertTrue(sawRunning)
        let sawCompleted = await collector.has(.completed)
        XCTAssertTrue(sawCompleted)
    }

    func testFileNameSanitization() {
        XCTAssertEqual(DownloadManager.sanitized("a/b\\c.mp3"), "a_b_c.mp3")
    }
}
