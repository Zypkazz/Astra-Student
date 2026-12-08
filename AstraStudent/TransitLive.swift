import Foundation
import CoreLocation
import Combine

struct TransitVehicle: Identifiable {
    let id: String
    let label: String
    let latitude: Double
    let longitude: Double
    let timestamp: Date
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}

// Minimal GTFS-Realtime protobuf reader. Unknown fields are skipped; invalid
// messages fail closed. No inferred positions or timestamps.
enum TransitLiveDecoder {
    enum Invalid: Error { case malformed }
    struct Field {
        let number: Int
        var integer: UInt64? = nil
        var bytes: Data? = nil
        var float: Float? = nil
        var string: String? { bytes.flatMap { String(data: $0, encoding: .utf8) } }
    }
    static func fields(_ data: Data) throws -> [Field] {
        let bytes = Array(data)
        var i = 0
        func readVarint() throws -> UInt64 {
            var value: UInt64 = 0
            for shift in stride(from: 0, through: 63, by: 7) {
                guard i < bytes.count else { throw Invalid.malformed }
                let b = bytes[i]; i += 1
                if shift == 63 && b > 1 { throw Invalid.malformed }
                value |= UInt64(b & 127) << shift
                if b & 128 == 0 { return value }
            }
            throw Invalid.malformed
        }
        var output: [Field] = []
        while i < bytes.count {
            let key = try readVarint()
            guard key >> 3 > 0, key >> 3 <= 536870911 else { throw Invalid.malformed }
            var f = Field(number: Int(key >> 3))
            switch key & 7 {
            case 0: f.integer = try readVarint()
            case 1:
                guard bytes.count - i >= 8 else { throw Invalid.malformed }; i += 8
            case 2:
                let count = try readVarint()
                guard count <= UInt64(bytes.count - i) else { throw Invalid.malformed }
                f.bytes = Data(bytes[i..<(i + Int(count))]); i += Int(count)
            case 5:
                guard bytes.count - i >= 4 else { throw Invalid.malformed }
                let bits = UInt32(bytes[i]) | UInt32(bytes[i+1]) << 8 | UInt32(bytes[i+2]) << 16 | UInt32(bytes[i+3]) << 24
                f.float = Float(bitPattern: bits); i += 4
            default: throw Invalid.malformed
            }
            output.append(f)
        }
        return output
    }
    static func valid(_ id: String, _ label: String?, _ lat: Double?, _ lon: Double?, _ timestamp: Double?, now: Date) -> TransitVehicle? {
        guard let label, !label.isEmpty, let lat, let lon, let timestamp, timestamp.isFinite,
              lat.isFinite, lon.isFinite, (50.20...50.85).contains(lat), (29.80...31.00).contains(lon) else { return nil }
        let age = now.timeIntervalSince1970 - timestamp
        guard age >= -60, age <= 300 else { return nil }
        return TransitVehicle(id: id, label: label, latitude: lat, longitude: lon, timestamp: Date(timeIntervalSince1970: timestamp))
    }
    static func decode(_ data: Data, now: Date = Date()) throws -> [TransitVehicle] {
        guard data.count <= 8_000_000 else { throw Invalid.malformed }
        var vehicles: [String: TransitVehicle] = [:]
        if let json = try? JSONSerialization.jsonObject(with: data), let root = json as? [String: Any] {
            guard let entities = (root["entity"] ?? root["Entity"]) as? [[String: Any]] else { throw Invalid.malformed }
            func dict(_ o: [String: Any], _ k: String) -> [String: Any] { (o[k] ?? o[k.prefix(1).uppercased() + k.dropFirst()]) as? [String: Any] ?? [:] }
            func str(_ o: [String: Any], _ k: String) -> String? { (o[k] ?? o[k.prefix(1).uppercased() + k.dropFirst()]).map { String(describing: $0) } }
            for (index, e) in entities.enumerated() {
                let v = dict(e, "vehicle"), p = dict(v, "position"), d = dict(v, "vehicle")
                let id = str(d, "id") ?? str(e, "id") ?? String(index)
                if let item = valid(id, str(d, "label"), str(p, "latitude").flatMap(Double.init), str(p, "longitude").flatMap(Double.init), str(v, "timestamp").flatMap(Double.init), now: now) { vehicles[id] = item }
            }
        } else {
            let feed = try fields(data)
            guard feed.contains(where: { $0.number == 1 }) else { throw Invalid.malformed }
            for entity in feed where entity.number == 2 {
                guard let bytes = entity.bytes else { continue }
                let e = try fields(bytes)
                guard let payload = e.first(where: { $0.number == 4 })?.bytes else { continue }
                let v = try fields(payload)
                guard let pos = v.first(where: { $0.number == 2 })?.bytes, let desc = v.first(where: { $0.number == 8 })?.bytes else { continue }
                let p = try fields(pos), d = try fields(desc)
                let id = d.first(where: { $0.number == 1 })?.string ?? e.first(where: { $0.number == 1 })?.string ?? ""
                guard !id.isEmpty else { continue }
                if let item = valid(id, d.first(where: { $0.number == 2 })?.string, p.first(where: { $0.number == 1 })?.float.map(Double.init), p.first(where: { $0.number == 2 })?.float.map(Double.init), v.first(where: { $0.number == 5 })?.integer.map(Double.init), now: now) { vehicles[id] = item }
            }
        }
        return vehicles.values.sorted { $0.id < $1.id }
    }
}

@MainActor
final class TransitLiveStore: ObservableObject {
    @Published private(set) var vehicles: [TransitVehicle] = []
    @Published private(set) var status = "GPS ще не завантажено"
    @Published private(set) var loading = false
    func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            // Official public municipal feed; no user coordinates, accounts or keys.
            let url = URL(string: "http://193.23.225.214:732/api/realtime")!
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            req.httpMethod = "GET"
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw URLError(.badServerResponse) }
            let parsed = try TransitLiveDecoder.decode(data)
            guard !Task.isCancelled else { return }
            vehicles = parsed
            status = parsed.isEmpty ? "Немає свіжих GPS-позицій" : "Київпастранс · \(parsed.count) ТЗ · оновлено \(Date().formatted(date: .omitted, time: .shortened))"
        } catch {
            if !Task.isCancelled {
                vehicles = []
                status = "GPS Київпастрансу недоступний"
            }
        }
    }
}
