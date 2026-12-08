// Ported from Volt's src/com/jjricks/volt/DashboardConfig.java, its layout files: exportLayouts, inspectLayouts,
// transferValues, importLayouts and the checks they share (parseTransfer, validateTransferWidgets, exactKeys,
// allowedKeys). A file holds one scooter's dashboard, its column choice and its three saved slots
// ("volt-dashboard-layouts", version 1), written with Android's toString(2) so a file made here opens on Android and
// one Android made opens here. A file is checked whole before anything is saved, and an import replaces the four
// definitions in one commit, so a bad or foreign file never half-applies.
// Parity: ios/Parity/dashboard-transfer-v1.json (tests/ParityExportDashboardTransfer.java).

import Foundation

extension DashboardConfig {
    /// MAX_TRANSFER_BYTES: a layout file's limit, in UTF-16 units and in UTF-8 bytes.
    public static let maxTransferBytes = 1024 * 1024

    /// A picked layout file's text: at most maxTransferBytes, and strictly UTF-8, as the restore path reads a layout
    /// file (JavaText.strictUTF8); nil otherwise, so a file with malformed bytes is refused whole (an iPhone difference:
    /// Android's picker reads such bytes as U+FFFD, whose count Java's and Swift's decoders don't always agree on).
    public static func transferText<C: Collection>(_ bytes: C) -> String? where C.Element == UInt8 {
        guard bytes.count <= maxTransferBytes else { return nil }
        return JavaText.strictUTF8(bytes)
    }
    static let transferFormat = "volt-dashboard-layouts"

    /// The consent preview (LayoutTransfer): no live readings, owner identity or scooter identifier.
    public struct LayoutTransfer: Equatable, Sendable {
        public let columns: Int, widgetCount: Int, savedSlotCount: Int

        init(_ data: AndroidJSONObject) throws {
            columns = Int(try data.getInt("columns"))
            widgetCount = try data.getArray("widgets").count
            let slots = try data.getArray("slots")
            var count = 0
            for i in 0..<slotCount where !slots.javaIsNull(i) { count += 1 }
            savedSlotCount = count
        }
    }

    /// The scooter's dashboard and slots as a portable file (exportLayouts). Throws when a saved slot is damaged: export
    /// and import share one schema, and a damaged slot is never silently left out.
    public func exportLayouts() throws -> String {
        var data = AndroidJSONObject()
        try data.put("format", .string(DashboardConfig.transferFormat))
        try data.put("version", .int(1))
        // preferences.getInt(COLUMN_KEY, 0): 0 when nothing is stored.
        let columns: Int32
        switch store.value(DashboardConfig.columnKey) {
        case nil: columns = 0
        case .int(let value)?: columns = value
        default: throw AndroidJSONError("Invalid column choice")
        }
        try data.put("columns", .int(columns))
        try data.put("widgets", .array(DashboardConfig.writeWidgets(widgets)))
        var slots: [AndroidJSON] = []
        for i in 0..<DashboardConfig.slotCount {
            if let slot = try transferSlot(i) { slots.append(.object(slot)) } else { slots.append(.null) }
        }
        try data.put("slots", .array(slots))
        let result = AndroidJSON.object(data).text(indent: 2)
        _ = try DashboardConfig.parseTransfer(result)
        return result
    }

    /// readSlot as export uses it: nil for an empty slot, a thrown error for an occupied one that doesn't read.
    private func transferSlot(_ index: Int) throws -> AndroidJSONObject? {
        guard case .string(let saved)? = store.value(slotKeyPrefix + String(index)) else {
            if store.value(slotKeyPrefix + String(index)) != nil { throw AndroidJSONError("Invalid saved slot") }
            return nil
        }
        let snapshot = try AndroidJSON.object(saved)
        try DashboardConfig.validateSlot(snapshot)
        return snapshot
    }

    /// What a layout file holds, for the confirmation (inspectLayouts); throws for a file import would refuse.
    public static func inspectLayouts(_ json: String) throws -> LayoutTransfer { try LayoutTransfer(parseTransfer(json)) }

    /// A checked layout file as stored values: dashboard, columns, slot 1, slot 2, slot 3 (nil for an empty slot),
    /// exactly as importLayouts would save them (transferValues; a backup's layout file goes through this).
    static func transferValues(_ json: String) throws -> [String?] {
        let data = try parseTransfer(json)
        let definitions = try data.getArray("widgets")
        _ = try readWidgets(definitions)
        var result: [String?] = [definitions.jsonText, String(try data.getInt("columns")), nil, nil, nil]
        let slots = try data.getArray("slots")
        for i in 0..<slotCount where !slots.javaIsNull(i) { result[2 + i] = try slots.javaObject(i).text }
        return result
    }

