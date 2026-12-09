// The iPhone half of Android 2.0.8's data-safety fixes, each case as Android's own test states it:
// #958 and #985/#1000 (NightScheduleTest.rideFixFiniteAndJournalOrder, ChargeSessionStoreTest.recoveryEndsATornTailOnItsOwnLine),
// #961 (BackupArchiveTest.layoutKeepsRiding), #973 F01 (saveMovingAlong while an unreadable dashboard is kept),
// #972 item 2 (KeyBackupsTest: the guard fails closed on saved scooters the backup reader can't read),
// #967 (MaintenanceFieldsTest: the distance Save writes) and #981 (Feature.inSentence).
import XCTest
@testable import VoltKit

// MARK: - #958: the night place follows the newest ride by its START; a torn charge tail never joins the end marker

final class NightLastRideOrderTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("night-order-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    @discardableResult
    private func write(_ name: String, _ text: String, _ modified: Int64) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        XCTAssertTrue(RideFileTime.setModified(url, modified), "fixture: \(name)'s date")
        return url
    }

    func testANonFiniteFixIsSkipped() {
        let header = "event,wall_ms,monotonic_ms,a,b,c,d,e,f,g,h,i,j\nSTART,1,1,\n"
        for bad in ["NaN,-111.89", "40.76,NaN", "NaN,NaN", "Infinity,-111.89", "-Infinity,-111.89", "40.76,Infinity", "40.76,-Infinity"] {
            let p = NightPlaces.firstFix(header + "GPS,2,2," + bad + ",5\nGPS,3,3,40.76,-111.89,5\n")
            XCTAssertEqual(p?.latitude, 40.8, bad); XCTAssertEqual(p?.longitude, -111.9, bad)
            XCTAssertNil(NightPlaces.firstFix(header + "GPS,2,2," + bad + ",5\n"), "a non-finite fix alone gives no place (\(bad))")
        }
    }

    func testTheNewestRideIsTheNewestStart() throws {
        // A restore wrote the older ride last: its file is the newest, its START the oldest.
        try write("ride-old-phone.csv", "event,wall_ms,monotonic_ms\nSTART,1700000000000,5,\nGPS,1,1,10.04,20.04,5\n", 9_000_000)
        try write("ride-new-phone.csv", "event,wall_ms,monotonic_ms\nSTART,1800000000000,5,\nGPS,1,1,-33.87,151.21,9\n", 1_000_000)
        XCTAssertEqual(NightPlaces.lastRide(dir)?.latitude, -33.9, "after a restore scrambled the file dates, the ride that started last wins")
        // The newest five by START are read: a fix in the sixth newest is not used, whatever its file date.
        for i in 0..<NightPlaces.JOURNALS {
            try write("ride-n\(i)-phone.csv", "event,wall_ms,monotonic_ms\nSTART,\(1_900_000_000_000 + Int64(i)),5,\n", 1_000_000 + Int64(i))
        }
        XCTAssertNil(NightPlaces.lastRide(dir), "the five newest by START have no fix: the older ride's is not read")
        let plain = try write("ride-n0-phone.csv", "event,wall_ms,monotonic_ms\nSTART,1900000000000,5,\nGPS,1,1,51.5,-0.13,8\n", 1)
        XCTAssertEqual(NightPlaces.lastRide(dir)?.latitude, 51.5, "one of the newest five by START has a fix, though its file is the oldest")
        XCTAssertEqual(NightPlaces.startWall(plain), 1_900_000_000_000, "START's wall time")
        XCTAssertNil(NightPlaces.startWall(try write("x-phone.csv", "", 1)), "no START")
        XCTAssertNil(NightPlaces.startWall(try write("y-phone.csv", "event\nSTART,abc,1\n", 1)), "a malformed START")
        XCTAssertNil(NightPlaces.startWall(try write("z-phone.csv", "event\nSTART,17000", 1)), "a cut-off START")
        XCTAssertEqual(NightPlaces.startWall(try write("w-phone.csv", "event\r\nSTART,1700000000000,1\r\n", 1)), 1_700_000_000_000, "CRLF lines")
        XCTAssertNil(NightPlaces.startWall(try write("v-phone.csv", "event\nSTART,0,1\n", 1)), "a START at 0 is none")
        XCTAssertNil(NightPlaces.startWall(try write("u-phone.csv", "a\nb\nc\nSTART,1700000000000,1\n", 1)), "START past the first three lines")
        // A journal whose first write tore START (the next start repaired it and wrote a GAP) is placed by its first fix's
        // time (#958 r2 F01, #985 2b): a restore resets its file date, so an old torn ride restored last doesn't win.
        let torn = try write("ride-torn-phone.csv", "event,wall_ms,monotonic_ms\nGAP,1600000000000,5\nGPS,1600000000500,1,48.86,2.35,8\n", 2_000_000_000_000)
        XCTAssertEqual(NightPlaces.lastRide(dir)?.latitude, 51.5, "an old journal without START, restored last, is placed by its first fix, not its file date")
        XCTAssertEqual(NightPlaces.firstFixWall(torn), 1_600_000_000_500, "the first fix's wall time")
        try write("ride-torn-phone.csv", "event,wall_ms,monotonic_ms\nGAP,2000000000000,5\nGPS,2000000000500,1,48.86,2.35,8\n", 1)
        XCTAssertEqual(NightPlaces.lastRide(dir)?.latitude, 48.9, "a journal without START, newer by its first fix than every START, wins whatever its file date")
        // No readable fix time: the file date, as before.
        try write("ride-torn-phone.csv", "event,wall_ms,monotonic_ms\nGAP,2000000000000,5\nGPS,x,1,48.86,2.35,8\n", 2_000_000_000_000)
        XCTAssertEqual(NightPlaces.lastRide(dir)?.latitude, 48.9, "a journal without START or a fix time, newer by its file date than every START, wins")
        XCTAssertNil(NightPlaces.firstFixWall(try write("f1-phone.csv", "event\nGAP,5,5\n", 1)), "no GPS row")
        XCTAssertNil(NightPlaces.firstFixWall(try write("f2-phone.csv", "event\nGPS,0,1,1,1,1\nGPS,-5,1,1,1,1\nGPS,abc,1\nGPS,17", 1)),
                     "zero, negative, malformed and a torn last row")
        XCTAssertEqual(NightPlaces.firstFixWall(try write("f3-phone.csv", "event\nGPS,,1\nGPS,1700000000000,1,1,1,1\n", 1)), 1_700_000_000_000,
                       "then the first readable one")
        // #985 r1 F03 (#1000): one huge line (a corrupt restored journal) is read only up to READ_BYTES, never whole.
        let huge = String(repeating: "x", count: NightPlaces.READ_BYTES + 10)
        XCTAssertNil(NightPlaces.firstFixWall(try write("f4-phone.csv", "event\n" + huge + "\nGPS,1700000000000,1,1,1,1\n", 1)),
                     "a fix past READ_BYTES behind one huge line is not read")
        XCTAssertEqual(NightPlaces.firstFixWall(try write("f5-phone.csv", "event\n" + String(huge.prefix(NightPlaces.READ_BYTES / 2)) + "\nGPS,1700000000000,1,1,1,1\r\n", 1)),
                       1_700_000_000_000, "a fix after a long line within the budget, with CRLF")
        XCTAssertNil(NightPlaces.firstFixWall(try write("f6-phone.csv", "event\nGPS,1700000000000", 1)), "an unended wall time doesn't count")
        XCTAssertEqual(NightPlaces.firstFixWall(try write("f7-phone.csv", "event\nGPS,1700000000000,", 1)), 1_700_000_000_000,
                       "an unended last row counts once a comma ends its wall time")
    }

    func testEqualStartsFallBackToTheFileDateThenTheName() throws {
        try write("b-phone.csv", "event\nSTART,1800000000000,5,\nGPS,1,1,10.0,10.0,5\n", 2_000)
        try write("a-phone.csv", "event\nSTART,1800000000000,5,\nGPS,1,1,20.0,20.0,5\n", 1_000)
        XCTAssertEqual(NightPlaces.lastRide(dir)?.latitude, 10.0, "the same START: the newer file first")
        try write("a-phone.csv", "event\nSTART,1800000000000,5,\nGPS,1,1,20.0,20.0,5\n", 2_000)
        XCTAssertEqual(NightPlaces.lastRide(dir)?.latitude, 20.0, "the same START and date: by name")
    }
}

