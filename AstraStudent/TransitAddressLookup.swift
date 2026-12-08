import SwiftUI
import MapKit
import CoreLocation

struct TransitAddressMatch: Identifiable {
    let id = UUID()
    let title: String
    let subtitle: String
    let coordinate: CLLocationCoordinate2D
}

struct TransitAddressChoices: Identifiable {
    let id = UUID()
    let target: String
    let matches: [TransitAddressMatch]
}

enum TransitAddressLookup {
    @MainActor static func search(_ query: String) async throws -> [TransitAddressMatch] {
        let parts = query.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 2, let lat = Double(parts[0]), let lon = Double(parts[1]) {
            let coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            if CLLocationCoordinate2DIsValid(coordinate) {
                return [TransitAddressMatch(title: query, subtitle: "GPS", coordinate: coordinate)]
            }
        }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = [.address, .pointOfInterest]
        request.region = MKCoordinateRegion(center: .init(latitude: 50.49, longitude: 30.35), span: .init(latitudeDelta: 1.2, longitudeDelta: 1.8))
        if let response = try? await MKLocalSearch(request: request).start() {
            let matches = response.mapItems.compactMap { item -> TransitAddressMatch? in
                let p = item.placemark
                guard p.isoCountryCode == nil || p.isoCountryCode == "UA", CLLocationCoordinate2DIsValid(p.coordinate) else { return nil }
                let detail = [p.locality, p.thoroughfare, p.subThoroughfare].compactMap { $0 }.joined(separator: ", ")
                return TransitAddressMatch(title: item.name ?? query, subtitle: detail, coordinate: p.coordinate)
            }
            if !matches.isEmpty { return Array(matches.prefix(15)) }
        }
        try Task.checkCancellation()
        let region = CLCircularRegion(center: .init(latitude: 50.49, longitude: 30.35), radius: 100000, identifier: "Kyiv region")
        let geocoder = CLGeocoder()
        let places = try await geocoder.geocodeAddressString(query, in: region, preferredLocale: Locale(identifier: "uk_UA"))
        return places.compactMap { p in
            guard let coordinate = p.location?.coordinate, p.isoCountryCode == nil || p.isoCountryCode == "UA" else { return nil }
            let detail = [p.locality, p.thoroughfare, p.subThoroughfare].compactMap { $0 }.joined(separator: ", ")
            return TransitAddressMatch(title: p.name ?? query, subtitle: detail, coordinate: coordinate)
        }
    }
}

struct TransitAddressResults: View {
    let choices: TransitAddressChoices
    let onSelect: (TransitAddressMatch) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List(choices.matches) { match in
                Button { onSelect(match) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(match.title).font(.headline)
                        if !match.subtitle.isEmpty { Text(match.subtitle).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }.navigationTitle("Оберіть адресу")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Скасувати") { dismiss() } }
                }
        }.preferredColorScheme(.dark)
    }
}
