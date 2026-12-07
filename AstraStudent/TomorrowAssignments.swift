import SwiftUI
import WebKit

struct TomorrowAssignments: View {
    let tomorrow: Date
    let todoAddress: String
    let accent: Color
    let glass: Bool
    let openClassroom: (String) -> Void
    @State private var rows: [Assignment] = []
    @State private var loaded = false
    @State private var status = "loading"
    @State private var refresh = UUID()
    @Environment(\.scenePhase) private var scenePhase
    @State private var lastUpdated: Date?
    @State private var details = ""
    private struct Assignment: Codable, Identifiable {
        let title: String
        let url: String
        let due: String
        var id: String { url.isEmpty ? title + "|" + due : url }
    }
    private struct Result: Decodable {
        let status: String
        let rows: [Assignment]
        let detail: String?
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Завдання на завтра", systemImage: "calendar.badge.clock").font(.headline).foregroundStyle(accent)
                Spacer()
                Button { loaded = false; rows = []; refresh = UUID() } label: {
                    Image(systemName: "arrow.clockwise")
                }.accessibilityLabel("Оновити завдання")
            }
            if !rows.isEmpty {
                ForEach(rows) { row in
                    Button { openClassroom(row.url.isEmpty ? todoAddress : row.url) } label: {
                            HStack {
                                Image(systemName: "checklist")
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(row.title).lineLimit(3)
                                    Text(row.due).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption)
                            }.font(.subheadline).foregroundStyle(.white)
                        }.padding(.vertical, 6).buttonStyle(.plain)
                }
            } else if loaded {
                Text(status == "empty" ? "На завтра немає призначених завдань у перевіреному списку." : status == "login" ? "Увійдіть у Classroom та оновіть список." : "Не вдалося прочитати список. Відкрийте Classroom та перевірте терміни.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                ProgressView("Перевіряємо завдання…").font(.caption)
            }
            HStack {
                Button { openClassroom(todoAddress) } label: { Label("Відкрити список", systemImage: "arrow.up.right") }
                    .font(.footnote.weight(.semibold)).foregroundStyle(accent)
                Spacer()
                if let lastUpdated { Text(lastUpdated, style: .time).font(.caption2).foregroundStyle(.secondary) }
            }
            if loaded && !details.isEmpty && rows.isEmpty && status != "empty" {
                Text(details).font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background { RoundedRectangle(cornerRadius: 24).fill(glass ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(Color.black.opacity(0.82))) }
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.12)))
        .background(alignment: .topLeading) {
            if !loaded {
                AssignmentLoader(tomorrow: tomorrow, address: todoAddress) { json in
                    if let data = json.data(using: .utf8),
                       let decoded = try? JSONDecoder().decode(Result.self, from: data) {
                        rows = decoded.rows
                        status = decoded.status
                        details = decoded.detail ?? ""
                    } else { status = "error" }
                    lastUpdated = Date()
                    loaded = true
                }.id(refresh).frame(width: 350, height: 580).opacity(0.01)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .onChange(of: todoAddress) { _, _ in loaded = false; rows = []; refresh = UUID() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { loaded = false; refresh = UUID() }
        }
    }
}

