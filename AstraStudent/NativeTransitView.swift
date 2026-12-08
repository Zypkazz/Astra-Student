import SwiftUI
import GoogleMaps
import CoreLocation
import Security

// Credentials are entered locally by the authorized project owner, never committed.
private enum TransitKeys {
    static let service = "com.astrastudent.maps"
    static func get(_ name: String) -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: name, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    static func save(_ name: String, _ value: String) -> Bool {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: name]
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: Data(value.utf8)] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
@MainActor
private enum MapsBootstrap {
    static var activeKey: String?
    static func initialize(_ key: String) -> Bool {
        if let activeKey { return activeKey == key }
        guard !key.isEmpty, GMSServices.provideAPIKey(key) else { return false }
        activeKey = key
        return true
    }
}
private struct RouteResult: Decodable {
    struct TextValue: Decodable { let text: String? }
    struct Localized: Decodable { let duration: TextValue?; let distance: TextValue?; let transitFare: TextValue? }
    struct Line: Decodable { let nameShort: String?; let name: String? }
    struct Stop: Decodable { let name: String? }
    struct Stops: Decodable { let departureStop: Stop?; let arrivalStop: Stop?; let departureTime: String?; let arrivalTime: String? }
    struct Time: Decodable { let time: TextValue? }
    struct TransitTimes: Decodable { let departureTime: Time?; let arrivalTime: Time? }
    struct Transit: Decodable {
        let transitLine: Line?
        let stopDetails: Stops?
        let localizedValues: TransitTimes?
        let headsign: String?
        let stopCount: Int?
    }
    struct Step: Decodable {
        struct Navigation: Decodable { let instructions: String? }
        let travelMode: String?
        let staticDuration: String?
        let navigationInstruction: Navigation?
        let transitDetails: Transit?
        let localizedValues: Localized?
    }
    struct Leg: Decodable { let steps: [Step]? }
    struct Polyline: Decodable { let encodedPolyline: String? }
    let distanceMeters: Int?
    let duration: String?
    let polyline: Polyline?
    let localizedValues: Localized?
    let legs: [Leg]?
    var steps: [Step] { (legs ?? []).flatMap { $0.steps ?? [] } }
    var minutes: String {
        if let value = localizedValues?.duration?.text { return value }
        let seconds = Double(duration?.dropLast() ?? "") ?? 0
        return "\(Int((seconds / 60).rounded())) хв"
    }
    var lineNames: [String] {
        steps.compactMap { $0.transitDetails?.transitLine?.nameShort ?? $0.transitDetails?.transitLine?.name }
    }
}
private struct RouteResponse: Decodable { let routes: [RouteResult]? }

