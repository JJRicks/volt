// The compatibility report against Android (ios/Parity/compat-v1.json, from tests/ParityExportCompat.java): the same
// finished check, settings read and decisions through the iPhone's builder give Android's JSON and summary byte for
// byte (report IDs from the same seeded java.util.Random); reports with guided tests and tries, which only Android
// builds, re-import unchanged with the same summary; hostile imports keep what Android's whitelist keeps. Then
// CompatibilityReportTest's checks that don't need a test journal, ReportInviteTest and DriveModeSurveyTest, ported.
import Foundation
import XCTest
@testable import VoltKit

/// java.util.Random, so a seeded report ID matches Android's.
struct JavaRandom {
    private var seed: UInt64
    init(_ seed: Int64) { self.seed = (UInt64(bitPattern: seed) ^ 0x5DEECE66D) & ((1 << 48) - 1) }
    private mutating func next(_ bits: Int) -> Int32 {
        seed = (seed &* 0x5DEECE66D &+ 0xB) & ((1 << 48) - 1)
        return Int32(truncatingIfNeeded: Int64(bitPattern: seed) >> (48 - bits))
    }
    mutating func nextInt(_ bound: Int) -> Int {
        if bound & -bound == bound { return Int((Int64(bound) * Int64(next(31))) >> 31) }
        var bits: Int32, value: Int32
        repeat { bits = next(31); value = bits % Int32(bound) } while bits - value + Int32(bound - 1) < 0
        return Int(value)
    }
}

final class CompatibilityReportTests: XCTestCase {
    static let T0: Int64 = 80_000
    static let FW = DeviceDescriptor.Firmware(meter: "2.0.3.1", controller: "1.1.0", bms: "BMS7", screen: nil, uwb: nil, observedMs: 80_000)
    private func json() throws -> [String: Any] { try Parity.load("compat-v1.json") }

    static func status(_ payload: [UInt8]) -> StatusFields {
        StatusFields.of(try! Wire.parse(Wire.encode(cmd: 0x70, data: [0] + payload, lengthPresent: true, flag: 0)), observedMs: T0)
    }
    static func runtime() -> CapabilityResolver.Runtime {
        var rt = CapabilityResolver.Runtime()
        rt.ready = true; rt.stationary = true; rt.motionSeen = true; rt.owner = true; rt.bonded = true; rt.pinEnabledFresh = true; rt.nowMs = T0 + 1000
        return rt
    }
    /// ParityExportCompat.finishedCheck: 0x7B rejected, 0x75 silent, a 0x90 report at +500 ms, the rest answered.
    static func finishedCheck() -> DiscoveryCoordinator {
        let d = DiscoveryCoordinator(startMs: T0)
        var t = T0
        while !d.finished(t) {
            if let cmd = d.nextRead(t) {
                _ = d.transmitted(cmd, t)
                if cmd == 0x7b { d.onFrame(cmd, 3, 0, t + 30) }
                else if cmd != 0x75 { d.onFrame(cmd, 0, cmd == 0x70 ? 44 : cmd == 0x74 ? 17 : cmd == 0x71 ? 4 : 12, t + 30) }
            }
            if t == T0 + 500 { d.onFrame(0x90, 0, 18, t) }
            t += 100
        }
        return d
    }
    static func descriptor(serial: String, pid: String, wall: Int64, firmware: Bool, role: Int, simulated: Bool) -> DeviceDescriptor {
        simulated ? DeviceDescriptor.simulated(pid, role: role)
            : DeviceDescriptor.of(serial: serial, advertisedPid: pid, advertisedWallMs: wall, firmware: firmware ? FW : nil,
                                  firmwareThisSession: firmware, transport: .standard, role: role)
    }
    static func build(_ d: DeviceDescriptor, auth: String?, seed: Int64, status payload: [UInt8]) -> CompatibilityReport? {
        var random = JavaRandom(seed)
        let s = status(payload)
        let check = finishedCheck()
        // A hand-made 0x7A row (PIN digits 4321) is offered to the builder; the whitelist must drop it.
        let pin = DiscoveryCoordinator.Read(0x7a, .core)
        pin.outcome = .READ_SUPPORTED; pin.status = 0; pin.length = 4321; pin.attempts = 1; pin.firstMs = T0 + 4321
        return CompatibilityReport.Builder(appVersion: "1.3.1", random: { random.nextInt($0) }).device(d, ModelRegistry.resolve(d), auth: auth)
            .reads(check.reads + [pin], passive: check.passive, startMs: T0).fields(s)
            .decisions(CapabilityResolver.all(d, s, runtime())).noTests().build()
    }
    static func seededPayload() -> [UInt8] {
        // CapabilityResolverTest.full() with the start-charge time and presence-only bytes seeded (the parity file has it too).
        var d = [UInt8](repeating: 0, count: 44)
        let set: [Int: UInt8] = [1: 3, 2: 0, 3: 1, 4: 1, 5: 60, 6: 2, 7: 1, 8: 1, 10: 0x81, 11: 1, 12: 0, 13: 0, 15: 1, 16: 0x01, 17: 0x82, 18: 0x10,
                                 19: 3, 20: 0x99, 21: 2, 25: 40, 26: 0, 31: 90, 32: 0, 33: 1, 34: 2, 37: 5, 38: 0, 39: 0, 42: 0x8f]
        for (i, v) in set { d[i] = v }
        d[27] = 0xDE; d[28] = 0xAD; d[29] = 0xC0; d[30] = 0xDE; d[41] = 0x5A; d[40] = 0x33; d[0] = 0x44; d[14] = 0x55
        return d
    }
    static let fixture = descriptor(serial: "Q2443ZZ9US7777777", pid: "24431", wall: 1_700_000_000_000, firmware: true, role: 0, simulated: false)

