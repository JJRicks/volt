// Ported from Volt's src/com/jjricks/volt/DashboardConfig.java (with DefaultDashboard, AllWidgetsDashboard,
// DashboardExampleIds and ModelTiles): Widgets Home's per-scooter widgets, their compact and expanded layouts at each
// column count, the column choice and the three saved slots, stored under Android's keys (app_settings
// dashboard_v1_<profile>, dashboard_columns, dashboard_slot_v1_<profile>_<0..2>, dashboard_empty_example_v1_<profile>)
// in Android's exact text (AndroidJSON), so a restored Android backup's layouts open unchanged and a backup made here
// opens on Android. Widget ids and a slot's time come from injected sources (random and the clock in the app).
// Parity: ios/Parity/dashboard-v1.json ("types", "modelTiles", "configs", "slotNames").
// Layout files (exportLayouts / inspectLayouts / transferValues / importLayouts) are in DashboardLayoutTransfer.swift.
// Not here yet: the save dialog's slotNameToSave.

import Foundation

/// Android's SharedPreferences values for the dashboard keys.
public enum DashboardPref: Equatable, Sendable {
    case string(String), int(Int32), bool(Bool)
}

/// Where the dashboard keys live (app_settings). `commit` applies every change or none, and says which.
public protocol DashboardStore: AnyObject {
    func value(_ key: String) -> DashboardPref?
    func keys() -> [String]
    @discardableResult func commit(_ changes: [(String, DashboardPref?)]) -> Bool
}

/// In memory, for tests and previews.
public final class MemoryDashboardStore: DashboardStore {
    public var values: [String: DashboardPref] = [:]
    public var failCommits = false
    public init() {}
    public func value(_ key: String) -> DashboardPref? { values[key] }
    public func keys() -> [String] { Array(values.keys) }
    public func commit(_ changes: [(String, DashboardPref?)]) -> Bool {
        if failCommits { return false }
        for (k, v) in changes { values[k] = v }
        return true
    }
}

public final class DashboardConfig {
    public static let maxColumns = DashboardLayout.maxColumns
    public static let slotCount = 3
    public static let slotNameLimit = 40
    static let slotVersion: Int32 = 1
    public static let columnKey = "dashboard_columns"

    public static let types = ["lock", "scooter", "battery", "metric", "gauge", "live", "history", "readings", "trip", "health", "capacity",
                               "charging", "quick", "ride", "note", "lockbar", "overview", "tiles", "shortcuts"]
    /// The English default titles a widget saves (data); typeName shows the current language's.
    public static let names = ["Lock & connection", "Your scooter", "Battery overview", "Single reading", "Gauge", "Live trend", "History chart",
                               "Readings", "Trip overview", "Reported health", "Usable ride energy", "Charging", "Shortcuts", "Ride recorder",
                               "Note", "Lock bar", "Scooter overview", "Reading tiles", "Setting tiles"]
    static let legacyCapacityTitle = "Capacity experiment"
    static let exampleSlotName = "All widgets"

    /// The name of a widget type in the current language (the first type's for an unknown one).
    public static func typeName(_ type: String) -> String {
        let index = types.firstIndex(of: type) ?? 0
        let key = "dashboard_model_type_" + types[index]
        return TextCatalog.string(key)
    }

    /// A widget's title as shown: Volt's own (its type's default name, or the shipped example's) in the current language,
    /// else the owner's as saved.
    public static func displayTitle(_ widget: Widget) -> String {
        if let index = types.firstIndex(of: widget.type), widget.title == names[index] { return typeName(widget.type) }
        return AllWidgetsDashboard.exampleTitle(widget) ?? widget.title
    }

    /// A note widget's text as shown: the shipped example's own note in the current language, else as saved.
    public static func displayNote(_ widget: Widget) -> String { AllWidgetsDashboard.exampleNote(widget) ?? widget.note }

    /// An empty slot's name in the current language ("Slot 1").
    public static func defaultSlotName(_ index: Int) -> String { TextCatalog.string("dashboard_model_slot_default", String(index + 1)) }

    /// A saved slot's name as shown: Volt's in the current language (the example's, or its own "Slot N"), else the owner's.
    public static func displaySlotName(_ slot: SavedSlot, _ index: Int) -> String { voltSlotName(slot, index) ?? slot.name }

    /// The name Volt gave a saved slot, in the current language, or nil when the name is the owner's.
    public static func voltSlotName(_ slot: SavedSlot, _ index: Int) -> String? {
        if slot.example { return TextCatalog.string("dashboard_model_slot_example") }
        return slot.name == slotName("", index) ? defaultSlotName(index) : nil
    }

    // MARK: widgets

