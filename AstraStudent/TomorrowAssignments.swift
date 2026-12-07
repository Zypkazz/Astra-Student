import SwiftUI
import WebKit

struct TomorrowAssignments: View {
    let tomorrow: Date
    let openClassroom: () -> Void
    @State private var rows: [Assignment] = []
    @State private var loaded = false
    @State private var refresh = UUID()
    private struct Assignment: Codable, Identifiable {
        let title: String
        let url: String
        var id: String { url }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Завдання на завтра").font(.headline)
                Spacer()
                Button { loaded = false; rows = []; refresh = UUID() } label: {
                    Image(systemName: "arrow.clockwise")
                }.accessibilityLabel("Оновити завдання")
            }
            if !rows.isEmpty {
                ForEach(rows) { row in
                    if let url = URL(string: row.url) {
                        Link(destination: url) {
                            HStack {
                                Image(systemName: "checklist")
                                Text(row.title).lineLimit(2)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption)
                            }.font(.subheadline).foregroundStyle(.white)
                        }
                    }
                }
            } else if loaded {
                Text("Не вдалося підтвердити завдання на завтра. Перевірте список у Classroom.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                ProgressView("Перевіряємо завдання…").font(.caption)
            }
            Button("Відкрити Classroom", action: openClassroom)
                .font(.footnote.weight(.semibold))
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.12)))
        .background(alignment: .topLeading) {
            if !loaded {
                AssignmentLoader(tomorrow: tomorrow) { json in
                    if let data = json.data(using: .utf8),
                       let decoded = try? JSONDecoder().decode([Assignment].self, from: data) {
                        rows = decoded.filter { $0.url.hasPrefix("https://classroom.google.com/") }
                    }
                    loaded = true
                }.id(refresh).frame(width: 350, height: 580).opacity(0.01)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}

private struct AssignmentLoader: UIViewRepresentable {
    let tomorrow: Date
    let completion: (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(tomorrow: tomorrow, completion: completion) }
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = context.coordinator
        web.load(URLRequest(url: URL(string: "https://classroom.google.com/u/0/a/not-turned-in/all")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
        context.coordinator.timeout = DispatchWorkItem { [weak coordinator = context.coordinator] in coordinator?.finish("[]") }
        if let timeout = context.coordinator.timeout { DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: timeout) }
        return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.finished = true
        coordinator.timeout?.cancel()
        uiView.stopLoading()
        uiView.navigationDelegate = nil
    }
    final class Coordinator: NSObject, WKNavigationDelegate {
        let tomorrow: Date
        let completion: (String) -> Void
        var finished = false
        var timeout: DispatchWorkItem?
        init(tomorrow: Date, completion: @escaping (String) -> Void) { self.tomorrow = tomorrow; self.completion = completion }
        func finish(_ json: String) {
            guard !finished else { return }
            finished = true
            timeout?.cancel()
            completion(json)
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard webView.url?.host == "classroom.google.com" else { finish("[]"); return }
            extract(webView, attempts: 5)
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish("[]") }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish("[]") }
        func extract(_ web: WKWebView, attempts: Int) {
            guard !finished else { return }
            let formatter = DateFormatter()
            formatter.timeZone = TimeZone(identifier: "Europe/Kyiv")
            var dateForms = [String]()
            for locale in ["uk_UA", "ru_RU", "en_US", "en_GB"] {
                formatter.locale = Locale(identifier: locale)
                for format in ["d MMM", "d MMMM", "MMM d", "MMMM d", "dd.MM.yyyy", "d.M.yyyy"] {
                    formatter.dateFormat = format
                    dateForms.append(formatter.string(from: tomorrow).lowercased())
                }
            }
            let data = (try? JSONEncoder().encode(dateForms)) ?? Data("[]".utf8)
            let forms = String(data: data, encoding: .utf8) ?? "[]"
            let js = #"""
            (() => {
                if (location.hostname !== 'classroom.google.com' || !location.pathname.includes('/not-turned-in/')) return '[]';
                const forms = \#(forms);
                const normalize = s => s.toLowerCase().replace(/\./g,'').replace(/\s+/g,' ').trim();
                const isDate = s => {
                    const text=normalize(s);
                    if (/(^|\s)(завтра|tomorrow)(\s|,|$)/i.test(text)) return true;
                    return forms.some(f => {
                        const n=normalize(f);
                        const i=text.indexOf(n);
                        return i>=0 && !/\d/.test(text[i-1]||'') && !/\d/.test(text[i+n.length]||'');
                    });
                };
                const out=[], seen=new Set();
                for (const a of document.querySelectorAll('a[href*="/a/"]')) {
                    const url=new URL(a.href,location.href);
                    if(url.hostname!==location.hostname || !/\/c\/[^/]+\/a\/[^/]+/.test(url.pathname)) continue;
                    const title=(a.innerText||a.getAttribute('aria-label')||'').trim();
                    if(!title || title.length>300 || seen.has(url.href)) continue;
                    for(let el=a;el && el!==document.body;el=el.parentElement){
                        const text=el.innerText||'';
                        if(text.length>700) break;
                        const links=new Set(Array.from(el.querySelectorAll('a[href*="/a/"]')).map(x=>x.href).filter(h=>/\/c\/[^/]+\/a\/[^/]+/.test(h)));
                        if(links.size>1) break;
                        if(isDate(text) && text!==title){
                            seen.add(url.href);out.push({title,url:url.href});break;
                        }
                    }
                }
                return JSON.stringify(out);
            })()
            """#
            web.evaluateJavaScript(js) { [weak self, weak web] value, _ in
                guard let self, !self.finished else { return }
                let json = value as? String ?? "[]"
                if json != "[]" || attempts == 0 { self.finish(json) }
                else if let web {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self, weak web] in
                        if let web { self?.extract(web, attempts: attempts - 1) }
                    }
                } else { self.finish("[]") }
            }
        }
    }
}
