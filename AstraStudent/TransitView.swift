import SwiftUI
import MapKit
import CoreLocation
import SafariServices
import Combine

private struct NearbyStop: Identifiable {
    let id = UUID()
    let name: String
    let coordinate: CLLocationCoordinate2D
    let distance: CLLocationDistance
}

@MainActor
private final class TransitModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var origin: CLLocation?
    @Published var originLabel = ""
    @Published var stops: [NearbyStop] = []
    @Published var status = ""
    @Published var locating = false
    @Published var searching = false
    private let manager = CLLocationManager()
    private var pending = false
    private var searchTask: Task<Void, Never>?
    private var requestID = UUID()
    private var geocoder = CLGeocoder()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }
    func locate() {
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
        status = "Немає доступу до геолокації. Введіть адресу або дозвольте доступ у Налаштуваннях iOS."
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard pending else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        case .restricted, .denied: denied()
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
        setOrigin(location, label: "Моє місцезнаходження")
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard pending else { return }
        pending = false
        locating = false
        status = "Геолокація недоступна. Спробуйте ще раз або введіть адресу."
    }
    func findAddress(_ address: String) {
        let query = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        pending = false
        manager.stopUpdatingLocation()
        geocoder.cancelGeocode()
        searchTask?.cancel()
        let token = UUID()
        requestID = token
        locating = true
        searching = false
        origin = nil
        originLabel = ""
        stops = []
        status = "Шукаємо адресу…"
        Task {
            do {
                let places = try await geocoder.geocodeAddressString(query)
                guard requestID == token else { return }
                locating = false
                guard let place = places.first, let location = place.location else {
                    status = "Адресу не знайдено. Додайте назву міста."
                    return
                }
                let label = [place.name, place.locality].compactMap { $0 }.joined(separator: ", ")
                setOrigin(location, label: label.isEmpty ? query : label)
            } catch {
                guard requestID == token else { return }
                locating = false
                status = "Не вдалося знайти адресу. Перевірте написання та інтернет."
            }
        }
    }
    private func setOrigin(_ location: CLLocation, label: String) {
        origin = location
        originLabel = label
        stops = []
        searchNearby()
    }
    func searchNearby() {
        guard let origin else { return }
        searchTask?.cancel()
        let token = UUID()
        requestID = token
        searching = true
        status = "Шукаємо зупинки громадського транспорту…"
        searchTask = Task {
            do {
                let request = MKLocalPointsOfInterestRequest(center: origin.coordinate, radius: 2500)
                request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.publicTransport])
                let result = try await MKLocalSearch(request: request).start()
                guard !Task.isCancelled, requestID == token else { return }
                stops = result.mapItems.compactMap { item in
                    guard let name = item.name, let location = item.placemark.location else { return nil }
                    let distance = origin.distance(from: location)
                    guard distance <= 2500 else { return nil }
                    return NearbyStop(name: name, coordinate: location.coordinate, distance: distance)
                }.sorted { $0.distance < $1.distance }.prefix(8).map { $0 }
                searching = false
                status = stops.isEmpty ? "Поблизу не знайдено зупинок у базі Apple Maps. Маршрут можна перевірити в Google Maps." : ""
            } catch {
                guard !Task.isCancelled, requestID == token else { return }
                searching = false
                status = "Не вдалося завантажити зупинки Apple Maps. Спробуйте оновити."
            }
        }
    }
    func clear() {
        pending = false
        requestID = UUID()
        manager.stopUpdatingLocation()
        searchTask?.cancel()
        geocoder.cancelGeocode()
        origin = nil
        originLabel = ""
        stops = []
        status = ""
        locating = false
        searching = false
    }
}

private struct TransitBrowser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let view = SFSafariViewController(url: url)
        view.preferredControlTintColor = .systemIndigo
        view.dismissButtonStyle = .close
        return view
    }
    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}

private struct TransitLink: Identifiable {
    let id = UUID()
    let url: URL
}

