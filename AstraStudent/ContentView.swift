import SwiftUI
import WebKit
import UIKit
import PhotosUI

struct RailStation: Identifiable {
    let id: String
    let name: String
    static let all: [RailStation] = [
        .init(id: "kyiv-pas-prymiskyi", name: "Київ-Пас. (Приміський)"),
        .init(id: "kyiv-pas-pivnichna", name: "Київ-Пас. (Північна)"),
        .init(id: "karavaievi-dachi", name: "Караваєві Дачі"),
        .init(id: "kyiv-volynskyi", name: "Київ-Волинський"),
        .init(id: "borshchahivka", name: "Борщагівка"),
        .init(id: "sviatoshyn", name: "Святошин"),
        .init(id: "novobilychi", name: "Новобіличі"),
        .init(id: "bilychi", name: "Біличі"),
        .init(id: "irpin", name: "Ірпінь"),
        .init(id: "lisova-bucha", name: "Лісова Буча"),
        .init(id: "bucha", name: "Буча")
    ]
}
private var kyivCalendar: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Kyiv") ?? .current
    c.locale = Locale(identifier: "uk_UA")
    return c
}
private func kyivDate(_ date: Date, pattern: String) -> String {
    let f = DateFormatter()
    f.calendar = kyivCalendar
    f.timeZone = kyivCalendar.timeZone
    f.locale = Locale(identifier: "uk_UA")
    f.dateFormat = pattern
    return f.string(from: date)
}

