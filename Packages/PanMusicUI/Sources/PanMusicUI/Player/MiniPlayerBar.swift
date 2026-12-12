import SwiftUI
import PanMusicCore
import PanMusicAudio

/// Persistent mini player docked above the tab bar.
public struct MiniPlayerBar: View {
    @Bindable var player: PlaybackCoordinator
    var onOpenNowPlaying: () -> Void

    public init(player: PlaybackCoordinator, onOpenNowPlaying: @escaping () -> Void) {
        self.player = player
        self.onOpenNowPlaying = onOpenNowPlaying
    }

    private var progress: Double {
        let duration = player.currentSnapshot.durationSeconds
        guard duration > 0 else { return 0 }
        return min(max(player.currentSnapshot.currentTimeSeconds / duration, 0), 1)
    }

    public var body: some View {
        VStack(spacing: 0) {
            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .tint(PanMusicTheme.accent)
                .frame(height: 2)

            HStack(spacing: 12) {
                artworkPlaceholder

                VStack(alignment: .leading, spacing: 2) {
                    Text(player.currentTrack?.title ?? "未在播放")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(player.currentTrack?.artist ?? "PanMusic")
                        .font(PanMusicTheme.captionFont)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    Task { await player.togglePlayPause() }
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .disabled(player.currentTrack == nil)

                Button {
                    Task { await player.next() }
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .disabled(player.queue.isEmpty)
            }
            .padding(.horizontal, PanMusicTheme.contentPadding)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpenNowPlaying)
        }
        .background(PanMusicTheme.surfaceElevated, ignoresSafeAreaEdges: [])
        .clipShape(RoundedRectangle(cornerRadius: PanMusicTheme.cornerMedium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PanMusicTheme.cornerMedium, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
        )
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var artworkPlaceholder: some View {
        RoundedRectangle(cornerRadius: PanMusicTheme.cornerSmall)
            .fill(PanMusicTheme.accent.opacity(0.35))
            .frame(width: 42, height: 42)
            .overlay {
                Image(systemName: "music.note")
                    .foregroundStyle(.white)
            }
    }
}
