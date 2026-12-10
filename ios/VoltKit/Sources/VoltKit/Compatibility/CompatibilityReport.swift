// A sanitized, model-level compatibility report for review, ported from Volt's src/com/jjricks/volt/CompatibilityReport.java.
// Everything goes through one strict whitelist: each value is typed, bounded and from a fixed vocabulary or pattern, and
// anything that fails is left out. The builder takes no serial, MAC, owner identity, PIN, name, location, ride or
// payload bytes, so none can be written; an imported report is revalidated the same way. A report is evidence for a
// reviewed registry update, never configuration. Experimental controls tries (and any older guided tests) come from the
// device-local journal (Builder.tests); the whitelist checks both tables, as it does in an imported report.
import Foundation

public final class CompatibilityReport: Identifiable {
    public static let FORMAT = "volt-compat-report-v1"
    /// Steps whose step_values entry is set: a rejection's code, or the 0x70 value a readback showed.
    static let VALUED_OUTCOMES: Set<String> = ["rejected", "readback_unchanged", "readback_different"]
    static let TEST_OUTCOMES = ["rejected", "acknowledged_unconfirmed", "readback_unchanged", "readback_different", "setting_confirmed",
                                "restoration_confirmed", "interrupted"]
    static let OBSERVATIONS = ["observed", "not_observed", "not_checked"]
    static let RESTORATIONS = ["confirmed", "outstanding", "declined"]
    static let TRY_RESULTS = ["worked_here", "no_change_seen", "refused", "other_value", "unconfirmed", "not_sent", "interrupted"]
    static let TRY_GROUPS = ["experimental", "help_verify"]
    /// Every key the report may contain, at any depth.
    public static let KEYS: Set<String> = [
        "format", "report_id", "app_version", "registry_version", "simulated", "device", "reads", "passive", "status_length", "fields", "decisions", "tests",
        "pid", "pid_prefix", "pid_source", "pid_digits", "pid_conflict", "region", "region_source", "sku", "firmware", "meter", "controller", "bms", "screen", "uwb",
        "transport", "auth", "layer", "role",
        "cmd", "class", "outcome", "status", "length", "attempts", "first_ms", "late", "seen",
        "offset", "name", "present", "value",
        "feature", "support", "available", "reason", "evidence",
        "variant", "baseline", "target", "packet_evidence", "outcomes", "elapsed_ms", "step_values", "owner_observation", "effect", "restoration",
        "experimental", "group", "result", "kept"]
    /// 0x70 offsets whose value may be reported; 0, 14, 40 and 41 are presence only; 27–30 (time of day) never appear.
    public static func valueOffset(_ o: Int) -> Bool { o >= 1 && o <= 13 || o >= 15 && o <= 26 || o >= 31 && o <= 39 || o == 42 }
    public static func presenceOffset(_ o: Int) -> Bool { o == 0 || o == 14 || o == 40 || o == 41 }
    public static let LAST_OFFSET = 42
    static let AUTH = ["challenge_free", "aes", "aes_extended", "xor", "failed"]
    static let READ_OUTCOMES = ["pending", "read_supported", "rejected", "no_response", "malformed", "empty_reply", "interrupted"]
    /// ModelRegistry.TESTABLE: the guided-test table's features (never PIN, clock, time, speed or bond-dependent values).
    static let TESTABLE = ["display_units", "headlight", "turn_sound", "auto_sensor", "range_algorithm"]

    public let tree: DiagnosticsMap
    /// The journal entry revisions this report included (never written into it), so sharing it can mark them reported.
    public let included: [String]
    private init(_ tree: DiagnosticsMap, _ included: [String] = []) { self.tree = tree; self.included = included }

    // MARK: builder

    public final class Builder {
        private var raw = DiagnosticsMap()
        private var layer = ModelLayer.shared
        private var included: [String] = []