    // MARK: parity

    func testBuiltReportsAreAndroidsByteForByte() throws {
        let j = try json()
        let payload = Hex.bytes(j["status_payload"] as! String)!
        XCTAssertEqual(payload, Self.seededPayload(), "the seeded settings read")
        let cases = j["built"] as! [[String: Any]]
        XCTAssertEqual(cases.count, 7)
        for c in cases {
            let name = c["name"] as! String
            let d = Self.descriptor(serial: c["serial"] as! String, pid: c["pid"] as! String, wall: Int64(c["wall"] as! Int), firmware: c["firmware"] as! Bool,
                                    role: c["role"] as! Int, simulated: c["simulated"] as! Bool)
            let report = try XCTUnwrap(Self.build(d, auth: c["auth"] as? String, seed: Int64(c["seed"] as! Int), status: payload), name)
            XCTAssertEqual(report.json(), c["json"] as! String, name)
            XCTAssertEqual(report.summary(), c["summary"] as! String, name)
            // And it imports unchanged.
            XCTAssertEqual(CompatibilityReport.parse(report.json())?.json(), report.json(), name)
        }
    }

    func testJournalledReportsImportUnchanged() throws {
        for c in try json()["journalled"] as! [[String: Any]] {
            let original = c["json"] as! String
            let report = try XCTUnwrap(CompatibilityReport.parse(original))
            XCTAssertEqual(report.json(), original)
            XCTAssertEqual(report.summary(), c["summary"] as! String)
        }
    }

    func testHostileImportsKeepWhatAndroidKeeps() throws {
        for c in try json()["imports"] as! [[String: Any]] {
            let input = c["input"] as! String
            XCTAssertEqual(CompatibilityReport.parse(input)?.json(), c["json"] as? String, input)
        }
    }

    // MARK: CompatibilityReportTest, without a test journal