    public final class Widget {
        public let id: String
        public var type: String, title: String, metric: String, note = ""
        public var keys: [String]
        public var quickActions: [String]
        /// The compact bank (legacy placement keeps its column keys) and the expanded one, by column count.
        public var layouts: [Int: DashboardLayout.Cell] = [:]
        public var expandedLayouts: [Int: DashboardLayout.Cell] = [:]
        var expandedLayoutsInitialized = false
        public var color: Int32 = 0
        public var windowMs: Int64
        public var minimum: Double = 0, maximum: Double = 100
        /// Zero selects the model's documented rating, where known.
        public var advertisedWh: Double = 0
        public var showDisconnect = true
        public var absoluteAxis = false

        /// A widget of this type with Android's defaults.
        public init(id: String, type: String) {
            self.id = id
            self.type = type
            let index = DashboardConfig.types.firstIndex(of: type) ?? 0
            title = DashboardConfig.names[index]
            metric = type == "health" ? "battery_health_percent" : type == "gauge" ? "battery_percent" : "power_w"
            windowMs = type == "capacity" ? 90 * 86_400_000 : type == "live" ? 15 * 60_000 : type == "health" ? 30 * 86_400_000 : 86_400_000
            if type == "scooter" || type == "overview" { keys = ["odometer_km", "driving_mode"] }
            else if type == "tiles" { keys = ["power_w", "temperature_c", "battery_health_percent"] }
            else { keys = ["remaining_range_km", "power_w", "battery_health_percent", "temperature_c"] }
            quickActions = type == "shortcuts" ? ModelTiles.defaultTiles : QuickAccessActions.defaultIds
            if type == "lockbar" { showDisconnect = false }
        }

        /// The bank for a screen; the first call copies every legacy width into the expanded bank, so neither can be
        /// edited before both exist.
        public func layouts(_ expanded: Bool) -> [Int: DashboardLayout.Cell] {
            initializeExpanded()
            return expanded ? expandedLayouts : layouts
        }

        func initializeExpanded() {
            if expandedLayoutsInitialized { return }
            for (k, v) in layouts where expandedLayouts[k] == nil { expandedLayouts[k] = v }
            expandedLayoutsInitialized = true
        }

        func setLayout(_ expanded: Bool, _ columns: Int, _ cell: DashboardLayout.Cell) {
            initializeExpanded()
            if expanded { expandedLayouts[columns] = cell } else { layouts[columns] = cell }
        }

        public func defaultHeight() -> Int {
            switch type {
            case "battery", "capacity", "charging": return 6
            case "scooter": return 4
            case "live", "history": return 5
            case "health": return 7
            case "readings", "quick", "trip": return 5
            case "lock", "ride", "overview": return 4
            case "tiles": return 2
            case "lockbar", "shortcuts": return 1
            default: return 3
            }
        }

        public func minimumHeight() -> Int {
            if type == "scooter" { return 3 }
            if type == "lock" { return showDisconnect ? 4 : 3 }
            if type == "ride" || type == "lockbar" || type == "tiles" || type == "shortcuts" { return 1 }
            if type == "gauge" || type == "overview" { return 3 }
            if type == "live" || type == "history" { return 4 }
            if type == "health" { return 5 }
            if type == "battery" || type == "capacity" || type == "charging" { return 4 }
            return 2
        }

        /// At a measured width (dp): a narrow Shortcuts rail is three rows; the recorder one row from 112 dp (RecorderTap).
        public func minimumHeight(_ widthDp: Float) -> Int {
            if type == "quick" && widthDp < 144 { return 3 }
            if type == "ride" { return widthDp < 112 ? 2 : 1 }
            return minimumHeight()
        }

        public func defaultWidth(_ columnsIn: Int) -> Int {
            let columns = max(1, min(DashboardConfig.maxColumns, columnsIn))
            if type == "metric" || type == "gauge" { return columns > 4 ? (columns + 2) / 3 : 1 }
            if ["lock", "scooter", "capacity", "lockbar", "overview", "tiles", "shortcuts"].contains(type) { return columns }
            if columns == 3 && (type == "quick" || type == "ride") { return 1 }
            return columns > 4 ? (columns + 1) / 2 : min(columns, 2)
        }

        public func minimumWidth(_ columns: Int, _ availableWidthDp: Float, _ gapDp: Float, _ textScale: Float) -> Int {
            DashboardLayout.minimumSpan(type, columns, availableWidthDp, gapDp, textScale)
        }
    }

    /// Setting tiles hold one to four shortcuts; Shortcuts two to eight.
    public static func minimumShortcuts(_ type: String) -> Int { type == "shortcuts" ? 1 : QuickAccessActions.minItems }
    public static func maximumShortcuts(_ type: String) -> Int { type == "shortcuts" ? 4 : QuickAccessActions.maxItems }

