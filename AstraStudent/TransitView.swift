import SwiftUI
import CoreLocation
import WebKit
import Combine
import UIKit

@MainActor
final class TransitLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var coordinate: CLLocationCoordinate2D?
    @Published var locating = false
    @Published var status = ""
    private let manager = CLLocationManager()
    private var pending = false
    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }
    func locate() {
        coordinate = nil
        pending = true
        locating = true
        status = "Визначаємо місцезнаходження…"
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        default: denied()
        }
    }
    private func denied() {
        pending = false
        locating = false
        status = "Доступ до геолокації вимкнено. Введіть адресу вручну або дозвольте доступ у налаштуваннях iOS."
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard pending else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        case .denied, .restricted: denied()
        default: break
        }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard pending else { return }
        pending = false
        locating = false
        guard let location = locations.last, location.horizontalAccuracy >= 0 else {
            status = "Не вдалося визначити місце. Введіть адресу вручну."
            return
        }
        coordinate = location.coordinate
        status = "Місцезнаходження визначено"
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard pending else { return }
        pending = false
        locating = false
        status = "Не вдалося визначити місце. Спробуйте ще раз або введіть адресу."
    }
    func clear() {
        pending = false
        manager.stopUpdatingLocation()
        coordinate = nil
        locating = false
        status = ""
    }
}

private struct GoogleMapsBrowser: View {
    let url: URL
    let accent: Color
    @Environment(\.dismiss) private var dismiss
    @State private var loading = true
    @State private var error: String?
    @State private var reload = UUID()
    @State private var desktopMode = UIDevice.current.userInterfaceIdiom == .pad
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: {
                    Label("Назад", systemImage: "chevron.left").font(.headline)
                }
                Spacer()
                VStack(spacing: 3) {
                    Text("Google Maps").font(.headline)
                    Text("Маршрут у Astra").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Button { error = nil; loading = true; reload = UUID() } label: {
                    Image(systemName: "arrow.clockwise").font(.title3)
                }.accessibilityLabel("Оновити карту")
            }.padding(15)
            if loading { ProgressView().controlSize(.small).padding(8) }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.orange).padding(12)
            }
            HStack {
                Button {
                    desktopMode.toggle(); error = nil; loading = true; reload = UUID()
                } label: {
                    Label(desktopMode ? "Мобільна версія" : "Версія для ПК", systemImage: desktopMode ? "iphone" : "desktopcomputer").font(.caption)
                }
                Spacer()
            }.padding(.horizontal, 15).padding(.bottom, 8)
            InternalMapsWebView(url: url, desktopMode: desktopMode, loading: $loading, error: $error).id(reload)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.background(Color.black).preferredColorScheme(.dark).tint(accent)
    }
}
private struct InternalMapsWebView: UIViewRepresentable {
    let url: URL
    let desktopMode: Bool
    @Binding var loading: Bool
    @Binding var error: String?
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.preferredContentMode = desktopMode ? .desktop : .mobile
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.allowsLinkPreview = false
        web.allowsBackForwardNavigationGestures = true
        web.load(URLRequest(url: url))
        return web
    }
    func updateUIView(_ web: WKWebView, context: Context) { context.coordinator.parent = self }
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: InternalMapsWebView
        init(parent: InternalMapsWebView) { self.parent = parent }
        private func allowed(_ url: URL) -> Bool {
            if url.absoluteString == "about:blank" { return true }
            guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
            return host == "google.com" || host.hasSuffix(".google.com") || host == "google.com.ua" || host.hasSuffix(".google.com.ua") || host == "googleusercontent.com" || host.hasSuffix(".googleusercontent.com") || host == "gstatic.com" || host.hasSuffix(".gstatic.com")
        }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url, allowed(url) else {
                decisionHandler(.cancel)
                return
            }
            if action.targetFrame == nil || (action.targetFrame?.isMainFrame == true && action.navigationType == .linkActivated) {
                decisionHandler(.cancel)
                webView.load(action.request)
                return
            }
            decisionHandler(.allow)
        }
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url, allowed(url) { webView.load(action.request) }
            return nil
        }
        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.loading = true; parent.error = nil
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { parent.loading = false }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(error) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail(error) }
        private func fail(_ error: Error) {
            if (error as NSError).code == NSURLErrorCancelled { return }
            parent.loading = false
            parent.error = "Не вдалося завантажити карту. Перевірте інтернет та натисніть «Оновити»."
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            parent.loading = false
            parent.error = "Карта призупинилася. Натисніть «Оновити»."
        }
    }
}
private struct GoogleMapsPage: Identifiable {
    let id = UUID()
    let url: URL
}

