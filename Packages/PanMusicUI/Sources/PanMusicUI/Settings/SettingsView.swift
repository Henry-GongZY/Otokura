import SwiftUI
import PanMusicCore

/// Settings tab: storage breakdown, cache limit, one-tap cache cleanup,
/// Wi-Fi-only toggles, and default equalizer preset.
public struct SettingsView: View {
    @State private var viewModel: SettingsViewModel
    @State private var showsClearConfirmation = false

    public init(appModel: AppModel) {
        _viewModel = State(initialValue: SettingsViewModel(appModel: appModel))
    }

    public var body: some View {
        NavigationStack {
            Form {
                storageSection
                networkSection
                audioSection
                aboutSection
            }
            .scrollContentBackground(.hidden)
            .background(PanMusicTheme.background)
            .navigationTitle("设置")
            .task {
                await viewModel.refreshStorageStats()
            }
            .refreshable {
                await viewModel.refreshStorageStats()
            }
            .confirmationDialog(
                "确认清理缓存？",
                isPresented: $showsClearConfirmation,
                titleVisibility: .visible
            ) {
                Button("清理封面与流媒体缓存", role: .destructive) {
                    Task { await viewModel.clearAllCaches() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将释放 \(SettingsViewModel.formatBytes(viewModel.totalCacheBytes))，已下载的离线歌曲不会被删除。")
            }
        }
    }

    private var storageSection: some View {
        Section {
            storageRow(title: "封面缩略图缓存", bytes: viewModel.artworkCacheBytes)
            storageRow(title: "流媒体边播边存缓存", bytes: viewModel.streamingCacheBytes)
            storageRow(title: "已下载离线歌曲", bytes: viewModel.offlineDownloadsBytes)

            Picker("缓存上限", selection: $viewModel.cacheLimit) {
                ForEach(CacheLimitOption.allCases, id: \.self) { option in
                    Text(option.rawValue).tag(option)
                }
            }

            Button(role: .destructive) {
                showsClearConfirmation = true
            } label: {
                HStack {
                    Text("一键清理缓存")
                    Spacer()
                    if viewModel.isClearing {
                        ProgressView()
                    } else {
                        Text(SettingsViewModel.formatBytes(viewModel.totalCacheBytes))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(viewModel.isClearing || viewModel.totalCacheBytes == 0)
        } header: {
            Text("存储空间管理")
        } footer: {
            Text("清理缓存仅释放封面与临时分块缓存，不会删除用户手动下载的离线歌曲。")
        }
    }

    private var networkSection: some View {
        Section("网络与下载") {
            Toggle("仅在 Wi-Fi 下串流播放", isOn: $viewModel.wifiOnlyStreaming)
            Toggle("仅在 Wi-Fi 下离线下载", isOn: $viewModel.wifiOnlyDownloads)
        }
    }

    private var audioSection: some View {
        Section("音效") {
            Picker(
                "默认均衡器预设",
                selection: Binding(
                    get: { viewModel.defaultEQPreset },
                    set: { preset in
                        Task { await viewModel.applyDefaultEQPreset(preset) }
                    })) {
                ForEach(BuiltInPreset.allCases, id: \.self) { preset in
                    Text(preset.displayTitle).tag(preset)
                }
            }
        }
    }

    private var aboutSection: some View {
        Section("关于") {
            HStack {
                Text("版本")
                Spacer()
                Text(PanMusicCoreModule.version)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func storageRow(title: String, bytes: Int64) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(SettingsViewModel.formatBytes(bytes))
                .font(PanMusicTheme.captionFont.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}
