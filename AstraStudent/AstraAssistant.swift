import SwiftUI
import SwiftLlama
import PhotosUI
import UIKit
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
    private var messages: [AstraChatMessage] { chats.messages }
    typealias Message = AstraChatMessage
    @State private var historyOpen = false
    @State private var photo: PhotosPickerItem?
    @State private var galleryOpen = false
    @State private var cameraOpen = false
    @State private var recognizing = false
    @State private var photoError: String?
    @State private var draftAnswer = ""
    @AppStorage("astraAIThinking") private var thinking = "medium"
    private var answerLimit: Int { thinking == "fast" ? 1100 : thinking == "high" ? 4800 : 2600 }
    private var contextLimit: Int { thinking == "fast" ? 1000 : thinking == "high" ? 3500 : 2200 }
    private var modeInstruction: String {
        switch thinking {
        case "fast": return "Answer briefly and directly. /no_think"
        case "high": return "Check the problem carefully and give a clear explanation. /think"
        default: return "Explain the important steps concisely. /no_think"
        }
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
                Button { historyOpen = true } label: { Image(systemName: "clock.arrow.circlepath") }.disabled(busy)
                Button { chats.newChat(); result = ""; draftAnswer = "" } label: { Image(systemName: "plus.bubble") }.disabled(busy)
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
            }.padding(.horizontal, 16)
            Text(localReady ? "Qwen 3 0.6B · Offline" : appleAvailable ? l("Локальна модель Apple", "Локальная модель Apple", "Apple on-device model") : l("Модель не завантажена", "Модель не загружена", "Model not installed"))
                .font(.caption).foregroundStyle(.secondary)
            modePicker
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
                        if !draftAnswer.isEmpty {
                            Text(draftAnswer).textSelection(.enabled).padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 20))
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
            if recognizing { ProgressView(l("Розпізнаю фото…", "Распознаю фото…", "Reading photo…")).font(.caption) }
            if let photoError { Text(photoError).font(.caption).foregroundStyle(.orange) }
            if let error = chats.error { Text(error).font(.caption).foregroundStyle(.orange) }
            HStack(alignment: .bottom) {
                photoMenu
                TextField(l("Запитання або текст", "Вопрос или текст", "Question or text"), text: $input, axis: .vertical).lineLimit(1...5)
                    .padding(12).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 15))
                if busy {
                    Button { stopResponse() } label: { Image(systemName: "stop.circle.fill").font(.system(size: 36)).foregroundStyle(accent) }
                } else {
                    Button { send() } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 36)).foregroundStyle(accent) }
                        .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !available || downloading || recognizing)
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
        .photosPicker(isPresented: $galleryOpen, selection: $photo, matching: .images)
        .sheet(isPresented: $historyOpen) { historyPanel }
        .sheet(isPresented: $cameraOpen) {
            AstraTaskCamera { data in
                cameraOpen = false
                if let data { Task { await readPhoto(data) } }
            }.ignoresSafeArea()
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                do {
                    if let data = try await item.loadTransferable(type: Data.self) { await readPhoto(data) }
                    else { photoError = l("Не вдалося відкрити фото", "Не удалось открыть фото", "Could not open photo") }
                } catch { photoError = error.localizedDescription }
                photo = nil
            }
        }
        .onAppear { downloadStore.refreshInstalled() }
        .onDisappear { stopResponse() }
        .confirmationDialog(l("Видалити модель?", "Удалить модель?", "Delete model?"), isPresented: $confirmRemove) {
            Button(l("Видалити", "Удалить", "Delete"), role: .destructive) {
                do { try downloadStore.remove(); localService = nil }
                catch { downloadStore.error = error.localizedDescription }
            }
        }
    }
    private func offline(_ mode: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        chats.append(Message(question: true, text: text))
        if mode == "count" {
            result = l("Слів: ", "Слов: ", "Words: ") + String(text.split(whereSeparator: \.isWhitespace).count)
        } else {
            let parts = text.components(separatedBy: CharacterSet(charactersIn: ".!?\n")).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            result = l("Перші фрагменти тексту (не ШІ):", "Первые фрагменты текста (не ИИ):", "First text excerpts (not AI):") + "\n" + parts.prefix(5).map { "• " + $0 }.joined(separator: "\n")
        }
        chats.append(Message(question: false, text: result))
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
                    Label(l("Завантажити Qwen · 484 МБ","Загрузить Qwen · 484 МБ","Download Qwen · 484 MB"), systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).disabled(busy)
                Text(l("Потрібно приблизно 1 ГБ вільного місця. Краще Wi-Fi. Запити не надсилаються на сервер.","Нужно около 1 ГБ свободного места. Лучше Wi-Fi. Запросы не отправляются на сервер.","Allow about 1 GB of free storage. Wi-Fi recommended. Prompts stay on device.")).font(.caption2).foregroundStyle(.secondary)
            }
            if let modelError { Text(modelError).font(.caption).foregroundStyle(.orange) }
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
        guard available, !busy, !text.isEmpty, !downloading, !recognizing else { return }
        chats.append(Message(question: true, text: text)); input = ""; busy = true
        let target = chats.activeID
        let limit = answerLimit
        let context = contextLimit
        let effort = modeInstruction
        draftAnswer = ""
        let history = messages.suffix(thinking == "fast" ? 2 : 6).map { ($0.question ? "Student: " : "Assistant: ") + $0.text }.joined(separator: "\n")
        let instruction = l("Відповідай українською.", "Отвечай по-русски.", "Answer in English.")
        let policy = "You are Astra, a study assistant for teenagers. Explain school subjects, help understand notes and learn languages. Keep answers accurate and age-appropriate. Do not provide unsafe instructions, sexual or graphic content, advice for self-harm, substance use, gambling or age restriction evasion. For serious health or safety concerns recommend trusted adult support and professional help. Never invent facts; state uncertainty. " + instruction
        responseTask = Task {
            defer { busy = false; responseTask = nil; draftAnswer = "" }
            do {
                var answer = ""
                if localReady {
                    let service = localService ?? AstraLocalModel.service()
                    localService = service
                    let conversation: [LlamaChatMessage] = [
                        .init(role: .system, content: policy),
                        .init(role: .user, content: String(history.suffix(context)) + "\n" + effort)
                    ]
                    let stream = try await service.streamCompletion(of: conversation, samplingConfig: .init(temperature: 0.35, seed: 42))
                    do {
                        for try await token in stream {
                            try Task.checkCancellation()
                            answer += token
                            draftAnswer = visibleAnswer(answer)
                            if draftAnswer.count >= limit || answer.count >= (limit + 4000) { break }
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
                        answer = try await session.respond(to: String(history.suffix(context)) + "\n" + effort).content
                    }
                    #endif
                }
                try Task.checkCancellation()
                answer = visibleAnswer(answer)
                guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AstraLocalModel.ModelError.emptyResponse }
                chats.append(Message(question: false, text: answer.trimmingCharacters(in: .whitespacesAndNewlines)), to: target)
            } catch is CancellationError {
                chats.append(Message(question: false, text: draftAnswer.isEmpty ? l("Генерацію зупинено.", "Генерация остановлена.", "Generation stopped.") : draftAnswer), to: target)
            } catch {
                chats.append(Message(question: false, text: l("Не вдалося отримати відповідь. ", "Не удалось получить ответ. ", "Could not generate an answer. ") + error.localizedDescription), to: target)
            }
        }
    }
    private var modePicker: some View {
        Picker("AI", selection: $thinking) {
            Text(l("Швидкий", "Быстрый", "Fast")).tag("fast")
            Text(l("Середній", "Средний", "Medium")).tag("medium")
            Text(l("Високий", "Высокий", "High")).tag("high")
        }.pickerStyle(.segmented).padding(.horizontal, 12).disabled(busy)
    }
    private var photoMenu: some View {
        Menu {
            Button { galleryOpen = true } label: {
                Label(l("Галерея", "Галерея", "Photo library"), systemImage: "photo")
            }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button { cameraOpen = true } label: { Label(l("Камера", "Камера", "Camera"), systemImage: "camera") }
            }
        } label: {
            Image(systemName: "plus.circle").font(.system(size: 28)).foregroundStyle(accent)
        }.disabled(busy || recognizing)
    }
    private func readPhoto(_ data: Data) async {
        recognizing = true; photoError = nil
        defer { recognizing = false }
        do {
            let text = try await AstraPhotoText.recognize(data)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                photoError = l("Текст не знайдено. Спробуйте чіткіше фото.", "Текст не найден. Попробуй более чёткое фото.", "No text found. Try a clearer image.")
                return
            }
            let task = l("Розв'яжи завдання з фото та поясни:", "Реши задание с фото и объясни:", "Solve and explain the photographed task:")
            input = (input.isEmpty ? task : input) + "\n" + text
        } catch { photoError = error.localizedDescription }
    }
    private var historyPanel: some View {
        NavigationStack {
            List {
                Button { chats.newChat(); historyOpen = false } label: {
                    Label(l("Новий чат", "Новый чат", "New chat"), systemImage: "plus")
                }
                ForEach(chats.chats.sorted { $0.updated > $1.updated }) { chat in
                    Button { chats.open(chat.id); historyOpen = false } label: {
                        VStack(alignment: .leading) {
                            Text(chat.title)
                            Text(chat.updated, style: .date).font(.caption).foregroundStyle(.secondary)
                        }
                    }.swipeActions {
                        Button(role: .destructive) { chats.delete(chat.id) } label: { Label(l("Видалити", "Удалить", "Delete"), systemImage: "trash") }
                    }
                }
            }.navigationTitle(l("Історія", "История", "History"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(l("Закрити", "Закрыть", "Close")) { historyOpen = false } } }
        }
    }
    private func visibleAnswer(_ value: String) -> String {
        if let end = value.range(of: "</think>", options: .backwards) { return String(value[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines) }
        if let start = value.range(of: "<think>") { return String(value[..<start.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines) }
        if "<think>".hasPrefix(value.trimmingCharacters(in: .whitespacesAndNewlines)) { return "" }
        return value
    }

}