private struct AssignmentLoader: UIViewRepresentable {
    let tomorrow: Date
    let address: String
    let completion: (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(tomorrow: tomorrow, completion: completion) }
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        configuration.websiteDataStore = .default()
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = context.coordinator
        web.load(URLRequest(url: URL(string: address) ?? URL(string: "https://classroom.google.com/u/0/a/not-turned-in/all")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25))
        context.coordinator.timeout = DispatchWorkItem { [weak coordinator = context.coordinator] in coordinator?.finish("[]") }
        if let timeout = context.coordinator.timeout { DispatchQueue.main.asyncAfter(deadline: .now() + 45, execute: timeout) }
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
            guard webView.url?.host == "classroom.google.com" else { finish(#"{"status":"login","rows":[],"detail":"Google: потрібен вхід"}"#); return }
            if let url = webView.url, !url.path.contains("/not-turned-in/") && !url.path.contains("/assigned") && !url.path.contains("/todo") {
                webView.evaluateJavaScript(#"Array.from(document.querySelectorAll('a[href]')).map(a=>a.href).find(h=>h.includes('/not-turned-in/')||h.includes('/assigned')) || ''"#) { [weak self, weak webView] value, _ in
                    guard let self, let webView, !self.finished else { return }
                    if let value = value as? String, let next = URL(string: value), next.host == "classroom.google.com", next != url { webView.load(URLRequest(url: next)) }
                    else { self.extract(webView, attempts: 20) }
                }; return
            }
            extract(webView, attempts: 20)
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
                for format in ["d MMM", "d MMMM", "MMM d", "MMMM d", "dd.MM.yyyy", "d.M.yyyy", "dd.MM", "d.M", "yyyy-MM-dd", "M/d/yyyy", "M/d", "d/M/yyyy"] {
                    formatter.dateFormat = format
                    dateForms.append(formatter.string(from: tomorrow).lowercased())
                }
            }
            var weekdays = [String]()
            for locale in ["uk_UA", "ru_RU", "en_US"] {
                formatter.locale = Locale(identifier: locale)
                for format in ["EEEE", "EEE"] {
                    formatter.dateFormat = format
                    weekdays.append(formatter.string(from: tomorrow).lowercased())
                }
            }
            let weekdayJSON = String(data: (try? JSONEncoder().encode(weekdays)) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"
            let data = (try? JSONEncoder().encode(dateForms)) ?? Data("[]".utf8)
            let forms = String(data: data, encoding: .utf8) ?? "[]"
            let js = #"""
            (() => {
                const result=(status,rows=[],detail="")=>JSON.stringify({status,rows,detail});
                if(location.hostname!=='classroom.google.com') return result('login');
                if(!/\/(not-turned-in|assigned|todo)(\/|$)/.test(location.pathname)) return result('pending',[],'Сторінка списку не відкрилась');
                const forms=\#(forms), weekdays=\#(weekdayJSON);
                const norm=s=>String(s||'').toLowerCase().replace(/[’‘ʼ]/g,"'").replace(/\.(?=\s|$)/g,'').replace(/\s+/g,' ').trim();
                const matchToken=(text,token)=>{
                    const t=norm(text), n=norm(token), i=t.indexOf(n);
                    return i>=0 && !/[\p{L}\d]/u.test(t[i-1]||'') && !/[\p{L}\d]/u.test(t[i+n.length]||'');
                };
                const absolute=s=>forms.some(f=>matchToken(s,f)) || /(?:^|\s)(завтра|tomorrow)(?:\s|,|$)/i.test(norm(s));
                const weekday=s=>weekdays.some(f=>matchToken(s,f));
                const currentWeek=/this week|цього тижня|цей тиждень|на цьому тижні|на этой неделе|эта неделя/i;
                const nextWeek=/next week|наступного тижня|наступний тиждень|на следующей неделе|следующая неделя/i;
                const heading=/this week|next week|later|no due date|цього тижня|цей тиждень|наступн|пізніше|без терміну|без строку|эт[аой] недел|следующ|позже|без срока/i;
                // Expand only assignment date sections, not unrelated menus.
                for(const el of document.querySelectorAll('[aria-expanded="false"]')){
                    if(heading.test(el.innerText||el.getAttribute('aria-label')||'')){
                        if(!el.dataset.astraOpened){el.dataset.astraOpened='1';el.click();}
                    }
                }
                const urlOf=el=>{
                    const raw=el.getAttribute('href')||el.getAttribute('data-href')||el.getAttribute('data-url')||el.querySelector('a[href*="/a/"]')?.href||'';
                    if(!raw)return '';
                    try{const u=new URL(raw,location.href);return u.hostname==='classroom.google.com'&&/\/c\/[^/]+\/a\/[^/]+/.test(u.pathname)?u.href:'';}catch(_){return '';}
                };
                const lineList=el=>[...(el.innerText||'').split(/\n+/),...Array.from(el.querySelectorAll('time[datetime],[aria-label],[title]')).flatMap(n=>[n.getAttribute('datetime'),n.getAttribute('aria-label'),n.getAttribute('title')])].filter(Boolean).map(s=>s.trim()).filter(Boolean);
                const dueLike=s=>absolute(s)||weekday(s);
                const out=[],seen=new Set();
                const candidates=Array.from(document.querySelectorAll('a[href], [data-href], [data-url], [role="link"], [role="listitem"], [role="row"], [jsaction*="click"], [tabindex="0"]'));
                for(const el of candidates){
                    if(!(el instanceof HTMLElement)||!el.getClientRects().length)continue;
                    const url=urlOf(el);
                    if(!url && !el.matches('[role="link"],[role="listitem"],[role="row"],[jsaction*="click"],[tabindex="0"]'))continue;
                    let title=(el.getAttribute('aria-label')||lineList(el)[0]||'').trim();
                    if(!title||title.length>250||heading.test(title)||dueLike(title))continue;
                    for(let row=el;row&&row!==document.body;row=row.parentElement){
                        const lines=lineList(row);
                        if((row.innerText||'').length>700)break;
                        const urls=new Set([...row.querySelectorAll('a[href],[data-href],[data-url]')].map(urlOf).filter(Boolean));
                        if(urls.size>1)break;
                        let due=lines.find(l=>l!==title&&absolute(l)&&l.length<100);
                        if(!due){
                            // Weekday-only due dates are accepted only inside a recognized week section.
                            let section='';
                            for(let p=row;p&&p!==document.body;p=p.parentElement){
                                const head=p.querySelector('[aria-expanded],h2,h3,[role="heading"]');
                                const t=head?.innerText||'';
                                if(currentWeek.test(t)||nextWeek.test(t)){section=t;break;}
                            }
                            const today=new Date();
                            const kyivDay=new Intl.DateTimeFormat('en-US',{weekday:'short',timeZone:'Europe/Kyiv'}).format(today);
                            const expected=kyivDay==='Sun'?nextWeek:currentWeek;
                            if(expected.test(section))due=lines.find(l=>l!==title&&weekday(l)&&l.length<85);
                        }
                        if(due){
                            const key=url||title+'|'+due;
                            if(!seen.has(key)){seen.add(key);out.push({title,url,due});}
                            break;
                        }
                    }
                }
                if(out.length)return result('ok',out.slice(0,40));
                const text=(document.body?.innerText||'').trim();
                if(/no assignments|no work assigned|nothing to do|немає завдань|немає призначених завдань|нет заданий/i.test(text)&&!document.querySelector('[aria-busy="true"]'))return result('empty');
                return result('pending',[], 'Список: '+candidates.length+' елементів; збігів дати: 0');
            })()
            """#
            web.evaluateJavaScript(js) { [weak self, weak web] value, _ in
                guard let self, !self.finished else { return }
                let json = value as? String ?? #"{"status":"error","rows":[],"detail":"Помилка читання сторінки"}"#
                if (json.contains(#""status":"ok""#) || json.contains(#""status":"empty""#) || json.contains(#""status":"login""#)) || attempts == 0 { self.finish(json) }
                else if let web {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self, weak web] in
                        if let web { self?.extract(web, attempts: attempts - 1) }
                    }
                } else { self.finish("[]") }
            }
        }
    }
}
