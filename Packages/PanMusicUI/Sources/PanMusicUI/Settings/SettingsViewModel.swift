import Foundation
import Observation
import PanMusicCore
import PanMusicAudio
import PanMusicLibrary
import PanMusicCloud

/// Configurable disk cache limit options.
public enum CacheLimitOption: String, CaseIterable, Codable, Sendable, Hashable {
    case oneGB = "1 GB"
    case twoGB = "2 GB"
    case fiveGB = "5 GB"
    case unlimited = "无限制"

    /// Limit in bytes, or `nil` when unlimited.
    public var byteLimit: Int64? {
        switch self {
        case .oneGB: 1_024 * 1_024 * 1_024
        case .twoGB: 2 * 1_024 * 1_024 * 1_024
        case .fiveGB: 5 * 1_024 * 1_024 * 1_024
        case .unlimited: nil
        }
    }
}

/// View model for the Settings tab: storage stats, cache cleanup,
/// network restrictions, and default equalizer preset.
@MainActor
@Observable
public final class SettingsViewModel {
    private enum DefaultsKey {
        static let cacheLimit = "panmusic.settings.cacheLimit"
        static let wifiOnlyStreaming = "panmusic.settings.wifiOnlyStreaming"
        static let wifiOnlyDownloads = "panmusic.settings.wifiOnlyDownloads"
        static let defaultEQPreset = "panmusic.settings.defaultEQPreset"
    }

    private let appModel: AppModel
    private let defaults: UserDefaults

    public private(set) var artworkCacheBytes: Int64 = 0
    public private(set) var streamingCacheBytes: Int64 = 0
    public private(set) var offlineDownloadsBytes: Int64 = 0
    public private(set) var isClearing = false

    public var cacheLimit: CacheLimitOption {
        didSet {
            defaults.set(cacheLimit.rawValue, forKey: DefaultsKey.cacheLimit)
        }
    }

    public var wifiOnlyStreaming: Bool {
        didSet {
            defaults.set(wifiOnlyStreaming, forKey: DefaultsKey.wifiOnlyStreaming)
        }
    }

    public var wifiOnlyDownloads: Bool {
        didSet {
            defaults.set(wifiOnlyDownloads, forKey: DefaultsKey.wifiOnlyDownloads)
        }
    }

    public var defaultEQPreset: BuiltInPreset {
        didSet {
            defaults.set(defaultEQPreset.rawValue, forKey: DefaultsKey.defaultEQPreset)
        }
    }

    public init(appModel: AppModel, userDefaults: UserDefaults = .standard) {
        self.appModel = appModel
        self.defaults = userDefaults

        let savedLimit = userDefaults.string(forKey: DefaultsKey.cacheLimit)
            .flatMap(CacheLimitOption.init(rawValue:)) ?? .twoGB
        self.cacheLimit = savedLimit

        self.wifiOnlyStreaming = userDefaults.bool(forKey: DefaultsKey.wifiOnlyStreaming)
        if userDefaults.object(forKey: DefaultsKey.wifiOnlyDownloads) == nil {
            self.wifiOnlyDownloads = true
        } else {
            self.wifiOnlyDownloads = userDefaults.bool(forKey: DefaultsKey.wifiOnlyDownloads)
        }

        let savedPreset = userDefaults.string(forKey: DefaultsKey.defaultEQPreset)
            .flatMap(BuiltInPreset.init(rawValue:)) ?? .flat
        self.defaultEQPreset = savedPreset
    }

    /// Combined size of clearable caches (artwork + streaming chunks).
    public var totalCacheBytes: Int64 {
        artworkCacheBytes + streamingCacheBytes
    }

    /// Refreshes disk usage across artwork cache, chunk cache, and offline downloads.
    public func refreshStorageStats() async {
        artworkCacheBytes = await appModel.artworkCache.totalDiskSize()
        streamingCacheBytes = await appModel.chunkCache.totalSize()
        offlineDownloadsBytes = await appModel.downloadManager.totalStorageBytes()
    }

    /// Clears artwork and streaming caches without deleting offline downloaded tracks.
    public func clearAllCaches() async {
        isClearing = true
        defer { isClearing = false }
        await appModel.artworkCache.clearAll()
        await appModel.chunkCache.clearAll()
        await refreshStorageStats()
    }

    /// Applies the selected default EQ preset to the active playback coordinator.
    public func applyDefaultEQPreset(_ kind: BuiltInPreset) async {
        defaultEQPreset = kind
        await appModel.player.applyEQPreset(EQPreset.builtIn(kind))
    }

    /// Human-readable byte count string.
    public static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
