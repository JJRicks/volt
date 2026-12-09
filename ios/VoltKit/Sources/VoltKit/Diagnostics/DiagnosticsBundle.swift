// DiagnosticsBundle.java: the diagnostics file a report email can carry (volt-diagnostics-v1): Volt's and the phone's
// versions, the phone model, the connection and command logs, the charging schedule record and evidence, the current
// readings and how the selected scooter was set up, without identities or payload bytes. Built only from typed or
// sanitized sources; json() then refuses to return a file that contains any saved scooter's serial, address or owner key,
// or a chosen name in a value. Section for section as Android's, in its order. Where the iPhone has no such thing
// (Android's notification channels, standby bucket, installer) the field stays as Android writes an unknown: null.
import Foundation

public final class DiagnosticsBundle {
    public static let FORMAT = "volt-diagnostics-v1"
    /// Readings that identify a scooter or battery, or are raw payload bytes: never in the file.
    public static let WITHHELD: Set<String> = ["scooter_serial", "battery_serial_raw", "ride_read_raw", "fault_history_raw"]
    /// Printable ASCII, short, with no run of hex long enough to be a payload, key or MAC, and nothing serial-shaped.
    static let HEX_RUN = "[0-9A-Fa-f]{12,}", SERIAL = "[A-Za-z][A-Za-z0-9]{16}"
    /// A secret shorter than this is too common to search for; longer ones must not appear.
    public static let MIN_SECRET = 6

    private(set) var tree = DiagnosticsMap()
    /// Values that carry text from outside Volt's code (readings, settings values, what the scooter reports about
    /// itself): never Volt's own words when json() looks for a chosen name.
    private var outside = Set<String>()

    public init(appVersion: String?, createdWallMs: Int64, simulated: Bool) {
        tree.put("format", .string(Self.FORMAT))
        tree.put("app_version", .string(Self.pattern(appVersion, CommandLog.APP_VERSION) ?? "unknown"))
        tree.put("created_wall_ms", .long(max(0, createdWallMs)))
        tree.put("simulated", .bool(simulated))
    }

    /// As Report an issue's email. Android's "android_release"/"android_sdk": the iPhone writes iOS's version under
    /// "ios_version" in their place, and the iPhone's model identifier ("iPhone16,1").
    @discardableResult
    public func phone(iosVersion: String?, model: String?) -> Self {
        var m = DiagnosticsMap()
        m.put("ios_version", .string(Self.pattern(iosVersion, "[0-9A-Za-z. ]{1,16}") ?? "unknown"))
        m.put("model", .string(Self.pattern(model?.trimmingCharacters(in: .whitespaces), "[0-9A-Za-z ._()+,-]{1,64}") ?? "unknown"))
        tree.put("phone", .map(m))
        return self
    }

    /// The current compatibility report's tree, already sanitized by its own allow-list; nil when there is none.
    @discardableResult
    public func report(_ reportTree: DiagnosticsMap?) -> Self {
        if let device = reportTree?["device"]?.map {
            for k in ["pid", "pid_prefix", "region", "sku", "firmware"] { if let v = device[k] { Self.strings(v, into: &outside) } }
        }
        tree.put("compatibility_report", reportTree.map { .map($0) } ?? .null)
        return self
    }

    /// The always-on connection log (ConnectionEventLog: enums and numbers only).
    @discardableResult
    public func connections(_ records: [ConnectionEventLog.Record]?, loaded: Bool, healthy: Bool) -> Self {
        var m = DiagnosticsMap()
        m.put("loaded", .bool(loaded)); m.put("storage_healthy", .bool(healthy))
        var events: [DiagnosticsValue] = []
        for r in records ?? [] {
            var e = DiagnosticsMap()
            e.put("wall_ms", .long(r.wallMs)); e.put("elapsed_ms", .long(r.elapsedMs))
            e.put("reason", .string(r.reason.rawValue)); e.put("phase", .string(r.phase.rawValue))
            if r.statusCode >= 0 { e.put("status_code", .long(Int64(r.statusCode))) }
            e.put("ui_visible", .bool(r.visible)); e.put("recording", .bool(r.recording))
            if r.statusAgeMs >= 0 { e.put("status_age_ms", .long(r.statusAgeMs)) }
            if r.frameAgeMs >= 0 { e.put("frame_age_ms", .long(r.frameAgeMs)) }
            events.append(.map(e))
        }
        m.put("events", .list(events))
        tree.put("connection_log", .map(m))
        return self
    }

    /// The always-on command log (CommandLog: enums, catalogue keys, bounded numbers and checked versions).
    @discardableResult
    public func commands(_ records: [CommandLog.Record]?, loaded: Bool, healthy: Bool) -> Self {
        var m = DiagnosticsMap()
        m.put("loaded", .bool(loaded)); m.put("storage_healthy", .bool(healthy))
        var events: [DiagnosticsValue] = []
        for record in records ?? [] {
            var e = DiagnosticsMap()
            e.put("wall_ms", .long(record.wallMs))
            switch record {
            case .session(let s):
                e.put("type", .string("session")); e.put("app_version", .string(s.appVersion))
                e.put("model_id", .string(s.modelId.isEmpty ? "unknown" : s.modelId)); e.put("layer", .string(s.layer.rawValue.lowercased()))
                if !s.meter.isEmpty { e.put("meter_firmware", .string(s.meter)); outside.insert(s.meter) }
                if !s.controller.isEmpty { e.put("controller_firmware", .string(s.controller)); outside.insert(s.controller) }
                outside.insert(s.modelId)
                e.put("simulated", .bool(s.simulated))
            case .command(let c):
                e.put("type", .string("command")); e.put("kind", .string(c.kind.rawValue.lowercased()))
                if let o = c.origin { e.put("origin", .string(o.rawValue.lowercased())) }
                e.put("key", .string(c.key))
                if let v = c.value { e.put("value", .long(Int64(v))) }
                e.put("outcome", .string(c.outcome.rawValue.lowercased()))
                if c.code >= 0 { e.put("code", .long(Int64(c.code))) }
                if let r = c.reason { e.put("reason", .string(r.rawValue.lowercased())) }
                if let r = c.read { e.put("read", .long(Int64(r))) }
                if c.elapsedMs >= 0 { e.put("elapsed_ms", .long(c.elapsedMs)) }
                // charge_start and clock_sync: the local seconds sent on the wire, and the UTC instant they stand for.
                if let t = c.time { e.put("wire_time_s", .long(t)) }
                if let t = c.time, let o = c.offset { e.put("utc_s", .long(t - Int64(o))) }
            }
            events.append(.map(e))
        }
        m.put("events", .list(events))
        tree.put("command_log", .map(m))
        return self
    }

