import SwiftUI
import PanMusicCore
import PanMusicAudio
import PanMusicLibrary
import PanMusicCloud

/// Placeholder; fully implemented in T4.2.
public struct LibraryHomeView: View {
    let appModel: AppModel

    public init(appModel: AppModel) {
        self.appModel = appModel
    }

    public var body: some View {
        NavigationStack {
            ContentUnavailableView("曲库", systemImage: "music.note", description: Text("Under construction"))
        }
    }
}
