import SwiftUI
import CoreLocation
import SafariServices
import Combine

@MainActor
private final class TransitLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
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

private struct GoogleMapsBrowser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let config = SFSafariViewController.Configuration()
        config.barCollapsingEnabled = false
        let view = SFSafariViewController(url: url, configuration: config)
        view.dismissButtonStyle = .close
        return view
    }
    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}
private struct GoogleMapsPage: Identifiable {
    let id = UUID()
    let url: URL
}

struct TransitView: View {
    let accent: Color
    let glass: Bool
    @StateObject private var location = TransitLocation()
    @State private var start = ""
    @State private var destination = ""
    @State private var mode = "transit"
    @State private var page: GoogleMapsPage?
    private enum Field: Hashable { case start, destination }
    @FocusState private var editing: Field?
    @Environment(\.openURL) private var openURL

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
                    Divider()
                    Label("Пункт призначення", systemImage: "mappin.and.ellipse")
                        .font(.headline).foregroundStyle(accent)
                    TextField("Адреса, назва місця або зупинка", text: $destination)
                        .textFieldStyle(.roundedBorder)
                        .focused($editing, equals: .destination)
                        .submitLabel(.go)
                        .onSubmit { open(GoogleTransitURLs.directions(origin: origin, destination: cleanDestination, mode: mode)) }
                    Picker("Спосіб пересування", selection: $mode) {
                        Label("Транспорт", systemImage: "bus.fill").tag("transit")
                        Label("Пішки", systemImage: "figure.walk").tag("walking")
                        Label("Авто", systemImage: "car.fill").tag("driving")
                    }.pickerStyle(.segmented)
                    Button {
                        open(GoogleTransitURLs.directions(origin: origin, destination: cleanDestination, mode: mode))
                    } label: {
                        Label("Побудувати маршрут", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                            .frame(maxWidth: .infinity).padding(.vertical, 7)
                    }.buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
                        .disabled(cleanDestination.isEmpty || location.locating)
                    Button {
                        if let url = GoogleTransitURLs.directions(origin: origin, destination: cleanDestination, mode: mode) {
                            openURL(url)
                        }
                    } label: { Label("Відкрити маршрут у Google Maps", systemImage: "arrow.up.right") }
                        .disabled(cleanDestination.isEmpty || location.locating)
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
                Text("Усі карти, зупинки, номери маршрутів, час та пересадки надає Google Maps, якщо дані доступні в місті. Геолокація запитується лише за кнопкою; координати та адреси передаються Google при відкритті карти або маршруту. Потрібен інтернет.")
                    .font(.caption).foregroundStyle(.secondary)
                Button(role: .destructive) {
                    location.clear(); start = ""; destination = ""; mode = "transit"
                } label: { Label("Очистити маршрут", systemImage: "trash") }.font(.footnote)
            }.padding(18).frame(maxWidth: 850).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .fullScreenCover(item: $page) { item in GoogleMapsBrowser(url: item.url).ignoresSafeArea() }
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