    static let SCHEDULE_MODES = ["none", "manual", "done_by"], ALERTS = ["none", "pending", "shown"]

    /// The selected scooter's charging schedule record: times, the wire start and clock offset sent, battery percentages,
    /// enums and the last Scheduled charging test. nil when no scooter is selected.
    @discardableResult
    public func chargeSchedule(_ d: ChargeScheduleController.Diagnostics?) -> Self {
        guard let d else { tree.put("charge_schedule", .null); return self }
        var m = DiagnosticsMap()
        m.put("mode", .string(Self.SCHEDULE_MODES[d.mode]))
        if d.armedWallMs > 0 { m.put("armed_wall_ms", .long(d.armedWallMs)) }
        if d.startWallMs > 0 { m.put("start_wall_ms", .long(d.startWallMs)) }
        if d.deadlineWallMs > 0 { m.put("deadline_wall_ms", .long(d.deadlineWallMs)) }
        if d.wireStart > 0 { m.put("wire_start", .long(d.wireStart)) }
        if let v = d.clockOffsetSeconds { m.put("clock_offset_s", .long(Int64(v))) }
        if let v = d.armedSoc { m.put("soc_at_arming", .long(Int64(v))) }
        m.put("target", .of(d.target))
        m.put("outcome", .string(d.outcome.rawValue.lowercased()))
        if d.outcome != .none {
            m.put("outcome_wall_ms", .long(d.outcomeWallMs)); m.put("outcome_mode", .string(Self.SCHEDULE_MODES[d.outcomeMode]))
            if d.outcomeStartWallMs > 0 { m.put("outcome_start_wall_ms", .long(d.outcomeStartWallMs)) }
            if let v = d.outcomeArmedSoc { m.put("outcome_soc_at_arming", .long(Int64(v))) }
            if let v = d.outcomeSoc { m.put("outcome_soc", .long(Int64(v))) }
            if let v = d.outcomeEnabled { m.put("outcome_enabled", .long(Int64(v))) }
            if let v = d.outcomeWireStart { m.put("outcome_wire_start", .long(v)) }
        }
        m.put("alert", .string(Self.ALERTS[d.alert]))
        if d.testOutcome != .none {
            var t = DiagnosticsMap()
            t.put("wall_ms", .long(d.testWallMs)); t.put("start_wall_ms", .long(d.testStartWallMs)); t.put("outcome", .string(d.testOutcome.rawValue.lowercased()))
            if let v = d.testOffsetSeconds { t.put("offset_s", .long(Int64(v))) }
            t.put("paused", .bool(d.testPaused))
            if let v = d.testScheduleOff { t.put("schedule_off", .long(Int64(v))) }
            m.put("test", .map(t))
        }
        if let wall = d.readWallMs {
            var r = DiagnosticsMap()
            r.put("wall_ms", .long(wall))
            if let v = d.readEnabled { r.put("enabled", .long(Int64(v))) }
            if let v = d.readWireStart { r.put("wire_start", .long(v)) }
            m.put("readback", .map(r))
        }
        tree.put("charge_schedule", .map(m))
        return self
    }