        /// random: a uniform draw below its bound (SecureRandom in the app, seeded in tests).
        public init(appVersion: String, random: (Int) -> Int) {
            raw.put("format", .string(CompatibilityReport.FORMAT))
            var id = ""
            for _ in 0..<16 { id += String(random(16), radix: 16) }
            raw.put("report_id", .string(id))
            raw.put("app_version", .string(appVersion))
            raw.put("registry_version", .long(Int64(ModelRegistry.version)))
        }
        /// authVariant: one of challenge_free, aes, aes_extended, xor, failed (Session.ownerCheckVariant), or nil.
        @discardableResult
        public func device(_ d: DeviceDescriptor?, _ resolution: ModelRegistry.Resolution? = nil, auth: String?, simulated: Bool = false) -> Builder {
            guard let d else { return self }
            let r = resolution ?? ModelRegistry.resolve(d)
            layer = r.layer
            var m = DiagnosticsMap()
            let source = d.pidSource
            if source == .advertised { m.put("pid", .string(d.advertisedPid)) }
            if d.family.utf16.count == 4 { m.put("pid_prefix", .string(d.family)) }
            m.put("pid_source", .string(source.rawValue.lowercased()))
            m.put("pid_digits", .long(Int64(source == .advertised ? d.advertisedPid.utf16.count : source == .serial ? d.serialPid.utf16.count : 0)))
            m.put("pid_conflict", .bool(d.conflict || r.conflict))
            if let region = d.region { m.put("region", .string(region)); m.put("region_source", .string("serial")) }
            m.put("sku", .string(d.sku))
            var fw = DiagnosticsMap()
            for (k, v) in [("meter", d.firmware.meter), ("controller", d.firmware.controller), ("bms", d.firmware.bms),
                           ("screen", d.firmware.screen), ("uwb", d.firmware.uwb)] {
                if let v { fw.put(k, .string(v)) }
            }
            if !fw.isEmpty && d.firmwareThisSession { m.put("firmware", .map(fw)) }
            m.put("transport", .string(d.transport.rawValue.lowercased()))
            m.put("auth", .of(auth))
            m.put("layer", .string(r.layer.rawValue.lowercased()))
            m.put("role", .string(d.role == 0 ? "owner" : "shared"))
            raw.put("device", .map(m))
            if d.simulated || simulated { raw.put("simulated", .bool(true)) }
            return self
        }
        @discardableResult
        public func reads(_ reads: [DiscoveryCoordinator.Read], passive: [DiscoveryCoordinator.Read], startMs: Int64) -> Builder {
            var out: [DiagnosticsValue] = []
            for r in reads {
                var m = DiagnosticsMap()
                m.put("cmd", .string(CompatibilityReport.hex(r.cmd)))
                m.put("class", .string(String(describing: r.cls)))
                m.put("outcome", .string(r.outcome.rawValue.lowercased()))
                if r.status >= 0 { m.put("status", .long(Int64(r.status))); m.put("length", .long(Int64(r.length))) }
                m.put("attempts", .long(Int64(r.attempts)))
                if r.firstMs >= 0 { m.put("first_ms", .long(r.firstMs - startMs)) }
                m.put("late", .bool(r.late))
                out.append(.map(m))
            }
            raw.put("reads", .list(out))
            var seen: [DiagnosticsValue] = []
            for p in passive {
                var m = DiagnosticsMap()
                let s = p.outcome == .READ_SUPPORTED
                m.put("cmd", .string(CompatibilityReport.hex(p.cmd)))
                m.put("seen", .bool(s))
                if s {
                    m.put("length", .long(Int64(p.length)))
                    if p.cmd == 0x91 || p.cmd == 0x92 { m.put("format", .string(p.cmd == 0x91 ? "v0" : "v1")) }
                }
                seen.append(.map(m))
            }
            raw.put("passive", .list(seen))
            return self
        }
        /// Named, whitelisted 0x70 offsets only (call device() first so lighting bytes get the right names).
        @discardableResult
        public func fields(_ s: StatusFields?) -> Builder {
            guard let s, s.accepted else { return self }
            raw.put("status_length", .long(Int64(s.length)))
            var out: [DiagnosticsValue] = []
            for o in 0...CompatibilityReport.LAST_OFFSET where CompatibilityReport.valueOffset(o) || CompatibilityReport.presenceOffset(o) {
                var m = DiagnosticsMap()
                let value = s.u8(o)
                m.put("offset", .long(Int64(o)))
                m.put("name", .of(CompatibilityReport.fieldName(o, layer)))
                m.put("present", .bool(value != nil))
                if let value, CompatibilityReport.valueOffset(o) { m.put("value", .long(Int64(value))) }
                out.append(.map(m))
            }
            raw.put("fields", .list(out))
            return self
        }
        @discardableResult
        public func decisions(_ ds: [CapabilityResolver.Decision]) -> Builder {
            raw.put("decisions", .list(ds.map { d in
                var m = DiagnosticsMap()
                m.put("feature", .string(d.feature))
                m.put("support", .string(d.support.rawValue.lowercased()))
                m.put("available", .bool(d.available))
                m.put("reason", .string(d.reason.rawValue.lowercased()))
                m.put("evidence", .string(d.evidence.rawValue.lowercased()))
                return .map(m)
            }))
            return self
        }
        /// Guided tests from the device-local journal: none, so the table is empty (as Android's with an empty journal).
        @discardableResult
        public func noTests() -> Builder { raw.put("tests", .list([])); return self }
        /// Guided tests and Experimental controls tries from the device-local journal (CompatibilityReport.java:148-172),
        /// semantic values only: feature, group, variant, layer, baseline, target, wire outcomes with times relative to
        /// approval, the owner's observation, the restoration state, the try's result and whether it was kept. No profile,
        /// test ID or wall time is copied; the sanitizer then checks every value as it does an imported report's.
        @discardableResult
        public func tests(_ entries: [TestJournal.Entry]?) -> Builder {
            var out: [DiagnosticsValue] = [], tries: [DiagnosticsValue] = []
            for t in entries ?? [] {
                var m = DiagnosticsMap()
                m.put("feature", .string(t.feature))
                if t.isTry { m.put("group", .string(t.kind == TestJournal.verify ? "help_verify" : "experimental")) }
                m.put("variant", .string(t.variantId))
                if t.isTry && !t.layer.isEmpty { m.put("layer", .string(t.layer)) }
                m.put("baseline", .long(Int64(t.baseline))); m.put("target", .long(Int64(t.target)))
                var outcomes: [DiagnosticsValue] = [], times: [DiagnosticsValue] = [], values: [DiagnosticsValue] = []
                var tokens: [String] = []
                for (i, token) in t.outcomes.enumerated() {
                    guard let o = GuidedTest.Outcome.parse(token), o != .effectObserved else { continue }
                    outcomes.append(.string(o.reportToken)); tokens.append(o.reportToken)
                    times.append(i < t.elapsedMs.count ? .long(t.elapsedMs[i]) : .null)
                    let code = GuidedTest.Outcome.code(token)
                    values.append(code >= 0 ? .long(Int64(code)) : .null)
                }
                if t.isTry { m.put("result", .string(CompatibilityReport.tryResult(tokens))) }
                var packet = DiagnosticsMap()
                packet.put("outcomes", .list(outcomes)); packet.put("elapsed_ms", .list(times)); packet.put("step_values", .list(values))
                m.put("packet_evidence", .map(packet))
                var owner = DiagnosticsMap()
                owner.put("effect", .string(t.effect))
                m.put("owner_observation", .map(owner))
                m.put("restoration", .string(t.restoration))
                if t.isTry { m.put("kept", .bool(t.resolved && t.resolution == "kept")) }
                if t.isTry { tries.append(.map(m)) } else { out.append(.map(m)) }
                included.append(TestJournal.revision(t))
            }
            raw.put("tests", .list(out))
            if !tries.isEmpty { raw.put("experimental", .list(tries)) }
            return self
        }
        /// For tests and the parity file: an already-built raw table (the iPhone builds none itself).
        @discardableResult
        func rawEntry(_ key: String, _ value: DiagnosticsValue) -> Builder { raw.put(key, value); return self }

