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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("astraAnimations") private var effects = true
    private var motion: Animation? { effects && !reduceMotion ? .spring(response: 0.36, dampingFraction: 0.82) : nil }
    @State private var input = ""
    @State private var result = ""
    @State private var busy = false
    @State private var localReady = AstraLocalModel.installed
    @State private var downloading = false
    @State private var downloadPercent: Int? = 0
    @State private var verifyingModel = false
    @State private var downloadGeneration = UUID()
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
                Image(systemName: "sparkles").font(.title2.weight(.semibold)).foregroundStyle(accent)
                    .frame(width: 44, height: 44)
                    .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 15))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Astra AI").font(.title2.bold())
                    Text("Qwen · On-device").font(.caption2.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                Button { messages.removeAll(); result = "" } label: { Image(systemName: "trash") }.disabled(busy)
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
            }.padding(.horizontal, 16)
            Text(localReady ? "Qwen 2.5 1.5B · Offline" : appleAvailable ? l("Локальна модель Apple", "Локальная модель Apple", "Apple on-device model") : l("Модель не завантажена", "Модель не загружена", "Model not installed"))
                .font(.caption).foregroundStyle(.secondary)
            modelPanel
                .animation(motion, value: downloading)
                .animation(motion, value: localReady)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if messages.isEmpty {
                            Image(systemName: "sparkles")
                                .font(.system(size: 34, weight: .light))
                                .foregroundStyle(accent)
                                .padding(.bottom, 4)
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
                                    .background(message.question ? accent.opacity(0.18) : Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 20))
                                    .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(message.question ? accent.opacity(0.22) : .white.opacity(0.08), lineWidth: 1) }
                                if !message.question { Spacer(minLength: 30) }
                            }.transition(effects && !reduceMotion ? .opacity.combined(with: .offset(y: 6)) : .identity)
                        }
                        if busy { HStack { ProgressView().tint(accent); Text(l("Генерую відповідь…", "Генерирую ответ…", "Generating…")).font(.caption).foregroundStyle(.secondary) } }
                        Color.clear.frame(height: 1).id("bottom")
                    }.padding(16)
                        .animation(motion, value: messages.count)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: messages.count) { _, _ in withAnimation(motion) { proxy.scrollTo("bottom", anchor: .bottom) } }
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
            }.padding(9)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 23))
                .overlay { RoundedRectangle(cornerRadius: 23).strokeBorder(.white.opacity(0.12), lineWidth: 1) }
                .padding(.horizontal, 12)
                .buttonStyle(AstraPressStyle(enabled: effects && !reduceMotion))
            Text(l("Нотатки залишаються на пристрої.", "Заметки остаются на устройстве.", "Notes stay on your device.")).font(.caption2).foregroundStyle(.secondary)
        }.padding(.vertical, 16)
            .background {
                ZStack {
                    Color(red: 0.055, green: 0.06, blue: 0.085)
                    RadialGradient(colors: [accent.opacity(0.17), .clear], center: .topTrailing, startRadius: 5, endRadius: 330)
                }.ignoresSafeArea()
            }.preferredColorScheme(.dark).tint(accent)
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
                VStack(spacing: 12) {
                    ZStack {
                        Circle().stroke(Color.green.opacity(0.15), lineWidth: 9)
                        Circle()
                            .trim(from: 0, to: CGFloat(downloadPercent ?? 0) / 100)
                            .stroke(AngularGradient(colors: [.green, .mint, .green], center: .center), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        if let downloadPercent {
                            Text("\(downloadPercent)%").font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                        } else {
                            ProgressView().tint(.green)
                        }
                    }
                    .frame(width: 108, height: 108)
                    .animation(effects && !reduceMotion ? .easeOut(duration: 0.25) : nil, value: downloadPercent)
                    .accessibilityLabel(l("Завантаження моделі","Загрузка модели","Model download"))
                    .accessibilityValue(downloadPercent.map { "\($0)%" } ?? l("Невідомо","Неизвестно","Unknown"))
                    Text(verifyingModel ? l("Перевірка моделі…", "Проверка модели…", "Verifying model…") : l("Завантаження Qwen…", "Загрузка Qwen…", "Downloading Qwen…"))
                        .font(.subheadline.weight(.semibold))
                    Button(l("Скасувати","Отмена","Cancel"), role: .cancel) { modelTask?.cancel() }.buttonStyle(.bordered)
                }.frame(maxWidth: .infinity).padding(.vertical, 10)
            } else {
                Button { installModel() } label: {
                    Label(l("Завантажити Qwen · 1,12 ГБ","Загрузить Qwen · 1,12 ГБ","Download Qwen · 1.12 GB"), systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).disabled(busy)
                Text(l("Потрібно приблизно 2 ГБ вільного місця. Краще Wi-Fi. Запити не надсилаються на сервер.","Нужно около 2 ГБ свободного места. Лучше Wi-Fi. Запросы не отправляются на сервер.","Allow about 2 GB of free storage. Wi-Fi recommended. Prompts stay on device.")).font(.caption2).foregroundStyle(.secondary)
            }
            if let modelError { Text(modelError).font(.caption).foregroundStyle(.orange) }
            Text(l("Навчальний помічник може помилятися. Перевіряйте важливі факти.","Учебный помощник может ошибаться. Проверяй важные факты.","Study assistant may make mistakes. Verify important facts.")).font(.caption2).foregroundStyle(.secondary)
        }.padding(15).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 22))
            .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.10), lineWidth: 1) }
            .padding(.horizontal, 12)
    }
    private func installModel() {
        guard !downloading, !busy else { return }
        downloading = true; modelError = nil
        downloadPercent = 0; verifyingModel = false
        let generation = UUID()
        downloadGeneration = generation
        modelTask = Task {
            defer { downloading = false; modelTask = nil; downloadGeneration = UUID() }
            do {
                try await AstraLocalModel.install { phase in
                    Task { @MainActor in
                        guard downloading, downloadGeneration == generation else { return }
                        switch phase {
                        case .downloading(let fraction):
                            guard !verifyingModel else { return }
                            let percent = fraction.map { min(100, max(0, Int(($0 * 100).rounded(.down)))) }
                            if let percent, let previous = downloadPercent, percent < previous { return }
                            if downloadPercent != percent { downloadPercent = percent }
                        case .verifying:
                            downloadPercent = 100; verifyingModel = true
                        }
                    }
                }
                localReady = AstraLocalModel.installed
            }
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
