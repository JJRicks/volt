// Replays ios/Parity/setup-v1.json (tests/ParityExportSetup.java): setup and security's rules give Java's answers,
// case by case and byte for byte. Every comparison here is exact.
import XCTest
@testable import VoltKit

final class SetupParityTests: XCTestCase {
    private static var cached: [String: Any]?
    private func json() throws -> [String: Any] {
        if let c = SetupParityTests.cached { return c }
        let loaded = try Parity.load("setup-v1.json")
        SetupParityTests.cached = loaded
        return loaded
    }
    private func group(_ name: String) throws -> [String: Any] { try json()[name] as! [String: Any] }
    private func list(_ value: Any?) -> [[String: Any]] { value as! [[String: Any]] }
    private func str(_ value: Any?) -> String? { value as? String }
    private func int(_ value: Any?) -> Int { value as! Int }
    private func bool(_ value: Any?) -> Bool { value as! Bool }
    private func long(_ value: Any?) -> Int64 { Int64(value as! String)! }
    private func optInt(_ value: Any?) -> Int? { value as? Int }

    // MARK: reading a key

    func testParserMatchesJava() throws {
        let cases = list(try json()["parser"])
        XCTAssertGreaterThan(cases.count, 3000)
        var accepted = 0, refused = 0
        for item in cases {
            let input: String?
            if let prefix = item["prefix"] as? String {
                let fill = Array((item["fill"] as! String).utf16), length = int(item["length"])
                var u = Array(prefix.utf16)
                u.reserveCapacity(length)
                while u.count < length { u += fill }
                input = String(decoding: u, as: UTF16.self)
            } else {
                input = item["input"] as? String
            }
            let label = item["prefix"] != nil ? "generated \(int(item["length"]))" : "\(item["input"] ?? "nil")"
            do {
                let r = try OwnerIdentityParser.parse(input)
                XCTAssertEqual(r.identity, str(item["identity"]), label)
                XCTAssertEqual(r.role, item["role"] as? Int, label)
                accepted += 1
            } catch let refusal as OwnerIdentityParser.Refusal {
                XCTAssertEqual(refusal.rawValue, str(item["refusal"]), label)
                refused += 1
            }
            if let route = item["route"] as? String { XCTAssertEqual(KeyRoute.ofIdentityInput(input), route, label) }
            if let step = item["step"] as? [String: Any] {
                let s = OwnerIdentityParser.identityStep(input ?? "")
                XCTAssertEqual(s.parsed?.identity, str(step["identity"]), "step " + label)
                XCTAssertEqual(s.parsed?.role ?? -1, int(step["role"]), "step " + label)
                XCTAssertEqual(s.typing, bool(step["typing"]), "step " + label)
                XCTAssertEqual(s.display, str(step["display"]), "step " + label)
                XCTAssertEqual(s.invalid, bool(step["invalid"]), "step " + label)
                XCTAssertEqual(OwnerIdentityParser.identityStepParse(input)?.identity, str(step["identity"]), "step " + label)
            }
        }
        XCTAssertGreaterThan(accepted, 500)
        XCTAssertGreaterThan(refused, 500)
    }

    func testRefusalsNameCatalogText() {
        for refusal in OwnerIdentityParser.Refusal.allCases {
            XCTAssertTrue(TextCatalog.has(refusal.textKey), refusal.textKey)
        }
    }

    // MARK: KeyRoute

    func testKeyRouteMatchesJava() throws {
        let g = try group("keyRoute")
        for item in list(g["ofFile"]) {
            XCTAssertEqual(KeyRoute.ofFile(str(item["helper"]), str(item["text"])), str(item["route"]), "\(item)")
        }
        for item in list(g["words"]) {
            let w = str(item["word"])
            XCTAssertEqual(KeyRoute.known(w), str(item["known"]), "\(item)")
            XCTAssertEqual(KeyRoute.kept(w), str(item["kept"]), "\(item)")
            XCTAssertEqual(KeyRoute.saved(w), str(item["saved"]), "\(item)")
        }
        for item in list(g["made"]) {
            let w = str(item["word"]), r = str(item["record"])
            XCTAssertEqual(KeyRoute.reported(w, r), str(item["reported"]), "\(item)")
            XCTAssertEqual(KeyRoute.madeKey(w, r, bool(item["addressSaved"])), str(item["madeKey"]), "\(item)")
        }
    }

    // MARK: a new key

    /// A random source that returns its script, byte by byte (UInt8.random draws one next() per byte).
    struct ScriptedRandom: RandomNumberGenerator {
        var bytes: [UInt8]
        mutating func next() -> UInt64 {
            let b = UInt64(bytes.removeFirst())
            var word: UInt64 = 0
            for _ in 0..<8 { word = word << 8 | b }
            return word
        }
    }

