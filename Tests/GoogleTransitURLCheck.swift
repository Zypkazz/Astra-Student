import Foundation

@main struct GoogleTransitURLCheck {
    static func params(_ url: URL?) -> [String:String] {
        guard let url, url.scheme == "https", url.host == "www.google.com",
              let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            fatalError("Invalid Google Maps URL")
        }
        return Dictionary(uniqueKeysWithValues: (c.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }
    static func main() {
        let origin = "50.4,30.5"
        let destination = "Київ, вул. + 12 & 3"
        let route = GoogleTransitURLs.directions(origin: origin, destination: destination)
        let p = params(route)
        precondition(p["api"] == "1" && p["origin"] == origin && p["destination"] == destination && p["travelmode"] == "transit")
        precondition(route?.absoluteString.contains("%2B") == true)
        precondition(params(GoogleTransitURLs.directions(origin: "", destination: destination))["origin"] == nil)
        precondition(params(GoogleTransitURLs.stops(near: origin))["query"]?.contains(origin) == true)
        precondition(GoogleTransitURLs.stops(near: "") == nil)
        let m = params(GoogleTransitURLs.map(center: origin))
        precondition(m["map_action"] == "map" && m["layer"] == "transit" && m["center"] == origin)
        print("Google Maps URL checks passed")
    }
}
