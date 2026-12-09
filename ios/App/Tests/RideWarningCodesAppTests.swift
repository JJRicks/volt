// Ride details' Scooter warning codes (Android #992) against the app's own storage: a summary from the saved index keeps
// no codes, so details reads them on the codes' own queue (never the rides queue's replay, never the chart queue), the
// read is cancelled when the section leaves the screen and its late answer dropped, and the finished replay is kept so
// reopening the ride reads nothing. Renders of the section (RENDER_DIR only) at the phone's width and the iPhone Duo's
// open width, dark and light, as Android's ride-warning-codes renders. Synthetic rides only.

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class RideWarningCodesAppTests: XCTestCase {
    private static let wall: Int64 = 1_791_835_200_000
    private static let seconds = 600
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var root: URL!
    private var rides: RideController!

    override func setUp() {
        suite = "volt-ride-warning-codes-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-ride-warnings-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        rides?.beforeWarningRead = nil
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func spin(_ until: () -> Bool, timeout: TimeInterval = 20) {
        let end = Date().addingTimeInterval(timeout)
        while !until() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// RideChartsValidation.seedWarnings: a ten-minute ride whose warning code reads each {code, first second, seconds}
    /// (seconds -1: still showing at the stop).
    @discardableResult
    private func seed(_ library: RideLibrary, _ name: String, _ wall: Int64, _ codes: [[Int]]) throws -> String {
        let id = try library.start(scooterId: "UT5", label: name, wallMs: wall, monoMs: 1000)
        for t in 0..<Self.seconds {
            let mono = 1000 + Int64(t) * 1000
            var code = 0
            for c in codes where t >= c[1] && (c[2] < 0 || t < c[1] + c[2]) { code = c[0] }
            let kmh: Double = t < 10 ? Double(t) * 2 : 20
            let odometer: Double = 812.3 + (Double(t) * 20 / 360.0).rounded(.down) / 10
            try library.sample(wallMs: wall + Int64(t) * 1000, monoMs: mono, readings: [
                ("voltage_v", RideJournal.Reading(number: 52 - Double(t) * 0.004, unit: "V", sourceCmd: 0x72, updatedMonoMs: mono)),
                ("current_a", RideJournal.Reading(number: 3 + kmh * 0.5, unit: "A", sourceCmd: 0x72, updatedMonoMs: mono)),
                ("speed_kmh", RideJournal.Reading(number: kmh, updatedMonoMs: mono)),
                ("battery_percent", RideJournal.Reading(number: (84 - Double(t) / 45.0).rounded(.down), updatedMonoMs: mono)),
                ("odometer_km", RideJournal.Reading(number: odometer, updatedMonoMs: mono)),
                ("warning_code", RideJournal.Reading(number: Double(code), text: code == 0 ? "None (0)" : "Code \(code)", unit: "",
                                                     sourceCmd: 0x51, updatedMonoMs: mono))])
        }
        _ = try library.stop(wallMs: wall + Int64(Self.seconds) * 1000, monoMs: 1000 + Int64(Self.seconds) * 1000)
        return id
    }

    private struct Seeded { let one, four, none: String }
    /// Android's three rides (one code, the mockup's four, none), saved in the summary index as the app keeps it.
    private func seedThree(flapping: Bool = false) throws -> Seeded {
        let dir = root.appendingPathComponent("rides"), index = root.appendingPathComponent("rides-index")
        let library = try RideLibrary(directory: dir, heldDirectory: root.appendingPathComponent("rides-held"), summaryDirectory: index)
        let day: Int64 = 86_400_000
        let one = try seed(library, "One code", Self.wall, [[36, 300, 4]])
        let four = try seed(library, "Four codes", Self.wall + day, [[14, 5, 2], [36, 200, 1], [36, 400, 4], [22, 404, -1]])
        let none = try seed(library, "No codes", Self.wall + 2 * day, [])
        if flapping { try seed(library, "Flapping", Self.wall + 3 * day, (0..<130).map { [36, 3 * $0, 1] }) }
        // Until a fresh library serves every ride from the index (the stop saves each on the index's own queue).
        let ids = [one, four, none]
        spin({
            guard let fresh = try? RideLibrary(directory: dir, heldDirectory: self.root.appendingPathComponent("rides-held"),
                                               summaryDirectory: index) else { return false }
            return ids.allSatisfy { ((try? fresh.get($0)) ?? nil)?.warningCodes == nil }
        }, timeout: 15)
        return Seeded(one: one, four: four, none: none)
    }

    private func open() {
        rides = RideController(root: root, settings: settings, clock: clock)
        rides.timerTicks = false
        rides.autoStartPolicy = AutoStartPolicy()
        rides.open()
        spin { self.rides.storageReady && self.rides.history == .loaded }
    }

    private func summary(_ id: String) -> RideStore.Summary? {
        var result: RideStore.Summary?, answered = false
        rides.summary(id) { result = $0; answered = true }
        spin { answered }
        return result
    }

    /// Waits until the rides queue, the codes' queue and then the main queue have run what was given them.
    private func drain() {
        for _ in 0..<2 {
            rides.queue.sync {}
            RideController.warningQueue.sync {}
            rides.queue.sync {}
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    /// #992 round 1, F05: from the index the codes are unknown; their read replays on its own queue, so the full chart
    /// (Expand) loads while it's held; then the codes arrive, and a second visit reads nothing.
    func testFromTheIndexTheCodesAreReadOnTheirOwnQueueAndKept() throws {
        let seeded = try seedThree()
        open()
        let saved = try XCTUnwrap(summary(seeded.four))
        XCTAssertNil(saved.warningCodes, "from the index: unknown, not none")
        let hold = DispatchSemaphore(value: 0)
        var reads = 0, holding = false
        rides.beforeWarningRead = { reads += 1; holding = true; hold.wait() }
        let reader = RideWarningReader()
        reader.summary(saved)
        XCTAssertNil(reader.known)
        reader.update(id: seeded.four, rides: rides, onScreen: true)
        spin { holding }
        XCTAssertTrue(holding && reader.reading, "the codes read started")
        // Expand's full chart while the codes read is held: the chart queue never waits behind it.
        var series: [RideChartData.Series]?
        let full = rides.loadFullChart(seeded.four, miles: false, inferRegen: false) { s, _ in series = s }
        spin { series != nil }
        XCTAssertNotNil(series, "the full chart loaded with the codes read still running")
        XCTAssertTrue(reader.reading)
        full.cancel()
        hold.signal()
        spin { reader.known != nil }
        let expected: [(Int, Int64, Int64, Bool)] = [(14, 5_000, 2_000, false), (36, 200_000, 1_000, false), (36, 400_000, 4_000, false),
                                                     (22, 404_000, 195_000, true)]
        let day: Int64 = 86_400_000
        XCTAssertEqual(reader.known?.codes, expected.map {
            RideStore.WarningCode(code: $0.0, startWallMs: Self.wall + day + $0.1, durationMs: $0.2, toEnd: $0.3)
        })
        XCTAssertEqual(reader.known?.omitted, 0)
        XCTAssertFalse(reader.reading)
        // Reopened: the replay was kept, so the summary knows its codes and nothing is read.
        rides.beforeWarningRead = { reads += 1 }
        let reopened = try XCTUnwrap(summary(seeded.four))
        XCTAssertEqual(reopened.warningCodes, reader.known?.codes)
        let again = RideWarningReader()
        again.summary(reopened)
        again.update(id: seeded.four, rides: rides, onScreen: true)
        XCTAssertEqual(again.started, 0, "reopened: no read")
        XCTAssertEqual(again.known, reader.known)
        XCTAssertEqual(reads, 1)
        // A ride without codes comes back known and empty: no section.
        let plain = RideWarningReader()
        plain.update(id: seeded.none, rides: rides, onScreen: true)
        spin { plain.known != nil }
        XCTAssertEqual(plain.known?.codes, [])
        XCTAssertEqual(reads, 2)
    }

    /// #1007 r1: a read started again while the cancelled read's replay still runs finds no kept replay yet, so it queues
    /// behind that replay on the codes' queue; once it runs the replay is kept, and the journal is never replayed twice.
    func testARestartedReadDuringACancelledReplayReplaysOnce() throws {
        let seeded = try seedThree()
        open()
        let hold = DispatchSemaphore(value: 0)
        var reads = 0, holding = false
        rides.beforeWarningRead = { reads += 1; holding = true; hold.wait() }
        let reader = RideWarningReader()
        reader.update(id: seeded.four, rides: rides, onScreen: true)
        spin { holding }
        reader.update(id: seeded.four, rides: rides, onScreen: false)
        XCTAssertFalse(reader.reading, "cancelled, its replay still running")
        // Back on screen while that replay runs: the rides queue finds no kept replay, so the new read queues behind it.
        rides.beforeWarningRead = { reads += 1 }
        reader.update(id: seeded.four, rides: rides, onScreen: true)
        rides.queue.sync {}
        XCTAssertEqual(reader.started, 2)
        hold.signal()
        spin { reader.known != nil }
        drain()
        XCTAssertEqual(reader.known?.codes.count, 4, "the kept replay answers")
        XCTAssertEqual(reads, 1, "one replay, never a second")
    }

    /// Leaving the ride, the app in the background or a page over it (onScreen false) cancels the read and drops its late
    /// answer; a read still queued never replays; on screen again it reads (the cancelled replay was kept meanwhile).
    func testOffScreenCancelsTheReadAndDropsItsLateAnswer() throws {
        let seeded = try seedThree()
        open()
        let hold = DispatchSemaphore(value: 0)
        var reads: [String] = [], holding = false
        rides.beforeWarningRead = { holding = true; hold.wait() }
        let reader = RideWarningReader()
        reader.update(id: seeded.one, rides: rides, onScreen: true)
        spin { holding }
        reader.update(id: seeded.one, rides: rides, onScreen: false)
        XCTAssertFalse(reader.reading, "cancelled at once")
        hold.signal()
        drain()
        XCTAssertNil(reader.known, "the late answer is dropped")
        // A read queued behind another and cancelled before it starts never replays.
        rides.beforeWarningRead = { reads.append("read") }
        let blocker = DispatchSemaphore(value: 0)
        RideController.warningQueue.async { blocker.wait() }
        let queued = RideWarningReader()
        queued.update(id: seeded.four, rides: rides, onScreen: true)
        rides.queue.sync {}
        queued.cancel()
        blocker.signal()
        drain()
        XCTAssertEqual(reads, [], "a cancelled read that hadn't started never replays")
        XCTAssertNil(queued.known)
        // On screen again: the first ride's replay was kept when it finished, so no replay now.
        reader.update(id: seeded.one, rides: rides, onScreen: true)
        XCTAssertEqual(reader.started, 2)
        spin { reader.known != nil }
        XCTAssertEqual(reader.known?.codes, [RideStore.WarningCode(code: 36, startWallMs: Self.wall + 300_000, durationMs: 4_000, toEnd: false)])
        XCTAssertEqual(reads, [], "kept: nothing read again")
        // Known: going off screen and back reads nothing.
        reader.update(id: seeded.one, rides: rides, onScreen: false)
        reader.update(id: seeded.one, rides: rides, onScreen: true)
        XCTAssertEqual(reader.started, 2)
        XCTAssertFalse(reader.reading)
    }

    /// Past 100 rows: "30 more codes not listed" between the rows and the note.
    func testTheFlappingRideListsAHundredAndCountsTheRest() throws {
        _ = try seedThree(flapping: true)
        open()
        let flapping = try XCTUnwrap(rides.rides.first { $0.label == "Flapping" })
        let reader = RideWarningReader()
        reader.update(id: flapping.id, rides: rides, onScreen: true)
        spin { reader.known != nil }
        XCTAssertEqual(reader.known?.codes.count, 100)
        XCTAssertEqual(reader.known?.omitted, 30)
        let section = try XCTUnwrap(RideHistoryText.warningSection(reader.known!.codes, omitted: reader.known!.omitted, clock: { _ in "t" }))
        XCTAssertEqual(section.more, "30 more codes not listed")
    }

    func testTheCoverRule() {
        XCTAssertFalse(RideChartCover.covered(depth: 0, own: 0))
        XCTAssertTrue(RideChartCover.covered(depth: 1, own: 0), "the comparison opened over the details")
        XCTAssertFalse(RideChartCover.covered(depth: 1, own: 1), "details opened inside the comparison")
    }

    // MARK: renders

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let seeded = try seedThree(flapping: true)
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: root)
        model.rides.open()
        spin { model.rides.storageReady && model.rides.history == .loaded }
        let flapping = try XCTUnwrap(model.rides.rides.first { $0.label == "Flapping" }).id
        // The whole page in a tall window (the section under Battery & energy): one, four and no codes, at the phone's
        // width and the iPhone Duo open (the details' 640 pt column, centred).
        for (name, id) in [("one-code", seeded.one), ("four-codes", seeded.four), ("no-codes", seeded.none)] {
            for (size, tag) in [(CGSize(width: 393, height: 1800), "phone"), (CGSize(width: 951, height: 1500), "duo-open")] {
                for scheme in [ColorScheme.dark, .light] {
                    let page = NavigationStack { RideDetailView(id: id) }
                        .environment(\.searchPage, Route.rideDetailPage)
                        // A hosted window has no scene: in the app the scene is active while the page shows.
                        .environment(\.scenePhase, .active)
                        .environmentObject(model).environmentObject(Router())
                    let image = render(page, size, scheme, settle: 2.0)
                    try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir)
                        .appendingPathComponent("ride-warning-codes-\(tag)-\(name)-\(scheme == .dark ? "dark" : "light").png"))
                }
            }
        }
        // The flapping ride's section alone (100 rows), ending in "30 more codes not listed" and the note.
        let reader = RideWarningReader()
        reader.update(id: flapping, rides: model.rides, onScreen: true)
        spin { reader.known != nil }
        let known = try XCTUnwrap(reader.known)
        // Scrolled to its end, as Android's omitted shot: the last rows, the "more" line and the note.
        let section = ScrollView {
            VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                RideWarningCodesSection(known: known) { rows in
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                        if i > 0 { Divider().padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal) }
                        HStack { Text(row.label); Spacer(); Text(row.value).bold() }
                            .font(VoltType.rowValue.font).foregroundStyle(VoltPalette.text)
                            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal).frame(minHeight: 48)
                    }
                }
            }
            .padding(.horizontal, VoltMetrics.pageSide).padding(.bottom, 24)
        }
        .defaultScrollAnchor(.bottom)
        .background(VoltPalette.background)
        let image = render(section, CGSize(width: 393, height: 852), .dark, settle: 0.6)
        try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent("ride-warning-codes-phone-omitted-dark.png"))
    }

    @MainActor
    private func render<V: View>(_ view: V, _ size: CGSize, _ scheme: ColorScheme, settle: TimeInterval, scale: CGFloat = 2) -> UIImage {
        let host = UIHostingController(rootView: view)
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.overrideUserInterfaceStyle = host.overrideUserInterfaceStyle
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(settle)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        window.rootViewController = nil
        return image
    }
}