    /// QuickAccessActions.normalize(ids, minimum, maximum): unknown and repeated ids dropped, topped up from the defaults.
    public static func normalizeShortcuts(_ ids: [String]?, _ minimum: Int, _ maximum: Int) -> [String] {
        let most = max(1, min(QuickAccessActions.maxItems, maximum))
        let least = max(1, min(most, minimum))
        var result: [String] = []
        if let ids {
            for id in ids {
                if result.count >= most { break }
                if QuickAccessActions.has(id) && !result.contains(id) { result.append(id) }
            }
        } else {
            result.append(contentsOf: QuickAccessActions.defaultIds.prefix(min(most, QuickAccessActions.defaultIds.count)))
        }
        for fallback in QuickAccessActions.defaultIds {
            if result.count >= least { break }
            if !result.contains(fallback) { result.append(fallback) }
        }
        return result
    }

    // MARK: the config

    let store: DashboardStore
    let storageKey: String, slotKeyPrefix: String, emptyExampleKey: String
    /// The scooter whose dashboard this is (its profile id; "simulation" for the simulated scooter).
    public let profileId: String
    public let expanded: Bool
    public internal(set) var widgets: [Widget] = []
    var modelTiles: [String]
    /// The stored dashboard couldn't be read: the defaults are shown, and the stored form is kept until the rider changes
    /// something (a restore's one malformed field must not cost a later backup the recoverable widgets).
    public internal(set) var keepingUnreadable = false
    /// The fallback widgets' ids: this prefix and their position.
    static let fallbackId = "unreadable-fallback-"
    /// New widgets' random ids (UUID.randomUUID) and the example's (DashboardExampleIds.create).
    let newId: () -> String
    let newExampleId: () -> String
    /// A saved slot's time (System.currentTimeMillis).
    let nowMs: () -> Int64

    public init(store: DashboardStore, profileId: String, expanded: Bool = false, modelTiles: [String]? = nil,
                newId: @escaping () -> String = { UUID().uuidString.lowercased() },
                newExampleId: @escaping () -> String = DashboardExampleIds.create,
                nowMs: @escaping () -> Int64 = { Int64((Date().timeIntervalSince1970 * 1000).rounded(.down)) }) {
        self.store = store
        self.expanded = expanded
        self.modelTiles = modelTiles ?? ModelTiles.defaultTiles
        self.newId = newId
        self.newExampleId = newExampleId
        self.nowMs = nowMs
        self.profileId = profileId
        storageKey = "dashboard_v1_" + profileId
        slotKeyPrefix = "dashboard_slot_v1_" + profileId + "_"
        emptyExampleKey = "dashboard_empty_example_v1_" + profileId
        var loaded = false
        if case .string(let saved)? = store.value(storageKey) {
            if let read = try? DashboardConfig.readWidgets(AndroidJSON.array(saved)) { widgets = read; loaded = true }
            else { keepingUnreadable = true }
        }
        if keepingUnreadable {
            loadDefaults(false, false)
        } else if !loaded {
            // A new profile must not change another profile's column choice; only a first dashboard gets five columns.
            var firstDashboard = store.value(DashboardConfig.columnKey) == nil
            if firstDashboard { for key in store.keys() where key.hasPrefix("dashboard_v1_") { firstDashboard = false; break } }
            loadDefaults(firstDashboard, true)
        }
        for w in widgets { w.initializeExpanded() }
        seedExampleSlot()
    }

    /// A missing example is safe to add; an occupied slot is its owner's, even when unreadable.
    private func seedExampleSlot() {
        if !slotExists(2), !bool(emptyExampleKey) {
            _ = saveSlot(2, DashboardConfig.exampleSlotName, AllWidgetsDashboard.columns, AllWidgetsDashboard.create(newExampleId))
        }
    }

    private func bool(_ key: String) -> Bool { if case .bool(let b)? = store.value(key) { return b }; return false }

    /// The current screen's placements; settings and membership are shared.
    public func widgetLayouts(_ widget: Widget) -> [Int: DashboardLayout.Cell] { widget.layouts(expanded) }

    /// Restore defaults: resets the column choice too, never a saved slot.
    public func reset() { loadDefaults(true, true) }

    private func loadDefaults(_ resetColumns: Bool, _ persist: Bool) {
        // Unsaved defaults standing in for an unreadable dashboard get the same ids on every rebuild.
        var next = 0
        widgets = persist ? DefaultDashboard.create(newId)
            : DefaultDashboard.create({ defer { next += 1 }; return DashboardConfig.fallbackId + String(next) })
        _ = adaptSettingTiles(modelTiles)
        if persist { save(resetColumns) }
    }

    /// The model's Setting tiles for defaults made from now on (Volt learned the model).
    public func setModelTiles(_ tiles: [String]?) { modelTiles = tiles ?? ModelTiles.defaultTiles }

