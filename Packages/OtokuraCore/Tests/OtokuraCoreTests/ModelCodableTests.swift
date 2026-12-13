import XCTest
@testable import OtokuraCore

final class ModelCodableTests: XCTestCase {
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    func testTrackRoundTrip() throws {
        let quality = AudioQualityInfo(
            format: .flac, sampleRateHz: 44100, bitDepth: 16, bitrateKbps: 980, channelCount: 2)
        let track = Track(
            title: "Test Song",
            artist: "Artist",
            albumArtist: "Album Artist",
            album: "Album",
            genre: "Rock",
            trackNumber: 3,
            discNumber: 1,
            year: 2024,
            durationSeconds: 213.5,
            quality: quality,
            fileName: "01 Test Song.flac",
            filePath: "/local/01 Test Song.flac",
            fileSizeBytes: 25_000_000,
            artworkHash: "deadbeef",
            lrcFilePath: "/local/01 Test Song.lrc",
            isFavorite: true,
            playCount: 7,
            resumePositionSeconds: 12.5
        )

        let data = try encoder.encode(track)
        let decoded = try decoder.decode(Track.self, from: data)
        XCTAssertEqual(decoded, track)
    }

    func testTrackCodableKeepsNilOptionals() throws {
        let track = Track(title: "Minimal", fileName: "minimal.mp3")
        let data = try encoder.encode(track)
        let decoded = try decoder.decode(Track.self, from: data)
        XCTAssertNil(decoded.artist)
        XCTAssertNil(decoded.album)
        XCTAssertNil(decoded.durationSeconds)
        XCTAssertNil(decoded.cloudAccountID)
        XCTAssertNil(decoded.lastPlayedAt)
        XCTAssertEqual(decoded, track)
    }

    func testAudioFormatExtensionMatchingAndLossless() {
        XCTAssertEqual(AudioFormat(fileExtension: "FLAC"), .flac)
        XCTAssertEqual(AudioFormat(fileExtension: "M4a"), .m4a)
        XCTAssertEqual(AudioFormat(fileExtension: "xyz"), .unknown)
        XCTAssertTrue(AudioFormat.flac.isLossless)
        XCTAssertTrue(AudioFormat.ape.isLossless)
        XCTAssertFalse(AudioFormat.mp3.isLossless)
        XCTAssertEqual(AudioFormat.allCases.count, 12)
    }

    func testAudioQualityInfoRoundTrip() throws {
        let info = AudioQualityInfo(format: .mp3, sampleRateHz: 48000, bitrateKbps: 320, channelCount: 2)
        let data = try encoder.encode(info)
        let decoded = try decoder.decode(AudioQualityInfo.self, from: data)
        XCTAssertEqual(decoded, info)
        XCTAssertNil(decoded.bitDepth)
        XCTAssertFalse(decoded.isLossless)
    }

    func testAggregateModelsRoundTrip() throws {
        let album = Album(
            id: "artist|album", title: "Album", artist: "Artist", year: 2020,
            genre: "Jazz", artworkHash: "hash", trackCount: 10, totalDurationSeconds: 600)
        let artist = Artist(id: "artist", name: "Artist", albumCount: 2, trackCount: 21)
        let playlist = Playlist(name: "Chill", isSmart: true, smartRuleJSON: "{}")

        let decodedAlbum = try decoder.decode(Album.self, from: encoder.encode(album))
        let decodedArtist = try decoder.decode(Artist.self, from: encoder.encode(artist))
        let decodedPlaylist = try decoder.decode(Playlist.self, from: encoder.encode(playlist))

        XCTAssertEqual(decodedAlbum, album)
        XCTAssertEqual(decodedArtist, artist)
        XCTAssertTrue(decodedPlaylist.isSmart)
        XCTAssertEqual(decodedPlaylist.smartRuleJSON, "{}")
    }

