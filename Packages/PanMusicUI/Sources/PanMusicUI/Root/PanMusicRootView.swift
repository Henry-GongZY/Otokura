import SwiftUI
import PanMusicCore
import PanMusicAudio
import PanMusicLibrary
import PanMusicCloud

/// Root entry view: 4-tab navigation (Library / Playlists / Cloud / Settings)
/// with a persistent mini player above the tab bar.
public struct PanMusicRootView: View {
    @State private var appModel: AppModel?
    @State private var selectedTab: AppTab = .library
    @State private var showsNowPlaying = false

    public enum AppTab: Hashable {
        case library
        case playlists
        case cloud
        case settings
    }

    public init() {}

    public var body: some View {
        Group {
            if let appModel {
                tabRoot(appModel: appModel)
            } else {
                launchScreen
            }
        }
        .task {
            if appModel == nil {
                appModel = try? await AppModel.standard()
            }
        }
        .panMusicTheme()
    }

    private var launchScreen: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("PanMusic")
                .font(PanMusicTheme.titleFont)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tabRoot(appModel: AppModel) -> some View {
        TabView(selection: $selectedTab) {
            LibraryHomeView(appModel: appModel)
                .tabItem { Label("曲库", systemImage: "music.note.list") }
                .tag(AppTab.library)

            PlaylistsView(appModel: appModel)
                .tabItem { Label("歌单", systemImage: "music.note.stack") }
                .tag(AppTab.playlists)

            CloudView(appModel: appModel)
                .tabItem { Label("云盘", systemImage: "cloud.fill") }
                .tag(AppTab.cloud)

            SettingsView(appModel: appModel)
                .tabItem { Label("设置", systemImage: "gearshape.fill") }
                .tag(AppTab.settings)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            MiniPlayerBar(player: appModel.player) {
                showsNowPlaying = true
            }
        }
        .sheet(isPresented: $showsNowPlaying) {
            NowPlayingView(appModel: appModel)
        }
        .tint(PanMusicTheme.accent)
    }
}

#Preview {
    PanMusicRootView()
}
