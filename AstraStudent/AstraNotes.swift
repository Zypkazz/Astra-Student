import Foundation
import SwiftUI
import UIKit
import PencilKit
import SafariServices

struct AstraNote: Codable, Identifiable, Equatable {
    var id = UUID()
    var title = ""
    var subject = ""
    var text = ""
    var drawing = Data()
    var paper = "grid"
    var paperTone: String? = "dark"
    var resolvedPaperTone: String { paperTone ?? "light" }
    var pinned = false
    var modified = Date()
    var displayTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Без назви" : title }
}

@MainActor
final class AstraNotesStore: ObservableObject {
    @Published private(set) var notes: [AstraNote] = []
    @Published var error: String?
    private let url: URL
    private var readable = true
    init() {
        url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("astra-notes-v1.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do { notes = try JSONDecoder().decode([AstraNote].self, from: Data(contentsOf: url)) }
        catch { readable = false; self.error = "Не вдалося відкрити нотатки. Файл збережено без змін." }
    }
    func save(_ note: AstraNote) {
        guard readable else { return }
        var next = notes
        if let i = next.firstIndex(where: { $0.id == note.id }) {
            if next[i] == note { return }
            next[i] = note
        } else { next.append(note) }
        commit(next)
    }
    func delete(_ id: UUID) { commit(notes.filter { $0.id != id }) }
    private func commit(_ next: [AstraNote]) {
        guard readable else { return }
        do {
            try JSONEncoder().encode(next).write(to: url, options: .atomic)
            notes = next
            error = nil
        } catch { self.error = "Не вдалося зберегти нотатки. Перевірте вільне місце." }
    }
}

struct AstraNotesView: View {
    let accent: Color
    @ObservedObject var store: AstraNotesStore
    @State private var search = ""
    @State private var selected: AstraNote?
    @State private var deleting: AstraNote?
    @State private var onlyPinned = false
    private var filtered: [AstraNote] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.notes.filter { note in
            (!onlyPinned || note.pinned) && (query.isEmpty || [note.title, note.subject, note.text].contains { $0.localizedCaseInsensitiveContains(query) })
        }.sorted { a,b in
            if a.pinned != b.pinned { return a.pinned }
            return a.modified > b.modified
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Нотатки").font(.largeTitle.bold())
                        Text("Конспекти · малюнки · ідеї").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        let note = AstraNote()
                        store.save(note)
                        selected = note
                    } label: { Image(systemName: "plus").font(.title2.bold()).padding(13).background(accent, in: Circle()).foregroundStyle(.black) }
                    .buttonStyle(.plain).accessibilityLabel("Нова нотатка")
                }
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Пошук за назвою, предметом або текстом", text: $search)
                    if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.accessibilityLabel("Очистити пошук") }
                }.padding(13).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 15))
                Toggle("Лише закріплені", isOn: $onlyPinned).font(.subheadline)
                if let error = store.error { Text(error).font(.footnote).foregroundStyle(.orange) }
                if filtered.isEmpty {
                    ContentUnavailableView(search.isEmpty ? "Ще немає нотаток" : "Нічого не знайдено", systemImage: "note.text", description: Text("Створіть нотатку або змініть пошук."))
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 255), spacing: 12)], spacing: 12) {
                        ForEach(filtered) { note in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Image(systemName: note.drawing.isEmpty ? "note.text" : "pencil.tip.crop.circle").foregroundStyle(accent)
                                    Spacer()
                                    if note.pinned { Image(systemName: "pin.fill").foregroundStyle(accent) }
                                    Menu {
                                        Button {
                                            var changed = note; changed.pinned.toggle(); changed.modified = Date(); store.save(changed)
                                        } label: { Label(note.pinned ? "Відкріпити" : "Закріпити", systemImage: "pin") }
                                        Button(role: .destructive) { deleting = note } label: { Label("Видалити", systemImage: "trash") }
                                    } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                                }
                                Button { selected = note } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(note.displayTitle).font(.title3.bold()).foregroundStyle(.white).lineLimit(2)
                                        if !note.subject.isEmpty { Text(note.subject).font(.caption.weight(.semibold)).foregroundStyle(accent) }
                                        Text(note.text.isEmpty ? "Відкрити нотатку" : note.text).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                                        if !note.drawing.isEmpty { Label("Є малюнок", systemImage: "pencil.and.outline").font(.caption).foregroundStyle(accent) }
                                        Text(note.modified, style: .date).font(.caption2).foregroundStyle(.secondary)
                                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }.padding(16).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
                        }
                    }
                }
            }.padding(18).frame(maxWidth: 1100).frame(maxWidth: .infinity)
        }
        .fullScreenCover(item: $selected) { note in
            AstraNoteEditor(note: note, accent: accent, store: store)
        }
        .alert("Видалити нотатку?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Видалити", role: .destructive) { if let deleting { store.delete(deleting.id) }; deleting = nil }
            Button("Скасувати", role: .cancel) { deleting = nil }
        } message: { Text("Цю дію не можна скасувати.") }
    }
}

