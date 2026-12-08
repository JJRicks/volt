// Data's Overview card (StatsScreen.refreshOverview and rangeHeadline): the battery ring's figure and caption, the range
// headline, the electrical line (voltage · current · power), the pack line (temperature, then the health estimate with
// its "est." tag), and the battery's last-seen line when it isn't live. Also the readings it reads, built from the
// iPhone's connection the way Android's displayReadings builds them (key, value, number, when, live).
import Foundation

public struct StatsOverview: Equatable, Sendable {
    /// The ring's percentage (nil: no reading) and its caption: "" live, "Last seen", or "No reading".
    public let ringPercent: Double?
    public let ringCaption: String
    public let ringLive: Bool
    /// Whether the ring has any battery reading, live or last seen (false: the "No reading" caption).
    public let ringHasReading: Bool
    public let headline: String
    public let headlineLive: Bool
    /// The detail lines, in order; the pack line's `chip` is the health estimate's tag after it.
    public let lines: [Line]

    public struct Line: Equatable, Sendable {
        public let text: String
        public let chip: Bool
        public init(_ text: String, chip: Bool = false) { self.text = text; self.chip = chip }
    }

    /// The ring as VoiceOver reads it (Ui.BatteryRing.describe; Data's ring never shows charging: StatsScreen passes false).
    /// With no reading at all the ring says the no-reading words ("Battery not reported, No reading"), not the
    /// last-seen template: there is no last-seen reading to speak of (#975 F08; Android's setLive(false) says "last
    /// seen reading" here too, a difference row).
    public var ringSpoken: String {
        StatsOverview.ringDescription(percent: ringPercent, caption: ringCaption, charging: false, live: ringLive || !ringHasReading)
    }

    /// Ui.BatteryRing.describe: one whole template per state (ui_battery_description*), filled with the level ("82
    /// percent", or "not reported" without a level from 0 to 100) and, when there is one, the caption.
    public static func ringDescription(percent: Double?, caption: String, charging: Bool, live: Bool) -> String {
        let level: String
        if let p = percent, p.isFinite, p >= 0, p <= 100 {
            let whole = Int((p + 0.5).rounded(.down)) // Java's Math.round
            level = TextCatalog.plural("ui_battery_percent", whole, whole)
        } else {
            level = TextCatalog.string("ui_battery_not_reported")
        }
        let key = "ui_battery_description" + (charging ? "_charging" : "") + (live ? "" : "_last_seen")
        return caption.isEmpty ? TextCatalog.string(key, level) : TextCatalog.string(key + "_caption", level, caption)
    }

    /// The details as VoiceOver reads them: the tag said as a word ("Health 97 % estimated").
    public var spokenDetails: String {
        lines.map { line in
            guard line.chip else { return line.text }
            var text = line.text
            if text.hasSuffix("\u{00A0}") { text.removeLast() }
            return text + TextCatalog.string("stats_health_chip_said")
        }.joined(separator: "\n")
    }

    /// - Parameters:
    ///   - readings: the display readings by key (StatsScreen: service.displayReadings()).
    ///   - range: the range Home shows (dashboardReadings' remaining_range_km).
    ///   - display: a reading's value as Data writes it (StatsScreen.display).
    ///   - savedTime: a last-seen line for a capture time (StatsScreen.savedTime).
    public init(readings: [String: HistoryReading], range: HistoryReading?, units: String,
                display: (HistoryReading) -> String, savedTime: (Int64) -> String) {
        let soc = readings["battery_percent"]
        ringPercent = soc?.number
        if soc == nil || soc?.value == nil { ringCaption = TextCatalog.string("stats_battery_no_reading") }
        else { ringCaption = soc!.live ? "" : TextCatalog.string("stats_battery_last_seen") }
        ringLive = soc?.live ?? false
        ringHasReading = soc?.value != nil
        headline = StatsOverview.rangeHeadline(range, units: units)
        headlineLive = range.map { $0.live && $0.value != nil } ?? false
        var electrical: [String] = []
        for key in ["voltage_v", "current_a", "power_w"] {
            if let r = readings[key], r.value != nil { electrical.append(display(r)) }
        }
        var pack = ""
        var chip = false
        if let t = readings["temperature_c"], t.value != nil { pack += TextCatalog.string("stats_pack") + display(t) }
        if let h = readings["battery_health_percent"], h.value != nil {
            let lead = pack.isEmpty ? TextCatalog.string("stats_health") : TextCatalog.string("stats_health_after")
            pack += lead + display(h) + "\u{00A0}"
            chip = true
        }
        var lines: [Line] = []
        if !electrical.isEmpty { lines.append(Line(electrical.joined(separator: " · "))) }
        if !pack.isEmpty { lines.append(Line(pack, chip: chip)) }
        if let soc, soc.value != nil, !soc.live { lines.append(Line(savedTime(soc.capturedWallMs))) }
        self.lines = lines
    }

