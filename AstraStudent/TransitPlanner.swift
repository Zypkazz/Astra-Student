import Foundation

// Shared pure logic used by the map and GTFS planner.
struct TransitStopPoint: Hashable {
    let lat: Double
    let lon: Double
    func distance(_ other: Self) -> Double {
        let r = Double.pi / 180
        let dy = (other.lat - lat) * 111195
        let dx = (other.lon - lon) * 111195 * cos((lat + other.lat) * 0.5 * r)
        return hypot(dx, dy)
    }
}
struct TransitPattern {
    let id: String
    let number: String
    let stops: [TransitStopPoint]
    let boarding: [Bool]
    let alighting: [Bool]
}
struct TransitPlan: Identifiable {
    struct Leg {
        let pattern: Int
        let board: Int
        let exit: Int
    }
    let legs: [Leg]
    let walk: Double
    var id: String { legs.map { "\($0.pattern):\($0.board):\($0.exit)" }.joined(separator: "/") }
    var stops: Int { legs.reduce(0) { $0 + $1.exit - $1.board } }
}
enum TransitPlanner {
    static func interval(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let parts = raw.split(separator: ":")
        if parts.count == 1, let n = Int(raw), n > 0, n <= 1440 { return "\(n) хв" }
        if (2...3).contains(parts.count), let h = Int(parts[0]), let m = Int(parts[1]), h >= 0, h <= 24, (0..<60).contains(m) {
            let s = parts.count == 3 ? Int(parts[2]) ?? -1 : 0
            guard (0..<60).contains(s), h + m + s > 0 else { return nil }
            let minutes = Double(h * 60 + m) + Double(s) / 60
            return String(format: "%g хв", minutes)
        }
        return nil
    }
    // Directed boarding/alighting only; max one transfer, nearby walking links.
    // Distances are straight-line approximations, not pedestrian navigation.
    static func plans(_ patterns: [TransitPattern], from: TransitStopPoint, to: TransitStopPoint) -> [TransitPlan] {
        struct Candidate { let p: Int; let i: Int; let d: Double }
        var starts: [Candidate] = [], ends: [Candidate] = []
        for (p, pattern) in patterns.enumerated() {
            for (i, point) in pattern.stops.enumerated() {
                let a = point.distance(from), b = point.distance(to)
                if i < pattern.stops.count - 1, pattern.boarding[i], a <= 1000 { starts.append(.init(p: p, i: i, d: a)) }
                if i > 0, pattern.alighting[i], b <= 1000 { ends.append(.init(p: p, i: i, d: b)) }
            }
        }
        starts.sort { $0.d < $1.d }; ends.sort { $0.d < $1.d }
        starts = Array(starts.prefix(80)); ends = Array(ends.prefix(80))
        var best: [String: TransitPlan] = [:]
        func add(_ plan: TransitPlan) {
            let key = plan.legs.map { patterns[$0.pattern].id }.joined(separator: "/")
            let cost = plan.walk + Double(plan.stops) * 35
            if let old = best[key], old.walk + Double(old.stops) * 35 <= cost { return }
            best[key] = plan
        }
        for a in starts {
            let first = patterns[a.p]
            for b in ends {
                let second = patterns[b.p]
                if a.p == b.p {
                    if a.i < b.i { add(.init(legs: [.init(pattern: a.p, board: a.i, exit: b.i)], walk: a.d + b.d)) }
                    continue
                }
                // Select the closest feasible transfer, not an invented connection.
                var transfer: (Int, Int, Double)?
                for i in (a.i + 1)..<first.stops.count where first.alighting[i] {
                    for j in 0..<b.i where second.boarding[j] {
                        let d = first.stops[i].distance(second.stops[j])
                        guard d <= 300 else { continue }
                        let score = d + Double(i - a.i + b.i - j) * 35
                        if let old = transfer, old.2 + Double(old.0 - a.i + b.i - old.1) * 35 <= score { continue }
                        transfer = (i, j, d)
                    }
                }
                if let (i,j,d) = transfer {
                    add(.init(legs: [.init(pattern: a.p, board: a.i, exit: i), .init(pattern: b.p, board: j, exit: b.i)], walk: a.d + b.d + d))
                }
            }
        }
        return Array(best.values.sorted {
            if $0.legs.count != $1.legs.count { return $0.legs.count < $1.legs.count }
            return $0.walk + Double($0.stops) * 35 < $1.walk + Double($1.stops) * 35
        }.prefix(25))
    }
}