    /// Replaces the dashboard, the column choice and all three slots together, only after the whole file checks out
    /// (importLayouts). False, with nothing changed, for a file it refuses or a commit that fails.
    public func importLayouts(_ json: String) -> Bool {
        do {
            let data = try DashboardConfig.parseTransfer(json)
            let definitions = try data.getArray("widgets")
            let restored = try DashboardConfig.readWidgets(definitions)
            let slots = try data.getArray("slots")
            var changes: [(String, DashboardPref?)] = [
                (storageKey, .string(definitions.jsonText)),
                (DashboardConfig.columnKey, .int(try data.getInt("columns"))),
                // An imported empty third slot is intentional, unlike an upgrade that never received its example.
                (emptyExampleKey, .bool(slots.javaIsNull(2))),
            ]
            for i in 0..<DashboardConfig.slotCount {
                let key = slotKeyPrefix + String(i)
                changes.append((key, slots.javaIsNull(i) ? nil : .string(try slots.javaObject(i).text)))
            }
            guard store.commit(changes) else { return false }
            widgets = restored
            keepingUnreadable = false
            return true
        } catch {
            return false
        }
    }

    // MARK: checks (parseTransfer)

    static func parseTransfer(_ json: String) throws -> AndroidJSONObject {
        let units = Array(json.utf16)
        try transferRequire(units.count <= maxTransferBytes, "Layout file is too large")
        try transferRequire(json.utf8.count <= maxTransferBytes, "Layout file is too large")
        // Bound the nesting, and allow only JSON's own characters outside text, before the reader sees the file.
        let allowed = Set(" \t\r\n:,0123456789.-+eEtruefalsn".utf16)
        var depth = 0
        var quoted = false, escape = false
        for c in units {
            if quoted {
                try transferRequire(c >= 0x20, "Invalid layout text")
                if escape { escape = false } else if c == 0x5C { escape = true } else if c == 0x22 { quoted = false }
            } else if c == 0x22 {
                quoted = true
            } else if c == 0x5B || c == 0x7B {
                depth += 1
                try transferRequire(depth <= 12, "Layout file is too deeply nested")
            } else if c == 0x5D || c == 0x7D {
                depth -= 1
                try transferRequire(depth >= 0, "Invalid layout JSON")
            } else {
                try transferRequire(allowed.contains(c), "Invalid layout JSON")
            }
        }
        try transferRequire(depth == 0 && !quoted, "Invalid layout JSON")
        var reader = AndroidJSON.Reader(json)
        let parsed = try reader.nextValue()
        guard case .object(let data) = parsed else { throw AndroidJSONError("Invalid layout JSON") }
        try transferRequire(try reader.nextClean() == -1, "Invalid layout JSON")
        try exactKeys(data, ["format", "version", "columns", "widgets", "slots"])
        try transferRequire(try transferString(data.get("format")) == transferFormat, "Not a dashboard layout file")
        try transferRequire(try transferInteger(data.get("version")) == 1, "Unknown layout file version")
        let columns = try transferInteger(data.get("columns"))
        try transferRequire(columns >= 0 && columns <= Int64(maxColumns), "Invalid column choice")
        try validateTransferWidgets(data.getArray("widgets"))
        let slots = try data.getArray("slots")
        try transferRequire(slots.count == slotCount, "Expected three saved slots")
        for i in 0..<slotCount {
            if slots.javaIsNull(i) { continue }
            let slot = try slots.javaObject(i)
            try exactKeys(slot, ["version", "name", "savedAt", "columns", "widgets"])
            try validateSlot(slot)
            try validateTransferWidgets(slot.getArray("widgets"))
        }
        return data
    }

    /// Every reading key a widget may name (Telemetry's metrics).
    static let transferMetricKeys: Set<String> = Set(Telemetry().metrics.map(\.key))

