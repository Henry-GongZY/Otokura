import Foundation
import Observation
import PanMusicCloud
import PanMusicCore

/// View model managing the embedded Wi-Fi wireless upload server lifecycle and live uploads list.
@MainActor
@Observable
public final class WiFiTransferViewModel {
    private let server: WiFiUploadServer
    nonisolated(unsafe) private var uploadConsumer: Task<Void, Never>?

    public private(set) var isRunning = false
    public private(set) var serverURL: URL?
    public private(set) var uploadedFiles: [WiFiUploadRecord] = []
    public private(set) var statusMessage: String?
    public private(set) var errorMessage: String?

    /// Creates a view model backed by an explicit `WiFiUploadServer` (for testing or custom directories).
    public init(server: WiFiUploadServer) {
        self.server = server
    }

    deinit {
        uploadConsumer?.cancel()
    }

    /// Creates a view model wired to `appModel.repository` and `Documents/WiFiUploads`.
    public convenience init(appModel: AppModel) {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let uploadDirectory = documents.appendingPathComponent("WiFiUploads", isDirectory: true)
        let server = WiFiUploadServer(
            uploadDirectory: uploadDirectory,
            repository: appModel.repository
        )
        self.init(server: server)
    }

    /// Starts the embedded HTTP server and begins observing incoming uploads.
    public func startServer() async {
        guard !isRunning else { return }
        errorMessage = nil
        do {
            let url = try await server.start()
            serverURL = url
            isRunning = true
            statusMessage = "服务已启动，请在局域网浏览器打开下方地址"
            uploadedFiles = await server.uploadedRecords()
            startConsumingUploads()
        } catch {
            isRunning = false
            serverURL = nil
            errorMessage = "启动 Wi-Fi 传歌失败：\(error)"
        }
    }

    /// Stops the embedded HTTP server and cancels live stream observation.
    public func stopServer() async {
        uploadConsumer?.cancel()
        uploadConsumer = nil
        await server.stop()
        isRunning = false
        serverURL = nil
        statusMessage = "Wi-Fi 传歌服务已停止"
    }

    /// Toggles the HTTP server between running and stopped states.
    public func toggleServer() async {
        if isRunning {
            await stopServer()
        } else {
            await startServer()
        }
    }

    private func startConsumingUploads() {
        uploadConsumer?.cancel()
        let server = self.server
        uploadConsumer = Task { [weak self] in
            let stream = await server.uploadsStream()
            for await record in stream {
                guard let self else { break }
                await self.appendUpload(record)
            }
        }
    }

    private func appendUpload(_ record: WiFiUploadRecord) {
        guard !uploadedFiles.contains(where: { $0.id == record.id }) else { return }
        uploadedFiles.insert(record, at: 0)
        statusMessage = "已接收并入库：\(record.fileName)"
    }
}