    func testNewKeysMatchJava() throws {
        let g = try group("newKey")
        let generated = list(g["generated"])
        XCTAssertGreaterThan(generated.count, 40)
        for item in generated {
            let rest = Parity.bytes(item["rest"])
            XCTAssertEqual(NewOwnerKey.generate(rest: rest), str(item["key"]), "\(item)")
            var source = ScriptedRandom(bytes: rest)
            XCTAssertEqual(NewOwnerKey.generate(using: &source), str(item["key"]), "the injected source draws the five bytes in order")
        }
        for item in list(g["removable"]) {
            XCTAssertEqual(NewOwnerKey.removable(offered: bool(item["offered"]), accepted: bool(item["accepted"])), bool(item["removable"]))
        }
        for item in list(g["offer"]) {
            let o = NewOwnerKey.offer(str(item["record"]), savedMac: str(item["savedMac"]), address: str(item["address"]))
            XCTAssertEqual(o.rawValue, str(item["offer"]), "\(item)")
        }
        for item in list(g["afterRefusal"]) {
            let r = str(item["record"])
            XCTAssertEqual(NewOwnerKey.afterRefusal(r, address: str(item["address"])), str(item["after"]), "\(item)")
            XCTAssertEqual(NewOwnerKey.offered(r), bool(item["offered"]), "\(item)")
            XCTAssertEqual(NewOwnerKey.tie(r), str(item["tie"]), "\(item)")
        }
        for item in list(g["merged"]) {
            XCTAssertEqual(NewOwnerKey.merged(str(item["here"]), str(item["incoming"])), str(item["merged"]), "\(item)")
        }
        for item in list(g["gate"]) {
            XCTAssertEqual(NewKeyGate.continueEnabled(storeReady: bool(item["storeReady"]), notInNaveeTicked: bool(item["ticked"])),
                           bool(item["enabled"]))
        }
    }

    final class FakeRecords: NewOwnerKey.Records {
        var memory: [String: String] = [:], disk: [String: String] = [:]
        var failures: [Int] = []
        var writes = 0
        struct DiskError: Error {}
        func get(_ key: String) -> String? { memory[key] }
        func write(_ key: String, _ value: String?) throws -> Bool {
            let mode = writes < failures.count ? failures[writes] : 0
            writes += 1
            memory[key] = value
            if mode == 2 { throw DiskError() }
            if mode == 1 { return false }
            disk[key] = value
            return true
        }
    }

    func testMadeKeyRecordWritesMatchJava() throws {
        let scripts = list(try group("newKey")["records"])
        XCTAssertEqual(scripts.count, 60)
        let key = NewOwnerKey.key("p1")
        for script in scripts {
            let r = FakeRecords()
            r.failures = script["failures"] as! [Int]
            for step in list(script["steps"]) {
                let op = str(step["op"])!, address = str(step["address"]), savedMac = str(step["savedMac"])
                let result: String
                switch op {
                case "recordNew": result = String(NewOwnerKey.recordNew(r, profileId: "p1"))
                case "offerTo": result = NewOwnerKey.offerTo(r, profileId: "p1", savedMac: savedMac, address: address).rawValue
                default: result = String(NewOwnerKey.refusedBy(r, profileId: "p1", address: address))
                }
                XCTAssertEqual(result, str(step["result"]), "\(step)")
                XCTAssertEqual(r.memory[key], str(step["memory"]), "\(step)")
                XCTAssertEqual(r.disk[key], str(step["disk"]), "\(step)")
                XCTAssertEqual(r.writes, int(step["writes"]), "\(step)")
            }
        }
    }

    /// NewOwnerKey.offerToAll (#989 F03): a made key's and a typed key's records on one profile, every pair of records,
    /// saved address and address, with the writes scripted across both stores (none failing, the first failing, the
    /// second throwing): the result, and each store's memory and disk after, as Java.
    func testOfferToAllMatchesJava() throws {
        let cases = list(try group("newKey")["offerToAll"])
        XCTAssertEqual(cases.count, 750)
        let key = NewOwnerKey.key("p1")
        final class Shared { var count = 0 }
        /// One store whose writes follow the shared script.
        final class Scripted: NewOwnerKey.Records {
            let inner = FakeRecords(), shared: Shared, faults: [Int]
            init(_ shared: Shared, _ faults: [Int]) { self.shared = shared; self.faults = faults }
            func get(_ key: String) -> String? { inner.get(key) }
            func write(_ key: String, _ value: String?) throws -> Bool {
                let mode = shared.count < faults.count ? faults[shared.count] : 0
                shared.count += 1
                inner.failures = [mode]; inner.writes = 0
                return try inner.write(key, value)
            }
        }
        for item in cases {
            let shared = Shared(), faults = item["faults"] as! [Int]
            let stores = [Scripted(shared, faults), Scripted(shared, faults)]
            for (n, first) in [str(item["first"]), str(item["second"])].enumerated() where first != nil {
                stores[n].inner.memory[key] = first; stores[n].inner.disk[key] = first
            }
            let result = NewOwnerKey.offerToAll(stores, profileId: "p1", savedMac: str(item["savedMac"]), address: str(item["address"]))
            XCTAssertEqual(result.rawValue, str(item["result"]), "\(item)")
            for n in 0..<2 {
                XCTAssertEqual(stores[n].inner.memory[key], str(item["memory\(n)"]), "memory \(n): \(item)")
                XCTAssertEqual(stores[n].inner.disk[key], str(item["disk\(n)"]), "disk \(n): \(item)")
            }
            XCTAssertEqual(shared.count, int(item["writes"]), "\(item)")
        }
        // With one store, offerToAll is offerTo, for every record, saved address and address.
        for record in [nil, NewOwnerKey.MADE, NewOwnerKey.OFFERED, "AA:BB:CC:DD:EE:01", "AA:BB:CC:DD:EE:02"] {
            for saved in ["", "AA:BB:CC:DD:EE:01"] {
                for address in [nil, "", "AA:BB:CC:DD:EE:01", "aa:bb:cc:dd:ee:01", "AA:BB:CC:DD:EE:02"] {
                    let x = FakeRecords(), y = FakeRecords()
                    if let record { x.memory[key] = record; x.disk[key] = record; y.memory[key] = record; y.disk[key] = record }
                    XCTAssertEqual(NewOwnerKey.offerTo(x, profileId: "p1", savedMac: saved, address: address),
                                   NewOwnerKey.offerToAll([y], profileId: "p1", savedMac: saved, address: address))
                    XCTAssertEqual(x.disk, y.disk)
                }
            }
        }
    }

