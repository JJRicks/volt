// Ported from Volt's src/com/jjricks/volt/QuickAccessActions.java (the Quick access catalogue: ids, names, icons,
// groups), HomeQuickActions.java (Clean Home's four: ids, defaults, the saved form home_quick_v1_<profile id>) and
// HomeQuickDefaults.quickControl (which control may be a default). Parity: ios/Parity/home-v1.json ("quick").

import Foundation

public enum QuickAccessActions {
    public static let minItems = 2, maxItems = 8
    public static let featurePrefix = "feature:"
    public static let chargeAlertsId = "charge_alerts"

    /// One entry: its id, its names (full and short rung), icon, group and the control it changes, if any.
    public struct Entry: Equatable, Sendable {
        public let id: String
        public let label: String
        public let shortLabel: String
        public let icon: String
        public let group: String
        public let featureKey: String?

        public var feature: ScooterCommands.Feature? { featureKey.flatMap { ScooterCommands.feature($0) } }

        /// Sensitive and experimental controls retain their explained, guarded panels.
        public var directToggle: Bool {
            if id == "charge_done_by" { return true }
            guard let f = feature else { return false }
            return f.type == .toggle && !f.experimental && !f.sensitive && f.key != "proximity_key"
        }
    }

    private static func t(_ key: String) -> String { TextCatalog.string(key) }

    private static func menu(_ id: String, _ name: String, _ icon: String, group: String = "dashboard_model_qa_group_menus") -> Entry {
        Entry(id: id, label: t("dashboard_model_qa_" + name), shortLabel: t("dashboard_model_qa_" + name + "_short"), icon: icon,
              group: t(group), featureKey: nil)
    }

    /// The catalogue, in Android's order (built now, so it follows the app's language).
    public static func catalog() -> [Entry] {
        var entries: [Entry] = [
            menu("lights", "lights", "lights"),
            Entry(id: "controls", label: t("hub_qa_search_settings"), shortLabel: t("hub_qa_search_settings_short"), icon: "search",
                  group: t("dashboard_model_qa_group_menus"), featureKey: nil),
            menu("stats", "live_stats", "stats", group: "dashboard_model_qa_group_pages"),
            menu("rides", "rides", "rides", group: "dashboard_model_qa_group_pages"),
            menu("section:Ride", "ride_settings", "scooter"),
            menu("section:Battery", "battery_settings", "battery"),
            menu("section:Line lights", "line_lights", "lights"),
            menu("section:Star lights", "star_lights", "star"),
            menu("section:Dashboard & sound", "dashboard_sound", "sound"),
            menu("section:Security", "pin_proximity", "shield"),
            menu("section:Profile", "scooter_name", "pencil"),
            menu("more:App", "app_preferences", "settings"),
            menu("more:Scooters", "my_scooters", "scooter"),
            menu("more:Lab", "experimental", "lab"),
            menu("more:Data", "data_history", "history"),
            menu("more:About", "about_permissions", "info"),
            menu("charge_done_by", "charge_done_by", "clock", group: "controls_group_battery"),
            menu("charge_done_time", "charge_done_time", "clock", group: "controls_group_battery"),
            menu(chargeAlertsId, "charge_alerts", "bolt", group: "controls_group_battery"),
        ]
        for f in ScooterCommands.catalog() {
            let group: String = f.experimental ? t("dashboard_model_qa_group_experimental") : ScooterCommands.groupLabel(f.group)
            entries.append(Entry(id: featurePrefix + f.key, label: f.label, shortLabel: f.label, icon: icon(f.key), group: group, featureKey: f.key))
        }
        return entries
    }

    public static func find(_ id: String?) -> Entry? {
        guard has(id) else { return nil }
        return catalog().first { $0.id == id }
    }

    /// Whether an id is in the catalogue, without building its names.
    public static func has(_ id: String?) -> Bool {
        guard let id else { return false }
        if id.hasPrefix(featurePrefix) { return catalogFeatures.contains(String(id.dropFirst(featurePrefix.count))) }
        return catalogIds.contains(id)
    }

