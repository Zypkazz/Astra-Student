import SwiftUI
import GoogleSignIn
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
    case home = "Головна", university = "Пари", partTime = "Заочне", trains = "Потяги", transit = "Маршрути", classroom = "Класи", notes = "Нотатки", settings = "Налаштування"
    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .university: return "calendar"
        case .partTime: return "calendar.badge.clock"
        case .trains: return "tram.fill"
        case .transit: return "map.fill"
        case .classroom: return "books.vertical.fill"
        case .notes: return "note.text"
        case .settings: return "gearshape"
        }
    }
}
struct ContentView: View {
    @State private var screen: Screen = .home
    @State private var showAssistant = false
    @State private var showProfile = false
    @ObservedObject private var download = AstraModelDownloadStore.shared
    @AppStorage("astraProfileAvatar") private var profileAvatar = Data()
    @AppStorage("astraLanguage") private var language = "uk"
    @AppStorage("astraScreenOrder") private var screenOrder = ""
    private var orderedScreens: [Screen] {
        let stored = screenOrder.split(separator: "|").compactMap { Screen(rawValue: String($0)) }
        let unique = stored.reduce(into: [Screen]()) { if !$0.contains($1) { $0.append($1) } }
        return unique + Screen.allCases.filter { !unique.contains($0) }
    }
    private func moveScreen(_ screen: Screen, to target: Screen) {
        var list = orderedScreens
        guard screen != target, let source = list.firstIndex(of: screen), let destination = list.firstIndex(of: target) else { return }
        list.remove(at: source); list.insert(screen, at: destination)
        withAnimation(motion) { screenOrder = list.map(\.rawValue).joined(separator: "|") }
        if haptics { UISelectionFeedbackGenerator().selectionChanged() }
    }
    private func moveScreen(_ screen: Screen, by offset: Int) {
        var list = orderedScreens
        guard let i = list.firstIndex(of: screen), list.indices.contains(i + offset) else { return }
        list.swapAt(i, i + offset); screenOrder = list.map(\.rawValue).joined(separator: "|")
    }
    private func screenName(_ s: Screen) -> String {
        switch s {
        case .home: return tr("Головна","Главная","Home")
        case .university: return tr("Пари","Пары","Classes")
        case .partTime: return tr("Заочне","Заочное","Part-time")
        case .trains: return tr("Потяги","Поезда","Trains")
        case .transit: return tr("Маршрути","Маршруты","Transit")
        case .classroom: return tr("Класи","Классы","Classroom")
        case .notes: return tr("Нотатки","Заметки","Notes")
        case .settings: return tr("Налаштування","Настройки","Settings")
        }
    }
    private func tr(_ uk: String, _ ru: String, _ en: String) -> String { language == "ru" ? ru : language == "en" ? en : uk }
    private var assistantHeader: some View {
        HStack(spacing: 10) {
            Button { showProfile = true } label: {
                AstraAvatar(name: displayName, data: profileAvatar, accent: accent, size: 39)
            }.buttonStyle(AstraPressStyle(enabled: effects && !reduceMotion))
                .accessibilityLabel(tr("Профіль", "Профиль", "Profile"))
            VStack(alignment: .leading, spacing: 3) {
                Text(screenName(screen)).font(.headline).lineLimit(1)
                    .contentTransition(.opacity)
                if !displayName.isEmpty {
                    Text(displayName).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Button { showAssistant = true } label: {
                HStack(spacing: 7) {
                    if download.downloading {
                        ZStack {
                            Circle().stroke(.green.opacity(0.20), lineWidth: 2.5)
                            if let percent = download.percent {
                                Circle().trim(from: 0, to: CGFloat(percent) / 100)
                                    .stroke(.green, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                            } else { ProgressView().controlSize(.mini).tint(.green) }
                        }.frame(width: 20, height: 20)
                        Text(download.percent.map { "\($0)%" } ?? "…").font(.subheadline.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(.green).contentTransition(.numericText())
                    } else {
                        Image(systemName: "sparkles").font(.system(size: 16, weight: .semibold))
                        Text("Astra AI").font(.subheadline.weight(.semibold))
                    }
                }.padding(.horizontal, 13).padding(.vertical, 10)
                    .foregroundStyle(accent)
                    .background(accent.opacity(0.13), in: Capsule())
                    .overlay { Capsule().strokeBorder(accent.opacity(0.26), lineWidth: 1) }
            }.buttonStyle(AstraPressStyle(enabled: effects && !reduceMotion))
                .accessibilityLabel(tr("Запитати ШІ","Спросить ИИ","Ask AI"))
        }.padding(.horizontal, 18).padding(.vertical, 5)
    }
    @StateObject private var notesStore = AstraNotesStore()
    @StateObject private var classroomStore = ClassroomStore()
    @AppStorage("astraDisplayName") private var displayName = ""
    @State private var nameDraft = ""
    @State private var showNamePrompt = false
    @State private var classroomAddress = "https://classroom.google.com/"
    @AppStorage("astraTodoAddress") private var todoAddress = "https://classroom.google.com/u/0/a/not-turned-in/all"
    @AppStorage("astraAccent") private var accentName = "violet"
    @AppStorage("astraGlass") private var glass = true
    @AppStorage("astraAnimations") private var effects = true
    @AppStorage("astraHaptics") private var haptics = true
    @AppStorage("astraCompactCards") private var compactCards = false
    @AppStorage("astraShowTomorrow") private var showTomorrow = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var accent: Color {
        switch accentName {
        case "blue": return Color(red: 0.39, green: 0.70, blue: 1)
        case "mint": return Color(red: 0.37, green: 0.88, blue: 0.73)
        case "amber": return Color(red: 1, green: 0.72, blue: 0.38)
        case "white": return .white
        default: return Color(red: 0.72, green: 0.67, blue: 1)
        }
    }
    private var motion: Animation? { effects && !reduceMotion ? .spring(response: 0.36, dampingFraction: 0.88) : nil }
    private var pageTransition: AnyTransition {
        effects && !reduceMotion ? .opacity : .identity
    }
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
                    LinearGradient(colors: [Color(red: 0.12, green: 0.13, blue: 0.19), Color(red: 0.06, green: 0.07, blue: 0.10), .black], startPoint: .topTrailing, endPoint: .bottomLeading)
                    if let wallpaper {
                        Image(uiImage: wallpaper).resizable().scaledToFill().frame(width:g.size.width,height:g.size.height).clipped().blur(radius:blur)
                    }
                    if effects && wallpaper == nil {
                        RadialGradient(colors: [accent.opacity(0.26), .clear], center: .topTrailing, startRadius: 10, endRadius: max(g.size.width, g.size.height) * 0.72)
                        RadialGradient(colors: [accent.opacity(0.07), .clear], center: .bottomLeading, startRadius: 0, endRadius: g.size.width * 0.85)
                    }
                    Color.black.opacity(dim)
                }
            }.ignoresSafeArea()
            GeometryReader { geometry in
                let wide = UIDevice.current.userInterfaceIdiom == .pad && geometry.size.width >= 900
                let tablet = geometry.size.width >= 600
                if wide {
                    HStack(spacing: 16) {
                        sidebar
                            .frame(width: 222)
                        VStack(spacing: 6) {
                            assistantHeader
                            page(tablet: tablet).id(screen).transition(pageTransition).frame(maxWidth: .infinity, maxHeight: .infinity)
                        }.layoutPriority(1)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                } else {
                    VStack(spacing: 10) {
                        assistantHeader
                        page(tablet: tablet)
                            .id(screen).transition(pageTransition)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        bottomBar(tablet: tablet)
                    }
                    .padding(.bottom, 4)
                    .safeAreaPadding(.top, 8)
                }
            }
        }.tint(accent)
        .environment(\.locale, Locale(identifier: language))
        .onOpenURL { url in _ = GIDSignIn.sharedInstance.handle(url) }
        .sheet(isPresented: $showAssistant) { AstraAssistantView(accent: accent) }
        .sheet(isPresented: $showProfile) { AstraProfileView(accent: accent) }
        .task {
            wallpaper = UIImage(contentsOfFile: wallpaperURL.path)
            if displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { showNamePrompt = true }
        }
        .sheet(isPresented: $showNamePrompt) { namePrompt.interactiveDismissDisabled(displayName.isEmpty) }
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
    private func navigate(_ destination: Screen) {
        if haptics && screen != destination { UISelectionFeedbackGenerator().selectionChanged() }
        withAnimation(motion) {
            if destination == .classroom && screen != .classroom {
                let parts = URL(string: todoAddress)?.pathComponents ?? []
                if let i = parts.firstIndex(of: "u"), parts.indices.contains(i + 1), let index = Int(parts[i + 1]) {
                    classroomAddress = "https://classroom.google.com/u/\(index)/h"
                } else { classroomAddress = "https://classroom.google.com/" }
            }
            screen = destination
        }
    }
    @ViewBuilder private func page(tablet: Bool) -> some View {
        switch screen {
        case .home: home(tablet: tablet)
        case .university: browser("Розклад занять", "https://shedulem.e-u.edu.ua/", universityStyle: true)
        case .partTime: browser("Заочне навчання", "https://eu-part-time-study.netlify.app/?v=5")
        case .trains: trains.frame(maxWidth: tablet ? 940 : .infinity)
        case .transit: TransitView(accent: accent, glass: glass)
        case .classroom: ClassroomNativeView(store: classroomStore, accent: accent)
        case .notes: AstraNotesView(accent: accent, store: notesStore)
        case .settings: settings.frame(maxWidth: tablet ? 760 : .infinity)
        }
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { showProfile = true } label: {
                HStack(spacing: 10) {
                    AstraAvatar(name: displayName, data: profileAvatar, accent: accent, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("ASTRA").font(.system(size: 22, weight: .black, design: .rounded)).tracking(1)
                        Text(displayName.isEmpty ? tr("Профіль", "Профиль", "Profile") : displayName)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }.buttonStyle(AstraPressStyle(enabled: effects && !reduceMotion))
                .padding(.horizontal, 8).padding(.top, 16)
            Text("STUDENT 0.30").font(.caption.monospaced()).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.bottom, 16)
            ScrollView {
                VStack(spacing: 6) {
            ForEach(orderedScreens, id: \.self) { s in
                Button { navigate(s) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: s.icon).font(.system(size: 19)).frame(width: 26)
                        Text(screenName(s)).font(.system(size: 16, weight: screen == s ? .semibold : .regular))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 14)
                    .foregroundStyle(screen == s ? accent : .white.opacity(0.65))
                    .background(screen == s ? accent.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(AstraPressStyle(enabled: effects && !reduceMotion))
                .accessibilityAddTraits(screen == s ? .isSelected : [])
            }
                }
            }.scrollIndicators(.hidden)
            Spacer(minLength: 8)
            if !displayName.isEmpty {
                Label(displayName, systemImage: "person.crop.circle")
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    .padding(12)
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background { panel(radius: 26) }
    }
    private func bottomBar(tablet: Bool) -> some View {
        let primary = Array(orderedScreens.prefix(4))
        let secondary = Array(orderedScreens.dropFirst(4))
        return HStack(spacing: 0) {
            ForEach(primary, id: \.self) { s in
                Button { navigate(s) } label: { navItem(s.icon, title: screenName(s), active: screen == s, tablet: tablet) }
                    .buttonStyle(AstraPressStyle(enabled: effects && !reduceMotion))
                    .accessibilityAddTraits(screen == s ? .isSelected : [])
            }
            Menu {
                ForEach(secondary, id: \.self) { s in
                    Button { navigate(s) } label: { Label(screenName(s), systemImage: s.icon) }
                }
            } label: {
                navItem(secondary.contains(screen) ? screen.icon : "ellipsis.circle", title: secondary.contains(screen) ? screenName(screen) : tr("Ще","Ещё","More"), active: secondary.contains(screen), tablet: tablet)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28))
        .overlay { RoundedRectangle(cornerRadius: 28).strokeBorder(.white.opacity(0.14), lineWidth: 1) }
        .shadow(color: .black.opacity(0.25), radius: 12, y: 5)
        .padding(.horizontal, tablet ? 20 : 12)
    }
    private func navItem(_ icon: String, title: String, active: Bool, tablet: Bool) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: tablet ? 23 : 19, weight: active ? .semibold : .regular))
                .scaleEffect(active && effects && !reduceMotion ? 1.06 : 1)
            Text(title).font(.system(size: tablet ? 12 : 10, weight: active ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity).padding(.vertical, 9)
            .foregroundStyle(active ? accent : .white.opacity(0.60))
            .background { RoundedRectangle(cornerRadius: 21).fill(active ? accent.opacity(0.15) : .clear).padding(.horizontal, 3) }
            .animation(motion, value: active)
    }
    private func home(tablet: Bool) -> some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                VStack(alignment: .leading, spacing: 13) {
                    HStack {
                        Text("ASTRA").font(.system(size: tablet ? 44 : 34, weight: .black, design: .rounded)).tracking(3)
                        Spacer()
                        Text("0.30").font(.caption.monospaced()).foregroundStyle(.secondary)
                            .padding(.horizontal, 9).padding(.vertical, 5).background(.white.opacity(0.08), in: Capsule())
                    }
                    TimelineView(.everyMinute) { context in
                        Label(kyivDate(context.date, pattern: "EEEE, d MMMM"), systemImage: "calendar")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if !displayName.isEmpty {
                        Text(tr("Вітаю, ", "Привет, ", "Hello, ") + displayName + "!")
                            .font(.system(size: tablet ? 30 : 25, weight: .bold, design: .rounded))
                            .foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(21).frame(maxWidth: .infinity, alignment: .leading)
                    .background { panel(radius: 26) }
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: "sparkle").font(.system(size: 82, weight: .thin))
                            .foregroundStyle(accent.opacity(0.09)).padding(14).allowsHitTesting(false).accessibilityHidden(true)
                    }.padding(.top, 12)
                if showTomorrow {
                    ClassroomTomorrowCard(store: classroomStore, accent: accent) { navigate(.classroom) }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: tablet ? 2 : 1), spacing: 16) {
                    ForEach(orderedScreens.filter { $0 != .home && $0 != .settings }, id: \.self) { item in
                        homeTile(item)
                    }
                }
            }.padding(.horizontal, tablet ? 24 : 18)
                .padding(.bottom, 20)
                .frame(maxWidth: 1100)
                .frame(maxWidth: .infinity)
        }
    }
    @ViewBuilder private func homeTile(_ item: Screen) -> some View {
        switch item {
        case .university: tile(tr("УНІВЕРСИТЕТ","УНИВЕРСИТЕТ","UNIVERSITY"),tr("Розклад занять","Расписание занятий","Class schedule"),"European University",item)
        case .partTime: tile(tr("УНІВЕРСИТЕТ","УНИВЕРСИТЕТ","UNIVERSITY"),screenName(item),tr("Додатковий сайт","Дополнительный сайт","Additional schedule"),item)
        case .trains: tile(tr("ТРАНСПОРТ","ТРАНСПОРТ","TRANSPORT"),screenName(item),"Kyiv ↔ Bucha",item)
        case .transit: tile(tr("ТРАНСПОРТ","ТРАНСПОРТ","TRANSPORT"),screenName(item),"MapKit · OpenStreetMap",item)
        case .classroom: tile(tr("НАВЧАННЯ","УЧЁБА","STUDY"),"Google Classroom",tr("Завдання та курси","Задания и курсы","Assignments and courses"),item)
        case .notes: tile(tr("НАВЧАННЯ","УЧЁБА","STUDY"),screenName(item),tr("Текст · малюнки","Текст · рисунки","Text · drawings") + " · Apple Pencil",item)
        default: EmptyView()
        }
    }
    private func tile(_ label:String,_ title:String,_ note:String,_ destination:Screen) -> some View {
        Button { navigate(destination) } label: {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Text(label).font(.caption2.monospaced())
                    Spacer()
                    Image(systemName:destination.icon).font(.system(size: 20, weight: .semibold)).foregroundStyle(accent).padding(10).background(accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
                }.foregroundStyle(.white.opacity(0.6))
                Text(title).font(.system(size:25,weight:.bold,design:.rounded)).lineLimit(2).minimumScaleFactor(0.75)
                HStack {
                    Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Spacer()
                    Image(systemName:"chevron.right").font(.caption.weight(.semibold)).foregroundStyle(accent)
                }
            }.padding(compactCards ? 15 : 22).frame(maxWidth:.infinity,minHeight: compactCards ? 112 : 154,alignment:.leading)
                .background { panel(radius: 23) }
                .overlay(alignment: .topLeading) { Capsule().fill(accent.opacity(0.65)).frame(width: 32, height: 2).padding(.leading, 20).padding(.top, 1) }
        }.buttonStyle(AstraPressStyle(enabled: effects && !reduceMotion))
    }
    private func panel(radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(glass ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(Color.black.opacity(opacity)))
            .overlay { RoundedRectangle(cornerRadius: radius).fill(Color.black.opacity(glass ? opacity * 0.60 : 0)) }
                        .overlay { RoundedRectangle(cornerRadius: radius).fill(LinearGradient(colors: [.white.opacity(0.045), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)) }
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(LinearGradient(colors: [.white.opacity(0.19), .white.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1) }
    }
    private func browser(_ title:String,_ address:String, classroom: Bool = false, universityStyle: Bool = false) -> some View {
        VStack(spacing:10) {
            HStack {
                Text(title).font(.title2.bold())
                Spacer()
                Link(destination:URL(string:address)!) { Image(systemName:"safari").font(.title2) }
            }.padding(.horizontal,18).padding(.top,14)
            WebPage(url:URL(string:address)!, classroom: classroom, universityStyle: universityStyle, onTodoAddress: { discovered in if todoAddress != discovered { todoAddress = discovered } }).id(address).clipShape(RoundedRectangle(cornerRadius:16)).padding(.horizontal,10)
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
    private var namePrompt: some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(systemName: "person.crop.circle").font(.system(size: 48, weight: .light))
            Text("Як вас звати?").font(.largeTitle.bold())
            Text("Astra вітатиме вас на головному екрані. Ім’я зберігається лише на цьому пристрої.").foregroundStyle(.secondary)
            TextField("Ваше ім’я", text: $nameDraft).textContentType(.givenName)
                .textInputAutocapitalization(.words).padding(14)
                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            Button {
                displayName = String(nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(50))
                showNamePrompt = false
            } label: {
                Text("Продовжити").font(.headline).foregroundStyle(.black)
                    .frame(maxWidth: .infinity).padding(14)
                    .background(.white, in: RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain).disabled(nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Spacer()
        }.padding(25).padding(.top, 25).presentationDetents([.medium, .large])
    }
    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(screenName(.settings)).font(.largeTitle.bold()).padding(.bottom, 5)
                settingsGroup(tr("МОВА","ЯЗЫК","LANGUAGE"), icon: "globe") {
                    Picker(tr("Мова","Язык","Language"), selection: $language) {
                        Text("Українська").tag("uk")
                        Text("Русский").tag("ru")
                        Text("English").tag("en")
                    }.pickerStyle(.segmented)
                }
                settingsGroup(tr("ПОРЯДОК РОЗДІЛІВ","ПОРЯДОК РАЗДЕЛОВ","SECTION ORDER"), icon: "arrow.up.arrow.down") {
                    Text(tr("Затисніть шість крапок і перетягніть розділ.", "Зажми шесть точек и перетащи раздел.", "Hold the six dots and drag a section.")).font(.caption).foregroundStyle(.secondary)
                    ForEach(orderedScreens, id: \.self) { item in
                        HStack {
                            Label(screenName(item), systemImage: item.icon)
                            Spacer()
                            VStack(spacing: 4) {
                                ForEach(0..<3) { _ in
                                    HStack(spacing: 4) {
                                        Circle().frame(width: 4, height: 4)
                                        Circle().frame(width: 4, height: 4)
                                    }
                                }
                            }.foregroundStyle(.secondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                                .draggable(item.rawValue)
                                .accessibilityLabel(tr("Перетягнути", "Перетащить", "Reorder") + " " + screenName(item))
                                .accessibilityAdjustableAction { direction in
                                    if direction == .increment { moveScreen(item, by: 1) }
                                    else if direction == .decrement { moveScreen(item, by: -1) }
                                }
                        }
                        .padding(.leading, 10)
                        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                        .dropDestination(for: String.self) { values, _ in
                            guard let value = values.first, let source = Screen(rawValue: value), source != item else { return false }
                            moveScreen(source, to: item)
                            return true
                        }
                    }
                    Button(tr("Скинути порядок","Сбросить порядок","Reset order")) { screenOrder = "" }
                }
                settingsGroup("ПРОФІЛЬ", icon: "person.crop.circle") {
                    Button { nameDraft = displayName; showNamePrompt = true } label: {
                        Label(displayName.isEmpty ? "Вказати ім’я" : "Ім’я: " + displayName, systemImage: "person")
                    }
                }
                settingsGroup("ОФОРМЛЕННЯ", icon: "paintpalette") {
                    Text("Акцентний колір").font(.subheadline.weight(.semibold))
                    Picker("Акцентний колір", selection: $accentName) {
                        Text("Фіолетовий").tag("violet")
                        Text("Синій").tag("blue")
                        Text("М’ятний").tag("mint")
                        Text("Бурштиновий").tag("amber")
                        Text("Білий").tag("white")
                    }.pickerStyle(.menu)
                    Toggle("Скляні панелі", isOn: $glass)
                    Toggle("Компактні картки", isOn: $compactCards)
                    Toggle("Анімації та підсвічування", isOn: $effects)
                    Toggle("Вібровідгук", isOn: $haptics)
                    settingSlider("Непрозорість панелей", value: $opacity, range: 0.15...1, suffix: "%", multiplier: 100)
                    settingSlider("Затемнення фону", value: $dim, range: 0...0.9, suffix: "%", multiplier: 100)
                    settingSlider("Розмиття фону", value: $blur, range: 0...30, suffix: "", multiplier: 1)
                }
                settingsGroup("ШПАЛЕРИ", icon: "photo") {
                    PhotosPicker(selection:$photo,matching:.images) {
                        Label("Обрати шпалери",systemImage:"photo")
                    }
                    Button { wallpaper = nil; try? FileManager.default.removeItem(at: wallpaperURL) } label: {
                        Label("Видалити шпалери", systemImage: "trash")
                    }
                }
                settingsGroup("CLASSROOM", icon: "books.vertical") {
                    Toggle(tr("Завдання на завтра на головній", "Задания на завтра на главной", "Due tomorrow on home"), isOn: $showTomorrow)
                    Button { navigate(.classroom) } label: { Label(tr("Керувати підключенням Google","Управление подключением Google","Manage Google connection"), systemImage: "person.crop.circle") }
                    if classroomStore.connected {
                        Button(role: .destructive) { classroomStore.signOut() } label: { Label(tr("Вийти з Google","Выйти из Google","Sign out of Google"), systemImage: "rectangle.portrait.and.arrow.right") }.disabled(classroomStore.loading)
                    }
                }
                Button {
                    accentName = "violet"; glass = true; effects = true; haptics = true
                    compactCards = false; opacity = 0.65; dim = 0.35; blur = 0
                } label: {
                    Label("Скинути оформлення", systemImage: "arrow.counterclockwise")
                }.font(.subheadline)
                Text("ASTRA STUDENT 0.30 · iPhone / iPad").font(.caption.monospaced()).foregroundStyle(.secondary)
            }.padding(20)
        }
    }
    private func settingsGroup<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: icon).font(.caption.weight(.semibold)).foregroundStyle(accent)
            content()
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background { panel(radius: 22) }
    }
    private func settingSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, suffix: String, multiplier: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(String(Int(value.wrappedValue * multiplier)) + suffix).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
        }
    }

}
struct AstraPressStyle: ButtonStyle {
    let enabled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(enabled && configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.87 : 1)
            .animation(enabled ? .spring(response: 0.25, dampingFraction: 0.72) : nil, value: configuration.isPressed)
    }
}
private struct WebPage: UIViewRepresentable {
    let url: URL
    var classroom = false
    var universityStyle = false
    var onTodoAddress: (String) -> Void = { _ in }
    func makeCoordinator() -> Coordinator { Coordinator(onTodoAddress: onTodoAddress) }
    final class Coordinator: NSObject, WKNavigationDelegate {
        let onTodoAddress: (String) -> Void
        init(onTodoAddress: @escaping (String) -> Void) { self.onTodoAddress = onTodoAddress }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let url = webView.url, url.host == "classroom.google.com" else { return }
            let parts = url.pathComponents
            if let i = parts.firstIndex(of: "u"), parts.indices.contains(i + 1), let index = Int(parts[i+1]) {
                onTodoAddress("https://classroom.google.com/u/\(index)/a/not-turned-in/all")
            }
            webView.evaluateJavaScript(#"Array.from(document.querySelectorAll('a[href]')).map(a=>a.href).find(h=>h.includes('/not-turned-in/')||h.includes('/assigned'))||''"#) { [weak self] value, _ in
                if let value = value as? String, let found = URL(string: value), found.host == "classroom.google.com" { self?.onTodoAddress(value) }
            }
        }
    }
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
                const root = () => document.documentElement;
                const home = () => /^(?:\/u\/\d+)?(?:\/h)?\/?$/.test(location.pathname);
                const courseID = el => {
                    if (!(el instanceof Element)) return null;
                    const links = el.matches('a[href]') ? [el] : Array.from(el.querySelectorAll('a[href]'));
                    const ids = new Set();
                    for (const a of links) {
                        try {
                            const u = new URL(a.href, location.href);
                            const m = u.pathname.match(/\/c\/([^/]+)/);
                            if (u.hostname === location.hostname && m) ids.add(m[1]);
                        } catch (_) {}
                    }
                    return ids.size === 1 ? [...ids][0] : null;
                };
                const accountKey = () => 'astra.course-order.v2.' + (location.pathname.match(/\/u\/(\d+)/)?.[1] || '0');
                const interactive = el => el instanceof Element && !!el.closest('button,input,textarea,select,[role="button"],[role="menuitem"],[contenteditable="true"]');
                let groups = [], touch = null, timer = null, frame = 0, suppressUntil = 0;
                const style = () => {
                    if (!root() || document.getElementById('astra-classroom-v10')) return;
                    const s = document.createElement('style');
                    s.id = 'astra-classroom-v10';
                    s.textContent = [
                        ':root { color-scheme: dark !important; background: #08090b !important; color: #efeff2 !important; }',
                        'body, main, [role="main"], header, [role="banner"], nav, [role="navigation"] { background-color: #08090b !important; color: #efeff2 !important; }',
                        '[data-astra-bg="light"] { background-color: #191a1e !important; border-color: #383a40 !important; }',
                        '[data-astra-fg="dark"] { color: #f1f1f4 !important; -webkit-text-fill-color: #f1f1f4 !important; }',
                        'input, textarea, select, [role="dialog"], [role="menu"] { background-color: #202126 !important; color: #f1f1f3 !important; }',
                        'a[data-astra-fg="dark"] { color: #b5ceff !important; -webkit-text-fill-color: #b5ceff !important; }',
                        'body { --gm3-sys-color-on-surface: #f0f0f3 !important; --gm3-sys-color-on-surface-variant: #c7c8ce !important; --mdc-theme-text-primary-on-background: #f0f0f3 !important; --mdc-theme-text-secondary-on-background: #bfc1c8 !important; }',
                        '[data-astra-banner] { background-color: #181b22 !important; box-shadow: inset 0 0 0 999px rgba(0,0,0,.56) !important; }',
                        '[data-astra-banner-image] { filter: brightness(.46) !important; }',
                        '[data-astra-banner] [data-astra-banner-text], [data-astra-banner] [data-astra-banner-text] *, [data-astra-banner-text][data-astra-banner-text] { color: #fff !important; -webkit-text-fill-color: #fff !important; opacity: 1 !important; text-shadow: 0 1px 3px #000, 0 0 7px rgba(0,0,0,.95) !important; }',
                        '[data-astra-banner-text] { -webkit-box-decoration-break: clone; box-decoration-break: clone; background-color: rgba(12,13,17,.88) !important; border-radius: 4px; }',
                        '[data-astra-card] { touch-action: pan-y pinch-zoom !important; -webkit-user-drag: none !important; -webkit-touch-callout: none !important; }',
                        '[data-astra-card] * { -webkit-user-drag: none !important; -webkit-touch-callout: none !important; }',
                        '[data-astra-dragging] { outline: 2px solid #a6aaff !important; outline-offset: -2px; opacity: .76 !important; z-index: 8 !important; }',
                        '[data-astra-target] { outline: 2px dashed #a6aaff !important; outline-offset: -2px; }'
                    ].join('\n');
                    root().appendChild(s);
                };
                const rgb = str => {
                    const m = str.match(/^rgba?\(([^)]+)\)/);
                    if (!m) return null;
                    const n = m[1].split(/[, /]+/).map(Number);
                    return n.length >= 3 && n.slice(0,3).every(Number.isFinite) ? n : null;
                };
                const light = c => c && (c.length < 4 || c[3] > .7) && Math.min(...c.slice(0,3)) > 195;
                const dark = c => c && Math.max(...c.slice(0,3)) < 155;
                const darkSurface = el => {
                    for (let p=el;p;p=p.parentElement) {
                        const cs=getComputedStyle(p), col=rgb(cs.backgroundColor);
                        if (p.hasAttribute('data-astra-banner')) return true;
                        if (p.getAttribute('data-astra-bg')==='light') return true;
                        if (col && (col.length<4 || col[3]>.6)) return Math.max(...col.slice(0,3))<160;
                    }
                    return true;
                };
                function theme() {
                    if (!document.body) return;
                    const els = document.body.querySelectorAll('*');
                    for (let i=0; i<els.length; i++) {
                        const el = els[i];
                        if (!(el instanceof HTMLElement) || /^(IMG|VIDEO|CANVAS|IFRAME|SCRIPT|STYLE)$/.test(el.tagName)) continue;
                        const cs = getComputedStyle(el);
                        if (!el.hasAttribute('data-astra-bg') && light(rgb(cs.backgroundColor)) && cs.backgroundImage === 'none') el.setAttribute('data-astra-bg','light');
                        if (!el.hasAttribute('data-astra-fg') && darkSurface(el) && (dark(rgb(cs.color)) || dark(rgb(cs.webkitTextFillColor)))) el.setAttribute('data-astra-fg','dark');
                    }
                }
                function discover() {
                    if (!home()) return [];
                    const found = new Map();
                    for (const a of document.querySelectorAll('a[href*="/c/"]')) {
                        const id = courseID(a); if (!id) continue;
                        let candidate = null;
                        for (let el=a; el && el.parentElement && el!==document.body; el=el.parentElement) {
                            if (courseID(el) !== id) break;
                            const p=el.parentElement;
                            const siblings=Array.from(p.children).filter(n=>courseID(n));
                            if (siblings.length >= 2 && new Set(siblings.map(courseID)).size===siblings.length) {
                                candidate=p; break;
                            }
                        }
                        if (candidate && !found.has(candidate)) found.set(candidate, Array.from(candidate.children).map(el=>({el,id:courseID(el)})).filter(c=>c.id));
                    }
                    return [...found].map(([parent,cards])=>({parent,cards}));
                }
                function stored() {
                    try { const v=JSON.parse(localStorage.getItem(accountKey())||'[]'); return Array.isArray(v)?v:[]; } catch (_) { return []; }
                }
                function ordered(g) {
                    const saved=stored();
                    return g.cards.slice().sort((a,b)=>{
                        const ai=saved.indexOf(a.id),bi=saved.indexOf(b.id);
                        return (ai<0?10000+g.cards.indexOf(a):ai)-(bi<0?10000+g.cards.indexOf(b):bi);
                    });
                }
                function applyOrder(g) {
                    const display=getComputedStyle(g.parent).display;
                    if (!['flex','inline-flex','grid','inline-grid'].includes(display)) {
                        // Preserve document structure; give the existing list a vertical layout.
                        g.parent.style.setProperty('display','flex','important');
                        g.parent.style.setProperty('flex-direction','column','important');
                    }
                    ordered(g).forEach((card,i)=>{
                        card.el.setAttribute('data-astra-card',card.id);
                        card.el.style.setProperty('order',String(i),'important');
                    });
                }
                function contrastBanners() {
                    if (!home()) return;
                    for (const link of document.querySelectorAll('a[href*="/c/"]')) {
                        let url; try { url = new URL(link.href, location.href); } catch (_) { continue; }
                        if (url.hostname !== location.hostname || !/\/c\/[^/]+(?:\/)?$/.test(url.pathname)) continue;
                        if (!(link.innerText || link.textContent || '').trim()) continue;
                        const lr = link.getBoundingClientRect();
                        if (lr.width < 20 || lr.height < 8) continue;
                        let banner = null, fallback = null;
                        for (let p = link; p && p !== document.body; p = p.parentElement) {
                            const r = p.getBoundingClientRect();
                            if (r.height > 230 || r.width > Math.max(innerWidth, 1200)) break;
                            if (r.width < 130 || r.height < 48) continue;
                            if (courseID(p) !== courseID(link)) break;
                            if (r.height >= 68 && r.height <= 210 && r.width >= lr.width * .9) fallback = p;
                            const style = getComputedStyle(p);
                            const hasArt = style.backgroundImage !== 'none' || [...p.querySelectorAll('img')].some(img => {
                                const ir = img.getBoundingClientRect();
                                return ir.width >= r.width * .68 && ir.height >= r.height * .5;
                            });
                            if (hasArt) { banner = p; break; }
                        }
                        banner = banner || fallback;
                        if (!banner) {
                            link.setAttribute('data-astra-banner-text','');
                            continue;
                        }
                        banner.setAttribute('data-astra-banner','');
                        for (const img of banner.querySelectorAll('img')) {
                            const ir = img.getBoundingClientRect(), br = banner.getBoundingClientRect();
                            if (ir.width >= br.width * .68 && ir.height >= br.height * .5) img.setAttribute('data-astra-banner-image','');
                        }
                        for (const el of [link, ...banner.querySelectorAll('a,span,div,h1,h2,h3,p')]) {
                            if (!(el instanceof HTMLElement) || ![...el.childNodes].some(n => n.nodeType === Node.TEXT_NODE && n.textContent.trim())) continue;
                            el.setAttribute('data-astra-banner-text','');
                        }
                        link.setAttribute('data-astra-banner-text','');
                    }
                }
                function sync() {
                    style(); contrastBanners(); theme();
                    if (!home() || touch) return;
                    groups=discover();
                    groups.forEach(applyOrder);
                }
                function queue() { if (!frame) frame=requestAnimationFrame(()=>{frame=0;sync();}); }
                function locate(el) {
                    for (const g of groups) {
                        const card=g.cards.find(c=>c.el===el || c.el.contains(el));
                        if (card) return {g,card};
                    }
                    return null;
                }
                function cleanup() {
                    clearTimeout(timer); timer=null;
                    if (touch) {
                        touch.card.el.removeAttribute('data-astra-dragging');
                        touch.target?.el.removeAttribute('data-astra-target');
                    }
                    touch=null;queue();
                }
                function moveOrder(t) {
                    if (!t.target || t.target.id===t.card.id) return;
                    const ids=ordered(t.g).map(c=>c.id);
                    const from=ids.indexOf(t.card.id),to=ids.indexOf(t.target.id);
                    if (from<0||to<0) return;
                    ids.splice(from,1);ids.splice(to,0,t.card.id);
                    try { const previous=stored().filter(id=>!ids.includes(id));localStorage.setItem(accountKey(),JSON.stringify(ids.concat(previous))); } catch (_) {}
                    // Apply immediately even if local storage is unavailable.
                    ids.forEach((id,i)=>t.g.cards.find(c=>c.id===id)?.el.style.setProperty('order',String(i),'important'));
                }
                window.addEventListener('touchstart', e=>{
                    if (!home() || e.touches.length!==1 || interactive(e.target)) return;
                    const match=locate(e.target);
                    // Suppress Google's custom reorder on the course home, even if its DOM changes.
                    e.stopImmediatePropagation();
                    if (!match) return;
                    cleanup();
                    const p=e.touches[0];
                    touch={...match,x:p.clientX,y:p.clientY,armed:false,target:null};
                    timer=setTimeout(()=>{
                        if (!touch) return;
                        touch.armed=true;
                        touch.card.el.setAttribute('data-astra-dragging','');
                    },500);
                },{capture:true,passive:true});
                window.addEventListener('touchmove',e=>{
                    if (!home() || interactive(e.target)) return;
                    e.stopImmediatePropagation();
                    if (!touch || e.touches.length!==1) return;
                    const p=e.touches[0];
                    if (!touch.armed) {
                        if (Math.hypot(p.clientX-touch.x,p.clientY-touch.y)>9) cleanup();
                        return;
                    }
                    if (e.cancelable) e.preventDefault();
                    const hovered=touch.g.cards.find(c=>{
                        const r=c.el.getBoundingClientRect();
                        return p.clientX>=r.left-12&&p.clientX<=r.right+12&&p.clientY>=r.top&&p.clientY<=r.bottom;
                    });
                    if (touch.target!==hovered) {
                        touch.target?.el.removeAttribute('data-astra-target');
                        touch.target=hovered||null;
                        if (hovered && hovered.id!==touch.card.id) hovered.el.setAttribute('data-astra-target','');
                    }
                    if(p.clientY<85) window.scrollBy(0,-12);
                    else if(p.clientY>innerHeight-85) window.scrollBy(0,12);
                },{capture:true,passive:false});
                window.addEventListener('touchend',e=>{
                    if (!home() || interactive(e.target)) return;
                    e.stopImmediatePropagation();
                    if (touch?.armed) {
                        if(e.cancelable)e.preventDefault();
                        suppressUntil=Date.now()+700;
                        moveOrder(touch);
                    }
                    cleanup();
                },{capture:true,passive:false});
                window.addEventListener('touchcancel',cleanup,{capture:true,passive:true});
                for (const name of ['pointerdown','pointermove','pointerup','pointercancel','mousedown','mousemove','mouseup']) {
                    window.addEventListener(name,e=>{if(home()&&!interactive(e.target))e.stopImmediatePropagation();},{capture:true,passive:true});
                }
                window.addEventListener('dragstart',e=>{if(home()&&!interactive(e.target)){e.preventDefault();e.stopImmediatePropagation();}},{capture:true});
                window.addEventListener('contextmenu',e=>{if(home()&&locate(e.target)){e.preventDefault();e.stopImmediatePropagation();}},{capture:true});
                window.addEventListener('click',e=>{if(home()&&Date.now()<suppressUntil){e.preventDefault();e.stopImmediatePropagation();}},{capture:true});
                const boot=()=>{
                    sync();
                    new MutationObserver(queue).observe(root(),{subtree:true,childList:true,attributes:true,attributeFilter:['class','aria-expanded']});
                    setTimeout(queue,300); setTimeout(queue,1200); setTimeout(queue,2500);
                    window.addEventListener('resize',queue);
                    document.addEventListener('load',e=>{if(e.target instanceof HTMLImageElement)queue();},true);
                    window.addEventListener('popstate',queue);
                    window.addEventListener('hashchange',queue);
                };
                if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',boot,{once:true});else boot();
            })();
            """#
            config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = !classroom
        view.scrollView.delaysContentTouches = classroom
        view.scrollView.canCancelContentTouches = true
        if classroom {
            view.navigationDelegate = context.coordinator
            view.scrollView.isDirectionalLockEnabled = true
            view.isOpaque = false
            view.backgroundColor = .black
            view.scrollView.backgroundColor = .black
        }
        view.load(URLRequest(url: url))
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