final class ChargeRecoveryTornTailTests: XCTestCase {
    typealias Store = ChargeSessionStore
    static let WALL: Int64 = 1_800_000_000_000, MONO: Int64 = 1_000_000
    private var dirs: [URL] = []
    override func tearDown() { for d in dirs { try? FileManager.default.removeItem(at: d) } }

    private func frame(_ offset: Int64, soc: Double) -> Store.Frame {
        let mono = Self.MONO + offset
        func v(_ x: Double) -> Store.Value { Store.Value(x, mono: mono, source: 0x72) }
        return Store.Frame(wall: Self.WALL + offset, mono: mono, state: v(1), soc: v(soc), voltage: v(50), current: v(-2), temperature: nil)
    }

    /// A recording a process death left open after two samples, its journal rewritten as `tail` makes it; the folder.
    private func interrupted(_ tail: (String) -> String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("charge-torn-" + UUID().uuidString)
        dirs.append(dir)
        let recorder = ChargeRecorder(library: try ChargeLibrary(directory: dir))
        try recorder.start(profile: "one", charger: .stock, wall: Self.WALL, mono: Self.MONO)
        XCTAssertTrue(try recorder.sample(frame(0, soc: 50)), "fixture: first sample")
        XCTAssertTrue(try recorder.sample(frame(10_000, soc: 51)), "fixture: second sample")
        let active = try XCTUnwrap(try FileManager.default.contentsOfDirectory(atPath: dir.path).first { $0.hasSuffix(".active") })
        let url = dir.appendingPathComponent(active)
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        XCTAssertTrue(text.hasSuffix("\n"), "fixture: a whole journal ends with a newline")
        try Data(tail(text).utf8).write(to: url)
        return dir
    }
    private func journal(_ dir: URL) throws -> String {
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(names.count, 1, "one journal")
        return String(decoding: try Data(contentsOf: dir.appendingPathComponent(names[0])), as: UTF8.self)
    }
    private func recordings(_ dir: URL) throws -> [Store.HistorySession] { try ChargeLibrary(directory: dir).recordings("one") }