    // MARK: the made-key prompt

    func testMadeKeyPromptMatchesJava() throws {
        let g = try group("madeKeyPrompt")
        for item in list(g["due"]) {
            let made = bool(item["madeHere"]), id = str(item["profileId"]), identity = str(item["identity"])
            let mac = str(item["savedMac"]), shown = str(item["shownFor"])
            XCTAssertEqual(MadeKeyPrompt.due(madeHere: made, profileId: id, identity: identity, savedMac: mac, shownFor: shown),
                           bool(item["due"]), "\(item)")
            XCTAssertEqual(MadeKeyPrompt.dueOnHome(owedFor: shown, profileId: id, madeKey: made, identity: identity, savedMac: mac),
                           bool(item["dueOnHome"]), "\(item)")
        }
        for item in list(g["mayBeOwed"]) {
            XCTAssertEqual(MadeKeyPrompt.mayBeOwed(newKeyRoute: bool(item["newKeyRoute"]), generatedId: str(item["generatedId"]),
                                                   shownFor: str(item["shownFor"]), dismissedHere: bool(item["dismissedHere"])),
                           bool(item["owed"]), "\(item)")
        }
        for item in list(g["home"]) {
            let h = MadeKeyPrompt.home(profileLoaded: bool(item["profileLoaded"]), due: bool(item["due"]), mayBeOwed: bool(item["mayBeOwed"]),
                                       waitedMs: long(item["waitedMs"]))
            XCTAssertEqual(h.rawValue, int(item["home"]), "\(item)")
        }
        for item in list(g["owedStale"]) {
            XCTAssertEqual(MadeKeyPrompt.owedStale(profileExists: bool(item["profileExists"]), madeKey: bool(item["madeKey"])), bool(item["stale"]))
        }
        for item in list(g["wait"]) {
            let t = long(item["elapsedMs"])
            XCTAssertEqual(MadeKeyPrompt.secondsLeft(elapsedMs: t), int(item["secondsLeft"]), "\(item)")
            XCTAssertEqual(MadeKeyPrompt.doneEnabled(elapsedMs: t, backupSaved: bool(item["backupSaved"])), bool(item["done"]), "\(item)")
        }
        for item in list(g["rows"]) {
            let identity = str(item["identity"])
            XCTAssertEqual(MadeKeyPrompt.oneRow(identity), str(item["oneRow"]))
            XCTAssertEqual(MadeKeyPrompt.twoRows(identity), str(item["twoRows"]))
            XCTAssertEqual(MadeKeyPrompt.firstRow(identity), str(item["firstRow"]))
            XCTAssertEqual(MadeKeyPrompt.spoken(identity), str(item["spoken"]))
        }
        let c = g["constants"] as! [String: Any]
        XCTAssertEqual(MadeKeyPrompt.SHOWN, str(c["shown"]))
        XCTAssertEqual(MadeKeyPrompt.OWED, str(c["owed"]))
        XCTAssertEqual(MadeKeyPrompt.WAIT_SECONDS, int(c["waitSeconds"]))
        XCTAssertEqual(MadeKeyPrompt.HOME_WAIT_MS, Int64(int(c["homeWaitMs"])))
    }

    // MARK: Find it nearby

    func testFindNearbyRulesMatchJava() throws {
        let g = try group("findNearby")
        for item in list(g["eligible"]) {
            let mac = str(item["savedMac"]), serial = str(item["savedSerial"])
            XCTAssertEqual(FindNearby.eligible(savedMac: mac, savedSerial: serial), bool(item["eligible"]))
            XCTAssertEqual(FindNearby.offerRow(savedMac: mac, savedSerial: serial), bool(item["row"]))
            let home = item["home"] as! [Bool]
            for bits in 0..<64 {
                let b = (0..<6).map { bits >> $0 & 1 != 0 }
                XCTAssertEqual(FindNearby.offerHome(savedMac: mac, savedSerial: serial, wanted: b[0], stuck: b[1], connected: b[2],
                                                    simulating: b[3], recording: b[4], pending: b[5]), home[bits], "\(item) \(bits)")
            }
            let still = item["stillWanted"] as! [Bool]
            var i = 0
            for tapped in [nil, "p1", "p2"] as [String?] {
                for bits in 0..<16 {
                    let b = (0..<4).map { bits >> $0 & 1 != 0 }
                    XCTAssertEqual(FindNearby.homeFindStillWanted(tappedFor: tapped, activeId: "p1", savedMac: mac, savedSerial: serial,
                                                                  connected: b[0], simulating: b[1], recording: b[2], pending: b[3]), still[i])
                    i += 1
                }
            }
        }
        for item in list(g["counts"]) {
            let reason = FindNearby.Reason(rawValue: str(item["reason"])!)!
            XCTAssertEqual(FindNearby.counts(reason, neverConnected: bool(item["neverConnected"])), bool(item["counts"]), "\(item)")
        }
        for item in list(g["connect"]) {
            let saved = str(item["savedMac"]), picked = str(item["picked"])
            XCTAssertEqual(FindNearby.ordinaryConnect(savedMac: saved, picked: picked), bool(item["ordinary"]), "\(item)")
            XCTAssertEqual(FindNearby.mayConnect(savedMac: saved, picked: picked, confirmedFind: str(item["confirmedFind"])), bool(item["may"]), "\(item)")
        }
        for item in list(g["pick"]) {
            let step = FindNearby.pick(savedMac: str(item["savedMac"]), savedSerial: str(item["savedSerial"]), picked: str(item["picked"]),
                                       savedElsewhere: bool(item["savedElsewhere"]), confirmed: bool(item["confirmed"]))
            XCTAssertEqual(step.rawValue, str(item["step"]), "\(item)")
        }
        for item in list(g["serial"]) {
            XCTAssertEqual(FindNearby.serial(saved: str(item["saved"]), received: str(item["received"])).rawValue, str(item["serial"]), "\(item)")
        }
        for item in list(g["unreadable"]) {
            XCTAssertEqual(FindNearby.serialUnreadable(error: int(item["error"]), dataLength: int(item["length"])), bool(item["unreadable"]))
        }
        let signal = g["signal"] as! [Int]
        for (i, rank) in signal.enumerated() { XCTAssertEqual(FindNearby.signalRank(i - 127), rank, "rssi \(i - 127)") }
        for item in list(g["models"]) {
            let pid = str(item["pid"]), marker = int(item["marker"]), serial = str(item["serial"])
            XCTAssertEqual(FindNearby.modelId(pid, marker: marker), str(item["modelId"]), "\(item)")
            XCTAssertEqual(FindNearby.family(pid), str(item["family"]), "\(item)")
            XCTAssertEqual(FindNearby.captureModelId(pid, marker: marker, serial: serial), bool(item["capture"]), "\(item)")
            XCTAssertEqual(FindNearby.liveModelId(pid, marker: marker, serial: serial, savedPid: "25382"), str(item["live"]), "\(item)")
            XCTAssertEqual(FindNearby.liveModelId(pid, marker: marker, serial: serial, savedPid: nil), str(item["liveNoSaved"]), "\(item)")
            let d = DeviceDescriptor.of(serial: serial, advertisedPid: pid, advertisedWallMs: (pid ?? "").isEmpty ? 0 : 1)
            XCTAssertEqual(FindNearby.family(d), str(item["savedFamily"]), "\(item)")
            let same = item["sameModel"] as! [Bool]
            for (i, family) in ([nil, "", "2538", "2546"] as [String?]).enumerated() {
                XCTAssertEqual(FindNearby.sameModel(family: family, pid: pid), same[i], "\(item) \(family ?? "nil")")
            }
        }
    }

