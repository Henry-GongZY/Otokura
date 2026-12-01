import SwiftUI
import PanMusicCore
import PanMusicAudio
import PanMusicLibrary
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Full-screen Now Playing sheet with dynamic blurred artwork, quality badge,
/// AirPlay route picker, synced LRC lyrics, playback queue, and 10-band EQ.
public struct NowPlayingView: View {
    @State private var viewModel: NowPlayingViewModel
    @State private var showsLyrics = false
    @State private var showsQueue = false
    @State private var showsEQ = false
    @State private var isScrubbing = false
    @State private var scrubSeconds: Double = 0
    @Environment(\.dismiss) private var dismiss

    public init(appModel: AppModel) {
        _viewModel = State(initialValue: NowPlayingViewModel(appModel: appModel))
    }

    public var body: some View {
        ZStack {
            backdropLayer
            VStack(spacing: 20) {
                topBar
                centerStage
                trackHeader
                scrubberSection
                transportControls
                utilityBar
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .task(id: viewModel.currentTrack?.id) {
            await viewModel.refreshForCurrentTrack()
        }
        .sheet(isPresented: $showsQueue) {
            QueueSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $showsEQ) {
            EqualizerSheet(viewModel: viewModel)
        }
    }

    @ViewBuilder
    private var backdropLayer: some View {
        ZStack {
            PanMusicTheme.background.ignoresSafeArea()
            if let image = decodedArtworkImage {
                image
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()
                    .blur(radius: 56)
                    .opacity(0.45)
            } else if let accent = viewModel.accentColor {
                LinearGradient(
                    colors: [
                        Color(red: accent.red, green: accent.green, blue: accent.blue).opacity(0.45),
                        PanMusicTheme.background,
                    ],
                    startPoint: .top,
                    endPoint: .bottom)
                    .ignoresSafeArea()
            }
            Color.black.opacity(0.35).ignoresSafeArea()
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
            Spacer()
            if let track = viewModel.currentTrack,
               let badge = viewModel.qualityBadgeText(for: track) {
                Text(badge)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(.white.opacity(0.14)))
                    .foregroundStyle(.white)
            }
            Spacer()
            AirPlayRoutePickerView()
        }
    }

    @ViewBuilder
    private var centerStage: some View {
        if showsLyrics {
            lyricsStage
        } else {
            artworkStage
        }
    }

    private var artworkStage: some View {
        Group {
            if let image = decodedArtworkImage {
                image
                    .resizable()
                    .scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: PanMusicTheme.cornerLarge)
                    .fill(PanMusicTheme.surfaceElevated)
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: 64))
                            .foregroundStyle(.white.opacity(0.5))
                    }
            }
        }
        .frame(maxWidth: 320, maxHeight: 320)
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: PanMusicTheme.cornerLarge))
        .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
        .scaleEffect(viewModel.player.isPlaying ? 1.0 : 0.92)
        .animation(.spring(duration: 0.35), value: viewModel.player.isPlaying)
    }

    @ViewBuilder
    private var lyricsStage: some View {
        if let lyrics = viewModel.lyricsContent, !lyrics.lines.isEmpty {
            let activeIndex = viewModel.activeLyricIndex(
                at: viewModel.player.currentSnapshot.currentTimeSeconds)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                            let isActive = index == activeIndex
                            Button {
                                Task { await viewModel.seekToLyric(line) }
                            } label: {
                                Text(line.text.isEmpty ? "♪" : line.text)
                                    .font(isActive ? .title3.weight(.bold) : .body)
                                    .foregroundStyle(isActive ? .white : .white.opacity(0.55))
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                            }
                            .id(index)
                        }
                    }
                    .padding(.vertical, 24)
                }
                .onChange(of: activeIndex) { _, newValue in
                    guard let newValue else { return }
                    withAnimation(.easeInOut(duration: 0.25)) {
                        proxy.scrollTo(newValue, anchor: .center)
                    }
                }
            }
            .frame(maxHeight: 320)
        } else {
            ContentUnavailableView(
                "暂无歌词",
                systemImage: "quote.bubble",
                description: Text("将同名 .lrc 文件放在音频同目录即可自动同步"))
                .frame(maxHeight: 320)
        }
    }

    private var trackHeader: some View {
        VStack(spacing: 4) {
            Text(viewModel.currentTrack?.title ?? "未在播放")
                .font(PanMusicTheme.titleFont)
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(viewModel.currentTrack?.artist ?? "PanMusic")
                .font(PanMusicTheme.bodyFont)
                .foregroundStyle(.white.opacity(0.72))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private var scrubberSection: some View {
        let duration = max(viewModel.player.currentSnapshot.durationSeconds, 0)
        let current = isScrubbing ? scrubSeconds : viewModel.player.currentSnapshot.currentTimeSeconds
        return VStack(spacing: 6) {
            Slider(
                value: Binding(
                    get: { min(max(current, 0), max(duration, 1)) },
                    set: { scrubSeconds = $0 }),
                in: 0...max(duration, 1),
                onEditingChanged: { editing in
                    isScrubbing = editing
                    if !editing {
                        let target = scrubSeconds
                        Task { await viewModel.player.seek(to: target) }
                    }
                })
                .tint(PanMusicTheme.accent)
                .disabled(duration <= 0)
            HStack {
                Text(NowPlayingViewModel.formatTime(current))
                Spacer()
                Text(NowPlayingViewModel.formatTime(duration))
            }
            .font(PanMusicTheme.captionFont.monospacedDigit())
            .foregroundStyle(.white.opacity(0.65))
        }
    }

    private var transportControls: some View {
        HStack(spacing: 28) {
            Button {
                viewModel.player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .foregroundStyle(viewModel.player.isShuffled ? PanMusicTheme.accent : .white.opacity(0.75))
            }
            Button {
                Task { await viewModel.player.previous() }
            } label: {
                Image(systemName: "backward.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
            }
            Button {
                Task { await viewModel.player.togglePlayPause() }
            } label: {
                Image(systemName: viewModel.player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.white)
            }
            Button {
                Task { await viewModel.player.next() }
            } label: {
                Image(systemName: "forward.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
            }
            Button {
                viewModel.player.cycleRepeatMode()
            } label: {
                Image(systemName: repeatIconName)
                    .foregroundStyle(
                        viewModel.player.repeatMode == .off ? .white.opacity(0.75) : PanMusicTheme.accent)
            }
        }
        .disabled(viewModel.currentTrack == nil && viewModel.player.queue.isEmpty)
    }

    private var utilityBar: some View {
        HStack(spacing: 24) {
            Button {
                showsLyrics.toggle()
            } label: {
                Image(systemName: showsLyrics ? "quote.bubble.fill" : "quote.bubble")
                    .foregroundStyle(showsLyrics ? PanMusicTheme.accent : .white.opacity(0.8))
            }
            Button {
                showsEQ = true
            } label: {
                Image(systemName: "slider.vertical.3")
                    .foregroundStyle(.white.opacity(0.8))
            }
            Menu {
                ForEach([Float(0.5), 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                    Button(String(format: "%.2gx", rate)) {
                        Task { await viewModel.setRate(rate) }
                    }
                }
            } label: {
                Text(String(format: "%.2gx", viewModel.currentRate))
                    .font(PanMusicTheme.captionFont.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
            }
            Menu {
                Button("15 分钟") { viewModel.startSleepTimer(minutes: 15) }
                Button("30 分钟") { viewModel.startSleepTimer(minutes: 30) }
                Button("60 分钟") { viewModel.startSleepTimer(minutes: 60) }
                if viewModel.player.sleepTimerEndDate != nil {
                    Button("取消定时", role: .destructive) { viewModel.cancelSleepTimer() }
                }
            } label: {
                Image(systemName: "moon.zzz.fill")
                    .foregroundStyle(
                        viewModel.player.sleepTimerEndDate != nil ? PanMusicTheme.accent : .white.opacity(0.8))
            }
            Button {
                showsQueue = true
            } label: {
                Image(systemName: "list.bullet")
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .font(.title3)
    }

    private var repeatIconName: String {
        switch viewModel.player.repeatMode {
        case .off, .all: "repeat"
        case .one: "repeat.1"
        }
    }

    private var decodedArtworkImage: Image? {
        guard let data = viewModel.artworkData else { return nil }
        #if canImport(UIKit)
        guard let uiImage = UIImage(data: data) else { return nil }
        return Image(uiImage: uiImage)
        #elseif canImport(AppKit)
        guard let nsImage = NSImage(data: data) else { return nil }
        return Image(nsImage: nsImage)
        #else
        return nil
        #endif
    }
}