    func testRecoveryEndsATornTailOnItsOwnLine() throws {
        // A torn row: the second sample cut short, no newline. One torn line makes the whole recording unreadable, so it goes.
        var dir = try interrupted { String($0.dropLast(12)) }
        var got = try recordings(dir)
        XCTAssertEqual(got.count, 1); XCTAssertEqual(got.first?.stop, .interrupted); XCTAssertEqual(got.first?.points.count, 1)
        XCTAssertTrue(try journal(dir).hasSuffix("\nend,INTERRUPTED\n"), "torn sample: the end marker is a line of its own")
        XCTAssertEqual(try journal(dir).split(separator: "\n").count, 3, "header, one sample, the marker")
        // No newline at the end of a whole row: it is kept, and the marker starts on the next line.
        dir = try interrupted { String($0.dropLast()) }
        got = try recordings(dir)
        XCTAssertEqual(got.count, 1); XCTAssertEqual(got.first?.stop, .interrupted); XCTAssertEqual(got.first?.points.count, 2)
        // A clean journal: only the marker is added.
        var clean = ""
        dir = try interrupted { clean = $0; return $0 }
        got = try recordings(dir)
        XCTAssertEqual(got.first?.points.count, 2)
        XCTAssertEqual(try journal(dir), clean + "end,INTERRUPTED\n", "clean journal: unchanged, then the marker")
        // A stop's end line cut short: it goes, and the recording ends INTERRUPTED (it was unreadable before).
        dir = try interrupted { $0 + "end,COMPL" }
        got = try recordings(dir)
        XCTAssertEqual(got.count, 1); XCTAssertEqual(got.first?.stop, .interrupted); XCTAssertEqual(got.first?.points.count, 2)
        XCTAssertFalse(try journal(dir).contains("COMPL"), "a torn end line is replaced")
        // A stop's whole end line that lost its newline keeps its reason, with no second end line.
        dir = try interrupted { $0 + "end,COMPLETE" }
        got = try recordings(dir)
        XCTAssertEqual(got.first?.stop, .complete, "a whole end line keeps its reason")
        XCTAssertFalse(try journal(dir).contains("INTERRUPTED"))
        // Only a torn header: nothing to repair; the bytes stay, ended, and recovery goes on.
        dir = try interrupted { _ in "charge-v2,one,STO" }
        _ = try ChargeLibrary(directory: dir)
        XCTAssertEqual(try journal(dir), "charge-v2,one,STO\nend,INTERRUPTED\n", "a journal with no whole line is only ended")
    }