    private func heard(_ value: Any) -> FindNearby.Heard? {
        guard let h = value as? [String: Any] else { return nil }
        return FindNearby.Heard(mac: str(h["mac"]), rssi: int(h["rssi"]), pid: str(h["pid"]), savedElsewhere: bool(h["savedElsewhere"]))
    }

    func testFindSheetsMatchJava() throws {
        let sheets = list(try group("findNearby")["sheets"])
        XCTAssertEqual(sheets.count, 80)
        for item in sheets {
            let heardList = (item["heard"] as! [Any]).map(heard)
            let sheet = FindNearby.sheet(heardList, savedMac: str(item["savedMac"]), family: str(item["family"]))
            // Java's indexOf finds the first equal entry; Heard has value equality here as Java's reference equality there,
            // so compare the entries themselves.
            let expected = (item["shown"] as! [Int]).map { heardList[$0]! }
            XCTAssertEqual(sheet.shown, expected, "\(item)")
            XCTAssertEqual(sheet.hidden, int(item["hidden"]), "\(item)")
            XCTAssertEqual(sheet.preselected, str(item["preselected"]), "\(item)")
        }
    }

    func testTimeoutTallyMatchesJava() throws {
        let scripts = try group("findNearby")["timeouts"] as! [[[String: Any]]]
        XCTAssertEqual(scripts.count, 40)
        for script in scripts {
            var t = FindNearby.Timeouts()
            for step in script {
                switch str(step["op"])! {
                case "attempt": t.attempt(str(step["id"]))
                case "active": t.active(str(step["id"]))
                case "home": t.home(bool(step["shown"]))
                case "connected": t.connected()
                default:
                    t.failed(str(step["id"]), attemptMac: str(step["attemptMac"]), savedMac: str(step["savedMac"]),
                             reason: FindNearby.Reason(rawValue: str(step["reason"])!)!, neverConnected: bool(step["neverConnected"]))
                }
                let after = step["after"] as! [Any]
                var i = 0
                for q in ["p1", "p2", "", nil] as [String?] {
                    XCTAssertEqual(t.count(q), after[i] as! Int, "\(step)")
                    XCTAssertEqual(t.homeCount(q), after[i + 1] as! Int, "\(step)")
                    XCTAssertEqual(t.stuck(q), after[i + 2] as! Bool, "\(step)")
                    XCTAssertEqual(t.stuckOnHome(q), after[i + 3] as! Bool, "\(step)")
                    i += 4
                }
            }
        }
    }

    func testFindFlowsSaveOnlyOnASerialMatch() throws {
        let flows = list(try group("findNearby")["flows"])
        XCTAssertGreaterThan(flows.count, 1000)
        var saved = 0
        for item in flows {
            let reply = (item["reply"] as? String).map { Hex.bytes($0)! }
            let f = FindNearby.findOutcome(savedMac: "AA:BB:CC:DD:EE:01", savedSerial: str(item["savedSerial"]), picked: str(item["picked"]),
                                           savedElsewhere: bool(item["savedElsewhere"]), confirmed: bool(item["confirmed"]),
                                           ownerCheck: FindNearby.OwnerCheck(rawValue: int(item["ownerCheck"]))!, serialReply: reply,
                                           statusRead: true, otherSaved: false)
            XCTAssertEqual(f.step.rawValue, str(item["step"]), "\(item)")
            XCTAssertEqual(f.sendsKey, bool(item["sendsKey"]), "\(item)")
            XCTAssertEqual(f.received, str(item["received"]), "\(item)")
            XCTAssertEqual(f.outcome.rawValue, str(item["outcome"]), "\(item)")
            XCTAssertEqual(f.savesAddress, bool(item["savesAddress"]), "\(item)")
            if f.savesAddress { saved += 1 }
        }
        XCTAssertGreaterThan(saved, 0)
    }

