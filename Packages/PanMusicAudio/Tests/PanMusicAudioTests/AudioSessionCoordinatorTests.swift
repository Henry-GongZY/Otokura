import Foundation
import XCTest
import PanMusicAudio

/// Actor-based fake audio session used to drive coordinator tests offline.
actor MockAudioSessionSystem: AudioSessionSystem {
    private(set) var configureCount = 0
    private(set) var activateCount = 0
    private(set) var deactivateCount = 0
    private var route: AudioRouteInfo
    private var continuation: AsyncStream<AudioSessionEvent>.Continuation?

    init(initialRoute: AudioRouteInfo = AudioRouteInfo(
        outputName: "Built-in Speaker", outputType: "speaker", isWireless: false)) {
        route = initialRoute
    }

    func configureForPlayback() async throws {
        configureCount += 1
    }

    func activate() async throws {
        activateCount += 1
    }

    func deactivate() async {
        deactivateCount += 1
    }

    func currentRouteInfo() async -> AudioRouteInfo {
        route
    }

    func events() async -> AsyncStream<AudioSessionEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: AudioSessionEvent.self)
        self.continuation = continuation
        return stream
    }

    /// Emits a synthetic system event into the stream the coordinator reads.
    func emit(_ event: AudioSessionEvent) {
        continuation?.yield(event)
    }

    func setRoute(_ newRoute: AudioRouteInfo) {
        route = newRoute
    }
}

/// Records handler invocations for assertions.
actor HandlerRecorder {
    private(set) var pauseReasons: [AudioInterruptionReason] = []
    private(set) var resumeCount = 0
    private(set) var routes: [AudioRouteInfo] = []

    func pause(_ reason: AudioInterruptionReason) {
        pauseReasons.append(reason)
    }

    func resume() {
        resumeCount += 1
    }

    func route(_ info: AudioRouteInfo) {
        routes.append(info)
    }

    var handlers: AudioSessionHandlers {
        AudioSessionHandlers(
            onPause: { [weak self] reason in await self?.pause(reason) },
            onResume: { [weak self] in await self?.resume() },
            onRouteChange: { [weak self] route in await self?.route(route) })
    }

    func waitUntil(condition: @Sendable (HandlerRecorder) async -> Bool, timeout: TimeInterval = 2) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition(self) { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return await condition(self)
    }
}

final class AudioSessionCoordinatorTests: XCTestCase {
    func testActivateConfiguresAndActivatesSession() async throws {
        let system = MockAudioSessionSystem()
        let recorder = HandlerRecorder()
        let coordinator = AudioSessionCoordinator(system: system)

        try await coordinator.activate(handlers: await recorder.handlers)

        let configured = await system.configureCount
        let activated = await system.activateCount
        XCTAssertEqual(configured, 1)
        XCTAssertEqual(activated, 1)
        let isConfigured = await coordinator.isConfigured
        XCTAssertTrue(isConfigured)
        let route = await coordinator.currentRoute
        XCTAssertEqual(route?.outputName, "Built-in Speaker")
    }

    func testInterruptionPausesPlayback() async throws {
        let system = MockAudioSessionSystem()
        let recorder = HandlerRecorder()
        let coordinator = AudioSessionCoordinator(system: system)
        try await coordinator.activate(handlers: await recorder.handlers)

        await system.emit(.interruptionBegan(reason: .phoneCall))
        let paused = await recorder.waitUntil { recorder in
            await recorder.pauseReasons.last == .phoneCall
        }
        XCTAssertTrue(paused, "Coordinator must forward interruption began as pause")
    }

    func testInterruptionEndResumesWhenSystemAllows() async throws {
        let system = MockAudioSessionSystem()
        let recorder = HandlerRecorder()
        let coordinator = AudioSessionCoordinator(system: system)
        try await coordinator.activate(handlers: await recorder.handlers)

        await system.emit(.interruptionEnded(shouldResume: true))
        let resumed = await recorder.waitUntil { recorder in
            await recorder.resumeCount == 1
        }
        XCTAssertTrue(resumed)

        await system.emit(.interruptionEnded(shouldResume: false))
        let notResumedAgain = await recorder.waitUntil { recorder in
            await recorder.resumeCount == 2
        }
        XCTAssertFalse(notResumedAgain, "shouldResume=false must not trigger resume")
        let finalCount = await recorder.resumeCount
        XCTAssertEqual(finalCount, 1)
    }

    func testAutoResumeCanBeDisabled() async throws {
        let system = MockAudioSessionSystem()
        let recorder = HandlerRecorder()
        let coordinator = AudioSessionCoordinator(system: system)
        await coordinator.setAutoResume(false)
        try await coordinator.activate(handlers: await recorder.handlers)

        await system.emit(.interruptionEnded(shouldResume: true))
        try await Task.sleep(nanoseconds: 200_000_000)
        let resumeCount = await recorder.resumeCount
        XCTAssertEqual(resumeCount, 0)
    }

    func testHeadphoneUnplugPausesAndUpdatesRoute() async throws {
        let system = MockAudioSessionSystem()
        let recorder = HandlerRecorder()
        let coordinator = AudioSessionCoordinator(system: system)
        try await coordinator.activate(handlers: await recorder.handlers)

        let headphones = AudioRouteInfo(outputName: "Wired Headphones", outputType: "headphones", isWireless: false)
        await system.setRoute(headphones)
        await system.emit(.routeChanged(oldDeviceUnavailable: true, newRoute: headphones))

        let paused = await recorder.waitUntil { recorder in
            await recorder.pauseReasons.last == .headphonesDisconnected
        }
        XCTAssertTrue(paused, "Old device unavailable must pause playback")
        let currentRoute = await coordinator.currentRoute
        XCTAssertEqual(currentRoute, headphones)
    }

    func testRouteChangeWithoutDeviceLossPublishesRoute() async throws {
        let system = MockAudioSessionSystem()
        let recorder = HandlerRecorder()
        let coordinator = AudioSessionCoordinator(system: system)
        try await coordinator.activate(handlers: await recorder.handlers)

        let airplay = AudioRouteInfo(outputName: "Living Room", outputType: "airplay", isWireless: true)
        await system.emit(.routeChanged(oldDeviceUnavailable: false, newRoute: airplay))

        let published = await recorder.waitUntil { recorder in
            await recorder.routes.last == airplay
        }
        XCTAssertTrue(published)
        let pauseCount = await recorder.pauseReasons.count
        XCTAssertEqual(pauseCount, 0, "Route change without device loss must not pause")
        let currentRoute = await coordinator.currentRoute
        XCTAssertEqual(currentRoute, airplay)
    }

    func testDeactivateCancelsAndDeactivates() async throws {
        let system = MockAudioSessionSystem()
        let recorder = HandlerRecorder()
        let coordinator = AudioSessionCoordinator(system: system)
        try await coordinator.activate(handlers: await recorder.handlers)

        await coordinator.deactivate()
        let deactivated = await system.deactivateCount
        XCTAssertEqual(deactivated, 1)
        let isConfigured = await coordinator.isConfigured
        XCTAssertFalse(isConfigured)

        // Events emitted after deactivation must not reach handlers.
        await system.emit(.interruptionBegan(reason: .phoneCall))
        try await Task.sleep(nanoseconds: 150_000_000)
        let pauseCount = await recorder.pauseReasons.count
        XCTAssertEqual(pauseCount, 0)
    }
}

extension AudioSessionCoordinator {
    /// Test helper for configuring auto-resume before activation.
    func setAutoResume(_ enabled: Bool) async {
        autoResumeOnInterruptionEnd = enabled
    }
}