    /// The saved layout at this column count (materialized, written into the widgets' banks, not saved).
    public func layout(_ columnsIn: Int, _ priority: String?) -> [DashboardLayout.Cell] {
        let columns = max(1, min(DashboardConfig.maxColumns, columnsIn))
        var cells: [DashboardLayout.Cell?] = []
        for w in widgets {
            let layouts = widgetLayouts(w)
            var cell = layouts[columns]
            // A new finer grid starts from this window's existing layout, never rewriting a saved width.
            if cell == nil && columns > 4 {
                var source = layouts[4] != nil ? 4 : columns - 1
                while source > 0 && layouts[source] == nil { source -= 1 }
                if source > 0 { cell = DashboardLayout.rescale(layouts[source]!, source, columns) }
            }
            var c = cell ?? DashboardLayout.Cell(w.id, 0, 0, w.defaultWidth(columns), w.defaultHeight())
            c.h = max(w.minimumHeight(), c.h)
            cells.append(c)
        }
        var settled = (try? DashboardLayout.settle(cells, columns, priority)) ?? []
        if priority == nil { settled = DashboardLayout.withoutLeadingRows(settled) }
        for cell in settled { for w in widgets where w.id == cell.id { w.setLayout(expanded, columns, cell) } }
        return settled
    }

    /// The layout adapted to measured widths (dp) and text, without changing what's stored.
    public func layout(_ columnsIn: Int, _ priority: String?, availableWidthDp: Float, gapDp: Float, textScale: Float) -> [DashboardLayout.Cell] {
        let columns = max(1, min(DashboardConfig.maxColumns, columnsIn))
        let saved = layout(columns, priority)
        var visible: [DashboardLayout.Cell?] = []
        for (i, s) in saved.enumerated() {
            var cell = s
            cell.w = max(cell.w, widgets[i].minimumWidth(columns, availableWidthDp, gapDp, textScale))
            let step: Float = availableWidthDp + gapDp
            let width: Float = Float(cell.w) * step / Float(columns) - gapDp
            cell.h = max(cell.h, widgets[i].minimumHeight(width))
            visible.append(cell)
        }
        let result = (try? DashboardLayout.settle(visible, columns, priority)) ?? []
        return priority == nil ? DashboardLayout.withoutLeadingRows(result) : result
    }

    /// Setting tiles still on the release pair (or on Volt's earlier pick for this model) become the model's own; tiles
    /// the owner chose are never touched. True when something changed.
    public func adaptSettingTiles(_ tiles: [String]?, _ previous: [String]? = nil) -> Bool {
        guard let tiles, tiles != ModelTiles.defaultTiles else { return false }
        let usePrevious = previous != nil && previous != tiles
        var changed = false
        for w in widgets where w.type == "shortcuts" && (w.quickActions == ModelTiles.defaultTiles || usePrevious && w.quickActions == previous!) {
            w.quickActions = tiles
            changed = true
        }
        return changed
    }

    /// The simulation's model changed (Developer options › Simulated model): shortcut tiles still on the last model's own
    /// pick, or on the release pair, become the new model's, the release pair included (adaptSettingTiles never moves
    /// tiles to the release pair).
    public func followModelTiles(_ tiles: [String], from previous: [String]) -> Bool {
        guard previous != tiles else { return false }
        var changed = false
        for w in widgets where w.type == "shortcuts" && (w.quickActions == previous || w.quickActions == ModelTiles.defaultTiles) {
            w.quickActions = tiles
            changed = true
        }
        return changed
    }

    public func save() { save(false) }

    /// The stored column choice, or -1 when none is stored.
    public func columnPreference() -> Int {
        guard let v = store.value(DashboardConfig.columnKey) else { return -1 }
        if case .int(let i) = v { return Int(i) }
        return 0
    }

    /// Puts back a value from columnPreference (-1 removes it).
    public func restoreColumnPreference(_ columns: Int) {
        store.commit([(DashboardConfig.columnKey, columns < 0 ? nil : .int(Int32(truncatingIfNeeded: columns)))])
    }

    /// The widgets in their storage form.
    public func widgetsJson() -> String { DashboardConfig.writeWidgets(widgets).jsonText }

    /// The widgets as last saved.
    public func storedWidgetsJson() -> String? { if case .string(let s)? = store.value(storageKey) { return s }; return nil }

    /// Reads widgets written by widgetsJson; nil when unreadable.
    public static func parseWidgets(_ json: String?) -> [Widget]? {
        guard let json else { return nil }
        return try? readWidgets(AndroidJSON.array(json))
    }

    private func save(_ resetColumns: Bool) {
        var changes: [(String, DashboardPref?)] = [(storageKey, .string(widgetsJson()))]
        if resetColumns { changes.append((DashboardConfig.columnKey, .int(Int32(DefaultDashboard.columns)))) }
        store.commit(changes)
        keepingUnreadable = false
    }

    // MARK: reading and writing (readWidgets / writeWidgets)