    // MARK: proximity

    static let request = MutationGate.Request(.set, ProximityFollowUp.KEY, 1)

    func testProximityJudgeMatchesJava() throws {
        let g = try group("proximity")
        for item in list(g["judge"]) {
            let r = ProximityFollowUp.afterDrop(key: ProximityFollowUp.KEY, sent: true, guided: false, reconnect: true, profileId: "p1",
                                                serial: str(item["serial"]), request: Self.request, target: int(item["target"]), ack: true,
                                                sentMs: 500, nowMs: 1000, completion: nil)!
            let now = Int64(int(item["nowMs"]))
            XCTAssertEqual(r.expired(nowMs: now), bool(item["expired"]), "\(item)")
            XCTAssertEqual(r.judge(profileId: str(item["profile"]), serial: str(item["nowSerial"]), read: optInt(item["read"]), nowMs: now).rawValue,
                           str(item["verdict"]), "\(item)")
        }
        for item in list(g["verdicts"]) {
            let r = ProximityFollowUp.afterDrop(key: ProximityFollowUp.KEY, sent: true, guided: false, reconnect: true, profileId: "p1",
                                                serial: "N25380000US123456", request: Self.request, target: int(item["target"]), ack: false,
                                                sentMs: 0, nowMs: 0, completion: nil)!
            let v = ProximityFollowUp.Verdict(rawValue: str(item["verdict"])!)!
            XCTAssertEqual(r.result(v, read: optInt(item["read"])).map(SetupEnglish.result), str(item["result"]), "\(item)")
            XCTAssertEqual(r.notice(v).map(SetupEnglish.notice), str(item["notice"]), "\(item)")
            XCTAssertEqual(r.outcome(v)?.rawValue, str(item["outcome"]), "\(item)")
            XCTAssertEqual(r.success(v), bool(item["success"]), "\(item)")
        }
        for item in list(g["afterDrop"]) {
            let r = ProximityFollowUp.afterDrop(key: str(item["key"]), sent: bool(item["sent"]), guided: bool(item["guided"]),
                                                reconnect: bool(item["reconnect"]), profileId: str(item["profile"]), serial: "N25380000US123456",
                                                request: bool(item["request"]) ? Self.request : nil, target: 1, ack: true, sentMs: 100,
                                                nowMs: 200, completion: nil)
            XCTAssertEqual(r != nil, bool(item["recheck"]), "\(item)")
            XCTAssertEqual(ProximityFollowUp.unconfirmedOnDrop(key: str(item["key"]), sent: bool(item["sent"]), guided: bool(item["guided"])),
                           bool(item["unconfirmed"]), "\(item)")
            if let r {
                XCTAssertEqual(r.droppedMs, Int64(int(item["droppedMs"])))
                XCTAssertEqual(r.sentMs, Int64(int(item["sentMs"])))
            }
        }
        for item in list(g["closed"]) {
            let key = str(item["key"]), sent = bool(item["sent"]), guided = bool(item["guided"])
            let reconnecting = bool(item["reconnecting"]), native = bool(item["nativeDrop"])
            let closed = ProximityFollowUp.closedResult(key: key, sent: sent, guided: guided, reconnecting: reconnecting, nativeDrop: native)
            XCTAssertEqual(SetupEnglish.closed(closed), str(item["result"]), "\(item)")
            let notices = item["notices"] as! [String]
            for more in 0..<4 {
                let n = ProximityFollowUp.dropNotice(text: "Send failed", pending: more & 1 != 0, key: key, sent: sent, guided: guided,
                                                     reconnecting: reconnecting, nativeDrop: native, retrying: more & 2 != 0)
                XCTAssertEqual(SetupEnglish.drop(n), notices[more], "\(item) \(more)")
                if let k = n.form.textKey {
                    let rendered = n.form == .native ? TextCatalog.render(k, language: "en")
                        : TextCatalog.render(k, language: "en", args: [TextArg.text(n.text)])
                    XCTAssertEqual(rendered, notices[more], "the catalog key's English is Java's text: \(k)")
                }
            }
        }
        for item in list(g["rows"]) {
            let prox = optInt(item["proximity"]), bits = int(item["bits"])
            let b = (0..<5).map { bits >> $0 & 1 != 0 }
            let note = ProximityFollowUp.sectionNote(owner: b[0], ready: b[1], proximity: prox, paired: b[2], rechecking: b[3], pairingEnded: b[4])
            XCTAssertEqual(note.map(SetupEnglish.note), str(item["note"]), "\(item)")
            XCTAssertEqual(ProximityFollowUp.switchEnabled(owner: b[0], busy: b[1], proximity: prox, paired: b[2], pinOn: b[3]), bool(item["switch"]))
            XCTAssertEqual(ProximityFollowUp.pairEnabled(owner: b[0], busy: b[1], paired: b[2], pinOn: b[3], proximity: prox), bool(item["pair"]))
            XCTAssertEqual(SetupEnglish.note(ProximityFollowUp.pairingEndedNotice(attempted: b[0], proximity: prox)), str(item["pairingEnded"]))
            XCTAssertEqual(SetupEnglish.paired(ProximityFollowUp.pairedNoticeSaysOn(proximity: prox)), str(item["paired"]))
            XCTAssertEqual(ProximityFollowUp.pinReadFirst(value: prox ?? 2, pinFresh: b[0]), bool(item["pinReadFirst"]))
        }
        for item in list(g["scripts"]) {
            let r = ProximityFollowUp.afterDrop(key: ProximityFollowUp.KEY, sent: true, guided: bool(item["guided"]), reconnect: bool(item["reconnect"]),
                                                profileId: "p1", serial: "N25380000US123456", request: Self.request, target: int(item["target"]),
                                                ack: bool(item["ack"]), sentMs: Int64(int(item["sentMs"])), nowMs: Int64(int(item["dropMs"])),
                                                completion: nil)
            XCTAssertEqual(r != nil, bool(item["recheck"]), "\(item)")
            guard let r else { continue }
            let read = optInt(item["read"])
            let v = r.judge(profileId: str(item["profile"]), serial: str(item["serial"]), read: read, nowMs: Int64(int(item["readAtMs"])))
            XCTAssertEqual(v.rawValue, str(item["verdict"]), "\(item)")
            XCTAssertEqual(r.result(v, read: read).map(SetupEnglish.result), str(item["result"]), "\(item)")
            XCTAssertEqual(r.success(v), bool(item["success"]), "\(item)")
        }
    }