    func testPrivacy() throws {
        let ut5 = DeviceDescriptor.of(serial: "Q2538ZZ9US7777777", advertisedPid: "", role: 1)
        for d in [Self.fixture, ut5] {
            let report = try XCTUnwrap(Self.build(d, auth: "aes", seed: 1, status: Self.seededPayload()))
            for text in [report.json(), report.summary()] {
                let low = text.lowercased(), compact = low.filter { $0.isLetter || $0.isNumber }
                for secret in ["Q2443ZZ9US7777777", "7777777", "zz9us", "q2443", "C0:FF:EE:12:34:56", "c0ffee123456", "4321", "1700000000000", "dead c0de", "dec0de"] {
                    let plain = secret.lowercased(), bare = plain.filter { $0.isLetter || $0.isNumber }
                    XCTAssertTrue(!low.contains(plain) && (bare.count < 8 || !compact.contains(bare)), "Secret escaped: \(secret)")
                }
                XCTAssertTrue(!low.contains("0x7a") && !low.contains("0x63") && !low.contains("0x30") && !low.contains("0x31"), "No PIN or auth opcodes")
            }
            let json = report.json()
            for o in 27...30 { XCTAssertTrue(!json.contains("\"offset\": \(o),") && !json.contains("\"offset\": \(o)\n"), "Time-of-day offset \(o) excluded") }
            for name in ["binding_status", "night_mode", "osa_flag_unmapped", "unread_41"] {
                let at = try XCTUnwrap(json.range(of: "\"name\": \"\(name)\""), name)
                let row = json[at.lowerBound..<json[at.lowerBound...].firstIndex(of: "}")!]
                XCTAssertTrue(row.contains("\"present\": true") && !row.contains("\"value\""), "Presence only: \(name)")
            }
        }
    }

    func testKeysAndValuesStayInTheWhitelist() throws {
        let json = try XCTUnwrap(Self.build(Self.fixture, auth: "aes", seed: 2, status: Self.seededPayload())).json()
        let keys = try NSRegularExpression(pattern: "\"([^\"\\\\]*)\"\\s*:").matches(in: json, range: NSRange(json.startIndex..., in: json))
            .map { String(json[Range($0.range(at: 1), in: json)!]) }
        XCTAssertFalse(keys.isEmpty)
        XCTAssertTrue(Set(keys).isSubset(of: CompatibilityReport.KEYS), "\(Set(keys).subtracting(CompatibilityReport.KEYS))")
        for m in try NSRegularExpression(pattern: ":\\s*\"([^\"]*)\"").matches(in: json, range: NSRange(json.startIndex..., in: json)) {
            let v = String(json[Range(m.range(at: 1), in: json)!])
            XCTAssertTrue(JavaRegex.matches(v, "[0-9A-Za-z._+-]{1,48}"), "Bounded string value: \(v)")
        }
    }

    func testOutcomes() throws {
        let report = try XCTUnwrap(Self.build(Self.fixture, auth: "aes", seed: 3, status: Self.seededPayload()))
        let json = report.json(), summary = report.summary()
        XCTAssertTrue(json.contains("\"outcome\": \"read_supported\"") && json.contains("\"outcome\": \"rejected\"") && json.contains("\"outcome\": \"no_response\""))
        XCTAssertTrue(summary.contains("0x7B optional: Rejected, code 3") && summary.contains("0x75 probe: No response (1 attempt)")
                      && summary.contains("0x70 core: Read supported · 44 bytes"), summary)
        XCTAssertTrue(summary.contains("0x90 yes (18 bytes)") && summary.contains("0x91 not seen") && summary.contains("absence is not proof"))
        func reads(_ d: DiscoveryCoordinator) -> CompatibilityReport {
            var random = JavaRandom(4)
            return CompatibilityReport.Builder(appVersion: "1.3.1", random: { random.nextInt($0) }).reads(d.reads, passive: d.passive, startMs: Self.T0).build()!
        }
        let d = DiscoveryCoordinator(startMs: Self.T0); _ = d.nextRead(Self.T0); _ = d.transmitted(0x74, Self.T0); d.onDisconnect(Self.T0 + 10)
        let cut = reads(d)
        XCTAssertTrue(cut.json().contains("\"outcome\": \"interrupted\"") && !cut.json().contains("no_response") && cut.summary().contains("0x74 core: Interrupted"))
        let l = DiscoveryCoordinator(startMs: Self.T0); _ = l.nextRead(Self.T0); _ = l.transmitted(0x74, Self.T0); l.onFrame(0x74, 0, 17, Self.T0 + 2600)
        let late = reads(l)
        XCTAssertTrue(late.json().contains("\"late\": true") && late.json().contains("\"first_ms\": 2600") && late.summary().contains("(late)"))
    }

