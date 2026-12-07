import Foundation

enum GoogleTransitURLs {
    private static func url(path: String, items: [URLQueryItem]) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.google.com"
        components.path = path
        components.queryItems = [URLQueryItem(name: "api", value: "1")] + items
        // URLComponents leaves "+" literal in query values; Google interprets it as space.
        if let query = components.percentEncodedQuery {
            components.percentEncodedQuery = query.replacingOccurrences(of: "+", with: "%2B")
        }
        return components.url
    }

    static func directions(origin: String, destination: String, mode: String = "transit") -> URL? {
        var items = [URLQueryItem(name: "travelmode", value: ["transit", "walking", "driving"].contains(mode) ? mode : "transit")]
        if !origin.isEmpty { items.append(URLQueryItem(name: "origin", value: origin)) }
        if !destination.isEmpty { items.append(URLQueryItem(name: "destination", value: destination)) }
        return url(path: "/maps/dir/", items: items)
    }

    static func stops(near origin: String) -> URL? {
        let value = origin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        return url(path: "/maps/search/", items: [
            URLQueryItem(name: "query", value: "зупинки громадського транспорту біля " + value)
        ])
    }

    static func map(center: String?) -> URL? {
        var items = [URLQueryItem(name: "map_action", value: "map"),
                     URLQueryItem(name: "layer", value: "transit")]
        if let center, !center.isEmpty {
            items += [URLQueryItem(name: "center", value: center), URLQueryItem(name: "zoom", value: "15")]
        }
        return url(path: "/maps/@/", items: items)
    }
}
