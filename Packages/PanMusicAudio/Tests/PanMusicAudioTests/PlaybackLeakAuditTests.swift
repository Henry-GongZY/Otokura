import Foundation
import PanMusicCloud
import PanMusicCore
import PanMusicLibrary
import XCTest
@testable import PanMusicAudio

final class PlaybackLeakAuditTests: XCTestCase {
    @MainActor
    func testPlaybackCoordinatorAndBridgeDeallocateWithoutRetainCycles() async throws {
        let database = try LibraryDatabase(inMemory: true)
        let repository = GRDBLibraryRepository(database: database)

        weak var weakCoordinator: PlaybackCoordinator?
        weak var weakEngine: MockPlaybackEngine?
        weak var weakBridge: NowPlayingBridge?

        try await {
            let engine = MockPlaybackEngine()
            let bridge = NowPlayingBridge()
            let coordinator = PlaybackCoordinator(
                engine: engine,
                repository: repository,
                nowPlayingBridge: bridge
            )
            weakCoordinator = coordinator
            weakEngine = engine
            weakBridge = bridge

            await coordinator.waitForObservationStart()
            coordinator.attachNowPlaying(bridge)
            let track = Track(title: "Audit", fileName: "audit.mp3", filePath: "/local/audit.mp3")
            try await repository.upsert(track: track)
            await coordinator.setQueue([track], startIndex: 0)
            coordinator.startSleepTimer(duration: 60)
            await coordinator.clearQueue()
            bridge.unregisterCommands()
        }()

        // Yield briefly for cancelled observation tasks to exit.
        for _ in 0..<20 where weakCoordinator != nil || weakEngine != nil || weakBridge != nil {
            try? await Task.sleep(for: .milliseconds(15))
        }

        XCTAssertNil(weakCoordinator, "PlaybackCoordinator leaked")
        XCTAssertNil(weakEngine, "AudioEngine leaked")
        XCTAssertNil(weakBridge, "NowPlayingBridge leaked")
    }

    func testLocalStreamingProxyDeallocatesAfterStop() async throws {
        let cacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("proxy-leak-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        weak var weakProxy: LocalStreamingProxy?
        try await {
            let cache = ChunkCacheManager(directory: cacheDir)
            let proxy = LocalStreamingProxy(cache: cache)
            weakProxy = proxy
            try await proxy.start()
            await proxy.stop()
        }()

        for _ in 0..<20 where weakProxy != nil {
            try? await Task.sleep(for: .milliseconds(15))
        }
        XCTAssertNil(weakProxy, "LocalStreamingProxy leaked")
    }
}