    func testFieldsAndDevice() throws {
        let ut5 = try XCTUnwrap(Self.build(DeviceDescriptor.of(serial: "Q2538ZZ9US7777777", advertisedPid: ""), auth: "aes", seed: 5, status: Self.seededPayload()))
        let other = try XCTUnwrap(Self.build(Self.fixture, auth: "aes", seed: 5, status: Self.seededPayload()))
        XCTAssertTrue(ut5.json().contains("\"ambient_light\"") && !ut5.json().contains("lighting_byte_10"), "UT5 lighting names")
        XCTAssertTrue(other.json().contains("\"lighting_byte_10\"") && other.json().contains("\"lighting_byte_18\"") && !other.json().contains("eco_light"))
        XCTAssertTrue(other.json().contains("\"status_length\": 44"))
        XCTAssertEqual(CompatibilityReport.fieldLabel(40, .ut5Max), "OSA flag (unmapped)")
        XCTAssertEqual(CompatibilityReport.fieldLabel(16, .shared), "Lighting byte 16 (raw)")
        XCTAssertEqual(CompatibilityReport.fieldLabel(1, .shared), "Driving mode")
        for o in 0...42 {
            let timeOfDay = o >= 27 && o <= 30
            XCTAssertEqual(timeOfDay, CompatibilityReport.fieldName(o, .shared) == nil, "Name table \(o)")
            XCTAssertTrue(!(CompatibilityReport.valueOffset(o) && CompatibilityReport.presenceOffset(o))
                          && timeOfDay != (CompatibilityReport.valueOffset(o) || CompatibilityReport.presenceOffset(o)), "Offset class \(o)")
        }
        // An absent byte is "present": false, never 0.
        var short = [UInt8](repeating: 0, count: 20); short[2] = 1
        var random = JavaRandom(6)
        let r = try XCTUnwrap(CompatibilityReport.Builder(appVersion: "1.3.1", random: { random.nextInt($0) }).fields(Self.status(short)).build()).json()
        let at = try XCTUnwrap(r.range(of: "\"name\": \"maximum_speed_setting\""))
        let row = r[at.lowerBound..<r[at.lowerBound...].firstIndex(of: "}")!]
        XCTAssertTrue(row.contains("\"present\": false") && !row.contains("value"))
        let json = other.json()
        XCTAssertTrue(json.contains("\"pid\": \"24431\"") && json.contains("\"pid_prefix\": \"2443\"") && json.contains("\"pid_source\": \"advertised\"") && json.contains("\"pid_digits\": 5"))
        XCTAssertTrue(json.contains("\"region\": \"US\"") && json.contains("\"region_source\": \"serial\"") && json.contains("\"sku\": \"USA\""))
        XCTAssertTrue(json.contains("\"meter\": \"2.0.3.1\"") && json.contains("\"bms\": \"BMS7\"") && !json.contains("\"screen\""))
        XCTAssertTrue(json.contains("\"auth\": \"aes\"") && json.contains("\"role\": \"owner\"") && json.contains("\"layer\": \"oem_group\""))
        XCTAssertTrue(other.summary().contains("Model ID 24431 (advertised)"))
    }

    func testFreshIdsAndAuthWording() throws {
        var random = JavaRandom(11)
        let next: (Int) -> Int = { random.nextInt($0) }
        let a = CompatibilityReport.Builder(appVersion: "1.3.1", random: next).build()!, b = CompatibilityReport.Builder(appVersion: "1.3.1", random: next).build()!
        XCTAssertTrue(JavaRegex.matches(a.reportId, "[0-9a-f]{16}") && JavaRegex.matches(b.reportId, "[0-9a-f]{16}") && a.reportId != b.reportId)
        XCTAssertEqual(CompatibilityReport.authVariant(1, 0), "challenge_free")
        XCTAssertEqual(CompatibilityReport.authVariant(17, 0), "aes")
        XCTAssertEqual(CompatibilityReport.authVariant(18, 0), "xor")
        XCTAssertEqual(CompatibilityReport.authVariant(34, 1), "aes_extended")
        let sim = DeviceDescriptor.simulated("24431")
        let simulated = CompatibilityReport.Builder(appVersion: "1.3.1", random: next).device(sim, auth: nil).build()!.summary()
        XCTAssertTrue(simulated.contains("Authentication: not checked (simulated)") && !simulated.contains("?"), simulated)
        // A real descriptor talking to Volt's simulated scooter is marked too.
        let marked = CompatibilityReport.Builder(appVersion: "1.3.1", random: next).device(Self.fixture, auth: nil, simulated: true).build()!
        XCTAssertTrue(marked.json().contains("\"simulated\": true") && marked.summary().contains("Simulated scooter (not real evidence)"))
        let missing = CompatibilityReport.Builder(appVersion: "1.3.1", random: next).device(Self.fixture, auth: nil).build()!.summary()
        XCTAssertTrue(missing.contains("Authentication: not recorded"))
    }

