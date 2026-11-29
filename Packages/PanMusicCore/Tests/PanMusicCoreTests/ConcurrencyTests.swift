import XCTest
@testable import PanMusicCore

/// Compile-time and runtime guarantees that models and protocols cross
/// concurrency domains safely (Swift 6 strict concurrency).
final class ConcurrencyTests: XCTestCase {
    func testModelsAreSendableAcrossTaskBoundaries() async {
        let track = Track(title: "T", fileName: "T.mp3")
        let preset = try? EQPreset(name: "P", gains: [Float](repeating: 0, count: 10))
        let account = CloudAccount(providerType: .smb, displayName: "NAS")
        let item = CloudItem(id: "1", accountID: account.id, name: "n", path: "/n", isDirectory: false)
        let download = DownloadTask(cloudAccountID: account.id, remotePath: "/n", fileName: "n.mp3")
        let snapshot = PlaybackSnapshot()

        let values = await withTaskGroup(of: String.self) { group in
            group.addTask { track.title }
            group.addTask { preset?.name ?? "" }
            group.addTask { account.displayName }
            group.addTask { item.path }
            group.addTask { download.fileName }
            group.addTask { "\(snapshot.rate)" }
            var collected: [String] = []
            for await value in group { collected.append(value) }
            return collected
        }
        XCTAssertEqual(values.count, 6)
    }

    func testProviderProtocolIsSendableAcrossDetachedTasks() async throws {
        let payload = Data(repeating: 9, count: 1024)
        let provider: any CloudProviderProtocol = InMemoryCloudProvider(
            account: CloudAccount(providerType: .dropbox, displayName: "Dropbox"),
            content: ["/d.mp3": payload])

        let bytes = try await Task.detached {
            try await provider.fetchBytes(at: "/d.mp3", byteRange: 0..<512)
        }.value
        XCTAssertEqual(bytes.count, 512)
    }

    func testEngineProtocolIsSendableAcrossDetachedTasks() async throws {
        let engine: any AudioEngineProtocol = RecordingAudioEngine()
        let detached = Task.detached {
            try await engine.load(url: URL(fileURLWithPath: "/tmp/detached.mp3"))
            return await engine.currentSnapshot()
        }
        let snapshot = try await detached.value
        XCTAssertEqual(snapshot.status, .stopped)
    }
}