private struct AstraNoteEditor: View {
    @State var note: AstraNote
    let accent: Color
    @ObservedObject var store: AstraNotesStore
    @Environment(\.dismiss) private var dismiss
    @State private var mode = "text"
    @State private var tool = "pen"
    @State private var color = "auto"
    @State private var width = 4.0
    @State private var pencilOnly = false
    @State private var command = CanvasCommand()
    @State private var confirmClear = false
    @State private var assistant = false
    @State private var copied = false
    private var darkPaper: Bool { note.resolvedPaperTone == "dark" }
    private var noteText: String { [note.title, note.subject, note.text].filter { !$0.isEmpty }.joined(separator: "\n\n") }
    private func save() {
        if let previous = store.notes.first(where: { $0.id == note.id }), previous == note { return }
        note.modified = Date()
        store.save(note)
    }
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Button { save(); dismiss() } label: { Label("Готово", systemImage: "chevron.left").font(.headline) }
                Spacer()
                if let error = store.error { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel(error) }
                Menu {
                    Button { note.pinned.toggle() } label: { Label(note.pinned ? "Відкріпити" : "Закріпити", systemImage: "pin") }
                    ShareLink(item: noteText) { Label("Поділитися текстом", systemImage: "square.and.arrow.up") }
                    if let image = drawingImage { ShareLink(item: Image(uiImage: image), preview: SharePreview("Малюнок", image: Image(uiImage: image))) { Label("Поділитися малюнком", systemImage: "photo") } }
                    Button {
                        UIPasteboard.general.string = noteText
                        copied = true
                    } label: { Label("Копіювати текст", systemImage: "doc.on.doc") }
                    Button { assistant = true } label: { Label("Відкрити ШІ", systemImage: "sparkles") }
                } label: { Image(systemName: "ellipsis.circle").font(.title2) }
            }.padding(.horizontal, 16)
            TextField("Назва нотатки", text: $note.title).font(.title2.bold()).padding(.horizontal, 16)
            TextField("Предмет / категорія", text: $note.subject).font(.subheadline).padding(.horizontal, 16)
            Picker("Редактор", selection: $mode) {
                Label("Текст", systemImage: "text.alignleft").tag("text")
                Label("Малюнок", systemImage: "pencil.tip").tag("drawing")
            }.pickerStyle(.segmented).padding(.horizontal, 16)
            if mode == "text" {
                TextEditor(text: $note.text).scrollContentBackground(.hidden).padding(12)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
                    .padding(.horizontal, 12)
                HStack {
                    Text("\(note.text.split(whereSeparator: \.isWhitespace).count) слів").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { assistant = true } label: { Label("ШІ-помічник", systemImage: "sparkles").font(.subheadline) }
                }.padding(.horizontal, 16)
            } else {
                drawingToolbar
                AstraDrawingCanvas(data: $note.drawing, paper: note.paper, tone: note.resolvedPaperTone, kind: tool, color: color, width: width, pencilOnly: pencilOnly, command: command)
                    .clipShape(RoundedRectangle(cornerRadius: 15))
                    .padding(.horizontal, 10)
                Text("Малюйте пальцем або Apple Pencil. Масштаб і прокручування — двома пальцями.")
                    .font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 14)
            }
            if let error = store.error { Text(error).font(.caption).foregroundStyle(.orange).padding(.horizontal, 12) }
        }
        .padding(.vertical, 10).background(Color(red: 0.06, green: 0.07, blue: 0.09))
        .tint(accent).preferredColorScheme(.dark)
        .onChange(of: note.title) { _, _ in save() }
        .onChange(of: note.subject) { _, _ in save() }
        .onChange(of: note.text) { _, _ in save() }
        .onChange(of: note.drawing) { _, _ in save() }
        .onChange(of: note.paper) { _, _ in save() }
        .onChange(of: note.paperTone) { _, _ in save() }
        .onChange(of: note.pinned) { _, _ in save() }
        .onDisappear { save() }
        .sheet(isPresented: $assistant) { AstraAssistantView(accent: accent, noteText: noteText) }
        .alert("Текст скопійовано", isPresented: $copied) { Button("OK", role: .cancel) {} }
        .confirmationDialog("Очистити малюнок?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Очистити", role: .destructive) { command = CanvasCommand(action: "clear") }
            Button("Скасувати", role: .cancel) {}
        }
    }
    private var drawingImage: UIImage? {
        guard let drawing = try? PKDrawing(data: note.drawing), !drawing.strokes.isEmpty else { return nil }
        let rect = CGRect(x: 0, y: 0, width: 900, height: 1200)
        var result: UIImage?
        let traits = UITraitCollection(userInterfaceStyle: darkPaper ? .dark : .light)
        traits.performAsCurrent {
            result = UIGraphicsImageRenderer(size: rect.size).image { context in
                paperBackground(note.resolvedPaperTone).setFill(); context.fill(rect)
                paperPattern(note.paper, tone: note.resolvedPaperTone).drawAsPattern(in: rect)
                drawing.image(from: rect, scale: 1).draw(in: rect)
            }
        }
        return result
    }
    private var drawingToolbar: some View {
        VStack(spacing: 9) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(["pen", "pencil", "marker", "eraser", "lasso"], id: \.self) { value in
                        Button { tool = value } label: {
                            Image(systemName: icon(value)).font(.title3).frame(width: 43, height: 40)
                                .background(tool == value ? accent.opacity(0.24) : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                        }.accessibilityLabel(value)
                    }
                    Divider().frame(height: 25)
                    Button { command = CanvasCommand(action: "undo") } label: { Image(systemName: "arrow.uturn.backward").frame(width: 35, height: 40) }.accessibilityLabel("Скасувати дію")
                    Button { command = CanvasCommand(action: "redo") } label: { Image(systemName: "arrow.uturn.forward").frame(width: 35, height: 40) }.accessibilityLabel("Повторити дію")
                    Button { confirmClear = true } label: { Image(systemName: "trash").frame(width: 35, height: 40) }.accessibilityLabel("Очистити малюнок")
                }.padding(.horizontal, 12)
            }
            HStack(spacing: 10) {
                ForEach(["auto","blue","red","green","purple"], id: \.self) { value in
                    Button { color = value } label: {
                        Circle().fill(value == "auto" ? (darkPaper ? Color.white : Color.black) : Color(uiColor: inkColor(value))).frame(width: 23, height: 23)
                            .overlay { Circle().strokeBorder(color == value ? accent : .white.opacity(0.3), lineWidth: color == value ? 3 : 1) }
                    }.accessibilityLabel(value == "auto" ? "Контрастне чорнило" : value)
                }
                Slider(value: $width, in: 1...20).accessibilityLabel("Товщина")
                Menu {
                    Picker("Папір", selection: $note.paper) {
                        Text("Клітинка").tag("grid")
                        Text("Лінії").tag("lined")
                        Text("Чистий").tag("plain")
                    }
                    if UIDevice.current.userInterfaceIdiom == .pad { Toggle("Лише Apple Pencil", isOn: $pencilOnly) }
                } label: { Image(systemName: "square.grid.3x3").font(.title3) }
            }.padding(.horizontal, 12)
            HStack(spacing: 8) {
                ForEach(["light", "cream", "dark"], id: \.self) { tone in
                    Button {
                        note.paperTone = tone
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(Color(uiColor: paperBackground(tone))).frame(width: 16, height: 16)
                                .overlay { Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1) }
                            Text(tone == "dark" ? "Темна" : tone == "cream" ? "Кремова" : "Біла").font(.caption.weight(.medium))
                        }.padding(.horizontal, 10).padding(.vertical, 8)
                            .background(note.resolvedPaperTone == tone ? accent.opacity(0.24) : Color.white.opacity(0.06), in: Capsule())
                    }.accessibilityAddTraits(note.resolvedPaperTone == tone ? .isSelected : [])
                }
            }.frame(maxWidth: .infinity).padding(.horizontal, 8)
        }.buttonStyle(.plain)
    }
    private func icon(_ value: String) -> String {
        switch value { case "pencil": return "pencil"; case "marker": return "highlighter"; case "eraser": return "eraser"; case "lasso": return "lasso"; default: return "pencil.tip" }
    }
}