    // MARK: release

    func testReleaseMatchesJava() throws {
        let g = try group("release")
        for item in list(g["afterDrop"]) {
            let o = OwnerRelease.afterDrop(sent: bool(item["sent"]), nativeDrop: bool(item["nativeDrop"]), adapterOn: bool(item["adapterOn"]),
                                           code: int(item["code"]), sentMs: 10_000, dropMs: 10_000 + Int64(int(item["afterMs"])))
            XCTAssertEqual(o.rawValue, str(item["outcome"]), "\(item)")
            XCTAssertEqual(OwnerRelease.forgetsProfile(o), bool(item["forgets"]))
            XCTAssertEqual(OwnerRelease.holds(o), bool(item["holds"]))
        }
        for item in list(g["reply"]) { XCTAssertEqual(OwnerRelease.reply(status: int(item["status"])).rawValue, str(item["outcome"])) }
        let unanswered = g["unanswered"] as! [String]
        XCTAssertEqual(OwnerRelease.unanswered(sent: false).rawValue, unanswered[0])
        XCTAssertEqual(OwnerRelease.unanswered(sent: true).rawValue, unanswered[1])
        XCTAssertEqual([0, 1, -1].map { OwnerRelease.offered(role: $0) }, g["offered"] as! [Bool])
        XCTAssertEqual((0..<4).map { ReleaseHolds.cardLine(current: $0 & 1 != 0, held: $0 & 2 != 0) }, g["cardLine"] as! [Bool])
        let c = g["constants"] as! [String: Any]
        XCTAssertEqual(OwnerRelease.KEY, str(c["key"]))
        XCTAssertEqual(OwnerRelease.CMD, int(c["cmd"]))
        XCTAssertEqual(OwnerRelease.QUICK_DROP_MS, Int64(int(c["quickDropMs"])))
        XCTAssertEqual(ReleaseHolds.HELD, str(c["held"]))
        XCTAssertEqual(ReleaseHolds.OWED, str(c["owed"]))
        XCTAssertEqual(ReleaseHolds.PREFERENCES, str(c["preferences"]))
    }

    func testReleaseHoldsOverScriptsMatchJava() throws {
        let scripts = try group("release")["holds"] as! [[[String: Any]]]
        XCTAssertEqual(scripts.count, 60)
        for script in scripts {
            var savedHeld: [String] = [], savedOwed: [String] = []
            var saves = 0
            let store: ReleaseHolds.Store = { held, owed in savedHeld = held; savedOwed = owed; saves += 1 }
            var holds = ReleaseHolds(savedHeld: nil, savedOwed: nil, store: store)
            var profiles = ["p1", "p2", "p3"]
            for step in script {
                let id = str(step["id"])
                switch str(step["op"])! {
                case "release":
                    let o = OwnerRelease.Outcome(rawValue: str(step["outcome"])!)!
                    holds.ended(id, releaseSent: o == .NOT_CONFIRMED)
                    if OwnerRelease.forgetsProfile(o), let id {
                        profiles.removeAll { $0 == id }
                        holds.end(id)
                    }
                case "asked": holds.asked(id)
                case "reconnect": holds.end(id)
                case "forget": if let id { profiles.removeAll { $0 == id } }
                case "relaunch": holds = ReleaseHolds(savedHeld: savedHeld, savedOwed: savedOwed, store: store)
                case "add": if let id, !id.isEmpty, !profiles.contains(id) { profiles.append(id) }
                default: holds.prune(profiles)
                }
                XCTAssertEqual(profiles, step["profiles"] as! [String], "\(step)")
                XCTAssertEqual(holds.owed(profiles), str(step["owed"]), "\(step)")
                let held = step["held"] as! [Bool]
                for (i, q) in (["p1", "p2", "p3", "", nil] as [String?]).enumerated() { XCTAssertEqual(holds.held(q), held[i], "\(step)") }
                let retries = step["retries"] as! [Bool]
                for (i, q) in ["p1", "p2", "p3"].enumerated() {
                    XCTAssertEqual(holds.retries(q, releaseSent: false), retries[2 * i], "\(step)")
                    XCTAssertEqual(holds.retries(q, releaseSent: true), retries[2 * i + 1], "\(step)")
                }
                XCTAssertEqual(savedHeld, step["savedHeld"] as! [String], "\(step)")
                XCTAssertEqual(savedOwed, step["savedOwed"] as! [String], "\(step)")
                XCTAssertEqual(saves, int(step["saves"]), "\(step)")
            }
        }
    }

    // MARK: the PIN rules

    private func pinFrame(_ cmd: Int, _ data: [UInt8]) throws -> Frame {
        var packet: [UInt8] = [0x55, 0xaa, 0, UInt8(cmd), UInt8(data.count)] + data
        packet.append(UInt8(packet.reduce(0) { ($0 + Int($1)) & 255 }))
        packet += [0xfe, 0xfd]
        return try Wire.parse(packet)
    }

