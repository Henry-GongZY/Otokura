import Foundation
import PanMusicAudio
import PanMusicCore
import PanMusicLibrary
#if canImport(WidgetKit)
import WidgetKit
#endif

// MARK: - WidgetKit sync & Siri / AppIntents playback control

extension AppModel: PlaybackIntentHandling {
    /// Registers `self` as the process-wide Siri/Widget intent handler, drains any
    /// commands queued while launching, and begins syncing `WidgetPlaybackState`.
    public func bindSystemIntegrations(
        dispatcher: PlaybackIntentDispatcher = .shared,
        widgetStore: WidgetPlaybackStore = .shared
    ) async {
        self.widgetStore = widgetStore
        await syncWidgetState()
        startWidgetObservationIfNeeded()
        await dispatcher.register(handler: self)
    }

    /// Captures the current player track/status/artwork and writes it to `widgetStore`,
    /// then asks WidgetKit to refresh the Now Playing timeline.
    public func syncWidgetState() async {
        let track = player.currentTrack
        let snapshot = player.currentSnapshot
        let artworkData: Data?
        if let hash = track?.artworkHash {
            artworkData = await artworkCache.originalData(forHash: hash)
        } else {
            artworkData = nil
        }

        let state = WidgetPlaybackState(
            trackID: track?.id,
            title: track?.title ?? "未在播放",
            artist: track?.artist ?? "PanMusic",
            album: track?.album,
            isPlaying: player.isPlaying,
            elapsedSeconds: snapshot.currentTimeSeconds,
            durationSeconds: snapshot.durationSeconds,
            formatLabel: Self.formatBadge(for: track),
            artworkJPEGData: artworkData,
            updatedAt: Date()
        )
        widgetStore.saveState(state)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: PanMusicWidgetConstants.nowPlayingWidgetKind)
        #endif
    }

    public func perform(intentCommand: WidgetPlaybackCommand) async -> PlaybackIntentOutcome {
        switch intentCommand {
        case .play:
            return await handlePlayIntent()
        case .pause:
            await player.pause()
            await syncWidgetState()
            return outcome(succeeded: true, dialog: "已暂停播放")
        case .togglePlayPause:
            return await handleTogglePlayPauseIntent()
        case .nextTrack:
            await player.next()
            await syncWidgetState()
            let title = player.currentTrack?.title ?? "下一首"
            return outcome(succeeded: player.currentTrack != nil, dialog: "正在播放 \(title)")
        case .previousTrack:
            await player.previous()
            await syncWidgetState()
            let title = player.currentTrack?.title ?? "上一首"
            return outcome(succeeded: player.currentTrack != nil, dialog: "正在播放 \(title)")
        case .playFavorites:
            return await handlePlayFavoritesIntent()
        case .shuffleLibrary:
            return await handleShuffleLibraryIntent()
        case .setSleepTimer(let minutes):
            return await handleSleepTimerIntent(minutes: minutes)
        case .playTrack(let trackID):
            return await handlePlayTrackIntent(trackID: trackID)
        }
    }

    // MARK: - Intent command handlers

    private func handlePlayIntent() async -> PlaybackIntentOutcome {
        if player.queue.isEmpty {
            let tracks = (try? await repository.allTracks()) ?? []
            guard !tracks.isEmpty else {
                await syncWidgetState()
                return outcome(succeeded: false, dialog: "曲库中还没有歌曲")
            }
            await player.setQueue(tracks, startIndex: 0)
        } else {
            await player.play()
        }
        await syncWidgetState()
        let title = player.currentTrack?.title ?? "音乐"
        return outcome(succeeded: player.isPlaying, dialog: "正在播放 \(title)")
    }

    private func handleTogglePlayPauseIntent() async -> PlaybackIntentOutcome {
        if player.queue.isEmpty {
            return await handlePlayIntent()
        }
        await player.togglePlayPause()
        await syncWidgetState()
        let msg = player.isPlaying
            ? "正在播放 \(player.currentTrack?.title ?? "音乐")"
            : "已暂停播放"
        return outcome(succeeded: true, dialog: msg)
    }

    private func handlePlayFavoritesIntent() async -> PlaybackIntentOutcome {
        let favorites = (try? await repository.favoriteTracks()) ?? []
        guard !favorites.isEmpty else {
            await syncWidgetState()
            return outcome(succeeded: false, dialog: "还没有收藏的歌曲")
        }
        await player.setQueue(favorites, startIndex: 0)
        await syncWidgetState()
        return outcome(
            succeeded: true,
            dialog: "正在播放我喜欢的音乐，共 \(favorites.count) 首"
        )
    }

    private func handleShuffleLibraryIntent() async -> PlaybackIntentOutcome {
        let all = (try? await repository.allTracks()) ?? []
        guard !all.isEmpty else {
            await syncWidgetState()
            return outcome(succeeded: false, dialog: "曲库为空")
        }
        await player.setQueue(all.shuffled(), startIndex: 0)
        await syncWidgetState()
        return outcome(succeeded: true, dialog: "正在随机播放曲库")
    }

    private func handleSleepTimerIntent(minutes: Int) async -> PlaybackIntentOutcome {
        if minutes <= 0 {
            player.cancelSleepTimer()
            await syncWidgetState()
            return outcome(succeeded: true, dialog: "已取消睡眠定时")
        }
        player.startSleepTimer(duration: TimeInterval(minutes * 60))
        await syncWidgetState()
        return outcome(succeeded: true, dialog: "已设置 \(minutes) 分钟后暂停播放")
    }

    private func handlePlayTrackIntent(trackID: UUID) async -> PlaybackIntentOutcome {
        guard let track = try? await repository.track(id: trackID) else {
            return outcome(succeeded: false, dialog: "未找到指定歌曲")
        }
        await player.setQueue([track], startIndex: 0)
        await syncWidgetState()
        return outcome(succeeded: true, dialog: "正在播放 \(track.title)")
    }

    private func startWidgetObservationIfNeeded() {
        guard widgetSyncTask == nil else { return }
        widgetSyncTask = Task { [weak self] in
            var lastTrackID: UUID?
            var lastPlaying = false
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { break }
                let currentID = self.player.currentTrack?.id
                let playing = self.player.isPlaying
                if currentID != lastTrackID || playing != lastPlaying {
                    lastTrackID = currentID
                    lastPlaying = playing
                    await self.syncWidgetState()
                }
            }
        }
    }

    private func outcome(succeeded: Bool, dialog: String) -> PlaybackIntentOutcome {
        PlaybackIntentOutcome(
            succeeded: succeeded,
            dialogMessage: dialog,
            updatedState: widgetStore.loadState()
        )
    }

    private static func formatBadge(for track: Track?) -> String? {
        guard let quality = track?.quality else { return nil }
        let formatName = quality.format.rawValue.uppercased()
        if let bitDepth = quality.bitDepth, quality.isLossless {
            return "\(formatName) \(bitDepth)-bit"
        }
        return formatName
    }
}
