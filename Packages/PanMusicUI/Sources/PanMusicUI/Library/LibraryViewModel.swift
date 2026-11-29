import Foundation
import Observation
import PanMusicCore
import PanMusicAudio
import PanMusicLibrary

/// View model behind the Library tab.
///
/// Loads library sections from the repository and exposes a 200 ms debounced
/// FTS5 global search. Playback is delegated to the shared coordinator.
@MainActor
@Observable
public final class LibraryViewModel {
    /// Library categories rendered on the home grid.
    public enum Category: String, CaseIterable, Identifiable, Hashable {
        case allSongs
        case artists
        case albums
        case genres
        case favorites
        case recentlyPlayed

        public var id: String { rawValue }

        var title: String {
            switch self {
            case .allSongs: "全部歌曲"
            case .artists: "艺术家"
            case .albums: "专辑"
            case .genres: "流派"
            case .favorites: "收藏"
            case .recentlyPlayed: "最近播放"
            }
        }

        var systemImage: String {
            switch self {
            case .allSongs: "music.note.list"
            case .artists: "person.fill"
            case .albums: "square.stack"
            case .genres: "guitars"
            case .favorites: "heart.fill"
            case .recentlyPlayed: "clock.fill"
            }
        }
    }

    /// Debounce window for the global search field.
    public static let searchDebounceNanos: UInt64 = 200_000_000

    private let appModel: AppModel

    public private(set) var allTracks: [Track] = []
    public private(set) var albums: [Album] = []
    public private(set) var artists: [Artist] = []
    public private(set) var genres: [String] = []
    public private(set) var favorites: [Track] = []
    public private(set) var recentlyAdded: [Track] = []
    public private(set) var recentlyPlayed: [Track] = []
    public private(set) var searchResults: [Track] = []
    public private(set) var isSearching = false
    public private(set) var isLoading = false

    /// Bound to the search field; schedules a debounced FTS5 query.
    public var searchQuery = "" {
        didSet {
            if searchQuery != oldValue {
                scheduleSearch()
            }
        }
    }

    private var searchTask: Task<Void, Never>?

    public init(appModel: AppModel) {
        self.appModel = appModel
    }

    var repository: GRDBLibraryRepository { appModel.repository }
    var player: PlaybackCoordinator { appModel.player }

    // MARK: - Loading

    /// Refreshes every library section.
    public func loadLibrary() async {
        isLoading = true
        defer { isLoading = false }
        let repository = repository
        allTracks = (try? await repository.allTracks()) ?? []
        albums = (try? await repository.albums()) ?? []
        artists = (try? await repository.artists()) ?? []
        genres = (try? await repository.genres()) ?? []
        favorites = (try? await repository.favoriteTracks()) ?? []
        recentlyAdded = (try? await repository.recentlyAddedTracks(limit: 20)) ?? []
        recentlyPlayed = (try? await repository.recentlyPlayedTracks(limit: 20)) ?? []
    }

    // MARK: - Debounced search

    private func scheduleSearch() {
        searchTask?.cancel()
        let query = searchQuery
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            searchResults = []
            isSearching = false
            return
        }
        searchTask = Task { [weak self] in
            guard let self else { return }
            self.isSearching = true
            try? await Task.sleep(nanoseconds: Self.searchDebounceNanos)
            guard !Task.isCancelled else { return }
            let results = (try? await self.repository.searchTracks(query: query)) ?? []
            guard !Task.isCancelled else { return }
            self.searchResults = results
            self.isSearching = false
        }
    }

    /// Immediate search, bypassing the debounce window (used by tests/UI).
    public func performSearchNow() async {
        let query = searchQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            searchResults = []
            return
        }
        searchResults = (try? await repository.searchTracks(query: query)) ?? []
    }

    // MARK: - Playback & edits

    /// Plays `track` with the whole `list` as the queue.
    public func play(_ track: Track, in list: [Track]) async {
        let index = list.firstIndex { $0.id == track.id } ?? 0
        await player.setQueue(list, startIndex: index)
    }

    /// Plays the resolved results of the current search.
    public func playSearchResult(_ track: Track) async {
        await play(track, in: searchResults)
    }

    /// Toggles the favorite flag and refreshes the favorite section.
    public func toggleFavorite(_ track: Track) async {
        let newValue = !track.isFavorite
        try? await repository.setFavorite(trackID: track.id, isFavorite: newValue)
        await loadLibrary()
    }

    /// Tracks belonging to an artist, for the artist detail list.
    public func tracks(byArtist name: String) async -> [Track] {
        (try? await repository.tracks(byArtist: name)) ?? []
    }

    /// Tracks of an album, for the album detail list.
    public func tracks(inAlbum title: String, byArtist artist: String) async -> [Track] {
        (try? await repository.tracks(inAlbum: title, byArtist: artist)) ?? []
    }

    /// Tracks of one genre.
    public func tracks(inGenre name: String) async -> [Track] {
        (try? await repository.tracks(inGenre: name)) ?? []
    }
}
