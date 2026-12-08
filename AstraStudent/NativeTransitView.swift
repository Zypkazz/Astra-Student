import SwiftUI
import MapKit
import CoreLocation
import UniformTypeIdentifiers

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
    let pattern: TransitPattern?
    let interval: String?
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
        func point(_ m: TransitMember) -> CLLocationCoordinate2D? {
            if let lat = m.lat, let lon = m.lon { return .init(latitude: lat, longitude: lon) }
            return m.geometry?.first?.coordinate
        }
        let stopMembers = members.filter { $0.role == "stop" || $0.role.hasPrefix("stop_") }
        let platformMembers = members.filter { $0.role == "platform" || $0.role.hasPrefix("platform_") }
        let ordered = stopMembers.compactMap { m in point(m).map { (m, $0) } }
        let mapped = ordered.count >= 2 ? ordered : platformMembers.compactMap { m in point(m).map { (m, $0) } }
        self.stops = mapped.map { $0.1 }
        // PTv2 describes one ordered direction per relation. Do not assume that
        // older, mixed-direction relations are reliable for journey planning.
        if tags["public_transport:version"] == "2", mapped.count >= 2 {
            pattern = TransitPattern(id: String(element.id), number: number,
                stops: mapped.map { .init(lat: $0.1.latitude, lon: $0.1.longitude) },
                boarding: mapped.map { !$0.0.role.contains("exit_only") },
                alighting: mapped.map { !$0.0.role.contains("entry_only") })
        } else { pattern = nil }
        interval = tags["interval:conditional"] == nil ? TransitPlanner.interval(tags["interval"]) : nil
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
    @StateObject private var timetable = TransitScheduleStore()
    @State private var importSchedule = false
    @State private var plans: [TransitPlan] = []
    @State private var planPatterns: [TransitPattern] = []
    @State private var chosenPlan: TransitPlan?
    @State private var departureInfo: [String: [TransitDeparture]] = [:]
    @State private var planning = false
    @State private var planned = false
    @State private var planGeneration = UUID()
    @State private var showLive = false
    @State private var camera: MapCameraPosition = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 50.543, longitude: 30.24), span: MKCoordinateSpan(latitudeDelta: 0.23, longitudeDelta: 0.36)))
    @State private var start: CLLocationCoordinate2D?
    @State private var end: CLLocationCoordinate2D?
    @State private var selectedID: Int64?
    @State private var pick = "end"
    @State private var query = ""
    @State private var startAddress = ""
    @State private var endAddress = ""
    @State private var addressError: String?
    @State private var searching = false
    @State private var addressMatches: [AddressMatch] = []
    @State private var matchTarget = "end"
    @State private var showMatches = false
    @State private var selectedStartLabel = ""
    @State private var selectedEndLabel = ""
    private struct AddressMatch: Identifiable {
        let id = UUID()
        let title: String
        let subtitle: String
        let coordinate: CLLocationCoordinate2D
    }
    @State private var legacy = false
    private var selected: OpenTransitLine? { store.lines.first { $0.id == selectedID } }
    private var journeyLines: [OpenTransitLine] {
        guard let chosenPlan else { return selected.map { [$0] } ?? [] }
        return chosenPlan.legs.compactMap { leg in
            guard planPatterns.indices.contains(leg.pattern) else { return nil }
            return store.lines.first { String($0.id) == planPatterns[leg.pattern].id }
        }
    }
    private func resetPlans() {
        planGeneration = UUID()
        plans = []; chosenPlan = nil; departureInfo = [:]; planned = false; planning = false
    }
    private func calculatePlans() async {
        guard let start, let end, !planning else { return }
        resetPlans(); planning = true
        let generation = planGeneration
        if store.lines.isEmpty && !store.loading { await store.load() }
        if timetable.schedule == nil && !timetable.loading { await timetable.load() }
        guard generation == planGeneration else { return }
        let osm = store.lines.compactMap { $0.pattern }
        let schedule = timetable.schedule
        let from = TransitStopPoint(lat: start.latitude, lon: start.longitude)
        let to = TransitStopPoint(lat: end.latitude, lon: end.longitude)
        let computed = await Task.detached(priority: .userInitiated) {
            let patterns = osm + (schedule?.journeyPatterns() ?? [])
            return (patterns, TransitPlanner.plans(patterns, from: from, to: to))
        }.value
        guard generation == planGeneration else { return }
        planPatterns = computed.0; plans = computed.1; planned = true; planning = false
        if let first = plans.first { choosePlan(first) }
        await calculateTimes()
    }
    private func calculateTimes() async {
        guard let schedule = timetable.schedule, planned, let start else { return }
        let generation = planGeneration, patterns = planPatterns, candidates = plans
        let origin = TransitStopPoint(lat: start.latitude, lon: start.longitude)
        let now = Date()
        let result = await Task.detached(priority: .utility) {
            var output: [String: [TransitDeparture]] = [:]
            for plan in candidates {
                var info: [TransitDeparture] = []
                var time = now
                var last = origin
                for (index, leg) in plan.legs.enumerated() {
                    let pattern = patterns[leg.pattern]
                    let board = pattern.stops[leg.board], exit = pattern.stops[leg.exit]
                    // Walking estimate at 4 km/h plus a small boarding buffer.
                    time = time.addingTimeInterval(last.distance(board) / 1.11 + (index == 0 ? 60 : 120))
                    guard let next = schedule.next(number: pattern.number, from: board, to: exit, after: time) else { break }
                    info.append(next); time = next.arrive; last = exit
                }
                if !info.isEmpty { output[plan.id] = info }
            }
            return output
        }.value
        if generation == planGeneration { departureInfo = result }
    }
    private func choosePlan(_ plan: TransitPlan) {
        selectedID = nil; chosenPlan = plan
        let coords = journeyLines.flatMap { $0.paths.flatMap { $0 } } + plan.legs.flatMap { leg in
            planPatterns[leg.pattern].stops[leg.board...leg.exit].map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        }
        guard let first = coords.first else { return }
        var rect = MKMapRect(origin: MKMapPoint(first), size: MKMapSize(width: 1, height: 1))
        for coord in coords { rect = rect.union(MKMapRect(origin: MKMapPoint(coord), size: MKMapSize(width: 1, height: 1))) }
        camera = .rect(rect.insetBy(dx: -max(rect.width * 0.15, 500), dy: -max(rect.height * 0.15, 500)))
    }
    private func timeText(_ date: Date) -> String {
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: "Europe/Kyiv"); f.dateFormat = "dd.MM HH:mm"
        return f.string(from: date)
    }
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
        chosenPlan = nil; selectedID = line.id
        let coords = line.paths.flatMap { $0 }
        guard let first = coords.first else { return }
        var rect = MKMapRect(origin: MKMapPoint(first), size: MKMapSize(width: 1, height: 1))
        for coord in coords { rect = rect.union(MKMapRect(origin: MKMapPoint(coord), size: MKMapSize(width: 1, height: 1))) }
        camera = .rect(rect.insetBy(dx: -max(rect.width * 0.15, 500), dy: -max(rect.height * 0.15, 500)))
    }
    private func applyMatch(_ match: AddressMatch, target: String) {
        if target == "start" {
            start = match.coordinate; selectedStartLabel = match.title; pick = "end"
        } else {
            end = match.coordinate; selectedEndLabel = match.title
        }
        selectedID = nil; resetPlans()
        camera = .region(.init(center: match.coordinate, span: .init(latitudeDelta: 0.025, longitudeDelta: 0.025)))
    }
    private func searchAddress(_ target: String) async {
        let value = (target == "start" ? startAddress : endAddress).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !searching else { return }
        searching = true; addressError = nil; addressMatches = []
        defer { searching = false }
        let parts = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 2, let lat = Double(parts[0]), let lon = Double(parts[1]), CLLocationCoordinate2DIsValid(.init(latitude: lat, longitude: lon)) {
            applyMatch(AddressMatch(title: value, subtitle: "GPS", coordinate: .init(latitude: lat, longitude: lon)), target: target)
            return
        }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = value
        request.resultTypes = [.address, .pointOfInterest]
        request.region = MKCoordinateRegion(center: .init(latitude: 50.49, longitude: 30.35), span: .init(latitudeDelta: 1.2, longitudeDelta: 1.8))
        var matches: [AddressMatch] = []
        do {
            let response = try await MKLocalSearch(request: request).start()
            matches = response.mapItems.compactMap { item in
                let p = item.placemark
                guard p.isoCountryCode == nil || p.isoCountryCode == "UA", CLLocationCoordinate2DIsValid(p.coordinate) else { return nil }
                let detail = [p.locality, p.thoroughfare, p.subThoroughfare].compactMap { $0 }.joined(separator: ", ")
                return AddressMatch(title: item.name ?? detail, subtitle: detail, coordinate: p.coordinate)
            }
        } catch {}
        if matches.isEmpty {
            do {
                let region = CLCircularRegion(center: .init(latitude: 50.49, longitude: 30.35), radius: 100000, identifier: "Kyiv region")
                let places = try await CLGeocoder().geocodeAddressString(value, in: region, preferredLocale: Locale(identifier: "uk_UA"))
                matches = places.compactMap { p in
                    guard let coordinate = p.location?.coordinate, p.isoCountryCode == nil || p.isoCountryCode == "UA" else { return nil }
                    let detail = [p.locality, p.thoroughfare, p.subThoroughfare].compactMap { $0 }.joined(separator: ", ")
                    return AddressMatch(title: p.name ?? value, subtitle: detail, coordinate: coordinate)
                }
            } catch {}
        }
        guard !Task.isCancelled else { return }
        let current = (target == "start" ? startAddress : endAddress).trimmingCharacters(in: .whitespacesAndNewlines)
        guard current == value else { return }
        guard !matches.isEmpty else {
            addressError = "Адресу не знайдено. Додайте місто, виберіть точку на карті або скористайтесь пошуком Google Maps."
            return
        }
        if matches.count == 1 {
            applyMatch(matches[0], target: target)
        } else {
            matchTarget = target; addressMatches = Array(matches.prefix(15)); showMatches = true
        }
    }
    @ViewBuilder private var addressControls: some View {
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
            TextField("Звідки · адреса або місце", text: $startAddress)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await searchAddress("start") } }
                .onChange(of: startAddress) { _, _ in start = nil; selectedStartLabel = ""; resetPlans() }
            Button { Task { await searchAddress("start") } } label: { Image(systemName: "magnifyingglass") }.disabled(searching)
        }
        HStack {
            TextField("Куди · адреса або місце", text: $endAddress)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await searchAddress("end") } }
                .onChange(of: endAddress) { _, _ in end = nil; selectedEndLabel = ""; resetPlans() }
            Button { Task { await searchAddress("end") } } label: { Image(systemName: "magnifyingglass") }.disabled(searching)
        }
        if !selectedStartLabel.isEmpty { Label(selectedStartLabel, systemImage: "location.circle.fill").font(.caption).foregroundStyle(.green) }
        if !selectedEndLabel.isEmpty { Label(selectedEndLabel, systemImage: "mappin.circle.fill").font(.caption).foregroundStyle(.red) }
        if searching { ProgressView("Пошук адреси…") }
        if let addressError { Text(addressError).font(.caption).foregroundStyle(.orange) }
        Button { location.locate() } label: { Label("Моє місцезнаходження", systemImage: "location.fill") }.disabled(location.locating)
        if !location.status.isEmpty { Text(location.status).font(.caption).foregroundStyle(.secondary) }
    }
    private var routeMap: some View {
        let overlays = mapOverlays
        let stops = mapStops
        let vehicles = mapVehicles
        return MapReader { proxy in
            Map(position: $camera) {
                if let start { Marker("Початок", coordinate: start).tint(.green) }
                if let end { Marker("Призначення", coordinate: end).tint(.red) }
                ForEach(overlays) { line in
                    MapPolyline(coordinates: line.coordinates)
                        .stroke(line.color, style: StrokeStyle(lineWidth: 4, dash: line.dashed ? [7, 5] : []))
                }
                ForEach(stops) { stop in
                    Annotation("Зупинка", coordinate: stop.coordinate) {
                        Circle().fill(stop.color).frame(width: 9, height: 9)
                            .overlay { Circle().strokeBorder(.black, lineWidth: 1) }
                    }
                }
                ForEach(vehicles) { vehicle in
                    Annotation(vehicle.label, coordinate: vehicle.coordinate) {
                        TransitVehicleBadge(label: vehicle.label)
                    }
                }
            }
            .mapStyle(.standard)
            .mapControls { MapCompass(); MapScaleView() }
            .onTapGesture { point in
                guard let coord = proxy.convert(point, from: .local) else { return }
                if pick == "start" { start = coord; pick = "end" } else { end = coord }
                selectedID = nil; resetPlans()
            }
        }.frame(height: UIDevice.current.userInterfaceIdiom == .pad ? 480 : 360)
            .clipShape(RoundedRectangle(cornerRadius: 16))
    }
    private struct RouteOverlay: Identifiable {
        let id: String
        let coordinates: [CLLocationCoordinate2D]
        let color: Color
        let dashed: Bool
    }
    private struct RouteStop: Identifiable {
        let id: String
        let coordinate: CLLocationCoordinate2D
        let color: Color
    }
    private var mapOverlays: [RouteOverlay] {
        var result: [RouteOverlay] = []
        for (i, line) in journeyLines.enumerated() {
            let color = i == 0 ? accent : Color.orange
            for (j, path) in line.paths.enumerated() {
                result.append(RouteOverlay(id: "osm:\(i):\(j)", coordinates: path, color: color, dashed: false))
            }
        }
        if let plan = chosenPlan {
            for (i, leg) in plan.legs.enumerated() {
                guard planPatterns.indices.contains(leg.pattern) else { continue }
                let pattern = planPatterns[leg.pattern]
                guard pattern.id.hasPrefix("gtfs:"), pattern.stops.indices.contains(leg.board), pattern.stops.indices.contains(leg.exit), leg.board <= leg.exit else { continue }
                let coords = pattern.stops[leg.board...leg.exit].map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
                result.append(RouteOverlay(id: "gtfs:\(i)", coordinates: coords, color: i == 0 ? accent : .orange, dashed: true))
            }
        }
        return result
    }
    private var mapStops: [RouteStop] {
        var result: [RouteStop] = []
        for (i, line) in journeyLines.enumerated() {
            for (j, coordinate) in line.stops.enumerated() {
                result.append(RouteStop(id: "osm:\(i):\(j)", coordinate: coordinate, color: i == 0 ? accent : .orange))
            }
        }
        if let plan = chosenPlan {
            for (i, leg) in plan.legs.enumerated() {
                guard planPatterns.indices.contains(leg.pattern) else { continue }
                let pattern = planPatterns[leg.pattern]
                guard pattern.id.hasPrefix("gtfs:"), pattern.stops.indices.contains(leg.board), pattern.stops.indices.contains(leg.exit), leg.board <= leg.exit else { continue }
                for j in leg.board...leg.exit {
                    let p = pattern.stops[j]
                    result.append(RouteStop(id: "gtfs:\(i):\(j)", coordinate: CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon), color: i == 0 ? accent : .orange))
                }
            }
        }
        return result
    }
    private var mapVehicles: [TransitVehicle] {
        guard showLive else { return [] }
        let numbers: Set<String>
        if let plan = chosenPlan {
            numbers = Set(plan.legs.compactMap { leg in
                planPatterns.indices.contains(leg.pattern) ? planPatterns[leg.pattern].number : nil
            })
        } else { numbers = Set(journeyLines.map(\.number)) }
        return live.vehicles.filter { numbers.isEmpty || numbers.contains($0.label) }
    }
    private struct TransitVehicleBadge: View {
        let label: String
        var body: some View {
            HStack(spacing: 3) {
                Image(systemName: "bus.fill")
                Text(label).monospacedDigit()
            }.font(.caption2.bold()).padding(6).foregroundStyle(.white).background(.blue, in: Capsule())
        }
    }
    @ViewBuilder private var liveControls: some View {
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
            Button { startAddress = ""; endAddress = ""; selectedStartLabel = ""; selectedEndLabel = ""; start = nil; end = nil; selectedID = nil; resetPlans(); location.clear() } label: { Image(systemName: "xmark.circle") }
        }.font(.caption)
    }
    @ViewBuilder private var buildControls: some View {
        Button {
            Task {
                if start == nil && !startAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { await searchAddress("start") }
                guard !showMatches, start != nil else { return }
                if end == nil && !endAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { await searchAddress("end") }
                guard !showMatches, end != nil else { return }
                await calculatePlans()
            }
        } label: {
            HStack { if planning { ProgressView() }; Label("Побудувати маршрут", systemImage: "arrow.triangle.turn.up.right.diamond") }.frame(maxWidth: .infinity)
        }.buttonStyle(.borderedProminent)
            .disabled(planning || searching || (start == nil && startAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) || (end == nil && endAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        if start != nil && end != nil {
            HStack {
                Text(timetable.status).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { Task { await timetable.load(force: true); await calculateTimes() } } label: { Image(systemName: "arrow.clockwise") }.disabled(timetable.loading)
                Button { importSchedule = true } label: { Image(systemName: "square.and.arrow.down") }
            }
            if timetable.loading { ProgressView("Розклад…") }
            if planned && plans.isEmpty {
                Text("У відкритих даних не знайдено прямого маршруту або маршруту з однією пересадкою.").font(.footnote).foregroundStyle(.secondary)
                Button("Перевірити маршрут у Google Maps") { legacy = true }.buttonStyle(.bordered)
            }
        }
    }
    @ViewBuilder private var lineList: some View {
        TextField("Номер маршрутки або назва", text: $query).textFieldStyle(.roundedBorder)
        Text(start != nil && end != nil ? "Інші лінії поблизу (без перевірки напрямку)" : "Маршрути з OpenStreetMap").font(.headline)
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
        Text("Пошук за послідовністю зупинок OSM та GTFS. Пунктир GTFS — схема зупинок, не точна траєкторія. До однієї пересадки. Час рейсу — плановий, не прогноз GPS. Покриття приміських перевізників неповне.").font(.caption).foregroundStyle(.secondary)
        Button("Планування поїздки · Google Maps (у Astra)") { legacy = true }.buttonStyle(.bordered)
    }
    @ViewBuilder private var planCards: some View {
        if start != nil && end != nil {
            ForEach(plans) { plan in
                planCard(plan)
            }
        }
    }
    private func planCard(_ plan: TransitPlan) -> some View {
        Button { choosePlan(plan) } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(plan.legs.map { planPatterns[$0.pattern].number }.joined(separator: " → ")).font(.title3.bold())
                    Spacer()
                    if chosenPlan?.id == plan.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(accent) }
                }
                Text(plan.legs.count == 1 ? "Без пересадок" : "1 пересадка").font(.subheadline)
                Text("\(plan.stops) зупинок · пішки ≈ \(Int(plan.walk.rounded())) м по прямій").font(.caption).foregroundStyle(.secondary)
                ForEach(Array(plan.legs.enumerated()), id: \.offset) { entry in
                    legDetails(plan, index: entry.offset)
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain)
    }
    @ViewBuilder private func legDetails(_ plan: TransitPlan, index: Int) -> some View {
        let leg = plan.legs[index]
        let pattern = planPatterns[leg.pattern]
        let route = store.lines.first { String($0.id) == pattern.id }
        let times = departureInfo[plan.id] ?? []
        Text(route?.name ?? ("GTFS · " + pattern.number)).font(.caption)
        if times.indices.contains(index) {
            let t = times[index]
            Text("За розкладом: " + timeText(t.depart) + " → " + timeText(t.arrive)).font(.caption.weight(.semibold))
            if let n = t.interval { Text("До наступного рейсу: \(n) хв (розклад)").font(.caption) }
            else { Text("Інтервал за розкладом невідомий").font(.caption) }
        } else {
            Text(route?.interval.map { "Інтервал OSM: " + $0 } ?? "Інтервал невідомий").font(.caption)
            Text("Найближчий рейс: немає підтвердженого розкладу").font(.caption).foregroundStyle(.secondary)
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                addressControls
                routeMap
                liveControls
                buildControls
                planCards
                lineList
            }.padding(18).frame(maxWidth: 900).frame(maxWidth: .infinity)
        }.tint(accent).scrollDismissesKeyboard(.interactively)
        .task { await store.load() }
        .task { await timetable.load(); if planned && plans.isEmpty { await calculatePlans() } else { await calculateTimes() } }
        .onChange(of: store.lines.count) { _, _ in
            if planned && plans.isEmpty && !planning { Task { await calculatePlans() } }
        }
        .fileImporter(isPresented: $importSchedule, allowedContentTypes: [.zip]) { result in
            if case .success(let url) = result { Task { await timetable.importZip(url); await calculateTimes() } }
        }
        .task(id: showLive) {
            guard showLive else { return }
            while !Task.isCancelled {
                await live.refresh()
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        .onChange(of: location.coordinate?.latitude) { _, _ in
            if let coord = location.coordinate {
                start = coord; selectedID = nil; resetPlans()
                camera = .region(.init(center: coord, span: .init(latitudeDelta: 0.045, longitudeDelta: 0.045)))
            }
        }
        .sheet(isPresented: $showMatches) {
            NavigationStack {
                List(addressMatches) { match in
                    Button {
                        applyMatch(match, target: matchTarget)
                        showMatches = false
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(match.title).font(.headline)
                            if !match.subtitle.isEmpty { Text(match.subtitle).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }.navigationTitle("Оберіть адресу")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Скасувати") { showMatches = false } } }
            }.preferredColorScheme(.dark)
        }
        .fullScreenCover(isPresented: $legacy) {
            VStack { HStack { Button("Назад") { legacy = false }; Spacer() }.padding(); LegacyTransitView(accent: accent, glass: glass, initialOrigin: start.map { "\($0.latitude),\($0.longitude)" } ?? startAddress, initialDestination: end.map { "\($0.latitude),\($0.longitude)" } ?? endAddress) }.preferredColorScheme(.dark)
        }
    }
}