    /// The selected scooter's charging evidence: ended intentions and tests, the charging timeline, dense windows,
    /// schedule operations and changes Volt did not make. Numbers and enum names only; every wall time is milliseconds
    /// after base_wall_ms.
    @discardableResult
    public func evidence(_ snapshot: ChargeEvidence.Snapshot?) -> Self {
        guard let snapshot else { tree.put("charge_evidence", .null); return self }
        typealias E = ChargeEvidence
        let b = snapshot.book
        var base = Int64.max
        let intentions = b.intentions + (b.open.map { [$0] } ?? [])
        for r in intentions { base = Self.min(base, r[E.I_ARMED], r[E.I_START]) }
        for r in b.tests { base = Self.min(base, r[E.X_WALL]) }
        for r in b.timeline { base = Self.min(base, r[E.T_WALL]) }
        for r in b.operations { base = Self.min(base, r[E.O_WALL]) }
        for r in b.changes { base = Self.min(base, r[E.C_OLD_WALL], r[E.C_WALL]) }
        for w in b.windowSamples { for r in w { base = Self.min(base, r[E.D_WALL]) } }
        for r in b.windows { base = Self.min(base, r[E.W_ANCHOR_WALL]) }
        if base == Int64.max { base = 0 }
        let at = base
        func rel(_ wall: Int64) -> DiagnosticsValue { wall == E.NONE || wall <= 0 ? .null : .long(wall - at) }
        func num(_ v: Int64) -> DiagnosticsValue { v == E.NONE ? .null : .long(v) }
        func mode(_ v: Int64) -> DiagnosticsValue { v >= 0 && v <= 2 ? .string(Self.SCHEDULE_MODES[Int(v)]) : .null }
        func name(_ names: [String], _ ordinal: Int64) -> DiagnosticsValue {
            ordinal == E.NONE ? .null : ordinal >= 0 && ordinal < Int64(names.count) ? .string(names[Int(ordinal)].lowercased()) : .string("unknown")
        }
        let outcomes = ChargeScheduleController.Outcome.allCases.map(\.rawValue)
        let testOutcomes = ChargeScheduleTest.Outcome.allCases.map(\.rawValue)
        let interruptions = ChargeScheduleController.Interruption.allCases.map(\.rawValue)
        func end(_ v: Int64) -> DiagnosticsValue { v == E.END_OPEN ? .string("open") : v == E.END_REPLACED ? .string("replaced") : name(outcomes, v) }

        var m = DiagnosticsMap()
        m.put("loaded", .bool(snapshot.loaded)); m.put("storage_healthy", .bool(b.healthy)); m.put("base_wall_ms", .long(at))
        m.put("moment_window_ms", .long(E.MOMENT_MS)); m.put("reading_max_age_ms", .long(E.READING_MAX_AGE_MS))
        var rows: [DiagnosticsValue] = intentions.map { r in
            .list([mode(r[E.I_MODE]), rel(r[E.I_ARMED]), rel(r[E.I_START]), rel(r[E.I_DEADLINE]), num(r[E.I_WIRE]), num(r[E.I_OFFSET]),
                   num(r[E.I_TARGET]), num(r[E.I_STARTED]), end(r[E.I_END]), rel(r[E.I_END_WALL]), mode(r[E.I_END_MODE]),
                   num(r[E.I_ARMED_READ]), num(r[E.I_ARMED_SOC]), num(r[E.I_LOCK_ARMED]), num(r[E.I_START_READ]), num(r[E.I_LOCK_START]),
                   num(r[E.I_END_READ]), num(r[E.I_END_SOC]), num(r[E.I_END_ENABLED]), num(r[E.I_END_WIRE]), num(r[E.I_LOCK_END]),
                   rel(r[E.I_CHANGED]), mode(r[E.I_CHANGED_MODE]), rel(r[E.I_CHANGED_DEADLINE]), num(r[E.I_CHANGED_TARGET])])
        }
        m.put("intentions", Self.table(rows, ["mode", "armed_ms", "start_ms", "deadline_ms", "wire_start", "clock_offset_s", "target", "started",
                                              "end", "end_ms", "end_mode", "arming_sample_after_ms", "soc_at_arming", "locked_at_arming",
                                              "start_sample_after_ms", "locked_at_start", "end_sample_after_ms", "end_soc", "end_schedule_on",
                                              "end_wire_start", "locked_at_end", "changed_ms", "changed_mode", "changed_deadline_ms", "changed_target"]))
        rows = b.tests.map { r in
            .list([rel(r[E.X_WALL]), rel(r[E.X_START]), name(testOutcomes, r[E.X_OUTCOME]), num(r[E.X_OFFSET]), num(r[E.X_PAUSED]),
                   num(r[E.X_OFF]), name(interruptions, r[E.X_WHY])])
        }
        m.put("schedule_tests", Self.table(rows, ["wall_ms", "start_ms", "outcome", "resume_minus_start_s", "paused", "schedule_off", "interrupted_by"]))
        let kinds = ["CHANGE", "FIRST", "LAST", "LAST_SAVED"]
        rows = b.timeline.map { r in
            .list([name(kinds, r[E.T_KIND]), rel(r[E.T_WALL]), num(r[E.T_ELAPSED]), num(r[E.T_CHARGING]), num(r[E.T_SOC]), num(r[E.T_MV]),
                   num(r[E.T_MA]), num(r[E.T_W]), num(r[E.T_TEMP]), num(r[E.T_ENABLED]), num(r[E.T_WIRE]), num(r[E.T_LOCK]), num(r[E.T_VISIBLE]),
                   num(r[E.T_SKIPPED])])
        }
        m.put("charging_timeline", Self.table(rows, ["kind", "wall_ms", "elapsed_ms", "charging", "soc", "voltage_mv", "current_ma", "power_w",
                                                     "temperature_c", "schedule_on", "wire_start", "locked", "in_sight", "skipped_changes"]))
        var windows: [DiagnosticsValue] = []
        let windowKinds = ["START", "TEST_END"]
        for i in 0..<Swift.min(b.windows.count, b.windowSamples.count) {
            let w = b.windows[i]
            let samples: [DiagnosticsValue] = b.windowSamples[i].map { r in
                .list([rel(r[E.D_WALL]), num(r[E.D_ELAPSED]), num(r[E.D_CHARGING]), num(r[E.D_SOC]), num(r[E.D_MV]), num(r[E.D_MA]),
                       num(r[E.D_W]), num(r[E.D_ENABLED]), num(r[E.D_LOCK])])
            }
            var window = DiagnosticsMap()
            window.put("kind", name(windowKinds, w[E.W_KIND])); window.put("anchor_ms", rel(w[E.W_ANCHOR_WALL]))
            window.put("columns", .list(["wall_ms", "elapsed_ms", "charging", "soc", "voltage_mv", "current_ma", "power_w", "schedule_on", "locked"].map { .string($0) }))
            window.put("rows", .list(samples))
            windows.append(.map(window))
        }
        m.put("dense_windows", .list(windows))
        let ops = ChargeScheduleController.Op.allCases.map(\.rawValue), results = ChargeScheduleController.Result.allCases.map(\.rawValue)
        rows = b.operations.map { r in
            .list([rel(r[E.O_WALL]), num(r[E.O_ELAPSED]), name(ops, r[E.O_OP]), name(results, r[E.O_RESULT]), name(interruptions, r[E.O_WHY]),
                   num(r[E.O_DURATION]), rel(r[E.O_TEST_WALL]), name(testOutcomes, r[E.O_TEST_OUTCOME])])
        }
        m.put("schedule_operations", Self.table(rows, ["wall_ms", "elapsed_ms", "op", "result", "interrupted_by", "duration_ms", "test_ms", "test_outcome"]))
        let watched = ["TIMED_CHARGING", "CHARGE_START", "LOCK", "CHARGE_LIMIT"]
        rows = b.changes.map { r in
            .list([rel(r[E.C_WALL]), num(r[E.C_ELAPSED]), name(watched, r[E.C_KEY]), num(r[E.C_OLD]), num(r[E.C_NEW]), rel(r[E.C_OLD_WALL]),
                   num(r[E.C_ACROSS])])
        }
        m.put("changes_not_by_volt", Self.table(rows, ["wall_ms", "elapsed_ms", "reading", "from", "to", "from_ms", "across_disconnect"]))
        tree.put("charge_evidence", .map(m))
        return self
    }