    /// StatsScreen.rangeHeadline: "≈ 24 mi left" (whole units, rounded half up), both units with "dual", the scooter's
    /// own text for a range with no number, "Range not reported" without one.
    public static func rangeHeadline(_ range: HistoryReading?, units: String) -> String {
        guard let range, let value = range.value else { return TextCatalog.string("stats_range_not_reported") }
        guard let number = range.number else { return TextCatalog.string("stats_range_value", value) }
        let km = javaRound(number), miles = javaRound(number / RideStore.kmPerMile)
        let amount: String
        if units == "km" {
            amount = TextCatalog.string("fmt_quantity", String(km), TextCatalog.string("units_km"))
        } else if units == "dual" {
            amount = TextCatalog.string("stats_range_dual", String(miles), TextCatalog.string("units_mi"), String(km), TextCatalog.string("units_km"))
        } else {
            amount = TextCatalog.string("fmt_quantity", String(miles), TextCatalog.string("units_mi"))
        }
        return TextCatalog.string("stats_range_left", amount)
    }

    /// Java's Math.round(double): floor(x + 0.5), saturating, NaN as 0.
    static func javaRound(_ x: Double) -> Int64 {
        if x.isNaN { return 0 }
        let r = (x + 0.5).rounded(.down)
        if r >= 9.223372036854775807e18 { return Int64.max }
        if r <= -9.223372036854775808e18 { return Int64.min }
        return Int64(r)
    }

    /// StatsScreen.display on the iPhone: the reading's text with Data's unit rules (ReadingText.liveStats), "Not
    /// reported" without one.
    public static func display(_ r: HistoryReading, units: String, temperature: String) -> String {
        ReadingText.liveStats(key: r.key, value: r.value, number: r.number, units: units, temperature: temperature)
            ?? TextCatalog.string("common_not_reported")
    }

    /// StatsScreen.savedTime: "Last seen 14:02", or "Last seen" for no time.
    public static func savedTime(_ capturedWallMs: Int64, recent: (Int64) -> String) -> String {
        capturedWallMs <= 0 ? TextCatalog.string("stats_last_seen") : TextCatalog.string("stats_last_seen_when", recent(capturedWallMs))
    }
}

/// Android's displayReadings from the iPhone's connection: each reading with a value, live by its own freshness rule,
/// dated by when it last arrived (wallMs).
public enum StatsDisplayReadings {
    public static func make(metrics: [Metric], liveKeys: Set<String>, sessionNowMs: Int64, wallNow: Int64,
                            lastSeenWallMs: Int64, keptWallMs: Int64? = nil, keptWallByKey: [String: Int64] = [:]) -> OrderedMap<HistoryReading> {
        var out = OrderedMap<HistoryReading>()
        for m in metrics {
            let live = liveKeys.contains(m.key) && m.value != nil
            let wall = wallMs(m, sessionNowMs: sessionNowMs, wallNow: wallNow, keptWallMs: keptWallByKey[m.key] ?? keptWallMs,
                              lastSeenWallMs: lastSeenWallMs)
            out.put(m.key, HistoryReading(key: m.key, label: m.label, group: m.group, value: m.value, unit: HistoryCatalog.unitFor(m.key),
                                          number: m.numericValue, capturedWallMs: wall, live: live))
        }
        return out
    }

    /// When a reading last arrived (wall ms), as Android's saved reading keeps its own capturedWallMs (#743 r2 F08): a
    /// session's reading by its own read time (the session clock, against the last report's wall and session times),
    /// live or not; a kept one (no read time: Telemetry.lastKnown) by when it was kept; else the last-seen time.
    public static func wallMs(_ m: Metric, sessionNowMs: Int64, wallNow: Int64, keptWallMs: Int64?, lastSeenWallMs: Int64) -> Int64 {
        if m.updatedMs > 0 && wallNow > 0 { return wallNow - Swift.max(0, sessionNowMs - m.updatedMs) }
        if m.updatedMs == 0, let keptWallMs, keptWallMs > 0 { return keptWallMs }
        return lastSeenWallMs
    }
}
