import Foundation
import PanMusicCore
import PanMusicLibrary

// MARK: - Queue management

extension PlaybackCoordinator {
    /// Replaces the queue and optionally starts playing at `startIndex`.
    public func setQueue(_ tracks: [Track], startIndex: Int? = nil) async {
        queueItems = tracks.map { PlayQueueItem(track: $0) }
        originalQueueItems = nil
        shuffled = false
        if let startIndex, queueItems.indices.contains(startIndex) {
            await play(at: startIndex)
        } else {
            currentIndexValue = nil
            playing = false
        }
    }

    /// Appends a track to the end of the queue.
    public func addToQueue(_ track: Track) {
        queueItems.append(PlayQueueItem(track: track))
        originalQueueItems = nil
        Task { await refreshPreloadedNextTrack() }
    }

    /// Inserts a track right after the current one ("play next").
    public func playNext(_ track: Track) {
        let insertIndex = (currentIndexValue ?? -1) + 1
        let clamped = min(insertIndex, queueItems.count)
        queueItems.insert(PlayQueueItem(track: track), at: clamped)
        originalQueueItems = nil
        Task { await refreshPreloadedNextTrack() }
    }

    /// Removes the queue item at `index`; keeps the current index stable.
    public func removeFromQueue(at index: Int) {
        guard queueItems.indices.contains(index) else { return }
        queueItems.remove(at: index)
        if let current = currentIndexValue {
            if index < current {
                currentIndexValue = current - 1
            } else if index == current, current >= queueItems.count {
                currentIndexValue = queueItems.isEmpty ? nil : queueItems.count - 1
            }
        }
        Task { await refreshPreloadedNextTrack() }
    }

    /// Clears the queue and stops playback.
    public func clearQueue() async {
        await persistResumePositionForCurrentTrack()
        queueItems.removeAll()
        originalQueueItems = nil
        currentIndexValue = nil
        playing = false
        if let gaplessEngine = engine as? any GaplessCrossfadeEngineProtocol {
            try? await gaplessEngine.prepareNext(url: nil)
        }
        await engine.stop()
        nowPlayingBridge?.clear()
    }
}

// MARK: - Transport

extension PlaybackCoordinator {
    /// Loads (and records a play for) the item at `index` and starts playback.
    public func play(at index: Int? = nil) async {
        if let index, queueItems.indices.contains(index) {
            if let existing = currentIndexValue, existing != index {
                await persistResumePositionForCurrentTrack()
            }
            currentIndexValue = index
        }
        guard let current = currentIndexValue, queueItems.indices.contains(current) else { return }
        let item = queueItems[current]
        guard let url = await trackURLResolver(item.track) else {
            playing = false
            return
        }
        do {
            try await engine.load(url: url)
            await applyResumePositionIfNeeded(for: item.track, queueIndex: current)
            try await engine.play()
            playing = true
            recordPlay(for: item.track)
            await publishNowPlayingMetadata(for: item.track)
            await refreshPreloadedNextTrack()
        } catch {
            playing = false
        }
    }

    /// Publishes track metadata (and artwork when a loader is present) to the
    /// Now Playing surface.
    func publishNowPlayingMetadata(for track: Track) async {
        guard let bridge = nowPlayingBridge else { return }
        let artwork = await artworkLoader?(track)
        bridge.updateMetadata(track: track, artworkImage: artwork)
        bridge.updateProgress(await engine.currentSnapshot())
    }

    /// Pauses playback.
    public func pause() async {
        guard playing else { return }
        await persistResumePositionForCurrentTrack()
        await engine.pause()
        playing = false
    }

    /// Toggles between play and pause.
    public func togglePlayPause() async {
        if playing {
            await pause()
        } else {
            await play()
        }
    }

    /// Stops playback and rewinds to the start of the current track.
    public func stop() async {
        await persistResumePositionForCurrentTrack()
        await engine.stop()
        playing = false
    }

    /// Seeks the current track to `seconds`.
    public func seek(to seconds: Double) async {
        try? await engine.seek(to: seconds)
        await persistResumeAfterSeek(to: seconds)
    }

    /// Applies a playback rate within [0.5, 2.0]; invalid rates are ignored.
    public func setRate(_ rate: Float) async {
        try? await engine.setRate(rate)
    }

    /// Applies an EQ preset through the engine.
    public func applyEQPreset(_ preset: EQPreset) async {
        try? await engine.applyEQPreset(preset)
    }

    /// Skips forward/backward by `seconds`, clamped to the track bounds.
    public func skip(by seconds: Double) async {
        let current = await engine.currentTimeSeconds
        let duration = await engine.durationSeconds
        let target = min(max(current + seconds, 0), max(duration, 0))
        await seek(to: target)
    }
}

// MARK: - Navigation: next / previous / shuffle / repeat

