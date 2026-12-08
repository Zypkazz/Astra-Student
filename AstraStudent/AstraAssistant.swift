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
    @ObservedObject private var downloadStore = AstraModelDownloadStore.shared
    private var localReady: Bool { downloadStore.installed }
    private var downloading: Bool { downloadStore.downloading }
    private var downloadPercent: Int? { downloadStore.percent }
    private var verifyingModel: Bool { downloadStore.verifying }
    private var modelError: String? { downloadStore.error }
    @State private var responseTask: Task<Void, Never>?
    @State private var localService: LlamaService?
    @State private var confirmRemove = false
    @ObservedObject private var chats = AstraChatHistory.shared
    @State private var showHistory = false
    @State private var pendingDelete: UUID?
    @State private var deleteLegacy = false
    private var messages: [AstraChatMessage] { chats.messages }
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
                Button { showHistory = true } label: { Image(systemName: "clock.arrow.circlepath") }.disabled(busy)
                    .accessibilityLabel(l("Історія","История","History"))
                Button { chats.newChat(); result = ""; input = "" } label: { Image(systemName: "square.and.pencil") }.disabled(busy)
                    .accessibilityLabel(l("Новий чат","Новый чат","New chat"))
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
            }.padding(.horizontal, 16)
            Text(localReady ? AstraLocalModel.modelName + " · Offline" : appleAvailable ? l("Локальна модель Apple", "Локальная модель Apple", "Apple on-device model") : l("Модель не завантажена", "Модель не загружена", "Model not installed"))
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
        .onAppear { downloadStore.refreshInstalled() }
        .sheet(isPresented: $showHistory) { historyPanel }
        .alert(l("Видалити чат?", "Удалить чат?", "Delete chat?"), isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
            Button(l("Видалити", "Удалить", "Delete"), role: .destructive) {
                if let id = pendingDelete { chats.delete(id) }
                pendingDelete = nil
            }
            Button(l("Скасувати", "Отмена", "Cancel"), role: .cancel) { pendingDelete = nil }
        }
        .confirmationDialog(l("Видалити стару модель Qwen 2.5?", "Удалить старую модель Qwen 2.5?", "Remove old Qwen 2.5 model?"), isPresented: $deleteLegacy) {
            Button(l("Видалити", "Удалить", "Delete"), role: .destructive) {
                do { try AstraLocalModel.removeLegacy() } catch { downloadStore.error = error.localizedDescription }
            }
        }
        .onDisappear { stopResponse() }
        .confirmationDialog(l("Видалити модель?", "Удалить модель?", "Delete model?"), isPresented: $confirmRemove) {
            Button(l("Видалити", "Удалить", "Delete"), role: .destructive) {
                do { try downloadStore.remove(); localService = nil }
                catch { downloadStore.error = error.localizedDescription }
            }
        }
    }
    private var historyPanel: some View {
        NavigationStack {
            List {
                if chats.chats.isEmpty {
                    Text(l("Історія порожня", "История пуста", "No conversations yet")).foregroundStyle(.secondary)
                }
                ForEach(chats.chats.sorted { $0.updated > $1.updated }) { chat in
                    HStack {
                        Button {
                            chats.open(chat.id); input = ""; result = ""; showHistory = false
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(chat.title).font(.headline).lineLimit(2)
                                Text(chat.updated.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain)
                        if chats.activeID == chat.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(accent) }
                        Button(role: .destructive) { pendingDelete = chat.id; showHistory = false } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    }
                }
                if let error = chats.error { Text(error).font(.caption).foregroundStyle(.orange) }
            }
            .navigationTitle(l("Історія чатів","История чатов","Chat history"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(l("Готово","Готово","Done")) { showHistory = false } }
                ToolbarItem(placement: .cancellationAction) { Button { chats.newChat(); input = ""; result = ""; showHistory = false } label: { Image(systemName: "plus") } }
            }
        }.preferredColorScheme(.dark).tint(accent)
    }
    private func offline(_ mode: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        chats.append(AstraChatMessage(question: true, text: text))
        if mode == "count" {
            result = l("Слів: ", "Слов: ", "Words: ") + String(text.split(whereSeparator: \.isWhitespace).count)
        } else {
            let parts = text.components(separatedBy: CharacterSet(charactersIn: ".!?\n")).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            result = l("Перші фрагменти тексту (не ШІ):", "Первые фрагменты текста (не ИИ):", "First text excerpts (not AI):") + "\n" + parts.prefix(5).map { "• " + $0 }.joined(separator: "\n")
        }
        chats.append(AstraChatMessage(question: false, text: result))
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
                    Button(l("Скасувати","Отмена","Cancel"), role: .cancel) { downloadStore.cancel() }.buttonStyle(.bordered)
                }.frame(maxWidth: .infinity).padding(.vertical, 10)
            } else {
                Button { installModel() } label: {
                    Label(l("Завантажити Qwen3 · 1,28 ГБ","Загрузить Qwen3 · 1,28 ГБ","Download Qwen3 · 1.28 GB"), systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).disabled(busy)
                Text(l("Потрібно приблизно 2 ГБ вільного місця. Краще Wi-Fi. Запити не надсилаються на сервер.","Нужно около 2 ГБ свободного места. Лучше Wi-Fi. Запросы не отправляются на сервер.","Allow about 2 GB of free storage. Wi-Fi recommended. Prompts stay on device.")).font(.caption2).foregroundStyle(.secondary)
            }
            if AstraLocalModel.legacyInstalled && !downloading {
                Button(l("Видалити стару Qwen 2.5", "Удалить старую Qwen 2.5", "Remove old Qwen 2.5"), role: .destructive) { deleteLegacy = true }.font(.caption)
            }
            if let modelError { Text(modelError).font(.caption).foregroundStyle(.orange) }
            if let error = chats.error { Text(error).font(.caption).foregroundStyle(.orange) }
            Text(l("Навчальний помічник може помилятися. Перевіряйте важливі факти.","Учебный помощник может ошибаться. Проверяй важные факты.","Study assistant may make mistakes. Verify important facts.")).font(.caption2).foregroundStyle(.secondary)
        }.padding(15).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 22))
            .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.10), lineWidth: 1) }
            .padding(.horizontal, 12)
    }
    private func installModel() {
        guard !busy else { return }
        downloadStore.start()
    }
    private func stopResponse() {
        responseTask?.cancel()
        if let localService { Task { await localService.stopCompletion() } }
    }
    private func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard available, !busy, !text.isEmpty, !downloading else { return }
        chats.append(AstraChatMessage(question: true, text: text)); input = ""; busy = true
        let target = chats.activeID
        let history = messages.suffix(4).map { ($0.question ? "Student: " : "Assistant: ") + $0.text }.joined(separator: "\n")
        let compactHistory = String(history.suffix(2200))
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
                        .init(role: .user, content: compactHistory + "\n/no_think")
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
                        answer = try await session.respond(to: compactHistory).content
                    }
                    #endif
                }
                try Task.checkCancellation()
                // Qwen3 may still emit a thinking block; only display the answer.
                if let end = answer.range(of: "</think>", options: .backwards) {
                    answer = String(answer[end.upperBound...])
                } else if answer.contains("<think>") { answer = "" }
                guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AstraLocalModel.ModelError.emptyResponse }
                chats.append(AstraChatMessage(question: false, text: answer.trimmingCharacters(in: .whitespacesAndNewlines)), to: target)
            } catch is CancellationError {
                chats.append(AstraChatMessage(question: false, text: l("Генерацію зупинено.", "Генерация остановлена.", "Generation stopped.")), to: target)
            } catch {
                chats.append(AstraChatMessage(question: false, text: l("Не вдалося отримати відповідь. ", "Не удалось получить ответ. ", "Could not generate an answer. ") + error.localizedDescription), to: target)
            }
        }
    }
}
