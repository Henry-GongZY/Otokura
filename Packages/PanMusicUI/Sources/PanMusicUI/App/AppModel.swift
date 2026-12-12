import Foundation
import PanMusicCore
import PanMusicAudio
import PanMusicLibrary
import PanMusicCloud

/// Central dependency container wiring the whole app together.
///
/// Owns the library database, playback coordinator, streaming proxy, caches,
/// audio session and download manager; UI view models derive from here.
@MainActor
@Observable
public final class AppModel {
    public let repository: GRDBLibraryRepository
    public let player: PlaybackCoordinator
    public let proxy: LocalStreamingProxy
    public let chunkCache: ChunkCacheManager
    public let artworkCache: ArtworkCache
    public let audioSession: AudioSessionCoordinator
    public let nowPlaying: NowPlayingBridge
    public let downloadManager: DownloadManager

    /// Mounted cloud providers keyed by account id (populated by the Cloud tab).
    public private(set) var mountedProviders: [UUID: any CloudProviderProtocol] = [:]

    var widgetStore: WidgetPlaybackStore = .shared
    nonisolated(unsafe) var widgetSyncTask: Task<Void, Never>?
    private var artworkAccentCache: [String: AccentColor] = [:]

    /// Dependency-injected initializer used by previews and tests.
    public init(
        repository: GRDBLibraryRepository,
        player: PlaybackCoordinator,
        proxy: LocalStreamingProxy,
        chunkCache: ChunkCacheManager,
        artworkCache: ArtworkCache,
        audioSession: AudioSessionCoordinator,
        nowPlaying: NowPlayingBridge,
        downloadManager: DownloadManager
    ) {
        self.repository = repository
        self.player = player
        self.proxy = proxy
        self.chunkCache = chunkCache
        self.artworkCache = artworkCache
        self.audioSession = audioSession
        self.nowPlaying = nowPlaying
        self.downloadManager = downloadManager
        wirePlayer()
    }

    deinit {
        widgetSyncTask?.cancel()
    }

    /// Standard app wiring with on-disk storage.
    public static func standard() async throws -> AppModel {
        let repository = GRDBLibraryRepository(database: try LibraryDatabase())
        let chunkCache = ChunkCacheManager(directory: cachesDirectory.appendingPathComponent("chunks"))
        let proxy = LocalStreamingProxy(cache: chunkCache)
        try await proxy.start()
        let artworkCache = ArtworkCache(directory: cachesDirectory.appendingPathComponent("artwork"))
        let engine = NativeAudioEngine()
        let sessionSystem: any AudioSessionSystem
        #if os(iOS)
        sessionSystem = NativeAudioSessionSystem()
        #else
        sessionSystem = NoOpAudioSessionSystem()
        #endif
        let audioSession = AudioSessionCoordinator(system: sessionSystem)
        let nowPlaying = NowPlayingBridge()
        let player = PlaybackCoordinator(
            engine: engine,
            repository: repository,
            nowPlayingBridge: nowPlaying)
        let downloadManager = DownloadManager(
            repository: repository,
            destinationDirectory: cachesDirectory.appendingPathComponent("downloads"))
        return AppModel(
            repository: repository,
            player: player,
            proxy: proxy,
            chunkCache: chunkCache,
            artworkCache: artworkCache,
            audioSession: audioSession,
            nowPlaying: nowPlaying,
            downloadManager: downloadManager)
    }

    static var cachesDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("PanMusic", isDirectory: true)
    }

    /// Registers a mounted provider so its tracks become playable.
    public func mount(provider: any CloudProviderProtocol) {
        mountedProviders[provider.account.id] = provider
    }

    /// Unmounts a provider; its remote tracks stop resolving.
    public func unmount(accountID: UUID) {
        mountedProviders.removeValue(forKey: accountID)
    }

    /// Cached accent color for an artwork hash (extracted on first use).
    public func accentColor(forArtworkHash hash: String) async -> AccentColor? {
        if let cached = artworkAccentCache[hash] {
            return cached
        }
        let data = await artworkCache.originalData(forHash: hash)
        guard let data, let accent = AccentColorExtractor.extract(from: data) else { return nil }
        artworkAccentCache[hash] = accent
        return accent
    }

    private func wirePlayer() {
        player.trackURLResolver = { [weak self] track in
            if let filePath = track.filePath {
                return URL(fileURLWithPath: filePath)
            }
            guard let self else { return nil }
            return await self.resolveRemoteURL(for: track)
        }
        player.attachNowPlaying(nowPlaying) { [weak self] track in
            guard let self, let hash = track.artworkHash else { return nil }
            return await self.artworkCache.image(forHash: hash)
        }
    }

    /// Resolves a remote track through the streaming proxy.
    @MainActor
    private func resolveRemoteURL(for track: Track) async -> URL? {
        guard let accountID = track.cloudAccountID,
              let cloudPath = track.cloudPath,
              let provider = mountedProviders[accountID] else {
            return nil
        }
        return try? await proxy.register(provider: provider, remotePath: cloudPath)
    }

    /// Activates the audio session and remote-command handling.
    public func activateAudioSession() async {
        try? await player.attachAudioSession(audioSession)
    }
}