    func testPinRulesMatchJava() throws {
        let g = try group("pin")
        let replies = list(g["parse"])
        for item in replies {
            let frame = try pinFrame(int(item["cmd"]), Parity.bytes(item["data"]))
            let owner = bool(item["owner"])
            do {
                let p = try PinRules.parsePin(frame, ownerAuthenticated: owner)
                XCTAssertEqual(p.status, item["status"] as? Int, "\(item)")
                XCTAssertEqual(p.enabled, item["enabled"] as? Bool, "\(item)")
                XCTAssertEqual(p.configured, item["configured"] as? Bool, "\(item)")
            } catch let refusal as PinRules.Refusal {
                XCTAssertEqual(refusal == .pinOwner ? "owner" : "unexpected", str(item["refused"]), "\(item)")
            }
            let readback = item["readback"] as! [Any]
            var i = 0
            for pin in [nil, "1234", "9999", "1235", "123", "12345", "12a4", "\u{661}234"] as [String?] {
                for enabled in [false, true] {
                    do {
                        let m = try PinRules.readbackMatches(frame, expectedEnabled: enabled, expectedPin: pin.map { Array($0) }, ownerAuthenticated: owner)
                        XCTAssertEqual(m, readback[i] as? Bool, "\(item) \(pin ?? "nil") \(enabled)")
                    } catch {
                        XCTAssertEqual("owner", readback[i] as? String, "\(item)")
                    }
                    i += 1
                }
            }
        }
        for item in list(g["set"]) {
            let refusal = PinRules.setPinRefusal(str(item["digits"]), ownerAuthenticated: bool(item["owner"]))
            XCTAssertEqual(refusal?.textKey, str(item["refused"]), "\(item)")
            if let frame = str(item["frame"]) {
                // Java built it: Swift only checks that it would. The bytes, for the screens' pull request: 0x63 [1, 1, d1..d4].
                XCTAssertNil(refusal)
                XCTAssertEqual(Hex.bytes(frame)![3], 0x63)
            }
        }
        for item in list(g["enable"]) {
            let refusal = PinRules.enablePinRefusal(enabled: bool(item["enabled"]), ownerAuthenticated: bool(item["owner"]),
                                                    existingPinKnown: bool(item["known"]))
            XCTAssertEqual(refusal?.textKey, str(item["refused"]), "\(item)")
        }
        let parsed = replies.filter { int($0["cmd"]) == 0x7a && bool($0["owner"]) }.map { try? PinRules.parsePin(try pinFrame(0x7a, Parity.bytes($0["data"])), ownerAuthenticated: true) }
        for item in list(g["proximity"]) {
            let index = int(item["pin"])
            let state: PinRules.PinState? = index < 0 ? nil : parsed[index]
            if index >= 0 { XCTAssertNotNil(state, "Java skips the replies it can't parse") }
            let refusal = PinRules.setProximityRefusal(enabled: bool(item["enabled"]), ownerAuthenticated: bool(item["owner"]),
                                                       bonded: bool(item["bonded"]), pin: state)
            XCTAssertEqual(refusal?.textKey, str(item["refused"]), "\(item)")
        }
        for refusal in PinRules.Refusal.allCases where refusal != .unexpectedReply {
            XCTAssertTrue(TextCatalog.has(refusal.textKey), refusal.textKey)
        }
    }
}

extension SetupParityTests {
    /// The frames setup and security send, byte for byte, and how the iPhone's session admits each today. The owner check
    /// (with a made key too) and the lock duration are VoltKit's own builders and must equal Java's bytes. Release, the
    /// PIN and proximity unlock have no builder in VoltKit (ios/README.md): their bytes are recorded for the screens' pull
    /// request, checked here against Java's encoding, and the session's gate refuses every one of them.
    func testFramesMatchJavaAndTheSessionRefusesTheUnported() throws {
        let frames = list(try json()["frames"])
        XCTAssertGreaterThan(frames.count, 40)
        var named: [String: [UInt8]] = [:]
        for item in frames {
            let name = str(item["name"])!, bytes = Parity.bytes(item["bytes"])
            named[name] = bytes
            XCTAssertEqual(MutationGate.mayTransmit(bytes, nil), bool(item["mayTransmitUnadmitted"]), name)
            XCTAssertEqual(MutationGate.mayTransmit(bytes, bytes), bool(item["mayTransmitAdmitted"]), name)
            XCTAssertEqual(ScooterCommands.sensitiveCommand(Int(bytes[3])), bool(item["sensitive"]), name)
            let parts = name.split(separator: " ").map(String.init)
            switch parts[0] {
            case "auth":
                let built = try Wire.auth(identity: Hex.bytes(parts[1])!, keyIndex: Int(parts[2])!, role: Int(parts[3])!)
                XCTAssertEqual(built, bytes, "VoltKit's owner check equals Java's: \(name)")
                XCTAssertTrue(MutationGate.mayTransmit(built, nil), "the owner check always passes the gate")
            case "lockExpiry":
                XCTAssertEqual(try ScooterCommands.set("lock_expiry", Int(parts[1])!), bytes, "the lock duration: the ordinary gated change")
                XCTAssertFalse(MutationGate.mayTransmit(bytes, nil), "only as the one admitted change")
            default:
                // Java's encoding (a length byte, the data, the sum, FE FD), rebuilt from the frame's own parts.
                let lengthPresent = bytes.count != 7
                let data: [UInt8] = lengthPresent ? Array(bytes[5..<(bytes.count - 3)]) : []
                XCTAssertEqual(Wire.encode(cmd: Int(bytes[3]), data: data, lengthPresent: lengthPresent, flag: 0), bytes, name)
            }
        }
        // Release 0x50 [1]; PIN set 0x63 [1, 1, d1..d4], enable 0x63 [e, 0, 0, 0, 0, 0], read 0x7A; proximity 0x61 [v].
        XCTAssertEqual(named["release"], [0x55, 0xaa, 0x00, 0x50, 0x01, 0x01, 0x51, 0xfe, 0xfd])
        XCTAssertEqual(named["readPin"]?[3], 0x7a)
        XCTAssertEqual(named["proximity on"]?[3], 0x61)
        for name in ["release", "setPin 1234", "enablePin on", "enablePin off", "proximity on", "proximity off"] {
            XCTAssertFalse(MutationGate.mayTransmit(named[name]!, nil), "\(name): never without an admitted change")
        }
        // Only the Security page's own builders make them (SecurityWrites.swift, through their gate kinds): the read policy
        // has no PIN read, and the plain builder still refuses the PIN and proximity.
        XCTAssertNil(ReadCommand(rawValue: 0x7a))
        XCTAssertThrowsError(try ScooterCommands.set("pin", 1))
        XCTAssertThrowsError(try ScooterCommands.set("proximity_key", 1))
        XCTAssertThrowsError(try ScooterCommands.set("proximity_key", 0))
        XCTAssertEqual(WireCommands.ownerRelease(), named["release"])
        XCTAssertEqual(WireCommands.pinRead(), named["readPin"])
        XCTAssertEqual(try WireCommands.pinSet("1234"), named["setPin 1234"])
        XCTAssertEqual(try WireCommands.pinEnable(true), named["enablePin on"])
        XCTAssertEqual(try WireCommands.pinEnable(false), named["enablePin off"])
        XCTAssertEqual(try WireCommands.proximity(true), named["proximity on"])
        XCTAssertEqual(try WireCommands.proximity(false), named["proximity off"])
    }
}

