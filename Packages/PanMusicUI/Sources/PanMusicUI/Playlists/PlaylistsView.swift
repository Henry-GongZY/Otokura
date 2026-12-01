import SwiftUI
import PanMusicCore

/// Playlists tab: create, rename, delete playlists and manage ordered track lists.
public struct PlaylistsView: View {
    @State private var viewModel: PlaylistsViewModel
    @State private var showsCreateAlert = false
    @State private var newPlaylistName = ""
    @State private var renamingPlaylist: Playlist?
    @State private var renameText = ""

    public init(appModel: AppModel) {
        _viewModel = State(initialValue: PlaylistsViewModel(appModel: appModel))
    }

    public var body: some View {
        NavigationStack {
            content
                .navigationTitle("歌单")
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            newPlaylistName = ""
                            showsCreateAlert = true
                        } label: {
                            Image(systemName: "plus")
                        }
                    }
                }
                .task {
                    await viewModel.loadPlaylists()
                }
                .alert("新建歌单", isPresented: $showsCreateAlert) {
                    TextField("歌单名称", text: $newPlaylistName)
                    Button("取消", role: .cancel) {}
                    Button("创建") {
                        let name = newPlaylistName
                        Task { _ = await viewModel.createPlaylist(named: name) }
                    }
                }
                .alert("重命名歌单", isPresented: renameAlertBinding) {
                    TextField("新名称", text: $renameText)
                    Button("取消", role: .cancel) { renamingPlaylist = nil }
                    Button("保存") {
                        if let target = renamingPlaylist {
                            let name = renameText
                            Task { await viewModel.rename(target, to: name) }
                        }
                        renamingPlaylist = nil
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.playlists.isEmpty && !viewModel.isLoading {
            ContentUnavailableView(
                "暂无歌单",
                systemImage: "music.note.list",
                description: Text("点击右上角 + 创建你的第一个歌单"))
        } else {
            List {
                ForEach(viewModel.playlists) { playlist in
                    NavigationLink {
                        PlaylistDetailView(playlist: playlist, viewModel: viewModel)
                    } label: {
                        playlistRow(playlist)
                    }
                    .contextMenu {
                        Button("重命名") {
                            renameText = playlist.name
                            renamingPlaylist = playlist
                        }
                        Button("删除", role: .destructive) {
                            Task { await viewModel.delete(playlist) }
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button("删除", role: .destructive) {
                            Task { await viewModel.delete(playlist) }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(PanMusicTheme.background)
        }
    }

    private func playlistRow(_ playlist: Playlist) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: PanMusicTheme.cornerSmall)
                .fill(PanMusicTheme.surfaceElevated)
                .frame(width: 44, height: 44)
                .overlay {
                    Image(systemName: playlist.isSmart ? "sparkles" : "music.note.list")
                        .foregroundStyle(PanMusicTheme.accent)
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name)
                    .font(PanMusicTheme.bodyFont)
                Text(playlist.isSmart ? "智能歌单" : "自定义歌单")
                    .font(PanMusicTheme.captionFont)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var renameAlertBinding: Binding<Bool> {
        Binding(
            get: { renamingPlaylist != nil },
            set: { if !$0 { renamingPlaylist = nil } })
    }
}

private struct PlaylistDetailView: View {
    let playlist: Playlist
    @Bindable var viewModel: PlaylistsViewModel
    @State private var showsAddSheet = false

    var body: some View {
        Group {
            if viewModel.playlistTracks.isEmpty {
                ContentUnavailableView(
                    "歌单为空",
                    systemImage: "music.note",
                    description: Text("点击右上角 + 从曲库添加歌曲"))
            } else {
                List {
                    ForEach(viewModel.playlistTracks) { track in
                        Button {
                            Task { await viewModel.play(track) }
                        } label: {
                            trackRow(track)
                        }
                    }
                    .onMove { offsets, destination in
                        Task { await viewModel.moveTrack(fromOffsets: offsets, toOffset: destination) }
                    }
                    .onDelete { offsets in
                        let targets = offsets.map { viewModel.playlistTracks[$0] }
                        Task {
                            for track in targets {
                                await viewModel.removeTrack(track, from: playlist)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(PanMusicTheme.background)
            }
        }
        .navigationTitle(playlist.name)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                #if os(iOS)
                EditButton()
                #endif
                Button {
                    showsAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .task {
            await viewModel.select(playlist)
        }
        .sheet(isPresented: $showsAddSheet) {
            AddTracksToPlaylistSheet(playlist: playlist, viewModel: viewModel)
        }
    }

    private func trackRow(_ track: Track) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(track.title)
                .font(PanMusicTheme.bodyFont)
                .foregroundStyle(.primary)
            Text(track.artist ?? "未知艺术家")
                .font(PanMusicTheme.captionFont)
                .foregroundStyle(.secondary)
        }
    }
}

private struct AddTracksToPlaylistSheet: View {
    let playlist: Playlist
    @Bindable var viewModel: PlaylistsViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(viewModel.libraryTracks) { track in
                Button {
                    Task { await viewModel.addTrack(track, to: playlist) }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .foregroundStyle(.primary)
                            Text(track.artist ?? "未知艺术家")
                                .font(PanMusicTheme.captionFont)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "plus.circle")
                            .foregroundStyle(PanMusicTheme.accent)
                    }
                }
            }
            .navigationTitle("添加到 \(playlist.name)")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