    private static let catalogIds: Set<String> = ["lights", "controls", "stats", "rides", "section:Ride", "section:Battery", "section:Line lights",
                                                  "section:Star lights", "section:Dashboard & sound", "section:Security", "section:Profile",
                                                  "more:App", "more:Scooters", "more:Lab", "more:Data", "more:About", "charge_done_by",
                                                  "charge_done_time", chargeAlertsId]

    private static let catalogFeatures: Set<String> = Set(ScooterCommands.catalog().map { $0.key })

    public static let defaultIds = ["lights", "controls", "stats", "rides"]

    /// Java's labelledSentinel: the variant's out-of-domain readback with a label of its own (the charge limit's unset 0,
    /// "Default (80%)").
    public static func labelledSentinel(_ v: FeatureVariant?, _ value: Int) -> Bool {
        guard let v else { return false }
        return v.sentinel >= 0 && value == v.sentinel && !v.sentinelLabel.isEmpty
    }

    /// Java's sentinelShort (#979 F05): a labelled sentinel's short form for a narrow Setting tile ("80%" for the charge
    /// limit's "Default (80%)"), the rung after the full label (QuickAccessGrid.measureTile: full, then short, never cut),
    /// in the shown language (ScooterCommands.shown); nil for any other value or a sentinel with no short form. Java takes
    /// the decision; its variant is all it reads, and the tiles have the variant offline too.
    public static func sentinelShort(_ variant: FeatureVariant?, _ value: Int) -> String? {
        guard let variant, labelledSentinel(variant, value), !variant.sentinelShort.isEmpty else { return nil }
        return OptionText.shown(variant.sentinelShort)
    }

    /// Java's sentinelRefused (#979 F06): a tile showing a labelled sentinel that the resolver refuses to change from
    /// (VALUE_UNKNOWN, as the Controls row says: "Unknown value · can't change safely"). The tile is muted and says so, and
    /// its tap says so instead of opening choices the resolver would refuse. Not connected or a stale status is never it.
    public static func sentinelRefused(_ decision: CapabilityResolver.Decision?, _ value: Int) -> Bool {
        guard let decision else { return false }
        return labelledSentinel(decision.variant, value) && decision.reason == .valueUnknown
    }

    /// QuickAccessGrid's refusedNote: what a refused tile or circle says after its value, the Controls row's words
    /// (MainActivity.controlNote, rowStateNote), lower-cased in English as there ("unknown value · can't change safely").
    public static func refusedNote(_ decision: CapabilityResolver.Decision) -> String {
        SearchFold.legacy ? decision.reasonText.lowercased(with: SearchFold.root) : decision.reasonText
    }

    /// Mirrors the named UI icon family.
    static func icon(_ key: String) -> String {
        if key == "hill_start_assist" { return "walk" }
        if key == "charge_start" || key == "timed_charging" { return "clock" }
        if key.contains("speed") || key == "cruise_control" { return "speed" }
        if key.contains("charge") || key == "low_power" || key == "long_range_mode" { return "battery" }
        if key == "energy_recovery" { return "recovery" }
        if key == "headlight" || key == "auto_sensor" || key.hasPrefix("line_") { return "lights" }
        if key.hasPrefix("star_") { return "star" }
        if key.contains("lock") || key == "pin" || key == "proximity_key" { return "lock" }
        if key.contains("sound") || key == "prompt_tone" { return "sound" }
        if key == "traction_control" { return "shield" }
        if key.contains("assist") || key.contains("hill") { return "hill" }
        if key.contains("unit") { return "ruler" }
        if key.contains("range") { return "route" }
        return "tune"
    }
}

public enum HomeQuickActions {
    public static let riding = "riding", record = "record", chargeAlerts = QuickAccessActions.chargeAlertsId
    public static let iconRiding = "speed", iconRecord = "record", iconChargeAlerts = "bolt"
    public static let keyPrefix = "home_quick_v1_"
    public static let count = 4
    /// The controls the fourth default is picked from, in this order.
    public static let controlOrder = ["cruise_control", "hill_start_assist", "traction_control", "parking_assist",
                                      "energy_recovery", "hill_descent_control", "overspeed_control"]

    public static func key(_ profileId: String) -> String { keyPrefix + profileId }

