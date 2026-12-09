// Ported from Volt's HubSearch.java: Hub search's pure core (hub layout plan 1.12, PR 12). The entries search can find,
// how a query matches them, the order results show in, and the search page's layout rules. The words come from the
// text catalog (Android's HubText), so this file holds the same keys HubText reads.
//
// An entry matches when the query (normalized as the Scooter tab's search did: lower case, no spaces, underscores or
// hyphens) is in its English words, or, in a language other than English, when the name it shows holds the query
// (SearchFold.matchesShown). Results come in groups (pages, settings, live readings, rides); inside a group, a name that
// starts with the query comes first, then one with a word that does, then the rest, each in the index's order. At most
// HubSearch.max results. Search only ever opens HubPages ids.
//
// Not ported: Android's tabletop-posture rules (tabletopPaneHeight and the rest), for a folding phone's hinge.

import Foundation

public enum HubSearch {
    /// The most results a search shows.
    public static let max = 50

    /// The groups results show in, in this order.
    public enum Kind: Int, CaseIterable, Sendable { case page, setting, reading, ride }

    /// What a result opens, besides its page: nothing more, a ride, a reading, or a control's Lab try.
    public enum Target: Sendable { case page, ride, reading, inspect }

    /// One thing search can find.
    public struct Entry {
        public let kind: Kind
        /// The HubPages id the result opens.
        public let page: String
        /// Normalized English words (normalize).
        public let english: String
        /// The name the result shows, in the current language.
        public let shown: String?
        /// What the page brings on screen (a row id or anchor), a ride id, a reading key or a feature key; may be nil.
        public let anchor: String?
        public let target: Target
        /// The result's value, read when shown (a live reading, a ride's date and distance, "Experimental"); may be nil.
        public let value: (() -> String?)?
        /// More text in the current language the entry is found by (a control's description, a page's row names); ranking
        /// still reads only the shown name.
        public let words: [String?]
        /// Whether the value is live now (a reading: Live Stats mutes a saved one); nil when that does not apply.
        public let live: (() -> Bool)?
        /// A line shown and spoken with the value (a saved reading's age); nil, or a nil or empty line, for none.
        public let note: (() -> String?)?
        /// The control, hand-built row or settings row it stands for (its feature key, row id or tag); nil for a page,
        /// reading or ride. Set even where the anchor isn't (the lock, PIN and proximity unlock, a link row).
        public let key: String?

        public init(kind: Kind, page: String, english: String, shown: String?, words: [String?]? = nil, anchor: String?, target: Target,
                    value: (() -> String?)? = nil, live: (() -> Bool)? = nil, note: (() -> String?)? = nil, key: String? = nil) {
            self.kind = kind; self.page = page; self.english = HubSearch.normalize(english); self.shown = shown
            self.words = words ?? []; self.anchor = anchor; self.target = target; self.value = value; self.live = live; self.note = note
            self.key = key
        }

        /// A stable id: its kind and anchor (or its key, or its page), as Android's view tag "hub-search-" + id. The key
        /// keeps results without an anchor apart (Security's lock, PIN and proximity unlock share one page).
        public var id: String { String(describing: kind) + "-" + (anchor ?? key ?? page) }
    }

    // MARK: Gates

    /// What the pages offer on the connected model (MainActivity's controls rules): search never lists a control, a row or
    /// a page the scooter pages would not show.
    public protocol Gates {
        /// A feature row or a hand-built row (HubSearchTables.rows) shows on its page.
        func row(_ id: String) -> Bool
        /// A control shows only as its "Experimental" entry (the Lab tries it on this model).
        func lab(_ key: String) -> Bool
        /// A sub-page has something to show on this model, as its link on the subject page would. Subjects always show.
        func page(_ page: String) -> Bool
        /// A control's or hand-built row's search words in the current language, besides its name; nil for none.
        func words(_ id: String) -> [String?]?
        /// The name a settings row shows, for a row HubText names none for (screenNamedSettings); nil: not listed.
        func settingTitle(_ tag: String) -> String?
        /// The names a page's rows show that have no search entry of their own (HubText.pageRowTitles and the screens'
        /// own); nil for none.
        func pageRowTitles(_ page: String) -> [String]?
    }

