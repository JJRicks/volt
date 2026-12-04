// Ride details' "Phone & route" section without its map (RidesScreen.phoneRide: the fixes caption, then the GPS
// distance and Ascent / descent tiles; grade and ascent are smoothed estimates, so ≈ marks the ascent). The map is the
// maps lane's; the Acceleration group (GPS and scooter speed change, the linear peak) waits for PhoneTrack to keep the
// telemetry's and motion's extremes.
import Foundation

public enum PhoneRouteText {
    public struct Section: Equatable, Sendable {
        public let title: String
        public let caption: String
        public let tiles: [RideHistoryText.Tile]
    }

    /// The two tiles' glyphs (RidesScreen.phoneRide): GPS distance's route and Ascent / descent's hill.
    public static let glyphs = ["route", "hill"]

    public static func section(_ track: PhoneTrack, units: String) -> Section {
        let count = track.locationCount, dropped = track.rejectedLocationCount + track.rejectedElevationCount
        var caption = count == 0 ? TextCatalog.string("rides_gps_no_fixes")
            : TextCatalog.plural("rides_gps_fixes", count, RideHistoryText.grouped(Int64(count)))
        if count > 0 && dropped > 0 { caption += TextCatalog.plural("rides_gps_dropped", dropped, RideHistoryText.grouped(Int64(dropped))) }
        let distance = RideHistoryText.distance(track.distanceMeters.map { $0 / 1000 }, units: units)
        let climb = (track.ascentMeters == nil ? "" : "≈") + height(track.ascentMeters, units: units) + " / " + height(track.descentMeters, units: units)
        return Section(title: TextCatalog.string("rides_phone_route"), caption: caption,
                       tiles: [RideHistoryText.Tile(glyph: glyphs[0], label: TextCatalog.string("rides_tile_gps_distance"), value: distance),
                               RideHistoryText.Tile(glyph: glyphs[1], label: TextCatalog.string("rides_tile_ascent_descent"), value: climb)])
    }

    /// RidesScreen.height: metres (km), feet (mi), or both (dual); "—" when unknown.
    public static func height(_ metres: Double?, units: String) -> String {
        guard let metres else { return "—" }
        let feet = RideText.quantity(metres * 3.280839895, unit: "ft", decimals: 0).text
        let m = RideText.quantity(metres, unit: "m", decimals: 0).text
        return units == "km" ? m : units == "dual" ? feet + " / " + m : feet
    }
}
