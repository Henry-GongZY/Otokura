import SwiftUI
import PanMusicCore
import PanMusicAudio
#if canImport(AVKit) && canImport(UIKit)
import AVKit
#endif

/// Cross-platform AirPlay route picker wrapping `AVRoutePickerView` on iOS.
struct AirPlayRoutePickerView: View {
    var body: some View {
        #if canImport(AVKit) && canImport(UIKit)
        IOSRoutePickerRepresentable()
            .frame(width: 28, height: 28)
        #else
        Image(systemName: "airplayaudio")
            .font(.title3)
            .foregroundStyle(.secondary)
        #endif
    }
}

#if canImport(AVKit) && canImport(UIKit)
private struct IOSRoutePickerRepresentable: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .white
        picker.activeTintColor = UIColor(PanMusicTheme.accent)
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
#endif

/// 10-band equalizer modal sheet with built-in presets and per-band sliders.
struct EqualizerSheet: View {
    @Bindable var viewModel: NowPlayingViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                presetStrip
                bandSliders
            }
            .padding(.vertical, 12)
            .background(PanMusicTheme.background)
            .navigationTitle("10 段均衡器")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("重置") {
                        Task { await viewModel.resetEQ() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private var presetStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(BuiltInPreset.allCases, id: \.self) { kind in
                    let active = !viewModel.isCustomEQ && viewModel.selectedPresetKind == kind
                    Button {
                        Task { await viewModel.selectPreset(kind) }
                    } label: {
                        Text(presetLabel(kind))
                            .font(PanMusicTheme.captionFont)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(active ? PanMusicTheme.accent : PanMusicTheme.surface))
                            .foregroundStyle(active ? .white : .primary)
                    }
                }
            }
            .padding(.horizontal, PanMusicTheme.contentPadding)
        }
    }

    private var bandSliders: some View {
        List {
            ForEach(0..<EQPreset.bandCount, id: \.self) { index in
                bandRow(index: index)
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func bandRow(index: Int) -> some View {
        let freq = EQPreset.standardFrequenciesHz[index]
        let freqLabel = freq >= 1000 ? "\(Int(freq / 1000))kHz" : "\(Int(freq))Hz"
        let gain = viewModel.bandGains[index]
        return HStack(spacing: 12) {
            Text(freqLabel)
                .font(PanMusicTheme.captionFont.monospacedDigit())
                .frame(width: 48, alignment: .leading)
            Slider(
                value: Binding(
                    get: { Double(viewModel.bandGains[index]) },
                    set: { value in
                        Task { await viewModel.updateBand(index, gain: Float(value)) }
                    }),
                in: Double(EQPreset.gainRange.lowerBound)...Double(EQPreset.gainRange.upperBound),
                step: 0.5)
                .tint(PanMusicTheme.accent)
            Text(String(format: "%+.1f", gain))
                .font(PanMusicTheme.captionFont.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
        }
    }

    private func presetLabel(_ kind: BuiltInPreset) -> String {
        switch kind {
        case .flat: "平坦"
        case .bassBoost: "重低音"
        case .trebleBoost: "高音增强"
        case .vocalBoost: "人声"
        case .pop: "流行"
        case .rock: "摇滚"
        case .jazz: "爵士"
        case .classical: "古典"
        case .electronic: "电子"
        case .hipHop: "嘻哈"
        }
    }
}

/// Playback queue modal sheet supporting jump-to-track and swipe removal.
struct QueueSheet: View {
    @Bindable var viewModel: NowPlayingViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.player.queue.isEmpty {
                    ContentUnavailableView(
                        "播放队列为空",
                        systemImage: "list.bullet",
                        description: Text("从曲库或歌单点击歌曲开始播放"))
                } else {
                    List {
                        ForEach(Array(viewModel.player.queue.enumerated()), id: \.element.id) { index, item in
                            queueRow(index: index, item: item)
                        }
                        .onDelete { offsets in
                            for index in offsets.sorted(by: >) {
                                viewModel.removeQueueItem(at: index)
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(PanMusicTheme.background)
            .navigationTitle("播放队列 (\(viewModel.player.queue.count))")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func queueRow(index: Int, item: PlayQueueItem) -> some View {
        let isCurrent = viewModel.player.currentIndex == index
        return Button {
            Task { await viewModel.playQueueItem(at: index) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isCurrent ? "speaker.wave.2.fill" : "music.note")
                    .foregroundStyle(isCurrent ? PanMusicTheme.accent : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.track.title)
                        .font(PanMusicTheme.bodyFont)
                        .foregroundStyle(isCurrent ? PanMusicTheme.accent : .primary)
                        .lineLimit(1)
                    Text(item.track.artist ?? "未知艺术家")
                        .font(PanMusicTheme.captionFont)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
        }
    }
}