    /// Lines per Preview block.
    public static let PREVIEW_LINES = 40
    /// The file in blocks of PREVIEW_LINES lines; joined with "\n" the blocks are the file exactly.
    public static func previewBlocks(_ file: String?) -> [String] {
        guard let file else { return [] }
        var blocks: [String] = []
        var current: [Substring] = []
        let lines = file.split(separator: "\n", omittingEmptySubsequences: false)
        for (i, line) in lines.enumerated() {
            current.append(line)
            if current.count == PREVIEW_LINES && i < lines.count - 1 { blocks.append(current.joined(separator: "\n")); current = [] }
        }
        blocks.append(current.joined(separator: "\n"))
        return blocks
    }

    static func min(_ base: Int64, _ walls: Int64...) -> Int64 {
        var b = base
        for w in walls where w != ChargeEvidence.NONE && w > 0 && w < b { b = w }
        return b
    }
    static func table(_ rows: [DiagnosticsValue], _ columns: [String]) -> DiagnosticsValue {
        var t = DiagnosticsMap()
        t.put("columns", .list(columns.map { .string($0) })); t.put("rows", .list(rows))
        return .map(t)
    }

    /// The current readings, as Data › Diagnostics exports them, less what identifies a scooter or is raw bytes
    /// (WITHHELD), and less any value that is not short printable text without a long hex run.
    @discardableResult
    public func readings(_ metrics: [Metric]?, nowElapsedMs: Int64) -> Self {
        var out: [DiagnosticsValue] = []
        for metric in metrics ?? [] {
            guard let value = metric.value, !Self.WITHHELD.contains(metric.key), Self.reading(metric.key, value) else { continue }
            var r = DiagnosticsMap()
            r.put("group", .string(metric.group)); r.put("key", .string(metric.key)); r.put("value", .string(value)); outside.insert(value)
            if metric.updatedMs >= 0 { r.put("age_ms", .long(Swift.max(0, nowElapsedMs - metric.updatedMs))) }
            if metric.sourceCmd >= 0 { r.put("source", .string(String(format: "0x%02X", metric.sourceCmd & 255))) }
            out.append(.map(r))
        }
        tree.put("readings", .list(out))
        return self
    }

    // ---- Part 2: app and phone state, settings, recordings, storage, the last crash, clock changes, drive modes and the
    // power sign. Every section is built inside a guard: a source that fails leaves its section null, never the file.

    /// How Volt was installed, as a class. The iPhone: "app_store", "testflight" or "development" (Xcode or another
    /// developer install), from the build's receipt; nothing else about the device.
    public static func installSource(_ installer: String?) -> String {
        guard let installer, !installer.isEmpty else { return "none" }
        switch installer {
        case "app_store", "testflight", "development": return installer
        default: return "other"
        }
    }

    /// Volt's build number and how it was installed.
    @discardableResult
    public func app(versionCode: Int64, installer: String?) -> Self {
        section("app") {
            var m = DiagnosticsMap()
            m.put("version_code", versionCode > 0 ? .long(versionCode) : .null)
            m.put("install_source", .string(Self.installSource(installer)))
            return .map(m)
        }
        return self
    }

    /// The phone's state that support needs, as iOS reports it when the report is built. A nil field: iOS doesn't say
    /// (Android's standby bucket and battery optimisation have no iPhone counterpart and stay null).
    public struct Device {
        public var phoneLocale: String?, appLocale: String?
        public var fontScale: Float?
        public var dark: Bool?
        public var widthPt: Int?, heightPt: Int?, scale: Int?
        public var lowPowerMode: Bool?, backgroundRefreshAvailable: Bool?, notificationsEnabled: Bool?, bluetoothEnabled: Bool?
        /// Granted by short name (PERMISSIONS only).
        public var permissions: [String: Bool] = [:]
        public init() {}
    }
    /// The permissions the file reports, by short name.
    public static let PERMISSIONS = ["bluetooth", "location_when_in_use", "location_always", "motion", "notifications"]
    static let LOCALE = "[A-Za-z]{2,8}(-[A-Za-z0-9]{1,8}){0,4}"

    @discardableResult
    public func phoneState(_ d: Device?) -> Self {
        section("phone_state") {
            guard let d else { return .null }
            var m = DiagnosticsMap()
            m.put("phone_locale", .of(Self.pattern(d.phoneLocale, Self.LOCALE)))
            m.put("app_locale", .of(Self.pattern(d.appLocale, Self.LOCALE)))
            m.put("font_scale_percent", d.fontScale.flatMap { $0.isFinite ? .long(Int64(($0 * 100).rounded())) : nil } ?? .null)
            m.put("night_mode", d.dark.map { .string($0 ? "yes" : "no") } ?? .null)
            var screen = DiagnosticsMap()
            screen.put("width_pt", Self.small(d.widthPt)); screen.put("height_pt", Self.small(d.heightPt)); screen.put("scale", Self.small(d.scale))
            screen.put("width_class", d.widthPt.flatMap { $0 > 0 ? .string($0 < 600 ? "compact" : $0 < 840 ? "medium" : "expanded") : nil } ?? .null)
            m.put("screen", .map(screen))
            m.put("low_power_mode", .of(d.lowPowerMode))
            m.put("background_refresh_available", .of(d.backgroundRefreshAvailable))
            m.put("notifications_enabled", .of(d.notificationsEnabled))
            var permissions = DiagnosticsMap()
            for p in Self.PERMISSIONS { permissions.put(p, .of(d.permissions[p])) }
            m.put("permissions", .map(permissions))
            m.put("bluetooth_enabled", .of(d.bluetoothEnabled))
            return .map(m)
        }
        return self
    }
    static func small(_ v: Int?) -> DiagnosticsValue { guard let v, v >= 0, v <= 100_000 else { return .null }; return .long(Int64(v)) }

    /// The allow-listed settings (DiagnosticsSettings); the selected scooter's under their own names, never its id.
    @discardableResult
    public func settings(_ stored: [String: Any]?, profileId: String?) -> Self {
        section("settings") {
            let m = DiagnosticsSettings.section(stored, profileId: profileId)
            Self.strings(.map(m), into: &outside)
            return .map(m)
        }
        return self
    }

    /// The saved scooters' count and the selected scooter's setup facts. Only booleans, the role, KeyRoute's words and
    /// digits come out: never the key, address or serial, the profile's name or id, or the made key's record itself.
    public struct ScooterSetup {
        public var saved = 0
        public var selected = false
        public var keyRoute: String?, madeRecord: String?
        /// 0 owner, 1 shared user.
        public var role = 0
        public var keySaved = false, addressSaved = false, serialSaved = false
        public var advertisedPid: String?
        public init() {}
    }

