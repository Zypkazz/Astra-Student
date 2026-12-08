import Foundation
import Combine

struct AstraChatMessage: Codable, Identifiable, Equatable {
    var id = UUID()
    let question: Bool
    let text: String
}
struct AstraChat: Codable, Identifiable {
    var id = UUID()
    var updated = Date()
    var messages: [AstraChatMessage] = []
    var title: String { String((messages.first(where: { $0.question })?.text ?? "Chat").prefix(65)) }
}
@MainActor
final class AstraChatHistory: ObservableObject {
    static let shared = AstraChatHistory()
    @Published private(set) var chats: [AstraChat] = []
    @Published private(set) var activeID: UUID?
    @Published private(set) var error: String?
    private struct Archive: Codable { var chats: [AstraChat]; var activeID: UUID? }
    private let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AstraChats/history-v1.json")
    private init() {
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                let archive = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: url))
                chats = archive.chats; activeID = archive.activeID
            } catch { self.error = "Could not read saved chats." }
        }
    }
    var messages: [AstraChatMessage] { chats.first { $0.id == activeID }?.messages ?? [] }
    func newChat() { activeID = nil; save() }
    func open(_ id: UUID) { guard chats.contains(where: { $0.id == id }) else { return }; activeID = id; save() }
    func append(_ message: AstraChatMessage, to target: UUID? = nil) {
        if let id = target ?? activeID, let i = chats.firstIndex(where: { $0.id == id }) {
            chats[i].messages.append(message); chats[i].updated = Date()
        } else if target == nil {
            var chat = AstraChat(); chat.messages = [message]; chats.insert(chat, at: 0); activeID = chat.id
        } else { return }
        save()
    }
    func delete(_ id: UUID) {
        chats.removeAll { $0.id == id }
        if activeID == id { activeID = nil }
        save()
    }
    private func save() {
        do {
            var dir = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try? dir.setResourceValues(values)
            let data = try JSONEncoder().encode(Archive(chats: chats, activeID: activeID))
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            error = nil
        } catch { self.error = "Could not save chats on device." }
    }
}