    static func validateTransferWidgets(_ widgets: [AndroidJSON]) throws {
        // The saved-slot checks first, then the portable file's bounds and an allowlist.
        var snapshot = AndroidJSONObject()
        try snapshot.put("version", .int(slotVersion))
        try snapshot.put("name", .string("Layout"))
        try snapshot.put("savedAt", .long(1))
        try snapshot.put("columns", .int(0))
        try snapshot.put("widgets", .array(widgets))
        try validateSlot(snapshot)
        let metricKeys = transferMetricKeys
        for i in 0..<widgets.count {
            let widget = try widgets.javaObject(i)
            try allowedKeys(widget, ["id", "type", "title", "metric", "note", "color", "window", "min", "max", "advertisedWh",
                                     "showDisconnect", "absoluteAxis", "quickActions", "keys", "layouts", "expandedLayouts",
                                     "scooterStats", "glanceableScooterStats"])
            try transferRequire(try transferString(widget.get("title")).utf16.count <= 80, "Widget title is too long")
            try transferRequire(try transferString(widget.get("note")).utf16.count <= 1200, "Widget note is too long")
            try transferRequire(metricKeys.contains(try transferString(widget.get("metric"))), "Unknown reading key")
            let maximum = try transferNumber(widget.get("max")), minimum = try transferNumber(widget.get("min"))
            try transferRequire((maximum - minimum).isFinite, "Gauge span is too large")
            let keys = try widget.getArray("keys")
            var used = Set<String>()
            for k in 0..<keys.count {
                let key = try transferString(keys.javaGet(k))
                try transferRequire(metricKeys.contains(key) && used.insert(key).inserted, "Invalid reading key")
            }
            for flag in ["scooterStats", "glanceableScooterStats"] {
                if let value = widget.opt(flag) {
                    guard case .bool = value else { throw AndroidJSONError("Invalid widget flag") }
                }
            }
        }
    }

    static func exactKeys(_ object: AndroidJSONObject, _ names: [String]) throws {
        try transferRequire(object.count == names.count, "Unexpected layout fields")
        try allowedKeys(object, names)
    }

    static func allowedKeys(_ object: AndroidJSONObject, _ names: [String]) throws {
        let allowed = Set(names)
        for key in object.keys { try transferRequire(allowed.contains(key), "Unexpected layout fields") }
    }

    private static func transferRequire(_ valid: Bool, _ message: String) throws {
        if !valid { throw AndroidJSONError(message) }
    }

    /// string(Object): a String, else "Expected text".
    private static func transferString(_ value: AndroidJSON) throws -> String {
        if case .string(let s) = value { return s }
        throw AndroidJSONError("Expected text")
    }

    /// integer(Object): an Integer or a Long, else "Expected integer".
    private static func transferInteger(_ value: AndroidJSON) throws -> Int64 {
        switch value {
        case .int(let i): return Int64(i)
        case .long(let l): return l
        default: throw AndroidJSONError("Expected integer")
        }
    }

    /// number(Object): any number, finite, else "Expected number" / "Expected finite number".
    private static func transferNumber(_ value: AndroidJSON) throws -> Double {
        guard value.isNumber, let d = value.javaDouble else { throw AndroidJSONError("Expected number") }
        try transferRequire(d.isFinite, "Expected finite number")
        return d
    }
}

/// The backup's layout-file reader (AppDataBackup's dashboardLayout): transferValues, and Android's words for any file it
/// refuses.
public struct DashboardTransferLayoutReader: DashboardLayoutReader {
    public init() {}
    public func layout(_ json: String) throws -> [String?]? {
        do { return try DashboardConfig.transferValues(json) } catch { throw BackupError("backup_engine_not_dashboard_layout_file") }
    }
}

extension WidgetOptions {
    /// Android's InputFilter.LengthFilter on a widget's title or note, for one edit from `old` to `new`: only what the
    /// edit inserted is limited (keep = limit less the text that stays, in UTF-16 units, Java's length), never the text
    /// already there. An untouched title longer than the limit (an earlier build's) stays whole; a deletion always
    /// goes through; typing at the limit is refused, whatever the caret's place; a paste is cut to the room left, never
    /// inside a character outside the Basic Multilingual Plane.
    public static func lengthFiltered(old: String, new: String, limit: Int) -> String {
        if old == new { return new }
        let a = Array(old.unicodeScalars), b = Array(new.unicodeScalars)
        // The edit: what new kept of old at its start and end, and what it put between them.
        var prefix = 0
        while prefix < a.count && prefix < b.count && a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix && suffix < b.count - prefix && a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let inserted = b[prefix..<(b.count - suffix)]
        let replaced = a[prefix..<(a.count - suffix)]
        func units<S: Sequence>(_ s: S) -> Int where S.Element == Unicode.Scalar { s.reduce(0) { $0 + $1.utf16.count } }
        let keep = limit - (units(a) - units(replaced))
        var kept = String.UnicodeScalarView()
        if keep >= units(inserted) {
            return new
        } else if keep > 0 {
            var used = 0
            for scalar in inserted {
                if used + scalar.utf16.count > keep { break }
                kept.append(scalar); used += scalar.utf16.count
            }
        }
        var out = String.UnicodeScalarView(a[..<prefix])
        out.append(contentsOf: kept)
        out.append(contentsOf: a[(a.count - suffix)...])
        return String(out)
    }
}