    @discardableResult
    public func scooterSetup(_ s: ScooterSetup?) -> Self {
        section("scooter_setup") {
            guard let s else { return .null }
            var m = DiagnosticsMap()
            m.put("saved_scooters", .long(Int64(Swift.max(0, s.saved))))
            if !s.selected { m.put("selected", .null); return .map(m) }
            var p = DiagnosticsMap()
            p.put("key_route", .string(KeyRoute.reported(s.keyRoute, s.madeRecord)))
            p.put("made_key", .string(KeyRoute.madeKey(s.keyRoute, s.madeRecord, s.addressSaved)))
            p.put("role", .string(s.role == 0 ? "owner" : s.role == 1 ? "shared" : "unknown"))
            p.put("key_saved", .bool(s.keySaved))
            p.put("address_saved", .bool(s.addressSaved))
            p.put("serial_saved", .bool(s.serialSaved))
            let pid = s.advertisedPid.flatMap { JavaRegex.matches($0, "[0-9]{1,5}") ? $0 : nil }
            if let pid { outside.insert(pid) }
            p.put("advertised_model_id", .of(pid))
            m.put("selected", .map(p))
            return .map(m)
        }
        return self
    }

    /// Where the recordings live and what the recorders hold now. Folders may be nil (not opened).
    public struct Recordings {
        public var rideFolder: URL?, phoneRideFolder: URL?, chargeFolder: URL?
        /// The ride summaries in memory, newest first; nil when none are loaded (nothing is read to get them).
        public var rides: [RideStore.Summary]?
        public var rideActive = false, chargeActive = false
        public var chargeActiveSamples: Int64 = -1
        public var nowWallMs: Int64 = 0
        public init() {}
    }
    static let RIDE_JOURNAL = "[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}\\.csv"
    static let PHONE_RIDE = "-phone.csv"
    public static let CHARGE_HEAD_BYTES = 512, CHARGE_TAIL_BYTES = 4096

    /// Counts, sizes and ages of the ride and charge recordings, and the newest ride's and charge's length, samples and
    /// end. Never a route, a coordinate, a label, a note, a scooter id or a file name.
    @discardableResult
    public func recordings(_ r: Recordings?) -> Self {
        section("recordings") {
            guard let r else { return .null }
            var m = DiagnosticsMap()
            var rideTimes: [String: (Int64, Int64)] = [:]
            for s in r.rides ?? [] where s.startWallMs > 0 { rideTimes[s.id] = (s.startWallMs, Swift.max(s.startWallMs, s.endWallMs)) }
            if var rides = Self.folder(r.rideFolder, { JavaRegex.matches($0, Self.RIDE_JOURNAL) }) {
                let times = r.rides.map { list in list.compactMap { rideTimes[$0.id] } }
                Self.ages(&rides, times, r.nowWallMs)
                rides.put("recording_now", .bool(r.rideActive))
                rides.put("summaries_in_memory", .bool(r.rides != nil))
                // The rider's last ride: never the iPhone's simulated one (RideStore.simulationScooterId; council #1028 r2).
                let last = r.rides?.first { !$0.active && !RideStore.simulated($0.scooterId) }
                rides.put("last", last.map { .map(Self.lastRide($0)) } ?? .null)
                m.put("rides", .map(rides))
            } else { m.put("rides", .null) }
            if var phone = Self.folder(r.phoneRideFolder, { $0.hasSuffix(Self.PHONE_RIDE) }) {
                var times: [(Int64, Int64)]?
                if r.rides != nil, let names = Self.files(r.phoneRideFolder) {
                    times = names.compactMap { name in name.hasSuffix(Self.PHONE_RIDE) ? rideTimes[String(name.dropLast(Self.PHONE_RIDE.count))] : nil }
                }
                Self.ages(&phone, times, r.nowWallMs)
                m.put("phone_rides", .map(phone))
            } else { m.put("phone_rides", .null) }
            if var charges = Self.folder(r.chargeFolder, { $0.hasSuffix(".csv") || $0.hasSuffix(".active") }) {
                var times: [(Int64, Int64)] = []
                for name in Self.files(r.chargeFolder) ?? [] where name.hasSuffix(".csv") || name.hasSuffix(".active") {
                    let start = Self.chargeStart(r.chargeFolder!.appendingPathComponent(name))
                    if start > 0 { times.append((start, start)) }
                }
                Self.ages(&charges, times, r.nowWallMs)
                charges.put("recording_now", .bool(r.chargeActive))
                if r.chargeActive && r.chargeActiveSamples >= 0 { charges.put("recording_samples", .long(r.chargeActiveSamples)) }
                charges.put("last", Self.lastCharge(r.chargeFolder).map { .map($0) } ?? .null)
                m.put("charges", .map(charges))
            } else { m.put("charges", .null) }
            return .map(m)
        }
        return self
    }

