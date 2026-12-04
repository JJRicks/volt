// Which scooter rows each Controls page shows, and in what order. Ported from Volt's ControlsPages.java (the Hub
// layout plan's one table), plus the row rules MainActivity applies over it (offered, rowOffered, topSpeedCard,
// labOffered), decided from the model alone. Pure.
// Parity: ios/Parity/controls-ui-v1.json (tests/ParityExportControlsUi.java).
//
// One deliberate difference: Android also lists the UT5 MAX catalogue rows (unavailable) for a profile with no identity
// evidence, and Range estimate everywhere for Volt's own estimate. The iPhone lists only what the resolver maps for
// this model, so an unknown model gets readings and lock only.

public enum ControlsPages {
    // HubPages ids.
    public static let search = "search", controls = "controls", controlsAssists = "controls.assists", controlsLimits = "controls.limits"
    public static let battery = "battery", batteryModes = "battery.modes", batteryEstimates = "battery.estimates", batteryHistory = "battery.history"
    public static let lights = "lights", lightsLine = "lights.line", lightsStar = "lights.star", security = "security"

    // Hand-built row ids (ScooterMenuLayout, ControlsPages).
    public static let chargeLive = "charge_live", chargeDone = "charge_done", chargeHistory = "charge_history", usableEnergy = "usable_energy"
    public static let headlightInfo = "headlight_info", clockSync = "clock_sync"
    static let scheduleTest = "schedule_test", charger = "charger"
    static let chargeAlert = "charge_alert", lowAlert = "low_alert"

    public static let link = "link:"
    /// Controls never placed as rows: the lock bar, the handlebar PIN and proximity unlock live elsewhere.
    public static let never = ["lock", "pin", "proximity_key"]
    static let ownCard = [chargeHistory]
    /// Row ids no page shows any more, each still reachable elsewhere (ControlsPages.RETIRED): Rename (My scooters), the
    /// zones row (the Line lights and Star lights links), Maintenance reminders and Security (pages of their own now).
    public static let retired = ["scooter_name", "light_zones", "maintenance_reminders", "security_link"]

    public struct Spec: Equatable, Sendable {
        public let page: String
        public let rows: [String]
        /// The UT5 MAX top speed card leads the page (another model's maximum_speed table is an ordinary row).
        public let topSpeed: Bool
        public let search: Bool
        public func includes(_ id: String) -> Bool { rows.contains(id) }
    }

    public static func linkTo(_ page: String) -> String { link + page }
    public static func isLink(_ id: String) -> Bool { id.hasPrefix(link) }
    public static func linkTarget(_ id: String) -> String? { isLink(id) ? String(id.dropFirst(link.count)) : nil }

    private static func family(_ prefix: String) -> [String] { ScooterCommands.catalog().map(\.key).filter { $0.hasPrefix(prefix) } }

    /// Every page with rows, in Java's order.
    public static let specs: [Spec] = [
        Spec(page: search, rows: [], topSpeed: false, search: true),
        Spec(page: controls, rows: ["maximum_speed", "cruise_control", "energy_recovery", "traction_control", "acceleration", "dual_drive",
                                    linkTo(controlsAssists), linkTo(controlsLimits)], topSpeed: true, search: false),
        Spec(page: controlsAssists, rows: ["parking_assist", "hill_start_assist", "hill_descent_control", "start_speed"], topSpeed: false, search: false),
        Spec(page: controlsLimits, rows: ["speed_limit", "drive_speed_limit", "overspeed_control"], topSpeed: false, search: false),
        Spec(page: battery, rows: ["charge_limit", "timed_charging", "charge_start", chargeDone, chargeAlert, lowAlert, chargeLive,
                                   chargeHistory, "range_algorithm", usableEnergy, linkTo(batteryModes), linkTo(batteryEstimates),
                                   linkTo(batteryHistory)], topSpeed: false, search: false),
        Spec(page: batteryModes, rows: ["low_power", "long_range_mode"], topSpeed: false, search: false),
        Spec(page: batteryEstimates, rows: [charger, scheduleTest], topSpeed: false, search: false),
        Spec(page: lights, rows: [headlightInfo, "headlight", "auto_sensor"] + ScooterCommands.oemOnly().map(\.key)
                + [linkTo(lightsLine), linkTo(lightsStar), "turn_sound", "prompt_tone", "display_units", clockSync], topSpeed: false, search: false),
        Spec(page: lightsLine, rows: family("line_"), topSpeed: false, search: false),
        Spec(page: lightsStar, rows: family("star_"), topSpeed: false, search: false),
        Spec(page: security, rows: ["lock_expiry"], topSpeed: false, search: false),
    ]