    /// No room for the newline (#958 r1 F01): the library still opens, and the whole end line keeps its reason. Root (a
    /// Linux container) can write a read-only file, so the case is skipped there.
    func testANewlineThatCantBeWrittenDoesntStopTheLibraryOpening() throws {
        let dir = try interrupted { $0 + "end,COMPLETE" }
        let name = try XCTUnwrap(try FileManager.default.contentsOfDirectory(atPath: dir.path).first)
        let url = dir.appendingPathComponent(name)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        if FileManager.default.isWritableFile(atPath: url.path) { throw XCTSkip("read-only files are writable here (root)") }
        let got = try recordings(dir)
        XCTAssertEqual(got.count, 1); XCTAssertEqual(got.first?.stop, .complete)
    }
}

// MARK: - #961: a layout file replaces only Widgets Home's keys; #973 F01: learning the model keeps an unreadable dashboard

final class LayoutFileKeepsRidingTests: XCTestCase {
    static let C = "c0000000-0000-4000-8000-00000000000c"
    static let ridingLayout = "riding_layout_v1_", ridingScale = "riding_power_scale_v1_"
    private var scratch: URL!
    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("volt-layout-riding-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: scratch) }

    /// The planner parity's "phone" (Phone UT5, profile C), with a riding layout and power scale for C.
    private func phone() throws -> BackupRestoreStore {
        let golden = BackupPlannerParityTests.golden
        let variant = (golden["variants"] as! [[String: Any]]).first { $0["name"] as? String == "phone" }!
        let store = try BackupRestoreStore(scratch.appendingPathComponent("phone"))
        try store.materialise(variant["phone"] as! [[String]], blobs: golden["blobs"] as! [String: String])
        var prefs = try store.preferences()
        var app = prefs["app_settings"] ?? OrderedMap<BackupValue>()
        app.put(Self.ridingLayout + Self.C, .string("{\"phone\":\"riding C\"}"))
        app.put(Self.ridingScale + Self.C, .string("{\"phone\":\"scale C\"}"))
        app.put("dashboard_slot_v1_" + Self.C + "_1", .string("old slot"))
        prefs.put("app_settings", app)
        try store.write(prefs)
        return store
    }

    /// A layout file as BackupArchive.layout stages it: one dashboard and its columns, under the layout source.
    private func layoutFile(_ store: BackupRestoreStore) throws -> BackupPrepared {
        var app = OrderedMap<BackupValue>()
        app.put("dashboard_columns", .int(3))
        app.put("dashboard_v1_" + BackupArchive.LAYOUT_SOURCE, .string("[{\"id\":\"Synthetic\"}]"))
        app.put("dashboard_slot_v1_" + BackupArchive.LAYOUT_SOURCE + "_0", .string("Shared slot"))
        app.put("dashboard_empty_example_v1_" + BackupArchive.LAYOUT_SOURCE, .boolean(false))
        var prefs = BackupPrefs(); prefs.put("app_settings", app)
        var table = OrderedMap<BackupSource>()
        table.put(BackupArchive.LAYOUT_SOURCE, BackupSource(id: BackupArchive.LAYOUT_SOURCE, name: "Layout file", serial: ""))
        let directory = try BackupArchive.newStage(store)
        let data = directory.appendingPathComponent("data"); try BackupFiles.mkdir(data)
        return try BackupArchive.finish(store, "layout", directory, data, 0, false, ["dashboards"], prefs, table, 0, 100)
    }

    func testALayoutFileKeepsTheRidingLayoutAndPowerScale() throws {
        let store = try phone()
        let prepared = try layoutFile(store)
        var chosen = OrderedMap<String>(); chosen.put(BackupArchive.LAYOUT_SOURCE, Self.C)
        let plan = try BackupArchive.plan(store, prepared, ["dashboards"], replace: false, chosen: chosen)
        let app = try XCTUnwrap(plan.preferences["app_settings"])
        XCTAssertEqual(app["dashboard_v1_" + Self.C], .string("[{\"id\":\"Synthetic\"}]"), "the layout file's dashboard replaces C's")
        XCTAssertEqual(app["dashboard_slot_v1_" + Self.C + "_0"], .string("Shared slot"))
        XCTAssertNil(app["dashboard_slot_v1_" + Self.C + "_1"], "its slots replace C's as a set")
        XCTAssertEqual(app["dashboard_columns"], .int(3))
        XCTAssertEqual(app[Self.ridingLayout + Self.C], .string("{\"phone\":\"riding C\"}"), "riding mode's layout stays")
        XCTAssertEqual(app[Self.ridingScale + Self.C], .string("{\"phone\":\"scale C\"}"), "the power scale stays")
        try BackupTransaction.apply(store, plan, planner: VoltBackupPlanner())
        let after = try XCTUnwrap(try store.preferences()["app_settings"])
        XCTAssertEqual(after[Self.ridingLayout + Self.C], .string("{\"phone\":\"riding C\"}"), "applied: riding layout kept")
        XCTAssertEqual(after[Self.ridingScale + Self.C], .string("{\"phone\":\"scale C\"}"), "applied: power scale kept")
    }
}

final class KeepUnreadableDashboardMoveAlongTests: XCTestCase {
    private let unreadable = "{not a dashboard"

