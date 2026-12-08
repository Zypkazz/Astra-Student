import Foundation
import ZIPFoundation
import Combine

struct TransitDeparture {
    let depart: Date
    let arrive: Date
    let interval: Int?
}
struct TransitSchedule {
    struct StopTime { let stop: String; let seq: Int; let arrival: Int; let departure: Int; let board: Bool; let exit: Bool }
    struct Trip { let route: String; let service: String; let times: [StopTime] }
    struct Service { let first: String; let last: String; let days: [Bool] }
    let stops: [String: TransitStopPoint]
    let trips: [Trip]
    let services: [String: Service]
    let exceptions: [String: Int]
    enum Invalid: Error { case file }
    static func csv(_ text: String) -> [[String: String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let c = chars[i]; i += 1
            if c == "\"" {
                if quoted, i < chars.count, chars[i] == "\"" { field.append("\""); i += 1 }
                else { quoted.toggle() }
            } else if !quoted, c == "," {
                row.append(field); field = ""
            } else if !quoted, c.isNewline {
                row.append(field); rows.append(row); row = []; field = ""
                if c == "\r", i < chars.count, chars[i] == "\n" { i += 1 }
            } else { field.append(c) }
        }
        if !row.isEmpty || !field.isEmpty { row.append(field); rows.append(row) }
        guard !quoted, let header = rows.first else { return [] }
        let keys = header.map { $0.lowercased().filter { $0.isLetter || $0.isNumber } }
        return rows.dropFirst().compactMap { row in
            guard row.count == keys.count else { return nil }
            var result: [String: String] = [:]
            for (k,v) in zip(keys,row) { result[k] = v.trimmingCharacters(in: .whitespacesAndNewlines) }
            return result
        }
    }
    static func seconds(_ raw: String?) -> Int? {
        let p = (raw ?? "").split(separator: ":").compactMap { Int($0) }
        guard p.count == 3, (0...47).contains(p[0]), (0..<60).contains(p[1]), (0..<60).contains(p[2]) else { return nil }
        return p[0]*3600 + p[1]*60 + p[2]
    }
    static func parse(_ data: Data) throws -> Self {
        guard data.count <= 60_000_000 else { throw Invalid.file }
        let archive = try Archive(data: data, accessMode: .read)
        func table(_ names: [String], required: Bool = true) throws -> [[String: String]] {
            let candidates = names.map { $0.lowercased() }
            guard let entry = archive.first(where: { candidates.contains(URL(fileURLWithPath: $0.path).lastPathComponent.lowercased()) }) else {
                if required { throw Invalid.file }; return []
            }
            guard entry.uncompressedSize <= 90_000_000 else { throw Invalid.file }
            var bytes = Data()
            _ = try archive.extract(entry) { bytes.append($0) }
            guard let text = String(data: bytes, encoding: .utf8) else { throw Invalid.file }
            return csv(text)
        }
        var stops: [String: TransitStopPoint] = [:], routes: [String: String] = [:], services: [String: Service] = [:], exceptions: [String: Int] = [:]
        for r in try table(["stops.txt"]) {
            if let id = r["stopid"], let lat = r["stoplat"].flatMap(Double.init), let lon = r["stoplon"].flatMap(Double.init), lat.isFinite, lon.isFinite {
                stops[id] = .init(lat: lat, lon: lon)
            }
        }
        for r in try table(["routes.txt"]) {
            if let id = r["routeid"], let number = r["routeshortname"], !number.isEmpty { routes[id] = number }
        }
        for r in try table(["calendar.txt"], required: false) {
            guard let id = r["serviceid"], let first = r["startdate"], let last = r["enddate"] else { continue }
            services[id] = .init(first: first, last: last, days: ["sunday","monday","tuesday","wednesday","thursday","friday","saturday"].map { r[$0] == "1" })
        }
        for r in try table(["calendar_dates.txt","calendarDates.txt"], required: false) {
            if let id = r["serviceid"], let date = r["date"], let type = r["exceptiontype"].flatMap(Int.init) { exceptions[id + "|" + date] = type }
        }
        var times: [String: [StopTime]] = [:]
        for r in try table(["stop_times.txt","stopTimes.txt"]) {
            guard let id = r["tripid"], let stop = r["stopid"], let seq = r["stopsequence"].flatMap(Int.init), let a = seconds(r["arrivaltime"]), let d = seconds(r["departuretime"]), a <= d else { continue }
            times[id, default: []].append(.init(stop: stop, seq: seq, arrival: a, departure: d, board: r["pickuptype"] != "1", exit: r["dropofftype"] != "1"))
        }
        var trips: [Trip] = []
        for r in try table(["trips.txt"]) {
            guard let id = r["tripid"], let route = r["routeid"].flatMap({ routes[$0] }), let service = r["serviceid"], let entries = times[id], entries.count >= 2 else { continue }
            trips.append(.init(route: route, service: service, times: entries.sorted { $0.seq < $1.seq }))
        }
        guard !stops.isEmpty, !trips.isEmpty, !services.isEmpty || !exceptions.isEmpty else { throw Invalid.file }
        return .init(stops: stops, trips: trips, services: services, exceptions: exceptions)
    }
    // Route topology can be built from the actual stop order in GTFS even
    // when OpenStreetMap has no usable PTv2 relation for the same route.
    func journeyPatterns() -> [TransitPattern] {
        var output: [TransitPattern] = []
        var seen = Set<String>()
        for trip in trips {
            let mapped = trip.times.compactMap { time in stops[time.stop].map { (time, $0) } }
            guard mapped.count >= 2 else { continue }
            let key = trip.route + "|" + mapped.map { $0.0.stop + ":" + ($0.0.board ? "b" : "-") + ($0.0.exit ? "a" : "-") }.joined(separator: ",")
            guard seen.insert(key).inserted else { continue }
            output.append(TransitPattern(id: "gtfs:" + String(output.count), number: trip.route,
                stops: mapped.map { $0.1 }, boarding: mapped.map { $0.0.board }, alighting: mapped.map { $0.0.exit }))
        }
        return output
    }
    func next(number: String, from: TransitStopPoint, to: TransitStopPoint, after: Date) -> TransitDeparture? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        let fmt = DateFormatter(); fmt.calendar = cal; fmt.timeZone = cal.timeZone; fmt.locale = Locale(identifier: "en_US_POSIX"); fmt.dateFormat = "yyyyMMdd"
        let start = cal.startOfDay(for: after)
        let days = (-1...2).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
        var departures: [(Date, Date)] = []
        let nearbyA = Set(stops.filter { $0.value.distance(from) <= 180 }.keys)
        let nearbyB = Set(stops.filter { $0.value.distance(to) <= 180 }.keys)
        for trip in trips where trip.route.caseInsensitiveCompare(number) == .orderedSame {
            for (i,a) in trip.times.enumerated() where a.board && nearbyA.contains(a.stop) {
                guard let b = trip.times.dropFirst(i+1).first(where: { $0.exit && nearbyB.contains($0.stop) && $0.arrival >= a.departure }) else { continue }
                for day in days {
                    let key = fmt.string(from: day)
                    let active: Bool
                    if let ex = exceptions[trip.service + "|" + key] { active = ex == 1 }
                    else if let service = services[trip.service] { active = key >= service.first && key <= service.last && service.days[cal.component(.weekday, from: day)-1] }
                    else { active = false }
                    guard active else { continue }
                    let d = day.addingTimeInterval(Double(a.departure)), e = day.addingTimeInterval(Double(b.arrival))
                    if d >= after { departures.append((d,e)) }
                }
            }
        }
        departures.sort { $0.0 < $1.0 }
        guard let first = departures.first else { return nil }
        let next = departures.first { $0.0 > first.0 }
        let interval = next.map { Int(($0.0.timeIntervalSince(first.0)/60).rounded()) }.flatMap { $0 > 0 && $0 <= 180 ? $0 : nil }
        return .init(depart: first.0, arrive: first.1, interval: interval)
    }
}