private enum Screen: String, CaseIterable {
    case home = "Головна", university = "Пари", partTime = "Заочне", trains = "Потяги", classroom = "Класи", settings = "Налаштування"
    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .university: return "calendar"
        case .partTime: return "calendar.badge.clock"
        case .trains: return "tram.fill"
        case .classroom: return "books.vertical.fill"
        case .settings: return "gearshape"
        }
    }
}
struct ContentView: View {
    @State private var screen: Screen = .home
    @AppStorage("panelOpacity") private var opacity = 0.65
    @AppStorage("backgroundDim") private var dim = 0.35
    @AppStorage("backgroundBlur") private var blur = 0.0
    @AppStorage("railFrom") private var railFrom = "bucha"
    @AppStorage("railTo") private var railTo = "sviatoshyn"
    @State private var railRefresh = UUID()
    @Environment(\.scenePhase) private var scenePhase
    @State private var photo: PhotosPickerItem?
    @State private var wallpaper: UIImage?
    private var wallpaperURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("wallpaper.jpg")
    }
    var body: some View {
        ZStack {
            GeometryReader { g in
                ZStack {
                    LinearGradient(colors: [.init(red: 0.23, green: 0.25, blue: 0.29), .black], startPoint: .topTrailing, endPoint: .bottomLeading)
                    if let wallpaper {
                        Image(uiImage: wallpaper).resizable().scaledToFill().frame(width:g.size.width,height:g.size.height).clipped().blur(radius:blur)
                    }
                    Color.black.opacity(dim)
                }
            }.ignoresSafeArea()
            VStack(spacing: 10) {
                Group {
                    switch screen {
                    case .home: home
                    case .university: browser("Розклад занять", "https://shedulem.e-u.edu.ua/", universityStyle: true)
                    case .partTime: browser("Заочне навчання", "https://eu-part-time-study.netlify.app/?v=5")
                    case .trains: trains
                    case .classroom: browser("Google Classroom", "https://classroom.google.com/", classroom: true)
                    case .settings: settings
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
                HStack(spacing:0) {
                    ForEach(Screen.allCases,id: \.self) { s in
                        Button { withAnimation(.easeInOut(duration:0.18)) { screen = s } } label: {
                            VStack(spacing:5) {
                                Image(systemName:s.icon).font(.system(size:18))
                                Text(s == .settings ? "Опції" : s.rawValue).font(.system(size:9)).lineLimit(1).minimumScaleFactor(0.7)
                            }.frame(maxWidth:.infinity).foregroundStyle(screen == s ? .white : .white.opacity(0.45))
                        }.buttonStyle(.plain)
                    }
                }.padding(.vertical,14).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:26)).padding(.horizontal,12)
            }.padding(.bottom,4)
        }.tint(.white)
        .task { wallpaper = UIImage(contentsOfFile: wallpaperURL.path) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { railRefresh = UUID() }
        }
        .onChange(of:photo) { _, item in
            Task {
                if let data = try? await item?.loadTransferable(type:Data.self), let image = UIImage(data:data) {
                    wallpaper = image
                    try? image.jpegData(compressionQuality:0.85)?.write(to:wallpaperURL,options:.atomic)
                }
            }
        }
    }
    private var home: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                HStack {
                    Text("ASTRA").font(.system(size:36,weight:.black,design:.rounded)).tracking(2)
                    Spacer()
                    Text("0.7 BETA").font(.caption.monospaced()).foregroundStyle(.secondary)
                }.padding(.top,20)
                TimelineView(.everyMinute) { context in
                    Text(kyivDate(context.date, pattern: "EEEE, d MMMM")).foregroundStyle(.secondary)
                }
                tile("01 / УНІВЕРСИТЕТ","Розклад занять","Європейський університет",.university)
                tile("02 / ТРАНСПОРТ","Київ ↔ Буча","Усі станції · розклад",.trains)
                tile("03 / НАВЧАННЯ","Google Classroom","Завдання та курси",.classroom)
                tile("04 / УНІВЕРСИТЕТ","Заочне навчання","Додатковий сайт університету",.partTime)
            }.padding(.horizontal,18)
        }
    }
    private func tile(_ label:String,_ title:String,_ note:String,_ destination:Screen) -> some View {
        Button { screen = destination } label: {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Text(label).font(.caption2.monospaced())
                    Spacer()
                    Image(systemName:destination.icon)
                }.foregroundStyle(.white.opacity(0.6))
                Text(title).font(.system(size:25,weight:.bold,design:.rounded))
                HStack {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName:"arrow.up.right")
                }
            }.padding(22).frame(maxWidth:.infinity,alignment:.leading)
                .background(.black.opacity(opacity),in:RoundedRectangle(cornerRadius:23))
                .overlay(RoundedRectangle(cornerRadius:23).stroke(.white.opacity(0.12)))
        }.buttonStyle(.plain)
    }
    private func browser(_ title:String,_ address:String, classroom: Bool = false, universityStyle: Bool = false) -> some View {
        VStack(spacing:10) {
            HStack {
                Text(title).font(.title2.bold())
                Spacer()
                Link(destination:URL(string:address)!) { Image(systemName:"safari").font(.title2) }
            }.padding(.horizontal,18).padding(.top,14)
            WebPage(url:URL(string:address)!, classroom: classroom, universityStyle: universityStyle).id(address).clipShape(RoundedRectangle(cornerRadius:16)).padding(.horizontal,10)
        }
    }
    private var trains: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Електрички").font(.title2.bold())
                    Spacer()
                    Button { railRefresh = UUID() } label: {
                        Image(systemName: "arrow.clockwise").padding(8)
                    }.accessibilityLabel("Оновити розклад")
                }
                Text(kyivDate(context.date, pattern: "EEEE, d MMMM yyyy"))
                    .font(.subheadline).foregroundStyle(.secondary)
                HStack {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Звідки").font(.caption).foregroundStyle(.secondary)
                        Picker("Звідки", selection: $railFrom) {
                            ForEach(RailStation.all) { s in Text(s.name).tag(s.id) }
                        }.pickerStyle(.menu)
                        Text("Куди").font(.caption).foregroundStyle(.secondary)
                        Picker("Куди", selection: $railTo) {
                            ForEach(RailStation.all) { s in Text(s.name).tag(s.id) }
                        }.pickerStyle(.menu)
                    }
                    Spacer()
                    Button {
                        let previous = railFrom
                        railFrom = railTo
                        railTo = previous
                    } label: {
                        Image(systemName: "arrow.up.arrow.down").padding(12)
                    }.accessibilityLabel("Змінити напрямок")
                }.padding(12).background(.black.opacity(opacity), in: RoundedRectangle(cornerRadius: 16))
                if railFrom == railTo {
                    Text("Оберіть різні станції.").foregroundStyle(.secondary)
                    Spacer()
                } else {
                    RailScheduleView(from: railFrom, to: railTo)
                        .id(railFrom + "/" + railTo + kyivDate(context.date, pattern: "yyyy-MM-dd") + railRefresh.uuidString)

                }
            }.padding(.horizontal, 12).padding(.top, 12)
        }
    }
    private var settings: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:22) {
                Text("Налаштування").font(.largeTitle.bold())
                Text("Непрозорість панелей")
                Slider(value:$opacity,in:0.15...1)
                Text("Затемнення фону")
                Slider(value:$dim,in:0...0.9)
                Text("Розмиття фону")
                Slider(value:$blur,in:0...30)
                PhotosPicker(selection:$photo,matching:.images) {
                    Label("Обрати шпалери",systemImage:"photo")
                }
                Button("Видалити шпалери") {
                    wallpaper = nil
                    try? FileManager.default.removeItem(at:wallpaperURL)
                }
                Text("ASTRA STUDENT 0.7 BETA").font(.caption.monospaced()).foregroundStyle(.secondary)
            }.padding(20)
        }
    }
}
private struct WebPage: UIViewRepresentable {
    let url: URL
    var classroom = false
    var universityStyle = false
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        if universityStyle {
            let script = #"""
            (() => {
              if (location.hostname !== 'shedulem.e-u.edu.ua') return;
              const css = `
                :root { color-scheme: dark !important; }
                html, body, #root, #app, main, header, nav { background: #111216 !important; color: #f5f5f7 !important; }
                body { font-family: -apple-system, BlinkMacSystemFont, sans-serif !important; }
                body * { color: inherit; }
                select, input:not([type=checkbox]):not([type=radio]), textarea { background: #24262b !important; color: #fff !important; border: 1px solid #41434a !important; border-radius: 14px !important; padding: 12px !important; }
                select option { background: #24262b; color: #fff; }
                button { background: #292b30 !important; color: #fff !important; border-radius: 12px !important; }
                a { color: #a9c5ff !important; }
                [class*="bg-white"], [class*="bg-blue"], [class*="bg-gray"], [class*="bg-slate"], [class*="bg-light"], [class*="bg-primary"] { background: #202126 !important; color: #f5f5f7 !important; }
                [class*="text-black"], [class*="text-gray"], [class*="text-blue"] { color: #e9e9ed !important; }
                table { background: transparent !important; color: #f5f5f7 !important; border-collapse: separate !important; border-spacing: 0 8px !important; max-width: 100%; }
                th, td { background: #24262b !important; color: #f5f5f7 !important; padding: 10px !important; border-color: #3b3d43 !important; }
                tr > :first-child { border-radius: 12px 0 0 12px; }
                tr > :last-child { border-radius: 0 12px 12px 0; }
              `;
              function apply() {
                if (document.getElementById('astra-university-style')) return;
                const st = document.createElement('style');
                st.id = 'astra-university-style';
                st.textContent = css;
                (document.head || document.documentElement).appendChild(st);
              }
              apply();
            })()
            """#
            config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        if classroom {
            let script = #"""
            (() => {
                if (location.hostname !== 'classroom.google.com') return;
                const isHome = () => {
                    const p = location.pathname.replace(/\/+$/, '');
                    return p === '' || /^(?:\/u\/\d+)?(?:\/h)?$/.test(p);
                };
                const control = el => el instanceof Element && !!el.closest('input,textarea,select,[contenteditable="true"],[role="textbox"]');
                const sync = () => {
                    if (!document.documentElement) return;
                    document.documentElement.classList.toggle('astra-course-home', isHome());
                    if (!document.getElementById('astra-scroll-lock-style')) {
                        const st = document.createElement('style');
                        st.id = 'astra-scroll-lock-style';
                        st.textContent = '.astra-course-home, .astra-course-home body, .astra-course-home body * { touch-action: pan-y pinch-zoom !important; -webkit-user-drag: none !important; }';
                        document.documentElement.appendChild(st);
                    }
                    if (isHome()) {
                        document.querySelectorAll('[draggable="true"]').forEach(el => el.setAttribute('draggable','false'));
                    }
                };
                // The web app uses custom drag gestures, not just native HTML draggable elements.
                // Stop those events before Google handlers see them; keep the browser's own
                // scrolling and synthesized click, so taps, menus, and links can still work.
                const gate = e => {
                    if (!isHome() || control(e.target)) return;
                    e.stopImmediatePropagation();
                };
                const capture = {capture:true, passive:true};
                for (const name of ['touchstart','touchmove','touchend','touchcancel',
                    'pointerdown','pointermove','pointerup','pointercancel','mousedown','mousemove','mouseup']) {
                    window.addEventListener(name, gate, capture);
                }
                for (const name of ['dragstart','drag','dragover','drop']) {
                    window.addEventListener(name, e => {
                        if (!isHome() || control(e.target)) return;
                        e.preventDefault();
                        e.stopImmediatePropagation();
                    }, {capture:true});
                }
                const boot = () => {
                    sync();
                    new MutationObserver(sync).observe(document.documentElement,{
                        childList:true,subtree:true,attributes:true,attributeFilter:['draggable']
                    });
                    window.addEventListener('popstate', sync);
                    window.addEventListener('hashchange', sync);
                };
                if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot, {once:true});
                else boot();
            })();
            """#
            config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = !classroom
        view.scrollView.delaysContentTouches = classroom
        view.scrollView.canCancelContentTouches = true
        if classroom { view.scrollView.isDirectionalLockEnabled = true }
        view.load(URLRequest(url: url))
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
