import XCTest
import VoltKit
@testable import Volt

/// Faster readings in ride recordings, the app's side (ScooterService's ride tick in Android #1057): each recording tick
/// that writes a frame drains the link's confirmed fast samples into it (FAST rows right after its COMMIT) and then keeps
/// the showing reads going (fastTick); a tick that writes a gap or heartbeat drops what the link holds instead (no FAST row
/// across a gap); and the samples are drained at the frame's own clock. The Session side is VoltKit's
/// FastRecordingSessionTests; the journal and readers are RideFastParityTests.
final class RideFastRecordingAppTests: XCTestCase {
    private var root: URL!
    private let clock = ManualScheduler()
    private let profile = UUID().uuidString

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ride-fast-app-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func waitMain() {
        var reached = false
        DispatchQueue.main.async { reached = true }
        let end = Date().addingTimeInterval(30)
        while !reached && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }

    func testFramesTakeTheDrainedSamplesAndGapsDropThem() throws {
        let settings = UserDefaults(suiteName: "ride-fast-app-\(UUID().uuidString)")!
        settings.set(false, forKey: RideRecorder.autoStopKey)
        let rides = RideController(root: root, settings: settings, clock: clock)
        rides.timerTicks = false
        rides.wallClock = { [clock] in 1_800_000_000_000 + clock.nowMs }
        var up = true
        rides.facts = { [clock, profile] in
            var f = RideController.Facts()
            f.profile = profile; f.ready = true
            let now = clock.nowMs
            f.link = up ? .up(profile: profile, serial: nil, transport: 1, frameMono: now, motionMono: now, speedRaw: 200, driving: 1,
                              switchedOff: false, pushMono: now) : .down(.RECOVERABLE)
            // No readings of its own (Metric has no public initializer): each frame is BEGIN, COMMIT and its FAST rows.
            f.metrics = []
            return f
        }
        var drains: [Int64] = [], clears = 0, ticks = 0
        rides.fastDrain = { [clock] mono in
            drains.append(mono)
            XCTAssertEqual(mono, clock.nowMs, "drained at the frame's own clock")
            return [RideStore.Fast.speed(24.5, landedMonoMs: mono - 400, askedMonoMs: mono - 520),
                    RideStore.Fast.power(volts: 50.5, amps: 12.0, landedMonoMs: mono - 250, askedMonoMs: mono - 380)]
        }
        rides.fastClear = { clears += 1 }
        rides.fastTick = { ticks += 1 }
        var opened = false
        rides.open { opened = true }
        let end = Date().addingTimeInterval(30)
        while !opened && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        clock.advance(10_000)
        XCTAssertEqual(rides.start(), .started)
        waitMain()
        for _ in 0..<5 { clock.advance(1_000); rides.tick() }
        rides.drain(); waitMain()
        XCTAssertEqual(drains.count, 5, "each frame drains the link once")
        XCTAssertEqual(ticks, 5, "and keeps the showing reads going")
        XCTAssertEqual(clears, 0)
        up = false
        for _ in 0..<3 { clock.advance(1_000); rides.tick() }
        rides.drain(); waitMain()
        XCTAssertEqual(drains.count, 5, "a gap or heartbeat tick drains nothing")
        XCTAssertEqual(clears, 3, "it drops what the link holds instead")
        XCTAssertEqual(rides.stop(), .stopped)
        rides.drain(); waitMain()
        // A ride this short is held for Undo (rides-held), its journal as written: look for it anywhere under the root.
        let found = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        let journal = try XCTUnwrap(found.first { $0.pathExtension == "csv" && !$0.lastPathComponent.contains("-phone") })
        let lines = String(decoding: try Data(contentsOf: journal), as: UTF8.self).split(separator: "\n").map(String.init)
        let events = lines.dropFirst().map { $0.split(separator: ",", omittingEmptySubsequences: false)[1] }
        // A speed and a voltage/current pair after each frame but the first: its samples landed before the ride's first
        // frame, which no FAST row may precede (the segment-start rule; no sample from before the ride).
        XCTAssertEqual(events.filter { $0 == "FAST" }.count, 4 * 3, "a speed and a voltage/current pair after frames 2 to 5")
        XCTAssertEqual(events.firstIndex(of: "FAST").map { events[..<$0].filter { $0 == "COMMIT" }.count }, 2, "none after the first frame")
        // Every FAST row follows a COMMIT or another FAST row; none after a GAP, HEARTBEAT or STOP.
        for (i, e) in events.enumerated() where e == "FAST" { XCTAssertTrue(events[i - 1] == "COMMIT" || events[i - 1] == "FAST", "row \(i)") }
        XCTAssertEqual(events.last, "STOP")
        let text = String(decoding: try Data(contentsOf: journal), as: UTF8.self)
        let saved = try XCTUnwrap(RideStore.summary(try RideJournal.rows(text), id: journal.deletingPathExtension().lastPathComponent))
        XCTAssertEqual(saved.maximumSpeedKmh, 24.5, "the ride's Max takes the confirmed fast speed (owner's Q2)")
        XCTAssertEqual(saved.peakAbsolutePowerW ?? 0, 50.5 * 12.0, accuracy: 1e-9)
    }