        public func build() -> CompatibilityReport? { CompatibilityReport.sanitize(raw).map { CompatibilityReport($0, included) } }
    }

    /// A try the scooter read back as set, of a control whose effect only shows while riding: its result says the
    /// scooter accepted the setting, not that it rides differently (energy recovery Off read back as Off yet rode the
    /// same, Dec 2026), so the Try sheet adds that note under Worked here.
    static func acceptedOnly(_ feature: String, _ result: String) -> Bool { feature == "energy_recovery" && result == "worked_here" }

    /// A try's result from its report outcome tokens: its first wire outcome decides.
    static func tryResult(_ outcomes: [String]) -> String {
        guard let first = outcomes.first else { return "interrupted" }
        switch first {
        case "setting_confirmed": return "worked_here"
        case "readback_unchanged": return "no_change_seen"
        case "rejected": return "refused"
        case "readback_different": return "other_value"
        case "acknowledged_unconfirmed": return "unconfirmed"
        // Only Volt's own refusal before sending is "not sent"; an interrupted write may have reached the scooter.
        case "not_sent": return "not_sent"
        default: return "interrupted"
        }
    }
    /// challenge_free, xor, aes_extended or aes, from the 0x30 reply's data length (status byte included) and method byte.
    public static func authVariant(_ dataLength: Int, _ methodByte: Int) -> String { Session.ownerCheckVariant(dataLength: dataLength, methodByte: methodByte) }

