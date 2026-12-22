actor PlaceNames {
    func name(for location: CLLocation) async -> String? {
        // key = coordinate rounded to 0.01 degrees (about 1 km), cached on disk
        guard let request = MKReverseGeocodingRequest(location: location) else { return nil }
        request.preferredLocale = Locale(identifier: "it_IT")
        let item = try? await request.mapItems.first
        return item?.addressRepresentations?.cityName ?? item?.addressRepresentations?.regionName
    }
}