    /// saveMovingAlong (learning the model's Setting tiles) never saves defaults over an unreadable stored dashboard; the
    /// rider's own change still does, and a readable dashboard still saves.
    func testLearningTheModelKeepsTheUnreadableStoredForm() {
        let s = MemoryDashboardStore()
        s.values["dashboard_v1_k1"] = .string(unreadable)
        s.values[DashboardConfig.columnKey] = .int(3)
        s.values["dashboard_empty_example_v1_k1"] = .bool(true)
        let config = DashboardConfig(store: s, profileId: "k1")
        XCTAssertTrue(config.keepingUnreadable)
        let model = Array(ModelTiles.defaultTiles.reversed())
        XCTAssertTrue(config.adaptSettingTiles(model))
        DashboardRestoreUndo.saveMovingAlong(config)
        XCTAssertEqual(s.values["dashboard_v1_k1"], .string(unreadable), "the stored form stays")
        XCTAssertTrue(config.keepingUnreadable)
        config.save()
        XCTAssertEqual(s.values["dashboard_v1_k1"], .string(config.widgetsJson()), "the rider's own save replaces it")

        let readable = MemoryDashboardStore()
        let plain = DashboardConfig(store: readable, profileId: "k2")
        XCTAssertFalse(plain.keepingUnreadable)
        XCTAssertTrue(plain.adaptSettingTiles(model))
        DashboardRestoreUndo.saveMovingAlong(plain)
        XCTAssertEqual(readable.values["dashboard_v1_k2"], .string(plain.widgetsJson()), "a readable dashboard still saves")
    }
}

// MARK: - #972 item 2: Replace everything guards keys in saved scooters the backup reader can't read

final class KeyBackupsSalvagedTests: XCTestCase {
    static let ID = "c0000000-0000-4000-8000-00000000000c", KEY = "0123456789AB"
    private let none: [BackupProfile] = []

    /// BackupTestStore.profileItem: a saved scooter as ScooterProfiles writes it.
    private func item(_ id: String, _ name: String, _ identity: String, _ serial: String) -> String {
        "{\"id\":\"\(id)\",\"name\":\"\(name)\",\"identity\":\"\(identity)\",\"role\":0,\"mac\":\"02:00:00:00:00:C0\",\"serial\":\"\(serial)\",\"lastConnected\":0}"
    }
    private func live(_ items: String?) -> BackupPrefs {
        var profiles = OrderedMap<BackupValue>()
        if let items { profiles.put("items", .string(items)) }
        var all = BackupPrefs(); all.put("profiles", profiles); all.put("app_settings", OrderedMap<BackupValue>())
        return all
    }
    private func parse(_ text: String) throws -> [BackupProfile] { try BackupProfiles.parse(.string(text)) }
    private var phone: String { "[" + item(Self.ID, "Phone UT5", Self.KEY, "SERIAL-C") + "]" }

    func testReadableListsAreUnchanged() throws {
        XCTAssertEqual(KeyBackups.dropped(live(phone), none).map(\.id), [Self.ID], "B2: an owner key the backup lacks")
        XCTAssertTrue(KeyBackups.dropped(live(phone), try parse(phone)).isEmpty, "B2: the backup holds it")
        XCTAssertTrue(KeyBackups.dropped(BackupPrefs(), none).isEmpty, "B1: no saved scooters")
        XCTAssertTrue(KeyBackups.dropped(live(nil), none).isEmpty, "B1: no list")
        XCTAssertTrue(KeyBackups.dropped(live("[]"), none).isEmpty, "B1: an empty list")
        var number = live(nil); var p = number["profiles"]!; p.put("items", .int(7)); number.put("profiles", p)
        XCTAssertTrue(KeyBackups.dropped(number, none).isEmpty, "B1: a list that isn't text holds no key")
    }

