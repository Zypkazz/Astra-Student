import SwiftUI
import SwiftLlama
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
    @State private var localReady = AstraLocalModel.installed
    @State private var downloading = false
    @State private var modelError: String?
    @State private var modelTask: Task<Void, Never>?
    @State private var responseTask: Task<Void, Never>?
    @State private var localService: LlamaService?
    @State private var confirmRemove = false
    @State private var messages: [Message] = []
    struct Message: Identifiable {
        let id = UUID()
        let question: Bool
        let text: String
    }
    private func l(_ uk: String, _ ru: String, _ en: String) -> String {
        language == "ru" ? ru : language == "en" ? en : uk
    }
    private var available: Bool { localReady || appleAvailable }
    private var appleAvailable: Bool {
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
            Text(localReady ? "Qwen 2.5 1.5B · Offline" : appleAvailable ? l("Локальна модель Apple", "Локальная модель Apple", "Apple on-device model") : l("Модель не завантажена", "Модель не загружена", "Model not installed"))
                .font(.caption).foregroundStyle(.secondary)
            modelPanel
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if messages.isEmpty {
                            Text(l("Поставте запитання або підготуйте конспект.", "Задайте вопрос или подготовьте конспект.", "Ask a question or prepare study notes."))
                                .foregroundStyle(.secondary)
                            if !available {
                                Text(l("Завантажте модель один раз. Після цього чат працюватиме без інтернету.", "Загрузи модель один раз. После этого чат будет работать без интернета.", "Download the model once to use the chat offline.")).font(.footnote)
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
                        if busy { HStack { ProgressView().tint(accent); Text(l("Генерую відповідь…", "Генерирую ответ…", "Generating…")).font(.caption).foregroundStyle(.secondary) } }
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
                if busy {
                    Button { stopResponse() } label: { Image(systemName: "stop.circle.fill").font(.system(size: 36)).foregroundStyle(accent) }
                } else {
                    Button { send() } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 36)).foregroundStyle(accent) }
                        .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !available || downloading)
                }
            }.padding(.horizontal, 12)
            Text(l("Нотатки залишаються на пристрої.", "Заметки остаются на устройстве.", "Notes stay on your device.")).font(.caption2).foregroundStyle(.secondary)
        }.padding(.vertical, 16).preferredColorScheme(.dark).tint(accent)
        .onAppear { localReady = AstraLocalModel.installed }
        .onDisappear { modelTask?.cancel(); stopResponse() }
        .confirmationDialog(l("Видалити модель?", "Удалить модель?", "Delete model?"), isPresented: $confirmRemove) {
            Button(l("Видалити", "Удалить", "Delete"), role: .destructive) {
                do { try AstraLocalModel.remove(); localService = nil; localReady = false }
                catch { modelError = error.localizedDescription }
            }
        }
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
    private var modelPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if localReady {
                HStack {
                    Label(l("Модель встановлено", "Модель установлена", "Model installed"), systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(.green)
                    Spacer()
                    Button { confirmRemove = true } label: { Image(systemName: "trash") }.disabled(busy)
                }
            } else if downloading {
                HStack {
                    ProgressView()
                    Text(l("Завантаження та перевірка моделі…", "Загрузка и проверка модели…", "Downloading and verifying model…")).font(.caption)
                    Spacer()
                    Button(l("Скасувати","Отмена","Cancel")) { modelTask?.cancel() }
                }
            } else {
                Button { installModel() } label: {
                    Label(l("Завантажити Qwen · 1,12 ГБ","Загрузить Qwen · 1,12 ГБ","Download Qwen · 1.12 GB"), systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).disabled(busy)
                Text(l("Потрібно приблизно 2 ГБ вільного місця. Краще Wi-Fi. Запити не надсилаються на сервер.","Нужно около 2 ГБ свободного места. Лучше Wi-Fi. Запросы не отправляются на сервер.","Allow about 2 GB of free storage. Wi-Fi recommended. Prompts stay on device.")).font(.caption2).foregroundStyle(.secondary)
            }
            if let modelError { Text(modelError).font(.caption).foregroundStyle(.orange) }
            Text(l("Навчальний помічник може помилятися. Перевіряйте важливі факти.","Учебный помощник может ошибаться. Проверяй важные факты.","Study assistant may make mistakes. Verify important facts.")).font(.caption2).foregroundStyle(.secondary)
        }.padding(12).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14)).padding(.horizontal, 12)
    }
    private func installModel() {
        guard !downloading, !busy else { return }
        downloading = true; modelError = nil
        modelTask = Task {
            defer { downloading = false; modelTask = nil }
            do { try await AstraLocalModel.install(); localReady = AstraLocalModel.installed }
            catch is CancellationError { }
            catch { modelError = error.localizedDescription }
        }
    }
    private func stopResponse() {
        responseTask?.cancel()
        if let localService { Task { await localService.stopCompletion() } }
    }
    private func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard available, !busy, !text.isEmpty, !downloading else { return }
        messages.append(Message(question: true, text: text)); input = ""; busy = true
        let history = messages.suffix(6).map { ($0.question ? "Student: " : "Assistant: ") + $0.text }.joined(separator: "\n")
        let instruction = l("Відповідай українською.", "Отвечай по-русски.", "Answer in English.")
        let policy = "You are Astra, a study assistant for teenagers. Explain school subjects, help understand notes and learn languages. Keep answers accurate and age-appropriate. Do not provide unsafe instructions, sexual or graphic content, advice for self-harm, substance use, gambling or age restriction evasion. For serious health or safety concerns recommend trusted adult support and professional help. Never invent facts; state uncertainty. " + instruction
        responseTask = Task {
            defer { busy = false; responseTask = nil }
            do {
                var answer = ""
                if localReady {
                    let service = localService ?? AstraLocalModel.service()
                    localService = service
                    let conversation: [LlamaChatMessage] = [
                        .init(role: .system, content: policy),
                        .init(role: .user, content: String(history.suffix(3600)))
                    ]
                    let stream = try await service.streamCompletion(of: conversation, samplingConfig: .init(temperature: 0.35, seed: 42))
                    do {
                        for try await token in stream {
                            try Task.checkCancellation()
                            answer += token
                            if answer.count >= 3600 { break }
                        }
                    } catch {
                        await service.stopCompletion()
                        throw error
                    }
                    await service.stopCompletion()
                } else {
                    #if canImport(FoundationModels)
                    if #available(iOS 26.0, *) {
                        let session = LanguageModelSession(instructions: policy)
                        answer = try await session.respond(to: String(history.suffix(3600))).content
                    }
                    #endif
                }
                try Task.checkCancellation()
                guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AstraLocalModel.ModelError.emptyResponse }
                messages.append(Message(question: false, text: answer.trimmingCharacters(in: .whitespacesAndNewlines)))
            } catch is CancellationError {
                messages.append(Message(question: false, text: l("Генерацію зупинено.", "Генерация остановлена.", "Generation stopped.")))
            } catch {
                messages.append(Message(question: false, text: l("Не вдалося отримати відповідь. ", "Не удалось получить ответ. ", "Could not generate an answer. ") + error.localizedDescription))
            }
        }
    }
}
