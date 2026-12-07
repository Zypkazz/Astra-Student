import Foundation

struct RailTrip: Identifiable, Codable, Sendable {
    let id: String
    let departure: String
    let arrival: String
    let duration: String
    let service: String
    let days: String
}

enum RailHTML {
    static func matches(_ pattern: String, _ text: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { match in
            (0..<match.numberOfRanges).map { i in
                let r = match.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
        }
    }
    static func clean(_ html: String) -> String {
        var s = html.replacingOccurrences(of: "<(?:script|style)\\b[^>]*>.*?</(?:script|style)>", with: " ", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        for (a,b) in [("&nbsp;"," "),("&#160;"," "),("&amp;","&"),("&ndash;","–"),("&mdash;","—"),("&rarr;","→"),("&#8594;","→"),("&quot;","\""),("&apos;","'")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        return s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func time(_ text: String) -> String? {
        guard let m = matches(#"\b([01]?\d|2[0-3])[.:]([0-5]\d)\b"#, text).first, let hour = Int(m[1]) else { return nil }
        return String(format: "%02d", hour) + ":" + m[2]
    }
    static func parse(_ html: String) -> [RailTrip] {
        var result: [RailTrip] = []
        var seen = Set<String>()
        for table in matches(#"<table\b[^>]*>(.*?)</table\s*>"#, html) {
            let rows = matches(#"<tr\b[^>]*>(.*?)(?=<tr\b|</tr\s*>|$)"#, table[1]).map { row in
                matches(#"<t[dh]\b[^>]*>(.*?)(?=<t[dh]\b|</t[dh]\s*>|$)"#, row[1]).map { $0[1] }
            }.filter { !$0.isEmpty }
            var columns: [Int]? = nil
            for raw in rows {
                let cells = raw.map(clean)
                let lower = cells.map { $0.lowercased() }
                func index(_ terms: [String]) -> Int {
                    lower.firstIndex { value in terms.contains { value.contains($0) } } ?? -1
                }
                let dep = index(["відправ", "відпр.", "виїзд", "відбут"])
                let arr = index(["прибут", "приб.", "приїзд"])
                let num = index(["номер", "поїзд", "потяг", "рейс", "№", "електрич"])
                if dep >= 0 && arr >= 0 && dep != arr {
                    columns = [dep, arr, num, index(["маршрут", "сполучення"]), index(["дорозі", "тривалість", "час у"]), index(["графік", "курсу", "дні"])]
                    continue
                }
                func get(_ i: Int) -> String { cells.indices.contains(i) ? cells[i] : "" }
                var departure: String?; var arrival: String?; var service = ""; var duration = ""; var days = ""
                if let c = columns {
                    departure = time(get(c[0])); arrival = time(get(c[1]))
                    service = [get(c[2]), get(c[3])].filter { !$0.isEmpty }.joined(separator: " · ")
                    duration = get(c[4]); days = get(c[5])
                    if raw.indices.contains(c[5]) {
                        let notes = matches(#"(?:title|alt)\s*=\s*["']([^"']+)["']"#, raw[c[5]]).map { clean($0[1]) }.filter { !$0.isEmpty }
                        if !notes.isEmpty { days = ([days] + notes).filter { !$0.isEmpty }.joined(separator: " · ") }
                    }
                } else if cells.count >= 6, time(get(3)) != nil, time(get(4)) != nil, !matches(#"\b\d{3,5}\b"#,get(1)).isEmpty {
                    // Poizdato table without a header: type, number, route, departure, arrival, duration, days.
                    departure = time(get(3)); arrival = time(get(4)); service = get(1) + " · " + get(2); duration = get(5); days = get(6)
                } else if cells.count >= 4, time(get(0)) != nil, time(get(1)) != nil, !matches(#"\b\d{3,5}\b"#,get(3)).isEmpty {
                    // Reiky table without a header.
                    departure = time(get(0)); arrival = time(get(1)); duration = get(2); service = get(3); days = get(4)
                }
                guard let a = departure, let b = arrival, !matches(#"\d{3,5}"#,service).isEmpty else { continue }
                let id = a + "|" + b + "|" + service
                guard seen.insert(id).inserted else { continue }
                result.append(RailTrip(id: id, departure: a, arrival: b, duration: duration, service: service, days: days))
            }
        }
        return result.sorted { $0.departure < $1.departure }
    }
}
