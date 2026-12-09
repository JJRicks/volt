// Parity lane P4 (Rides list and Recording settings): auto-record's background switch (AutoStartPolicy.recordsNow with
// auto_record_background), All rides' record button rule, and the list's extras read off the main thread: the saved
// rides' size (measureStorage) and the route thumbnails (loadThumbnails, cached by journal length and time).
import XCTest
import VoltKit
@testable import Volt

private let testKey = "860012345678"

final class RideListTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var transport: RideScooterTransport!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var root: URL!
    private var odometer = 12_000

    override func setUp() {
        suite = "volt-ride-list-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-ride-list-tests-\(UUID().uuidString)", isDirectory: true)
        let m = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        m.rides.timerTicks = false
        m.rides.autoStartPolicy = AutoStartPolicy()
        m.makeTransport = { [unowned self] _, _ in
            let t = RideScooterTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
        }
        model = m
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        try? model.keys.save(testKey, for: scooter.id)
    }

    override func tearDown() {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// The rides queue dry, then the main queue up to everything posted to it so far.
    private func settle(_ until: () -> Bool = { true }) {
        let end = Date().addingTimeInterval(30)
        repeat {
            model.rides.drain()
            var reached = false
            DispatchQueue.main.async { reached = true }
            while !reached && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        } while !until() && Date() < end
    }

    private func spin(_ until: () -> Bool) {
        let end = Date().addingTimeInterval(30)
        while !until() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// Waits for the work already on the list queue (measureStorage, loadThumbnails), then for its hops back to the main
    /// queue. The queue runs at background priority, which a busy runner can hold off past any fixed wait (GitHub's
    /// Xcode runner held a thumbnail for over 30 s, #806's CI); a sync from here lends it this thread's priority and
    /// returns once the queued reads have run, so the wait ends on their completion rather than on a clock.
    private func drainList() {
        RideController.listQueue.sync {}
        var landed = false
        DispatchQueue.main.async { landed = true }
        while !landed { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// Seconds of riding at 15 km/h, each a link change the auto start looks at.
    private func move(_ seconds: Int) {
        for _ in 0..<seconds where !model.rides.recording {
            transport.ride(speedTenths: 150, odometerTenths: odometer)
            settle()
            clock.advance(1_000)
            model.rides.linkChanged()
            settle()
        }
    }

    /// ScooterService: AutoStartPolicy.recordsNow(autoRecord, background, visible). Out of sight, Record rides
    /// automatically starts nothing until Start recording in the background is on; on screen it never needed it.
    func testOutOfSightAutoRecordWaitsForTheBackgroundSwitch() throws {
        settings.set(true, forKey: "auto_record_rides")
        model.backgroundConnection = true // the link stays out of sight
        model.appVisible(true)
        clock.advance(3_000)
        settle { self.model.rides.storageReady && self.model.rides.history == .loaded }
        XCTAssertEqual(model.connection?.phase, .ready)
        model.appVisible(false)
        settle()
        move(15)
        XCTAssertFalse(model.rides.recording, "out of sight, the background switch off: no recording")
        XCTAssertEqual(model.connection?.phase, .ready, "the link stayed")
        settings.set(true, forKey: "auto_record_background")
        move(15)
        XCTAssertTrue(model.rides.recording, "out of sight with the background switch on: the moving scooter records")
        XCTAssertEqual(model.rides.stop(), .stopped)
    }

    /// RidesScreen.refresh: the record button works with the storage and a ready scooter, or while simulating (a tap
    /// leaves the simulation); otherwise it waits greyed.
    func testAllRidesRecordButtonRule() {
        XCTAssertTrue(AllRidesRecordCard.enabled(simulating: false, storage: true, ready: true))
        XCTAssertFalse(AllRidesRecordCard.enabled(simulating: false, storage: true, ready: false))
        XCTAssertFalse(AllRidesRecordCard.enabled(simulating: false, storage: false, ready: true))
        XCTAssertTrue(AllRidesRecordCard.enabled(simulating: true, storage: false, ready: false))
        XCTAssertEqual(L.ridesStartRecording, "Start recording")
        XCTAssertEqual(L.recordInBackground, "Start recording in the background")
    }

    /// AutoStartPolicy.backgroundSwitchDrawnOn: Recording settings draws the background switch on only while Record
    /// rides automatically is on; its stored value is kept meanwhile.
    func testTheBackgroundSwitchIsDrawnOffWhileAutoRecordIsOff() {
        XCTAssertFalse(AutoStartPolicy.backgroundSwitchDrawnOn(autoRecord: false, backgroundAllowed: true))
        XCTAssertTrue(AutoStartPolicy.backgroundSwitchDrawnOn(autoRecord: true, backgroundAllowed: true))
        XCTAssertFalse(AutoStartPolicy.backgroundSwitchDrawnOn(autoRecord: true, backgroundAllowed: false))
        XCTAssertEqual(PrefsRegistry.App.autoRecordBackground.defaultValue, false, "off by default, absent is off")
    }

    /// RidesScreen.measureStorage and loadThumbnails: the size of the rides and phone-rides folders after a load, and a
    /// shown ride's outline read off the main thread, then from the cache while its journal is unchanged.
    func testStoredSizeAndThumbnailsArriveFromTheirQueue() throws {
        let library = try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("rides-held"))
        let wall: Int64 = 1_791_806_400_000
        let id = try library.start(scooterId: "UT5", label: "Ride", wallMs: wall, monoMs: 0)
        for s in 0..<30 {
            let ms = Int64(s) * 1000
            try library.sample(wallMs: wall + ms, monoMs: ms, readings: [
                ("speed_kmh", RideJournal.Reading(number: 18, text: "18", unit: "", sourceCmd: 0x92, updatedMonoMs: ms))])
        }
        _ = try library.stop(wallMs: wall + 30_000, monoMs: 30_000)
        let phone = root.appendingPathComponent("phone-rides", isDirectory: true)
        try FileManager.default.createDirectory(at: phone, withIntermediateDirectories: true)
        var journal = "VOLT_PHONE_RIDE_V1\nSTART,1,0,\n"
        for i in 0..<10 { journal += "GPS,\(i),\(i),\(45.5 + Double(i) * 0.001),\(-122.6 + Double(i) * 0.002),4,0,0,0\n" }
        try Data(journal.utf8).write(to: phone.appendingPathComponent(id + "-phone.csv"))

        model.rides.open()
        settle { self.model.rides.history == .loaded }
        drainList()
        let expected = RouteThumbnail.bytes(root.appendingPathComponent("rides")) + RouteThumbnail.bytes(phone)
        XCTAssertEqual(model.rides.storedBytes, expected)
        XCTAssertTrue(RideHistoryText.historyCount(1, storedBytes: model.rides.storedBytes).hasPrefix("1 ride · "))

        XCTAssertNil(model.rides.thumbnails[id], "nothing until it's read")
        model.rides.loadThumbnails([id, "../escape", "no-such-ride"])
        drainList()
        let route = try XCTUnwrap(model.rides.thumbnails[id])
        XCTAssertEqual(route, RouteThumbnail.read(phone.appendingPathComponent(id + "-phone.csv")))
        XCTAssertEqual(route.count, 2 + 2 * 10)
        XCTAssertEqual(model.rides.thumbnails["no-such-ride"], [], "no journal: no route, the placeholder")
        XCTAssertNil(model.rides.thumbnails["../escape"], "not a ride id: never read")
        // A second ask with the journal unchanged comes from the cache, in the same turn.
        model.rides.thumbnails = [:]
        model.rides.loadThumbnails([id])
        XCTAssertEqual(model.rides.thumbnails[id], route)
    }

    /// ShortRideUndoBar's sizes: at most 560 wide, 12 from the window's edge (the foot, or the status bar in riding
    /// mode), 16 of travel.
    func testUndoBarSizesAreAndroids() {
        XCTAssertEqual([ShortRideUndoLayout.maxWidth, ShortRideUndoLayout.margin, ShortRideUndoLayout.travel], [560, 12, 16])
    }

    // MARK: #775 r1 and row 11

    /// F02: Connect to record with Bluetooth not allowed opens Settings (Allow Bluetooth); with it off, the hint saying
    /// where to turn it on; otherwise the scooter connects (Android's host.connect, the iPhone's connection details).
    func testConnectToRecordFollowsBluetooth() {
        XCTAssertEqual(AllRidesRecordCard.connectAction(.unauthorized), .allowBluetooth)
        XCTAssertEqual(AllRidesRecordCard.connectAction(.off), .turnOnBluetooth)
        for ready in [BluetoothAvailability.ready, .unknown, .unsupported] { XCTAssertEqual(AllRidesRecordCard.connectAction(ready), .connect) }
    }

    /// F01: the background switch's note says what the iPhone does: the route starts once Volt is opened
    /// (PhoneSensors.cameOnScreen), where Android's ride never gets one.
    func testTheBackgroundNoteSaysTheRouteStartsWhenVoltOpens() {
        XCTAssertEqual(L.recordInBackgroundNote,
                       "A ride that starts while Volt is in the background or with the screen locked has no GPS route until you open Volt.")
    }

    /// Row 11: the ride chart offers GPS accuracy and the distance line after build()'s eight, with Android's legend
    /// names (the GPS track's distance says GPS) and accuracy's "±12 ft" and "≥" top mark.
    func testTheRideChartOffersAccuracyAndDistance() {
        XCTAssertEqual(L.chartLabel("gps_accuracy"), "GPS accuracy")
        XCTAssertEqual(L.chartLabel(RideChartData.gpsDistanceLabel), TextCatalog.string("readings_chart_gps_distance"))
        XCTAssertEqual(L.chartLabel(RideChartData.distanceKey), TextCatalog.string("readings_chart_distance"))
        let offered = RideChartFullView.previewSeries([], phone: nil, miles: true, inferRegen: false)
        // #969: Battery temperature sits between GPS accuracy and distance (distance stays last).
        XCTAssertEqual(offered.map(\.key).suffix(3), [GpsAccuracy.key, RideChartData.temperatureKey, RideChartData.distanceKey])
        XCTAssertEqual(L.chartLabel(RideChartData.temperatureKey), "Battery temperature")
        let accuracy = RideChartData.Series(key: GpsAccuracy.key, unit: "ft", color: GpsAccuracy.color, index: GpsAccuracy.chartIndex,
                                            values: [RideChartData.Value(time: 0, value: 12.4, segment: 0), RideChartData.Value(time: 1000, value: 95, segment: 0)],
                                            scale: ChartScale.Range(0, 40))
        XCTAssertEqual(RideChartPanel.sampleValue(accuracy, accuracy.values[0]), "±12 ft")
        XCTAssertEqual(RideChartPanel.axisText(accuracy, 40), "≥40", "a worse fix draws at the top edge")
        XCTAssertEqual(RideChartPanel.axisText(accuracy, 20), "20")
    }

    /// #797 r1: the inline graph has RideChartView's axis columns, so GPS accuracy's top tick reads "≥40" only when
    /// worse fixes draw at the top edge (the same text the full chart's column draws).
    func testTheInlineAxisMarksAClippedAccuracyTop() {
        func accuracy(_ values: [Double]) -> RideChartData.Series {
            RideChartData.Series(key: GpsAccuracy.key, unit: "ft", color: GpsAccuracy.color, index: GpsAccuracy.chartIndex,
                                 values: values.enumerated().map { RideChartData.Value(time: Int64($0.offset) * 1000, value: $0.element, segment: 0) },
                                 scale: ChartScale.Range(0, 40))
        }
        func top(_ s: RideChartData.Series) -> String { RideChartPanel.axisText(s, s.scale.at(1)) }
        XCTAssertEqual(top(accuracy([12, 95])), "≥40")
        XCTAssertEqual(top(accuracy([12, 30])), "40", "nothing past the top")
        let speed = RideChartData.Series(key: "gps_speed", unit: "mph", color: 0, index: 2, values: [RideChartData.Value(time: 0, value: 95, segment: 0)],
                                         scale: ChartScale.Range(0, 40))
        XCTAssertFalse(top(speed).hasPrefix("≥"), "accuracy only")
        let column = try! XCTUnwrap(RideChartAxes.columns([accuracy([12, 95])], typeSize: .large).first)
        XCTAssertTrue((30...48).contains(column), "fitted between ChartAxisLayout's 30 and RideChartView's 48: \(column)")
        // #801 r1 F02: the hidden "≥40" mark is spoken with the chart's value, only for a clipped accuracy line.
        let clipped = RideChartPanel.spoken([accuracy([12, 95])], at: 0)
        XCTAssertTrue(clipped.contains("±12 ft"), clipped)
        XCTAssertTrue(clipped.hasSuffix("the scale stops at 40 ft; higher readings are drawn at its top"), clipped)
        XCTAssertTrue(RideChartPanel.spoken([accuracy([12, 95])], at: .nan).contains("the scale stops at 40 ft"), "before any cursor too")
        XCTAssertFalse(RideChartPanel.spoken([accuracy([12, 30])], at: 0).contains("the scale stops"), "nothing past the top")
        XCTAssertNil(RideChartPanel.clippedSpoken(speed), "accuracy only")
    }

    /// #801 r1 F01: three lines on a phone's card show whole columns (the third a drag away), never a cut one.
    func testTheAxisStripShowsWholeColumns() {
        func line(_ key: String, _ unit: String, _ top: Double) -> RideChartData.Series {
            RideChartData.Series(key: key, unit: unit, color: 0, index: 0, values: [RideChartData.Value(time: 0, value: top / 2, segment: 0)],
                                 scale: ChartScale.Range(-top, top))
        }
        let selected = [line("power_w", "W", 1500), line("speed_kmh", "mph", 20), line("voltage_v", "V", 60)]
        let columns = RideChartAxes.columns(selected, typeSize: .large)
        XCTAssertTrue(columns.allSatisfy { (30...48).contains($0) }, "\(columns)")
        let strip = RideChartAxes.strip(columns, chartWidth: 345)
        let shown = ChartAxisLayout.shown(columns.map(Double.init), strip: Double(strip))
        XCTAssertEqual(Double(strip), columns.prefix(shown).reduce(0) { $0 + Double($1) }, accuracy: 0.001, "whole columns only")
        XCTAssertLessThan(shown, 3, "the third is a drag away on a 393 pt phone")
        XCTAssertEqual(RideChartAxes.strip(columns, chartWidth: 2000), columns.reduce(0, +), "a wide chart shows them all")
    }
}