    static func readWidgets(_ a: [AndroidJSON]) throws -> [Widget] {
        var result: [Widget] = []
        var seen = Set<String>()
        for i in 0..<min(32, a.count) {
            let o = try a.javaObject(i)
            let type = try o.getString("type"), id = try o.getString("id")
            // A blank id would fail the layout and empty the whole grid: that one widget is left out (#745 review).
            if !types.contains(type) || id.utf16.count > 80 || JavaText.trim(id).isEmpty || seen.contains(id) { continue }
            seen.insert(id)
            let w = Widget(id: id, type: type)
            w.title = o.optString("title", w.title)
            if type == "capacity" && w.title == legacyCapacityTitle { w.title = names[types.firstIndex(of: "capacity")!] }
            w.metric = o.optString("metric", w.metric)
            w.note = o.optString("note", "")
            w.color = max(0, min(3, o.optInt("color", 0)))
            w.windowMs = max(60_000, min(730 * 86_400_000, o.optLong("window", w.windowMs)))
            w.minimum = o.optDouble("min", 0)
            w.maximum = o.optDouble("max", 100)
            w.advertisedWh = o.optDouble("advertisedWh", 0)
            w.showDisconnect = o.optBoolean("showDisconnect", w.showDisconnect)
            w.absoluteAxis = o.optBoolean("absoluteAxis", false)
            if let shortcuts = o.optArray("quickActions") {
                var ids: [String] = []
                for k in 0..<min(64, shortcuts.count) { if case .string(let s) = shortcuts[k] { ids.append(s) } }
                w.quickActions = normalizeShortcuts(ids, minimumShortcuts(type), maximumShortcuts(type))
            }
            if !w.advertisedWh.isFinite || w.advertisedWh < 0 || w.advertisedWh > 10_000 { w.advertisedWh = 0 }
            if !w.minimum.isFinite || !w.maximum.isFinite || w.maximum <= w.minimum { w.minimum = 0; w.maximum = 100 }
            if let keys = o.optArray("keys") {
                var list: [String] = []
                for k in 0..<min(12, keys.count) { list.append(try keys.javaString(k)) }
                w.keys = list
            }
            // 0.6.0's photo card kept unused generic keys; then the old four-stat default: each retired once.
            if type == "scooter" && !o.optBoolean("scooterStats", false)
                && w.keys == ["remaining_range_km", "power_w", "battery_health_percent", "temperature_c"] {
                w.keys = ["odometer_km", "driving_mode"]
            }
            if type == "scooter" && !o.optBoolean("glanceableScooterStats", false)
                && w.keys == ["odometer_km", "driving_mode", "charge_cycles", "capacity_throughput_ah"] {
                w.keys = ["odometer_km", "driving_mode"]
            }
            try readLayouts(o.optObject("layouts"), &w.layouts, id)
            if o.has("expandedLayouts") {
                try readLayouts(o.getObject("expandedLayouts"), &w.expandedLayouts, id)
                w.expandedLayoutsInitialized = true
            }
            w.initializeExpanded()
            result.append(w)
        }
        return result
    }

    static func readLayouts(_ layouts: AndroidJSONObject?, _ target: inout [Int: DashboardLayout.Cell], _ id: String) throws {
        guard let layouts else { return }
        for columns in 1...maxColumns {
            if let r = layouts.optArray(String(columns)), r.count == 4 {
                target[columns] = DashboardLayout.Cell(id, Int(try r.javaInt(0)), Int(try r.javaInt(1)), Int(try r.javaInt(2)), Int(try r.javaInt(3)))
            }
        }
    }

    static func writeWidgets(_ widgets: [Widget]) -> [AndroidJSON] {
        widgets.map { w in
            var o = AndroidJSONObject()
            func put(_ k: String, _ v: AndroidJSON) { try? o.put(k, v) }
            put("id", .string(w.id))
            put("type", .string(w.type))
            if w.type == "scooter" {
                put("scooterStats", .bool(true))
                put("glanceableScooterStats", .bool(true))
            }
            put("title", .string(w.title))
            put("metric", .string(w.metric))
            put("note", .string(w.note))
            put("color", .int(w.color))
            put("window", .long(w.windowMs))
            put("min", .double(w.minimum))
            put("max", .double(w.maximum))
            put("advertisedWh", .double(w.advertisedWh))
            put("showDisconnect", .bool(w.showDisconnect))
            put("absoluteAxis", .bool(w.absoluteAxis))
            put("quickActions", .array(normalizeShortcuts(w.quickActions, minimumShortcuts(w.type), maximumShortcuts(w.type)).map { .string($0) }))
            put("keys", .array(w.keys.map { .string($0) }))
            put("layouts", .object(writeLayouts(w.layouts(false))))
            put("expandedLayouts", .object(writeLayouts(w.layouts(true))))
            return .object(o)
        }
    }

    /// Ascending column counts, as the Java's HashMap of small integers iterates.
    static func writeLayouts(_ layouts: [Int: DashboardLayout.Cell]) -> AndroidJSONObject {
        var o = AndroidJSONObject()
        for k in layouts.keys.sorted() {
            let c = layouts[k]!
            try? o.put(String(k), .array([c.x, c.y, c.w, c.h].map { .int(Int32(truncatingIfNeeded: $0)) }))
        }
        return o
    }