private func paperBackground(_ tone: String) -> UIColor {
    switch tone {
    case "dark": return UIColor(red: 0.055, green: 0.063, blue: 0.078, alpha: 1)
    case "cream": return UIColor(red: 0.97, green: 0.94, blue: 0.85, alpha: 1)
    default: return .white
    }
}
private func paperPattern(_ paper: String, tone: String) -> UIImage {
    let side: CGFloat = 32
    return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { ctx in
        paperBackground(tone).setFill(); ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        guard paper != "plain" else { return }
        UIColor(white: tone == "dark" ? 0.19 : 0.82, alpha: 1).setStroke()
        let path = UIBezierPath(); path.lineWidth = 0.6
        path.move(to: CGPoint(x: 0, y: side - 0.5)); path.addLine(to: CGPoint(x: side, y: side - 0.5))
        if paper == "grid" { path.move(to: CGPoint(x: side - 0.5, y: 0)); path.addLine(to: CGPoint(x: side - 0.5, y: side)) }
        path.stroke()
    }
}
private func inkColor(_ color: String) -> UIColor {
    switch color { case "blue": return .systemBlue; case "red": return .systemRed; case "green": return .systemGreen; case "purple": return .systemPurple; default: return .black }
}
private struct CanvasCommand {
    var id = UUID()
    var action = ""
}
private struct AstraDrawingCanvas: UIViewRepresentable {
    @Binding var data: Data
    let paper: String
    let tone: String
    let kind: String
    let color: String
    let width: Double
    let pencilOnly: Bool
    let command: CanvasCommand
    private let pageSize = CGSize(width: 900, height: 1200)
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.overrideUserInterfaceStyle = tone == "dark" ? .dark : .light
        canvas.backgroundColor = .white
        canvas.isOpaque = false
        canvas.contentSize = pageSize
        canvas.minimumZoomScale = 0.35
        canvas.maximumZoomScale = 3
        canvas.drawingPolicy = .anyInput
        canvas.drawing = (try? PKDrawing(data: data)) ?? PKDrawing()
        canvas.delegate = context.coordinator
        context.coordinator.loaded = data
        applyPaper(canvas)
        DispatchQueue.main.async { [weak canvas] in
            guard let canvas, canvas.bounds.width > 0 else { return }
            canvas.setZoomScale(min(1, max(0.35, canvas.bounds.width / 900)), animated: false)
        }
        return canvas
    }
    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        let c = context.coordinator
        c.parent = self
        if c.paper != paper || c.tone != tone { applyPaper(canvas); c.paper = paper; c.tone = tone }
        canvas.drawingPolicy = pencilOnly ? .pencilOnly : .anyInput
        switch kind {
        case "eraser": canvas.tool = PKEraserTool(.vector)
        case "lasso": canvas.tool = PKLassoTool()
        default:
            let ink: PKInk.InkType = kind == "marker" ? .marker : kind == "pencil" ? .pencil : .pen
            canvas.tool = PKInkingTool(ink, color: inkColor(color), width: CGFloat(width))
        }
        if c.commandID != command.id {
            c.commandID = command.id
            switch command.action {
            case "undo": canvas.undoManager?.undo()
            case "redo": canvas.undoManager?.redo()
            case "clear": canvas.drawing = PKDrawing(); c.publish(canvas)
            default: break
            }
        }
    }
    private func applyPaper(_ canvas: PKCanvasView) {
        canvas.overrideUserInterfaceStyle = tone == "dark" ? .dark : .light
        canvas.backgroundColor = UIColor(patternImage: paperPattern(paper, tone: tone))
    }
    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: AstraDrawingCanvas
        var loaded = Data()
        var paper = ""
        var tone = ""
        var commandID: UUID?
        init(parent: AstraDrawingCanvas) { self.parent = parent; commandID = parent.command.id }
        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) { publish(canvasView) }
        func publish(_ canvas: PKCanvasView) {
            let next = canvas.drawing.strokes.isEmpty ? Data() : canvas.drawing.dataRepresentation()
            if loaded != next {
                loaded = next
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.loaded == next else { return }
                    self.parent.data = next
                }
            }
        }
    }
}

