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
    static func install() async throws {
        let (temporary, response) = try await URLSession.shared.download(from: remote)
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ModelError.invalidDownload
        }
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