    /// The entry Clean shows for an id: Clean's own first, else the catalogue's; nil for an id Clean can't show.
    public static func entry(_ id: String?) -> QuickAccessActions.Entry? {
        guard let id else { return nil }
        if !cleanOnly(id) { return QuickAccessActions.find(id) }
        if id == chargeAlerts {
            return QuickAccessActions.Entry(id: id, label: TextCatalog.string("home_qa_charge_alerts"), shortLabel: TextCatalog.string("home_qa_charge_alerts_short"),
                                            icon: iconChargeAlerts, group: TextCatalog.string("hub_subject_battery"), featureKey: nil)
        }
        let label: String = id == riding ? TextCatalog.string("riding_ride_button") : TextCatalog.string("home_qa_record")
        let short: String = id == riding ? TextCatalog.string("riding_ride_button") : TextCatalog.string("home_qa_record_short")
        return QuickAccessActions.Entry(id: id, label: label, shortLabel: short, icon: id == riding ? iconRiding : iconRecord,
                                        group: TextCatalog.string("hub_subject_ride"), featureKey: nil)
    }

    /// Clean's own, for the picker (before the catalogue); Charge alerts only where offered.
    public static func ownEntries(chargeAlertsOffered: Bool) -> [QuickAccessActions.Entry] {
        var ids = [riding, record]
        if chargeAlertsOffered { ids.append(chargeAlerts) }
        return ids.compactMap { entry($0) }
    }

    public static func known(_ id: String?) -> Bool {
        guard let id else { return false }
        return cleanOnly(id) || QuickAccessActions.has(id)
    }

    public static func endsRide(_ id: String, recording: Bool) -> Bool { recording && id == record }
    public static func startsRide(_ id: String, recording: Bool) -> Bool { !recording && id == record }
    public static func cleanOnly(_ id: String) -> Bool { id == riding || id == record || id == chargeAlerts }

    /// Clean's default four for the connected scooter (owner's answer 11).
    public static func defaults(chargeDoneOffered: Bool, chargeAlertsOffered: Bool, controlOffered: ((String) -> Bool)?) -> [String] {
        var ids: [String] = [riding, record]
        if chargeDoneOffered { ids.append("charge_done_by") } else if chargeAlertsOffered { ids.append(chargeAlerts) }
        if let controlOffered {
            for key in controlOrder {
                if ids.count >= count { break }
                let id: String = QuickAccessActions.featurePrefix + key
                if known(id) && !ids.contains(id) && controlOffered(key) { ids.append(id) }
            }
        }
        for id in ["rides", "controls"] where ids.count < count && !ids.contains(id) { ids.append(id) }
        return ids
    }

    /// Exactly four distinct ids Clean can show: the stored ones in order, topped up from the defaults, then Quick access's.
    public static func normalize(_ ids: [String]?, _ defaults: [String]?) -> [String] {
        var result: [String] = []
        for id in ids ?? [] {
            if result.count >= count { break }
            if known(id) && !result.contains(id) { result.append(id) }
        }
        if let defaults { fill(&result, defaults) }
        fill(&result, QuickAccessActions.defaultIds)
        return result
    }

    /// The stored value as ids, or nil when nothing (or only blanks) is stored.
    public static func parse(_ stored: String?) -> [String]? {
        guard let stored, !JavaText.trim(stored).isEmpty else { return nil }
        let ids: [String] = stored.split(separator: ",", omittingEmptySubsequences: false).map { JavaText.trim(String($0)) }.filter { !$0.isEmpty }
        return ids.isEmpty ? nil : ids
    }

    /// The value to store for an owner's four (ids never hold a comma).
    public static func encode(_ ids: [String]) -> String {
        ids.filter { !$0.isEmpty && !$0.contains(",") }.joined(separator: ",")
    }

    public static func load(_ stored: String?, _ defaults: [String]?) -> [String] { normalize(parse(stored), defaults) }

    private static func fill(_ result: inout [String], _ from: [String]) {
        for id in from {
            if result.count >= count { return }
            if known(id) && !result.contains(id) { result.append(id) }
        }
    }

