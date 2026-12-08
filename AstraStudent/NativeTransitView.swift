import SwiftUI
import MapKit
import CoreLocation

// Public OSM infrastructure: route geometry and mapped stops, not vehicle tracking.
private struct TransitPoint: Decodable {
    let lat: Double
    let lon: Double
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
}
private struct TransitMember: Decodable {
    let type: String
    let ref: Int64
    let role: String
    let lat: Double?
    let lon: Double?
    let geometry: [TransitPoint]?
}
private struct TransitElement: Decodable {
    let type: String
    let id: Int64
    let tags: [String: String]?
    let members: [TransitMember]?
}
private struct TransitFeed: Decodable {
    let elements: [TransitElement]
    let remark: String?
}
private struct OpenTransitLine: Identifiable {
    let id: Int64
    let number: String
    let name: String
    let kind: String
    let paths: [[CLLocationCoordinate2D]]
    let stops: [CLLocationCoordinate2D]
    init?(_ element: TransitElement) {
        guard element.type == "relation", let tags = element.tags, let number = tags["ref"], !number.isEmpty else { return nil }
        let members = element.members ?? []
        let paths = members.filter {
            $0.type == "way" && !$0.role.contains("platform") && !$0.role.contains("stop")
        }.compactMap { member -> [CLLocationCoordinate2D]? in
            guard let g = member.geometry, g.count >= 2 else { return nil }
            return g.map(\.coordinate)
        }
        guard !paths.isEmpty else { return nil }
        self.id = element.id
        self.number = number
        self.name = tags["name:uk"] ?? tags["name"] ?? [tags["from"], tags["to"]].compactMap { $0 }.joined(separator: " — ")
        self.kind = tags["route"] ?? "bus"
        self.paths = paths
        self.stops = members.compactMap { m in
            guard m.role.contains("stop") || m.role.contains("platform") else { return nil }
            if let lat = m.lat, let lon = m.lon { return .init(latitude: lat, longitude: lon) }
            return m.geometry?.first?.coordinate
        }
    }
    func stopDistance(to point: CLLocationCoordinate2D) -> Double {
        let target = CLLocation(latitude: point.latitude, longitude: point.longitude)
        return stops.map { target.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude)) }.min() ?? .infinity
    }
}
@MainActor
private final class OpenTransitStore: ObservableObject {
    @Published var lines: [OpenTransitLine] = []
    @Published var loading = false
    @Published var error: String?
    @Published var loadedAt: Date?
    private let cacheURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("astra-osm-transit-v1.json")
    private func decode(_ data: Data) throws -> [OpenTransitLine] {
        let feed = try JSONDecoder().decode(TransitFeed.self, from: data)
        guard feed.remark == nil else { throw URLError(.cannotParseResponse) }
        return feed.elements.compactMap(OpenTransitLine.init).sorted { $0.number.localizedStandardCompare($1.number) == .orderedAscending }
    }
    func load(force: Bool = false) async {
        guard !loading else { return }
        loading = true; error = nil
        defer { loading = false }
        if !force, !lines.isEmpty { return }
        if let data = try? Data(contentsOf: cacheURL), let cached = try? decode(data), !cached.isEmpty {
            lines = cached
            loadedAt = (try? FileManager.default.attributesOfItem(atPath: cacheURL.path)[.modificationDate]) as? Date
            if !force, let loadedAt, Date().timeIntervalSince(loadedAt) < 86400 { return }
        }
        do {
            // Fixed regional bounds: no user's location or address is sent to Overpass.
            let q = "[out:json][timeout:40];relation[\"type\"=\"route\"][\"route\"~\"^(bus|share_taxi|minibus|trolleybus|tram)$\"](50.30,29.95,50.67,30.75);out geom;"
            var req = URLRequest(url: URL(string: "https://overpass-api.de/api/interpreter")!)
            req.httpMethod = "POST"; req.timeoutInterval = 65
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var form = URLComponents(); form.queryItems = [.init(name: "data", value: q)]
            req.httpBody = form.percentEncodedQuery?.data(using: .utf8)
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw URLError(.badServerResponse) }
            let parsed = try decode(data)
            guard !parsed.isEmpty else { throw URLError(.cannotParseResponse) }
            try? data.write(to: cacheURL, options: .atomic)
            lines = parsed; loadedAt = Date()
        } catch {
            self.error = lines.isEmpty ? "Не вдалося завантажити відкриті маршрути. Спробуйте пізніше." : "Оновлення недоступне. Показано збережену карту."
        }
    }
}

