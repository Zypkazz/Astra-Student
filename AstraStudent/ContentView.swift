import SwiftUI
import WebKit
import UIKit
import PhotosUI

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
    @AppStorage("reverseTrain") private var reverse = false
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
                    case .classroom: browser("Google Classroom", "https://classroom.google.com/")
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
                    Text("0.1 BETA").font(.caption.monospaced()).foregroundStyle(.secondary)
                }.padding(.top,20)
                Text(Date.now,format:.dateTime.weekday(.wide).day().month(.wide)).foregroundStyle(.secondary)
                tile("01 / УНІВЕРСИТЕТ","Розклад занять","Європейський університет",.university)
                tile("02 / ТРАНСПОРТ","Буча ↔ Святошин","Розклад електричок",.trains)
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
    private func browser(_ title:String,_ address:String) -> some View {
        VStack(spacing:10) {
            HStack {
                Text(title).font(.title2.bold())
                Spacer()
                Link(destination:URL(string:address)!) { Image(systemName:"safari").font(.title2) }
            }.padding(.horizontal,18).padding(.top,14)
            WebPage(url:URL(string:address)!).id(address).clipShape(RoundedRectangle(cornerRadius:16)).padding(.horizontal,10)
        }
    }
    private var trains: some View {
        VStack(spacing:10) {
            HStack {
                Text(reverse ? "Святошин → Буча" : "Буча → Святошин").font(.headline)
                Spacer()
                Button { reverse.toggle() } label: { Image(systemName:"arrow.left.arrow.right").padding(10) }
            }.padding(.horizontal,18).padding(.top,14)
            browser("Електрички",reverse ? "https://reiky.app/stations/sviatoshyn/bucha" : "https://railukraine.com/uk/rozklad-elektrychok/bucha/sviatoshyn")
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
                Text("ASTRA STUDENT 0.1 BETA").font(.caption.monospaced()).foregroundStyle(.secondary)
            }.padding(20)
        }
    }
}
private struct WebPage: UIViewRepresentable {
    let url: URL
    func makeUIView(context:Context) -> WKWebView {
        let view = WKWebView()
        view.allowsBackForwardNavigationGestures = true
        view.load(URLRequest(url:url))
        return view
    }
    func updateUIView(_ view:WKWebView,context:Context) {}
}
