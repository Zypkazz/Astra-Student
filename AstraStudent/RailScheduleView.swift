import SwiftUI
import WebKit

struct RailScheduleView: View {
    let from: String
    let to: String
    @State private var trips: [RailTrip] = []
    @State private var loading = true
    @State private var source = ""
    @State private var fetchedAt: Date?
    @State private var cached = false
    @State private var errorText = ""
    @State private var retry = UUID()
    @State private var sourceSheet = false

    private struct Snapshot: Codable {
        let trips: [RailTrip]
        let date: Date
        let source: String
    }

    private func slug(_ s: String) -> String {
        switch s {
        case "kyiv-pas-prymiskyi": return "kyiv-pas%28prymiskyi%29"
        case "kyiv-pas-pivnichna": return "kyiv-pas%28pivnichna%29"
        default: return s
        }
    }
    private var primary: URL {
        URL(string: "https://poizdato.net/rozklad-poizdiv/\(slug(from))--\(slug(to))/elektrychky/")!
    }
    private var secondary: URL {
        URL(string: "https://reiky.app/stations/\(from)/\(to)")!
    }
    private var cacheKey: String { "rail.v06." + from + "." + to }
    private var sourceURL: URL { source == "Reiky" ? secondary : primary }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !trips.isEmpty {
                if cached {
                    Label("Збережений розклад — перевірте актуальність", systemImage: "clock.arrow.circlepath")
                        .font(.caption).foregroundStyle(.orange)
                } else {
                    Label("Розклад завантажено", systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let fetchedAt {
                    Text("Дані: \(source) · \(fetchedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                ScrollView {
                    LazyVStack(spacing: 10) {
                        Text("Загальний розклад. Деякі рейси курсують не щодня.")
                            .font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(trips) { trip in
                            VStack(alignment: .leading, spacing: 9) {
                                HStack {
                                    Text(trip.departure).font(.title2.bold().monospacedDigit())
                                    Spacer()
                                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                                    Text(trip.duration).font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Text(trip.arrival).font(.title2.bold().monospacedDigit())
                                }
                                Text(trip.service).font(.subheadline)
                                if !trip.days.isEmpty {
                                    Text(trip.days).font(.caption).foregroundStyle(.secondary)
                                }
                            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                        }
                    }.padding(.vertical, 4)
                }
            } else if loading {
                ProgressView("Завантаження розкладу…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "tram").font(.largeTitle)
                    Text("Не вдалося завантажити рейси").font(.headline)
                    Text(errorText).font(.footnote).foregroundStyle(.secondary)
                    Button { retry = UUID() } label: {
                        Label("Повторити", systemImage: "arrow.clockwise")
                            .foregroundStyle(.black).padding(10)
                            .background(.white, in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain)
                    Button("Відкрити розклад у застосунку") { sourceSheet = true }
                        .buttonStyle(.bordered)
                    Link("Інший сайт розкладу", destination: secondary)
                }.multilineTextAlignment(.center).padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Button("Джерело") { sourceSheet = true }
                Spacer()
                if loading && !trips.isEmpty { ProgressView().controlSize(.small) }
                Button { retry = UUID() } label: {
                    Label("Оновити", systemImage: "arrow.clockwise")
                }.disabled(loading)
            }.font(.caption).padding(.vertical, 6)
        }
        .task(id: retry) { await load() }
        .sheet(isPresented: $sourceSheet) {
            VStack {
                HStack {
                    Text("Розклад").font(.headline)
                    Spacer()
                    Link(destination: sourceURL) { Image(systemName: "safari") }
                    Button("Готово") { sourceSheet = false }
                }.padding()
                RailSourceWeb(url: sourceURL)
            }.presentationDragIndicator(.visible)
        }
    }
    @MainActor
    private func load() async {
        loading = true
        errorText = ""
        if let data = UserDefaults.standard.data(forKey: cacheKey),
           let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
           !snapshot.trips.isEmpty {
            trips = snapshot.trips; source = snapshot.source; fetchedAt = snapshot.date; cached = true
        }
        let providers = [("Poizdato",primary), ("Reiky",secondary)]
        var errors: [String] = []
        for (name,url) in providers {
            do {
                var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
                request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
                request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
                request.setValue("uk-UA,uk;q=0.9,en;q=0.5", forHTTPHeaderField: "Accept-Language")
                let (data,response) = try await URLSession.shared.data(for: request)
                guard !Task.isCancelled else { return }
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    errors.append(name + ": HTTP " + String((response as? HTTPURLResponse)?.statusCode ?? 0)); continue
                }
                guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1251) else {
                    errors.append(name + ": кодування"); continue
                }
                let rows = await Task.detached(priority: .userInitiated) { RailHTML.parse(html) }.value
                guard !Task.isCancelled else { return }
                guard !rows.isEmpty else { errors.append(name + ": таблицю не знайдено"); continue }
                let snapshot = Snapshot(trips: rows, date: Date(), source: name)
                trips = rows; source = name; fetchedAt = snapshot.date; cached = false
                if let encoded = try? JSONEncoder().encode(snapshot) { UserDefaults.standard.set(encoded, forKey: cacheKey) }
                loading = false
                return
            } catch {
                guard !Task.isCancelled else { return }
                errors.append(name + ": помилка мережі (" + String((error as NSError).code) + ")")
            }
        }
        guard !Task.isCancelled else { return }
        errorText = errors.joined(separator: "\n")
        loading = false
    }
}

private struct RailSourceWeb: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.load(URLRequest(url: url))
        return view
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