    // MARK: slots

    /// A saved slot's metadata; its widgets stay in storage.
    public struct SavedSlot: Equatable, Sendable {
        public let name: String
        public let savedAtMs: Int64
        public let widgetCount: Int, columns: Int
        /// The shipped example's own slot: its name is Volt's.
        public let example: Bool
    }

    /// An occupied but unreadable slot may still be overwritten by its owner.
    public func slotExists(_ index: Int) -> Bool { DashboardConfig.validSlot(index) && store.value(slotKeyPrefix + String(index)) != nil }

    public func slot(_ index: Int) -> SavedSlot? {
        guard let snapshot = try? readSlot(index) else { return nil }
        guard let name = try? snapshot.getString("name"), let savedAt = try? snapshot.getLong("savedAt"),
              let widgets = try? snapshot.getArray("widgets"), let columns = try? snapshot.getInt("columns"),
              let example = try? DashboardConfig.exampleSlot(index, name, widgets) else { return nil }
        return SavedSlot(name: name, savedAtMs: savedAt, widgetCount: widgets.count, columns: Int(columns), example: example)
    }

    /// Saves this dashboard's widgets to a slot, every stored width together.
    public func saveSlot(_ index: Int, _ name: String?, _ columns: Int) -> Bool { saveSlot(index, name, columns, widgets) }

    /// Replace only slot 3 with the shipped example.
    public func forceExampleSlot() -> Bool {
        saveSlot(2, DashboardConfig.exampleSlotName, AllWidgetsDashboard.columns, AllWidgetsDashboard.create(newExampleId))
    }

    private func saveSlot(_ index: Int, _ name: String?, _ columns: Int, _ definitions: [Widget]) -> Bool {
        if !DashboardConfig.validSlot(index) || columns < 0 || columns > DashboardConfig.maxColumns { return false }
        var snapshot = AndroidJSONObject()
        try? snapshot.put("version", .int(DashboardConfig.slotVersion))
        try? snapshot.put("name", .string(DashboardConfig.slotName(name, index)))
        try? snapshot.put("savedAt", .long(nowMs()))
        try? snapshot.put("columns", .int(Int32(columns)))
        try? snapshot.put("widgets", .array(DashboardConfig.writeWidgets(definitions)))
        guard (try? DashboardConfig.validateSlot(snapshot)) != nil else { return false }
        return store.commit([(slotKeyPrefix + String(index), .string(snapshot.text))])
    }

    /// Validates first, then saves the dashboard and the column choice together.
    public func restoreSlot(_ index: Int) -> Bool {
        guard let snapshot = try? readSlot(index), let saved = try? snapshot.getArray("widgets"),
              let restored = try? DashboardConfig.readWidgets(saved), let columns = try? snapshot.getInt("columns") else { return false }
        guard store.commit([(storageKey, .string(saved.jsonText)), (DashboardConfig.columnKey, .int(columns))]) else { return false }
        widgets = restored
        keepingUnreadable = false
        return true
    }

    private func readSlot(_ index: Int) throws -> AndroidJSONObject? {
        guard DashboardConfig.validSlot(index), case .string(let saved)? = store.value(slotKeyPrefix + String(index)) else { return nil }
        let snapshot = try AndroidJSON.object(saved)
        try DashboardConfig.validateSlot(snapshot)
        return snapshot
    }

    static func validSlot(_ index: Int) -> Bool { index >= 0 && index < slotCount }

    /// The example's own slot: slot 3, the example's name, only example widgets, no type twice.
    static func exampleSlot(_ index: Int, _ name: String, _ definitions: [AndroidJSON]) throws -> Bool {
        var ids: [String] = [], types: [String] = []
        for i in 0..<definitions.count {
            let w = try definitions.javaObject(i)
            ids.append(w.optString("id", ""))
            types.append(w.optString("type", ""))
        }
        return DashboardExampleIds.exampleSlot(index, name == exampleSlotName, ids, types)
    }

    /// A slot name cleaned: whitespace and controls collapse to single spaces, at most 40 code points; "Slot N" if empty.
    public static func slotName(_ nameIn: String?, _ index: Int) -> String {
        let name = nameIn ?? ""
        var clean = ""
        var gap = false
        var count = 0
        for scalar in name.unicodeScalars {
            if count >= slotNameLimit { break }
            if JavaChar.isWhitespace(scalar.value) || JavaChar.isISOControl(scalar.value) {
                gap = !clean.isEmpty
            } else {
                if gap {
                    clean += " "
                    count += 1
                    gap = false
                    if count == slotNameLimit { break }
                }
                clean.unicodeScalars.append(scalar)
                count += 1
            }
        }
        let result = JavaText.trim(clean)
        return result.isEmpty ? "Slot " + String(index + 1) : result
    }

