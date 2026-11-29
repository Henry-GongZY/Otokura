import SwiftUI
import PanMusicCore
import PanMusicAudio
import PanMusicLibrary
import PanMusicCloud

/// Placeholder; fully implemented in an upcoming Phase 4 task.
public struct NowPlayingView: View {
    let appModel: AppModel

    public init(appModel: AppModel) {
        self.appModel = appModel
    }

    public var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "NowPlaying",
                systemImage: "music.note",
                description: Text("Under construction"))
        }
    }
}
