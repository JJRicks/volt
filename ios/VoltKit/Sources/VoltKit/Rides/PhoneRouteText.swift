// Ride details' "Phone & route" section without its map (RidesScreen.phoneRide): the fixes caption (spoken as Track's
// statusText), the GPS distance and Ascent / descent tiles (grade and ascent are smoothed estimates, so ≈ marks the
// ascent), the Acceleration group with its LAB badge (GPS and scooter speed change, min / max; the phone's linear peak),
// then the motion samples line. Compare two rides' GPS lines (RidesScreen.showComparison) read the same track.
import Foundation

public enum PhoneRouteText {
    public struct Section: Equatable, Sendable {
        public let title: String
        public let caption: String
        /// The caption's spoken words (Track.statusText: "85 GPS fixes · 2 low-quality fixes excluded").
        public let spokenCaption: String
        public let tiles: [RideHistoryText.Tile]
        /// rides_acceleration, shown with the LAB badge after it.
        public let accelerationTitle: String
        /// GPS speed change · min / max, Scooter speed change · min / max, Phone linear acceleration · peak.
        public let acceleration: [RideHistoryText.Row]
        /// "1,234 motion samples".
        public let motionSamples: String
    }

    /// RidesScreen.PhoneOverview: details show Phone & route only for a track with a fix or a motion sample.
    public static func shows(_ track: PhoneTrack) -> Bool { track.locationCount > 0 || track.motionSampleCount > 0 }

    /// The two tiles' glyphs (RidesScreen.phoneRide): GPS distance's route and Ascent / descent's hill.
    public static let glyphs = ["route", "hill"]

    public static func section(_ track: PhoneTrack, units: String) -> Section {
        let count = track.locationCount, dropped = track.rejectedLocationCount + track.rejectedElevationCount
        var caption = count == 0 ? TextCatalog.string("rides_gps_no_fixes")
            : TextCatalog.plural("rides_gps_fixes", count, RideHistoryText.grouped(Int64(count)))
        if count > 0 && dropped > 0 { caption += TextCatalog.plural("rides_gps_dropped", dropped, RideHistoryText.grouped(Int64(dropped))) }
        let distance = RideHistoryText.distance(track.distanceMeters.map { $0 / 1000 }, units: units)
        let climb = (track.ascentMeters == nil ? "" : "≈") + height(track.ascentMeters, units: units) + " / " + height(track.descentMeters, units: units)
        let movement = [
            row("rides_gps_speed_change", acceleration(track.minGpsAccelerationMps2) + " / " + acceleration(track.maxGpsAccelerationMps2)),
            row("rides_scooter_speed_change", acceleration(track.minScooterAccelerationMps2) + " / " + acceleration(track.maxScooterAccelerationMps2)),
            row("rides_linear_peak", acceleration(track.maxLinearAccelerationMps2))]
        let samples = Int(clamping: track.motionSampleCount)
        return Section(title: TextCatalog.string("rides_phone_route"), caption: caption, spokenCaption: statusText(track),
                       tiles: [RideHistoryText.Tile(glyph: glyphs[0], label: TextCatalog.string("rides_tile_gps_distance"), value: distance),
                               RideHistoryText.Tile(glyph: glyphs[1], label: TextCatalog.string("rides_tile_ascent_descent"), value: climb)],
                       accelerationTitle: TextCatalog.string("rides_acceleration"), acceleration: movement,
                       motionSamples: TextCatalog.plural("rides_motion_samples", samples, RideHistoryText.grouped(track.motionSampleCount)))
    }

    /// RidesScreen.valueRow: a bare dash reads quiet (the two-sided rows never do: "— / —").
    private static func row(_ key: String, _ value: String) -> RideHistoryText.Row {
        RideHistoryText.Row(label: TextCatalog.string(key), value: value, quiet: value == "—", partialSpoken: nil, reason: nil)
    }

    /// RidesScreen.acceleration: "1.23 m/s² (0.13 g)", or "—".
    public static func acceleration(_ value: Double?) -> String {
        guard let value else { return "—" }
        return TextCatalog.string("rides_acceleration_with_g", RideFormatted.decimal(value, 2).text, TextCatalog.string("rides_unit_acceleration"),
                                  RideFormatted.decimal(value / 9.80665, 2).text, TextCatalog.string("rides_unit_gravity"))
    }

    /// PhoneRideStore.Track.statusText: the fix counts as the caption's spoken words.
    public static func statusText(_ track: PhoneTrack) -> String {
        let count = track.locationCount
        if count == 0 { return TextCatalog.string("maps_track_no_fixes") }
        var text = TextCatalog.plural("maps_track_fixes", count, count)
        let low = track.rejectedLocationCount, outliers = track.rejectedElevationCount
        if low > 0 { text = TextCatalog.plural("maps_track_fixes_low_quality", low, text, low) }
        if outliers > 0 { text = TextCatalog.plural("maps_track_fixes_outliers", outliers, text, outliers) }
        return text
    }

    /// RidesScreen.showComparison's lines from the two rides' phone recordings, after the others once both are read:
    /// GPS distance, then the estimated ascent and descent (≈, or "—"). A ride without a recording reads as an empty
    /// track (PhoneRideStore.load of a missing file): Not measured and "—".
    public static func comparison(_ a: PhoneTrack?, _ b: PhoneTrack?, units: String) -> [RideHistoryText.CompareLine] {
        func km(_ t: PhoneTrack?) -> String { RideHistoryText.distance(t?.distanceMeters.map { $0 / 1000 }, units: units) }
        func approx(_ metres: Double?) -> String { metres == nil ? "—" : "≈" + height(metres, units: units) }
        return [RideHistoryText.line(TextCatalog.string("rides_tile_gps_distance"), km(a), km(b), nil, nil),
                RideHistoryText.line(TextCatalog.string("rides_compare_ascent"), approx(a?.ascentMeters), approx(b?.ascentMeters), nil, nil),
                RideHistoryText.line(TextCatalog.string("rides_compare_descent"), approx(a?.descentMeters), approx(b?.descentMeters), nil, nil)]
    }

    /// RidesScreen.height: metres (km), feet (mi), or both (dual); "—" when unknown.
    public static func height(_ metres: Double?, units: String) -> String {
        guard let metres else { return "—" }
        let feet = RideText.quantity(metres * 3.280839895, unit: "ft", decimals: 0).text
        let m = RideText.quantity(metres, unit: "m", decimals: 0).text
        return units == "km" ? m : units == "dual" ? feet + " / " + m : feet
    }
}