    func testFieldNamesInTheShownLanguage() {
        // CompatibilityLabels: a name the catalog has, the raw lighting byte off the UT5 MAX layer, and every value offset named.
        XCTAssertEqual(CompatibilityText.field(16, .shared), TextCatalog.string("compat_field_lighting_byte", 16))
        XCTAssertEqual(CompatibilityText.field(16, .ut5Max), TextCatalog.string("compat_field_eco_light"))
        for o in 0...42 where CompatibilityReport.valueOffset(o) || CompatibilityReport.presenceOffset(o) {
            XCTAssertFalse(CompatibilityText.field(o, .ut5Max).isEmpty, "\(o)")
        }
        XCTAssertEqual(CompatibilityText.readTitle(0x74), "0x74 · " + TextCatalog.string("compat_read_serial"))
    }

    // MARK: ReportInviteTest

    static func advertised(_ pid: String) -> DeviceDescriptor { DeviceDescriptor.of(serial: "", advertisedPid: pid, advertisedWallMs: 1) }

    func testWhoIsAsked() {
        XCTAssertEqual(ReportInvite.model(Self.advertised("39991")), "39991", "An unreported standard model is asked about")
        XCTAssertEqual(ReportInvite.model(Self.advertised("24431")), "24431", "An unreported mapped model is asked about")
        XCTAssertEqual(ReportInvite.model(Self.advertised("22131")), "", "The N65i already has a report")
        XCTAssertEqual(ReportInvite.model(DeviceDescriptor.of(serial: "Q2538ZZ9US7777777", advertisedPid: "")), "")
        XCTAssertEqual(ReportInvite.model(Self.advertised("25381")), "", "The UT5 MAX is never asked about")
        XCTAssertEqual(ReportInvite.model(DeviceDescriptor.of(serial: "Q2443ZZ9US7777777", advertisedPid: "")), "", "No advertised Model ID")
        XCTAssertEqual(ReportInvite.model(DeviceDescriptor.of(serial: "Q2547ZZ9US7777777", advertisedPid: "24431", advertisedWallMs: 1)), "", "A contradicting Model ID")
        XCTAssertEqual(ReportInvite.model(DeviceDescriptor.simulated("39991")), "", "The developer simulator is never asked about")
        XCTAssertEqual(ReportInvite.model(nil), "")
        for pid in ModelRegistry.exo { XCTAssertEqual(ReportInvite.model(Self.advertised(pid)), "", "Unsupported products: \(pid)") }
    }