    func testAListNoReaderCanParseFailsClosed() throws {
        XCTAssertTrue(KeyBackups.dropped(live("[{broken"), none).isEmpty, "B3: unreadable with no key in it: Replace everything stays the way out")
        let cut = "[" + item(Self.ID, "Phone UT5", Self.KEY, "SERIAL-C") + ",{\"id\":\"d9\",\"identity\":\"0123456789AD\",\"role\":0,\"na"
        let torn = KeyBackups.dropped(live(cut), none)
        XCTAssertEqual(torn.map(\.identity), [Self.KEY, "0123456789AD"], "B3: both keys in it are guarded")
        XCTAssertEqual(torn.map(\.id), ["", ""], "with no ID"); XCTAssertEqual(torn.map(\.role), [0, 0], "as owner keys")
        let holding = try parse("[{\"id\":\"d9\",\"identity\":\"0123456789ad\",\"role\":0}," + item(Self.ID, "Other name", Self.KEY, "SERIAL-C") + "]")
        XCTAssertEqual(KeyBackups.dropped(live(cut), holding).count, 2, "B3: even a backup holding the same keys doesn't keep them")
        XCTAssertEqual(KeyBackups.dropped(live("[{\"identity\":\"0123456789AE\",\"role\":1,"), none).count, 1, "B3: even a key marked shared counts")
        XCTAssertEqual(KeyBackups.unreadable("\"0123456789AB\"\"0123456789AC\" \"0123456789A\" \"0123456789ABC\"").map(\.identity),
                       ["0123456789AB", "0123456789AC"], "only quoted twelve-hex-digit strings, side by side too")
    }

    func testEntriesTheStrictReaderSkipsAreReadLeniently() throws {
        // A brace in a name: the entry is skipped by the backup reader (lastConnected as text) but keeps its own ID.
        let braced = "[" + item(Self.ID, "Phone UT5", Self.KEY, "SERIAL-C") + ",{\"id\":\"d4\",\"name\":\"Bob {fast}\",\"identity\":\"0123456789AF\",\"role\":0,\"lastConnected\":\"soon\"}]"
        let b = KeyBackups.dropped(live(braced), none)
        XCTAssertEqual(b.map(\.id), [Self.ID, "d4"]); XCTAssertEqual(b.last?.identity, "0123456789AF")
        let keeps = try parse("[{\"id\":\"d4\",\"identity\":\"0123456789AF\",\"role\":0}," + item(Self.ID, "Phone UT5", Self.KEY, "SERIAL-C") + "]")
        XCTAssertTrue(KeyBackups.dropped(live(braced), keeps).isEmpty, "B5: the backup holding it under that ID keeps it (a safe restore isn't refused)")
        // An id and a shared role written inside a name are text, not the entry's.
        let spoof = "[{\"id\":\"d6\",\"name\":\"x {\\\"id\\\":\\\"spoof\\\",\\\"role\\\":1}\",\"identity\":\"0123456789B0\",\"role\":0,\"lastConnected\":\"soon\"}]"
        let sp = KeyBackups.dropped(live(spoof), none)
        XCTAssertEqual(sp.map(\.id), ["d6"]); XCTAssertEqual(sp.first?.role, 0)
        XCTAssertEqual(KeyBackups.dropped(live(spoof), try parse("[{\"id\":\"spoof\",\"identity\":\"0123456789B0\",\"role\":0}]")).count, 1,
                       "a backup under the ID in the name doesn't keep it")
        // A role nested in another field is no role: the entry's key is an owner key.
        let n = KeyBackups.dropped(live("[{\"id\":\"d7\",\"identity\":\"0123456789B1\",\"extra\":{\"role\":1},\"lastConnected\":\"soon\"}]"), none)
        XCTAssertEqual(n.map(\.id), ["d7"]); XCTAssertEqual(n.first?.role, 0)
        // Roles as text: "1" a shared key, "0" an owner's. The iPhone guards every key it holds (#724 r2), so both count
        // with no backup; a shared one is kept by any profile of that scooter with the key, an owner's only by an owner's.
        let sharedText = live("[{\"id\":\"d8\",\"identity\":\"0123456789B2\",\"role\":\"1\"}]")
        XCTAssertEqual(KeyBackups.dropped(sharedText, none).first?.role, 1)
        XCTAssertTrue(KeyBackups.dropped(sharedText, try parse("[{\"id\":\"d8\",\"identity\":\"0123456789B2\",\"role\":1}]")).isEmpty)
        let ownerText = live("[{\"id\":\"d8\",\"identity\":\"0123456789B2\",\"role\":\"0\"}]")
        XCTAssertEqual(KeyBackups.dropped(ownerText, try parse("[{\"id\":\"d8\",\"identity\":\"0123456789B2\",\"role\":1}]")).count, 1,
                       "an owner key isn't kept by a shared profile")
        // A role out of range (5): the iPhone still uses that key, so it fails closed as an owner key (Android leaves it).
        let five = KeyBackups.dropped(live("[{\"id\":\"d5\",\"identity\":\"0123456789B3\",\"role\":5}]"), none)
        XCTAssertEqual(five.map(\.id), ["d5"]); XCTAssertEqual(five.first?.role, 0)
        // An entry with no ID: its key fails closed, and no backup keeps a key with no ID.
        let noId = KeyBackups.dropped(live("[{\"identity\":\"0123456789AE\",\"role\":0}]"), none)
        XCTAssertEqual(noId.map(\.id), [""])
        XCTAssertEqual(KeyBackups.dropped(live("[{\"identity\":\"0123456789AE\",\"role\":0}]"), try parse("[{\"id\":\"x1\",\"identity\":\"0123456789AE\",\"role\":0}]")).count, 1)
        // A damaged entry with no key beside an owner key leaves that key guarded, and nothing else.
        let damaged = "[{\"id\":\"d1\",\"identity\":\"not a key\",\"role\":0}," + item(Self.ID, "Phone UT5", Self.KEY, "SERIAL-C") + ",{\"id\":7},{\"id\":\"d2\",\"role\":5}]"
        XCTAssertEqual(KeyBackups.dropped(live(damaged), none).map(\.id), [Self.ID], "B5d")
        XCTAssertThrowsError(try parse(damaged), "a backup's own list is still read strictly")
        let lenient = "[" + item(Self.ID, "Phone UT5", Self.KEY, "SERIAL-C") + ",{\"id\":\"d3\",\"identity\":\"0123456789AC\",\"role\":0,\"lastConnected\":\"soon\"}]"
        XCTAssertEqual(KeyBackups.dropped(live(lenient), none).map(\.id), [Self.ID, "d3"], "B5: a key only the lenient reading finds is guarded")
        // A duplicate of an entry already read (same ID and key) isn't counted twice.
        let twice = "[" + item(Self.ID, "Phone UT5", Self.KEY, "SERIAL-C") + "," + item(Self.ID, "Phone UT5", Self.KEY, "SERIAL-C") + "]"
        XCTAssertEqual(KeyBackups.salvaged(.string(twice), BackupProfiles.readable(.string(twice))).count, 0, "B5c")
    }

