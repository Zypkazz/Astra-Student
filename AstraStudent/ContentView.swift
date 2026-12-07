import SwiftUI
import WebKit
import UIKit
import PhotosUI

private struct RailStation: Identifiable {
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
    case home = "Головна", university = "Пари", trains = "Потяги", classroom = "Класи", settings = "Налаштування"
    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .university: return "calendar"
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
                    case .university: browser("Розклад занять", "https://shedulem.e-u.edu.ua/")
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
                                Text(s.rawValue).font(.system(size:9))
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
                    Text("0.2 BETA").font(.caption.monospaced()).foregroundStyle(.secondary)
                }.padding(.top,20)
                TimelineView(.everyMinute) { context in
                    Text(kyivDate(context.date, pattern: "EEEE, d MMMM")).foregroundStyle(.secondary)
                }
                tile("01 / УНІВЕРСИТЕТ","Розклад занять","Європейський університет",.university)
                tile("02 / ТРАНСПОРТ","Київ ↔ Буча","Усі станції · розклад",.trains)
                tile("03 / НАВЧАННЯ","Google Classroom","Завдання та курси",.classroom)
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
    private func browser(_ title:String,_ address:String, classroom: Bool = false) -> some View {
        VStack(spacing:10) {
            HStack {
                Text(title).font(.title2.bold())
                Spacer()
                Link(destination:URL(string:address)!) { Image(systemName:"safari").font(.title2) }
            }.padding(.horizontal,18).padding(.top,14)
            WebPage(url:URL(string:address)!, classroom: classroom).id(address).clipShape(RoundedRectangle(cornerRadius:16)).padding(.horizontal,10)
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
                } else if let url = URL(string: "https://reiky.app/stations/\(railFrom)/\(railTo)") {
                    Text("Сьогодні · дні курсування в розкладі").font(.caption).foregroundStyle(.secondary)
                    WebPage(url: url, railDay: kyivCalendar.component(.weekday, from: context.date))
                        .id(url.absoluteString + kyivDate(context.date, pattern: "yyyy-MM-dd") + railRefresh.uuidString)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    Link("Відкрити джерело розкладу", destination: url).font(.caption)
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
                Text("ASTRA STUDENT 0.2 BETA").font(.caption.monospaced()).foregroundStyle(.secondary)
            }.padding(20)
        }
    }
}
private struct WebPage: UIViewRepresentable {
    let url: URL
    var classroom = false
    var railDay: Int? = nil
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        if classroom {
            let script = #"""
            (() => {
                if (location.hostname !== 'classroom.google.com') return;
                const onCourses = () => /^\/u\/\d+\/?$/.test(location.pathname) || location.pathname === '/' || /^\/h\/?$/.test(location.pathname) || /^\/u\/\d+\/h\/?$/.test(location.pathname);
                const isCard = el => el instanceof Element && !!el.closest('[draggable="true"], [role="listitem"], li, [data-course-id]');
                const apply = () => {
                    if (!onCourses()) return;
                    if (!document.getElementById('astra-scroll-fix') && document.documentElement) {
                        const style = document.createElement('style');
                        style.id = 'astra-scroll-fix';
                        style.textContent = '[draggable="true"], [role="listitem"], li, [data-course-id] { touch-action: pan-y !important; -webkit-user-drag: none !important; }';
                        document.documentElement.appendChild(style);
                    }
                    document.querySelectorAll('[draggable="true"]').forEach(el => el.setAttribute('draggable','false'));
                };
                window.addEventListener('dragstart', e => { if (onCourses() && isCard(e.target)) { e.preventDefault(); e.stopImmediatePropagation(); } }, true);
                for (const type of ['touchstart','touchmove','pointerdown','pointermove']) {
                    window.addEventListener(type, e => {
                        if (onCourses() && isCard(e.target) && (e.pointerType === undefined || e.pointerType === 'touch')) e.stopImmediatePropagation();
                    }, {capture:true, passive:true});
                }
                const start = () => { apply(); new MutationObserver(apply).observe(document.documentElement,{childList:true,subtree:true,attributes:true,attributeFilter:['draggable']}); };
                if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded',start,{once:true}); else start();
            })();
            """#
            config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        if let day = railDay {
            let script = #"""
            (() => {
                const day = \#(day);
                const days = {'нд.':1,'пн.':2,'вт.':3,'ср.':4,'чт.':5,"пт.":6,'сб.':7};
                function match(value) {
                    const text = value.trim().toLowerCase();
                    if (text === 'щоденно') return true;
                    if (text.includes('інший варіант')) return null;
                    const m = text.match(/^(крім|по)\s+(.+)$/);
                    if (!m) return null;
                    const values = m[2].split(',').map(v=>v.trim());
                    if (!values.length || values.some(v=>!(v in days))) return null;
                    const includes = values.some(v=>days[v]===day);
                    return m[1] === 'крім' ? !includes : includes;
                }
                function apply() {
                    document.querySelectorAll('table').forEach(table => {
                        const headers = Array.from(table.querySelectorAll('thead th'));
                        const idx = headers.findIndex(th => /курсує|дні курсування/i.test(th.textContent));
                        if (idx < 0) return;
                        table.querySelectorAll('tbody tr').forEach(row => {
                            const cell = row.cells[idx];
                            if (!cell) return;
                            const result = match(cell.innerText);
                            if (result === false) row.style.display = 'none';
                            else if (result === true) row.style.removeProperty('display');
                        });
                    });
                }
                apply();
                setTimeout(apply, 500);
                setTimeout(apply, 2000);
            })();
            """#
            config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = !classroom
        view.scrollView.delaysContentTouches = false
        view.scrollView.canCancelContentTouches = true
        view.load(URLRequest(url: url, cachePolicy: railDay == nil ? .useProtocolCachePolicy : .reloadIgnoringLocalCacheData))
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
