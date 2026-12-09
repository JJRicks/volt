// The Restore page's bar (2.0.9, Android #1038's BackupActivity.follow): opening the file, the review and the restore
// each show a bar in the spinner's place, with the step's words and its count, from the engine's own reports; the bar
// is gone once the wait ends; Close stays disabled while it runs. The worker is held, so each wait can be looked at
// mid-way; the screen's clock and ticks are scripted (no real time). Renders: the three waits mid-way.
import SwiftUI
import XCTest
import VoltKit
@testable import Volt

final class RestoreProgressScreenTests: XCTestCase {
    private var root: URL!
    private var suites: [String] = []
    private var held: [() -> Void] = []
    private var clock: Int64 = 0

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-restore-bar-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        for s in suites { UserDefaults().removePersistentDomain(forName: s) }
        try? FileManager.default.removeItem(at: root)
    }

    /// A phone with its own scooter C, and the page restoring Android's complete synthetic backup, every step's work
    /// held until `runHeld()`.
    func page(_ name: String) throws -> BackupFlow {
        let suite = "volt-restore-bar-" + UUID().uuidString
        suites.append(suite)
        let defaults = UserDefaults(suiteName: suite)!
        let storage = try AppBackupStorage(root: root.appendingPathComponent(name), defaults: defaults,
                                           scooters: SavedScooterStore(storage: UserDefaultsScooterListStorage(defaults: defaults)), secrets: InMemorySecretBackend(),
                                           versionCode: 36, history: FixtureHistoryDatabase(), layouts: FixtureLayoutReader())
        let c = UUID(uuidString: "C0000000-0000-4000-8000-00000000000C")!
        try storage.keys.save(BackupScreensTests.keyC, for: c)
        storage.scooters.put(SavedScooter(id: c, name: "Phone UT5", hardwareAddress: "02:00:00:00:00:C0", serial: "SERIAL-C"))
        let f = BackupFlow(mode: .restore, storage: storage, folder: root.appendingPathComponent("session-" + name))
        f.worker = { [unowned self] in held.append($0) }
        f.toMain = { $0() }
        f.clockMs = { [unowned self] in clock }
        f.ticker = { _ in {} }
        return f
    }
    /// Not `release()`: in an XCTestCase (an NSObject) that name replaces `-release`, and the suite overflows its stack
    /// while XCTest builds it ("Test crashed with signal segv while preparing to run tests").
    func runHeld() { while !held.isEmpty { held.removeFirst()() } }
    func pick(_ f: BackupFlow) throws {
        let url = root.appendingPathComponent("picked/complete.voltbackup")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try XCTUnwrap(BackupScreensTests.fixtures["complete.voltbackup"]).write(to: url)
        f.choose()
        f.picked(url)
        XCTAssertNil(f.bar, "copying the picked file in keeps the spinner")
        runHeld()
        XCTAssertTrue(f.askingPassword)
    }

    func testEachWaitShowsABarThatFollowsItsWork() throws {
        let f = try page("waits")
        try pick(f)
        // Opening the file.
        f.open(password: BackupScreensTests.password)
        XCTAssertTrue(f.busy && f.running)
        let opening = try XCTUnwrap(f.following)
        XCTAssertTrue(f.bar?.fraction == 0 && f.bar?.words == nil && f.bar?.moving == false, "the bar starts empty")
        opening.plan([.unpacking, .rides], [1, 1])
        opening.step(.rides, 156, .items); opening.add(42)
        clock = 100; f.tick()
        XCTAssertEqual(f.bar?.words, .rides)
        XCTAssertEqual(f.bar?.count, RestoreBar.Count(done: 42, total: 156, bytes: false))
        XCTAssertEqual(f.bar?.fraction ?? 0, 0.5 + 0.5 * 42 / 156, accuracy: 1e-9)
        f.requestClose()
        XCTAssertFalse(f.confirmingClose, "Close does nothing while a wait runs")
        runHeld()
        XCTAssertEqual(f.page, .categories, f.status)
        XCTAssertNil(f.bar, "gone once the file is open")
        XCTAssertNil(f.following)
        // The review of a merge.
        f.setReplaceAll(false)
        f.next()
        runHeld()
        XCTAssertEqual(f.page, .scooters)
        f.reviewChoices()
        let comparing = try XCTUnwrap(f.following)
        XCTAssertTrue(f.busy)
        XCTAssertEqual(f.status, L.backupComparing, "the status line stays as it was")
        runHeld()
        XCTAssertEqual(f.page, .review)
        XCTAssertNil(f.bar)
        XCTAssertTrue(comparing.planned, "the review reported into its bar")
        // The restore.
        f.apply()
        let restoring = try XCTUnwrap(f.following)
        XCTAssertTrue(restoring !== comparing, "each wait's bar starts afresh")
        XCTAssertEqual(f.status, L.backupRestoring)
        clock = 5000; f.tick()
        runHeld()
        XCTAssertEqual(f.status, L.backupRestored)
        XCTAssertNil(f.bar)
        // As Android's (#1040 F06): the restore's last report is Saving's last writes, with no count; nothing fills the
        // bar to the end (it goes once the restore is done), so with this small backup it stops part way.
        let end = restoring.now()
        XCTAssertTrue(end.step == .saving && !end.counted && end.fraction > 0, "the restore's own reports moved its bar to its last writes: \(end)")
    }

    /// A refused file (a wrong password) ends its wait: no bar, the spinner never left behind.
    func testARefusalEndsTheBar() throws {
        let f = try page("refused")
        try pick(f)
        f.open(password: "not the password at all")
        XCTAssertNotNil(f.bar)
        runHeld()
        XCTAssertEqual(f.status, L.backupWrongPassword)
        XCTAssertNil(f.bar)
        XCTAssertFalse(f.busy)
    }

    /// Renders (RENDER_DIR): the Restore screen mid-wait while the file is opened (Rides, 42 of 156), compared
    /// (Matching to scooters, 42 of 156) and restored (Making a safety copy, 240 MB of 651 MB), at 375 and 320 pt, dark
    /// and light, default and largest text: 8 cases, 3 screens each. The bar is driven to fixed points.
    @MainActor
    func testRenderTheWaits() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let f = try page("render")
        try pick(f)
        f.open(password: BackupScreensTests.password)
        drive(try XCTUnwrap(f.following), plan: [.unpacking, .rides, .charges, .history], [1300, 1200, 20, 5], step: .rides, 156, 42, .items)
        clock = 100; f.tick()
        try render(f, "opening", dir)
        runHeld()
        f.setReplaceAll(false); f.next(); runHeld()
        f.reviewChoices()
        drive(try XCTUnwrap(f.following), plan: [.matching, .rides, .charges], [2400, 314, 42], step: .matching, 156, 42, .items)
        clock = 10_000; f.tick()
        try render(f, "comparing", dir)
        runHeld()
        f.apply()
        drive(try XCTUnwrap(f.following), plan: [.matching, .rides, .charges, .history, .safetyCopy, .saving, .saving], [177, 314, 42, 10, 1300, 10, 48],
              step: .safetyCopy, 651_000_000, 240_000_000, .bytes)
        clock = 20_000; f.tick()
        try render(f, "restoring", dir)
        runHeld()
    }
    private func drive(_ p: RestoreProgress, plan steps: [RestoreProgress.Step], _ weights: [Int64], step: RestoreProgress.Step, _ total: Int64, _ done: Int64,
                       _ unit: RestoreProgress.Unit) {
        p.plan(steps, weights)
        p.step(step, total, unit)
        p.add(done)
    }
    @MainActor
    private func render(_ f: BackupFlow, _ name: String, _ dir: String) throws {
        UserDefaults.standard.set("bottom", forKey: "voltScroll")
        defer { UserDefaults.standard.removeObject(forKey: "voltScroll") }
        for (size, width, type) in TestRenderPNG.sizes {
            for (look, style) in [("dark", UIUserInterfaceStyle.dark), ("light", .light)] {
                try TestRenderPNG.png(BackupPage(flow: f), width: width, type: type,
                                      to: URL(fileURLWithPath: dir).appendingPathComponent("restore-progress-\(name)-\(size)-\(look).png"), style: style)
            }
        }
    }
}