struct TransitView: View {
    let accent: Color
    let glass: Bool
    @StateObject private var model = TransitModel()
    @State private var start = ""
    @State private var destination = ""
    @State private var browser: TransitLink?
    @State private var camera: MapCameraPosition = .automatic
    @Environment(\.openURL) private var openURL
    private var cleanStart: String { start.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cleanDestination: String { destination.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var originValue: String {
        if let origin = model.origin {
            return "\(origin.coordinate.latitude),\(origin.coordinate.longitude)"
        }
        return cleanStart
    }
    private func directions(mode: String = "transit", stop: NearbyStop? = nil) -> URL? {
        let origin = originValue
        let dest = stop.map { "\($0.coordinate.latitude),\($0.coordinate.longitude)" } ?? cleanDestination
        guard !origin.isEmpty, !dest.isEmpty else { return nil }
        var components = URLComponents(string: "https://www.google.com/maps/dir/")
        components?.queryItems = [
            URLQueryItem(name: "api", value: "1"),
            URLQueryItem(name: "origin", value: origin),
            URLQueryItem(name: "destination", value: dest),
            URLQueryItem(name: "travelmode", value: mode)
        ]
        return components?.url
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Маршрути").font(.largeTitle.bold())
                        Text("Громадський транспорт").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "map.fill").font(.title2).foregroundStyle(accent)
                }
                card {
                    Label("Звідки", systemImage: "location.circle").font(.headline).foregroundStyle(accent)
                    Button { model.locate() } label: {
                        Label("Моє місцезнаходження", systemImage: "location.fill")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
                    TextField("Або введіть адресу та місто", text: $start)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: start) { _, _ in if model.origin != nil || model.locating { model.clear() } }
                        .onSubmit { model.findAddress(cleanStart) }
                    Button("Знайти зупинки біля адреси") { model.findAddress(cleanStart) }
                        .disabled(cleanStart.isEmpty || model.locating)
                    if !model.originLabel.isEmpty {
                        Label(model.originLabel, systemImage: "checkmark.circle.fill")
                            .font(.subheadline).foregroundStyle(accent)
                    }
                    if model.locating || model.searching { ProgressView().tint(accent) }
                    if !model.status.isEmpty { Text(model.status).font(.footnote).foregroundStyle(.secondary) }
                }
                if let location = model.origin {
                    Map(position: $camera) {
                        Marker("Початок", systemImage: "location.fill", coordinate: location.coordinate).tint(accent)
                        ForEach(model.stops) { stop in
                            Marker(stop.name, systemImage: "bus.fill", coordinate: stop.coordinate)
                        }
                    }.mapStyle(.standard).frame(height: 260)
                        .clipShape(RoundedRectangle(cornerRadius: 22))
                        .onAppear { centerMap(location) }
                        .onChange(of: model.originLabel) { _, _ in if let origin = model.origin { centerMap(origin) } }
                    if !model.stops.isEmpty {
                        card {
                            HStack {
                                Label("Найближчі зупинки", systemImage: "bus").font(.headline)
                                Spacer()
                                Button { model.searchNearby() } label: { Image(systemName: "arrow.clockwise") }
                            }
                            Text("Відстань по прямій · Apple Maps").font(.caption).foregroundStyle(.secondary)
                            ForEach(model.stops) { stop in
                                Button {
                                    if let url = directions(mode: "walking", stop: stop) { browser = TransitLink(url: url) }
                                } label: {
                                    HStack {
                                        Image(systemName: "bus.fill").foregroundStyle(accent)
                                        Text(stop.name).foregroundStyle(.white)
                                        Spacer()
                                        Text("\(Int(stop.distance)) м").font(.caption).foregroundStyle(.secondary)
                                        Image(systemName: "arrow.up.right").font(.caption)
                                    }.padding(.vertical, 7)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                card {
                    Label("Куди", systemImage: "mappin.and.ellipse").font(.headline).foregroundStyle(accent)
                    TextField("Адреса або назва місця та місто", text: $destination)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        if let url = directions() { browser = TransitLink(url: url) }
                    } label: {
                        Label("Побудувати маршрут", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }.buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
                        .disabled(directions() == nil || model.locating)
                    Button {
                        if let url = directions() { openURL(url) }
                    } label: { Label("Відкрити в Google Maps", systemImage: "arrow.up.right") }
                        .disabled(directions() == nil || model.locating)
                    Text("Google Maps показує доступні маршрути, номери транспорту, зупинки та пересадки, якщо є дані для вашого міста. Початкова та кінцева точки передаються Google лише коли ви відкриваєте маршрут.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(role: .destructive) { model.clear(); start = ""; destination = "" } label: {
                    Label("Очистити маршрут", systemImage: "trash")
                }.font(.footnote)
            }.padding(18).frame(maxWidth: 850).frame(maxWidth: .infinity)
        }
        .sheet(item: $browser) { link in TransitBrowser(url: link.url).ignoresSafeArea() }
        .onDisappear { model.clear() }
    }
    private func centerMap(_ location: CLLocation) {
        camera = .region(MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 1800, longitudinalMeters: 1800))
    }
    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 13, content: content)
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background { RoundedRectangle(cornerRadius: 22).fill(glass ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(Color.black.opacity(0.8))) }
            .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.12), lineWidth: 1) }
    }
}