struct LegacyTransitView: View {
    let accent: Color
    let glass: Bool
    @StateObject private var location = TransitLocation()
    @State private var start: String
    @State private var destination: String
    init(accent: Color, glass: Bool, initialOrigin: String = "", initialDestination: String = "") {
        self.accent = accent
        self.glass = glass
        _start = State(initialValue: initialOrigin)
        _destination = State(initialValue: initialDestination)
    }
    @State private var mode = "transit"
    @State private var page: GoogleMapsPage?
    @State private var inlineMap: GoogleMapsPage?
    @State private var inlineLoading = false
    @State private var inlineDesktopMode = UIDevice.current.userInterfaceIdiom == .pad
    @State private var inlineError: String?
    private enum Field: Hashable { case start, destination }
    @FocusState private var editing: Field?

    private var cleanStart: String { start.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cleanDestination: String { destination.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var coordinateString: String? {
        location.coordinate.map { "\($0.latitude),\($0.longitude)" }
    }
    private var origin: String { coordinateString ?? cleanStart }

    private func open(_ url: URL?) {
        guard let url else { return }
        editing = nil
        page = GoogleMapsPage(url: url)
    }
    private func buildInlineRoute() {
        guard !cleanDestination.isEmpty, !origin.isEmpty, let url = GoogleTransitURLs.directions(origin: origin, destination: cleanDestination, mode: mode) else { return }
        editing = nil
        inlineError = nil
        inlineLoading = true
        inlineMap = GoogleMapsPage(url: url)
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Маршрути").font(.largeTitle.bold())
                        Text("Google Maps · громадський транспорт")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "map.fill").font(.title).foregroundStyle(accent)
                }
                card {
                    HStack {
                        Label("Початок маршруту", systemImage: "location.circle.fill")
                            .font(.headline).foregroundStyle(accent)
                        Spacer()
                        if location.locating { ProgressView().tint(accent) }
                    }
                    Button {
                        editing = nil
                        start = ""
                        location.locate()
                    } label: {
                        Label("Моє місцезнаходження", systemImage: "location.fill")
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
                    .disabled(location.locating)
                    TextField("Або введіть адресу та місто", text: $start)
                        .textFieldStyle(.roundedBorder)
                        .focused($editing, equals: .start)
                        .onChange(of: start) { _, text in
                            if !text.isEmpty { location.clear() }
                        }
                    if !location.status.isEmpty {
                        Text(location.status).font(.footnote).foregroundStyle(location.coordinate != nil ? accent : .secondary)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("Карта маршруту", systemImage: "map").font(.subheadline.weight(.semibold))
                            Spacer()
                            if inlineLoading { ProgressView().controlSize(.small) }
                            if let item = inlineMap {
                                Button { inlineError = nil; inlineLoading = true; inlineMap = GoogleMapsPage(url: item.url) } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Оновити карту")
                                Button { inlineDesktopMode.toggle(); inlineError = nil; inlineLoading = true; inlineMap = GoogleMapsPage(url: item.url) } label: { Image(systemName: inlineDesktopMode ? "iphone" : "desktopcomputer") }.accessibilityLabel(inlineDesktopMode ? "Мобільна версія" : "Версія для ПК")
                                Button { page = item } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }.accessibilityLabel("На весь екран")
                            }
                        }
                        if let item = inlineMap {
                            InternalMapsWebView(url: item.url, desktopMode: inlineDesktopMode, loading: $inlineLoading, error: $inlineError)
                                .id(item.id)
                                .frame(height: UIDevice.current.userInterfaceIdiom == .pad ? 420 : 400)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                            if let inlineError { Text(inlineError).font(.caption).foregroundStyle(.orange) }
                        } else {
                            VStack(spacing: 10) {
                                Image(systemName: "map").font(.system(size: 36)).foregroundStyle(accent)
                                Text("Вкажіть початок і пункт призначення").font(.caption).foregroundStyle(.secondary)
                                Text("Маршрут з’явиться тут").font(.subheadline.weight(.medium))
                            }.frame(maxWidth: .infinity).frame(height: 160)
                                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                    Divider()
                    Label("Пункт призначення", systemImage: "mappin.and.ellipse")
                        .font(.headline).foregroundStyle(accent)
                    TextField("Адреса, назва місця або зупинка", text: $destination)
                        .textFieldStyle(.roundedBorder)
                        .focused($editing, equals: .destination)
                        .submitLabel(.go)
                        .onSubmit { buildInlineRoute() }
                    Picker("Спосіб пересування", selection: $mode) {
                        Label("Транспорт", systemImage: "bus.fill").tag("transit")
                        Label("Пішки", systemImage: "figure.walk").tag("walking")
                        Label("Авто", systemImage: "car.fill").tag("driving")
                    }.pickerStyle(.segmented)
                    Button {
                        buildInlineRoute()
                    } label: {
                        Label("Побудувати маршрут", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                            .frame(maxWidth: .infinity).padding(.vertical, 7)
                    }.buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
                        .disabled(cleanDestination.isEmpty || origin.isEmpty || location.locating)

                }
                card {
                    Label("Зупинки та карта", systemImage: "bus.fill").font(.headline).foregroundStyle(accent)
                    Button {
                        open(GoogleTransitURLs.stops(near: origin))
                    } label: {
                        shortcut("Найближчі зупинки", note: "Пошук у Google Maps", icon: "bus")
                    }.buttonStyle(.plain).disabled(origin.isEmpty || location.locating)
                    Divider()
                    Button {
                        open(GoogleTransitURLs.map(center: coordinateString))
                    } label: {
                        shortcut("Карта громадського транспорту", note: "Шар транспорту Google Maps", icon: "map")
                    }.buttonStyle(.plain)
                    Divider()
                    Button {
                        open(GoogleTransitURLs.directions(origin: "", destination: "", mode: "transit"))
                    } label: {
                        shortcut("Повні Google Maps", note: "Самостійний пошук місць та маршрутів", icon: "magnifyingglass")
                    }.buttonStyle(.plain)
                }
                Text("Усі карти, зупинки, номери маршрутів, час та пересадки надає Google Maps, якщо дані доступні в місті. Геолокація запитується лише за кнопкою; координати та адреси передаються Google при відкритті карти або маршруту. Потрібен інтернет. Карта відкривається у вікні Astra.")
                    .font(.caption).foregroundStyle(.secondary)
                Button(role: .destructive) {
                    location.clear(); start = ""; destination = ""; mode = "transit"; inlineMap = nil; inlineError = nil; inlineLoading = false
                } label: { Label("Очистити маршрут", systemImage: "trash") }.font(.footnote)
            }.padding(18).frame(maxWidth: 850).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .fullScreenCover(item: $page) { item in GoogleMapsBrowser(url: item.url, accent: accent) }
    }
    private func shortcut(_ title: String, note: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(accent).frame(width: 34)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical, 7).contentShape(Rectangle())
    }
    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 13, content: content)
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background { RoundedRectangle(cornerRadius: 22).fill(glass ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(Color.black.opacity(0.8))) }
            .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.12), lineWidth: 1) }
    }
}
