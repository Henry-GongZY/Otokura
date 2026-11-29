import XCTest
import PanMusicCore
@testable import PanMusicLibrary

final class OtherStorageTests: XCTestCase {
    private func makeDatabase() throws -> LibraryDatabase {
        try LibraryDatabase(inMemory: true)
    }

    private func makeAccount(displayName: String, provider: CloudProviderType = .webDAV) -> CloudAccount {
        CloudAccount(
            providerType: provider,
            displayName: displayName,
            serverURL: URL(string: "https://dav.example.com/\(displayName)"),
            username: "user",
            clientID: nil)
    }

    func testCloudAccountCRUDAndTrackUnlinking() async throws {
        let database = try makeDatabase()
        let account = makeAccount(displayName: "NAS")
        try await database.upsertCloudAccount(account)

        let track = Track(
            title: "Remote",
            fileName: "remote.flac",
            cloudAccountID: account.id,
            cloudPath: "/remote.flac")
        try await database.upsertTrack(track)

        let accounts = try await database.fetchCloudAccounts()
        XCTAssertEqual(accounts.count, 1)
        XCTAssertEqual(accounts.first?.displayName, "NAS")
        XCTAssertEqual(accounts.first?.serverURL?.host, "dav.example.com")

        let deleted = try await database.deleteCloudAccount(id: account.id)
        XCTAssertTrue(deleted)

        let remaining = try await database.fetchCloudAccounts()
        XCTAssertTrue(remaining.isEmpty)
        let fetchedOpt = try await database.fetchTrack(id: track.id)
        let fetched = try XCTUnwrap(fetchedOpt)
        XCTAssertNil(fetched.cloudAccountID)
    }

    func testDownloadTaskCRUD() async throws {
        let database = try makeDatabase()
        let task = DownloadTask(
            cloudAccountID: UUID(),
            remotePath: "/music/song.flac",
            fileName: "song.flac",
            totalBytes: 4096)
        try await database.upsertDownloadTask(task)

        let fetchedOpt = try await database.fetchDownloadTask(id: task.id)
        var fetched = try XCTUnwrap(fetchedOpt)
        XCTAssertEqual(fetched.state, .pending)
        XCTAssertEqual(fetched.progress, 0, accuracy: 1e-9)

        fetched.state = .running
        fetched.downloadedBytes = 2048
        try await database.upsertDownloadTask(fetched)

        let all = try await database.fetchDownloadTasks()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.state, .running)
        XCTAssertEqual(all.first?.progress ?? 0, 0.5, accuracy: 1e-9)

        fetched.state = .completed
        fetched.destinationFilePath = "/downloads/song.flac"
        try await database.upsertDownloadTask(fetched)

        let removed = try await database.deleteDownloadTask(id: task.id)
        XCTAssertTrue(removed)
        let empty = try await database.fetchDownloadTasks()
        XCTAssertTrue(empty.isEmpty)
    }

    func testEQPresetCRUDProtectsBuiltIns() async throws {
        let database = try makeDatabase()
        let custom = try EQPreset(name: "Night Mode", gains: [Float](repeating: -3, count: 10))
        try await database.upsertEQPreset(custom)
        try await database.upsertEQPreset(EQPreset.builtIn(.bassBoost))

        let presets = try await database.fetchEQPresets()
        XCTAssertEqual(presets.count, 2)
        XCTAssertEqual(presets.first?.name, "bassBoost", "Built-ins sort first")
        XCTAssertTrue(presets.first?.isBuiltIn ?? false)

        let builtInDeleted = try await database.deleteEQPreset(id: presets.first?.id ?? UUID())
        XCTAssertFalse(builtInDeleted, "Built-in presets must not be deletable")

        let userDeleted = try await database.deleteEQPreset(id: custom.id)
        XCTAssertTrue(userDeleted)
    }

    func testEQPresetGainsSurviveRoundTrip() async throws {
        let database = try makeDatabase()
        let gains: [Float] = [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]
        let preset = try EQPreset(name: "Bass", gains: gains)
        try await database.upsertEQPreset(preset)

        let fetchedOpt = try await database.fetchEQPresets().first
        let fetched = try XCTUnwrap(fetchedOpt)
        XCTAssertEqual(fetched.gains, gains)
    }

    func testPlayHistoryOrderingAndLimit() async throws {
        let database = try makeDatabase()
        let trackA = Track(title: "A", fileName: "a.mp3", addedAt: Date(timeIntervalSince1970: 1000))
        let trackB = Track(title: "B", fileName: "b.mp3", addedAt: Date(timeIntervalSince1970: 1000))
        try await database.upsertTracks([trackA, trackB])

        try await database.recordPlay(trackID: trackA.id, playedAt: Date(timeIntervalSince1970: 5_000))
        try await database.recordPlay(trackID: trackB.id, playedAt: Date(timeIntervalSince1970: 6_000))
        try await database.recordPlay(trackID: trackA.id, playedAt: Date(timeIntervalSince1970: 7_000))

        let top = try await database.fetchPlayHistory(limit: 2)
        XCTAssertEqual(top.count, 2)
        XCTAssertEqual(top.first?.playedAt.timeIntervalSince1970 ?? 0, 7_000, accuracy: 1)
        XCTAssertEqual(top.first?.trackID, trackA.id)
    }

    func testConcurrentUpsertsRemainConsistent() async throws {
        let database = try makeDatabase()
        let tracks = (0..<20).map {
            Track(title: "Track \($0)", fileName: "table\($0).mp3", addedAt: Date(timeIntervalSince1970: 1_700_000_000))
        }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for track in tracks {
                group.addTask { try await database.upsertTrack(track) }
            }
            try await group.waitForAll()
        }

        let count = try await database.trackCount()
        XCTAssertEqual(count, 20)
    }
}