    static func validateSlot(_ snapshot: AndroidJSONObject) throws {
        func require(_ ok: Bool, _ message: String) throws { if !ok { throw AndroidJSONError(message) } }
        func string(_ v: AndroidJSON) throws -> String { if case .string(let s) = v { return s }; throw AndroidJSONError("Expected text") }
        func integer(_ v: AndroidJSON) throws -> Int64 {
            switch v { case .int(let i): return Int64(i); case .long(let l): return l; default: throw AndroidJSONError("Expected integer") }
        }
        func number(_ v: AndroidJSON) throws -> Double {
            guard let d = v.isNumber ? v.javaDouble : nil, d.isFinite else { throw AndroidJSONError("Expected number") }
            return d
        }
        try require(try integer(snapshot.get("version")) == Int64(slotVersion), "Unknown slot version")
        let name = try string(snapshot.get("name"))
        try require(!name.isEmpty && name == slotName(name, 0), "Invalid slot name")
        try require(try integer(snapshot.get("savedAt")) > 0, "Invalid slot timestamp")
        let columns = try integer(snapshot.get("columns"))
        try require(columns >= 0 && columns <= Int64(maxColumns), "Invalid column choice")
        let definitions = try snapshot.getArray("widgets")
        try require(definitions.count <= 32, "Too many widgets")
        var ids = Set<String>()
        for i in 0..<definitions.count {
            let widget = try definitions.javaObject(i)
            let id = try string(widget.get("id")), type = try string(widget.get("type"))
            try require(!JavaText.trim(id).isEmpty && id.utf16.count <= 80 && ids.insert(id).inserted, "Invalid widget ID")
            try require(types.contains(type), "Unknown widget type")
            _ = try string(widget.get("title"))
            _ = try string(widget.get("metric"))
            _ = try string(widget.get("note"))
            let color = try integer(widget.get("color")), window = try integer(widget.get("window"))
            try require(color >= 0 && color <= 3, "Invalid widget color")
            try require(window >= 60_000 && window <= 730 * 86_400_000, "Invalid chart window")
            let minimum = try number(widget.get("min")), maximum = try number(widget.get("max"))
            try require(maximum > minimum, "Invalid gauge range")
            let advertised = try number(widget.get("advertisedWh"))
            try require(advertised >= 0 && advertised <= 10_000, "Invalid battery rating")
            if let v = widget.opt("showDisconnect") { try require({ if case .bool = v { return true }; return false }(), "Invalid disconnect preference") }
            if let v = widget.opt("absoluteAxis") { try require({ if case .bool = v { return true }; return false }(), "Invalid chart axis preference") }
            if widget.has("quickActions") {
                let actions = try widget.getArray("quickActions")
                try require(actions.count >= minimumShortcuts(type) && actions.count <= maximumShortcuts(type), "Invalid shortcut count")
                var seen = Set<String>()
                for k in 0..<actions.count {
                    let action = try string(actions.javaGet(k))
                    try require(QuickAccessActions.has(action) && seen.insert(action).inserted, "Invalid shortcut")
                }
            }
            let keys = try widget.getArray("keys")
            try require(keys.count <= 12, "Too many reading keys")
            for k in 0..<keys.count { _ = try string(keys.javaGet(k)) }
            if type == "scooter" {
                try require(widget.opt("scooterStats") == .bool(true), "Missing scooter marker")
                try require(widget.opt("glanceableScooterStats") == .bool(true), "Missing scooter marker")
            }
            try validateLayouts(widget.getObject("layouts"))
            if widget.has("expandedLayouts") { try validateLayouts(widget.getObject("expandedLayouts")) }
        }
    }

    static func validateLayouts(_ layouts: AndroidJSONObject) throws {
        func integer(_ v: AndroidJSON) throws -> Int64 {
            switch v { case .int(let i): return Int64(i); case .long(let l): return l; default: throw AndroidJSONError("Expected integer") }
        }
        for width in layouts.keys {
            let u = Array(width.utf16)
            guard u.count == 1, u[0] >= 0x31, u[0] <= 0x30 + UInt16(maxColumns) else { throw AndroidJSONError("Invalid layout width") }
            let columnCount = Int64(u[0] - 0x30)
            let rectangle = try layouts.getArray(width)
            guard rectangle.count == 4 else { throw AndroidJSONError("Invalid layout rectangle") }
            let x = try integer(rectangle.javaGet(0)), y = try integer(rectangle.javaGet(1))
            let w = try integer(rectangle.javaGet(2)), h = try integer(rectangle.javaGet(3))
            guard w >= 1 && w <= columnCount && x >= 0 && x <= columnCount - w else { throw AndroidJSONError("Layout exceeds column bounds") }
            guard y >= 0 && y <= 300 + 32 * 32 && h >= 1 && h <= 16 else { throw AndroidJSONError("Layout exceeds row bounds") }
        }
    }
}