private actor NativeRoutesClient {
    static let shared = NativeRoutesClient()
    private var verifiedKey: String?
    private let endpoint = URL(string: "https://routes.googleapis.com/directions/v2:computeRoutes")!
    private let fields = "routes.distanceMeters,routes.duration,routes.polyline.encodedPolyline,routes.localizedValues,routes.legs.steps.travelMode,routes.legs.steps.staticDuration,routes.legs.steps.navigationInstruction,routes.legs.steps.transitDetails,routes.legs.steps.localizedValues"
    enum Failure: LocalizedError {
        case unsafeKey, missingKey, http(Int), response
        var errorDescription: String? {
            switch self {
            case .unsafeKey: return "Ключ Routes API не підтвердив обмеження iOS. Потрібен захищений сервер або ключ із перевіреним обмеженням."
            case .missingKey: return "Не налаштовано ключ Routes API."
            case .http(let status): return "Google Routes: HTTP \(status). Перевірте API, дозволи, квоти та білінг."
            case .response: return "Некоректна відповідь Google Routes."
            }
        }
    }
    private func call(key: String, bundle: String, body: [String: Any], mask: String) async throws -> (Data, Int) {
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"; req.timeoutInterval = 25
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "X-Goog-Api-Key")
        req.setValue(bundle, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        req.setValue(mask, forHTTPHeaderField: "X-Goog-FieldMask")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw Failure.response }
        return (data, http.statusCode)
    }
    func routes(key: String, origin: String, destination: String, mode: String) async throws -> [RouteResult] {
        guard !key.isEmpty else { throw Failure.missingKey }
        // Never send a user's addresses until the endpoint demonstrably rejects a mismatched bundle ID.
        if verifiedKey != key {
            let probe: [String: Any] = ["origin": ["address": "Kyiv, Ukraine"], "destination": ["address": "Lviv, Ukraine"], "travelMode": "DRIVE"]
            let (data, status) = try await call(key: key, bundle: "invalid.astra.restriction.check", body: probe, mask: "routes.duration")
            guard status == 403, String(data: data, encoding: .utf8)?.contains("API_KEY_IOS_APP_BLOCKED") == true else { throw Failure.unsafeKey }
            verifiedKey = key
        }
        func waypoint(_ value: String) -> [String: Any] {
            let components = value.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if components.count == 2, (-90...90).contains(components[0]), (-180...180).contains(components[1]) {
                return ["location": ["latLng": ["latitude": components[0], "longitude": components[1]]]]
            }
            return ["address": value]
        }
        let body: [String: Any] = ["origin": waypoint(origin), "destination": waypoint(destination), "travelMode": mode, "computeAlternativeRoutes": true, "languageCode": "uk", "units": "METRIC"]
        let (data, status) = try await call(key: key, bundle: Bundle.main.bundleIdentifier ?? "com.astrastudent.astrastudent", body: body, mask: fields)
        guard status == 200 else { throw Failure.http(status) }
        return try JSONDecoder().decode(RouteResponse.self, from: data).routes ?? []
    }
}
private struct NativeGoogleMap: UIViewRepresentable {
    let origin: CLLocationCoordinate2D?
    let destination: CLLocationCoordinate2D?
    let route: String?
    let selecting: Bool
    let picked: (CLLocationCoordinate2D) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> GMSMapView {
        let options = GMSMapViewOptions()
        let center = origin ?? CLLocationCoordinate2D(latitude: 50.45, longitude: 30.52)
        options.camera = GMSCameraPosition(latitude: center.latitude, longitude: center.longitude, zoom: 12)
        let map = GMSMapView(options: options)
        map.delegate = context.coordinator
        map.settings.compassButton = true
        return map
    }
    func updateUIView(_ map: GMSMapView, context: Context) {
        let c = context.coordinator
        c.parent = self
        let signature = [origin.map { "\($0.latitude),\($0.longitude)" } ?? "", destination.map { "\($0.latitude),\($0.longitude)" } ?? "", route ?? ""].joined(separator: "|")
        guard signature != c.signature else { return }
        c.signature = signature
        map.clear()
        if let origin { let m = GMSMarker(position: origin); m.title = "Початок"; m.map = map }
        if let destination { let m = GMSMarker(position: destination); m.title = "Пункт призначення"; m.map = map }
        if let route, let path = GMSPath(fromEncodedPath: route), path.count() > 0 {
            let line = GMSPolyline(path: path); line.strokeWidth = 5; line.strokeColor = .systemBlue; line.map = map
            map.animate(with: GMSCameraUpdate.fit(GMSCoordinateBounds(path: path), withPadding: 45))
        } else if let destination {
            map.animate(toLocation: destination)
        } else if let origin {
            map.animate(toLocation: origin)
        }
    }
    final class Coordinator: NSObject, GMSMapViewDelegate {
        var parent: NativeGoogleMap
        var signature: String?
        init(_ parent: NativeGoogleMap) { self.parent = parent }
        func mapView(_ mapView: GMSMapView, didTapAt coordinate: CLLocationCoordinate2D) {
            if parent.selecting { parent.picked(coordinate) }
        }
    }
}
struct TransitView: View {
    let accent: Color
    let glass: Bool
    @StateObject private var location = TransitLocation()
    @State private var start = ""
    @State private var destination = ""
    @State private var pin: CLLocationCoordinate2D?
    @State private var mode = "TRANSIT"
    @State private var routes: [RouteResult] = []
    @State private var selected = 0
    @State private var busy = false
    @State private var error: String?
    @State private var picking = false
    @State private var configuration = false
    @State private var legacy = false
    @State private var mapKey = TransitKeys.get("sdk")
    @State private var routeKey = TransitKeys.get("routes")
    @State private var mapReady = false
    @State private var generation = UUID()
    @FocusState private var editing: Bool
    private var origin: String { location.coordinate.map { "\($0.latitude),\($0.longitude)" } ?? start.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var end: String { pin.map { "\($0.latitude),\($0.longitude)" } ?? destination.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var chosen: RouteResult? { routes.indices.contains(selected) ? routes[selected] : nil }
    private func invalidate() { generation = UUID(); routes = []; selected = 0; busy = false; error = nil }
    private func calculate() async {
        guard !origin.isEmpty, !end.isEmpty, !busy else { return }
        editing = false; picking = false
        let id = UUID(); generation = id; busy = true; error = nil; routes = []; selected = 0
        let source = origin, target = end, travel = mode
        defer { if generation == id { busy = false } }
        do {
            let result = try await NativeRoutesClient.shared.routes(key: routeKey, origin: source, destination: target, mode: travel)
            guard generation == id else { return }
            routes = result
            if result.isEmpty { error = "Google не знайшов доступних маршрутів." }
        } catch {
            if generation == id { self.error = error.localizedDescription }
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                HStack {
                    VStack(alignment: .leading) {
                        Text("Маршрути").font(.largeTitle.bold())
                        Text("Google Maps · Routes API").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { configuration = true } label: { Image(systemName: "gearshape").font(.title2) }
                }
                Label("Початок маршруту", systemImage: "location.circle").foregroundStyle(accent)
                TextField("Адреса та місто", text: $start).textFieldStyle(.roundedBorder).focused($editing)
                    .onChange(of: start) { _, value in if !value.isEmpty { location.clear() }; invalidate() }
                Button { editing = false; start = ""; location.locate(); invalidate() } label: { Label("Моє місцезнаходження", systemImage: "location.fill") }.disabled(location.locating)
                if !location.status.isEmpty { Text(location.status).font(.caption).foregroundStyle(.secondary) }
                if mapReady {
                    NativeGoogleMap(origin: location.coordinate, destination: pin, route: chosen?.polyline?.encodedPolyline, selecting: picking) { coordinate in
                        destination = ""; pin = coordinate; picking = false; invalidate()
                    }.frame(height: UIDevice.current.userInterfaceIdiom == .pad ? 470 : 350).clipShape(RoundedRectangle(cornerRadius: 16))
                    Button { editing = false; picking.toggle() } label: { Label(picking ? "Натисніть на карту" : "Вибрати пункт на карті", systemImage: "mappin.and.ellipse") }.buttonStyle(.bordered)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "map").font(.largeTitle)
                        Text("Налаштуйте Google Maps SDK")
                        Button("Налаштування API") { configuration = true }.buttonStyle(.borderedProminent)
                    }.frame(maxWidth: .infinity).frame(height: 160).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
                Label("Пункт призначення", systemImage: "mappin.circle").foregroundStyle(accent)
                TextField("Адреса, місце або зупинка", text: $destination).textFieldStyle(.roundedBorder).focused($editing)
                    .onChange(of: destination) { _, value in if !value.isEmpty { pin = nil }; invalidate() }
                if let pin { Text(String(format: "📍 %.5f, %.5f", pin.latitude, pin.longitude)).font(.caption).foregroundStyle(.secondary) }
                Picker("Транспорт", selection: $mode) {
                    Label("Транспорт", systemImage: "bus").tag("TRANSIT")
                    Label("Пішки", systemImage: "figure.walk").tag("WALK")
                    Label("Авто", systemImage: "car").tag("DRIVE")
                }.pickerStyle(.segmented).onChange(of: mode) { _, _ in invalidate() }
                Button { Task { await calculate() } } label: {
                    HStack { if busy { ProgressView() }; Text("Побудувати маршрут") }.frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).disabled(!mapReady || routeKey.isEmpty || origin.isEmpty || end.isEmpty || busy || location.locating)
                if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
                ForEach(routes.indices, id: \.self) { index in
                    let item = routes[index]
                    Button { selected = index } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(item.minutes).font(.title2.bold())
                                Spacer()
                                if selected == index { Image(systemName: "checkmark.circle.fill").foregroundStyle(accent) }
                            }
                            if !item.lineNames.isEmpty { Text(item.lineNames.joined(separator: " → ")).font(.headline) }
                            if let distance = item.localizedValues?.distance?.text { Text(distance).font(.caption) }
                            if let fare = item.localizedValues?.transitFare?.text { Text(fare).font(.caption) }
                            else if mode == "TRANSIT" { Text("Вартість не надана Google").font(.caption).foregroundStyle(.secondary) }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(15)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                    }.buttonStyle(.plain)
                }
                if let chosen {
                    Text("Деталі маршруту").font(.headline)
                    ForEach(chosen.steps.indices, id: \.self) { index in
                        let step = chosen.steps[index]
                        VStack(alignment: .leading, spacing: 6) {
                            if let transit = step.transitDetails {
                                Label(transit.transitLine?.nameShort ?? transit.transitLine?.name ?? "Транспорт", systemImage: "bus").font(.headline)
                                if let heading = transit.headsign { Text(heading).font(.caption) }
                                if let stop = transit.stopDetails?.departureStop?.name { Text("Посадка: " + stop) }
                                if let time = transit.localizedValues?.departureTime?.time?.text { Text("Відправлення: " + time).font(.caption) }
                                if let stop = transit.stopDetails?.arrivalStop?.name { Text("Вихід: " + stop) }
                                if let time = transit.localizedValues?.arrivalTime?.time?.text { Text("Прибуття: " + time).font(.caption) }
                                if let count = transit.stopCount { Text("\(count) зупинок").font(.caption) }
                            } else {
                                Label(step.travelMode == "WALK" ? "Пішки" : "Маршрут", systemImage: step.travelMode == "WALK" ? "figure.walk" : "arrow.turn.up.right")
                                if let instruction = step.navigationInstruction?.instructions { Text(instruction).font(.caption) }
                            }
                            if let duration = step.localizedValues?.duration?.text { Text(duration).font(.caption).foregroundStyle(.secondary) }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(12).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                Text("Дані маршрутів: Google Maps. Адреси передаються Google лише після запиту маршруту. Наявність громадського транспорту залежить від покриття Google.").font(.caption).foregroundStyle(.secondary)
                Button("Відкрити резервну веб-версію") { legacy = true }.font(.footnote)
            }.padding(18).frame(maxWidth: 900).frame(maxWidth: .infinity)
        }.scrollDismissesKeyboard(.interactively).tint(accent)
        .onAppear { if !mapKey.isEmpty { mapReady = MapsBootstrap.initialize(mapKey) } }
        .onChange(of: location.coordinate?.latitude) { _, _ in invalidate() }
        .onChange(of: location.coordinate?.longitude) { _, _ in invalidate() }
        .sheet(isPresented: $configuration) {
            NavigationStack {
                Form {
                    Section("Google Maps SDK for iOS") { SecureField("Ключ SDK", text: $mapKey).autocorrectionDisabled().textInputAutocapitalization(.never) }
                    Section("Routes API") { SecureField("Окремий ключ Routes", text: $routeKey).autocorrectionDisabled().textInputAutocapitalization(.never) }
                    Text("Ключі налаштовує уповноважений власник проєкту. Обидва ключі мають бути обмежені відповідним API та iOS Bundle ID. Заміна ключа SDK потребує перезапуску. Routes перевіряє блокування неправильного Bundle ID перед запитом.").font(.caption)
                    Button("Зберегти") {
                        mapKey = mapKey.trimmingCharacters(in: .whitespacesAndNewlines)
                        routeKey = routeKey.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard mapKey != routeKey || mapKey.isEmpty else { error = "Використовуйте два окремих ключі."; return }
                        guard TransitKeys.save("sdk", mapKey), TransitKeys.save("routes", routeKey) else { error = "Не вдалося зберегти в Keychain."; return }
                        invalidate()
                        mapReady = MapsBootstrap.initialize(mapKey)
                        if !mapReady && !mapKey.isEmpty { error = "Перезапустіть Astra після зміни ключа SDK." }
                        configuration = false
                    }
                    if let error { Text(error).font(.caption).foregroundStyle(.orange) }
                }.navigationTitle("Google Maps API").toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрити") { mapKey = TransitKeys.get("sdk"); routeKey = TransitKeys.get("routes"); configuration = false } } }
            }
        }
        .fullScreenCover(isPresented: $legacy) {
            VStack { HStack { Button("Назад") { legacy = false }; Spacer() }.padding(); LegacyTransitView(accent: accent, glass: glass) }.preferredColorScheme(.dark)
        }
    }
}
