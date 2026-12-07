import SwiftUI
#if canImport(FoundationModels)
import FoundationModels
#endif

struct AstraAssistantView: View {
    let accent: Color
    var noteText = ""
    @AppStorage("astraLanguage") private var language = "uk"
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var result = ""
    @State private var busy = false
    @State private var messages: [Message] = []
    struct Message: Identifiable {
        let id = UUID()
        let question: Bool
        let text: String
    }
    private func l(_ uk: String, _ ru: String, _ en: String) -> String {
        language == "ru" ? ru : language == "en" ? en : uk
    }
    private var available: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(accent)
                Text("Astra AI").font(.title2.bold())
                Spacer()
                Button { messages.removeAll(); result = "" } label: { Image(systemName: "trash") }.disabled(busy)
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
            }.padding(.horizontal)
            Text(available ? l("Локальна модель Apple", "Локальная модель Apple", "Apple on-device model") : l("Офлайн-інструменти · модель недоступна", "Офлайн-инструменты · модель недоступна", "Offline tools · model unavailable"))
                .font(.caption).foregroundStyle(.secondary)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if messages.isEmpty {
                            Text(l("Поставте запитання або підготуйте конспект.", "Задайте вопрос или подготовьте конспект.", "Ask a question or prepare study notes."))
                                .foregroundStyle(.secondary)
                            if !available {
                                Text(l("Генеративний чат потребує сумісного пристрою з Apple Intelligence та iOS 26+. На інших пристроях доступні лише локальні інструменти для тексту.", "Генеративный чат требует совместимого устройства с Apple Intelligence и iOS 26+. На других устройствах доступны только локальные инструменты для текста.", "Generative chat needs a compatible Apple Intelligence device on iOS 26+. Other devices have local text tools only.")).font(.footnote)
                            }
                        }
                        ForEach(messages) { message in
                            HStack {
                                if message.question { Spacer(minLength: 40) }
                                Text(message.text).textSelection(.enabled).padding(12)
                                    .background(message.question ? accent.opacity(0.18) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                                if !message.question { Spacer(minLength: 30) }
                            }
                        }
                        if busy { ProgressView().tint(accent) }
                        Color.clear.frame(height: 1).id("bottom")
                    }.padding(16)
                }
                .onChange(of: messages.count) { _, _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
            }
            if !noteText.isEmpty {
                Button { input = noteText } label: { Label(l("Вставити нотатку", "Вставить заметку", "Insert note"), systemImage: "note.text") }.font(.caption)
            }
            if !available {
                HStack {
                    Button(l("Слова", "Слова", "Word count")) { offline("count") }
                    Button(l("Витяг", "Выжимка", "Extract")) { offline("extract") }
                }.buttonStyle(.bordered).disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HStack(alignment: .bottom) {
                TextField(l("Запитання або текст", "Вопрос или текст", "Question or text"), text: $input, axis: .vertical).lineLimit(1...5)
                    .padding(12).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 15))
                Button { send() } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 36)).foregroundStyle(accent) }
                    .disabled(busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !available)
            }.padding(.horizontal, 12)
            Text(l("Нотатки залишаються на пристрої.", "Заметки остаются на устройстве.", "Notes stay on your device.")).font(.caption2).foregroundStyle(.secondary)
        }.padding(.vertical, 16).preferredColorScheme(.dark).tint(accent)
    }
    private func offline(_ mode: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        messages.append(Message(question: true, text: text))
        if mode == "count" {
            result = l("Слів: ", "Слов: ", "Words: ") + String(text.split(whereSeparator: \.isWhitespace).count)
        } else {
            let parts = text.components(separatedBy: CharacterSet(charactersIn: ".!?\n")).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            result = l("Перші фрагменти тексту (не ШІ):", "Первые фрагменты текста (не ИИ):", "First text excerpts (not AI):") + "\n" + parts.prefix(5).map { "• " + $0 }.joined(separator: "\n")
        }
        messages.append(Message(question: false, text: result))
        input = ""
    }
    private func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard available, !busy, !text.isEmpty else { return }
        messages.append(Message(question: true, text: text)); input = ""; busy = true
        let history = messages.suffix(6).map { ($0.question ? "User: " : "Assistant: ") + $0.text }.joined(separator: "\n")
        let instruction = l("Відповідай українською.", "Отвечай по-русски.", "Answer in English.")
        Task {
            defer { busy = false }
            #if canImport(FoundationModels)
            if #available(iOS 26.0, *) {
                do {
                    let session = LanguageModelSession(instructions: "You are a safe educational assistant. " + instruction)
                    let response = try await session.respond(to: String(history.suffix(6000)))
                    messages.append(Message(question: false, text: response.content))
                } catch {
                    messages.append(Message(question: false, text: l("Модель не змогла відповісти. Перевірте доступність і мову Apple Intelligence.", "Модель не смогла ответить. Проверьте доступность и язык Apple Intelligence.", "The model could not respond. Check Apple Intelligence availability and language.")))
                }
            }
            #endif
        }
    }
}