    func testTheEmail() throws {
        let now: Int64 = 1_800_000_000_000
        XCTAssertTrue(ReportInvite.due("", nowMs: now) && ReportInvite.due(nil, nowMs: now))
        // A restored value no clock wrote is due rather than a trap (#778 r1 F01).
        XCTAssertTrue(ReportInvite.due("later:-9223372036854775808", nowMs: now))
        XCTAssertFalse(ReportInvite.due("later:9223372036854775807", nowMs: now), "a date in the far future: not yet")
        XCTAssertTrue(!ReportInvite.due("never", nowMs: now) && !ReportInvite.due("sent", nowMs: now))
        XCTAssertFalse(ReportInvite.due(ReportInvite.later(now - ReportInvite.LATER_MS + 1), nowMs: now))
        XCTAssertTrue(ReportInvite.due(ReportInvite.later(now - ReportInvite.LATER_MS), nowMs: now))
        let d = Self.advertised("39991")
        let check = DiscoveryCoordinator(startMs: now, fullStatus: false)
        check.interrupt(now + 10)
        var random = JavaRandom(7)
        let report = try XCTUnwrap(CompatibilityReport.Builder(appVersion: "1.5.1", random: { random.nextInt($0) }).device(d, auth: "challenge_free")
            .reads(check.reads, passive: check.passive, startMs: check.startMs).fields(.empty).decisions([]).noTests().build())
        let body = ReportInvite.body(report)
        XCTAssertTrue(body.contains(report.summary()) && body.hasSuffix(report.json()), "The email is the preview's summary and JSON, unchanged")
        XCTAssertTrue(body.hasPrefix(ReportInvite.NAME_PROMPT + "\n\nThis came from Volt's read-only compatibility check."))
        XCTAssertEqual(ReportInvite.subject("39991"), "Volt compatibility report · Model 39991")
        XCTAssertEqual(ReportInvite.subject(""), "Volt compatibility report · Model unknown")
        // The owner's answer opens the email and follows the report.
        let picked = ReportInvite.body(report, model: ScooterModels.Choice.listed("GT3 Max"), modelId: "39991")
        XCTAssertTrue(picked.hasPrefix("Scooter model, from the owner: GT3 Max\n\n"))
        XCTAssertTrue(picked.contains("}\n\nThe owner's answers:\n{") && picked.contains("\"name\": \"GT3 Max\"") && picked.contains("\"pid\": \"39991\""), picked)
        XCTAssertEqual(ReportInvite.body(report, model: .unsure, modelId: "39991"), body, "Not sure leaves the report as it was")
    }

    // MARK: DriveModeSurveyTest

    func testDriveModeSurvey() {
        let s = DriveModeSurvey()
        XCTAssertTrue(s.asking == nil && s.count == 0 && !s.closed)
        XCTAssertTrue(s.observe(3) && s.asking == 3)
        XCTAssertTrue(s.name(.SPORT) && s.asking == nil && s.used(.SPORT))
        XCTAssertTrue(!s.observe(3) && s.asking == nil)
        XCTAssertTrue(s.observe(2) && s.name(.ECO))
        XCTAssertTrue(s.observe(11) && s.name(.WALK))
        XCTAssertTrue(!s.observe(2) && !s.closed)
        XCTAssertTrue(!s.observe(3) && s.closed, "Back at the first mode after naming others closes the cycle")
        XCTAssertTrue(!s.observe(7) && s.asking == nil)
        XCTAssertTrue(s.summary == "Sport → Eco → Walk" && s.count == 3)
        let dup = DriveModeSurvey(); _ = dup.observe(1); dup.name(.ECO); _ = dup.observe(2)
        XCTAssertTrue(!dup.name(.ECO) && dup.asking == 2)
        XCTAssertTrue(dup.name(.UNSURE) && dup.observe(5) && dup.name(.UNSURE) && dup.count == 3)
        XCTAssertTrue(!dup.used(.UNSURE) && dup.used(.ECO))
        let t = DriveModeSurvey(); _ = t.observe(3); t.name(.SPORT); _ = t.observe(2)
        XCTAssertTrue(!t.observe(3) && t.asking == nil && !t.closed)
        XCTAssertTrue(t.observe(2) && t.asking == 2 && t.name(.ECO) && t.summary == "Sport → Eco")
        let e = DriveModeSurvey(); _ = e.observe(2); e.name(.ECO); _ = e.observe(3); e.name(.SPORT); _ = e.observe(2)
        let json = OwnerNotes.json("39991", nil, e)
        XCTAssertTrue(json.contains("\"format\": \"volt-owner-notes-v1\"") && json.contains("\"drive_mode_cycle_closed\": true") && !json.contains("\"model\""))
        XCTAssertTrue(json.range(of: "\"code\": 2")!.lowerBound < json.range(of: "\"code\": 3")!.lowerBound && json.contains("\"label\": \"sport\""))
    }
}