private struct AssistantPage: Identifiable {
    let id = UUID()
    let url: URL
}
private struct AssistantBrowser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let view = SFSafariViewController(url: url)
        view.dismissButtonStyle = .close
        return view
    }
    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}
struct AstraAssistantView: View {
    let accent: Color
    var noteText = ""
    @State private var prompt = ""
    @State private var action = "Поясни тему простими словами"
    @State private var page: AssistantPage?
    @State private var copied = false
    private let templates = ["Поясни тему простими словами", "Зроби короткий конспект", "Створи питання для самоперевірки", "Допоможи розібрати завдання крок за кроком"]
    private func launch(_ address: String, copy: Bool) {
        guard let url = URL(string: address) else { return }
        if copy {
            UIPasteboard.general.string = [action, prompt, noteText].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n\n")
            copied = true
        }
        page = AssistantPage(url: url)
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("ШІ-помічник").font(.largeTitle.bold())
                        Text("Навчання · пояснення · конспекти").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "sparkles").font(.largeTitle).foregroundStyle(accent)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Підготувати запит").font(.headline)
                    Picker("Шаблон", selection: $action) { ForEach(templates, id: \.self) { Text($0).tag($0) } }.pickerStyle(.menu)
                    TextField("Тема або ваше запитання", text: $prompt, axis: .vertical)
                        .lineLimit(3...7).padding(12).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                    if !noteText.isEmpty { Label("До запиту можна додати текст нотатки", systemImage: "note.text").font(.caption).foregroundStyle(accent) }
                    Button {
                        UIPasteboard.general.string = [action, prompt, noteText].filter { !$0.isEmpty }.joined(separator: "\n\n")
                        copied = true
                    } label: { Label("Копіювати запит", systemImage: "doc.on.doc").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                    if copied { Text("Запит скопійовано. Вставте його у чат самостійно.").font(.caption).foregroundStyle(accent) }
                }.padding(18).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
                VStack(alignment: .leading, spacing: 12) {
                    Button { launch("https://gemini.google.com/", copy: false) } label: { service("Google Gemini", "Відкрити офіційний чат", icon: "sparkle") }
                        .buttonStyle(.plain)
                    Divider()
                    Button { launch("https://chatgpt.com/", copy: false) } label: { service("ChatGPT", "Відкрити офіційний чат", icon: "bubble.left.and.bubble.right") }
                        .buttonStyle(.plain)
                }.padding(18).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
                Text("Це офіційні веб-версії сервісів у вікні Astra, а не окремий API. Доступ, безкоштовні ліміти та вхід визначає сервіс. Нотатки не надсилаються автоматично: ви вирішуєте, який текст вставити.").font(.footnote).foregroundStyle(.secondary)
            }.padding(18).frame(maxWidth: 760).frame(maxWidth: .infinity)
        }.tint(accent)
        .fullScreenCover(item: $page) { item in AssistantBrowser(url: item.url).ignoresSafeArea() }
    }
    private func service(_ title: String, _ subtitle: String, icon: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title2).foregroundStyle(accent).frame(width: 42, height: 42)
                .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline).foregroundStyle(.white)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "arrow.up.right").foregroundStyle(accent)
        }.contentShape(Rectangle())
    }
}
