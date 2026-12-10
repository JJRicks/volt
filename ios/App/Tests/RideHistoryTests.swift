// All rides & compare against the app's own storage (RideController's history actions): rename and delete on a saved
// ride and on the recording, a cut-short rename, the comparison's kept choice through a reload and a delete, the chart
// preview read off the main thread and dropped when the page goes, and two scooters' rides in one list. Synthetic data.

import XCTest
import VoltKit
@testable import Volt

final class RideHistoryTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var root: URL!
    private var rides: RideController!

    override func setUp() {
        suite = "volt-ride-history-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-ride-history-\(UUID().uuidString)", isDirectory: true)
        rides = RideController(root: root, settings: settings, clock: clock)
        rides.timerTicks = false
        rides.autoStartPolicy = AutoStartPolicy()
    }

    override func tearDown() {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func spin(_ until: () -> Bool, timeout: TimeInterval = 30) {
        let end = Date().addingTimeInterval(timeout)
        while !until() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// Finished synthetic rides for two scooters, oldest first; returns their ids.
    @discardableResult
    private func seed(_ count: Int, scooters: [String] = ["UT5"], active: Bool = false) throws -> [String] {
        let library = try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("rides-held"))
        var ids: [String] = []
        for i in 0..<count {
            let wall: Int64 = 1_791_806_400_000 + Int64(i) * 86_400_000
            let id = try library.start(scooterId: scooters[i % scooters.count], label: "Ride \(i)", wallMs: wall, monoMs: 0)
            for s in 0..<60 {
                let ms = Int64(s) * 1000
                try library.sample(wallMs: wall + ms, monoMs: ms, readings: [
                    ("speed_kmh", RideJournal.Reading(number: 18, text: "18", unit: "", sourceCmd: 0x92, updatedMonoMs: ms)),
                    ("power_w", RideJournal.Reading(number: 300, text: "300", unit: "", sourceCmd: 0x72, updatedMonoMs: ms)),
                    ("odometer_km", RideJournal.Reading(number: 100 + Double(s) * 0.01, text: "", unit: "", sourceCmd: 0x92, updatedMonoMs: ms))])
            }
            if !(active && i == count - 1) { _ = try library.stop(wallMs: wall + 60_000, monoMs: 60_000) }
            // A recording opened a moment after its last row resumes (the stale rule leaves it alone).
            else { rides.wallClock = { wall + 61_000 } }
            ids.append(id)
        }
        return ids
    }

    private func open() {
        rides.open()
        spin { self.rides.storageReady && self.rides.history == .loaded }
    }

    private func journal(_ id: String) -> URL { root.appendingPathComponent("rides/\(id).csv") }

    func testRenameWritesAndroidsRowAndTheListShowsIt() throws {
        let ids = try seed(2)
        open()
        var result: Bool?
        rides.rename(ids[0], to: "  Commute home  ") { result = $0 }
        spin { result != nil && self.rides.rides.contains { $0.label == "Commute home" } }
        XCTAssertEqual(result, true)
        XCTAssertEqual(rides.rides.first { $0.id == ids[0] }?.label, "Commute home")
        // Where Android keeps a name: an appended RENAME row in the journal, so a backup carries it.
        let text = try String(contentsOf: journal(ids[0]), encoding: .utf8)
        XCTAssertTrue(text.contains(",RENAME,"))
        XCTAssertTrue(text.hasSuffix("Commute home\n") || text.contains("Commute home"))
        // An empty name is refused, and the old one stays.
        result = nil
        rides.rename(ids[0], to: "   ") { result = $0 }
        spin { result != nil }
        XCTAssertEqual(result, false)
        XCTAssertEqual(try RideLibrary(directory: root.appendingPathComponent("rides")).get(ids[0])?.label, "Commute home")
    }

    /// A rename cut short (half a RENAME row, as a crash would leave it) keeps the old name and a readable ride.
    func testARenameCutShortKeepsTheOldName() throws {
        let ids = try seed(1)
        // The first half of Android's RENAME row, its line never finished.
        let half = "1,RENAME,2026-10-12T00:01:00.000Z,1791806460000,60000,,,,,,,,,,New na"
        let handle = try FileHandle(forWritingTo: journal(ids[0]))
        handle.seekToEndOfFile(); handle.write(Data(half.utf8)); try handle.close()
        open()
        let s = try XCTUnwrap(rides.rides.first { $0.id == ids[0] })
        XCTAssertEqual(s.label, "Ride 0")
        XCTAssertFalse(s.active)
    }

    /// Delete removes that ride's journal and nothing else; the recording is refused.
    func testDeleteRemovesOnlyThatRideAndNeverTheRecording() throws {
        let ids = try seed(3, active: true)
        open()
        XCTAssertEqual(rides.rides.map(\.id).sorted(), [ids[0], ids[1]].sorted(), "the recording isn't in the list")
        let held = root.appendingPathComponent("rides-held")
        try FileManager.default.createDirectory(at: held, withIntermediateDirectories: true)
        let before = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("rides").path).sorted()
        rides.comparisonChoice = [ids[0], ids[1]]
        XCTAssertTrue(rides.deleteRide(ids[0]))
        let after = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("rides").path).sorted()
        XCTAssertEqual(Set(before).subtracting(after), ["\(ids[0]).csv"], "exactly its journal")
        XCTAssertTrue(FileManager.default.fileExists(atPath: held.path), "never a folder")
        XCTAssertEqual(rides.comparisonChoice, [ids[1]], "gone from the comparison's choice")
        XCTAssertFalse(rides.deleteRide(ids[2]), "the recording can't be deleted")
        XCTAssertTrue(FileManager.default.fileExists(atPath: journal(ids[2]).path))
        XCTAssertFalse(rides.deleteRide(ids[0]), "already gone")
        spin { self.rides.rides.count == 1 }
        XCTAssertEqual(rides.rides.map(\.id), [ids[1]])
    }

    /// The comparison's choice survives the list reloading, as Android's ride_comparison does.
    func testTheComparisonChoiceSurvivesAReload() throws {
        let ids = try seed(4, scooters: ["UT5", "GT3"])
        open()
        rides.comparisonChoice = [ids[3], ids[1]]
        rides.loadRecent()
        spin { self.rides.history == .loaded }
        let again = RideController(root: root, settings: settings, clock: clock)
        XCTAssertEqual(again.comparisonChoice, [ids[3], ids[1]])
        // Two scooters' rides in one list, newest first.
        XCTAssertEqual(rides.rides.map(\.id), ids.reversed())
        XCTAssertEqual(Set(rides.rides.map(\.scooterId)), ["UT5", "GT3"])
        let lines = RideHistoryText.comparison(rides.rides[0], rides.rides[2], units: "km")
        XCTAssertEqual(lines.count, 11)
        XCTAssertEqual(lines[0].title, "Distance")
    }

    /// RidesScreen.showComparison's pair: View first and View second under the lines, each spoken as "View route of
    /// <name>" (the default name for an unnamed ride), each opening its own ride's details.
    func testTheComparisonOffersEachRidesRoute() throws {
        let ids = try seed(2)
        open()
        let a = try XCTUnwrap(rides.rides.first { $0.id == ids[0] }), b = try XCTUnwrap(rides.rides.first { $0.id == ids[1] })
        let buttons = ComparisonSheet.viewButtons(a, b)
        XCTAssertEqual(buttons.map(\.id), [a.id, b.id])
        XCTAssertEqual(buttons.map(\.label), [TextCatalog.string("rides_view_first"), TextCatalog.string("rides_view_second")])
        XCTAssertEqual(buttons.map(\.label), ["View first", "View second"])
        XCTAssertEqual(buttons[0].spoken, "View route of " + RideHistoryText.name(a))
        XCTAssertEqual(buttons[1].spoken, TextCatalog.string("rides_view_route_of", RideHistoryText.name(b)))
        XCTAssertEqual(buttons.map(\.identifier), ["ride-compare-view-first", "ride-compare-view-second"])
    }

    /// p54 C1a (C.md N6): compareLine's weights, the label at 1.2 and each value at 1 (RidesScreen.java:2420, :2477), so a
    /// label gets 37.5% of the row rather than a third; Android's lines stay in columns at 393 pt with the default text.
    func testTheComparisonColumnsShareTheRowByWeight() throws {
        XCTAssertEqual(CompareColumns.weights, [1.2, 1, 1])
        let widths = CompareColumns.widths(320)
        XCTAssertEqual(widths[0], 120, accuracy: 1e-9)
        XCTAssertEqual(widths[1], 100, accuracy: 1e-9)
        XCTAssertEqual(widths[2], 100, accuracy: 1e-9)
        XCTAssertEqual(CompareColumns.widths(0), [0, 0, 0])
        XCTAssertEqual(CompareColumns.valueLead, 6)
        let ids = try seed(2)
        open()
        let a = try XCTUnwrap(rides.rides.first { $0.id == ids[0] }), b = try XCTUnwrap(rides.rides.first { $0.id == ids[1] })
        let lines = RideHistoryText.comparison(a, b, units: "km")
        let names = [RideHistoryText.name(a), RideHistoryText.name(b)]
        XCTAssertFalse(ComparisonSheet.stacks(lines, names: names, width: 393 - 2 * VoltMetrics.pageSide, .large), "columns at 393 pt")
        XCTAssertTrue(ComparisonSheet.stacks(lines, names: names, width: 393 - 2 * VoltMetrics.pageSide, .accessibility1), "stacked at AX sizes")
    }

    /// The open comparison reads its pair by id from the saved list: a rename shows in it, and deleting either ride
    /// closes it (#889 r1 F01).
    func testTheComparisonFollowsARenameAndClosesOnADelete() throws {
        let ids = try seed(3)
        open()
        let pair = try XCTUnwrap(ComparisonPair([ids[0], ids[1]], in: rides.rides))
        XCTAssertEqual([pair.a.id, pair.b.id], [ids[0], ids[1]])
        var result: Bool?
        rides.rename(ids[1], to: "Commute home") { result = $0 }
        spin { result != nil && self.rides.rides.contains { $0.label == "Commute home" } }
        let renamed = try XCTUnwrap(ComparisonPair([ids[0], ids[1]], in: rides.rides))
        XCTAssertEqual(renamed.b.label, "Commute home")
        XCTAssertEqual(renamed.id, pair.id, "the same sheet, not a new one")
        XCTAssertTrue(rides.deleteRide(ids[0]))
        spin { !self.rides.rides.contains { $0.id == ids[0] } }
        XCTAssertNil(ComparisonPair([ids[0], ids[1]], in: rides.rides), "a deleted ride closes the comparison")
        XCTAssertNotNil(ComparisonPair([ids[2], ids[1]], in: rides.rides))
        XCTAssertNil(ComparisonPair(nil, in: rides.rides))
        XCTAssertNil(ComparisonPair([ids[1]], in: rides.rides))
    }

    /// The chart preview is read off the main thread, and a page that has gone never gets it.
    func testTheChartPreviewIsReadOffTheMainThreadAndDroppedWhenThePageGoes() throws {
        let ids = try seed(1)
        open()
        let gate = DispatchSemaphore(value: 0)
        rides.queue.async { gate.wait() }
        var delivered: [RideStore.Point]?
        let load = rides.loadTrend(ids[0]) { delivered = $0 }
        // The queue is held: the main thread carries on, nothing delivered yet.
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertNil(delivered)
        gate.signal()
        spin { delivered != nil }
        XCTAssertGreaterThan(delivered?.count ?? 0, 10)
        // Leaving first: never delivered.
        rides.queue.async { gate.wait() }
        var late: [RideStore.Point]?
        let gone = rides.loadTrend(ids[0]) { late = $0 }
        gone.cancel()
        gate.signal()
        rides.drain()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertNil(late)
        _ = load
    }

    /// Renaming the recording renames the card's ride too.
    func testRenamingTheRecording() throws {
        let ids = try seed(1, active: true)
        open()
        XCTAssertEqual(rides.active?.id, ids[0])
        var result: Bool?
        rides.rename(ids[0], to: "Live one") { result = $0 }
        spin { result != nil }
        XCTAssertEqual(result, true)
        XCTAssertEqual(rides.active?.label, "Live one")
    }

    /// #768 F04: every ride-details tile glyph (the journey and energy tiles, and Phone & route's GPS distance and
    /// Ascent / descent) is one Android draws, never the circle stand-in.
    func testEveryRideDetailsTileGlyphIsDrawn() throws {
        try seed(1)
        open()
        let ride = try XCTUnwrap(rides.rides.first)
        var keys: [String] = []
        for units in ["mi", "km", "dual"] {
            let d = RideHistoryText.details(ride, units: units, temperature: "c")
            keys += (d.journey + d.energyTiles).map(\.glyph)
        }
        keys += PhoneRouteText.glyphs
        XCTAssertTrue(keys.contains("hill"))
        for key in Set(keys) { XCTAssertTrue(RideGlyph.draws(key), "\(key) falls back to a circle") }
    }

    /// The live card's Notes (recordingNotes): Save writes the recording's notes and the card's summary shows them; a
    /// ride that is no longer the recording gets "Ride ended · notes not saved" and nothing is written.
    func testNotesSaveOnlyWhileTheSameRideRecords() throws {
        let ids = try seed(2, active: true)
        open()
        XCTAssertEqual(rides.active?.id, ids[1])
        var result: RideController.NotesSave?
        rides.saveNotes("Sport mode, hills", for: ids[1]) { result = $0 }
        spin { result != nil }
        XCTAssertEqual(result, .saved)
        XCTAssertEqual(rides.active?.notes, "Sport mode, hills")
        result = nil
        let before = try Data(contentsOf: journal(ids[0]))
        rides.saveNotes("Not this one", for: ids[0]) { result = $0 }
        spin { result != nil }
        XCTAssertEqual(result, .ended)
        XCTAssertEqual(try Data(contentsOf: journal(ids[0])), before, "a finished ride's journal is untouched")
    }

    // MARK: #719 review gates (F04, F06, F09, F11)

    /// F04: the rename field keeps what the journal keeps, 200 UTF-16 units, whole characters only.
    func testTheRenameFieldCountsWhatTheJournalKeeps() {
        let letters = String(repeating: "a", count: 199)
        XCTAssertEqual(RenameRideSheet.limited(letters + "🛴"), letters, "an emoji past the 200 units isn't taken")
        XCTAssertEqual(RenameRideSheet.limited(String(repeating: "a", count: 198) + "🛴").utf16.count, 200)
        XCTAssertEqual(RenameRideSheet.limited("Café"), "Café")
        let kept = RenameRideSheet.limited(String(repeating: "é", count: 300))
        XCTAssertEqual(kept.utf16.count, 200)
    }

    /// F06: ride_chart_series is a string set (Android's and the registry's); an older comma string is read once and
    /// rewritten as the set.
    func testTheChartChoiceIsAStringSet() {
        XCTAssertEqual(RideChartPanel.readChoice(settings), ["power_w", "speed_kmh"], "absent: the defaults")
        settings.set("power_w,voltage_v", forKey: "ride_chart_series")
        XCTAssertEqual(RideChartPanel.readChoice(settings), ["power_w", "voltage_v"])
        XCTAssertEqual(settings.stringArray(forKey: "ride_chart_series"), ["power_w", "voltage_v"], "rewritten as the set")
        settings.set(["battery_percent"], forKey: "ride_chart_series")
        XCTAssertEqual(RideChartPanel.readChoice(settings), ["battery_percent"], "a set restored from a backup is read")
    }

    /// F09: a lone sample between two missing values draws as a dot; F11: before a touch the readout starts at the last
    /// time every chosen series has a real reading.
    func testALoneSampleIsADotAndTheReadoutStartsOnRealReadings() {
        let values = [RideChartData.Value(time: 0, value: 1, segment: 0), RideChartData.Value(time: 1000, value: 2, segment: 0),
                      RideChartData.Value(time: 2000, value: nil, segment: 0), RideChartData.Value(time: 3000, value: 5, segment: 0),
                      RideChartData.Value(time: 4000, value: nil, segment: 0)]
        let energy = RideChartData.Series(key: "wh_per_distance", unit: "Wh/mi", color: 0, index: 7, values: values, scale: nil)
        let strokes = RideChartPanel.strokes(energy, 0, values.count)
        XCTAssertEqual(strokes.runs, [[0, 1]])
        XCTAssertEqual(strokes.lone, [3], "the reading between two missing ones is a dot")
        let speed = RideChartData.Series(key: "speed_kmh", unit: "mph", color: 0, index: 1,
                                         values: (0...4).map { RideChartData.Value(time: Int64($0) * 1000, value: 10, segment: 0) }, scale: nil)
        XCTAssertEqual(RideChartData.lastSampleTime([speed, energy]), 3000, "not the ride's end, where energy has no value")
        XCTAssertTrue(RideChartData.lastSampleTime([]).isNaN)
    }
}
