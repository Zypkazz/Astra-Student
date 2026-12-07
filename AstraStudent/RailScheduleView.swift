import SwiftUI
import WebKit

private struct RailTrip: Identifiable, Decodable {
    let id: String
    let departure: String
    let arrival: String
    let duration: String
    let service: String
    let days: String
}

struct RailScheduleView: View {
    let from: String
    let to: String
    @State private var trips: [RailTrip] = []
    @State private var phase = 0
    @State private var retry = UUID()
    @State private var showSource = false

    private func slug(_ station: String) -> String {
        switch station {
        case "kyiv-pas-prymiskyi": return "kyiv-pas%28prymiskyi%29"
        case "kyiv-pas-pivnichna": return "kyiv-pas%28pivnichna%29"
        default: return station
        }
    }
    private var url: URL {
        URL(string: "https://poizdato.net/rozklad-poizdiv/\(slug(from))--\(slug(to))/elektrychky/")!
    }
    private var backupURL: URL {
        URL(string: "https://railukraine.com/uk/rozklad-elektrychok/\(from)/\(to)")!
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if phase == 0 {
                ProgressView("Завантаження розкладу…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if phase == 2 {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.arrow.trianglehead.counterclockwise.rotate.90")
                        .font(.largeTitle)
                    Text("Не вдалося отримати таблицю рейсів").font(.headline)
                    Text("Перевірте інтернет або відкрийте розклад у джерелі. Це не означає, що рейсів немає.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Повторити") { phase = 0; trips = []; retry = UUID() }
                        .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                    Link("Альтернативний розклад", destination: backupURL)
                }.multilineTextAlignment(.center).padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        Text("Загальний розклад · можливі рейси не щодня. Уточнюйте дату у джерелі.")
                            .font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(trips) { trip in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(trip.departure).font(.title2.bold().monospacedDigit())
                                    Spacer()
                                    Text(trip.duration).font(.caption).foregroundStyle(.secondary)
                                    Image(systemName: "arrow.right").font(.caption)
                                    Spacer()
                                    Text(trip.arrival).font(.title2.bold().monospacedDigit())
                                }
                                Text(trip.service).font(.subheadline)
                                if !trip.days.isEmpty {
                                    Text(trip.days).font(.caption).foregroundStyle(.secondary)
                                }
                            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
                        }
                    }.padding(.vertical, 4)
                }
            }
            HStack {
                Button("Джерело") { showSource = true }
                Spacer()
                Link("Інший розклад", destination: backupURL)
            }.font(.caption).padding(.vertical, 6)
        }
        .background(alignment: .topLeading) {
            if phase == 0 {
                RailTableLoader(url: url) { rows in
                    trips = rows
                    phase = rows.isEmpty ? 2 : 1
                }.id(retry).frame(width: 350, height: 600).opacity(0.01).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .sheet(isPresented: $showSource) {
            VStack {
                HStack {
                    Text("Poizdato").font(.headline)
                    Spacer()
                    Link(destination: url) { Image(systemName: "safari") }
                    Button("Готово") { showSource = false }
                }.padding()
                RailSourceWeb(url: url)
            }.presentationDragIndicator(.visible)
        }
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

private struct RailTableLoader: UIViewRepresentable {
    let url: URL
    let completion: ([RailTrip]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
        context.coordinator.startTimeout()
        return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.cancel()
        uiView.stopLoading()
        uiView.navigationDelegate = nil
    }
    final class Coordinator: NSObject, WKNavigationDelegate {
        let completion: ([RailTrip]) -> Void
        private var finished = false
        private var timeout: DispatchWorkItem?
        init(completion: @escaping ([RailTrip]) -> Void) { self.completion = completion }
        func startTimeout() {
            let item = DispatchWorkItem { [weak self] in self?.finish([]) }
            timeout = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 25, execute: item)
        }
        func cancel() { finished = true; timeout?.cancel() }
        func finish(_ rows: [RailTrip]) {
            guard !finished else { return }
            finished = true
            timeout?.cancel()
            completion(rows)
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            extract(webView, attempts: 5)
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish([]) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish([]) }
        func extract(_ web: WKWebView, attempts: Int) {
            guard !finished else { return }
            let js = #"""
            (() => {
                const result = [], seen = new Set();
                const time = text => {
                    const m = text.match(/\b([01]?\d|2[0-3])[.:]([0-5]\d)\b/);
                    return m ? m[1].padStart(2,'0') + ':' + m[2] : null;
                };
                for (const table of document.querySelectorAll('table')) {
                    const rows = Array.from(table.rows);
                    const h = rows.findIndex(row => /відправлення/i.test(row.textContent) && /прибуття/i.test(row.textContent) && /номер/i.test(row.textContent));
                    if (h < 0) continue;
                    const headers = Array.from(rows[h].cells).map(c => c.textContent.toLowerCase().trim());
                    const dep = headers.findIndex(t=>t.includes('відправлення'));
                    const arr = headers.findIndex(t=>t.includes('прибуття'));
                    const num = headers.findIndex(t=>t.includes('номер'));
                    const route = headers.findIndex(t=>t.includes('маршрут'));
                    const dur = headers.findIndex(t=>t.includes('дорозі'));
                    const days = headers.findIndex(t=>t.includes('графік'));
                    for (const tr of rows.slice(h+1)) {
                        const cells = Array.from(tr.cells);
                        const val = i => i >= 0 && cells[i] ? (cells[i].innerText || cells[i].textContent || '').trim() : '';
                        const a = time(val(dep)), b = time(val(arr)), number = val(num);
                        if (!a || !b || !/\d{3,}/.test(number)) continue;
                        const id = [a,b,number].join('|');
                        if (seen.has(id)) continue;
                        seen.add(id);
                        const notes = days >= 0 && cells[days] ? Array.from(cells[days].querySelectorAll('[title],img[alt]')).map(e=>e.title||e.alt).filter(Boolean).join(' · ') : '';
                        result.push({id,departure:a,arrival:b,duration:val(dur),service:[number,val(route)].filter(Boolean).join(' · '),days:[val(days),notes].filter(Boolean).join(' · ')});
                    }
                }
                return JSON.stringify(result);
            })()
            """#
            web.evaluateJavaScript(js) { [weak self, weak web] value, _ in
                guard let self, !self.finished else { return }
                if let json = value as? String, let data = json.data(using: .utf8),
                   let rows = try? JSONDecoder().decode([RailTrip].self, from: data), !rows.isEmpty {
                    self.finish(rows.sorted { $0.departure < $1.departure })
                } else if attempts > 0, let web {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self, weak web] in
                        if let web { self?.extract(web, attempts: attempts - 1) }
                    }
                } else { self.finish([]) }
            }
        }
    }
}
