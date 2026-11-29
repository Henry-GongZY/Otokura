import Foundation

/// Coordinates the platform audio session for background playback.
///
/// Responsibilities (T2.1):
/// - configure the `.playback` background category on activation,
/// - pause on interruptions (phone calls, Siri, ...),
/// - optionally auto-resume when the interruption ends with `shouldResume`,
/// - pause when the output device disappears (headphones unplugged),
/// - publish route changes to observers via `onRouteChange` and
///   `currentRoute`.
///
/// All platform specifics live behind `AudioSessionSystem`.
public actor AudioSessionCoordinator {
    private let system: any AudioSessionSystem
    private var handlers: AudioSessionHandlers?
    private var eventTask: Task<Void, Never>?

    /// Whether the session is currently configured and active.
    public private(set) var isConfigured = false
    /// Most recently reported output route.
    public private(set) var currentRoute: AudioRouteInfo?
    /// When `true`, playback resumes after interruptions ended with
    /// `shouldResume`; defaults to `true`.
    public var autoResumeOnInterruptionEnd = true

    public init(system: any AudioSessionSystem) {
        self.system = system
    }

    /// Configures and activates the session, then starts the event loop.
    public func activate(handlers: AudioSessionHandlers) async throws {
        self.handlers = handlers
        try await system.configureForPlayback()
        try await system.activate()
        isConfigured = true
        currentRoute = await system.currentRouteInfo()
        // Subscribe before returning so events emitted afterwards are
        // buffered by the stream instead of being dropped.
        let events = await system.events()
        eventTask = Task { [weak self] in
            for await event in events {
                guard let self else { break }
                await self.handle(event)
            }
        }
    }

    /// Cancels the event loop and deactivates the session.
    public func deactivate() async {
        eventTask?.cancel()
        eventTask = nil
        handlers = nil
        isConfigured = false
        await system.deactivate()
    }

    // MARK: - Event handling

    private func handle(_ event: AudioSessionEvent) async {
        switch event {
        case .interruptionBegan(let reason):
            await handlers?.onPause(reason)
        case .interruptionEnded(let shouldResume):
            if shouldResume, autoResumeOnInterruptionEnd {
                await handlers?.onResume()
            }
        case .routeChanged(let oldDeviceUnavailable, let newRoute):
            currentRoute = newRoute
            if oldDeviceUnavailable {
                await handlers?.onPause(.headphonesDisconnected)
            } else {
                await handlers?.onRouteChange(newRoute)
            }
        }
    }
}