struct TransitView: View {
    let accent: Color
    let glass: Bool
    @StateObject private var store = OpenTransitStore()
    @StateObject private var location = TransitLocation()
    @StateObject private var live = TransitLiveStore()
    @State private var showLive = false
    @State private var camera: MapCameraPosition = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 50.543, longitude: 30.24), span: MKCoordinateSpan(latitudeDelta: 0.23, longitudeDelta: 0.36)))
    @State private var start: CLLocationCoordinate2D?
    @State private var end: CLLocationCoordinate2D?
    @State private var selectedID: Int64?
    @State private var pick = "end"
    @State private var query = ""
    @State private var address = ""
    @State private var addressError: String?
    @State private var searching = false
    @State private var legacy = false
    private var selected: OpenTransitLine? { store.lines.first { $0.id == selectedID } }
    private var filtered: [OpenTransitLine] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var values = store.lines.filter { q.isEmpty || $0.number.localizedCaseInsensitiveContains(q) || $0.name.localizedCaseInsensitiveContains(q) }
        if let start, let end {
            values = values.filter { $0.stopDistance(to: start) <= 1200 && $0.stopDistance(to: end) <= 1200 }
            values.sort { $0.stopDistance(to: start) + $0.stopDistance(to: end) < $1.stopDistance(to: start) + $1.stopDistance(to: end) }
        } else if let start {
            values = values.filter { $0.stopDistance(to: start) <= 1200 }
            values.sort { $0.stopDistance(to: start) < $1.stopDistance(to: start) }
        }
        return values
    }
    private func choose(_ line: OpenTransitLine) {
        selectedID = line.id
        let coords = line.paths.flatMap { $0 }
        guard let first = coords.first else { return }
        var rect = MKMapRect(origin: MKMapPoint(first), size: MKMapSize(width: 1, height: 1))
        for coord in coords { rect = rect.union(MKMapRect(origin: MKMapPoint(coord), size: MKMapSize(width: 1, height: 1))) }
        camera = .rect(rect.insetBy(dx: -max(rect.width * 0.15, 500), dy: -max(rect.height * 0.15, 500)))
    }
    private func searchAddress() async {
        let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !searching else { return }
        searching = true; addressError = nil
        defer { searching = false }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = value
        request.region = MKCoordinateRegion(center: .init(latitude: 50.49, longitude: 30.35), span: .init(latitudeDelta: 0.4, longitudeDelta: 0.8))
        do {
            let result = try await MKLocalSearch(request: request).start()
            guard let c = result.mapItems.first?.placemark.coordinate else { addressError = "Адресу не знайдено. Оберіть точку на карті."; return }
            if pick == "start" { start = c } else { end = c }
            selectedID = nil
            camera = .region(.init(center: c, span: .init(latitudeDelta: 0.025, longitudeDelta: 0.025)))
        } catch { addressError = "Пошук недоступний. Оберіть точку на карті." }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading) {
                        Text("Маршрути").font(.largeTitle.bold())
                        Text("Буча · Ірпінь · Київ").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { Task { await store.load(force: true) } } label: { Image(systemName: "arrow.clockwise") }.disabled(store.loading)
                }
                Picker("Точка", selection: $pick) { Text("Початок").tag("start"); Text("Призначення").tag("end") }.pickerStyle(.segmented)
                HStack {
                    TextField("Адреса або назва місця", text: $address).textFieldStyle(.roundedBorder).onSubmit { Task { await searchAddress() } }
                    Button { Task { await searchAddress() } } label: { if searching { ProgressView() } else { Image(systemName: "magnifyingglass") } }.disabled(searching)
                }
                if let addressError { Text(addressError).font(.caption).foregroundStyle(.orange) }
                Button { location.locate() } label: { Label("Моє місцезнаходження", systemImage: "location.fill") }.disabled(location.locating)
                if !location.status.isEmpty { Text(location.status).font(.caption).foregroundStyle(.secondary) }
                MapReader { proxy in
                    Map(position: $camera) {
                        if let start { Marker("Початок", coordinate: start).tint(.green) }
                        if let end { Marker("Призначення", coordinate: end).tint(.red) }
                        if showLive {
                            ForEach(live.vehicles.filter { vehicle in
                                selected == nil || vehicle.label == selected?.number
                            }) { vehicle in
                                Annotation(vehicle.label, coordinate: vehicle.coordinate) {
                                    HStack(spacing: 3) {
                                        Image(systemName: "bus.fill")
                                        Text(vehicle.label).monospacedDigit()
                                    }.font(.caption2.bold()).padding(6).foregroundStyle(.white).background(.blue, in: Capsule())
                                }
                            }
                        }
                        if let selected {
                            ForEach(Array(selected.paths.enumerated()), id: \.offset) { entry in
                                MapPolyline(coordinates: entry.element).stroke(accent, lineWidth: 4)
                            }
                            ForEach(Array(selected.stops.enumerated()), id: \.offset) { entry in
                                Annotation("Зупинка", coordinate: entry.element) {
                                    Image(systemName: "bus.fill").font(.caption2).padding(5).background(.black, in: Circle()).foregroundStyle(accent)
                                }
                            }
                        }
                    }.mapStyle(.standard).mapControls { MapCompass(); MapScaleView() }
                    .onTapGesture { point in
                        guard let coord = proxy.convert(point, from: .local) else { return }
                        if pick == "start" { start = coord } else { end = coord }
                        selectedID = nil
                    }
                }.frame(height: UIDevice.current.userInterfaceIdiom == .pad ? 480 : 360).clipShape(RoundedRectangle(cornerRadius: 16))
                Toggle("GPS · Київпастранс", isOn: $showLive)
                if showLive {
                    Text(live.status).font(.caption).foregroundStyle(.secondary)
                    Text("Лише комунальний транспорт Києва; приватні та приміські маршрутки можуть бути відсутні.").font(.caption).foregroundStyle(.secondary)
                    Link("Джерело GPS: Київпастранс / відкриті дані", destination: URL(string: "https://data.gov.ua/dataset/e98022a1-f51a-42e6-8e6e-52fe3150b81f")!).font(.caption)
                }
                Text("Натисніть на карту, щоб обрати точку. Виберіть номер нижче, щоб побачити його лінію та нанесені зупинки.").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text(start == nil ? "Початок не обрано" : "Початок ✓")
                    Spacer()
                    Text(end == nil ? "Призначення не обрано" : "Призначення ✓")
                    Button { start = nil; end = nil; selectedID = nil; location.clear() } label: { Image(systemName: "xmark.circle") }
                }.font(.caption)
                TextField("Номер маршрутки або назва", text: $query).textFieldStyle(.roundedBorder)
                Text(start != nil && end != nil ? "Лінії зі зупинками поблизу обох точок" : "Маршрути з OpenStreetMap").font(.headline)
                if store.loading { ProgressView("Завантаження маршрутів…") }
                if let error = store.error { Text(error).font(.caption).foregroundStyle(.orange) }
                if let date = store.loadedAt { Text("Дані: " + date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary) }
                if !store.loading && filtered.isEmpty { Text("Збігів немає у відкритих даних. Це не означає, що транспорт не ходить.").font(.footnote).foregroundStyle(.secondary) }
                ForEach(Array(filtered.prefix(80))) { line in
                    Button { choose(line) } label: {
                        HStack {
                            Text(line.number).font(.headline.monospaced()).padding(10).background(accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 9))
                            VStack(alignment: .leading) {
                                Text(line.name.isEmpty ? "Маршрут " + line.number : line.name).font(.subheadline)
                                Text("\(line.stops.count) нанесених зупинок").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if selectedID == line.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(accent) }
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    }.buttonStyle(.plain)
                }
                Link("© OpenStreetMap contributors (ODbL)", destination: URL(string: "https://www.openstreetmap.org/copyright")!).font(.caption)
                Text("Схеми з відкритих даних, не GPS машин і не розклад. Збіг зупинок не гарантує напрямок рейсу або можливість пересадки. Для повного планування поїздки відкрийте резервний режим.").font(.caption).foregroundStyle(.secondary)
                Button("Планування поїздки · Google Maps (у Astra)") { legacy = true }.buttonStyle(.bordered)
            }.padding(18).frame(maxWidth: 900).frame(maxWidth: .infinity)
        }.tint(accent).scrollDismissesKeyboard(.interactively)
        .task { await store.load() }
        .task(id: showLive) {
            guard showLive else { return }
            while !Task.isCancelled {
                await live.refresh()
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        .onChange(of: location.coordinate?.latitude) { _, _ in
            if let coord = location.coordinate {
                start = coord; selectedID = nil
                camera = .region(.init(center: coord, span: .init(latitudeDelta: 0.045, longitudeDelta: 0.045)))
            }
        }
        .fullScreenCover(isPresented: $legacy) {
            VStack { HStack { Button("Назад") { legacy = false }; Spacer() }.padding(); LegacyTransitView(accent: accent, glass: glass) }.preferredColorScheme(.dark)
        }
    }
}
