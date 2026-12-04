// MainActivity.RangeSourceSheet's decisions and words, without its views: what a tap on an option does, what each
// option says about itself, the status line under them, and the learned summary ("About 10 km at 50% · likely 8–12 km").
// The choice itself is stored under RangeSource.key (a local choice: it never writes the scooter's range mode).

import Foundation

public enum RangeSourceSheet {
    /// ScooterService.requestLearnedRangeEstimate's reasons for an unavailable estimate, as codes: Android keeps English
    /// words there ("Sample data", "Choose a scooter first", "Recorded rides could not be analyzed"), and neither app
    /// shows them; the sheet and Home go by the status alone.
    public static let reasonSimulation = "sample-data", reasonNoScooter = "no-scooter", reasonUnreadable = "rides-unreadable"

    /// What a tap on an option does (RangeSourceSheet.choose).
    public enum Tap: Equatable {
        /// "Exit simulation to use saved rides." (a toast): Volt's estimate needs recorded rides.
        case exitSimulation
        /// "Checking saved rides…" (a toast): the estimate is still being read.
        case checking
        /// The last read failed: read again.
        case retry
        /// Too few rides: the "More rides needed" explanation, the choice unchanged.
        case moreRides
        /// Store the choice. `followMode`: an explicit Scooter choice also turns following the drive mode on
        /// (range_follow_mode_<id>) where it was off; `intro`: the first Volt choice shows "Volt's estimate" once.
        case apply(learned: Bool, followMode: Bool, intro: Bool)
    }

    /// RangeSourceSheet.choose, after its stale-revision re-read (the caller asks again first, so `pending` is true then).
    public static func choose(learned: Bool, simulating: Bool, pending: Bool, status: LearnedRangeEstimate.Status?,
                              followsRidingMode: Bool, introSeen: Bool) -> Tap {
        if learned && simulating { return .exitSimulation }
        if learned && (pending || status == nil) { return .checking }
        if learned && status == .UNAVAILABLE { return .retry }
        if learned && status == .INSUFFICIENT { return .moreRides }
        return .apply(learned: learned, followMode: !learned && !followsRidingMode, intro: learned && !introSeen)
    }

    /// One option's look and what VoiceOver says about it (RangeSourceSheet.refresh): `index` 0 is the scooter's
    /// estimate, 1 Volt's. Volt's is drawn muted while it can't be chosen as it stands.
    public struct Option: Equatable {
        public let selected: Bool
        public let unavailable: Bool
        /// "Selected" / "Not selected", with the reason Volt's can't be used yet (", checking saved rides").
        public let state: String
    }

    public static func option(_ index: Int, learned: Bool, simulating: Bool, pending: Bool,
                              status: LearnedRangeEstimate.Status?) -> Option {
        let on = learned == (index == 1)
        let ready = !pending && status == .READY
        let unavailable = index == 1 && !ready
        var state = on ? TextCatalog.string("common_selected") : TextCatalog.string("main_range_not_selected")
        if unavailable {
            state += simulating ? TextCatalog.string("main_range_state_simulation")
                : pending || status == nil ? TextCatalog.string("main_range_state_checking")
                : status == .INSUFFICIENT ? TextCatalog.string("main_range_state_more")
                : TextCatalog.string("main_range_state_retry")
        }
        return Option(selected: on, unavailable: unavailable, state: state)
    }

    /// The line under the options ("" for none; the spinner shows beside it while `pending`).
    public static func status(learned: Bool, simulating: Bool, pending: Bool, status: LearnedRangeEstimate.Status?,
                              summary: () -> String) -> String {
        if simulating { return TextCatalog.string("main_range_exit_simulation") }
        if pending { return TextCatalog.string("main_range_checking") }
        guard let status else { return "" }
        if status == .UNAVAILABLE { return TextCatalog.string("main_range_read_failed") }
        if learned && status == .INSUFFICIENT { return TextCatalog.string("main_range_using_scooter") }
        if learned && status == .READY { return summary() }
        return ""
    }

    /// RangeSourceSheet.learnedSummary: the learned forecast at the last battery reading, "" without one. `units`: the
    /// app's "units" setting (mi, km or dual).
    public static func summary(_ result: LearnedRangeEstimate.Result, batteryPercent: Double?, units: String) -> String {
        guard let percent = batteryPercent, let km = result.remainingKm(percent) else { return "" }
        let at = String(javaRound(percent))
        let low = result.likelyLowKm(percent), high = result.likelyHighKm(percent)
        if let low, let high {
            return TextCatalog.string("main_range_summary_likely", wholeDistance(km, km, units: units), at, wholeDistance(low, high, units: units))
        }
        return TextCatalog.string("main_range_summary", wholeDistance(km, km, units: units), at)
    }

    /// RangeSourceSheet.wholeDistance: whole numbers in the rider's units, a span where low and high differ.
    static func wholeDistance(_ lowKm: Double, _ highKm: Double, units: String) -> String {
        let km = span(lowKm, highKm, TextCatalog.string("units_km"))
        let mi = span(lowKm / 1.609344, highKm / 1.609344, TextCatalog.string("units_mi"))
        return units == "km" ? km : units == "dual" ? TextCatalog.string("fmt_dual", mi, km) : mi
    }

    static func span(_ low: Double, _ high: Double, _ unit: String) -> String {
        let a = javaRound(low), b = javaRound(high)
        return a == b ? TextCatalog.string("fmt_quantity", String(a), unit) : TextCatalog.string("fmt_range", String(a), String(b), unit)
    }

    /// Java's Math.round(double).
    static func javaRound(_ x: Double) -> Int64 {
        guard x.isFinite else { return 0 }
        return Int64((x + 0.5).rounded(.down))
    }
}
