import SwiftUI
import PanMusicCore
import PanMusicAudio
import PanMusicLibrary

/// Library tab: quick category grid, curated rows and the global FTS5 search.
public struct LibraryHomeView: View {
    @State private var viewModel: LibraryViewModel

    public init(appModel: AppModel) {
        _viewModel = State(initialValue: LibraryViewModel(appModel: appModel))
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    SearchField(query: $viewModel.searchQuery, isSearching: viewModel.isSearching)

                    if !viewModel.searchQuery.isEmpty {
                        searchResultsSection
                    } else {
                        categoryGrid
                        if !viewModel.recentlyAdded.isEmpty {
                            trackRowSection(title: "最近添加", tracks: viewModel.recentlyAdded)
                        }
                        if !viewModel.recentlyPlayed.isEmpty {
                            trackRowSection(title: "最近播放", tracks: viewModel.recentlyPlayed)
                        }
                        if !viewModel.favorites.isEmpty {
                            trackRowSection(title: "收藏", tracks: viewModel.favorites)
                        }
                    }
                }
                .padding(PanMusicTheme.contentPadding)
            }
            .background(PanMusicTheme.background)
            .navigationTitle("曲库")
            .task { await viewModel.loadLibrary() }
        }
    }

    // MARK: - Sections

    private var categoryGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
            ForEach(LibraryViewModel.Category.allCases) { category in
                NavigationLink(value: category) {
                    CategoryCard(category: category, count: count(for: category))
                }
                .buttonStyle(.plain)
            }
        }
        .navigationDestination(for: LibraryViewModel.Category.self) { category in
            CategoryListView(category: category, viewModel: viewModel)
        }
    }

    private var searchResultsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("搜索结果 (\(viewModel.searchResults.count))")
                .font(PanMusicTheme.sectionFont)
            if viewModel.searchResults.isEmpty, !viewModel.isSearching {
                Text("没有匹配的歌曲")
                    .font(PanMusicTheme.captionFont)
                    .foregroundStyle(.secondary)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(viewModel.searchResults) { track in
                        TrackRow(track: track) {
                            Task { await viewModel.playSearchResult(track) }
                        } onToggleFavorite: {
                            Task { await viewModel.toggleFavorite(track) }
                        }
                    }
                }
            }
        }
    }

    private func trackRowSection(title: String, tracks: [Track]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(PanMusicTheme.sectionFont)
            LazyVStack(spacing: 0) {
                ForEach(tracks.prefix(5)) { track in
                    TrackRow(track: track) {
                        Task { await viewModel.play(track, in: tracks) }
                    } onToggleFavorite: {
                        Task { await viewModel.toggleFavorite(track) }
                    }
                }
            }
            .cardSurface()
        }
    }

    private func count(for category: LibraryViewModel.Category) -> Int {
        switch category {
        case .allSongs: viewModel.allTracks.count
        case .artists: viewModel.artists.count
        case .albums: viewModel.albums.count
        case .genres: viewModel.genres.count
        case .favorites: viewModel.favorites.count
        case .recentlyPlayed: viewModel.recentlyPlayed.count
        }
    }
}

/// 200 ms-debounced search field bound to `LibraryViewModel.searchQuery`.
struct SearchField: View {
    @Binding var query: String
    var isSearching: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索歌曲、艺术家、专辑", text: $query)
                .textFieldStyle(.plain)
            if isSearching {
                ProgressView()
            } else if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(PanMusicTheme.surface, in: RoundedRectangle(cornerRadius: PanMusicTheme.cornerMedium))
    }
}

/// Quick-access category card.
struct CategoryCard: View {
    let category: LibraryViewModel.Category
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: category.systemImage)
                .font(.title2)
                .foregroundStyle(PanMusicTheme.accent)
            Text(category.title)
                .font(.subheadline.weight(.semibold))
            Text("\(count) 项")
                .font(PanMusicTheme.captionFont)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .cardSurface()
    }
}

/// One track row with play and favorite actions.
struct TrackRow: View {
    let track: Track
    var onPlay: () -> Void
    var onToggleFavorite: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: PanMusicTheme.cornerSmall)
                .fill(PanMusicTheme.accent.opacity(0.3))
                .frame(width: 40, height: 40)
                .overlay {
                    Image(systemName: "music.note")
                        .font(.caption)
                        .foregroundStyle(.white)
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.subheadline)
                    .lineLimit(1)
                Text(track.artist ?? "未知艺术家")
                    .font(PanMusicTheme.captionFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                onToggleFavorite()
            } label: {
                Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                    .foregroundStyle(track.isFavorite ? PanMusicTheme.accent : .secondary)
            }
            .buttonStyle(.plain)

            Button {
                onPlay()
            } label: {
                Image(systemName: "play.circle.fill")
                    .font(.title3)
                    .foregroundStyle(PanMusicTheme.accent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture(perform: onPlay)
    }
}
