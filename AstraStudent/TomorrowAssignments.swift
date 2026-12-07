import SwiftUI
import WebKit

struct TomorrowAssignments: View {
    let tomorrow: Date
    let openClassroom: () -> Void
    @State private var rows: [Assignment] = []
    @State private var loaded = false
    @State private var status = "loading"
    @State private var refresh = UUID()
    private struct Assignment: Codable, Identifiable {
        let title: String
        let url: String
        let due: String
        var id: String { url.isEmpty ? title + "|" + due : url }
    }
    private struct Result: Decodable {
        let status: String
        let rows: [Assignment]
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
                    Button(action: openClassroom) {
                            HStack {
                                Image(systemName: "checklist")
                                Text(row.title).lineLimit(2)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption)
                            }.font(.subheadline).foregroundStyle(.white)
                        }.buttonStyle(.plain)
                }
            } else if loaded {
                Text(status == "empty" ? "На завтра немає призначених завдань у перевіреному списку." : status == "login" ? "Увійдіть у Classroom та оновіть список." : "Не вдалося прочитати список. Відкрийте Classroom та перевірте терміни.")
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
                       let decoded = try? JSONDecoder().decode(Result.self, from: data) {
                        rows = decoded.rows
                        status = decoded.status
                    } else { status = "error" }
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
        web.load(URLRequest(url: URL(string: "https://classroom.google.com/a/not-turned-in/all")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
        context.coordinator.timeout = DispatchWorkItem { [weak coordinator = context.coordinator] in coordinator?.finish("[]") }
        if let timeout = context.coordinator.timeout { DispatchQueue.main.asyncAfter(deadline: .now() + 35, execute: timeout) }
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
            guard webView.url?.host == "classroom.google.com" else { finish(#"{"status":"login","rows":[]}"#); return }
            extract(webView, attempts: 12)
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
                const result=(status,rows=[])=>JSON.stringify({status,rows});
                if(location.hostname!=='classroom.google.com'||!location.pathname.includes('/not-turned-in/')) return result('error');
                const forms=\#(forms), weekdays=\#(weekdayJSON);
                const norm=s=>String(s||'').toLowerCase().replace(/\./g,'').replace(/\s+/g,' ').trim();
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
                    const raw=el.getAttribute('href')||el.getAttribute('data-href')||el.getAttribute('data-url')||'';
                    if(!raw)return '';
                    try{const u=new URL(raw,location.href);return u.hostname==='classroom.google.com'&&/\/c\/[^/]+\/a\/[^/]+/.test(u.pathname)?u.href:'';}catch(_){return '';}
                };
                const lineList=el=>(el.innerText||'').split(/\n+/).map(s=>s.trim()).filter(Boolean);
                const dueLike=s=>absolute(s)||weekday(s);
                const out=[],seen=new Set();
                const candidates=Array.from(document.querySelectorAll('a[href], [data-href], [data-url], [role="link"], [role="listitem"], [role="row"]'));
                for(const el of candidates){
                    if(!(el instanceof HTMLElement)||!el.getClientRects().length)continue;
                    const url=urlOf(el);
                    if(!url && !el.matches('[role="link"],[role="listitem"],[role="row"]'))continue;
                    let title=(el.getAttribute('aria-label')||lineList(el)[0]||'').trim();
                    if(!title||title.length>250||heading.test(title)||dueLike(title))continue;
                    for(let row=el;row&&row!==document.body;row=row.parentElement){
                        const lines=lineList(row);
                        if(lines.length>10 || (row.innerText||'').length>500)break;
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
                if(out.length)return result('ok',out);
                const text=(document.body?.innerText||'').trim();
                if(/no assignments|no work assigned|nothing to do|немає завдань|немає призначених завдань|нет заданий/i.test(text)&&!document.querySelector('[aria-busy="true"]'))return result('empty');
                return result('pending');
            })()
            """#
            web.evaluateJavaScript(js) { [weak self, weak web] value, _ in
                guard let self, !self.finished else { return }
                let json = value as? String ?? "[]"
                if (json.contains(#""status":"ok""#) || json.contains(#""status":"empty""#)) || attempts == 0 { self.finish(json) }
                else if let web {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self, weak web] in
                        if let web { self?.extract(web, attempts: attempts - 1) }
                    }
                } else { self.finish("[]") }
            }
        }
    }
}
