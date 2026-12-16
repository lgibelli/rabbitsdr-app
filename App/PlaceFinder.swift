import MapKit

/// Where a town is, from its name, with Apple's maps. macOS sends what was typed to Apple, and only when asked.
enum PlaceFinder {
    /// The first place Apple's maps name for it, or nil if they know none. Throws when they don't answer.
    @MainActor static func find(_ typed: String) async throws -> FoundPlace? {
        guard let request = MKGeocodingRequest(addressString: typed) else { return nil }
        let items: [MKMapItem]
        do { items = try await request.mapItems }
        catch let e as MKError where e.code == .placemarkNotFound { return nil }
        guard let item = items.first else { return nil }
        let c = item.location.coordinate, r = item.addressRepresentations
        let name = r?.cityName ?? item.name ?? typed
        let about = r?.cityWithContext(.full) ?? item.address?.shortAddress ?? item.address?.fullAddress ?? name
        return FoundPlace(typed: typed, latitude: c.latitude, longitude: c.longitude, name: name, about: about)
    }
}
