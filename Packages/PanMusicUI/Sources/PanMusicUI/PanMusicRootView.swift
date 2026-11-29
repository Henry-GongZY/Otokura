import SwiftUI
import PanMusicCore
import PanMusicAudio
import PanMusicLibrary
import PanMusicCloud

/// Root entry view for PanMusic UI.
public struct PanMusicRootView: View {
    public init() {}

    public var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "PanMusic",
                systemImage: "music.note.house.fill",
                description: Text("Phase 0 scaffolding ready. Begin with T1.1 in WORK_PLAN.md.")
            )
            .navigationTitle("PanMusic")
        }
    }
}

#Preview {
    PanMusicRootView()
}
