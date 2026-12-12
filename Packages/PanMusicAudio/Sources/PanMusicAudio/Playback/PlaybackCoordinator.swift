import Foundation
import Observation
import PanMusicCore
import PanMusicLibrary

/// Queue and transport coordinator driving an `AudioEngineProtocol`.
///
/// `@MainActor @Observable` so SwiftUI views can bind directly to queue
/// position, play state, snapshot progress, shuffle/repeat and sleep timer.
/// Playback history is written through the injected library repository.
@MainActor
@Observable
public final class PlaybackCoordinator {
    /// Resolves the playable URL for a track; injectable so the local
    /// streaming proxy can be wired in later (T3.3).
    public var trackURLResolver: @Sendable (Track) async -> URL?
    /// Loads artwork for the Now Playing surface (injected by the app layer).
    public var artworkLoader: (@Sendable (Track) async -> ArtworkImage?)?
    /// Automatic resume policy for audiobooks, podcasts, and long-form audio.
    public var resumePolicy: ResumePositionPolicy = .default

    var nowPlayingBridge: NowPlayingBridge?
    let engine: any AudioEngineProtocol
    let repository: any LibraryRepositoryProtocol

    internal(set) var queueItems: [PlayQueueItem] = []
    internal(set) var currentIndexValue: Int?
    internal(set) var originalQueueItems: [PlayQueueItem]?

    internal(set) var playing = false
    internal(set) var snapshotValue = PlaybackSnapshot()
    internal(set) var repeatModeValue = RepeatMode.off
    internal(set) var shuffled = false
    internal(set) var sleepTimerEnd: Date?
    var transitionModeValue: AudioTransitionMode = .gapless

    nonisolated(unsafe) private var observationTask: Task<Void, Never>?
    nonisolated(unsafe) var transitionObservationTask: Task<Void, Never>?
    private var snapshotObservationReady = false
    private var transitionObservationReady = false
    private var observationWaiters: [CheckedContinuation<Void, Never>] = []
    nonisolated(unsafe) var sleepTask: Task<Void, Never>?
    var resumeAfterInterruptionPending = false
    var lastResumeCheckpointSeconds: Double = 0

    /// Creates a coordinator bound to `engine`; history is recorded via
    /// `repository`.
    public init(
        engine: any AudioEngineProtocol,
        repository: any LibraryRepositoryProtocol,
        trackURLResolver: @escaping @Sendable (Track) async -> URL? = { track in
            track.filePath.map { URL(fileURLWithPath: $0) }
        },
        nowPlayingBridge: NowPlayingBridge? = nil
    ) {
        self.engine = engine
        self.repository = repository
        self.trackURLResolver = trackURLResolver
        self.nowPlayingBridge = nowPlayingBridge
        observationTask = Task { [weak self] in
            // Weakly held so the loop terminates once the coordinator is
            // released; MainActor isolation keeps snapshot handling serialized.
            let stream = await self?.engine.snapshotStream()
            guard let stream else { return }
            await self?.markObservationReady()
            for await snapshot in stream {
                guard let self else { break }
                await self.processSnapshot(snapshot)
            }
        }
        startTransitionObservationIfSupported()
    }

    deinit {
        observationTask?.cancel()
        transitionObservationTask?.cancel()
        sleepTask?.cancel()
    }

    // MARK: - Published state accessors

    /// The current playback queue.
    public var queue: [PlayQueueItem] { queueItems }
    /// Index of the active queue item, if any.
    public var currentIndex: Int? { currentIndexValue }
    /// Whether playback is currently running.
    public var isPlaying: Bool { playing }
    /// Latest engine snapshot (status/position/duration/rate/volume).
    public var currentSnapshot: PlaybackSnapshot { snapshotValue }
    /// Active repeat mode.
    public var repeatMode: RepeatMode { repeatModeValue }
    /// Whether the queue is shuffled.
    public var isShuffled: Bool { shuffled }
    /// End date of the armed sleep timer, if any.
    public var sleepTimerEndDate: Date? { sleepTimerEnd }
    /// Current track-to-track transition mode (gapless / crossfade / off).
    public var transitionMode: AudioTransitionMode { transitionModeValue }
    /// The currently playing (or loaded) track.
    public var currentTrack: Track? {
        guard let currentIndexValue, queueItems.indices.contains(currentIndexValue) else { return nil }
        return queueItems[currentIndexValue].track
    }

    /// Suspend/resume helper guaranteeing the observation loop is subscribed
    /// before synthetic engine events are emitted (used by tests).
    public func waitForObservationStart() async {
        if snapshotObservationReady && transitionObservationReady { return }
        await withCheckedContinuation { continuation in
            observationWaiters.append(continuation)
        }
    }

    // MARK: - Engine observation

    /// Marks the observation loop as subscribed and releases waiters.
    func markObservationReady() {
        snapshotObservationReady = true
        releaseObservationWaitersIfReady()
    }

    func markTransitionObservationReady() {
        transitionObservationReady = true
        releaseObservationWaitersIfReady()
    }

    private func releaseObservationWaitersIfReady() {
        guard snapshotObservationReady && transitionObservationReady else { return }
        let waiters = observationWaiters
        observationWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    /// Applies one engine snapshot to observable state and reacts to finish.
    func processSnapshot(_ snapshot: PlaybackSnapshot) {
        snapshotValue = snapshot
        nowPlayingBridge?.updateProgress(snapshot)
        maybeCheckpointResumePosition(for: snapshot)
        if snapshot.status == .finished {
            Task { await handleFinished() }
        }
    }

    /// Auto-advance behavior when the engine reports a natural finish.
    func handleFinished() async {
        await clearResumePositionOnFinish()
        switch repeatModeValue {
        case .one:
            await replayCurrentTrack()
        case .all:
            guard !queueItems.isEmpty else { return }
            let next = ((currentIndexValue ?? 0) + 1) % queueItems.count
            await play(at: next)
        case .off:
            if let current = currentIndexValue, current + 1 < queueItems.count {
                await play(at: current + 1)
            } else {
                playing = false
                await engine.stop()
            }
        }
    }

    func replayCurrentTrack() async {
        do {
            try await engine.seek(to: 0)
            try await engine.play()
            playing = true
        } catch {
            playing = false
        }
    }

    // MARK: - History

    func recordPlay(for track: Track) {
        let repository = self.repository
        Task {
            try? await repository.recordPlay(trackID: track.id, playedAt: Date())
        }
    }
}