extension PlaybackCoordinator {
    /// Skips to the next track (wraps around the queue).
    public func next() async {
        guard !queueItems.isEmpty else { return }
        let current = currentIndexValue ?? -1
        let target = (current + 1) % queueItems.count
        await play(at: target)
    }

    /// Restarts the current track when more than 3 seconds have played;
    /// otherwise jumps to the previous track (wrapping).
    public func previous() async {
        guard let current = currentIndexValue, !queueItems.isEmpty else { return }
        let position = await engine.currentTimeSeconds
        if position > 3.0 {
            try? await engine.seek(to: 0)
            return
        }
        let target = current == 0 ? queueItems.count - 1 : current - 1
        await play(at: target)
    }

    /// Toggles shuffle; the current track stays active in both states.
    public func toggleShuffle() {
        if shuffled {
            restoreOriginalOrder()
        } else {
            applyShuffle()
        }
        Task { await refreshPreloadedNextTrack() }
    }

    private func applyShuffle() {
        originalQueueItems = queueItems
        guard let current = currentIndexValue, queueItems.indices.contains(current) else {
            queueItems.shuffle()
            shuffled = true
            return
        }
        let currentItem = queueItems[current]
        let rest = queueItems.filter { $0.track.id != currentItem.track.id }
        queueItems = [currentItem] + rest
        currentIndexValue = 0
        shuffled = true
    }

    private func restoreOriginalOrder() {
        guard let original = originalQueueItems else {
            shuffled = false
            return
        }
        let currentID = currentTrack?.id
        queueItems = original
        currentIndexValue = currentID.flatMap { id in
            original.firstIndex { $0.track.id == id }
        } ?? currentIndexValue
        originalQueueItems = nil
        shuffled = false
    }

    /// Cycles repeat mode: off -> all -> one -> off.
    public func cycleRepeatMode() {
        repeatModeValue = switch repeatModeValue {
        case .off: .all
        case .all: .one
        case .one: .off
        }
        Task { await refreshPreloadedNextTrack() }
    }
}

// MARK: - Sleep timer

extension PlaybackCoordinator {
    /// Arms a sleep timer that pauses playback after `duration` seconds.
    public func startSleepTimer(duration: TimeInterval) {
        sleepTask?.cancel()
        sleepTimerEnd = Date().addingTimeInterval(duration)
        sleepTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.fireSleepTimer()
        }
    }

    /// Cancels a pending sleep timer.
    public func cancelSleepTimer() {
        sleepTask?.cancel()
        sleepTask = nil
        sleepTimerEnd = nil
    }

    private func fireSleepTimer() async {
        sleepTask = nil
        sleepTimerEnd = nil
        await pause()
    }
}

// MARK: - Now Playing integration

extension PlaybackCoordinator {
    /// Wires `bridge` to this coordinator: metadata/progress publishing plus
    /// remote command routing (play/pause/next/previous/skip/seek).
    public func attachNowPlaying(
        _ bridge: NowPlayingBridge,
        artworkLoader: (@Sendable (Track) async -> ArtworkImage?)? = nil
    ) {
        nowPlayingBridge = bridge
        self.artworkLoader = artworkLoader
        bridge.router.actions = [
            RemoteCommandKind.play: { [weak self] _ in await self?.play() },
            RemoteCommandKind.pause: { [weak self] _ in await self?.pause() },
            RemoteCommandKind.togglePlayPause: { [weak self] _ in await self?.togglePlayPause() },
            RemoteCommandKind.next: { [weak self] _ in await self?.next() },
            RemoteCommandKind.previous: { [weak self] _ in await self?.previous() },
            RemoteCommandKind.skipForward: { [weak self] _ in await self?.skip(by: 15) },
            RemoteCommandKind.skipBackward: { [weak self] _ in await self?.skip(by: -15) },
            RemoteCommandKind.changePosition: { [weak self] position in
                await self?.seek(to: position ?? 0)
            },
        ]
        bridge.registerCommands()
    }
}

// MARK: - Audio session integration

extension PlaybackCoordinator {
    /// Activates `session` and wires interruption handling: interruptions
    /// pause playback and, when the system says so, playback resumes.
    public func attachAudioSession(_ session: AudioSessionCoordinator) async throws {
        try await session.activate(handlers: AudioSessionHandlers(
            onPause: { [weak self] _ in
                await self?.pauseForInterruption()
            },
            onResume: { [weak self] in
                await self?.resumeAfterInterruption()
            },
            onRouteChange: { _ in }))
    }

    private func pauseForInterruption() async {
        resumeAfterInterruptionPending = playing
        if playing {
            await pause()
        }
    }

    private func resumeAfterInterruption() async {
        guard resumeAfterInterruptionPending else { return }
        resumeAfterInterruptionPending = false
        await play()
    }
}
