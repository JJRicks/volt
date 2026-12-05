// The home-screen widgets' data (Widgets/HomeWidgets.swift, Live/Shared/VoltWidgetSnapshot.swift): the snapshot is
// Home's own words for the active scooter and nothing else, a simulation never writes over it, another scooter or a
// forgotten one clears both files, the timeline changes at the right moments, writes are paced, and Volt's own links
// only navigate. No real time beyond a few run-loop turns; a synthetic key and the connection double only.

import XCTest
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

    override func setUp() {
        settings = UserDefaults(suiteName: suite)!
        settings.removePersistentDomain(forName: suite)
        clock = ManualScheduler()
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
        let widgets = HomeWidgets(model: model, folder: folder)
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
        widgets.reload = {}
        widgets.refresh()
        let real = try Data(contentsOf: snapshotURL)
        model.dropConnection()
        _ = model.startSimulation()
        settle(3_000)
        XCTAssertTrue(model.connection?.isSimulated == true)
        widgets.refresh(force: true)
        XCTAssertEqual(try Data(contentsOf: snapshotURL), real, "the simulation wrote nothing")
        // A fresh writer during a simulation writes nothing either.
        try FileManager.default.removeItem(at: snapshotURL)
        let other = HomeWidgets(model: model, folder: folder)
        other.reload = {}
        other.refresh(force: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshotURL.path))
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
        XCTAssertEqual(VoltLinks.place(VoltLinks.homeLock), .homeLock)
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
        XCTAssertTrue(links.open(VoltLinks.homeLock))
        let request = try XCTUnwrap(links.request)
        let router = Router()
        router.path = [.settings, .units]
        VoltLinks.follow(request.place, router: router)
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