    /// #1069 P3 (ScooterService's tick: every fast step inside `if (recordingError == null)`): while saving is paused the
    /// fast reads stop. A storage-full pause (the journal can't be written) and a failed Stop (Retry save) each leave the
    /// link's samples dropped on every tick, none drained or kept going; a new ride after the paused one is saved drains
    /// and keeps them going again.
    func testAPausedRecordingStopsTheFastReads() throws {
        let settings = UserDefaults(suiteName: "ride-fast-app-\(UUID().uuidString)")!
        settings.set(false, forKey: RideRecorder.autoStopKey)
        let rides = RideController(root: root, settings: settings, clock: clock)
        rides.timerTicks = false
        rides.wallClock = { [clock] in 1_800_000_000_000 + clock.nowMs }
        rides.facts = { [clock, profile] in
            var f = RideController.Facts()
            f.profile = profile; f.ready = true
            let now = clock.nowMs
            f.link = .up(profile: profile, serial: nil, transport: 1, frameMono: now, motionMono: now, speedRaw: 200, driving: 1,
                         switchedOff: false, pushMono: now)
            f.metrics = []
            return f
        }
        var drains = 0, clears = 0, ticks = 0
        rides.fastDrain = { mono in drains += 1; return [RideStore.Fast.speed(24.5, landedMonoMs: mono - 400, askedMonoMs: mono - 520)] }
        rides.fastClear = { clears += 1 }
        rides.fastTick = { ticks += 1 }
        var opened = false
        rides.open { opened = true }
        let end = Date().addingTimeInterval(30)
        while !opened && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        func step(_ n: Int) { for _ in 0..<n { clock.advance(1_000); rides.tick(); rides.drain(); waitMain() } }
        func counts() -> [Int] { [drains, ticks, clears] }
        func journal() throws -> URL {
            let id = try XCTUnwrap(rides.active?.id)
            let found = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
            return try XCTUnwrap(found.first { $0.lastPathComponent == "\(id).csv" }, "the ride's journal")
        }
        func writable(_ url: URL, _ on: Bool) throws {
            try FileManager.default.setAttributes([.posixPermissions: on ? 0o644 : 0o444], ofItemAtPath: url.path)
        }

        // A storage-full pause.
        clock.advance(10_000)
        XCTAssertEqual(rides.start(), .started)
        waitMain()
        step(3)
        XCTAssertEqual(counts(), [3, 3, 0], "recording: each tick drains and keeps the reads going")
        let first = try journal()
        try writable(first, false)
        step(1)
        XCTAssertEqual(rides.pause, .storageFull, "fixture: the write failed, saving paused")
        XCTAssertEqual(counts(), [4, 4, 0], "the failing tick's own step was already under way")
        step(4)
        XCTAssertEqual(counts(), [4, 4, 4], "paused: nothing drained or kept going, the link's samples dropped each tick")
        try writable(first, true)
        XCTAssertEqual(rides.stop(), .stopped, "Stop saves the paused ride")
        rides.drain(); waitMain()
        XCTAssertNil(rides.recordingError)

        // A failed Stop (Retry save): the ride stays, paused.
        clock.advance(60_000)
        XCTAssertEqual(rides.start(), .started)
        waitMain()
        step(2)
        XCTAssertEqual(counts(), [6, 6, 4], "a new ride drains and keeps the reads going again")
        let second = try journal()
        try writable(second, false)
        XCTAssertEqual(rides.stop(), .notStopped, "fixture: the stop can't be written")
        XCTAssertEqual(rides.pause, .saveFailed)
        XCTAssertTrue(rides.recording)
        step(3)
        XCTAssertEqual(counts(), [6, 6, 7], "waiting on Retry save: the reads stop too")
        try writable(second, true)
        XCTAssertEqual(rides.stop(), .stopped, "Retry save")
        rides.drain(); waitMain()
        XCTAssertFalse(rides.recording)
    }
}
