import Foundation
import Observation
import PanMusicCore
import PanMusicAudio
import PanMusicLibrary

/// View model backing the full-screen Now Playing sheet, synced LRC lyrics,
/// playback queue sheet, and 10-band equalizer controls.
@MainActor
@Observable
public final class NowPlayingViewModel {
    private let appModel: AppModel

    public private(set) var artworkData: Data?
    public private(set) var accentColor: AccentColor?
    public private(set) var lyricsContent: LRCContent?
    public private(set) var selectedPresetKind: BuiltInPreset = .flat
    public private(set) var isCustomEQ = false
    public private(set) var bandGains: [Float] = EQPreset.builtIn(.flat).gains
    public private(set) var currentRate: Float = 1.0

    private var loadedTrackID: UUID?

    public init(appModel: AppModel) {
        self.appModel = appModel
    }

    public var player: PlaybackCoordinator { appModel.player }
    public var currentTrack: Track? { player.currentTrack }

    // MARK: - Track Asset Loading

    /// Loads artwork, accent color, and LRC lyrics whenever the active track changes.
    public func refreshForCurrentTrack() async {
        guard let track = player.currentTrack else {
            loadedTrackID = nil
            artworkData = nil
            accentColor = nil
            lyricsContent = nil
            return
        }
        guard loadedTrackID != track.id else { return }
        loadedTrackID = track.id
        await loadArtwork(for: track)
        loadLyrics(for: track)
    }

    private func loadArtwork(for track: Track) async {
        guard let hash = track.artworkHash else {
            artworkData = nil
            accentColor = nil
            return
        }
        artworkData = await appModel.artworkCache.originalData(forHash: hash)
        accentColor = await appModel.accentColor(forArtworkHash: hash)
    }

    private func loadLyrics(for track: Track) {
        let candidatePaths = [
            track.lrcFilePath,
            track.filePath.map {
                URL(fileURLWithPath: $0).deletingPathExtension().appendingPathExtension("lrc").path
            }
        ].compactMap { $0 }

        for path in candidatePaths {
            if let text = try? String(contentsOfFile: path, encoding: .utf8),
               let parsed = LRCParser.parse(text) {
                lyricsContent = parsed
                return
            }
        }
        lyricsContent = nil
    }

    /// Parses raw LRC text directly (used by previews and tests).
    public func setRawLyrics(_ raw: String) {
        lyricsContent = LRCParser.parse(raw)
    }

    // MARK: - Formatting & Lyrics Sync

    /// Formats a concise audio quality badge, e.g. `FLAC · 24-bit / 96kHz`.
    public func qualityBadgeText(for track: Track) -> String? {
        guard let quality = track.quality else { return nil }
        let formatLabel = quality.format.rawValue.uppercased()
        var details: [String] = []
        if let bitDepth = quality.bitDepth {
            details.append("\(bitDepth)-bit")
        }
        if let sampleRate = quality.sampleRateHz {
            let khz = Double(sampleRate) / 1000.0
            let formatted = khz.truncatingRemainder(dividingBy: 1) == 0
                ? String(format: "%.0fkHz", khz)
                : String(format: "%.1fkHz", khz)
            details.append(formatted)
        } else if let kbps = quality.bitrateKbps {
            details.append("\(kbps) kbps")
        }
        if details.isEmpty { return formatLabel }
        return "\(formatLabel) · \(details.joined(separator: " / "))"
    }

    /// Returns the index of the currently active LRC lyric line at `seconds`.
    public func activeLyricIndex(at seconds: Double) -> Int? {
        lyricsContent?.currentLineIndex(at: seconds)
    }

    /// Seeks playback to the timestamp of a tapped LRC line.
    public func seekToLyric(_ line: LRCLine) async {
        await player.seek(to: line.timeSeconds)
    }

    // MARK: - 10-Band EQ & Playback Rate

    /// Applies one of the built-in 10-band EQ presets.
    public func selectPreset(_ kind: BuiltInPreset) async {
        let preset = EQPreset.builtIn(kind)
        selectedPresetKind = kind
        isCustomEQ = false
        bandGains = preset.gains
        await player.applyEQPreset(preset)
    }

    /// Updates a single EQ band gain and applies the resulting custom 10-band preset.
    public func updateBand(_ index: Int, gain: Float) async {
        guard bandGains.indices.contains(index) else { return }
        let clamped = min(max(gain, EQPreset.gainRange.lowerBound), EQPreset.gainRange.upperBound)
        bandGains[index] = clamped
        isCustomEQ = true
        guard let preset = try? EQPreset(name: "Custom", gains: bandGains) else { return }
        await player.applyEQPreset(preset)
    }

    /// Resets all 10 EQ bands back to flat (0 dB).
    public func resetEQ() async {
        await selectPreset(.flat)
    }

    /// Updates playback speed within [0.5, 2.0].
    public func setRate(_ rate: Float) async {
        let clamped = min(max(rate, 0.5), 2.0)
        currentRate = clamped
        await player.setRate(clamped)
    }

    // MARK: - Sleep Timer & Queue

    /// Arms a sleep timer for `minutes` minutes.
    public func startSleepTimer(minutes: Int) {
        guard minutes > 0 else {
            player.cancelSleepTimer()
            return
        }
        player.startSleepTimer(duration: TimeInterval(minutes * 60))
    }

    /// Cancels an active sleep timer.
    public func cancelSleepTimer() {
        player.cancelSleepTimer()
    }

    /// Jumps playback to a specific queue index.
    public func playQueueItem(at index: Int) async {
        await player.play(at: index)
    }

    /// Removes an item from the playback queue.
    public func removeQueueItem(at index: Int) {
        player.removeFromQueue(at: index)
    }

    /// Formats seconds as `m:ss`.
    public static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }
}