/// Java's English for the cases ProximityFollowUp returns (test-only: the app's words come from the catalog).
enum SetupEnglish {
    static func onOff(_ v: Int) -> String { v == 1 ? "on" : "off" }
    static func result(_ r: ProximityFollowUp.Result) -> String {
        switch r {
        case .confirmedAfterReconnect: return "Confirmed after the scooter reconnected"
        case .readsOther(let v): return "Not confirmed: after reconnecting the scooter reads " + onOff(v)
        case .reconnectedWithoutReport: return "Not confirmed: the scooter reconnected without reporting proximity unlock"
        case .didNotReconnectInTime: return "Not confirmed: the scooter did not reconnect in time"
        case .disconnectedBeforeCheck: return "Not confirmed: disconnected before the scooter could be checked"
        }
    }
    static func notice(_ n: ProximityFollowUp.Notice) -> String {
        switch n {
        case .confirmed(let on): return "Proximity unlock " + (on ? "on" : "off") + ", confirmed."
        case .notConfirmed: return "Proximity unlock change not confirmed"
        }
    }
    static func closed(_ c: ProximityFollowUp.Closed) -> String {
        switch c {
        case .cancelledBeforeSending: return "Cancelled before sending"
        case .cancelledAfterDisconnection: return "Cancelled after disconnection"
        case .reconnecting: return "Sent; the connection dropped. Reconnecting to confirm"
        case .reconnectingNative: return "Sent; the scooter may have restarted Bluetooth. Reconnecting to confirm"
        case .notChecked: return "Not confirmed: disconnected before the scooter could be checked"
        }
    }
    static func drop(_ n: ProximityFollowUp.DropNotice) -> String {
        switch n.form {
        case .plain: return n.text
        case .retrying: return n.text + " · retrying"
        case .changeCancelled: return n.text + " · change cancelled"
        case .notConfirmed: return n.text + " · change not confirmed"
        case .reconnecting: return n.text + " · reconnecting to confirm"
        case .native: return "Scooter may have restarted Bluetooth · reconnecting to confirm"
        }
    }
    static func note(_ n: ProximityFollowUp.Note) -> String {
        switch n {
        case .reconnecting:
            return "The connection dropped after the change was sent; some scooters restart Bluetooth here. Reconnecting to confirm…"
        case .notPaired: return "Proximity unlock is on, but this phone isn't paired. Pair it here, or turn proximity unlock off."
        case .pairingEnded: return "Pairing didn't finish, and proximity unlock is still on. Pair again, or turn proximity unlock off."
        case .pairingInactive: return "Bluetooth pairing is not active."
        }
    }
    static func paired(_ on: Bool) -> String {
        on ? "Phone paired. Proximity unlock is on." : "Phone paired. You can now enable proximity unlock."
    }
}

/// The holds and records these rules keep are on the same side of backups on the iPhone as on Android (BackupRegistry).
final class SetupStateBackupSideTests: XCTestCase {
    func testThisPhonesStateNeverTravels() {
        for (namespace, key) in [("app_settings", ReleaseHolds.HELD), ("app_settings", ReleaseHolds.OWED), ("app_settings", MadeKeyPrompt.OWED),
                                 ("onboarding", MadeKeyPrompt.SHOWN), ("app_settings", "key_backup" + "p1")] {
            let rule = PrefsRegistry.rule(namespace, key)
            XCTAssertNotNil(rule, key)
            XCTAssertNil(rule?.category, "\(key) is this phone's state: never exported, never restored")
        }
        // A made key's record travels with its profile (Scooters & setup keys), as on Android.
        XCTAssertEqual(PrefsRegistry.rule("app_settings", NewOwnerKey.key("p1"))?.category, .scooters)
    }
}
