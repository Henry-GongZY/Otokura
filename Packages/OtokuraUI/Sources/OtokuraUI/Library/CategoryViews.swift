import SwiftUI
import OtokuraCore
import OtokuraAudio
import OtokuraLibrary

/// Detail list for one library category (all songs / artist / album / genre).
public struct CategoryListView: View {
    let category: LibraryViewModel.Category
    @Bindable var viewModel: LibraryViewModel

    @State private var tracks: [Track] = []

    public var body: some View {
        Group {
            if category == .artists {
                ArtistsListView(viewModel: viewModel)
            } else if category == .albums {
                AlbumsListView(viewModel: viewModel)
            } else if category == .genres {
                GenresListView(viewModel: viewModel)
            } else {
                trackList
            }
        }
        .background(OtokuraTheme.background)
        .navigationTitle(category.title)
        .task { await reload() }
    }

    private var trackList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(tracks) { track in
                    TrackRow(track: track) {
                        Task { await viewModel.play(track, in: tracks) }
                    } onToggleFavorite: {
                        Task { await viewModel.toggleFavorite(track) }
                    }
                }
            }
            .padding(OtokuraTheme.contentPadding)
        }
    }

    private func reload() async {
        switch category {
        case .allSongs:
            tracks = await viewModel.allTracks
        case .favorites:
            tracks = await viewModel.favorites
        case .recentlyPlayed:
            tracks = await viewModel.recentlyPlayed
        case .artists, .albums, .genres:
            break
        }
    }
}

/// Artists index list.
struct ArtistsListView: View {
    @Bindable var viewModel: LibraryViewModel

    var body: some View {
        List(viewModel.artists) { artist in
            NavigationLink {
                ArtistDetailView(artist: artist, viewModel: viewModel)
            } label: {
                HStack {
                    Image(systemName: "person.crop.circle.fill")
                        .foregroundStyle(OtokuraTheme.accent)
                    VStack(alignment: .leading) {
                        Text(artist.name)
                        Text("\(artist.albumCount) 专辑 · \(artist.trackCount) 首")
                            .font(OtokuraTheme.captionFont)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.plain)
    }
}

/// Albums index list.
struct AlbumsListView: View {
    @Bindable var viewModel: LibraryViewModel

    var body: some View {
        List(viewModel.albums) { album in
            NavigationLink {
                AlbumDetailView(album: album, viewModel: viewModel)
            } label: {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: OtokuraTheme.cornerSmall)
                        .fill(OtokuraTheme.accent.opacity(0.3))
                        .frame(width: 44, height: 44)
                        .overlay { Image(systemName: "square.stack") }
                    VStack(alignment: .leading) {
                        Text(album.title)
                        Text(album.artist)
                            .font(OtokuraTheme.captionFont)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.plain)
    }
}

/// Genres index list.
struct GenresListView: View {
    @Bindable var viewModel: LibraryViewModel

    var body: some View {
        List(viewModel.genres, id: \.self) { genre in
            NavigationLink {
                GenreDetailView(genre: genre, viewModel: viewModel)
            } label: {
                Label(genre, systemImage: "guitars")
            }
        }
        .listStyle(.plain)
    }
}

/// Artist detail: their tracks grouped by album.
struct ArtistDetailView: View {
    let artist: Artist
    @Bindable var viewModel: LibraryViewModel

    @State private var tracks: [Track] = []

    public var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(tracks) { track in
                    TrackRow(track: track) {
                        Task { await viewModel.play(track, in: tracks) }
                    } onToggleFavorite: {
                        Task { await viewModel.toggleFavorite(track) }
                    }
                }
            }
            .padding(OtokuraTheme.contentPadding)
        }
        .background(OtokuraTheme.background)
        .navigationTitle(artist.name)
        .task {
            tracks = await viewModel.tracks(byArtist: artist.name)
        }
    }
}

/// Album detail: tracks in disc/track order.
struct AlbumDetailView: View {
    let album: Album
    @Bindable var viewModel: LibraryViewModel

    @State private var tracks: [Track] = []

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                header
                LazyVStack(spacing: 0) {
                    ForEach(tracks) { track in
                        TrackRow(track: track) {
                            Task { await viewModel.play(track, in: tracks) }
                        } onToggleFavorite: {
                            Task { await viewModel.toggleFavorite(track) }
                        }
                    }
                }
                .cardSurface()
            }
            .padding(OtokuraTheme.contentPadding)
        }
        .background(OtokuraTheme.background)
        .navigationTitle(album.title)
        .task {
            tracks = await viewModel.tracks(inAlbum: album.title, byArtist: album.artist)
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            RoundedRectangle(cornerRadius: OtokuraTheme.cornerMedium)
                .fill(OtokuraTheme.accent.opacity(0.3))
                .frame(width: 96, height: 96)
                .overlay { Image(systemName: "music.note") }

            VStack(alignment: .leading, spacing: 4) {
                Text(album.title)
                    .font(OtokuraTheme.titleFont)
                Text(album.artist)
                    .foregroundStyle(.secondary)
                if let year = album.year {
                    Text(String(year))
                        .font(OtokuraTheme.captionFont)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Genre detail.
struct GenreDetailView: View {
    let genre: String
    @Bindable var viewModel: LibraryViewModel

    @State private var tracks: [Track] = []

    public var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(tracks) { track in
                    TrackRow(track: track) {
                        Task { await viewModel.play(track, in: tracks) }
                    } onToggleFavorite: {
                        Task { await viewModel.toggleFavorite(track) }
                    }
                }
            }
            .padding(OtokuraTheme.contentPadding)
        }
        .background(OtokuraTheme.background)
        .navigationTitle(genre)
        .task {
            tracks = await viewModel.tracks(inGenre: genre)
        }
    }
}