    func testCloudAccountAndItemRoundTrip() throws {
        let account = CloudAccount(
            providerType: .webDAV,
            displayName: "NAS",
            serverURL: URL(string: "https://nas.local/dav"),
            username: "henry",
            clientID: "client-123")
        let item = CloudItem(
            id: "/Music/a.mp3",
            accountID: account.id,
            name: "a.mp3",
            path: "/Music/a.mp3",
            isDirectory: false,
            fileSizeBytes: 1024,
            modifiedAt: Date(timeIntervalSince1970: 1_700_000_000),
            fileExtension: "mp3")

        let decodedAccount = try decoder.decode(CloudAccount.self, from: encoder.encode(account))
        let decodedItem = try decoder.decode(CloudItem.self, from: encoder.encode(item))

        XCTAssertEqual(decodedAccount, account)
        XCTAssertEqual(decodedAccount.providerType, .webDAV)
        XCTAssertEqual(decodedItem, item)
        XCTAssertFalse(decodedItem.isDirectory)
    }

    func testCloudProviderTypeCaseCoverage() {
        XCTAssertEqual(CloudProviderType.allCases.count, 8)
        XCTAssertEqual(CloudProviderType(rawValue: "smb"), .smb)
        XCTAssertEqual(CloudProviderType(rawValue: "baiduNetdisk"), .baiduNetdisk)
        XCTAssertEqual(CloudProviderType(rawValue: "aliyunDrive"), .aliyunDrive)
        XCTAssertNil(CloudProviderType(rawValue: "ftp"))
    }

    func testDownloadTaskProgressAndRoundTrip() throws {
        let task = DownloadTask(
            cloudAccountID: UUID(),
            remotePath: "/x.mp3",
            fileName: "x.mp3",
            state: .running,
            downloadedBytes: 500,
            totalBytes: 1000)
        XCTAssertEqual(task.progress, 0.5, accuracy: 1e-9)

        let unknownSize = DownloadTask(cloudAccountID: UUID(), remotePath: "/y", fileName: "y")
        XCTAssertEqual(unknownSize.progress, 0)
        XCTAssertEqual(unknownSize.state, .pending)

        let over = DownloadTask(
            cloudAccountID: UUID(), remotePath: "/z", fileName: "z",
            downloadedBytes: 2000, totalBytes: 1000)
        XCTAssertEqual(over.progress, 1.0, accuracy: 1e-9)

        let decoded = try decoder.decode(DownloadTask.self, from: encoder.encode(task))
        XCTAssertEqual(decoded, task)
        XCTAssertEqual(DownloadState.allCases.count, 6)
        XCTAssertEqual(DownloadState(rawValue: "completed"), .completed)
    }

    func testPlaybackModelsRoundTrip() throws {
        let snapshot = PlaybackSnapshot(
            status: .failed(reason: "boom"), currentTimeSeconds: 1.5,
            durationSeconds: 10, rate: 1.5, volume: 0.8)
        let decodedSnapshot = try decoder.decode(PlaybackSnapshot.self, from: encoder.encode(snapshot))
        XCTAssertEqual(decodedSnapshot, snapshot)

        let queueItem = PlayQueueItem(track: Track(title: "T", fileName: "T.mp3"))
        let decodedQueue = try decoder.decode(PlayQueueItem.self, from: encoder.encode(queueItem))
        XCTAssertEqual(decodedQueue.track.title, "T")
        XCTAssertEqual(decodedQueue.id, queueItem.id)

        let entry = PlayHistoryEntry(trackID: UUID(), playedAt: Date())
        let decodedEntry = try decoder.decode(PlayHistoryEntry.self, from: encoder.encode(entry))
        XCTAssertEqual(decodedEntry, entry)
    }

    func testIdentifiableAndHashableIdentity() {
        let id = UUID()
        let addedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let first = Track(id: id, title: "Same", fileName: "a.mp3", addedAt: addedAt)
        let second = Track(id: id, title: "Same", fileName: "a.mp3", addedAt: addedAt)
        XCTAssertEqual(first, second)
        XCTAssertEqual(Set([first, second]).count, 1)
        XCTAssertEqual(first.id, id)

        let different = Track(id: id, title: "Other", fileName: "b.mp3", addedAt: addedAt)
        XCTAssertNotEqual(first, different)
    }

    func testCloudFileInfoRoundTrip() throws {
        let info = CloudFileInfo(path: "/a.flac", sizeBytes: 4096, supportsByteRanges: true)
        let decoded = try decoder.decode(CloudFileInfo.self, from: encoder.encode(info))
        XCTAssertEqual(decoded, info)
        XCTAssertTrue(decoded.supportsByteRanges)
    }
}
