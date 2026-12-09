// Replays ios/Parity/backup-planner-v1.json (tests/ParityExportBackupPlanner.java): VoltKit's restore planner gives
// Java's destinations and plans in every field, and Java's refusals in Android's words, for every phone variant and
// request; applying the Swift plan leaves the store as Java's does. The staged folder is built from Java's staging
// (no backup encryption), so everything runs on Linux.
import XCTest
@testable import VoltKit

final class BackupPlannerParityTests: XCTestCase {
    static var golden: [String: Any] = try! Parity.load("backup-planner-v1.json")
    var json: [String: Any] { Self.golden }
    var blobs: [String: String] { json["blobs"] as! [String: String] }
    var variants: [[String: Any]] { json["variants"] as! [[String: Any]] }
    var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("volt-planner-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: scratch) }

    func pairs(_ value: Any?) -> [[String]] { value as! [[String]] }
    func map(_ value: Any?) -> [String: String] { Dictionary(uniqueKeysWithValues: pairs(value).map { ($0[0], $0[1]) }) }
    func ordered(_ value: Any?) -> OrderedMap<String>? {
        guard let d = value as? [String: String] else { return nil }
        var m = OrderedMap<String>()
        for (k, v) in d.sorted(by: { $0.key < $1.key }) { m.put(k, v) }
        return m
    }

    /// The variant's phone, with Java's staged folder in its work folder, staged again by VoltKit's finish.
    func phone(_ variant: [String: Any], _ name: String) throws -> (BackupRestoreStore, BackupPrepared) {
        try Self.phone(variant, name, scratch: scratch)
    }
    /// The same, for other test classes (DataSafetyPort208Tests), in a folder of theirs.
    static func phone(_ variant: [String: Any], _ name: String, scratch: URL) throws -> (BackupRestoreStore, BackupPrepared) {
        let json = golden, blobs = golden["blobs"] as! [String: String]
        func pairs(_ value: Any?) -> [[String]] { value as! [[String]] }
        let store = try BackupRestoreStore(scratch.appendingPathComponent(name))
        try store.materialise(pairs(variant["phone"]), blobs: blobs)
        let directory = store.work.appendingPathComponent("stage-" + BackupRestoreStore.stageId)
        for pair in pairs(json["staged"]) {
            let url = directory.appendingPathComponent(pair[0])
            if pair[0].hasSuffix("/") { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); continue }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(base64Encoded: blobs[pair[1]]!)!.write(to: url)
        }
        let p = json["prepared"] as! [String: Any]
        var table = OrderedMap<BackupSource>()
        for s in p["sources"] as! [[String]] { table.put(s[0], BackupSource(id: s[0], name: s[1], serial: s[2])) }
        let prefs = try BackupPreferences.decode([UInt8](Data(base64Encoded: p["preferences"] as! String)!))
        let present = BackupArchive.CATEGORIES.filter { (p["categories"] as! [String: Int])[$0] != nil }
        let prepared = try BackupArchive.finish(store, p["kind"] as! String, directory, directory.appendingPathComponent("data"), (p["created"] as! NSNumber).int64Value,
                                                p["complete"] as! Bool, present, prefs, table, p["fileCount"] as! Int, (p["totalBytes"] as! NSNumber).int64Value)
        prepared.appVersionCode = Int32(p["appVersionCode"] as! Int)
        return (store, prepared)
    }