/// Java's Character.isWhitespace and isISOControl for a code point.
enum JavaChar {
    static func isWhitespace(_ c: UInt32) -> Bool {
        if c == 0x09 || c == 0x0A || c == 0x0B || c == 0x0C || c == 0x0D || (c >= 0x1C && c <= 0x1F) { return true }
        if c == 0x00A0 || c == 0x2007 || c == 0x202F { return false }
        guard let s = Unicode.Scalar(c) else { return false }
        switch s.properties.generalCategory {
        case .spaceSeparator, .lineSeparator, .paragraphSeparator: return true
        default: return false
        }
    }
    static func isISOControl(_ c: UInt32) -> Bool { c <= 0x1F || (c >= 0x7F && c <= 0x9F) }
}

/// The ids the shipped example gives its widgets: canonical version-8 UUIDs whose first 32 bits are "Volt" in ASCII.
public enum DashboardExampleIds {
    public static func create() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 { bytes[i] = UInt8.random(in: 0...255) }
        bytes[0] = 0x56; bytes[1] = 0x6f; bytes[2] = 0x6c; bytes[3] = 0x74
        bytes[6] = (bytes[6] & 0x0f) | 0x80
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        let h = Array(hex)
        return String(h[0..<8]) + "-" + String(h[8..<12]) + "-" + String(h[12..<16]) + "-" + String(h[16..<20]) + "-" + String(h[20..<32])
    }

    /// True for an id create() made, exactly as written.
    public static func `is`(_ id: String?) -> Bool {
        guard let id else { return false }
        let u = Array(id.utf8)
        guard u.count == 36 else { return false }
        for (i, c) in u.enumerated() {
            if i == 8 || i == 13 || i == 18 || i == 23 { if c != 0x2D { return false }; continue }
            if !((c >= 0x30 && c <= 0x39) || (c >= 0x61 && c <= 0x66)) { return false }
        }
        return id.hasPrefix("566f6c74") && u[14] == 0x38 && [0x38, 0x39, 0x61, 0x62].contains(u[19])
    }

    /// The shipped example's own slot (see the Java's comment): slot index 2, the example's name, at least one widget,
    /// every id an example id, no type twice.
    public static func exampleSlot(_ index: Int, _ exampleName: Bool, _ ids: [String], _ types: [String]) -> Bool {
        if index != 2 || !exampleName || ids.isEmpty || ids.count != types.count { return false }
        var seen = Set<String>()
        for i in 0..<ids.count { if !self.is(ids[i]) || !seen.insert(types[i]).inserted { return false } }
        return true
    }
}

/// Home's default Setting tiles for a model (ModelTiles.java).
public enum ModelTiles {
    public static let defaultTiles = ["feature:maximum_speed", "feature:timed_charging"]
    static let fallback = ["cruise_control", "energy_recovery", "headlight", "start_speed", "traction_control", "turn_sound", "auto_sensor", "display_units"]

    public static func settingTiles(_ d: DeviceDescriptor?) -> [String] {
        guard let d, identified(d) else { return defaultTiles }
        return pick(d, false)
    }

    /// The simulation's own dashboard with a model chosen (Developer options › Simulated model): that model's tiles, as
    /// its rules offer them. Android's simulation shows the selected scooter's dashboard, so it never asks; the iPhone's
    /// simulation has its own, and a simulated descriptor is never "identified".
    public static func simulationSettingTiles(_ d: DeviceDescriptor?) -> [String] {
        guard let d, d.simulated, d.pidSource != .none, !ModelRegistry.resolve(d).conflict else { return settingTiles(d) }
        return pick(d, false)
    }

    /// The tiles picked before registry version 17 (Top speed in every region), or nil when today's pick is the same.
    public static func previousSettingTiles(_ d: DeviceDescriptor?) -> [String]? {
        guard let d, identified(d), !offered("maximum_speed", d), ModelRegistry.topSpeedBeforeRegionRule(d) else { return nil }
        let before = pick(d, true)
        return before == settingTiles(d) ? nil : before
    }

    static func identified(_ d: DeviceDescriptor) -> Bool {
        !d.simulated && d.pidSource != .none && !ModelRegistry.resolve(d).conflict
    }

    static func pick(_ d: DeviceDescriptor, _ topSpeedEverywhere: Bool) -> [String] {
        var chosen: [String] = []
        for id in defaultTiles {
            let key = String(id.dropFirst("feature:".count))
            if offered(key, d) || topSpeedEverywhere && key == "maximum_speed" { chosen.append(id) }
        }
        for key in fallback {
            if chosen.count >= defaultTiles.count { break }
            if offered(key, d) && !chosen.contains("feature:" + key) { chosen.append("feature:" + key) }
        }
        return chosen.isEmpty ? defaultTiles : chosen
    }

    /// The official app maps this control for the model with a known encoding, and it isn't a Lab control.
    public static func offered(_ key: String, _ d: DeviceDescriptor) -> Bool {
        guard let feature = ScooterCommands.feature(key), !feature.experimental else { return false }
        return ModelRegistry.rule(key, d, nil, nil).support == .knownEncoding
    }
}