    /// Through the real plan (the planner parity's phone): this phone's list can't be read, or has an entry only the
    /// lenient reading reads, holding an owner key nothing saved: Replace everything is refused before anything is
    /// planned. With a backup of that key saved here, the readable-entry case can be reviewed; the unparseable one can't.
    func testReplaceEverythingRefusesThroughThePlan() throws {
        let golden = BackupPlannerParityTests.golden
        let variant = (golden["variants"] as! [[String: Any]]).first { $0["name"] as? String == "phone" }!
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("volt-salvaged-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let extra = "{\"id\":\"d3\",\"identity\":\"0123456789AC\",\"role\":0,\"lastConnected\":\"soon\"}"
        for (i, cut) in [true, false].enumerated() {
            let (store, prepared) = try BackupPlannerParityTests.phone(variant, "salvaged-\(i)", scratch: scratch)
            var prefs = try store.preferences()
            var profiles = prefs["profiles"]!
            guard case let .string(items)? = profiles["items"] else { return XCTFail("fixture: the phone's list") }
            let damaged = String(items.dropLast()) + "," + (cut ? String(extra.prefix(50)) : extra + "]")
            profiles.put("items", .string(damaged)); prefs.put("profiles", profiles)
            try store.write(prefs)
            let before = try store.preferences()
            XCTAssertThrowsError(try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES.filter { prepared.categories.contains($0) },
                                                        replace: true, chosen: nil), "cut \(cut)") {
                XCTAssertEqual(($0 as? BackupError)?.english, BackupError("backup_engine_replace_owner_key_unsaved").english)
            }
            XCTAssertEqual(try store.preferences(), before, "the refused review changed nothing")
            var saved = try store.preferences()
            var app = saved["app_settings"]!
            app.put(KeyBackups.key("d3"), .string(KeyBackups.fingerprint("d3", "0123456789AC") + "1763000000000"))
            saved.put("app_settings", app); try store.write(saved)
            let categories = BackupArchive.CATEGORIES.filter { prepared.categories.contains($0) }
            if cut {
                XCTAssertThrowsError(try BackupArchive.plan(store, prepared, categories, replace: true, chosen: nil),
                                     "a list no reader can parse: its keys fail closed even with a saved backup under an ID")
            } else {
                XCTAssertNoThrow(try BackupArchive.plan(store, prepared, categories, replace: true, chosen: nil),
                                 "with a backup of that key saved here, Replace everything can be reviewed")
            }
        }
    }
}

// MARK: - #967: the distance Save writes; #981: a control's name in a sentence

final class MaintenanceDistanceSaveTests: XCTestCase {
    private func parse(_ mark: String) -> (String) -> Double {
        { text in
            let plain = mark == "." ? text : text.replacingOccurrences(of: ".", with: "#").replacingOccurrences(of: mark, with: ".")
            return Double(plain).map { $0 >= 0 ? $0 : .nan } ?? .nan
        }
    }

