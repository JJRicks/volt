// The home-screen widgets' data (Widgets/HomeWidgets.swift, Live/Shared/VoltWidgetSnapshot.swift): the snapshot is
// Home's own words for the active scooter and nothing else, a simulation never writes over it (dropping the real link
// turns it last seen), another scooter or a forgotten one clears both files, a replaced model's writer writes nothing,
// the timeline changes at the right moments, writes are paced (more slowly in the background), kept values are drawn
// as kept, and Volt's own links only navigate. No real time beyond a few run-loop turns; a synthetic key and the
// connection double only.
//
// The writer's clock is the test's own (`wall`): a fixed wall time, moved only by `clock` (settle), and the writer is
// told Volt is in front unless a test says otherwise. Read from the real clock and the app's real state, this class
// failed when run near midnight (the lock's 21 minutes crossed it) and when the host app wasn't active in a full suite
// (the background's longer freshness). `VOLT_TEST_CLOCK=HH:mm:ss` (xcodebuild: `TEST_RUNNER_VOLT_TEST_CLOCK`) starts
// the clock at another time of day, to prove the class at any hour.

import XCTest
import UIKit
import VoltKit
@testable import Volt

final class HomeWidgetsTests: XCTestCase {
    private let suite = "volt-home-widgets-tests"
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var folder: URL!
    private var transports: [ReachTransport] = []
    private let address = "02:00:00:00:00:61"
    /// The wall time when `clock` read `clockStartMs`: 12:00:00 on 4 Dec 2026 in the phone's zone (the zone the writer's
    /// "last seen" uses), or VOLT_TEST_CLOCK's time of day.
    private var wallStart: Date!
    private var clockStartMs: Int64 = 0
    /// The writer's clock: the fixed start, moved by `clock`.
    private var wall: Date { wallStart.addingTimeInterval(Double(clock.nowMs - clockStartMs) / 1000) }