    func testStagedFolderReadsAsJavaStagedIt() throws {
        let (_, prepared) = try phone(variants[0], "staged")
        let p = json["prepared"] as! [String: Any]
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: prepared.categories.entries.map { ($0.key, $0.value) }), p["categories"] as! [String: Int])
        XCTAssertEqual(prepared.sources.map { [$0.id, $0.name, $0.serial] }, p["sources"] as! [[String]])
        XCTAssertEqual(prepared.profiles.map(\.id), p["profiles"] as! [String])
        XCTAssertEqual(prepared.orphans, p["orphans"] as! [String])
        XCTAssertEqual(prepared.history, p["history"] as! [String])
        for (mine, theirs) in [(prepared.rides, p["rides"]), (prepared.charges, p["charges"])] {
            let java = theirs as! [[String: Any]]
            XCTAssertEqual(mine.count, java.count)
            for (r, j) in zip(mine, java) {
                XCTAssertEqual([r.id, r.path, r.profile], [j["id"] as! String, j["path"] as! String, j["profile"] as! String])
                XCTAssertEqual([r.wall, r.mono], [(j["wall"] as! NSNumber).int64Value, (j["mono"] as! NSNumber).int64Value])
                XCTAssertEqual(r.readable, j["readable"] as! Bool); XCTAssertEqual(r.group, j["group"] as! [String])
            }
        }
    }

    func testInventoryAndHasDataMatchJava() throws {
        for variant in variants {
            let name = variant["name"] as! String
            let (store, _) = try phone(variant, "inventory-" + name)
            let inventory = try BackupArchive.inventory(store)
            let java = variant["inventory"] as! [String: [NSNumber]]
            XCTAssertEqual(inventory.keys, BackupArchive.CATEGORIES)
            for (category, counts) in inventory.entries { XCTAssertEqual(counts, java[category]!.map(\.int64Value), "\(name) \(category)") }
            XCTAssertEqual(BackupArchive.hasData(store), variant["hasData"] as! Bool, name)
        }
    }

    /// Every request: Java's destinations, its plan in every field (or its refusal), the re-associated staged files,
    /// and the store after applying the Swift plan.
    func testPlansMatchJavaInEveryField() throws {
        var plans = 0, refusals = 0, applied = 0, datedCharges = 0
        for variant in variants {
            let name = variant["name"] as! String
            for (i, request) in (variant["requests"] as! [[String: Any]]).enumerated() {
                let label = "\(name) #\(i) \(request["categories"]!) replace \(request["replace"]!)"
                let (store, prepared) = try phone(variant, "plan-\(name)-\(i)")
                let categories = request["categories"] as! [String], replace = request["replace"] as! Bool
                if let java = request["destinations"] as? [[String: Any]] {
                    let mine = try BackupArchive.destinations(store, prepared, categories)
                    XCTAssertEqual(mine.count, java.count, label)
                    for (d, j) in zip(mine, java) {
                        XCTAssertEqual([d.source, d.name], [j["source"] as! String, j["name"] as! String], label)
                        XCTAssertEqual(d.suggested, j["suggested"] as? String, label)
                        XCTAssertEqual(d.addable, j["addable"] as! Bool, label); XCTAssertEqual(d.accountMatches, j["accountMatches"] as! [String], label)
                    }
                } else if let refusal = request["destinationsRefusal"] as? String {
                    XCTAssertThrowsError(try BackupArchive.destinations(store, prepared, categories)) { XCTAssertEqual(($0 as? BackupError)?.english, refusal, label) }
                }
                let chosen = ordered(request["used"])
                if let refusal = request["refusal"] as? String {
                    refusals += 1
                    let before = try store.state()
                    XCTAssertThrowsError(try BackupArchive.plan(store, prepared, categories, replace: replace, chosen: chosen), label) {
                        XCTAssertEqual(($0 as? BackupError)?.english, refusal, label)
                    }
                    XCTAssertEqual(try store.state(), before, "\(label): a refused plan touches nothing")
                    continue
                }
                plans += 1
                let plan = try BackupArchive.plan(store, prepared, categories, replace: replace, chosen: chosen)
                let j = request["plan"] as! [String: Any]
                XCTAssertEqual(plan.replace, j["replace"] as! Bool, label); XCTAssertEqual(plan.history, j["history"] as! Bool, label)
                XCTAssertEqual(plan.categories, j["categories"] as! [String], label)
                XCTAssertEqual(plan.mapping.dictionary, j["mapping"] as! [String: String], label)
                XCTAssertEqual(plan.historyMapping.dictionary, j["historyMapping"] as! [String: String], label)
                XCTAssertEqual(plan.additions, j["additions"] as! [String], label)
                // Android's "Online map: on" follows Android's tile switches; the iPhone's follows its own map (AppleMaps), which
                // no Android backup turns on (AppleMapsTests checks both ways).
                XCTAssertEqual(plan.lines, (j["lines"] as! [String]).filter { $0 != "Online map: on" }, label)
                let bytes = try BackupPreferences.encode(plan.preferences, namespaces: plan.preferences.keys)
                XCTAssertEqual(Data(bytes).base64EncodedString(), j["preferences"] as! String, "\(label): the settings it writes")
                XCTAssertEqual(plan.preferences.keys, BackupPreferences.namespaces.filter { plan.preferences.contains($0) }, "\(label): registry order")
                // The staged journals, re-associated as Java's plan did.
                let stage = "no_backup/app-data-transfer/stage-00000000-0000-0000-0000-000000000000/"
                let staged = try store.tree().filter { $0.key.hasPrefix(stage) }
                XCTAssertEqual(Dictionary(uniqueKeysWithValues: staged.map { (String($0.key.dropFirst(stage.count)), $0.value) }), map(request["stagedAfter"]), label)
                // The staged charges keep their modification time through re-association (Java's reassignJournal).
                let times = request["chargeTimes"] as! [String: NSNumber]
                for (file, ms) in times {
                    XCTAssertEqual(BackupArchive.lastModifiedMs(prepared.data.appendingPathComponent("files/charge-recordings/" + file)), ms.int64Value, "\(label): \(file)'s date")
                    datedCharges += 1
                }
                // Stable: planning again gives the same plan.
                XCTAssertTrue(plan.same(try BackupArchive.plan(store, prepared, categories, replace: replace, chosen: chosen)), label)
                try BackupTransaction.apply(store, plan, planner: VoltBackupPlanner())
                XCTAssertEqual(try store.state(), map(request["after"]), "\(label): the store after applying differs from Java's")
                applied += 1
            }
        }
        print("BackupPlannerParityTests: \(plans) plans, \(refusals) refusals, \(applied) applied, \(datedCharges) charge dates, all as Java")
        XCTAssertGreaterThan(datedCharges, 20)
        XCTAssertGreaterThanOrEqual(plans, 10); XCTAssertGreaterThanOrEqual(refusals, 6)
    }

    /// The owner-key rule, by variant: a Replace everything that would drop an owner key the backup lacks, with no saved
    /// backup of it, is refused in Android's words before anything is touched.
    func testOwnerKeyRule() throws {
        let refusal = TextCatalog.render("backup_engine_replace_owner_key_unsaved", language: "en")
        let expected: [String: Bool] = ["phone": true, "fresh": true, "key-lacking": false, "key-lacking-saved": true, "made-key": false, "key-held": true, "shared-identity": false,
                                         // Saved scooter text set aside (#993): a key only it holds guards until that text's backup was saved.
                                         "aside-key": false, "aside-key-saved": true, "aside-plain": true, "aside-listed": true]
        for variant in variants {
            let name = variant["name"] as! String
            let replaceAll = (variant["requests"] as! [[String: Any]]).first { ($0["replace"] as! Bool) && ($0["categories"] as! [String]).count == 7 }!
            XCTAssertEqual(replaceAll["refusal"] == nil, expected[name]!, "\(name): Java's answer")
            let (store, prepared) = try phone(variant, "owner-" + name)
            let before = try store.state()
            if expected[name]! {
                XCTAssertNoThrow(try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil), name)
            } else {
                XCTAssertThrowsError(try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil), name) {
                    XCTAssertEqual(($0 as? BackupError)?.english, refusal)
                }
                XCTAssertEqual(try store.state(), before, "\(name): nothing touched")
            }
        }
        // KeyBackups' fingerprint, as BackupArchiveTest pins it: C with key 0123456789AB → a70f0bfe98fb734c.
        XCTAssertEqual(KeyBackups.fingerprint("c0000000-0000-4000-8000-00000000000c", "0123456789AB"), "a70f0bfe98fb734c")
    }

    /// The plan is stable, and `same` tells a changed phone: a ride recorded, a setting changed, a scooter added.
    func testPlanTellsWhatChangedSinceTheReview() throws {
        let variant = variants.first { ($0["name"] as! String) == "phone" }!
        let request = (variant["requests"] as! [[String: Any]])[0]
        let chosen = ordered(request["used"])
        func fresh(_ name: String) throws -> (BackupRestoreStore, BackupPrepared, BackupPlan) {
            let (store, prepared) = try phone(variant, name)
            let plan = try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen)
            XCTAssertTrue(plan.same(try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen)), "stable")
            return (store, prepared, plan)
        }
        // A ride recorded since: one of the backup's rides is now on the phone (same file), so it is already here.
        var (store, prepared, plan) = try fresh("changed-ride")
        let ride = plan.additions.first { $0.hasPrefix("rides/") }!
        try FileManager.default.copyItem(at: prepared.data.appendingPathComponent("files/" + ride), to: store.files.appendingPathComponent(ride))
        XCTAssertFalse(plan.same(try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen)), "a ride recorded")
        // A setting changed since.
        (store, prepared, plan) = try fresh("changed-setting")
        var prefs = try store.preferences()
        var app = prefs["app_settings"]!; app.put("last_page", .string("charging")); prefs.put("app_settings", app)
        try store.write(prefs)
        XCTAssertFalse(plan.same(try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen)), "a setting changed")
        XCTAssertThrowsError(try BackupTransaction.apply(store, plan, planner: VoltBackupPlanner())) { XCTAssertEqual(($0 as? BackupError)?.code, .changed) }
        // A scooter added since.
        (store, prepared, plan) = try fresh("changed-scooter")
        prefs = try store.preferences()
        var profiles = prefs["profiles"]!
        guard case let .string(items)? = profiles["items"] else { return XCTFail("no scooters") }
        profiles.put("items", .string(String(items.dropLast()) + ",{\"id\":\"f0000000-0000-4000-8000-00000000000f\",\"name\":\"New\"}]"))
        prefs.put("profiles", profiles); try store.write(prefs)
        XCTAssertFalse(plan.same(try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen)), "a scooter added")
    }

    /// A plan whose staging was dismissed or applied can't be planned or applied again.
    func testConsumedOrDismissedStagingIsRefused() throws {
        let (store, prepared) = try phone(variants[0], "consumed")
        try BackupArchive.discard(store, prepared)
        XCTAssertThrowsError(try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil)) {
            XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_choose_backup_again")
        }
    }

    /// BackupSelectAllTest's cases.
    func testSelectAll() {
        XCTAssertTrue(BackupSelectAll.checked(shown: false, frozen: false, enabled: [true, false, true], checked: [true, false, true]), "a disabled empty box doesn't count")
        XCTAssertFalse(BackupSelectAll.checked(shown: true, frozen: false, enabled: [true, true], checked: [true, false]))
        XCTAssertTrue(BackupSelectAll.checked(shown: true, frozen: true, enabled: [false, false], checked: [false, true]), "frozen keeps a full selection")
        XCTAssertFalse(BackupSelectAll.checked(shown: false, frozen: true, enabled: [false, false], checked: [false, false]), "frozen keeps a partial one")
        XCTAssertTrue(BackupSelectAll.checked(shown: false, frozen: false, enabled: [], checked: []))
    }

    /// A made key's and a typed key's records through a restore, case for case as Java (#989 F01, F02): one staged backup
    /// of ten same-key profiles with every record, planned onto a fresh phone, the same ID with the same or another key, a
    /// chosen profile, two backup profiles onto one (both orders: the tie survives), and Replace everything. The records
    /// app_settings holds once the plan is applied under either prefix (setup_key_offer, made_owner_key), or the refusal.
    func testKeyTiesThroughARestoreMatchJava() throws {
        let ties = json["keyTies"] as! [String: Any]
        let p = ties["prepared"] as! [String: Any]
        let store = try BackupRestoreStore(scratch.appendingPathComponent("key-ties"))
        let directory = store.work.appendingPathComponent("stage-" + BackupRestoreStore.stageId)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("data"), withIntermediateDirectories: true)
        var table = OrderedMap<BackupSource>()
        for s in p["sources"] as! [[String]] { table.put(s[0], BackupSource(id: s[0], name: s[1], serial: s[2])) }
        let prefs = try BackupPreferences.decode([UInt8](Data(base64Encoded: p["preferences"] as! String)!))
        let present = BackupArchive.CATEGORIES.filter { (p["categories"] as! [String: Int])[$0] != nil }
        let prepared = try BackupArchive.finish(store, p["kind"] as! String, directory, directory.appendingPathComponent("data"),
                                                (p["created"] as! NSNumber).int64Value, p["complete"] as! Bool, present, prefs, table,
                                                p["fileCount"] as! Int, (p["totalBytes"] as! NSNumber).int64Value)
        prepared.appVersionCode = Int32(p["appVersionCode"] as! Int)
        let cases = ties["cases"] as! [[String: Any]]
        XCTAssertEqual(cases.count, 91)
        var survived = 0
        for item in cases {
            let phone = try BackupPreferences.decode([UInt8](Data(base64Encoded: item["phone"] as! String)!))
            try store.write(phone)
            let categories = item["categories"] as! [String]
            let label = "\(item["chosen"] ?? "replace")"
            do {
                let plan = try BackupArchive.plan(store, prepared, categories, replace: item["replace"] as! Bool, chosen: ordered(item["chosen"]))
                XCTAssertNil(item["refusal"], "Java refused: \(label)")
                // A plan holds only the namespaces it changes: an unchanged app_settings is this phone's.
                let app = plan.preferences["app_settings"] ?? phone["app_settings"] ?? OrderedMap()
                var records: [String: String] = [:]
                for (k, v) in app.entries where k.hasPrefix(NewOwnerKey.PREFIX) || k.hasPrefix(AccountKeyOffers.PREFIX) {
                    guard case let .string(text) = v else { XCTFail("a record that isn't text: \(k)"); continue }
                    records[k] = text
                }
                XCTAssertEqual(records, item["records"] as? [String: String], label)
                if records.values.contains("C0:FF:EE:00:00:0A") { survived += 1 }
            } catch {
                XCTAssertEqual((error as? BackupError)?.english, item["refusal"] as? String, label)
            }
        }
        XCTAssertGreaterThan(survived, 20, "the cases tie keys")
    }

    /// The record merges a plan applies, case for case as Java: a made key's record, the odometer record, and a
    /// maintenance document moved onto another scooter.
    func testRecordMergesMatchJava() {
        let records = json["records"] as! [String: Any]
        let made = records["madeKey"] as! [[Any]], odometer = records["odometer"] as! [[Any]], moved = records["moved"] as! [[Any]]
        func text(_ v: Any) -> String? { v as? String }
        for row in made { XCTAssertEqual(NewOwnerKeyRecord.merged(text(row[0]), text(row[1])), text(row[2]), "\(row)") }
        for row in odometer { XCTAssertEqual(OdometerRecord.merged(text(row[0]), text(row[1])), text(row[2]), "\(row)") }
        for row in moved {
            let value: BackupValue = (row[1] as? String).map { .string($0) } ?? .int(Int32(row[1] as! Int))
            let want: BackupValue = (row[2] as? String).map { .string($0) } ?? .int(Int32(row[2] as! Int))
            XCTAssertEqual(MaintenanceJson.movedToAnotherScooter(row[0] as! String, value), want, "\(row)")
        }
        XCTAssertEqual(made.count, 25); XCTAssertEqual(odometer.count, 36); XCTAssertEqual(moved.count, 6)
    }

    /// BackupArchiveTest's same-account owner file: a pairing file with only an owner key (no address, no serial) offers
    /// every saved scooter with that key and Add another, chooses none, refuses a scooter with another role, and onto
    /// either owner scooter changes nothing.
    func testOwnerFileWithAnAccountKey() throws {
        let store = try BackupRestoreStore(scratch.appendingPathComponent("owner"))
        try store.materialise(pairs(variants[0]["phone"]), blobs: blobs)
        let C = "c0000000-0000-4000-8000-00000000000c", A = "a0000000-0000-4000-8000-00000000000a", B = "b0000000-0000-4000-8000-00000000000b"
        func item(_ id: String, _ name: String, _ identity: String, _ serial: String, role: Int = 0) -> String {
            "{\"id\":\"\(id)\",\"name\":\"\(name)\",\"identity\":\"\(identity)\",\"role\":\(role),\"mac\":\"02:00:00:00:00:\(id.prefix(2))\",\"serial\":\"\(serial)\",\"lastConnected\":5,\"fw_controller\":\"1.2\"}"
        }
        var prefs = try store.preferences()
        var profiles = prefs["profiles"]!
        profiles.put("items", .string("[" + item(C, "Phone UT5", "0123456789AB", "SERIAL-A") + "," + item(B, "My N65i", "0123456789ab", "SERIAL-B")
                                      + "," + item(A, "Shared scooter", "0123456789AB", "SERIAL-C", role: 1) + "]"))
        prefs.put("profiles", profiles); try store.write(prefs)
        let before = try store.state()
        let file = scratch.appendingPathComponent("owner.json")
        try Data("{\"format\":\"navee-offline-owner-v1\",\"owner_identity\":\"0123456789AB\",\"role\":0,\"name\":\"Another owner scooter\"}".utf8).write(to: file)
        var last: String?
        for existing in [C, B] {
            let prepared = try BackupArchive.stage(store, file: file, password: nil)
            let d = try BackupArchive.destinations(store, prepared, ["scooters"])[0]
            XCTAssertNil(d.suggested); XCTAssertTrue(d.addable); XCTAssertEqual(d.accountMatches, [C, B], "both owner scooters offered, none chosen")
            XCTAssertNotEqual(d.source, last, "a new unbound import never collides"); last = d.source
            XCTAssertThrowsError(try BackupArchive.plan(store, prepared, ["scooters"], replace: false, chosen: nil))
            var onto = OrderedMap<String>(); onto.put(d.source, A)
            XCTAssertThrowsError(try BackupArchive.plan(store, prepared, ["scooters"], replace: false, chosen: onto)) {
                XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_choose_scooter_using_setup", "never onto a scooter with another role")
            }
            var chosen = OrderedMap<String>(); chosen.put(d.source, existing)
            let plan = try BackupArchive.plan(store, prepared, ["scooters"], replace: false, chosen: chosen)
            XCTAssertTrue(plan.lines.contains("Scooters: adds 0 · 1 already here"))
            try BackupTransaction.apply(store, plan, planner: VoltBackupPlanner())
            XCTAssertEqual(try store.state(), before, "onto either owner scooter nothing changes")
        }
        let adding = try BackupArchive.stage(store, file: file, password: nil)
        let add = try BackupArchive.destinations(store, adding, ["scooters"])[0]
        var chosen = OrderedMap<String>(); chosen.put(add.source, add.source)
        XCTAssertTrue(try BackupArchive.plan(store, adding, ["scooters"], replace: false, chosen: chosen).lines.contains("Scooters: adds 1 · 0 already here"))
    }

    /// A re-associated charge keeps its modification time to the millisecond, as Java's reassignJournal sets it on the
    /// new file before the rename (the date is set explicitly here; nothing depends on elapsed time).
    func testReassociatedChargeKeepsItsDate() throws {
        let (_, prepared) = try phone(variants[0], "charge-date")
        let charge = prepared.charges.first { $0.readable }!
        let file = prepared.data.appendingPathComponent("files/" + charge.path)
        for ms: Int64 in [1_000_000_000_123, 1_760_300_000_000, 1] {
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(ms) / 1000)], ofItemAtPath: file.path)
            XCTAssertEqual(BackupArchive.lastModifiedMs(file), ms)
            let target = ms == 1 ? charge.profile : "c0000000-0000-4000-8000-00000000000c"
            try BackupArchive.reassignCharge(file, target)
            XCTAssertEqual(ChargeLibrary.inspectJournal(try Data(contentsOf: file))?.profile, target)
            XCTAssertEqual(BackupArchive.lastModifiedMs(file), ms, "the date travels with the re-associated charge")
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path + ".mapping"))
        }
    }
}
