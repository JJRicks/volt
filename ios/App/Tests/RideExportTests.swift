// Export ride data against the app's own storage (RideController+Export): what a saved ride offers, one file staged
// for the share sheet, several copied into a folder with " (1)" names, a cancelled export, a folder that can't be
// written, no staging folder left on any path, the remembered choice through a relaunch, the page left mid-export, and
// a large ride written off the main thread (held on its queue, no timing). Synthetic data only.

import XCTest
import VoltKit
@testable import Volt

final class RideExportTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var root: URL!
    private var cache: URL!
    private var rides: RideController!

    override func setUp() {
        suite = "volt-ride-export-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-ride-export-\(UUID().uuidString)", isDirectory: true)
        cache = root.appendingPathComponent("cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        rides = RideController(root: root, settings: settings, clock: clock)
        rides.timerTicks = false
        rides.autoStartPolicy = AutoStartPolicy()
    }

    override func tearDown() {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("locked").path)
        try? FileManager.default.removeItem(at: root)
    }

    private func spin(_ until: () -> Bool, timeout: TimeInterval = 60) {
        let end = Date().addingTimeInterval(timeout)
        while !until() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// One finished synthetic ride of `rows` samples; returns its id.
    private func seed(rows: Int = 60) throws -> String {
        let library = try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("rides-held"))
        let wall: Int64 = 1_791_806_400_000
        let id = try library.start(scooterId: "UT5", label: "Ride", wallMs: wall, monoMs: 0)
        for s in 0..<rows {
            let ms = Int64(s) * 1000
            try library.sample(wallMs: wall + ms, monoMs: ms, readings: [
                ("speed_kmh", RideJournal.Reading(number: 18, text: "18", unit: "", sourceCmd: 0x92, updatedMonoMs: ms)),
                ("power_w", RideJournal.Reading(number: 300, text: "300", unit: "", sourceCmd: 0x72, updatedMonoMs: ms)),
                ("odometer_km", RideJournal.Reading(number: 100 + Double(s) * 0.01, text: "", unit: "", sourceCmd: 0x92, updatedMonoMs: ms))])
        }
        _ = try library.stop(wallMs: wall + Int64(rows) * 1000, monoMs: Int64(rows) * 1000)
        rides.open()
        spin { rides.rides.count == 1 }
        return id
    }

    private func exportRide(_ id: String) -> RideController.ExportRide? {
        var got: RideController.ExportRide?, done = false
        rides.exportRide(id, zone: TimeZone(identifier: "America/Denver")!) { got = $0; done = true }
        spin { done }
        return got
    }

    private func write(_ ride: RideController.ExportRide, _ formats: [RideExportFiles.Format], job: ExportJob = ExportJob())
        -> Result<RideController.ExportFiles, RideController.ExportFailure>? {
        var got: Result<RideController.ExportFiles, RideController.ExportFailure>?
        rides.writeExport(ride, formats, cache: cache, job: job) { got = $0 }
        spin { got != nil }
        return got
    }

    private func staging() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: cache.path)) ?? []).filter { RideExportFiles.isStaging(cache.appendingPathComponent($0)) }
    }

    func testASavedRideOffersTheScooterFilesAndNoPhoneOnes() throws {
        let id = try seed()
        let ride = try XCTUnwrap(exportRide(id))
        XCTAssertEqual(ride.stem, RideExportFiles.stem(id, ride.summary.startWallMs, TimeZone(identifier: "America/Denver")!))
        XCTAssertNil(ride.phone, "the iPhone records no phone journal yet")
        XCTAssertEqual(RideExportFiles.listed(ride.phone), [.EVERYTHING_JSON, .SENSOR_CSV, .ANALYSIS_JSON])
        XCTAssertEqual(RideExportFiles.why(.GPX, ride.phone), .NO_PHONE)
        XCTAssertTrue(ride.stem.hasPrefix("ride-2026-") && ride.stem.hasSuffix("-" + id.prefix(8)), ride.stem)
        XCTAssertNil(exportRide("00000000-0000-4000-8000-000000000000"), "no analysis: recording unavailable")
    }

    func testOneFileIsStagedForTheShareSheetAndRemovedAfter() throws {
        let ride = try XCTUnwrap(exportRide(try seed()))
        guard case let .success(made) = write(ride, [.ANALYSIS_JSON]) else { return XCTFail("no file") }
        XCTAssertEqual(made.files.count, 1)
        XCTAssertEqual(made.files[0].1.lastPathComponent, ride.stem + "-analysis.json")
        XCTAssertEqual(try String(contentsOf: made.files[0].1, encoding: .utf8), RideExportText.summaryJson(ride.summary))
        XCTAssertEqual(staging().count, 1)
        // The share sheet's completion (or its swipe-away) removes the staged file.
        RideExportFiles.remove(made.staging)
        XCTAssertEqual(staging(), [])
    }

    func testSeveralFilesGoToTheFolderBesideOnesOfTheSameName() throws {
        let ride = try XCTUnwrap(exportRide(try seed()))
        guard case let .success(made) = write(ride, [.EVERYTHING_JSON, .SENSOR_CSV, .ANALYSIS_JSON]) else { return XCTFail("no files") }
        let folder = root.appendingPathComponent("picked", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: folder.appendingPathComponent(ride.stem + "-sensors.csv"))
        var saved = -1
        rides.saveExport(made, to: folder) { saved = $0 }
        spin { saved >= 0 }
        XCTAssertEqual(saved, 3)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(names, [ride.stem + "-analysis.json", ride.stem + "-everything.json", ride.stem + "-sensors (1).csv", ride.stem + "-sensors.csv"])
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(ride.stem + "-sensors.csv"), encoding: .utf8), "mine", "never over the rider's file")
        XCTAssertEqual(staging(), [], "the staging folder goes once they're copied")
    }

    func testAFolderThatCantBeWrittenSavesNoneAndLeavesNoStaging() throws {
        let ride = try XCTUnwrap(exportRide(try seed()))
        guard case let .success(made) = write(ride, [.SENSOR_CSV, .ANALYSIS_JSON]) else { return XCTFail("no files") }
        let locked = root.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        XCTAssertEqual(RideController.save(made, to: locked), 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: locked.path), [])
        XCTAssertEqual(staging(), [])
    }

    func testACancelledExportHandsNothingOnAndLeavesNoStaging() throws {
        let ride = try XCTUnwrap(exportRide(try seed()))
        let job = ExportJob()
        job.cancel()
        guard case .failure(.cancelled) = write(ride, [.EVERYTHING_JSON, .SENSOR_CSV], job: job) else { return XCTFail("not cancelled") }
        XCTAssertEqual(staging(), [])
    }

    /// The page leaves while the files are written: held on the export queue, cancelled, then let go.
    func testLeavingThePageMidExportDropsTheFiles() throws {
        let ride = try XCTUnwrap(exportRide(try seed()))
        let job = ExportJob(), hold = DispatchSemaphore(value: 0)
        RideController.exportQueue.async { hold.wait() }
        var got: Result<RideController.ExportFiles, RideController.ExportFailure>?
        rides.writeExport(ride, [.EVERYTHING_JSON, .ANALYSIS_JSON], cache: cache, job: job) { got = $0 }
        job.cancel()
        hold.signal()
        spin { got != nil }
        guard case .failure(.cancelled) = got else { return XCTFail("handed on: \(String(describing: got))") }
        XCTAssertEqual(staging(), [])
    }

    /// Cancelled after the files are written but before they reach the main thread: still dropped.
    func testCancelledAfterWritingStillDropsTheFiles() throws {
        let ride = try XCTUnwrap(exportRide(try seed()))
        let job = ExportJob()
        var got: Result<RideController.ExportFiles, RideController.ExportFailure>?
        rides.writeExport(ride, [.ANALYSIS_JSON], cache: cache, job: job) { got = $0 }
        // The export queue finishes, then (before the main thread runs its answer) the page goes.
        RideController.exportQueue.sync { }
        job.cancel()
        spin { got != nil }
        guard case .failure(.cancelled) = got else { return XCTFail("handed on") }
        XCTAssertEqual(staging(), [])
    }

    func testTheChoiceSurvivesARelaunch() throws {
        let ride = try XCTUnwrap(exportRide(try seed()))
        XCTAssertEqual(RideExportFiles.initial(rides.exportChoice, ride.phone), [.EVERYTHING_JSON], "Android's first choice")
        rides.rememberExport([.SENSOR_CSV, .ANALYSIS_JSON], for: ride)
        let again = RideController(root: root, settings: settings, clock: clock)
        XCTAssertEqual(again.exportChoice, [.SENSOR_CSV, .ANALYSIS_JSON])
        XCTAssertEqual(RideExportFiles.initial(again.exportChoice, ride.phone), [.SENSOR_CSV, .ANALYSIS_JSON])
    }

    /// A long ride is written on the export queue: with that queue held, the main thread runs on and nothing has
    /// arrived; let go, the whole file comes.
    func testALargeRideIsWrittenOffTheMainThread() throws {
        let ride = try XCTUnwrap(exportRide(try seed(rows: 6000)))
        let hold = DispatchSemaphore(value: 0)
        RideController.exportQueue.async { hold.wait() }
        var got: Result<RideController.ExportFiles, RideController.ExportFailure>?
        rides.writeExport(ride, [.EVERYTHING_JSON, .SENSOR_CSV], cache: cache) { got = $0 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertNil(got, "nothing written while the export queue is held")
        hold.signal()
        spin { got != nil }
        guard case let .success(made) = got else { return XCTFail("no files") }
        let sensors = try String(contentsOf: made.files[1].1, encoding: .utf8)
        XCTAssertGreaterThan(sensors.split(separator: "\n").count, 6000)
        let everything = try Data(contentsOf: made.files[0].1)
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: everything))
        RideExportFiles.remove(made.staging)
    }

    func testLeftoverStagingFromAnEndedRunGoesAtLaunch() throws {
        let left = try RideExportFiles.newStaging(cache, now: 1_791_806_400_000)
        try Data("x".utf8).write(to: left.appendingPathComponent("a.json"))
        let mine = cache.appendingPathComponent("not-staging", isDirectory: true)
        try FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
        RideExportFiles.removeStale(cache, now: 0, all: true)
        XCTAssertEqual(staging(), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: mine.path), "only staging folders are removed")
    }

    /// At the accessibility sizes a file name may break after any hyphen rather than inside a number; the name is unchanged.
    func testFileNamesBreakAtHyphensAtTheLargestSizes() {
        let shown = RideExportFiles.shownName(.SENSOR_CSV, "ride-2026-12-02_19-29-ea47eaf7")
        XCTAssertEqual(RideExportSheet.shown(shown, wide: false), shown)
        let wide = RideExportSheet.shown(shown, wide: true)
        XCTAssertEqual(wide, "ride-\u{200B}2026-\u{200B}12-\u{200B}02_\u{200B}19-\u{200B}29-\u{200B}ea47eaf7-\u{200B}sensors.csv")
        XCTAssertEqual(wide.replacingOccurrences(of: "\u{200B}", with: ""), "ride-2026-12-02_19-29-ea47eaf7-sensors.csv")
    }

    /// #729 F01: the phone recording is read on the export queue: with that queue held, the rides queue (which a stop
    /// enters with queue.sync) is free, and the sheet's answer waits.
    func testTheExportReadLeavesTheRidesQueueFree() throws {
        let id = try seed()
        let hold = DispatchSemaphore(value: 0)
        RideController.exportQueue.async { hold.wait() }
        var got: RideController.ExportRide?, done = false
        rides.exportRide(id) { got = $0; done = true }
        rides.queue.sync { }                  // the rides queue's quick part is done, the rest waits on the export queue
        rides.queue.sync { }                  // and a stop's queue.sync would not wait behind it
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertFalse(done)
        hold.signal()
        spin { done }
        XCTAssertEqual(got?.id, id)
    }

    /// #729 F02: every stop path ends Retry save's stale mode (the charge rule's and auto-stop's included): it is
    /// cleared in stopped(), which they all go through.
    func testAnyStopEndsTheStaleRetry() {
        rides.staleRetry = true
        rides.stopped(nil)
        XCTAssertFalse(rides.staleRetry)
    }

    /// The full chart reads every kept point (RideStore.fullTrend), not the 600-point preview, off the rides queue.
    func testTheFullChartReadsEveryPointOffTheRidesQueue() throws {
        let id = try seed(rows: 1500)
        let hold = DispatchSemaphore(value: 0)
        RideController.chartQueue.async { hold.wait() }
        var got: [RideChartData.Series]?, done = false
        let load = rides.loadFullChart(id, miles: false, inferRegen: false) { got = $0; done = true }
        rides.queue.sync { }
        rides.queue.sync { }                  // the replay waits on the chart queue, not here
        XCTAssertFalse(done)
        hold.signal()
        spin { done }
        _ = load
        let power = try XCTUnwrap(got?.first)
        XCTAssertEqual(power.values.count, 1500, "every kept point")
        let preview = try XCTUnwrap(try RideLibrary(directory: root.appendingPathComponent("rides")).trend(id))
        XCTAssertLessThanOrEqual(preview.count, RideStore.maxTrendPoints)
        // No phone journal at all: the ride loads without one (Android's load of a missing file is an empty track).
        XCTAssertFalse(FileManager.default.fileExists(atPath: rides.phoneDirectory.appendingPathComponent(id + "-phone.csv").path))
    }

    /// #733 F06: a phone series chosen in the ride's chart has data in the full chart, at once (the preview, with the
    /// track the details read) and in the full load (the phone journal read whole, so "All samples" stands).
    func testThePhoneSeriesAreDrawnInTheFullChart() throws {
        let id = try seed(rows: 120)
        let journal = try PhoneRideJournal(directory: rides.phoneDirectory)
        let wall: Int64 = 1_791_806_400_000
        try journal.start(id, wallMs: wall + 500, monoMs: 500)
        var rows = ""
        for t in 1..<120 {
            let ms = Int64(t) * 1000
            rows += PhoneRideJournal.row("GPS", wall + ms, ms, [.double(0.5 + Double(t) * 5e-5), .double(-160.0), .double(4.0), .double(5.5),
                                                               .double(0.4), .double(12.0 + Double(t) * 0.1), .double(3.0)])
        }
        try journal.appendBatch(id, journal: rows, motion: "")
        try journal.stop(id, wallMs: wall + 120_000, monoMs: 120_000)
        let track = try PhoneTrack.load(id: id, raw: rides.phoneDirectory.appendingPathComponent(id + "-phone.csv"))
        let preview = try XCTUnwrap(try RideLibrary(directory: root.appendingPathComponent("rides")).trend(id))
        let atOnce = RideChartFullView.previewSeries(preview, phone: track, miles: false, inferRegen: false)
        XCTAssertEqual(atOnce.first { $0.key == "gps_speed" }?.available, true, "the preview draws GPS speed")
        XCTAssertEqual(atOnce.first { $0.key == "elevation" }?.available, true)
        XCTAssertEqual(RideChartFullView.previewSeries(preview, phone: nil, miles: false, inferRegen: false).first { $0.key == "gps_speed" }?.available,
                       false, "without the track: no data (the gap this closes)")
        var got: [RideChartData.Series]?, done = false
        let load = rides.loadFullChart(id, miles: false, inferRegen: false) { got = $0; done = true }
        spin { done }
        _ = load
        let speed = try XCTUnwrap(got?.first { $0.key == "gps_speed" })
        XCTAssertTrue(speed.available, "the full load draws GPS speed")
        XCTAssertEqual(speed.values.compactMap(\.value).count, 119, "every fix")
        XCTAssertEqual(got?.first { $0.key == "elevation" }?.available, true, "the phone journal drawn whole: All samples")
    }

    /// A phone journal that's there but can't be read fails the whole load, as Android's loadFull does (loadSnapshot's
    /// IOException in the same try as the ride's detail, RidesScreen.java:1576-1606): the chart keeps its preview and
    /// offers Preview · Retry, never "All samples" without the phone lines. Once it can be read, Retry loads it all.
    func testAnUnreadablePhoneJournalFailsTheFullLoad() throws {
        let id = try seed()
        // A journal that can't be read at all (a folder where the file should be).
        let phone = rides.phoneDirectory.appendingPathComponent(id + "-phone.csv")
        try FileManager.default.createDirectory(at: phone, withIntermediateDirectories: true)
        var got: [RideChartData.Series]? = [], done = false
        let load = rides.loadFullChart(id, miles: false, inferRegen: false) { got = $0; done = true }
        spin { done }
        _ = load
        XCTAssertNil(got, "failed: Preview · Retry")
        // Retry once it reads: the whole ride.
        try FileManager.default.removeItem(at: phone)
        done = false
        let again = rides.loadFullChart(id, miles: false, inferRegen: false) { got = $0; done = true }
        spin { done }
        _ = again
        XCTAssertNotNil(got, "loaded: All samples")
    }

    /// Leaving the full chart cancels its read without a late answer.
    func testLeavingTheFullChartDropsItsAnswer() throws {
        let id = try seed()
        let hold = DispatchSemaphore(value: 0)
        RideController.chartQueue.async { hold.wait() }
        var answered = false
        let load = rides.loadFullChart(id, miles: false, inferRegen: false) { _ in answered = true }
        load.cancel()
        hold.signal()
        RideController.chartQueue.sync { }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertFalse(answered)
    }

    /// A ride still recording has no full chart yet (RideStore.fullTrend: "Ride is still recording").
    func testTheRecordingHasNoFullChart() throws {
        let library = try RideLibrary(directory: root.appendingPathComponent("rides"))
        let id = try library.start(scooterId: "UT5", label: "Ride", wallMs: 1_791_806_400_000, monoMs: 0)
        XCTAssertThrowsError(try library.fullTrendSource(id)) { XCTAssertEqual($0 as? RideLibrary.FullTrendFailure, .stillRecording) }
    }
}