    /// Volt's report name for a 0x70 offset. Lighting bytes carry UT5 MAX meanings only on that layer.
    public static func fieldName(_ offset: Int, _ layer: ModelLayer) -> String? {
        let ut5 = layer == .ut5Max
        switch offset {
        case 0: return "binding_status"; case 1: return "driving_mode"; case 2: return "lock_status"; case 3: return "cruise_control"
        case 4: return "tail_light"; case 5: return "energy_recovery"; case 6: return "range_algorithm"; case 7: return "display_units"
        case 8: return "auto_sensor"; case 9: return "tyre_reminder"; case 10: return ut5 ? "ambient_light" : "lighting_byte_10"
        case 11: return "traction_control"; case 12: return "turn_sound"; case 13: return "proximity_key"; case 14: return "night_mode"
        case 15: return "range_algorithm_mode"; case 16: return ut5 ? "eco_light" : "lighting_byte_16"; case 17: return ut5 ? "drive_light" : "lighting_byte_17"
        case 18: return ut5 ? "sport_light" : "lighting_byte_18"; case 19: return "start_speed"; case 20: return "speed_limit"; case 21: return "volume"
        case 22: return "voice_language"; case 23: return "logo_light"; case 24: return "daytime_light"; case 25: return "maximum_speed_setting"
        case 26: return "drive_mode_setting"; case 31: return "charge_limit_percent"; case 32: return "low_power"; case 33: return "timed_charging"
        case 34: return "auto_lock_time"; case 35: return "speed_limit_eligibility"; case 36: return "weather"; case 37: return "slope_assist"
        case 38: return "long_range_mode"; case 39: return "overspeed_control"; case 40: return "osa_flag_unmapped"; case 41: return "unread_41"
        case 42: return "drive_speed_limit"
        default: return nil
        }
    }
    /// Short English copy for a field row (the report's own names): lighting bytes outside the UT5 MAX layer are raw bytes.
    public static func fieldLabel(_ offset: Int, _ layer: ModelLayer) -> String {
        guard let name = fieldName(offset, layer) else { return "" }
        if name.hasPrefix("lighting_byte_") { return "Lighting byte \(offset) (raw)" }
        if offset == 40 { return "OSA flag (unmapped)" }
        if offset == 41 { return "Byte 41 (unread)" }
        let words = name.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    // MARK: output

    public func json() -> String { DiagnosticsJSON.json(tree) }
    public var reportId: String { tree["report_id"]?.string ?? "" }

    /// Human-readable text built only from the sanitized report (English, as Android's: the report goes to the developer).
    public func summary() -> String {
        typealias C = CompatibilityReport
        var s = "Volt compatibility report\n"
        s += "Report \(reportId) · Volt \(C.str(tree["app_version"], "?")) · rules v\(C.text(tree["registry_version"]))\n"
        let simulated = C.isTrue(tree["simulated"])
        if simulated { s += "Simulated scooter (not real evidence)\n" }
        if let d = tree["device"]?.map {
            let pid = C.str(d["pid"], C.str(d["pid_prefix"], "not captured"))
            s += "Model ID \(pid) (\(C.str(d["pid_source"], "none")))"
            if C.isTrue(d["pid_conflict"]) { s += " · Model ID mismatch" }
            s += " · layer \(C.str(d["layer"], "?"))"
            if let region = d["region"], region != .null { s += " · region \(C.text(region))" }
            s += " · SKU \(C.str(d["sku"], "?")) · \(C.str(d["role"], "?"))\n"
            if let fw = d["firmware"]?.map {
                s += "Firmware:" + fw.entries.map { " \($0.0) \(C.text($0.1))" }.joined(separator: ";") + "\n"
            }
            s += "Authentication: " + C.str(d["auth"], simulated ? "not checked (simulated)" : "not recorded").replacingOccurrences(of: "_", with: " ") + "\n"
        }
        if let reads = tree["reads"]?.list, !reads.isEmpty {
            s += "\nReads (packet evidence)\n"
            for o in reads { let r = o.map ?? DiagnosticsMap(); s += "  \(C.text(r["cmd"])) \(C.text(r["class"])): \(C.readText(r))\n" }
        }
        if let passive = tree["passive"]?.list, !passive.isEmpty {
            s += "Reports seen:" + passive.map { o -> String in
                let p = o.map ?? DiagnosticsMap()
                return " \(C.text(p["cmd"]))" + (C.isTrue(p["seen"]) ? " yes (\(C.text(p["length"])) bytes)" : " not seen")
            }.joined(separator: ";") + " (absence is not proof of no support)\n"
        }
        if let decisions = tree["decisions"]?.list, !decisions.isEmpty {
            let available = decisions.filter { C.isTrue($0.map?["available"]) }.count
            s += "\nControls: \(available) available of \(decisions.count)\n"
            for o in decisions {
                let m = o.map ?? DiagnosticsMap()
                let state = C.isTrue(m["available"]) ? "available" : C.str(m["reason"], "unavailable").replacingOccurrences(of: "_", with: " ")
                s += "  \(C.text(m["feature"])): \(state) · \(C.str(m["support"], "?").replacingOccurrences(of: "_", with: " ")) · evidence "
                    + C.str(m["evidence"], "none").replacingOccurrences(of: "_", with: " ") + "\n"
            }
        }
        if let tests = tree["tests"]?.list, !tests.isEmpty {
            s += "\nGuided tests\n"
            for o in tests {
                let t = o.map ?? DiagnosticsMap()
                s += "  \(C.text(t["feature"])) \(C.text(t["baseline"])) → \(C.text(t["target"]))\n"
                let p = t["packet_evidence"]?.map
                s += "    Packet evidence: "
                if let steps = p?["outcomes"]?.list, !steps.isEmpty {
                    let values = p?["step_values"]?.list
                    s += steps.enumerated().map { i, step in
                        C.testText(C.text(step), values.flatMap { i < $0.count ? $0[i] : nil })
                    }.joined(separator: ", ")
                } else { s += "none" }
                s += "\n"
                let effect = C.str(t["owner_observation"]?.map?["effect"], "not_checked")
                s += "    Owner observation: " + (effect == "observed" ? "Effect observed" : effect == "not_observed" ? "Effect not observed" : "Not checked") + "\n"
                let restoration = C.str(t["restoration"], "outstanding")
                s += "    Restoration: " + (restoration == "confirmed" ? "Restoration confirmed"
                    : restoration == "declined" ? "Declined by the owner (not restored by Volt)" : "Outstanding (not confirmed)") + "\n"
            }
        }
        if let tries = tree["experimental"]?.list, !tries.isEmpty {
            s += "\nExperimental controls tries\n"
            for o in tries {
                let t = o.map ?? DiagnosticsMap()
                s += "  \(C.text(t["feature"])) \(C.text(t["baseline"])) → \(C.text(t["target"])) · "
                    + (C.str(t["group"], "") == "help_verify" ? "Help verify" : "experimental")
                if let layer = t["layer"], layer != .null { s += " · layer \(C.text(layer))" }
                let result = C.str(t["result"], "interrupted")
                s += " · \(C.resultText(result))\n"
                let effect = C.str(t["owner_observation"]?.map?["effect"], "not_checked")
                s += "    Owner saw it change: " + (effect == "observed" ? "Yes" : effect == "not_observed" ? "No" : "Not answered") + "\n"
                let restoration = C.str(t["restoration"], "outstanding")
                // A try that never took (refused, unchanged, held back) was not set back: it stayed, and a readback confirmed that.
                let stayed = result == "refused" || result == "no_change_seen" || result == "not_sent"
                let baseline = C.text(t["baseline"])
                s += "    Afterwards: " + (C.isTrue(t["kept"]) ? "Kept by the owner"
                    : restoration == "confirmed" ? (stayed ? "Still \(baseline), confirmed" : "Back to \(baseline), confirmed")
                    : restoration == "declined" ? "Left as is by the owner" : "Outstanding (not confirmed)") + "\n"
            }
        }
        s += "\nNo serial, MAC, owner key, PIN, names, routes or raw payloads are included.\n"
        return s
    }
    /// docs/03 wording for a test step, with its code or the value read back.
    static func testText(_ token: String, _ code: DiagnosticsValue?) -> String {
        let n: String? = { if case .long(let v)? = code { return String(v) }; return nil }()
        switch token {
        case "rejected": return "Rejected, code " + (n ?? "?")
        case "acknowledged_unconfirmed": return "Acknowledged, unconfirmed"
        case "readback_unchanged": return "Readback unchanged" + (n.map { ", value " + $0 } ?? "")
        case "readback_different": return "Readback different" + (n.map { ", value " + $0 } ?? "")
        case "setting_confirmed": return "Setting confirmed"
        case "restoration_confirmed": return "Restoration confirmed"
        case "interrupted": return "Interrupted/no response"
        case "not_sent": return "Not sent"
        default: return token.replacingOccurrences(of: "_", with: " ")
        }
    }
    /// The words Experimental controls shows for a try result.
    static func resultText(_ result: String) -> String {
        switch result {
        case "worked_here": return "Worked here"
        case "no_change_seen": return "No change seen"
        case "refused": return "Refused by scooter"
        case "other_value": return "Other value read"
        case "unconfirmed": return "Unconfirmed"
        case "not_sent": return "Not sent"
        default: return "Unconfirmed (interrupted)"
        }
    }
    static func readText(_ r: DiagnosticsMap) -> String {
        let late = isTrue(r["late"]) ? " (late)" : ""
        switch str(r["outcome"], "") {
        case "read_supported": return "Read supported · \(text(r["length"])) bytes" + late
        case "rejected": return "Rejected, code \(text(r["status"]))" + late
        case "malformed": return "Too short · \(text(r["length"])) bytes" + late
        case "empty_reply": return "Replied with no data (not proof of support)" + late
        case "no_response": return "No response (\(text(r["attempts"]))" + (r["attempts"] == .long(1) ? " attempt)" : " attempts)")
        case "interrupted": return "Interrupted"
        default: return "Pending"
        }
    }

    /// Revalidates an imported report as untrusted: unknown keys and invalid values are dropped. nil when it is not a report.
    public static func parse(_ json: String?) -> CompatibilityReport? {
        guard let json, json.utf16.count <= 262_144 else { return nil }
        var parser = Parser(Array(json.utf16))
        guard let value = try? parser.document(), let clean = sanitize(value.map) else { return nil }
        return CompatibilityReport(clean)
    }

    // MARK: the whitelist

    /// The single scrubber for built and imported reports; nil unless the format matches.
    static func sanitize(_ input: DiagnosticsMap?) -> DiagnosticsMap? {
        guard let input, input["format"] == .string(FORMAT) else { return nil }
        var out = DiagnosticsMap()
        out.put("format", .string(FORMAT))
        putPattern(&out, "report_id", input["report_id"], "[0-9a-f]{16}")
        putPattern(&out, "app_version", input["app_version"], "[0-9A-Za-z.+-]{1,32}")
        putInt(&out, "registry_version", input["registry_version"], 0, 9999)
        if isTrue(input["simulated"]) { out.put("simulated", .bool(true)) }
        if let device = device(input["device"]?.map) { out.put("device", .map(device)) }
        var seen = Set<String>()
        let reads = bounded(input["reads"], DiscoveryCoordinator.ORDER.count).compactMap { read($0.map) }.filter { seen.insert($0["cmd"]!.string!).inserted }
        if input["reads"] != nil { out.put("reads", .list(reads.map { .map($0) })) }
        seen.removeAll()
        let passive = bounded(input["passive"], DiscoveryCoordinator.PASSIVE.count).compactMap { passiveEntry($0.map) }.filter { seen.insert($0["cmd"]!.string!).inserted }
        if input["passive"] != nil { out.put("passive", .list(passive.map { .map($0) })) }
        putInt(&out, "status_length", input["status_length"], 0, 255)
        seen.removeAll()
        let fields = bounded(input["fields"], LAST_OFFSET + 1).compactMap { field($0.map) }.filter { seen.insert(text($0["offset"])).inserted }
        if input["fields"] != nil { out.put("fields", .list(fields.map { .map($0) })) }
        seen.removeAll()
        let decisions = bounded(input["decisions"], 96).compactMap { decision($0.map) }.filter { seen.insert($0["feature"]!.string!).inserted }
        if input["decisions"] != nil { out.put("decisions", .list(decisions.map { .map($0) })) }
        let tests = bounded(input["tests"], 32).compactMap { test($0.map, anyFeature: false) }
        if input["tests"] != nil { out.put("tests", .list(tests.map { .map($0) })) }
        let tries = bounded(input["experimental"], 32).compactMap { tryEntry($0.map) }
        if !tries.isEmpty { out.put("experimental", .list(tries.map { .map($0) })) }
        return out
    }
    private static func device(_ input: DiagnosticsMap?) -> DiagnosticsMap? {
        guard let input else { return nil }
        var out = DiagnosticsMap()
        let source = oneOf(input["pid_source"], ["advertised", "serial", "none"])
        if source == "advertised", let pid = input["pid"]?.string, !DeviceIdentity.canonicalPid(pid).isEmpty { out.put("pid", .string(pid)) }
        putPattern(&out, "pid_prefix", input["pid_prefix"], "[0-9]{4}")
        if let source { out.put("pid_source", .string(source)) }
        putInt(&out, "pid_digits", input["pid_digits"], 0, 5)
        if case .bool(let b)? = input["pid_conflict"] { out.put("pid_conflict", .bool(b)) }
        if putPattern(&out, "region", input["region"], "[A-Z]{2}") { out.put("region_source", .string("serial")) }
        put(&out, "sku", oneOf(input["sku"], ["ITA", "USA", "EUR"]))
        if let fw = input["firmware"]?.map {
            var f = DiagnosticsMap()
            for k in ["meter", "controller", "bms", "screen", "uwb"] { putPattern(&f, k, fw[k], "[0-9A-Za-z.]{1,16}") }
            if !f.isEmpty { out.put("firmware", .map(f)) }
        }
        put(&out, "transport", oneOf(input["transport"], [TransportKind.standard, .ldEbike, .digitechEbike, .exo, .unverified].map { $0.rawValue.lowercased() }))
        put(&out, "auth", oneOf(input["auth"], AUTH))
        put(&out, "layer", oneOf(input["layer"], [ModelLayer.ut5Max, .oemGroup, .shared, .unsupportedProduct, .unsupportedTransport].map { $0.rawValue.lowercased() }))
        put(&out, "role", oneOf(input["role"], ["owner", "shared"]))
        return out
    }
    private static func read(_ input: DiagnosticsMap?) -> DiagnosticsMap? {
        guard let input, let cmd = cmd(input["cmd"], DiscoveryCoordinator.ORDER), let outcome = oneOf(input["outcome"], READ_OUTCOMES) else { return nil }
        var out = DiagnosticsMap()
        out.put("cmd", .string(hex(cmd)))
        out.put("class", .string(String(describing: ReadPolicy.cls(cmd)!)))
        out.put("outcome", .string(outcome))
        let replied = outcome == "read_supported" || outcome == "rejected" || outcome == "malformed" || outcome == "empty_reply"
        if replied { putInt(&out, "status", input["status"], 0, 255); putInt(&out, "length", input["length"], 0, 255) }
        putInt(&out, "attempts", input["attempts"], 0, 3)
        if replied { putInt(&out, "first_ms", input["first_ms"], 0, DiscoveryCoordinator.HARD_CAP_MS * 2) }
        out.put("late", .bool(isTrue(input["late"]) && replied))
        return out
    }
    private static func passiveEntry(_ input: DiagnosticsMap?) -> DiagnosticsMap? {
        guard let input, let cmd = cmd(input["cmd"], DiscoveryCoordinator.PASSIVE) else { return nil }
        var out = DiagnosticsMap()
        out.put("cmd", .string(hex(cmd)))
        let seen = isTrue(input["seen"])
        out.put("seen", .bool(seen))
        if seen {
            putInt(&out, "length", input["length"], 0, 255)
            if cmd != 0x90 { out.put("format", .string(cmd == 0x91 ? "v0" : "v1")) }
        }
        return out
    }
    private static func field(_ input: DiagnosticsMap?) -> DiagnosticsMap? {
        guard let input, let offset = integer(input["offset"], 0, Int64(LAST_OFFSET)) else { return nil }
        let o = Int(offset)
        guard valueOffset(o) || presenceOffset(o) else { return nil }
        guard let name = input["name"]?.string, name == fieldName(o, .ut5Max) || name == fieldName(o, .shared) else { return nil }
        guard case .bool(let present)? = input["present"] else { return nil }
        var out = DiagnosticsMap()
        out.put("offset", .long(offset))
        out.put("name", .string(name))
        out.put("present", .bool(present))
        if present && valueOffset(o) { putInt(&out, "value", input["value"], 0, 255) }
        return out
    }
    private static func decision(_ input: DiagnosticsMap?) -> DiagnosticsMap? {
        guard let input, knownFeature(input["feature"]) else { return nil }
        var out = DiagnosticsMap()
        out.put("feature", input["feature"]!)
        put(&out, "support", oneOf(input["support"], CapabilityResolver.Support.allCases.map { $0.rawValue.lowercased() }))
        out.put("available", .bool(isTrue(input["available"])))
        put(&out, "reason", oneOf(input["reason"], CapabilityResolver.Reason.allCases.map { $0.rawValue.lowercased() }))
        put(&out, "evidence", oneOf(input["evidence"], CapabilityResolver.Evidence.allCases.map { $0.rawValue.lowercased() }))
        return out
    }
    /// A guided test (the test table only), or with anyFeature a try's common part (its caller checks the feature).
    private static func test(_ input: DiagnosticsMap?, anyFeature: Bool) -> DiagnosticsMap? {
        guard let input, knownFeature(input["feature"]), let feature = input["feature"]?.string, anyFeature || TESTABLE.contains(feature) else { return nil }
        var out = DiagnosticsMap()
        out.put("feature", .string(feature))
        putPattern(&out, "variant", input["variant"], "[a-z0-9_.]{1,48}")
        putInt(&out, "baseline", input["baseline"], 0, 255)
        putInt(&out, "target", input["target"], 0, 255)
        var outcomes: [DiagnosticsValue] = [], times: [DiagnosticsValue] = [], values: [DiagnosticsValue] = []
        if let packet = input["packet_evidence"]?.map {
            let steps = bounded(packet["outcomes"], 16), at = bounded(packet["elapsed_ms"], 16), codes = bounded(packet["step_values"], 16)
            for (i, step) in steps.enumerated() {
                guard let v = anyFeature && step == .string("not_sent") ? "not_sent" : oneOf(step, TEST_OUTCOMES) else { continue }
                outcomes.append(.string(v))
                times.append(.of(i < at.count ? integer(at[i], 0, 24 * 3600 * 1000) : nil))
                values.append(.of(VALUED_OUTCOMES.contains(v) && i < codes.count ? integer(codes[i], 0, 255) : nil))
            }
        }
        var p = DiagnosticsMap()
        p.put("outcomes", .list(outcomes)); p.put("elapsed_ms", .list(times)); p.put("step_values", .list(values))
        out.put("packet_evidence", .map(p))
        var ob = DiagnosticsMap()
        ob.put("effect", .string(oneOf(input["owner_observation"]?.map?["effect"], OBSERVATIONS) ?? "not_checked"))
        out.put("owner_observation", .map(ob))
        // never upgraded to a success
        out.put("restoration", .string(oneOf(input["restoration"], RESTORATIONS) ?? "outstanding"))
        return out
    }
    /// One Experimental controls try: like a test, plus its group, layer, result and whether the owner kept it.
    private static func tryEntry(_ input: DiagnosticsMap?) -> DiagnosticsMap? {
        guard let input, knownFeature(input["feature"]), let group = oneOf(input["group"], TRY_GROUPS), let feature = input["feature"]?.string else { return nil }
        guard group == "experimental" ? ModelRegistry.experimentalKey(feature) : TESTABLE.contains(feature) else { return nil }
        var copy = input
        copy["group"] = nil
        guard let base = test(copy, anyFeature: true) else { return nil }
        var out = DiagnosticsMap()
        out.put("feature", .string(feature))
        out.put("group", .string(group))
        for (k, v) in base.entries where k != "feature" { out.put(k, v) }
        put(&out, "layer", oneOf(input["layer"], [ModelLayer.ut5Max, .oemGroup, .shared, .unsupportedProduct, .unsupportedTransport].map { $0.rawValue.lowercased() }))
        out.put("result", .string(oneOf(input["result"], TRY_RESULTS) ?? "interrupted"))
        out.put("kept", .bool(isTrue(input["kept"]) && out["restoration"] == .string("declined")))
        return out
    }
    private static func knownFeature(_ key: DiagnosticsValue?) -> Bool {
        guard let key = key?.string else { return false }
        if key == "clock_sync" || ScooterCommands.oemOnly(key) { return true }
        return ScooterCommands.catalog().contains { $0.key == key }
    }

    // MARK: small helpers

    public static func hex(_ cmd: Int) -> String { "0x" + String(format: "%02X", cmd & 255) }
    private static func cmd(_ value: DiagnosticsValue?, _ allowed: [Int]) -> Int? {
        guard let s = value?.string else { return nil }
        return allowed.first { hex($0) == s }
    }
    private static func oneOf(_ value: DiagnosticsValue?, _ allowed: [String]) -> String? {
        guard let s = value?.string else { return nil }
        return allowed.contains(s) ? s : nil
    }
    private static func put(_ m: inout DiagnosticsMap, _ k: String, _ v: String?) { if let v { m.put(k, .string(v)) } }
    @discardableResult
    private static func putPattern(_ m: inout DiagnosticsMap, _ k: String, _ v: DiagnosticsValue?, _ pattern: String) -> Bool {
        guard let s = v?.string, JavaRegex.matches(s, pattern) else { return false }
        m.put(k, .string(s))
        return true
    }
    private static func putInt(_ m: inout DiagnosticsMap, _ k: String, _ v: DiagnosticsValue?, _ min: Int64, _ max: Int64) {
        if let n = integer(v, min, max) { m.put(k, .long(n)) }
    }
    private static func integer(_ v: DiagnosticsValue?, _ min: Int64, _ max: Int64) -> Int64? {
        guard case .long(let n)? = v, n >= min, n <= max else { return nil }
        return n
    }
    private static func bounded(_ v: DiagnosticsValue?, _ max: Int) -> [DiagnosticsValue] { Array((v?.list ?? []).prefix(max)) }
    static func isTrue(_ v: DiagnosticsValue?) -> Bool { v == .bool(true) }
    static func str(_ v: DiagnosticsValue?, _ fallback: String) -> String { v?.string ?? fallback }
    /// Java's String.valueOf for a parsed value: a string as itself, a number's digits, true/false, else "null".
    static func text(_ v: DiagnosticsValue?) -> String {
        switch v {
        case .string(let s)?: return s
        case .long(let n)?: return String(n)
        case .bool(let b)?: return b ? "true" : "false"
        default: return "null"
        }
    }

    /// Minimal strict JSON reader: objects, arrays, strings, integers, booleans, null; depth ≤ 8. Floats are read as null.
    struct Parser {
        enum Failure: Error { case bad }
        let s: [UInt16]
        var i = 0
        init(_ s: [UInt16]) { self.s = s }

        mutating func document() throws -> DiagnosticsValue {
            let v = try value(0)
            space()
            guard i == s.count else { throw Failure.bad }
            return v
        }
        private mutating func space() {
            while i < s.count, [0x20, 0x09, 0x0a, 0x0d, 0x0b, 0x0c, 0x1c, 0x1d, 0x1e, 0x1f].contains(s[i]) { i += 1 }
        }
        private func starts(_ word: String) -> Bool {
            let w = Array(word.utf16)
            return i + w.count <= s.count && Array(s[i..<i + w.count]) == w
        }
        private mutating func value(_ depth: Int) throws -> DiagnosticsValue {
            guard depth <= 8 else { throw Failure.bad }
            space()
            guard i < s.count else { throw Failure.bad }
            let c = s[i]
            if c == 0x7b {   // {
                i += 1
                var m = DiagnosticsMap()
                space()
                if peek(0x7d) { return .map(m) }
                while true {
                    space(); let k = try string(); space(); try expect(0x3a)
                    let v = try value(depth + 1)
                    if m[k] == nil { m.put(k, v) }
                    space()
                    if peek(0x7d) { return .map(m) }
                    try expect(0x2c)
                }
            }
            if c == 0x5b {   // [
                i += 1
                var l: [DiagnosticsValue] = []
                space()
                if peek(0x5d) { return .list(l) }
                while true {
                    l.append(try value(depth + 1)); space()
                    if peek(0x5d) { return .list(l) }
                    try expect(0x2c)
                    if l.count > 1024 { throw Failure.bad }
                }
            }
            if c == 0x22 { return .string(try string()) }
            if starts("true") { i += 4; return .bool(true) }
            if starts("false") { i += 5; return .bool(false) }
            if starts("null") { i += 4; return .null }
            let start = i
            if c == 0x2d { i += 1 }
            while i < s.count, (s[i] >= 0x30 && s[i] <= 0x39) || [0x2e, 0x65, 0x45, 0x2b, 0x2d].contains(s[i]) { i += 1 }
            let n = String(decoding: s[start..<i], as: UTF16.self)
            guard !n.isEmpty, n != "-" else { throw Failure.bad }
            if !JavaRegex.matches(n, "-?(0|[1-9][0-9]{0,17})") {
                if JavaRegex.matches(n, "-?[0-9.eE+-]+") { return .null }
                throw Failure.bad
            }
            guard let parsed = Int64(n) else { throw Failure.bad }
            return .long(parsed)
        }
        private mutating func peek(_ c: UInt16) -> Bool {
            if i < s.count && s[i] == c { i += 1; return true }
            return false
        }
        private mutating func expect(_ c: UInt16) throws { if !peek(c) { throw Failure.bad } }
        private mutating func string() throws -> String {
            try expect(0x22)
            var b: [UInt16] = []
            while true {
                guard i < s.count else { throw Failure.bad }
                let c = s[i]; i += 1
                if c == 0x22 { return String(decoding: b, as: UTF16.self) }
                if c < 0x20 { throw Failure.bad }
                if c != 0x5c { b.append(c); continue }
                guard i < s.count else { throw Failure.bad }
                let e = s[i]; i += 1
                switch e {
                case 0x22, 0x5c, 0x2f: b.append(e)
                case 0x62: b.append(0x08)
                case 0x66: b.append(0x0c)
                case 0x6e: b.append(0x0a)
                case 0x72: b.append(0x0d)
                case 0x74: b.append(0x09)
                case 0x75:
                    guard i + 4 <= s.count, let u = UInt16(String(decoding: s[i..<i + 4], as: UTF16.self), radix: 16) else { throw Failure.bad }
                    b.append(u); i += 4
                default: throw Failure.bad
                }
                if b.count > 4096 { throw Failure.bad }
            }
        }
    }
}
