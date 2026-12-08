import Foundation
import CryptoKit
import SwiftLlama

enum AstraLocalModel {
    static let modelName = "Qwen 2.5 1.5B"
    static let filename = "qwen2.5-1.5b-instruct-q4_k_m.gguf"
    private static let expectedSHA256 = "6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e"
    private static let remote = URL(string: "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/" + filename)!

    static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AstraAI", isDirectory: true).appendingPathComponent(filename)
    }
    static var installed: Bool { FileManager.default.fileExists(atPath: file.path) }
    enum ModelError: LocalizedError {
        case invalidDownload, checksum, emptyResponse
        var errorDescription: String? {
            switch self {
            case .invalidDownload: return "Model download failed."
            case .checksum: return "Model checksum mismatch. The downloaded file was discarded."
            case .emptyResponse: return "The model returned no answer."
            }
        }
    }
    enum InstallPhase: Sendable {
        case downloading(Double?)
        case verifying
    }
    static func install(onProgress: @escaping @Sendable (InstallPhase) -> Void = { _ in }) async throws {
        let observer = ModelDownloadObserver { fraction in onProgress(.downloading(fraction)) }
        let (temporary, response) = try await observer.download(remote)
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ModelError.invalidDownload
        }
        try Task.checkCancellation()
        onProgress(.verifying)
        let staging = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".part")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: temporary, to: staging)
        defer { try? FileManager.default.removeItem(at: staging) }
        let hash = try await Task.detached(priority: .utility) {
            let stream = try FileHandle(forReadingFrom: staging)
            defer { try? stream.close() }
            var sha = SHA256()
            while let chunk = try stream.read(upToCount: 1024 * 1024), !chunk.isEmpty { sha.update(data: chunk) }
            return sha.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
        try Task.checkCancellation()
        guard hash == expectedSHA256 else { throw ModelError.checksum }
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        try FileManager.default.moveItem(at: staging, to: file)
        var directory = file.deletingLastPathComponent()
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
    }
    static func remove() throws {
        if installed { try FileManager.default.removeItem(at: file) }
    }
    static func service() -> LlamaService {
        LlamaService(modelUrl: file, config: .init(batchSize: 128, maxTokenCount: 2048, useGPU: true))
    }
}


// A dedicated download session reports actual transferred bytes and moves the
// temporary file before the delegate returns. Cancellation also cancels networking.
private final class ModelDownloadObserver: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    typealias Download = (URL, URLResponse)
    private let lock = NSLock()
    private let onProgress: @Sendable (Double?) -> Void
    private var task: URLSessionDownloadTask?
    private var continuation: CheckedContinuation<Download, Error>?
    private var cancelled = false
    // These are written/read on the session's serial delegate queue.
    private var downloaded: Download?
    private var fileError: Error?

    init(onProgress: @escaping @Sendable (Double?) -> Void) {
        self.onProgress = onProgress
    }
    func download(_ url: URL) async throws -> Download {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Download, Error>) in
                let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
                let task = session.downloadTask(with: url)
                lock.lock()
                self.continuation = continuation
                self.task = task
                let shouldCancel = cancelled
                lock.unlock()
                task.resume()
                if shouldCancel { task.cancel() }
            }
        } onCancel: { self.cancel() }
    }
    private func cancel() {
        lock.lock()
        cancelled = true
        let task = self.task
        lock.unlock()
        task?.cancel()
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        let fraction = totalBytesExpectedToWrite > 0
            ? min(1, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
            : nil
        onProgress(fraction)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        do {
            guard let response = downloadTask.response else { throw AstraLocalModel.ModelError.invalidDownload }
            let target = FileManager.default.temporaryDirectory
                .appendingPathComponent("astra-model-" + UUID().uuidString + ".download")
            try FileManager.default.moveItem(at: location, to: target)
            downloaded = (target, response)
            onProgress(1)
        } catch { fileError = error }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        self.task = nil
        let wasCancelled = cancelled
        lock.unlock()
        session.finishTasksAndInvalidate()
        if wasCancelled || (error as NSError?)?.code == NSURLErrorCancelled {
            if let downloaded { try? FileManager.default.removeItem(at: downloaded.0) }
            continuation?.resume(throwing: CancellationError())
        } else if let error = error ?? fileError {
            if let downloaded { try? FileManager.default.removeItem(at: downloaded.0) }
            continuation?.resume(throwing: error)
        } else if let downloaded {
            continuation?.resume(returning: downloaded)
        } else {
            continuation?.resume(throwing: AstraLocalModel.ModelError.invalidDownload)
        }
    }
}
