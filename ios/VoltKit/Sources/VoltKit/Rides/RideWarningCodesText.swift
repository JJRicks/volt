// Ride details' Scooter warning codes section (RidesScreen.WarningSection.rows, Android #992): one row per occurrence in
// time order, worded as riding mode's chip ("Code 36") with its start to the second and how long it showed ("4s", or
// "to the end"), then past the first maxWarningCodes a line saying how many more were left out, then the quiet note.
// Plain values only: RideDetailView draws them.

import Foundation

extension RideHistoryText {
    public struct WarningSection: Equatable, Sendable {
        public let title: String
        public let rows: [Row]
        /// "30 more codes not listed", or nil when every occurrence is listed.
        public let more: String?
        public let note: String
    }

    /// The section for a ride's known codes; nil when it has none (no heading, no "No codes" row). `clock` words a start
    /// time to the second in the rider's 12 or 24 hours (DisplayTime.clockSeconds).
    public static func warningSection(_ codes: [RideStore.WarningCode], omitted: Int64,
                                      clock: (Int64) -> String) -> WarningSection? {
        guard !codes.isEmpty else { return nil }
        var rows: [Row] = []
        for code in codes {
            rows.append(Row(label: TextCatalog.string("riding_warning_code_short", String(code.code)),
                            value: TextCatalog.string("rides_warning_code_when", clock(code.startWallMs), warningLasted(code)),
                            quiet: false, partialSpoken: nil, reason: nil))
        }
        var more: String?
        if omitted > 0 {
            let count = Int(Swift.min(Int64(Int32.max), omitted))
            more = TextCatalog.plural("rides_warning_codes_more", count, count)
        }
        return WarningSection(title: TextCatalog.string("rides_warning_codes"), rows: rows, more: more,
                              note: TextCatalog.string("rides_warning_codes_note"))
    }

    /// How long a code showed: "to the end", else whole seconds rounded, and never "0s" (a code seen at a single
    /// reading still showed).
    static func warningLasted(_ code: RideStore.WarningCode) -> String {
        if code.toEnd { return TextCatalog.string("rides_warning_code_to_end") }
        let rounded: Int64 = (code.durationMs &+ 500) / 1000 * 1000
        return duration(Swift.max(1000, rounded))
    }
}