    public static func spec(_ page: String?) -> Spec? { page.flatMap { p in specs.first { $0.page == p } } }
    public static func pages() -> [String] { specs.map(\.page) }

    public static func labEntryShown(_ ordinaryRow: Bool, _ inModelLab: Bool, _ experimentalDecision: Bool) -> Bool {
        !ordinaryRow && inModelLab && experimentalDecision
    }

    /// Whether a link to a page shows: the page has a row (or a link) that shows. A page these rows don't build always shows.
    public static func linkShown(_ page: String, _ shown: (String) -> Bool) -> Bool {
        var seen = Set<String>()
        return linkShown(page, shown, &seen)
    }
    private static func linkShown(_ page: String, _ shown: (String) -> Bool, _ seen: inout Set<String>) -> Bool {
        guard let spec = spec(page) else { return true }
        if !seen.insert(page).inserted { return false }
        for id in spec.rows {
            if let target = linkTarget(id) { if linkShown(target, shown, &seen) { return true } } else if shown(id) { return true }
        }
        return false
    }

    /// Where a page's trailing links start their own card; rows.count keeps one card.
    public static func linksCardFrom(_ spec: Spec?) -> Int {
        guard let spec else { return 0 }
        var from = spec.rows.count
        while from > 0 && isLink(spec.rows[from - 1]) { from -= 1 }
        return from == 0 ? spec.rows.count : from
    }

    /// The page's cards, each a run of row ids in the order shown.
    public static func cards(_ spec: Spec?) -> [[String]] {
        guard let spec, !spec.rows.isEmpty else { return [] }
        if !spec.rows.contains(where: { ownCard.contains($0) }) {
            let from = linksCardFrom(spec)
            var out: [[String]] = []
            if from > 0 { out.append(Array(spec.rows[0..<from])) }
            if from < spec.rows.count { out.append(Array(spec.rows[from...])) }
            return out
        }
        var out: [[String]] = [], run: [String] = []
        for id in spec.rows {
            if ownCard.contains(id) {
                if !run.isEmpty { out.append(run) }
                out.append([id]); run = []
            } else { run.append(id) }
        }
        if !run.isEmpty { out.append(run) }
        return out
    }

    /// The page that shows a row, or nil.
    public static func pageOf(_ id: String) -> String? { specs.first { $0.includes(id) }?.page }

    // MARK: the rows a model offers (MainActivity's rules, from the model's own decisions)

    private static func decision(_ key: String, _ d: DeviceDescriptor?) -> CapabilityResolver.Decision {
        CapabilityResolver.decide(key, d, .empty, nil)
    }
    private static func oemVariant(_ key: String, _ d: DeviceDescriptor?) -> FeatureVariant? {
        let x = decision(key, d)
        guard let v = x.variant, v.decode != .ut5Feature else { return nil }
        return v
    }
    /// MainActivity.offered (see the header for the one difference).
    public static func offered(_ key: String, _ d: DeviceDescriptor?) -> Bool {
        guard let f = ScooterCommands.feature(key) else { return false }
        if f.experimental {
            guard let v = oemVariant(key, d) else { return false }
            return !v.lab && decision(key, d).support == .knownEncoding
        }
        return decision(key, d).support == .knownEncoding
    }
    /// The UT5 MAX top speed card (its fixed choices); another model's maximum speed table is an ordinary row.
    public static func topSpeedCard(_ d: DeviceDescriptor?) -> Bool { offered("maximum_speed", d) && oemVariant("maximum_speed", d) == nil }
    public static func rowOffered(_ key: String, _ d: DeviceDescriptor?) -> Bool {
        key == "maximum_speed" ? offered(key, d) && oemVariant(key, d) != nil : offered(key, d)
    }
    /// The control's "Experimental" entry shows in its row's place (the model's Lab list, and not an ordinary row).
    public static func labOffered(_ key: String, _ d: DeviceDescriptor?, lab: [String]) -> Bool {
        let ordinary = rowOffered(key, d) || key == "maximum_speed" && topSpeedCard(d)
        return labEntryShown(ordinary, lab.contains(key),
                             !ordinary && lab.contains(key) && CapabilityResolver.decideExperimental(key, d, .empty, nil).experimental)
    }
}