@MainActor
final class TransitScheduleStore: ObservableObject {
    @Published private(set) var schedule: TransitSchedule?
    @Published private(set) var status = "Розклад не завантажено"
    @Published private(set) var loading = false
    private let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("kyiv-gtfs.zip")
    func load(force: Bool = false) async {
        guard !loading, force || schedule == nil else { return }
        loading = true; defer { loading = false }
        do {
            if !force, let date = (try? FileManager.default.attributesOfItem(atPath: cache.path)[.modificationDate]) as? Date, Date().timeIntervalSince(date) < 86400,
               let data = try? Data(contentsOf: cache), let parsed = try? await Task.detached(priority: .utility, operation: { try TransitSchedule.parse(data) }).value {
                schedule = parsed; status = "Київпастранс · збережений розклад"; return
            }
            // Official municipal public endpoint, no user location or credentials.
            let url = URL(string: "http://193.23.225.211:8002/export-gtfs-static")!
            let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 35))
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw TransitSchedule.Invalid.file }
            let parsed = try await Task.detached(priority: .utility) { try TransitSchedule.parse(data) }.value
            try? data.write(to: cache, options: .atomic)
            schedule = parsed; status = "Київпастранс · плановий розклад"
        } catch { status = schedule == nil ? "Розклад недоступний. Можна імпортувати GTFS ZIP." : "Оновлення недоступне · збережений розклад" }
    }
    func importZip(_ url: URL) async {
        guard !loading else { return }
        loading = true; defer { loading = false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let parsed = try await Task.detached(priority: .utility) { try TransitSchedule.parse(data) }.value
            schedule = parsed; try? data.write(to: cache, options: .atomic); status = "Імпортований GTFS · плановий розклад"
        } catch { status = "Не вдалося прочитати GTFS ZIP" }
    }
}