    // MARK: Matching and order

    /// The Scooter tab's search normalization: lower case (root), no spaces, underscores or hyphens.
    public static func normalize(_ text: String?) -> String {
        guard let text else { return "" }
        return String(text.lowercased().unicodeScalars.filter { !javaSpace($0) && $0 != "_" && $0 != "-" }.map(Character.init))
    }

    /// Whether an entry matches the query: its English words, or, in the current language, the name it shows or its other
    /// words. A query of several words that doesn't match whole matches when each of its words does ("max speed").
    public static func matches(_ entry: Entry, _ query: String?) -> Bool {
        if matchesWhole(entry, query) { return true }
        let parts = words(of: query ?? "")
        if parts.count < 2 { return false }
        return parts.allSatisfy { matchesWhole(entry, $0) }
    }

    private static func matchesWhole(_ entry: Entry, _ query: String?) -> Bool {
        let needle = normalize(query)
        if needle.isEmpty { return false }
        // The English words have no accents: a query typed with them ("café") is also tried without.
        if entry.english.contains(needle) || entry.english.contains(unaccented(needle)) { return true }
        // A light page's shared zones words name both families: a query naming only the other family skips them.
        let words: [String?] = entry.kind == .page && sharedPageWords(entry.page) && otherFamilyOnly(entry.page, query) ? [] : entry.words
        return SearchFold.matchesShown(query ?? "", [entry.shown] + words)
    }

    /// Text without its accents ("batería" is "bateria"); nil is "". Android strips every combining mark (\p{M}); here a
    /// mark goes only from a Latin, Greek or Cyrillic letter, as displayFold strips them, so a ride named in Japanese keeps
    /// its dakuten (が is not か) and Devanagari or Thai keep their vowel signs (#769 round 2 F05). The catalog's English
    /// words are Latin, so they match as Android's do.
    public static func unaccented(_ text: String?) -> String {
        guard let text else { return "" }
        var out = String.UnicodeScalarView()
        var accented = false
        for s in text.decomposedStringWithCanonicalMapping.unicodeScalars {
            if s.properties.generalCategory == .nonspacingMark {
                if accented { continue }
            } else {
                accented = SearchFold.accentedScript(s)
            }
            out.append(s)
        }
        return String(out).precomposedStringWithCanonicalMapping
    }

    /// Where a matching entry ranks inside its group: 0 when its shown name starts with the query, 1 when a word of it
    /// does, 2 when the name holds it elsewhere, 3 when only the English words match.
    public static func rank(_ entry: Entry, _ query: String?) -> Int {
        let needle = SearchFold.displayFold((query ?? "").trimmingCharacters(in: SearchFold.javaTrim))
        let shown = entry.shown ?? ""
        let name = SearchFold.displayFold(shown)
        if needle.isEmpty { return 3 }
        if name.hasPrefix(needle) { return 0 }
        // Java's split("[^\\p{L}\\p{N}]+"): a leading separator leaves an empty first word, which the loop skips.
        let parts = splitWords(shown)
        if parts.count > 1 {
            for i in 1..<parts.count where SearchFold.displayFold(parts[i...].joined(separator: " ") + " ").hasPrefix(needle) { return 1 }
        }
        return name.contains(needle) ? 2 : 3
    }