    func testTheFieldIsFilledWithTheDecimalMarkItIsReadWith() {
        XCTAssertEqual(MaintenanceView.editNumber(310.66, decimalSeparator: ","), "310,7")
        XCTAssertEqual(MaintenanceView.editNumber(310.66, decimalSeparator: "."), "310.7")
        XCTAssertEqual(MaintenanceView.editNumber(500, decimalSeparator: ","), "500", "whole: no decimals")
        XCTAssertEqual(parse(",")(MaintenanceView.editNumber(310.66, decimalSeparator: ",")), 310.7, "a comma region reads it back as itself")
    }

    func testAnUntouchedDistanceKeepsItsKmAndAShortcutIsAChange() {
        let km = 500.123, units = MaintenanceView.unitsKm
        let filled = MaintenanceView.editNumber(MaintenanceView.fromKm(km, units), decimalSeparator: ",")
        XCTAssertEqual(MaintenanceView.distanceKm(filled, filled: filled, filledKm: km, units: units, parse: parse(",")), km,
                       "left as filled: the reminder's own distance, unrounded")
        XCTAssertEqual(MaintenanceView.distanceKm("600", filled: filled, filledKm: km, units: units, parse: parse(",")), 600, "typed: the typed number")
        XCTAssertEqual(MaintenanceView.distanceKm("500", filled: nil, filledKm: km, units: units, parse: parse(",")), 500,
                       "a shortcut (filled cleared) saves its exact value, even when it equals the prefill")
        XCTAssertTrue(MaintenanceView.distanceKm("abc", filled: filled, filledKm: km, units: units, parse: parse(",")).isNaN)
        let miles = MaintenanceView.distanceKm("100", filled: nil, filledKm: nil, units: "mi", parse: parse("."))
        XCTAssertEqual(miles, 100 * MaintenanceView.kmPerMile, "typed in miles: in km")
        let mileKm = 160.934
        let mileText = MaintenanceView.editNumber(MaintenanceView.fromKm(mileKm, "mi"), decimalSeparator: ".")
        XCTAssertEqual(MaintenanceView.distanceKm(mileText, filled: mileText, filledKm: mileKm, units: "mi", parse: parse(".")), mileKm,
                       "miles left as filled: the km it came from")
    }
}

final class ControlNameInSentenceTests: XCTestCase {
    func testEnglishLowerCasesAndOtherLanguagesKeepTheLabel() {
        // The label is worded when read (#1036 r1 F08): each language's sentence holds that language's label.
        for f in ScooterCommands.catalog() + ScooterCommands.oemOnly() {
            XCTAssertEqual(TextCatalog.withLanguage("en") { f.inSentence }, TextCatalog.withLanguage("en") { f.label.lowercased() }, f.key)
            let german = TextCatalog.withLanguage("de") { f.label }
            XCTAssertEqual(TextCatalog.withLanguage("de") { f.inSentence }, german, "\(f.key): the label's own case outside English")
            XCTAssertEqual(TextCatalog.withLanguage("de") { TestReviewPage.inSentence(f.key) }, german, "one rule for Trying too")
        }
        XCTAssertEqual(TextCatalog.withLanguage("en") { TextCatalog.string("ble_applying", ScooterCommands.find("cruise_control").inSentence) },
                       "Applying cruise control…")
    }
}