    static func fixedWallStart(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = (environment["VOLT_TEST_CLOCK"] ?? "12:00:00").split(separator: ":").compactMap { Int($0) }
        let time = parts.count == 3 ? parts : [12, 0, 0]
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: time[0], minute: time[1], second: time[2]))!
    }

    override func setUp() {
        settings = UserDefaults(suiteName: suite)!
        settings.removePersistentDomain(forName: suite)
        clock = ManualScheduler()
        clockStartMs = clock.nowMs
        wallStart = HomeWidgetsTests.fixedWallStart()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite + "-group-" + UUID().uuidString, isDirectory: true)
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: address, advertisedPid: SimulationScene.advertisedPid,
                               serial: SimulationScene.serial)
        scooter.name = "Commuter"
        model.store.put(scooter)
        model.select(scooter.id)
        try? model.keys.save(SimulationScene.ownerKey, for: scooter.id)
        model.makeTransport = { [unowned self] _, scheduler in
            let t = ReachTransport(scheduler: scheduler, mode: .answer,
                                   candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!,
                                                               hardwareAddress: HardwareAddress(text: self.address)))
            self.transports.append(t)
            return t
        }
    }

    override func tearDown() {
        model.connection?.close()
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func settle(_ ms: Int64) {
        var left = ms
        while left > 0 { clock.advance(100); left -= 100; RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
    }

    private func connected() throws -> HomeWidgets {
        model.connect(scooter.id)
        settle(8_000)
        XCTAssertEqual(model.connection?.phase, .ready)
        return writer()
    }

    /// A writer on the test's clock, with Volt in front (a test that wants the background says so).
    private func writer() -> HomeWidgets {
        let widgets = HomeWidgets(model: model, folder: folder)
        widgets.now = { [unowned self] in self.wall }
        widgets.inFront = { true }
        return widgets
    }

    private var snapshotURL: URL { folder.appendingPathComponent(VoltWidgetStore.snapshotFile) }
    private var photoURL: URL { folder.appendingPathComponent(VoltWidgetStore.photoFile) }

    // MARK: what is written

    func testTheSnapshotIsHomesOwnWordsForTheActiveScooterAndNothingPrivate() throws {
        let widgets = try connected()
        var reloads = 0
        widgets.reload = { reloads += 1 }
        widgets.refresh()
        let s = try XCTUnwrap(VoltWidgetStore.read(folder))
        XCTAssertEqual(reloads, 1)
        XCTAssertEqual(s.name, "Commuter")
        let c = try XCTUnwrap(model.connection)
        let state = DashboardState(c)
        // The battery cell's own numbers and words (BatteryWidget, BatteryCellLook).
        let level = try XCTUnwrap(s.battery.percent)
        XCTAssertEqual(s.battery.amount, String(BatteryCellLook.rounded(level)))
        XCTAssertEqual(s.battery.spoken, BatteryCellLook.spoken(level, detail: state.r.range.text.map(BatteryCellLook.rangeRungs)?.first ?? "",
                                                                 charging: state.r.charging == true, live: true))
        XCTAssertEqual(s.battery.light, HomeWidgets.snapshot(state, name: "Commuter", rawPercent: HomeWidgets.rawPercent(c), photo: s.photo,
                                                             photoLabel: s.photoLabel, now: s.written).battery.light)
        // The lock as the lock bar has it, never guessed.
        XCTAssertEqual(s.lock, HomeWidgets.lockPart(state.lockBar))
        // Current while the link is up; "last seen" once it turns last known.
        XCTAssertTrue(s.fresh(at: s.written))
        XCTAssertEqual(s.seenRungs(at: s.written), [])
        XCTAssertFalse(s.seenRungs(at: s.written.addingTimeInterval(Double(HomeWidgets.freshMs) / 1000 + 1)).isEmpty)
        // Nothing private: no serial, address, key or the scooter's id in what the widgets can read.
        let text = String(decoding: try Data(contentsOf: snapshotURL), as: UTF8.self)
        for secret in [SimulationScene.serial, address, SimulationScene.ownerKey, scooter.id.uuidString, scooter.peripheralID!.uuidString] {
            XCTAssertFalse(text.contains(secret), secret)
        }
        // The container holds the two files only.
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertTrue(Set(names).isSubset(of: [VoltWidgetStore.snapshotFile, VoltWidgetStore.photoFile]), "\(names)")
        XCTAssertEqual(s.photo, FileManager.default.fileExists(atPath: photoURL.path))
    }

    func testASimulationNeverWritesOverTheRealScootersSnapshot() throws {
        let widgets = try connected()
        var reloads = 0
        widgets.reload = { reloads += 1 }
        widgets.refresh()
        let real = try XCTUnwrap(VoltWidgetStore.read(folder))
        XCTAssertNotNil(real.freshUntil)
        model.dropConnection()
        _ = model.startSimulation()
        settle(3_000)
        XCTAssertTrue(model.connection?.isSimulated == true)
        widgets.refresh(force: true)
        // The real link was dropped (#898 r1 F06): the real scooter's snapshot, turned last seen at once, nothing else.
        let down = try XCTUnwrap(VoltWidgetStore.read(folder))
        XCTAssertNil(down.freshUntil, "not drawn as current for another 15 minutes")
        XCTAssertFalse(down.seenRungs(at: down.written).isEmpty, "last seen")
        XCTAssertEqual(down.name, real.name)
        XCTAssertEqual(down.lock, real.lock)
        // The same level; no longer charging as far as Volt knows (#913 r1 F04): the parked view's words.
        XCTAssertEqual(down.battery.amount, real.battery.amount)
        XCTAssertEqual(down.battery.percent, real.battery.percent)
        XCTAssertNil(down.charging)
        XCTAssertFalse(down.battery.line.contains(BatteryCellLook.line(charging: true, detail: "")))
        XCTAssertEqual(reloads, 2)
        let after = try Data(contentsOf: snapshotURL)
        widgets.refresh(force: true)
        settle(1_000)
        widgets.refresh(force: true)
        XCTAssertEqual(try Data(contentsOf: snapshotURL), after, "the simulation wrote nothing")
        XCTAssertEqual(reloads, 2)
        // The saved scooter's own name and photo still follow an edit made meanwhile (#977 r1 F05); nothing else changes.
        XCTAssertNil(model.renameScooter(scooter.id, "Errands"))
        widgets.refresh()
        let renamed = try XCTUnwrap(VoltWidgetStore.read(folder))
        XCTAssertEqual(renamed.name, "Errands")
        XCTAssertNil(renamed.freshUntil)
        XCTAssertEqual(renamed.battery, down.battery)
        XCTAssertEqual(renamed.lock, down.lock)
        XCTAssertEqual(renamed.photo, down.photo)
        XCTAssertEqual(reloads, 3)
        widgets.refresh(force: true)
        XCTAssertEqual(reloads, 3, "written once")
        // A fresh writer during a simulation writes nothing either.
        try FileManager.default.removeItem(at: snapshotURL)
        let other = writer()
        other.reload = {}
        other.refresh(force: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshotURL.path))
    }

    /// A language switch during a simulation reaches the real scooter's kept snapshot when Volt leaves (the forced
    /// refresh): the lock's words, the titles, "last seen", the range line and VoiceOver's sentences in the new language
    /// (r2 F03); the scooter, its level and its lock state as they were. Nothing more is written while the language
    /// stays (#1036 r1 F07).
    func testAForcedRefreshDuringASimulationRewordsTheKeptSnapshot() throws {
        let widgets = try connected()
        var reloads = 0
        widgets.reload = { reloads += 1 }
        widgets.refresh()
        model.dropConnection()
        _ = model.startSimulation()
        settle(3_000)
        widgets.refresh(force: true)
        let english = try XCTUnwrap(VoltWidgetStore.read(folder))
        XCTAssertEqual(english.words.battery, TextCatalog.render("dashboard_battery", language: "en"))
        let written = reloads
        TextCatalog.chosenLanguage = "de"
        defer { TextCatalog.chosenLanguage = AppLanguages.english }
        widgets.refresh(force: true)
        let german = try XCTUnwrap(VoltWidgetStore.read(folder))
        XCTAssertEqual(reloads, written + 1)
        XCTAssertEqual(german.words.battery, TextCatalog.render("dashboard_battery", language: "de"))
        XCTAssertNotEqual(german.words.battery, english.words.battery)
        XCTAssertEqual(german.lock.state, english.lock.state)
        let lockKey = ["locked": "main_lock_locked", "unlocked": "main_lock_unlocked"][german.lock.state.rawValue]
        if let lockKey {
            XCTAssertEqual(german.lock.words, TextCatalog.render(lockKey, language: "de"))
        }
        let heard = try XCTUnwrap(english.seen.first?.from)
        XCTAssertEqual(german.seen.first?.from, heard)
        XCTAssertNotEqual(german.seen.first?.rungs, english.seen.first?.rungs)
        XCTAssertEqual(german.name, english.name)
        XCTAssertEqual(german.battery.amount, english.battery.amount)
        XCTAssertEqual(german.battery.percent, english.battery.percent)
        XCTAssertNil(german.freshUntil)
        // The range line and VoiceOver's sentences too, from what the snapshot was made from (#1036 r2 F03).
        XCTAssertFalse(english.battery.line.isEmpty, "the kept snapshot has a range line")
        XCTAssertNotEqual(german.battery.line, english.battery.line)
        XCTAssertNotEqual(german.battery.spoken, english.battery.spoken)
        XCTAssertNotEqual(german.battery.spokenStale, english.battery.spokenStale)
        widgets.refresh(force: true)
        XCTAssertEqual(reloads, written + 1, "written once")
        // Back in English: exactly the words first written.
        TextCatalog.chosenLanguage = AppLanguages.english
        let back = HomeWidgets.reworded(german)
        XCTAssertEqual(back.battery.line, english.battery.line)
        XCTAssertEqual(back.battery.spoken, english.battery.spoken)
        XCTAssertEqual(back.battery.spokenStale, english.battery.spokenStale)
        XCTAssertEqual(back.battery, english.battery)
    }

    func testForgettingTheActiveScooterClearsBothFiles() throws {
        let widgets = try connected()
        var reloads = 0
        widgets.reload = { reloads += 1 }
        widgets.refresh()
        try Data([1]).write(to: photoURL) // the photo, whether or not this model has one
        XCTAssertTrue(FileManager.default.fileExists(atPath: snapshotURL.path))
        model.dropConnection()
        // The owner key is in a saved backup first (no owner-key lockout), as Forget requires.
        AppBackup.recordSaved(settings: settings, keys: model.keys, scooter.id)
        XCTAssertTrue(model.forget(scooter.id))
        widgets.refresh()
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshotURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: photoURL.path))
        XCTAssertEqual(reloads, 2, "written, then cleared")
    }

    func testAnotherScooterClearsTheOldOnesFilesFirst() throws {
        let widgets = try connected()
        widgets.reload = {}
        widgets.refresh()
        let other = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:62", advertisedPid: SimulationScene.advertisedPid)
        model.store.put(other)
        model.dropConnection()
        model.select(other.id)
        widgets.refresh()
        // The old scooter's files are gone; anything written now is the new scooter's own.
        if let s = VoltWidgetStore.read(folder) { XCTAssertNotEqual(s.name, "Commuter", "never one scooter's battery as another's") }
        XCTAssertNotEqual(VoltWidgetStore.read(folder)?.name, "Commuter")
    }

    /// AppSession.restart replaces the model (a restore, #898 r1 F05): the old model's writer stops and writes nothing,
    /// and clearing removes both files.
    func testAReplacedModelsWriterWritesNothingAndARestoreClears() throws {
        let widgets = try connected()
        widgets.reload = {}
        widgets.refresh()
        try Data([1]).write(to: photoURL)
        widgets.stop()
        model.dropConnection()
        widgets.refresh(force: true)
        widgets.changed()
        settle(500)
        XCTAssertNotNil(VoltWidgetStore.read(folder)?.freshUntil, "stopped: not even the last-seen copy")
        widgets.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshotURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: photoURL.path))
    }

    /// Home's own last seen (#898 r1 F08): with the link closed, the writer's "last seen" is Home's, the saved scooter's
    /// last connection counted (DashboardState's profileLastConnectedMs, which Clear history leaves).
    func testLastSeenIsHomesWithTheSavedLastConnection() throws {
        let widgets = try connected()
        widgets.reload = {}
        let c = try XCTUnwrap(model.connection)
        c.close()
        settle(1_000)
        XCTAssertNotEqual(c.phase, .ready)
        XCTAssertTrue(model.connection === c, "closed, still the model's")
        widgets.refresh()
        let s = try XCTUnwrap(VoltWidgetStore.read(folder))
        XCTAssertNil(s.freshUntil)
        let home = DashboardState(c, profileLastConnectedMs: model.profileLastConnectedMs(c))
        let heard = try XCTUnwrap(home.lastSeen)
        XCTAssertEqual(s.seen.first?.rungs, HomeWidgets.seenParts(heard, now: s.written).first?.rungs)
    }

    // MARK: pacing

    func testWritesArePaced() throws {
        let base = try XCTUnwrap(sample())
        XCTAssertEqual(HomeWidgets.due(nil, base, sinceMs: 0), .state)
        XCTAssertEqual(HomeWidgets.due(base, base, sinceMs: 1_000), .none)
        var readings = base
        readings.battery.amount = "66"
        XCTAssertEqual(HomeWidgets.due(base, readings, sinceMs: HomeWidgets.readingsGapMs - 1), .none, "a reading alone waits")
        XCTAssertEqual(HomeWidgets.due(base, readings, sinceMs: HomeWidgets.readingsGapMs), .readings)
        var locked = base
        locked.lock = base.lock.state == .locked ? .init(state: .unlocked, words: L.unlocked) : .init(state: .locked, words: L.locked)
        XCTAssertEqual(HomeWidgets.due(base, locked, sinceMs: 1), .state, "the lock goes at once")
        var down = base
        down.freshUntil = nil
        XCTAssertEqual(HomeWidgets.due(base, down, sinceMs: 1), .state, "the link dropping goes at once")
        var charging = base
        charging.charging = .init(pill: ["Charging"], pillKind: "charging", level: 67, limit: 80, timeLabel: ["Time to full"],
                                  timeValue: ["1 h"], timeMuted: false, spoken: "")
        XCTAssertEqual(HomeWidgets.due(base, charging, sinceMs: 1), .state)
        XCTAssertEqual(HomeWidgets.due(base, base, sinceMs: HomeWidgets.heartbeatMs), .readings, "renewed while the link is up")
        XCTAssertEqual(HomeWidgets.due(down, down, sinceMs: HomeWidgets.heartbeatMs * 10), .none, "nothing to renew with the link down")
        // A chip (Low current) and a kept value turning heard are state.
        var tagged = charging
        tagged.charging?.timeTag = "Low current"
        XCTAssertEqual(HomeWidgets.due(charging, tagged, sinceMs: 1), .state)
        var kept = base
        kept.battery.live = false
        XCTAssertEqual(HomeWidgets.due(kept, base, sinceMs: 1), .state)
    }

    /// While the link is up, "last seen" is the current minute: not a write each minute (#898 r1 F10). Down, it is fixed
    /// and does count.
    func testTheLiveMinuteIsNotAWrite() throws {
        let base = try XCTUnwrap(sample())
        XCTAssertNotNil(base.freshUntil)
        var minuteOn = base
        minuteOn.seen = [.init(from: base.written.addingTimeInterval(60), rungs: ["Last seen 21:42", "21:42"])]
        XCTAssertEqual(HomeWidgets.due(base, minuteOn, sinceMs: 60_000), .none)
        var down = base, downLater = base
        down.freshUntil = nil; downLater.freshUntil = nil
        downLater.seen = [.init(from: base.written, rungs: ["Last seen 04 DEC · 21:41", "04 DEC · 21:41"])]
        XCTAssertEqual(HomeWidgets.due(down, downLater, sinceMs: 1), .state)
    }

    /// In the background iOS budgets reloads (#898 r1 F10): readings and the heartbeat wait backgroundGapMs, and stay
    /// current backgroundFreshMs, longer than the gap, so an overnight charge stays current at about 25 reloads.
    func testTheBackgroundPacesToTheReloadBudget() throws {
        let base = try XCTUnwrap(sample())
        var readings = base
        readings.battery.amount = "68"
        XCTAssertEqual(HomeWidgets.due(base, readings, sinceMs: HomeWidgets.readingsGapMs, inFront: false), .none)
        XCTAssertEqual(HomeWidgets.due(base, base, sinceMs: HomeWidgets.heartbeatMs, inFront: false), .none)
        XCTAssertEqual(HomeWidgets.due(base, readings, sinceMs: HomeWidgets.backgroundGapMs, inFront: false), .readings)
        XCTAssertEqual(HomeWidgets.due(base, base, sinceMs: HomeWidgets.backgroundGapMs, inFront: false), .readings)
        var locked = base
        locked.lock = base.lock.state == .locked ? .init(state: .unlocked, words: L.unlocked) : .init(state: .locked, words: L.locked)
        XCTAssertEqual(HomeWidgets.due(base, locked, sinceMs: 1, inFront: false), .state, "state still goes at once")
        XCTAssertGreaterThan(HomeWidgets.backgroundFreshMs, HomeWidgets.backgroundGapMs, "current until the next renewal")
        let overnight: Int64 = 8 * 3_600_000
        XCTAssertLessThanOrEqual(overnight / HomeWidgets.backgroundGapMs, 25)
        // The writer takes the background's freshness when Volt isn't in front.
        let widgets = try connected()
        widgets.reload = {}
        widgets.inFront = { false }
        widgets.refresh()
        let s = try XCTUnwrap(VoltWidgetStore.read(folder))
        let fresh = try XCTUnwrap(s.freshUntil)
        XCTAssertEqual(fresh.timeIntervalSince(s.written), Double(HomeWidgets.backgroundFreshMs) / 1000, accuracy: 0.01)
    }

    /// #913 r1 F05: the write as Volt leaves (willResignActive, where UIKit still says active) lasts as the background's
    /// do, so the readings stay current until the background's next beat instead of showing "Last seen" from minute 15.
    func testTheWriteAsVoltLeavesLastsUntilTheBackgroundsNextBeat() throws {
        let widgets = try connected()
        widgets.reload = {}
        widgets.inFront = { true } // what UIKit reports during willResignActive
        let center = NotificationCenter()
        widgets.notifications = center
        widgets.watch()
        settle(500)
        let before = try XCTUnwrap(VoltWidgetStore.read(folder))
        XCTAssertEqual(try XCTUnwrap(before.freshUntil).timeIntervalSince(before.written), Double(HomeWidgets.freshMs) / 1000, accuracy: 0.01)
        center.post(name: UIApplication.willResignActiveNotification, object: nil)
        settle(500)
        let left = try XCTUnwrap(VoltWidgetStore.read(folder))
        let fresh = try XCTUnwrap(left.freshUntil).timeIntervalSince(left.written)
        XCTAssertEqual(fresh, Double(HomeWidgets.backgroundFreshMs) / 1000, accuracy: 0.01)
        XCTAssertGreaterThan(fresh * 1000, Double(HomeWidgets.backgroundGapMs), "current past the background's next beat")
        // The lock's own freshness is shorter than the readings', yet past that beat too.
        let lock = try XCTUnwrap(left.lockFreshUntil).timeIntervalSince(left.written)
        XCTAssertLessThan(lock, fresh)
        XCTAssertGreaterThan(lock * 1000, Double(HomeWidgets.backgroundGapMs))
        widgets.stop()
    }

    /// #913 r1 F07: the charging time's name changing ("Time to 80%" → "Time to full") writes at once.
    func testTheChargingTimesNameIsState() throws {
        let display = ChargingDisplay.layoutStandIn()
        var base = try XCTUnwrap(sample())
        base.charging = HomeWidgets.chargingPart(display, preferred: ChargeTimeReadings.LIMIT, spoken: "")
        var other = base
        other.charging = HomeWidgets.chargingPart(display, preferred: ChargeTimeReadings.FULL, spoken: "")
        XCTAssertNotEqual(base.charging?.timeLabel.first, other.charging?.timeLabel.first)
        XCTAssertEqual(HomeWidgets.due(base, other, sinceMs: 1, inFront: false), .state)
    }

    /// #913 r1 F04: the dropped link's last-seen copy is the parked view, not Charging, as Home shows a lost link.
    func testTheLastSeenCopyIsParked() throws {
        var s = try XCTUnwrap(sample())
        let c = try XCTUnwrap(model.connection)
        let state = DashboardState(c)
        let parked = HomeWidgets.batteryPart(state, rawPercent: HomeWidgets.rawPercent(c), charging: false)
        s.charging = HomeWidgets.chargingPart(ChargingDisplay.layoutStandIn(), preferred: ChargeTimeReadings.LIMIT, spoken: "")
        s.battery = HomeWidgets.batteryPart(state, rawPercent: HomeWidgets.rawPercent(c), charging: true)
        let later = s.written.addingTimeInterval(60)
        let down = HomeWidgets.lastSeen(s, parked: parked, at: later)
        XCTAssertNil(down.charging)
        XCTAssertEqual(down.battery, parked)
        XCTAssertNil(down.freshUntil)
        XCTAssertNil(down.lockFreshUntil)
        XCTAssertEqual(down.written, later)
        XCTAssertFalse(down.seenRungs(at: later).isEmpty)
        XCTAssertEqual(down.lock, s.lock)
    }

    /// #913 r1 F03 and F02: the lock turns last seen at its own (shorter) time, with "last seen" under it; a kept lock is
    /// last known with no time; the timeline changes at the lock's time; VoiceOver's "last known" travels with it.
    /// #913 r1 F01: a kept level's charging words are the last-known ones.
    func testTheLockTurnsLastSeenOnItsOwnTimeAndKeptValuesSaySo() throws {
        var s = try XCTUnwrap(sample())
        let now = s.written
        s.freshUntil = now.addingTimeInterval(Double(HomeWidgets.backgroundFreshMs) / 1000)
        s.lockFreshUntil = now.addingTimeInterval(Double(HomeWidgets.lockFreshMs) / 1000)
        s.seen = HomeWidgets.seenParts(now, now: now)
        let before = VoltWidgetMoment(date: now.addingTimeInterval(60), snapshot: s)
        XCTAssertTrue(before.lockFresh)
        XCTAssertEqual(before.lockSeen, [])
        let after = VoltWidgetMoment(date: now.addingTimeInterval(Double(HomeWidgets.lockFreshMs) / 1000 + 30), snapshot: s)
        XCTAssertTrue(after.fresh, "the readings are still current")
        XCTAssertFalse(after.lockFresh)
        // The "last seen" words in force at that moment (the next day's, should the 21 minutes cross a midnight).
        XCTAssertFalse(after.lockSeen.isEmpty)
        XCTAssertEqual(after.lockSeen, s.seen.last { $0.from <= after.date }?.rungs)
        XCTAssertTrue(VoltWidgetTimeline.moments(s, now: now).map(\.date).contains(try XCTUnwrap(s.lockFreshUntil)))
        var kept = s
        kept.lock.live = false
        let keptMoment = VoltWidgetMoment(date: now.addingTimeInterval(60), snapshot: kept)
        XCTAssertFalse(keptMoment.lockFresh)
        XCTAssertEqual(keptMoment.lockSeen, [], "a kept state's time isn't known")
        XCTAssertEqual(s.words.lastKnown, L.lastKnown)
        let battery = s.battery
        let charging = HomeWidgets.chargingPart(ChargingDisplay.layoutStandIn(), preferred: ChargeTimeReadings.LIMIT,
                                                spoken: battery.spoken, spokenStale: battery.spokenStale)
        XCTAssertTrue(try XCTUnwrap(charging.spokenStale).hasSuffix(battery.spokenStale))
        XCTAssertTrue(charging.spoken.hasSuffix(battery.spoken))
    }

    // MARK: what each value says

    /// #917 r1: the battery is said as Home's cell says it, the range with its own freshness: a kept range beside a
    /// current level is "last known" (the rectangular accessory and the small cell speak these words).
    func testAKeptRangeIsSaidAsLastKnownBesideACurrentLevel() {
        let range = ["about 17 mi / 27 km", "about 17 mi"]
        let fresh = HomeWidgets.spoken(67, range: range, rangeLive: true, charging: false, live: true)
        let kept = HomeWidgets.spoken(67, range: range, rangeLive: false, charging: false, live: true)
        XCTAssertFalse(fresh.contains(L.lastKnown))
        XCTAssertTrue(kept.contains(range[0] + ", " + L.lastKnown), kept)
        // Exactly Home's own words (BatteryCellView: spokenDetail, then BatteryCellLook.spoken with detailLive).
        for (rangeLive, live, charging) in [(false, true, false), (false, false, false), (true, true, true), (false, true, true)] {
            let home = BatteryCellLook.spoken(67, detail: BatteryCellView.spokenDetail(range, live: rangeLive, levelLive: live),
                                              charging: charging, live: live, detailLive: rangeLive)
            XCTAssertEqual(HomeWidgets.spoken(67, range: range, rangeLive: rangeLive, charging: charging, live: live), home)
        }
        // With the level old too, the sentence says last seen once, not "last known" again.
        XCTAssertFalse(HomeWidgets.spoken(67, range: range, rangeLive: false, charging: false, live: false).contains(L.lastKnown))
        // No level: a kept range takes the stale not-reported sentence.
        XCTAssertNotEqual(HomeWidgets.spoken(nil, range: range, rangeLive: false, charging: false, live: true),
                          HomeWidgets.spoken(nil, range: range, rangeLive: true, charging: false, live: true))
    }

    /// Home's chosen time reading (#898 r1 F13), and kept values drawn as kept (F12).
    func testTheChargingTimeIsHomesChoiceAndKeptValuesAreDrawnAsKept() throws {
        let display = ChargingDisplay.layoutStandIn()
        XCTAssertTrue(display.two)
        let limit = HomeWidgets.chargingPart(display, preferred: ChargeTimeReadings.LIMIT, spoken: "")
        let full = HomeWidgets.chargingPart(display, preferred: ChargeTimeReadings.FULL, spoken: "")
        XCTAssertEqual(limit.timeLabel, display.readings[display.shownIndex(preferred: ChargeTimeReadings.LIMIT)].labels)
        XCTAssertEqual(full.timeLabel, display.readings[display.shownIndex(preferred: ChargeTimeReadings.FULL)].labels)
        XCTAssertNotEqual(limit.timeLabel, full.timeLabel)
        XCTAssertNil(full.timeTag, "no chip without Low current")
        // A kept level or lock reads as last known even while the snapshot is current.
        var s = try XCTUnwrap(sample())
        // The lock bar's live flag goes with the lock.
        let bar = DashboardState(try XCTUnwrap(model.connection)).lockBar
        XCTAssertEqual(HomeWidgets.lockPart(bar).live, bar.live)
        XCTAssertEqual(s.lock.live, bar.live)
        XCTAssertEqual(s.battery.live, DashboardState(try XCTUnwrap(model.connection)).r.batteryLive)
        let now = s.written
        XCTAssertTrue(VoltWidgetMoment(date: now, snapshot: s).batteryFresh)
        s.battery.live = false
        s.lock.live = false
        let moment = VoltWidgetMoment(date: now, snapshot: s)
        XCTAssertTrue(moment.fresh)
        XCTAssertFalse(moment.batteryFresh)
        XCTAssertFalse(moment.lockFresh)
        // An older snapshot without the flags reads as current.
        s.battery.live = nil
        s.lock.live = nil
        XCTAssertTrue(VoltWidgetMoment(date: now, snapshot: s).batteryFresh)
    }


    // MARK: the timeline

    func testLastSeenReadsAsHomeSaysItAndChangesAtMidnight() throws {
        let zone = TimeZone(identifier: "America/Boise")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let heard = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 21, minute: 41))!
        let parts = HomeWidgets.seenParts(heard, now: heard.addingTimeInterval(60), zone: zone)
        XCTAssertEqual(parts.count, 2)
        let today = DashboardState.lastSeenText(heard, now: heard, zone: zone)
        XCTAssertEqual(parts[0].rungs, [TextCatalog.string("dashboard_last_seen", today), today])
        let midnight = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5))!
        XCTAssertEqual(parts[1].from, midnight)
        let later = DashboardState.lastSeenText(heard, now: midnight, zone: zone)
        XCTAssertNotEqual(later, today)
        XCTAssertEqual(parts[1].rungs, [TextCatalog.string("dashboard_last_seen", later), later])
        // Heard on an earlier day: its words never change again.
        XCTAssertEqual(HomeWidgets.seenParts(heard, now: midnight.addingTimeInterval(3_600 * 30), zone: zone).count, 1)
    }

    func testTheTimelineChangesWhenTheReadingsTurnLastKnownAndAtMidnight() throws {
        var s = try XCTUnwrap(sample())
        let now = s.written
        s.freshUntil = now.addingTimeInterval(900)
        let midnight = now.addingTimeInterval(7_200)
        s.seen = [.init(from: now, rungs: ["Last seen 9:41 PM", "9:41 PM"]), .init(from: midnight, rungs: ["Last seen 04 DEC · 9:41 PM", "04 DEC · 9:41 PM"])]
        let moments = VoltWidgetTimeline.moments(s, now: now)
        XCTAssertEqual(moments.map(\.date), [now, now.addingTimeInterval(900), midnight])
        XCTAssertEqual(moments.map(\.fresh), [true, false, false])
        XCTAssertEqual(moments.map(\.seen), [[], ["Last seen 9:41 PM", "9:41 PM"], ["Last seen 04 DEC · 9:41 PM", "04 DEC · 9:41 PM"]])
        // Nothing written yet: one empty moment.
        XCTAssertEqual(VoltWidgetTimeline.moments(nil, now: now).count, 1)
        XCTAssertNil(VoltWidgetTimeline.moments(nil, now: now)[0].snapshot)
        // A snapshot round-trips through the container's format.
        let data = try VoltWidgetStore.encode(s)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: snapshotURL)
        XCTAssertEqual(VoltWidgetStore.read(folder), s)
    }

    // MARK: Volt's own links

    func testOnlyHomesLockLinkIsFollowedAndItOnlyNavigates() throws {
        let homeLock = try XCTUnwrap(VoltLinks.homeLock, "the app's Info.plist carries VoltURLScheme")
        XCTAssertEqual(homeLock.absoluteString, "volt://home/lock")
        XCTAssertEqual(VoltLinks.place(homeLock), .homeLock)
        for unknown in ["volt://home/unlock", "volt://home/lock/now", "volt://home/lock?unlock=1", "volt://home/lock#x", "volt://settings",
                        "volt://lock", "volt:", "https://volt.jjricks.com/home/lock"] {
            XCTAssertNil(VoltLinks.place(URL(string: unknown)!), unknown)
        }
        let links = VoltLinks()
        XCTAssertFalse(links.open(URL(string: "https://volt.jjricks.com")!), "not Volt's: left to the caller")
        XCTAssertTrue(links.open(URL(string: "volt://home/unlock")!), "Volt's but unknown: taken and ignored")
        XCTAssertNil(links.request)
        // Followed: Home, from wherever the pages were; the scooter is never asked anything.
        let widgets = try connected()
        widgets.reload = {}
        let c = try XCTUnwrap(model.connection)
        let lockBefore = c.controls.lock
        XCTAssertTrue(links.open(homeLock))
        let request = try XCTUnwrap(links.request)
        let router = Router()
        router.path = [.settings, .units]
        VoltLinks.follow(request.place, router: router)
        XCTAssertEqual(router.path, [])
        // Over riding mode, it closes the full-screen cover too (#898 r1 F15).
        let riding = RidingHost()
        riding.phone = RidingPhone()
        riding.makeControls = { nil }
        XCTAssertNotNil(riding.open(model))
        router.path = [.settings]
        VoltLinks.follow(request.place, router: router, riding: riding)
        XCTAssertNil(riding.model)
        XCTAssertEqual(router.path, [])
        settle(2_000)
        XCTAssertEqual(c.controls.lock.state, lockBefore.state)
        XCTAssertFalse(c.controls.lock.pending, "no lock or unlock was asked for")
        XCTAssertNil(c.session?.pendingChange, "nothing written")
    }

    /// A made-up snapshot from Home's builder (no connection needed).
    private func sample() throws -> VoltWidgetSnapshot? {
        let widgets = try connected()
        widgets.reload = {}
        widgets.refresh()
        return VoltWidgetStore.read(folder)
    }
}