    /// The matching entries, grouped by kind, ranked inside each group, in the index's order otherwise; at most max. One
    /// thing is listed once: an entry that would show as an earlier one does (same group, page, row and name) is left out,
    /// and a setting named as a page that is also found is left out for that page.
    public static func search(_ index: [Entry]?, _ query: String?) -> [Entry] {
        guard let index, !normalize(query).isEmpty else { return [] }
        var seen = Set<String>(), pageNames = Set<String>()
        for entry in index where entry.kind == .page && matches(entry, query) { pageNames.insert(sameName(entry)) }
        var keys: [(Int, Int, Int)] = []
        for (i, entry) in index.enumerated() {
            guard matches(entry, query) else { continue }
            guard seen.insert(entry.id + "\n" + entry.page + "\n" + sameName(entry)).inserted else { continue }
            if entry.kind == .setting && entry.target == .page && pageNames.contains(sameName(entry)) { continue }
            keys.append((entry.kind.rawValue, rank(entry, query), i))
        }
        keys.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 != $1.1 ? $0.1 < $1.1 : $0.2 < $1.2 }
        return keys.prefix(max).map { index[$0.2] }
    }

    private static func sameName(_ entry: Entry) -> String { entry.shown.map { SearchFold.displayFold($0) } ?? "" }

    // MARK: The index's sources (each read when a search runs)

    /// Every page under Home, by its title and words; a sub-page only while the model has something on it.
    public static func pages(_ gates: Gates) -> [Entry] {
        var entries: [Entry] = []
        for page in HubPages.all where page != HubPages.home && page != HubPages.search {
            if page != HubPages.subjectOf(page) && !gates.page(page) { continue }
            guard let key = HubPages.titleKey(page) else { continue }
            let title = TextCatalog.string(key)
            let more = pageSearchWordsKey(page)
            // Words shared by both light families match only as a translation: in English each family keeps its own.
            let shared = more != nil && sharedPageWords(page)
            let englishWords = english(key) + " " + HubSearchTables.pageWords(page) + (more == nil || shared ? "" : " " + english(more!))
            var words: [String?]? = nil
            if let m = more, !(shared && TextCatalog.string(m) == english(m)) { words = [TextCatalog.string(m)] }
            if let rows = gates.pageRowTitles(page), !rows.isEmpty { words = (words ?? []) + rows.map { Optional($0) } }
            entries.append(Entry(kind: .page, page: page, english: englishWords, shown: title, words: words, anchor: nil, target: .page))
        }
        return entries
    }

    /// The catalog key of words in every shipped language for a page whose rows have no entries of their own: Charge
    /// history & recordings (hub_search_battery_history); Line lights and Star lights (main_search_zones). Nil otherwise.
    public static func pageSearchWordsKey(_ page: String) -> String? {
        if page == HubPages.batteryHistory { return "hub_search_battery_history" }
        if sharedPageWords(page) { return "main_search_zones" }
        return nil
    }

    /// The light families' pages, whose shared words name both families (matched only in a translation).
    public static func sharedPageWords(_ page: String) -> Bool { page == HubPages.lightsLine || page == HubPages.lightsStar }

    /// Whether the query names the other light family but not this page's own: then this page's shared zones words don't
    /// match it. False for any other page.
    public static func otherFamilyOnly(_ page: String, _ query: String?) -> Bool {
        guard sharedPageWords(page), let query else { return false }
        let other = page == HubPages.lightsLine ? HubPages.lightsStar : HubPages.lightsLine
        return SearchFold.matchesShown(query, lightFamilyNames(other)) && !SearchFold.matchesShown(query, lightFamilyNames(page))
    }

    /// HubText.lightFamilyNames: a light family's page title and its on/off control's name; empty for any other page.
    public static func lightFamilyNames(_ page: String) -> [String?] {
        // The on/off control (line_light, star_light) is named by controls_feature_line_lights / _star_lights, read here in
        // the language shown now (the catalogue's labels are read once).
        let family = page == HubPages.lightsLine ? "controls_feature_line_lights" : page == HubPages.lightsStar ? "controls_feature_star_lights" : nil
        guard let family else { return [] }
        return [HubPages.title(page), TextCatalog.string(family)]
    }

    /// The scooter's controls (the catalog, then other models' controls), each on the page that shows its row. A control
    /// the Lab tries on this model shows as Experimental, on its page, or its try in Service › Experimental controls where
    /// no page lists it. The lock, PIN and proximity unlock open Security.
    public static func controls(_ gates: Gates, experimental: @escaping () -> String?) -> [Entry] {
        var entries: [Entry] = []
        for feature in ScooterCommands.catalog() + ScooterCommands.oemOnly() {
            let key = feature.key
            let englishWords = feature.searchText + " " + key
            let words: [String?] = [feature.description] + (gates.words(key) ?? [])
            if ControlsPages.never.contains(key) {
                if key != "lock" && !gates.row(key) { continue }
                entries.append(Entry(kind: .setting, page: HubPages.security, english: englishWords, shown: feature.label, words: words,
                                     anchor: nil, target: .page, key: key))
                continue
            }
            let page = ControlsPages.pageOf(key)
            if gates.row(key) {
                entries.append(Entry(kind: .setting, page: page ?? subjectOf(feature), english: englishWords, shown: feature.label, words: words,
                                     anchor: key, target: .page, key: key))
            } else if gates.lab(key) {
                entries.append(Entry(kind: .setting, page: page ?? HubPages.serviceExperimental, english: englishWords, shown: feature.label,
                                     words: words, anchor: key, target: page != nil ? .page : .inspect, value: experimental, key: key))
            }
        }
        return entries
    }

    /// The page a control with no row of its own on a page belongs to, by its group.
    public static func subjectOf(_ feature: ScooterCommands.Feature) -> String {
        if HubRoutes.securityControl(feature) { return HubPages.security }
        if feature.key.hasPrefix("line_") { return HubPages.lightsLine }
        if feature.key.hasPrefix("star_") { return HubPages.lightsStar }
        if feature.key == "headlight" || feature.key == "auto_sensor" || ScooterCommands.oemOnly(feature.key) { return HubPages.lights }
        switch feature.group {
        case ScooterCommands.groupRide: return HubPages.controls
        case ScooterCommands.groupBattery: return HubPages.battery
        case ScooterCommands.groupSecurity: return HubPages.security
        default: return HubPages.lights
        }
    }

    /// The hand-built rows (HubSearchTables.rows) the model offers, by their shown names and English words.
    public static func rows(_ gates: Gates) -> [Entry] {
        var entries: [Entry] = []
        for row in HubSearchTables.rows {
            guard let page = HubSearchTables.rowPage(row), let key = controlRowTitleKey(row), gates.row(row) else { continue }
            // Usable ride energy is an Experimental row: its result carries the badge as its value, shown and spoken, as an
            // Experimental control's does (#828 r1).
            let badge: (() -> String?)? = row == HubSearchTables.rowUsableEnergy ? { experimentalBadge } : nil
            entries.append(Entry(kind: .setting, page: page, english: english(key) + " " + (HubSearchTables.rowWords(row) ?? ""),
                                 shown: TextCatalog.string(key), words: gates.words(row), anchor: HubSearchTables.rowAnchor(row), target: .page,
                                 value: badge, key: row))
        }
        return entries
    }

    /// The settings rows (HubSearchTables.settings, then screenNamedSettings), by their shown names and English words.
    public static func settings(_ gates: Gates?) -> [Entry] {
        var entries: [Entry] = []
        for tag in HubSearchTables.settings + HubSearchTables.screenNamedSettings {
            let key = settingTitleKey(tag)
            guard let shown = key.map({ TextCatalog.string($0) }) ?? gates?.settingTitle(tag), let page = HubSearchTables.settingPage(tag) else { continue }
            let englishWords = (key.map { english($0) + " " } ?? "") + (HubSearchTables.settingWords(tag) ?? "")
            entries.append(Entry(kind: .setting, page: page, english: englishWords, shown: shown, anchor: HubSearchTables.settingAnchor(tag), target: .page,
                                 key: tag))
        }
        return entries
    }

    /// A live reading: its key, the name and words Live Stats shows, its value as Live Stats writes it, whether that value
    /// is live now, and a saved value's age line.
    public static func reading(_ key: String, english: String, shown: String?, words: [String?]? = nil, value: @escaping () -> String?,
                               live: (() -> Bool)?, note: (() -> String?)? = nil) -> Entry {
        Entry(kind: .reading, page: HubPages.data, english: english + " " + key, shown: shown, words: words, anchor: key, target: .reading,
              value: value, live: live, note: note)
    }

    /// A ride: its id, its name and when it was ridden, and its date and distance as its value. Its words are also kept
    /// without accents, as the catalog's English words are, so "cafe" finds a ride named Café in English too.
    public static func ride(_ id: String, english: String, shown: String?, value: @escaping () -> String?) -> Entry {
        let bare = unaccented(english)
        return Entry(kind: .ride, page: HubPages.rideRides, english: bare == english ? english : english + " " + bare, shown: shown,
                     anchor: id, target: .ride, value: value)
    }

    // MARK: Text (HubText's search keys)

    /// HubText.controlRowTitle's key: the name a hand-built row shows; nil for any other id.
    public static func controlRowTitleKey(_ row: String) -> String? {
        switch row {
        case HubSearchTables.rowHeadlightInfo: return "main_row_headlight"
        case HubSearchTables.rowClockSync: return "main_row_clock"
        case HubSearchTables.rowScheduleTest: return "main_schedule_test_row"
        case HubSearchTables.rowChargeDoneBy: return "main_schedule_done_by"
        case HubSearchTables.rowCharger: return "main_row_charger"
        case HubSearchTables.rowChargeAlert: return "main_alert_charge"
        case HubSearchTables.rowLowAlert: return "main_alert_low"
        case HubSearchTables.rowChargeLive: return "charge_live_row"
        case HubSearchTables.rowKeepOn: return "charging_keep_on_row"
        case HubSearchTables.rowUsableEnergy: return "dashboard_usable_energy"
        case HubSearchTables.rowSecurityLink: return "main_row_security"
        case HubSearchTables.rowScooterName: return "main_rename_title"
        case HubSearchTables.rowMaintenance: return "maintenance_row"
        case HubSearchTables.rowTopSpeed: return "main_speed_title"
        default: return nil
        }
    }

    /// HubText.settingTitle's key: the name a settings row shows; nil for any other tag (screenNamedSettings among them).
    public static func settingTitleKey(_ tag: String) -> String? {
        switch tag {
        case HubSearchTables.settingHomeStyle: return "home_style_title"
        case HubSearchTables.settingUnits: return "more_prefs_units"
        case HubSearchTables.settingDisplay: return "more_prefs_text_size"
        case HubSearchTables.settingHaptics: return "more_prefs_haptics"
        case HubSearchTables.settingLanguage: return "more_language_title"
        case HubSearchTables.settingRidingAutoOpen: return "riding_display_auto_open"
        case HubSearchTables.settingRidingAutoRecord: return "more_prefs_auto_record"
        case HubSearchTables.settingRidingHideStatusBar: return "riding_display_hide_status_bar"
        case HubSearchTables.settingRidingClockSeconds: return "riding_display_clock_seconds"
        case HubSearchTables.settingRidingBrightness: return "riding_display_brightness"
        case HubSearchTables.settingRidingNight: return "riding_night_vision"
        case HubSearchTables.settingUpdateAuto: return "more_updates_auto"
        case HubSearchTables.settingCheckUpdates: return "more_about_check_updates"
        case HubSearchTables.settingBackup: return "more_backup_restore"
        case HubSearchTables.settingReportIssue: return "more_report_issue"
        case HubSearchTables.settingDeveloper: return "more_section_developer"
        case HubSearchTables.settingRideBackups: return "rides_backups"
        case HubSearchTables.settingRecordBackground: return "hub_recording_auto_background"
        default: return nil
        }
    }

    /// The names the screens give the screen-named settings rows (MoreScreen.searchTitle and the map dialog's files).
    public static func screenSettingTitleKey(_ tag: String) -> String? {
        switch tag {
        case HubSearchTables.settingRideAutoStop: return "more_prefs_auto_stop"
        case HubSearchTables.settingAutoSave: return "more_auto_save_json"
        case HubSearchTables.settingAutoSaveFolder: return "more_auto_save_folder"
        case HubSearchTables.settingMapStyle: return "maps_dark_map"
        case HubSearchTables.settingJustBackMap: return "maps_just_back_switch"
        case HubSearchTables.settingMapStorage: return "maps_storage_limit"
        default: return nil
        }
    }

    /// HubText.pageRowTitles' keys, then (Recording settings) MoreScreen's and RidesScreen's searchRowTitles: the names a
    /// page's rows show, one for one with HubSearchTables.pageRows, then rows shown only in some states.
    public static func pageRowTitleKeys(_ page: String) -> [String] {
        switch page {
        case HubPages.rideRides: return ["rides_compare_two"]
        case HubPages.rideRecording: return ["more_prefs_awake", "more_prefs_battery", "more_prefs_map", "rides_gps_route", "rides_barometer",
                                             "rides_motion_sensors"]
        case HubPages.rideRiding: return ["riding_display_rotation", "riding_display_reset", "riding_night_from", "riding_night_starts",
                                          "riding_night_ends"]
        case HubPages.batteryHistory: return ["more_charge_auto_record", "more_dev_export", "more_dev_record", "more_dev_stop_record",
                                              "more_dev_recordings", "more_dev_clear_charges", "charge_live_update_row"]
        case HubPages.security: return ["more_pin_fallback", "more_pin_set_row", "more_proximity_pair", "more_pin_guide_row"]
        case HubPages.service: return ["hub_page_service_diagnostics"]
        case HubPages.serviceExperimental: return ["more_lab_untested", "more_lab_evidence", "more_lab_clear_tries", "more_lab_faster_readings"]
        case HubPages.data: return ["stats_favourites_title"]
        case HubPages.dataStorage: return ["more_history_save", "more_history_clear_scooter", "more_history_clear_all"]
        case HubPages.settings: return ["more_prefs_appearance"]
        case HubPages.settingsHome: return ["home_moment_charging", "home_moment_ride", "hub_moment_recording"]
        case HubPages.settingsScooters: return ["more_prefs_auto_connect", "more_prefs_background", "more_prefs_refresh"]
        case HubPages.settingsAbout: return ["more_about_nearby", "more_about_location", "more_about_notifications", "more_about_online_map",
                                             "ios_about_privacy_policy", "more_about_activity", "more_about_licenses", "more_about_connect", "more_notices_view"]
        case HubPages.settingsDeveloper: return ["more_dev_compat", "more_dev_simulate", "more_dev_simulated_model", "more_dev_simulation_scene",
                                                 "more_dev_simulation_drive_mode", "more_dev_slot3"]
        default: return []
        }
    }

    /// The search page's words (HubText): the field's long hint and its description, "No matches", the spoken count, the
    /// groups' headings and a Lab try's badge.
    public static var hint: String { TextCatalog.string("hub_search_hint") }
    public static var fieldDescription: String { TextCatalog.string("home_search_description") }
    public static var none: String { TextCatalog.string("hub_search_none") }
    public static func count(_ n: Int) -> String { TextCatalog.plural("hub_search_count", n, n) }
    public static var experimentalBadge: String { TextCatalog.string("hub_experimental_badge") }
    public static func groupTitle(_ kind: Kind) -> String {
        switch kind {
        case .page: return TextCatalog.string("hub_search_group_pages")
        case .setting: return TextCatalog.string("hub_search_group_settings")
        case .reading: return TextCatalog.string("hub_search_group_readings")
        case .ride: return TextCatalog.string("hub_search_group_rides")
        }
    }

    /// A key's English (Msg.english()).
    static func english(_ key: String) -> String { TextCatalog.render(key, language: AppLanguages.english) }

    // MARK: The search page's layout rules (HubSearchScreen)

    /// The most of a result row's content width its value may take beside the name; a wider value goes under it.
    public static let valueShare: Float = 0.4

    /// Whether a result's value goes under its name: its one-line width is more than valueShare of the row's content
    /// width. A row not measured yet keeps it beside.
    public static func valueBelow(_ valueWidth: Float, _ contentWidth: Float) -> Bool { contentWidth > 0 && valueWidth > contentWidth * valueShare }

    /// Whether the page header steps aside: always with Cancel beside the field; without, while the field has the cursor
    /// or holds a query.
    public static func headerHidden(hasCancel: Bool, fieldFocused: Bool, query: String?) -> Bool {
        hasCancel || fieldFocused || !normalize(query).isEmpty
    }

    /// Whether the field shows its long placeholder: only when it fits whole (a field not measured yet keeps it).
    public static func longHintFits(_ longHintWidth: Float, _ textRoom: Float) -> Bool { textRoom <= 0 || longHintWidth <= textRoom }

    /// A result's caption from its page titles, joined with " › ". With two or more titles, a title that fits on one line
    /// with its " ›" has its spaces made no-break, and so has the space before "›", so a long caption wraps after a "›".
    /// A single title wraps as usual. Nil for no titles.
    public static func captionText(_ titles: [String?], fitsOneLine: (String) -> Bool) -> String? {
        var text = ""
        let path = titles.count > 1
        for case let title? in titles where !title.isEmpty {
            if !text.isEmpty { text += "\u{a0}\u{203a} " }
            text += path && fitsOneLine(title + " \u{203a}") ? title.replacingOccurrences(of: " ", with: "\u{a0}") : title
        }
        return text.isEmpty ? nil : text
    }

    /// Whether a result's value is drawn as a reading's (bold, in the text colour) or as quiet detail (a ride's date).
    public static func valueStrong(_ kind: Kind) -> Bool { kind == .reading }

    /// Whether every reading among the results shows a saved value (none live), so their heading isn't "Live readings".
    /// False with no reading.
    public static func readingsAllSaved(_ results: [Entry]) -> Bool {
        var any = false
        for entry in results where entry.kind == .reading {
            guard let live = entry.live, !live() else { return false }
            any = true
        }
        return any
    }

    /// Whether the result count shows as a line under the field: only "No matches" (the count is still spoken).
    public static func countShown(_ found: Int) -> Bool { found == 0 }

    /// The pages a result's caption names, from its subject down: the page that holds it and those above it under Home;
    /// for a page result, the pages above it only.
    public static func captionPages(_ entry: Entry) -> [String] {
        var path = Array(HubPages.path(entry.page).dropFirst())
        if entry.kind == .page && !path.isEmpty { path.removeLast() }
        return path
    }

    // MARK: Java's string rules

    /// Java's \s: [ \t\n\x0B\f\r].
    static func javaSpace(_ s: Unicode.Scalar) -> Bool { s == " " || s == "\t" || s == "\n" || s == "\u{0B}" || s == "\u{0C}" || s == "\r" }

    /// Java's query.trim().split("\\s+").
    static func words(of query: String) -> [String] {
        let trimmed = query.trimmingCharacters(in: SearchFold.javaTrim)
        if trimmed.isEmpty { return [""] }
        return trimmed.unicodeScalars.split(whereSeparator: javaSpace).map { String(String.UnicodeScalarView($0)) }
    }

    /// Java's text.split("[^\\p{L}\\p{N}]+"): a leading separator gives an empty first part; trailing empties go.
    static func splitWords(_ text: String) -> [String] {
        var parts: [String] = [], current = String.UnicodeScalarView(), inSeparator = false, split = false
        for s in text.unicodeScalars {
            if letterOrNumber(s) {
                current.append(s); inSeparator = false
            } else if !inSeparator {
                // A run of separators ends the part before it (an empty one at the very start).
                parts.append(String(current)); current = String.UnicodeScalarView(); inSeparator = true; split = true
            }
        }
        if !split { return [text] }
        parts.append(String(current))
        while parts.last?.isEmpty == true { parts.removeLast() }
        return parts
    }

    private static func letterOrNumber(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber: return true
        default: return false
        }
    }
}