    /// A folder's regular files' names; nil when it can't be listed.
    static func files(_ dir: URL?) -> [String]? {
        guard let dir, let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) else { return nil }
        return items.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }.map(\.lastPathComponent)
    }
    /// A folder's matching files: count and bytes; nil when it can't be listed.
    static func folder(_ dir: URL?, _ counted: (String) -> Bool) -> DiagnosticsMap? {
        guard let dir, let names = files(dir) else { return nil }
        var count: Int64 = 0, bytes: Int64 = 0, all: Int64 = 0
        for name in names {
            let length = Swift.max(0, (try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(name).path)[.size] as? Int64) ?? 0)
            all += length
            guard counted(name) else { continue }
            count += 1; bytes += length
        }
        var m = DiagnosticsMap()
        m.put("count", .long(count)); m.put("bytes", .long(bytes)); m.put("folder_bytes", .long(all))
        return m
    }
    /// The newest recording's age (from its end) and the oldest's (from its start); null when unknown.
    static func ages(_ m: inout DiagnosticsMap, _ times: [(Int64, Int64)]?, _ now: Int64) {
        var newest = Int64.min, oldest = Int64.max
        for t in times ?? [] { newest = Swift.max(newest, t.1); oldest = Swift.min(oldest, t.0) }
        m.put("newest_age_s", newest == Int64.min ? .null : .long(Swift.max(0, now - newest) / 1000))
        m.put("oldest_age_s", oldest == Int64.max ? .null : .long(Swift.max(0, now - oldest) / 1000))
    }
    static func lastRide(_ s: RideStore.Summary) -> DiagnosticsMap {
        var m = DiagnosticsMap()
        m.put("duration_s", .long(Swift.max(0, s.elapsedMs) / 1000))
        m.put("samples", .long(Swift.max(0, s.sampleCount)))
        m.put("gaps", .long(Swift.max(0, s.gapCount)))
        m.put("clock_discontinuities", .long(Swift.max(0, s.clockDiscontinuities)))
        m.put("end", .string(rideEnd(s.stopReason)))
        m.put("recovered", .bool(s.recovered))
        m.put("direction_confirmed", .bool(s.directionConfirmed))
        return m
    }
    /// A ride's end as a fixed token.
    public static func rideEnd(_ reason: String?) -> String {
        guard let reason else { return "recording" }
        if reason.isEmpty { return "rider" }
        if reason == RideStore.stopAutoNoMotion { return "automatic_no_motion" }
        if reason == RideStore.stopCharging { return "automatic_charging" }
        if reason == RideStore.stopAutoParked || reason.hasPrefix(RideStore.stopAutoParked + ";") { return "auto_parked_disconnect" }
        if reason == RideStore.stopAutoQuiet || reason.hasPrefix(RideStore.stopAutoQuiet + ";") { return "auto_quiet_disconnect" }
        return "other"
    }
    /// A charge recording's start (its first line's wall time), from its first CHARGE_HEAD_BYTES only (of its text when
    /// compressed); -1 when unreadable.
    static func chargeStart(_ f: URL) -> Int64 {
        guard let head = ChargeGzip.head(f, count: CHARGE_HEAD_BYTES) else { return -1 }
        let first = String(decoding: head, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).first ?? ""
        let parts = first.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        return parts.count == 5 && JavaRegex.matches(parts[3], "[0-9]{1,15}") ? Int64(parts[3]) ?? -1 : -1
    }
    /// A charge recording's last CHARGE_TAIL_BYTES of text: read through (and checked) for a compressed one; for a plain
    /// one, only when ChargeSessionStore.Session.parse reads it (a plain journal cut mid-sample is no recording, #788 r1
    /// P3), which also bounds it (parse refuses past MAX_FILE_BYTES), and its last line is complete: the recorder ends
    /// every line with a newline, and parse still reads a sample cut just after its last comma (an empty optional field),
    /// #788 r2 P3. Nil when unreadable.
    static func chargeTail(_ f: URL) -> [UInt8]? {
        guard let handle = try? FileHandle(forReadingFrom: f) else { return nil }
        defer { try? handle.close() }
        guard let magic = try? handle.read(upToCount: 2) ?? Data() else { return nil }
        if ChargeGzip.compressed(magic) {
            guard let data = try? Data(contentsOf: f), let text = ChargeGzip.open(data) else { return nil }
            return Array(text.suffix(CHARGE_TAIL_BYTES))
        }
        guard let length = try? handle.seekToEnd(), length <= UInt64(ChargeSessionStore.MAX_FILE_BYTES + 1024),
              (try? handle.seek(toOffset: 0)) != nil, let plain = try? handle.readToEnd() ?? Data(),
              plain.last == 0x0A, ChargeSessionStore.Session.parse(plain) != nil else { return nil }
        return Array(plain.suffix(CHARGE_TAIL_BYTES))
    }
    /// The newest finished charge recording's length and end, from its first line and its last few kilobytes only. A
    /// newest one whose end can't be read (a compressed file cut short after its start, a plain one cut mid-sample)
    /// gives way to the next newest, so one damaged file never hides the last readable charge.
    static func lastCharge(_ dir: URL?) -> DiagnosticsMap? {
        guard let dir, let names = files(dir) else { return nil }
        // Newest start first; among equal starts, the listing's order (the first one wins, as Android's strict >).
        var candidates: [ChargeCandidate] = []
        for (index, name) in names.enumerated() where name.hasSuffix(".csv") {
            let file: URL = dir.appendingPathComponent(name)
            candidates.append(ChargeCandidate(index: index, file: file, start: chargeStart(file)))
        }
        candidates.sort(by: ChargeCandidate.newerFirst)
        // Each candidate's tail is read once, newest first, until one reads.
        var found: (candidate: ChargeCandidate, end: [UInt8])?
        for candidate in candidates {
            guard let end: [UInt8] = chargeTail(candidate.file) else { continue }
            found = (candidate: candidate, end: end)
            break
        }
        guard let found else { return nil }
        let newest: URL = found.candidate.file
        let newestStart: Int64 = found.candidate.start
        let end: [UInt8] = found.end
        let length = (try? FileManager.default.attributesOfItem(atPath: newest.path)[.size] as? Int64) ?? 0
        let tail = String(decoding: end, as: UTF8.self)
        var stop: String?
        var lastWall: Int64 = -1
        for line in tail.split(separator: "\n").reversed() {
            let p = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            if stop == nil && p.count == 2 && p[0] == "end" { stop = chargeStop(p[1]) }
            else if p.count > 2 && (p[0] == "s" || p[0] == "p" && p.count == 4) && JavaRegex.matches(p[1], "[0-9]{1,15}") {
                lastWall = Swift.max(lastWall, Int64(p[1]) ?? -1)
                if p[0] == "s" { break }
            }
        }
        var m = DiagnosticsMap()
        m.put("duration_s", newestStart > 0 && lastWall >= newestStart ? .long((lastWall - newestStart) / 1000) : .null)
        m.put("end", .string(stop ?? "unknown"))
        m.put("bytes", .long(length))
        return m
    }
    /// A charge recording lastCharge may report: its place in the listing and the start its first line holds.
    struct ChargeCandidate {
        let index: Int
        let file: URL
        let start: Int64
        static func newerFirst(_ a: ChargeCandidate, _ b: ChargeCandidate) -> Bool {
            if a.start != b.start { return a.start > b.start }
            return a.index < b.index
        }
    }
    static func chargeStop(_ name: String) -> String {
        ChargeSessionStore.Stop.allCases.first { $0.rawValue == name }.map { $0.rawValue.lowercased() } ?? "other"
    }

    /// Free space as a class, and whether the recorders' storage is open and its last write worked.
    @discardableResult
    public func storage(freeBytes: Int64?, rideStoreOpen: Bool?, rideWriteFailed: Bool?, chargeStoreOpen: Bool?) -> Self {
        section("storage") {
            var m = DiagnosticsMap()
            m.put("free_space", freeBytes.flatMap { $0 < 0 ? nil : .string(Self.freeClass($0)) } ?? .null)
            m.put("ride_store_open", .of(rideStoreOpen))
            m.put("ride_last_write_failed", .of(rideWriteFailed))
            m.put("charge_store_open", .of(chargeStoreOpen))
            return .map(m)
        }
        return self
    }
    public static func freeClass(_ bytes: Int64) -> String {
        let mb: Int64 = 1024 * 1024
        return bytes < 100 * mb ? "under_100_mb" : bytes < 1024 * mb ? "under_1_gb" : bytes < 10 * 1024 * mb ? "under_10_gb" : "10_gb_or_more"
    }

    /// The last crash Volt recorded (CrashRecord): names and Volt's own frames only; null when there is none.
    @discardableResult
    public func crash(_ c: CrashRecord?) -> Self {
        section("last_crash") {
            guard let c else { return .null }
            var m = DiagnosticsMap()
            m.put("wall_ms", .long(c.wallMs))
            m.put("app_version", .string(c.appVersion))
            m.put("chain", .list(c.chain.map { t in
                var e = DiagnosticsMap()
                e.put("exception", .string(t.exception))
                e.put("volt_frames", .list(t.frames.map { .string($0) }))
                e.put("other_frames", .long(Int64(t.otherFrames)))
                return .map(e)
            }))
            return .map(m)
        }
        return self
    }

    /// A wall clock step against the monotonic clock bigger than this between two connection events is a clock change.
    public static let CLOCK_JUMP_MS: Int64 = 2_000
    public static let MAX_CLOCK_CHANGES = 30

    /// Clock changes seen in the connection log, and phone restarts.
    @discardableResult
    public func clockChanges(_ records: [ConnectionEventLog.Record]?) -> Self {
        section("clock_changes") {
            var m = DiagnosticsMap()
            m.put("threshold_ms", .long(Self.CLOCK_JUMP_MS))
            var changes: [DiagnosticsValue] = []
            var restarts: Int64 = 0, compared: Int64 = 0, left: Int64 = 0
            var previous: ConnectionEventLog.Record?
            for r in records ?? [] {
                if let p = previous {
                    compared += 1
                    if r.elapsedMs < p.elapsedMs || r.elapsedMs < r.wallMs - p.wallMs { restarts += 1 }
                    else {
                        let jump = (r.wallMs - p.wallMs) - (r.elapsedMs - p.elapsedMs)
                        if abs(jump) > Self.CLOCK_JUMP_MS {
                            if changes.count < Self.MAX_CLOCK_CHANGES {
                                var c = DiagnosticsMap(); c.put("wall_ms", .long(r.wallMs)); c.put("jump_ms", .long(jump)); changes.append(.map(c))
                            } else { left += 1 }
                        }
                    }
                }
                previous = r
            }
            m.put("events_compared", .long(compared))
            m.put("changes", .list(changes))
            if left > 0 { m.put("changes_left_out", .long(left)) }
            m.put("phone_restarts", .long(restarts))
            return .map(m)
        }
        return self
    }

    /// This connection's drive modes and the current's direction (DiagnosticsTally), marked when from the simulator.
    @discardableResult
    public func tally(_ t: DiagnosticsTally?, simulated: Bool) -> Self {
        section("power_sign") { guard let t else { return .null }; var m = t.powerSign(); m.put("simulated", .bool(simulated)); return .map(m) }
        section("drive_modes") { guard let t else { return .null }; var m = t.driveModes(); m.put("simulated", .bool(simulated)); return .map(m) }
        return self
    }

    /// This connection's live frames (per push: count and the last one's age; whether Volt judges the scooter switched
    /// off but answering, and why). Counts and times only.
    @discardableResult
    public func pushFrames(_ frames: DiagnosticsMap?) -> Self {
        section("push_frames") { frames.map { .map($0) } ?? .null }
        return self
    }

    /// Puts a section, or null when building it failed: one bad source never costs the file.
    private func section(_ section: String, _ build: () throws -> DiagnosticsValue) {
        tree.put(section, (try? build()) ?? .null)
    }

    // Telemetry formats temperatures with a degree sign: only that typed numeric value is allowed beyond printable ASCII.
    public static func reading(_ key: String, _ value: String?) -> Bool {
        reading(value) || key == "temperature_c" && value != nil && JavaRegex.matches(value!, "-?[0-9]{1,3} °C")
    }
    public static func reading(_ value: String?) -> Bool {
        guard let value, value.utf16.count <= 80 else { return false }
        for c in value.utf16 where c < 0x20 || c > 0x7e { return false }
        return !JavaRegex.find(value, HEX_RUN) && !JavaRegex.find(value, SERIAL)
    }

    /// The file with only the identities check (no chosen names).
    public func json(identities: [String]?) -> String? { json(identities: identities, names: nil) }

    /// The file, or nil when it would carry a private value: a private shape anywhere (PRIVATE_SHAPES); any of the
    /// identities (saved ids, serials, owner keys, addresses with and without separators) anywhere in the file; or one of
    /// the chosen scooter names in a value. A name that is one of Volt's own words is not looked for. A nil means the
    /// email goes without the file.
    public func json(identities: [String]?, names: [String]?) -> String? {
        let json = capped()
        if Self.privateShape(json) { return nil }
        let upper = json.uppercased()
        for secret in identities ?? [] {
            let s = secret.trimmingCharacters(in: .whitespaces).uppercased()
            if s.count >= Self.MIN_SECRET && upper.contains(s) { return nil }
        }
        if let names, !names.isEmpty {
            var keys = Set<String>()
            var values: [String] = []
            Self.walk(.map(tree), &keys, &values)
            let vocabulary = vocabulary(keys, values)
            for name in names where Self.named(name, values, vocabulary) { return nil }
        }
        return json
    }

    /// Whether this chosen name is in one of the file's values; never when it is short or one of Volt's own words.
    static func named(_ name: String?, _ values: [String], _ vocabulary: Set<String>) -> Bool {
        guard let name else { return false }
        let n = name.trimmingCharacters(in: .whitespaces)
        if n.count < MIN_SECRET || vocabulary.contains(normal(n)) { return false }
        let upper = n.uppercased()
        return values.contains { $0.uppercased().contains(upper) }
    }

    static let TOKEN = "[a-z][a-z0-9_]{0,63}|[A-Z][A-Z0-9_]{0,63}"
    static let FIXED_WORDS = ["simulation", "simulated"]
    /// Telemetry.FIXED_TEXT: the readings' fixed texts.
    static let TELEMETRY_FIXED_TEXT = ["Battery", "Ride", "Settings", "Device", "Diagnostics", "Imperial (0)", "Metric (1)", "None (0)", "Code ",
                                       "Normal (0)", "Abnormal; code ", "Unlocked (0)", "Locked (1)", "No stored trips reported", "Empty response",
                                       "Missing response status", "Empty serial value", "Unknown history format ",
                                       " records (raw bytes available in export)", " (raw)", " km (estimate)", " charges", "OK; data bytes",
                                       "Scooter returned status", "incomplete history record", "invalid", "Year, month, day"]

    private func vocabulary(_ keys: Set<String>, _ values: [String]) -> Set<String> {
        var v = Set<String>()
        for k in keys { Self.words(k, &v) }
        for s in values where !outside.contains(s) && JavaRegex.matches(s, Self.TOKEN) { Self.words(s, &v) }
        for s in Self.TELEMETRY_FIXED_TEXT { Self.words(s, &v) }
        for s in Self.FIXED_WORDS { Self.words(s, &v) }
        for s in ModelRegistry.knownNames() { Self.words(s, &v) }
        return v
    }
    static func words(_ s: String, _ into: inout Set<String>) {
        let n = normal(s)
        guard !n.isEmpty else { return }
        into.insert(n)
        for w in n.split(separator: "_") where !w.isEmpty { into.insert(String(w)) }
    }
    /// Lower case, every run of other characters as one underscore.
    public static func normal(_ s: String?) -> String {
        guard let s else { return "" }
        var out = ""
        var gap = false
        for c in s.lowercased().unicodeScalars {
            if ("a"..."z").contains(c) || ("0"..."9").contains(c) {
                if gap && !out.isEmpty { out += "_" }
                gap = false
                out.unicodeScalars.append(c)
            } else { gap = true }
        }
        return out
    }
    static func walk(_ node: DiagnosticsValue, _ keys: inout Set<String>, _ values: inout [String]) {
        switch node {
        case .map(let m): for (k, v) in m.entries { keys.insert(k); walk(v, &keys, &values) }
        case .list(let l): for o in l { walk(o, &keys, &values) }
        case .string(let s): values.append(s)
        default: break
        }
    }
    static func strings(_ node: DiagnosticsValue, into: inout Set<String>) {
        var keys = Set<String>(), values: [String] = []
        walk(node, &keys, &values)
        into.formUnion(values)
    }

    /// Shapes no part of the file may have, whatever its source: a Bluetooth address, an email address, a coordinate (a
    /// number with five or more decimals; readings carry at most three), or a path into the phone's storage (Android's
    /// shared storage and content URIs; the iPhone's app and user folders). One scan over the whole file.
    static let PRIVATE_SHAPES = "(?i)(?<![0-9a-f])[0-9a-f]{2}([:-])[0-9a-f]{2}(\\1[0-9a-f]{2}){4}(?![0-9a-f])"
        + "|[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)*\\.[A-Za-z]{2,}"
        + "|[0-9]\\.[0-9]{5,}"
        + "|/storage/|/sdcard|/mnt/|/data/user/|/data/data/|content://|file://"
        + "|/var/mobile/|/private/var/|/Users/|/Containers/"
    public static func privateShape(_ file: String?) -> Bool { file.map { JavaRegex.find($0, PRIVATE_SHAPES) } ?? false }

    /// The file's size target in the worst case the logs' own caps allow, and the hard cap enforced here.
    public static let TARGET_BYTES = 512 * 1024, MAX_BYTES = 640 * 1024

    /// The file within MAX_BYTES: over it, the oldest dense samples go first, then the oldest timeline rows, and the file
    /// says how many were left out. Only the charging evidence is ever trimmed.
    private func capped() -> String {
        var json = DiagnosticsJSON.json(tree)
        guard json.utf16.count > Self.MAX_BYTES, var m = tree["charge_evidence"]?.map else { return json }
        var dropped: Int64 = 0
        while json.utf16.count > Self.MAX_BYTES {
            let over = json.utf16.count - Self.MAX_BYTES
            var removed = 0
            var windows = m["dense_windows"]?.list ?? []
            for (i, w) in windows.enumerated() {
                guard var window = w.map, var rows = window["rows"]?.list else { continue }
                while !rows.isEmpty && removed * 60 < over { rows.removeFirst(); removed += 1 }
                window.put("rows", .list(rows)); windows[i] = .map(window)
            }
            m.put("dense_windows", .list(windows))
            if var timeline = m["charging_timeline"]?.map, var rows = timeline["rows"]?.list {
                while removed * 60 < over && !rows.isEmpty { rows.removeFirst(); removed += 1 }
                timeline.put("rows", .list(rows)); m.put("charging_timeline", .map(timeline))
            }
            if removed == 0 { break }
            dropped += Int64(removed)
            m.put("rows_left_out_for_size", .long(dropped))
            tree.put("charge_evidence", .map(m))
            json = DiagnosticsJSON.json(tree)
        }
        return json
    }

    static func pattern(_ v: String?, _ pattern: String) -> String? { v.flatMap { JavaRegex.matches($0, pattern) ? $0 : nil } }
}
