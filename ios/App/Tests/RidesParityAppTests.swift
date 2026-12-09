// Compare two rides' phone recordings against the app's own storage (RideController.loadComparisonTracks, Android's
// showComparison phoneLoader): read off the main thread, a ride without a journal as no track (its lines say Not measured
// and "—"), and a journal that can't be read leaves the GPS lines out. Synthetic data only (open ocean near 0.5 N, 160 W).

import SwiftUI
import XCTest
import VoltKit
@testable import Volt

final class RidesParityAppTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var root: URL!
    private var rides: RideController!

    override func setUp() {
        suite = "volt-rides-parity-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-rides-parity-app-\(UUID().uuidString)", isDirectory: true)
        rides = RideController(root: root, settings: settings, clock: ManualScheduler())
        rides.timerTicks = false
        rides.autoStartPolicy = AutoStartPolicy()
    }

    override func tearDown() {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func spin(_ until: () -> Bool, timeout: TimeInterval = 20) {
        let end = Date().addingTimeInterval(timeout)
        while !until() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// Twenty fixes heading north at 5.5 m/s, the barometer climbing about half a metre a second, and one motion summary.
    private func seedPhone(_ id: String) throws {
        let journal = try PhoneRideJournal(directory: root.appendingPathComponent("phone-rides", isDirectory: true))
        let w0: Int64 = 1_791_806_400_000, m0: Int64 = 1000
        try journal.start(id, wallMs: w0, monoMs: m0)
        var rows = ""
        for t in 1...20 {
            let wall = w0 + Int64(t) * 1000, mono = m0 + Int64(t) * 1000
            rows += PhoneRideJournal.row("GPS", wall, mono, [.double(0.5 + Double(t) * 5.5 / 111_195.0), .double(-160.0), .double(4.0),
                                                              .double(5.5), .double(0.4), .double(12.0 + Double(t) * 0.5), .double(3.0)])
            rows += PhoneRideJournal.row("PRESSURE", wall + 100, mono + 100, [.double(1013.25 - Double(t) * 0.06)])
        }
        rows += PhoneRideJournal.row("MOTION", w0 + 20_500, m0 + 20_500, [.int(40), .double(1.5)])
        try journal.appendBatch(id, journal: rows, motion: "")
        try journal.stop(id, wallMs: w0 + 21_000, monoMs: m0 + 21_000)
    }

    private func compare(_ a: String, _ b: String) -> (PhoneTrack?, PhoneTrack?)?? {
        var answer: (PhoneTrack?, PhoneTrack?)??
        rides.loadComparisonTracks(a, b) { tracks in
            XCTAssertTrue(Thread.isMainThread)
            answer = .some(tracks)
        }
        spin { answer != nil }
        return answer
    }

    func testComparisonReadsBothRecordingsAndAMissingOneIsNoTrack() throws {
        try seedPhone("ride-a")
        let answer = try XCTUnwrap(compare("ride-a", "ride-b"), "answered")
        let tracks = try XCTUnwrap(answer, "both read")
        let a = try XCTUnwrap(tracks.0)
        XCTAssertEqual(a.locationCount, 20)
        XCTAssertEqual(a.motionSampleCount, 40)
        XCTAssertNil(tracks.1, "no journal: no track")
        let lines = PhoneRouteText.comparison(tracks.0, tracks.1, units: "km")
        XCTAssertEqual(lines.map(\.title), ["GPS distance", "Estimated ascent", "Estimated descent"])
        XCTAssertEqual(lines.map(\.second), ["Not measured", "—", "—"])
        XCTAssertTrue(lines[1].first.hasPrefix("≈"), lines[1].first)
    }

    /// #1024 r1: the phone journals are read on their own queue, after the recorder drains on the rides queue, so a Stop
    /// (the rides queue's queue.sync) never waits behind a long replay; held here, the rides queue still runs work.
    func testPhoneReadsNeverHoldTheRidesQueue() throws {
        try seedPhone("ride-a")
        try seedPhone("ride-b")
        for comparison in [false, true] {
            let hold = DispatchSemaphore(value: 0)
            var holding = false, answered = false, queueRan = false
            rides.beforePhoneRead = { holding = true; hold.wait() }
            if comparison { rides.loadComparisonTracks("ride-a", "ride-b") { _ in answered = true } }
            else { rides.loadPhoneTrack("ride-a") { _ in answered = true } }
            spin({ holding }, timeout: 5)
            rides.queue.async { queueRan = true }
            spin({ queueRan }, timeout: 3)
            hold.signal()
            XCTAssertTrue(queueRan, "the rides queue ran while the phone read was held (comparison: \(comparison))")
            spin { answered }
            XCTAssertTrue(answered)
            rides.beforePhoneRead = nil
        }
    }

    /// #1024 r1: a ride value row stacks by measured width, not by the Dynamic Type category alone: at 320 pt with Volt's
    /// 140% and the largest standard size "Acceleration" can't fit whole in its half, so the value goes under it (before,
    /// side by side, the word broke inside); at the default sizes the row stays side by side; the accessibility sizes
    /// always stack.
    @MainActor
    func testARideValueRowStacksWhenAWordCantFitItsHalf() {
        let saved = VoltTextScale.factor
        defer { VoltTextScale.factor = saved }
        let row: CGFloat = 320 - 2 * 16
        let label = TextCatalog.string("rides_acceleration")
        XCTAssertFalse(label.isEmpty)
        VoltTextScale.factor = 1
        XCTAssertFalse(RideValueRowFit.stacked(label: label, value: "3.2 s", partial: false, quiet: false, width: row, typeSize: .large))
        XCTAssertFalse(RideValueRowFit.stacked(label: label, value: "3.2 s", partial: false, quiet: false, width: 0, typeSize: .xxxLarge),
                       "not measured yet: side by side below the accessibility sizes")
        XCTAssertTrue(RideValueRowFit.stacked(label: label, value: "3.2 s", partial: false, quiet: false, width: row, typeSize: .accessibility1))
        VoltTextScale.factor = 1.4
        let half = (row - 2 * VoltMetrics.groupCardPaddingHorizontal - RideValueRowFit.gap) / 2
        let need = RideValueRowFit.longest(label, VoltType.rowValue.uiFont(.xxxLarge))
        XCTAssertGreaterThan(need, half, "\(label) needs \(need) pt of a \(half) pt half")
        XCTAssertTrue(RideValueRowFit.stacked(label: label, value: "3.2 s", partial: false, quiet: false, width: row, typeSize: .xxxLarge))
        XCTAssertFalse(RideValueRowFit.stacked(label: label, value: "3.2 s", partial: false, quiet: false, width: 2 * need + 60, typeSize: .xxxLarge),
                       "a row wide enough keeps them side by side")
    }

    func testAnUnreadableRecordingLeavesTheLinesOut() throws {
        try seedPhone("ride-a")
        // A folder where the journal should be: it exists, and reading it fails.
        try FileManager.default.createDirectory(at: root.appendingPathComponent("phone-rides/ride-b-phone.csv", isDirectory: true),
                                                withIntermediateDirectories: true)
        let answer = try XCTUnwrap(compare("ride-a", "ride-b"), "answered")
        XCTAssertNil(answer, "a failed read: no GPS lines")
    }
}