    /// HomeQuickDefaults.forScooter for a scooter described by d (nil: the UT5 MAX catalogue's, with no scooter).
    public static func defaults(for d: DeviceDescriptor?) -> [String] {
        guard let d else {
            return defaults(chargeDoneOffered: true, chargeAlertsOffered: false) { quickControl(nil, $0) }
        }
        let doneBy: Bool = controlOffered(d, "timed_charging") && controlOffered(d, "charge_start")
        let alerts: Bool = ChargeAlertPolicy.offered(d)
        return defaults(chargeDoneOffered: doneBy, chargeAlertsOffered: alerts) { quickControl(d, $0) }
    }

    /// MainActivity.offered for a shortcut's control: the range estimate is Volt's own source choice, so it is always
    /// offered; every other control as BleController.controlOffered (#750 r1 F09).
    public static func offered(_ d: DeviceDescriptor, _ key: String) -> Bool {
        key == "range_algorithm" || controlOffered(d, key)
    }

    /// BleController.controlOffered: a known encoding, or catalogue rows while the profile has no identity evidence.
    public static func controlOffered(_ d: DeviceDescriptor, _ key: String) -> Bool {
        let decision = CapabilityResolver.decide(key, d, nil, nil)
        if decision.support == .knownEncoding { return true }
        return !d.simulated && d.pidSource == .none && !ScooterCommands.oemOnly(key)
    }

    /// HomeQuickDefaults.quickControl: an ordinary row the scooter offers, never a Lab mapping, never a sensitive control.
    public static func quickControl(_ d: DeviceDescriptor?, _ key: String) -> Bool {
        guard let feature = ScooterCommands.feature(key), !feature.sensitive else { return false }
        guard let d else { return !feature.experimental }
        if !controlOffered(d, key) { return false }
        let decision = CapabilityResolver.decide(key, d, nil, nil)
        if let variant = decision.variant, variant.lab { return false }
        if !feature.experimental { return true }
        guard let variant = decision.variant else { return false }
        return variant.decode != .ut5Feature && decision.support == .knownEncoding
    }
}

/// The names a round quick action tries, in order (QuickAccessGrid.roundNames): part 10's short name ("Charge by",
/// "Cruise"), Clean's own name (Ride as riding, Record, Alerts) or the control's tile name, its short rung, then the
/// catalogue's short name. QuickActionLayout.names picks one size for the row. Live Stats' row names are not on the
/// iPhone yet: the tile names stand in their place (their English is the same for the three controls Android uses them for).
public enum HomeRoundNames {
    public static func shortName(_ id: String) -> String? {
        let key: String?
        switch id {
        case "feature:cruise_control": key = "hub_qa_cruise_round"
        case "feature:traction_control": key = "hub_qa_traction_round"
        case "feature:energy_recovery": key = "hub_qa_recovery_round"
        case "feature:overspeed_control": key = "hub_qa_overspeed_round"
        case "feature:hill_descent_control": key = "hub_qa_descent_round"
        case HomeQuickActions.record: key = "hub_qa_record_round"
        case HomeQuickActions.chargeAlerts: key = "hub_qa_alerts_round"
        case "charge_done_by": key = "hub_qa_charge_done_by_round"
        default: key = nil
        }
        return key.map { TextCatalog.string($0) }
    }

    /// The control's tile rung (TileShortLabels.forFeature: controls_feature_<key>_short), where the catalogue has one.
    public static func rung(_ featureKey: String?) -> String? {
        guard let featureKey else { return nil }
        let key = "controls_feature_" + featureKey + "_short"
        return TextCatalog.has(key) ? TextCatalog.string(key) : nil
    }

    public static func ladder(_ entry: QuickAccessActions.Entry) -> [String?] {
        let own: String?
        switch entry.id {
        case HomeQuickActions.riding: own = ScooterCommands.groupLabel(ScooterCommands.groupRide)
        case HomeQuickActions.record, HomeQuickActions.chargeAlerts: own = entry.shortLabel
        default: own = nil
        }
        let rung: String? = own == nil ? rung(entry.featureKey) : nil
        let first: String = own ?? rung ?? entry.shortLabel
        var names: [String?] = [first, rung, own == nil ? entry.shortLabel : nil]
        if let short = shortName(entry.id) { names.insert(short, at: 0) }
        return names
    }
}
