// The stale-age footer under a classic Widgets Home card (DashboardScreen.Tile's footer): when a reading the card shows
// is last known, a clock and the oldest one's short age ("now", "5 min", "2 h", "3 d") sit at the card's foot, said
// as "Last seen <time>". The newer Home cards (lock bar, Scooter overview, Reading tiles, Setting tiles) never carry
// it, and neither does a card whose oldest reading is as old as the header's own "last seen".

import SwiftUI
import VoltKit

enum WidgetAgeFooter {
    /// Tile.refresh's shown readings by type: its amounts and watched keys, the single reading's metric, the battery's
    /// level. Charts, the lock, shortcuts, the recorder and the note have none.
    static func keys(_ widget: DashboardConfig.Widget) -> [String] {
        switch widget.type {
        case "metric", "gauge": return [widget.metric]
        case "battery": return ["battery_percent"] + widget.keys
        case "scooter", "readings": return widget.keys
        case "health": return ["battery_health_percent", "charge_cycles", "rated_capacity_ah"]
        case "trip": return TripWidget.keys
        default: return []
        }
    }

    /// DashboardScreen.newHome: the newer cards keep their own last-known look and no footer.
    static func newHome(_ type: String) -> Bool { ["lockbar", "overview", "tiles", "shortcuts"].contains(type) }

    /// The oldest last-known capture (wall ms) among `keys`, or nil when every shown reading is live or absent. A
    /// reading with no time to show (dated 0, or out of range) is left out, as the header leaves out such a time (#849 r1).
    static func oldestStale(_ keys: [String], _ reading: (String) -> HistoryReading?) -> Int64? {
        var oldest: Int64?
        for key in keys {
            guard let r = reading(key), r.value != nil, !r.live, DisplayTime.shows(r.capturedWallMs) else { continue }
            oldest = min(oldest ?? r.capturedWallMs, r.capturedWallMs)
        }
        return oldest
    }

    /// DashboardScreen.shortAge.
    static func shortAge(_ wallMs: Int64, nowMs: Int64) -> String {
        let minutes = max(0, nowMs - wallMs) / 60_000
        if minutes < 1 { return TextCatalog.string("dashboard_age_now") }
        if minutes < 60 { return TextCatalog.string("dashboard_age_minutes", String(minutes)) }
        if minutes < 24 * 60 { return TextCatalog.string("dashboard_age_hours", String(minutes / 60)) }
        return TextCatalog.string("dashboard_age_days", String(minutes / (24 * 60)))
    }

    /// The footer's words and its spoken sentence, or nil for none: a classic card with a last-known reading whose
    /// time isn't the header's own "last seen" (shown while the link isn't live).
    /// `charging`: the Battery card shows its charging strip, and no footer under it (Tile.refresh hides it with
    /// chargingData; #849 r1).
    /// `zone` and `use24Hour`: the clock the "last seen" times are written in (the iPhone's, unless a test pins one).
    static func text(_ widget: DashboardConfig.Widget, reading: (String) -> HistoryReading?, headerSeen: Date?, charging: Bool = false,
                     now: Date = Date(), zone: TimeZone = .current,
                     use24Hour: Bool = AppSettingsState.use24Hour) -> (shown: String, spoken: String)? {
        if charging && widget.type == "battery" { return nil }
        guard !newHome(widget.type), let oldest = oldestStale(keys(widget), reading) else { return nil }
        let when = DashboardState.lastSeenText(Date(timeIntervalSince1970: Double(oldest) / 1000), now: now, zone: zone, use24Hour: use24Hour)
        if let headerSeen, !when.isEmpty,
           DashboardState.lastSeenText(headerSeen, now: now, zone: zone, use24Hour: use24Hour) == when { return nil }
        let nowMs = Int64((now.timeIntervalSince1970 * 1000).rounded(.down))
        return (shortAge(oldest, nowMs: nowMs), when.isEmpty ? shortAge(oldest, nowMs: nowMs) : TextCatalog.string("dashboard_last_seen", when))
    }
}

/// The footer line: a 13 pt clock and the age in the dim small-text colour (staleSmall, 4.5:1 at 12 pt; #849 r1), 4 pt
/// under the card's body.
struct WidgetAgeFooterLine: View {
    let shown: String
    let spoken: String

    var body: some View {
        HStack(spacing: 4) {
            WidgetGlyph(key: "clock", size: 13)
            Text(shown).font(VoltType.caption.font).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(VoltPalette.staleSmall)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        // Its long press shows the same "Last seen <time>" (Tile's footer.setTooltipText).
        .widgetTooltip(spoken)
    }
}
