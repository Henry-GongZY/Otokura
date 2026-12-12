import AppIntents
import Foundation
import OtokuraCore

/// Toggles playback or starts playing the library when idle (used by Siri & WidgetKit).
public struct OtokuraPlayPauseIntent: AudioPlaybackIntent {
    public static let title: LocalizedStringResource = "播放 / 暂停"
    public static let description = IntentDescription("切换 Otokura 当前歌曲的播放或暂停状态。")

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await PlaybackIntentDispatcher.shared.dispatch(.togglePlayPause)
        return .result(dialog: IntentDialog(stringLiteral: outcome.dialogMessage))
    }
}

/// Resumes playback explicitly (Siri "Play music on Otokura").
public struct OtokuraPlayIntent: AudioPlaybackIntent {
    public static let title: LocalizedStringResource = "播放音乐"
    public static let description = IntentDescription("继续或开始在 Otokura 播放音乐。")

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await PlaybackIntentDispatcher.shared.dispatch(.play)
        return .result(dialog: IntentDialog(stringLiteral: outcome.dialogMessage))
    }
}

/// Pauses current playback explicitly.
public struct OtokuraPauseIntent: AudioPlaybackIntent {
    public static let title: LocalizedStringResource = "暂停播放"
    public static let description = IntentDescription("暂停 Otokura 当前正在播放的音频。")

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await PlaybackIntentDispatcher.shared.dispatch(.pause)
        return .result(dialog: IntentDialog(stringLiteral: outcome.dialogMessage))
    }
}

/// Skips to the next track in the playback queue.
public struct OtokuraNextTrackIntent: AudioPlaybackIntent {
    public static let title: LocalizedStringResource = "下一首"
    public static let description = IntentDescription("在 Otokura 切换到下一首歌曲。")

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await PlaybackIntentDispatcher.shared.dispatch(.nextTrack)
        return .result(dialog: IntentDialog(stringLiteral: outcome.dialogMessage))
    }
}

/// Returns to the previous track (or restarts if more than 3 seconds elapsed).
public struct OtokuraPreviousTrackIntent: AudioPlaybackIntent {
    public static let title: LocalizedStringResource = "上一首"
    public static let description = IntentDescription("在 Otokura 返回上一首歌曲。")

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await PlaybackIntentDispatcher.shared.dispatch(.previousTrack)
        return .result(dialog: IntentDialog(stringLiteral: outcome.dialogMessage))
    }
}

/// Plays all favorited tracks from the library.
public struct OtokuraPlayFavoritesIntent: AudioPlaybackIntent {
    public static let title: LocalizedStringResource = "播放我喜欢的音乐"
    public static let description = IntentDescription("在 Otokura 播放收藏列表中的全部歌曲。")
    public static let openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await PlaybackIntentDispatcher.shared.dispatch(.playFavorites)
        return .result(dialog: IntentDialog(stringLiteral: outcome.dialogMessage))
    }
}

/// Shuffles the entire music library.
public struct OtokuraShuffleLibraryIntent: AudioPlaybackIntent {
    public static let title: LocalizedStringResource = "随机播放曲库"
    public static let description = IntentDescription("在 Otokura 随机播放全部本地与云端歌曲。")

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await PlaybackIntentDispatcher.shared.dispatch(.shuffleLibrary)
        return .result(dialog: IntentDialog(stringLiteral: outcome.dialogMessage))
    }
}

/// Configures a sleep timer in minutes (`0` cancels the timer).
public struct OtokuraSleepTimerIntent: AppIntent {
    public static let title: LocalizedStringResource = "设置睡眠定时"
    public static let description = IntentDescription("设置 Otokura 在指定分钟后自动暂停播放。")

    @Parameter(title: "分钟", default: 30, inclusiveRange: (0, 240))
    public var minutes: Int

    public init() {
        self.minutes = 30
    }

    public init(minutes: Int) {
        self.minutes = minutes
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await PlaybackIntentDispatcher.shared.dispatch(.setSleepTimer(minutes: minutes))
        return .result(dialog: IntentDialog(stringLiteral: outcome.dialogMessage))
    }
}

/// Registers Otokura voice phrases with Siri and the iOS Shortcuts app.
public struct OtokuraAppShortcuts: AppShortcutsProvider {
    public static var shortcutTileColor: ShortcutTileColor { .orange }

    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OtokuraPlayIntent(),
            phrases: [
                "Play music on \(.applicationName)",
                "Resume \(.applicationName)",
                "用 \(.applicationName) 播放音乐",
            ],
            shortTitle: "播放音乐",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: OtokuraPauseIntent(),
            phrases: [
                "Pause \(.applicationName)",
                "暂停 \(.applicationName)",
            ],
            shortTitle: "暂停播放",
            systemImageName: "pause.fill"
        )
        AppShortcut(
            intent: OtokuraNextTrackIntent(),
            phrases: [
                "Next track on \(.applicationName)",
                "Skip song on \(.applicationName)",
                "用 \(.applicationName) 播放下一首",
            ],
            shortTitle: "下一首",
            systemImageName: "forward.fill"
        )
        AppShortcut(
            intent: OtokuraPreviousTrackIntent(),
            phrases: [
                "Previous track on \(.applicationName)",
                "用 \(.applicationName) 播放上一首",
            ],
            shortTitle: "上一首",
            systemImageName: "backward.fill"
        )
        AppShortcut(
            intent: OtokuraPlayFavoritesIntent(),
            phrases: [
                "Play favorites on \(.applicationName)",
                "在 \(.applicationName) 播放我喜欢的音乐",
            ],
            shortTitle: "播放收藏",
            systemImageName: "heart.fill"
        )
        AppShortcut(
            intent: OtokuraShuffleLibraryIntent(),
            phrases: [
                "Shuffle music on \(.applicationName)",
                "在 \(.applicationName) 随机播放",
            ],
            shortTitle: "随机播放",
            systemImageName: "shuffle"
        )
    }
}
