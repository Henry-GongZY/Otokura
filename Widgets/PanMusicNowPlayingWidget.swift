import AppIntents
import PanMusicCore
import SwiftUI
import WidgetKit
#if canImport(UIKit)
import UIKit
#endif

/// Timeline entry carrying the latest shared `WidgetPlaybackState`.
struct NowPlayingWidgetEntry: TimelineEntry {
    let date: Date
    let state: WidgetPlaybackState
}

/// Reads `WidgetPlaybackStore` snapshots for Home Screen and Lock Screen widgets.
struct NowPlayingTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> NowPlayingWidgetEntry {
        NowPlayingWidgetEntry(date: Date(), state: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (NowPlayingWidgetEntry) -> Void) {
        let state = context.isPreview ? WidgetPlaybackState.placeholder : WidgetPlaybackStore.shared.loadState()
        completion(NowPlayingWidgetEntry(date: Date(), state: state))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingWidgetEntry>) -> Void) {
        let state = WidgetPlaybackStore.shared.loadState()
        let entry = NowPlayingWidgetEntry(date: Date(), state: state)
        let refreshDate = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date()
        completion(Timeline(entries: [entry], policy: .after(refreshDate)))
    }
}

/// Interactive Now Playing widget supporting `.systemSmall`, `.systemMedium`, and `.accessoryRectangular`.
struct PanMusicNowPlayingWidget: Widget {
    let kind = PanMusicWidgetConstants.nowPlayingWidgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NowPlayingTimelineProvider()) { entry in
            NowPlayingWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(
                        colors: [
                            Color(red: 0.08, green: 0.08, blue: 0.11),
                            Color(red: 0.14, green: 0.11, blue: 0.10),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
        }
        .configurationDisplayName("正在播放")
        .description("查看当前播放曲目、音质并快速控制播放。")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

/// Adaptive widget layout for Home Screen small/medium and Lock Screen rectangular families.
struct NowPlayingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NowPlayingWidgetEntry

    private let accent = Color(red: 1.0, green: 0.42, blue: 0.17)

    var body: some View {
        switch family {
        case .systemMedium:
            mediumLayout
        case .accessoryRectangular:
            accessoryLayout
        default:
            smallLayout
        }
    }

    private var smallLayout: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                artworkView(size: 46, cornerRadius: 10)
                Spacer()
                Button(intent: PanMusicPlayPauseIntent()) {
                    Image(systemName: entry.state.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 0)

            if let badge = entry.state.formatLabel {
                Text(badge)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(accent)
                    .lineLimit(1)
            }

            Text(entry.state.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            Text(entry.state.artist)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
        }
    }

    private var mediumLayout: some View {
        HStack(spacing: 14) {
            artworkView(size: 92, cornerRadius: 14)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if let badge = entry.state.formatLabel {
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(accent.opacity(0.2)))
                            .foregroundStyle(accent)
                    }
                    Spacer()
                    Image(systemName: "waveform")
                        .font(.caption)
                        .foregroundStyle(entry.state.isPlaying ? accent : .secondary)
                }

                Text(entry.state.title)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Text(entry.state.artist)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)

                ProgressView(value: entry.state.progress)
                    .tint(accent)

                HStack(spacing: 22) {
                    Button(intent: PanMusicPreviousTrackIntent()) {
                        Image(systemName: "backward.fill")
                            .font(.title3)
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

                    Button(intent: PanMusicPlayPauseIntent()) {
                        Image(systemName: entry.state.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title2)
                            .foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)

                    Button(intent: PanMusicNextTrackIntent()) {
                        Image(systemName: "forward.fill")
                            .font(.title3)
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

                    Spacer()
                }
            }
        }
    }

    private var accessoryLayout: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: entry.state.isPlaying ? "play.fill" : "pause.fill")
                    .font(.caption2)
                Text(entry.state.title)
                    .font(.headline)
                    .lineLimit(1)
            }
            Text(entry.state.artist)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            ProgressView(value: entry.state.progress)
        }
    }

    @ViewBuilder
    private func artworkView(size: CGFloat, cornerRadius: CGFloat) -> some View {
        #if canImport(UIKit)
        if let data = entry.state.artworkJPEGData, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            placeholderArtwork(size: size, cornerRadius: cornerRadius)
        }
        #else
        placeholderArtwork(size: size, cornerRadius: cornerRadius)
        #endif
    }

    private func placeholderArtwork(size: CGFloat, cornerRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(accent.opacity(0.25))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.4))
                    .foregroundStyle(accent)
            }
    }
}

@main
struct PanMusicWidgetsBundle: WidgetBundle {
    var body: some Widget {
        PanMusicNowPlayingWidget()
    }
}
