// #703 review round 1: restore never overwrites (BackupArchive.recordings' rule), start enforces its guards and leaves no
// journal, a stop that fails still reports, and oversized files are never read whole.
import XCTest
@testable import VoltKit

final class ChargeReviewTests: XCTestCase {
    typealias Store = ChargeSessionStore
    static let WALL: Int64 = 1_800_000_000_000, MONO: Int64 = 1_000_000

    private func folder() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("charge-review-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    private func names(_ dir: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() }
    private func frame(_ offset: Int64, state: Double = 1, soc: Double = 50, amps: Double = -2, age: Int64 = 0) -> Store.Frame {
        let mono = Self.MONO + offset, at = mono - age
        func v(_ x: Double) -> Store.Value { Store.Value(x, mono: at, source: 0x72) }
        return Store.Frame(wall: Self.WALL + offset, mono: mono, state: v(state), soc: v(soc), voltage: v(50), current: v(amps), temperature: nil)
    }
    private func journal(_ profile: String, wall: Int64 = WALL, mono: Int64 = MONO, soc: Double = 50) -> Data {
        Data("charge-v2,\(profile),STOCK,\(wall),\(mono)\ns,\(wall),\(mono),\(ChargeJava.double(soc)),50.0,-2.0,-100.0,,0,v1,,,,,,0\nend,STOPPED\n".utf8)
    }
    private let id = "0000abcd-0000-4000-8000-000000000000"

    // MARK: F05: restore

    func testRestoreSameIdDifferentContentsIsAConflictAndKeepsThePhonesCopy() throws {
        let dir = folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let library = try ChargeLibrary(directory: dir)
        let mine = journal("p1", soc: 50)
        try mine.write(to: dir.appendingPathComponent(id + ".csv"))
        let result = try library.restore([(id: id, plain: journal("p1", wall: Self.WALL + 5, soc: 60))])
        XCTAssertEqual(result.map { $0.outcome }, [.conflict])
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(id + ".csv")), mine, "never overwritten")
    }

    func testRestoreSameIdSameContentsIsIdenticalEvenCompressed() throws {
        let dir = folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let library = try ChargeLibrary(directory: dir)
        let mine = journal("p1")
        try mine.write(to: dir.appendingPathComponent(id + ".csv"))
        XCTAssertEqual(try library.restore([(id: id, plain: mine)]).map { $0.outcome }, [.identical])
        try library.maintain()
        let packed = try Data(contentsOf: dir.appendingPathComponent(id + ".csv"))
        XCTAssertTrue(ChargeGzip.compressed(packed))
        XCTAssertEqual(try library.restore([(id: id.uppercased(), plain: mine)]).map { $0.outcome }, [.identical], "matched by plain text, any id case")
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(id + ".csv")), packed, "untouched")
    }

    func testRestoreOverARunningRecordingIsAConflict() throws {
        let dir = folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let library = try ChargeLibrary(directory: dir)
        let recorder = ChargeRecorder(library: library)
        recorder.newId = { self.id }
        try recorder.start(profile: "p1", charger: .stock, wall: Self.WALL, mono: Self.MONO)
        let running = try Data(contentsOf: dir.appendingPathComponent(id + ".active"))
        // Even with the running journal's exact text, an .active file is never the backup's .csv.
        XCTAssertEqual(try library.restore([(id: id, plain: running + Data("end,STOPPED\n".utf8))]).map { $0.outcome }, [.conflict])
        XCTAssertEqual(names(dir), [id + ".active"])
    }

    func testRestoreSkipsSameClocksUnreadableRepeatsAndOverTheLimit() throws {
        let dir = folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let library = try ChargeLibrary(directory: dir, maxRecordings: 3)
        try journal("p1").write(to: dir.appendingPathComponent("00000001-0000-4000-8000-000000000000.csv"))
        let result = try library.restore([
            (id: "00000002-0000-4000-8000-000000000000", plain: journal("p1")),                       // same scooter and clocks
            (id: "00000003-0000-4000-8000-000000000000", plain: journal("p2")),                       // added (newest fits)
            (id: "00000004-0000-4000-8000-000000000000", plain: journal("p2", mono: Self.MONO + 1)),  // same start: older id sorts first
            (id: "00000005-0000-4000-8000-000000000000", plain: journal("p2", wall: Self.WALL - 10)), // oldest: over the limit
            (id: "not-an-id", plain: journal("p3")),
            (id: "00000006-0000-4000-8000-000000000000", plain: Data("nonsense".utf8)),
        ])
        XCTAssertEqual(result.map { $0.outcome }, [.conflict, .added, .added, .full, .unreadable, .unreadable])
        XCTAssertEqual(names(dir).count, 3)
        XCTAssertEqual(ChargeLibrary.modified(dir.appendingPathComponent("00000003-0000-4000-8000-000000000000.csv")), Self.WALL, "dated by its start")
        XCTAssertThrowsError(try library.restore([(id: "00000007-0000-4000-8000-000000000000", plain: journal("p4")),
                                                  (id: "00000007-0000-4000-8000-000000000000", plain: journal("p5"))]), "a backup repeating an id")
    }

    // MARK: F01: start's guards

    private func capture(_ dir: URL) throws -> ChargeCapture { ChargeCapture(recorder: ChargeRecorder(library: try ChargeLibrary(directory: dir))) }
    private func start(_ c: ChargeCapture, frame f: Store.Frame, simulating: Bool = false, riding: Bool = false, linked: Bool = true) throws -> Bool {
        try c.start(profile: "p1", serial: "S1", charger: .stock, frame: f, wall: Self.WALL, mono: Self.MONO, disconnectSequence: 0, estimate: nil,
                    simulating: simulating, riding: riding, linkedToActive: linked)
    }

    func testEachGuardStartsNothingAndWritesNothing() throws {
        let dir = folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let c = try capture(dir)
        let cases: [(Store.Frame, Bool, Bool, Bool, ChargeCapture.Blocked)] = [
            (frame(0), true, false, true, .simulation),          // the simulated scooter's readings are never recorded
            (frame(0), false, true, true, .finishRide),
            (frame(0), false, false, false, .connectScooter),
            (frame(0, state: 0), false, false, true, .waitReadings),
            (frame(0, age: 6000), false, false, true, .waitReadings),
            (frame(0, soc: 100), false, false, true, .batteryFull),
        ]
        for (f, simulating, riding, linked, why) in cases {
            XCTAssertFalse(try start(c, frame: f, simulating: simulating, riding: riding, linked: linked))
            XCTAssertEqual(c.refused, why)
            XCTAssertFalse(c.recorder.isActive)
            XCTAssertEqual(names(dir), [], "\(why): nothing written")
        }
        XCTAssertTrue(try start(c, frame: frame(0)))
        XCTAssertNil(c.refused)
        XCTAssertEqual(names(dir).count, 1)
    }

    func testARefusedFirstSampleLeavesNoJournal() throws {
        let dir = folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let c = try capture(dir)
        // Usable by blocked's rule, but the recorder refuses it: the frame's clock is before the recording's start.
        let early = frame(-10)
        XCTAssertFalse(try c.start(profile: "p1", serial: "S1", charger: .stock, frame: early, wall: Self.WALL, mono: Self.MONO, disconnectSequence: 0,
                                   estimate: nil, simulating: false, riding: false, linkedToActive: true))
        XCTAssertFalse(c.recorder.isActive)
        XCTAssertEqual(names(dir), [])
    }

    func testAnEarlyFirstFrameAtTheLimitCostsNoRecording() throws {
        let dir = folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let library = try ChargeLibrary(directory: dir, maxRecordings: 2)
        for i in 1...2 {
            let file = dir.appendingPathComponent(String(format: "%08x-0000-4000-8000-000000000000.csv", i))
            try journal("p1", wall: Self.WALL + Int64(i), mono: Self.MONO + Int64(i)).write(to: file)
            ChargeLibrary.setModified(file, Self.WALL + Int64(i))
        }
        let before = try names(dir).map { ($0, try Data(contentsOf: dir.appendingPathComponent($0))) }
        let c = ChargeCapture(recorder: ChargeRecorder(library: library))
        XCTAssertFalse(try c.start(profile: "p1", serial: "S1", charger: .stock, frame: frame(-10), wall: Self.WALL, mono: Self.MONO, disconnectSequence: 0,
                                   estimate: nil, simulating: false, riding: false, linkedToActive: true), "a frame 10 ms before the start")
        XCTAssertEqual(c.refused, .waitReadings)
        XCTAssertFalse(c.recorder.isActive)
        let after = try names(dir).map { ($0, try Data(contentsOf: dir.appendingPathComponent($0))) }
        XCTAssertEqual(after.map { $0.0 }, before.map { $0.0 }, "nothing pruned, nothing written")
        XCTAssertEqual(after.map { $0.1 }, before.map { $0.1 })
        XCTAssertEqual(try library.history("p1").count, 2)
    }

    func testRestoreReportsAStorageFailureAsFailed() throws {
        let dir = folder()
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path); try? FileManager.default.removeItem(at: dir) }
        let library = try ChargeLibrary(directory: dir)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        XCTAssertEqual(try library.restore([(id: id, plain: journal("p1"))]).map { $0.outcome }, [.failed])
        XCTAssertEqual(names(dir), [])
    }

    func testAnUnfinishedBackedUpJournalIsRecoveredAsInterrupted() throws {
        let dir = folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let library = try ChargeLibrary(directory: dir, rules: ChargeAutoRecordPolicy.keep)
        let open = Data("charge-v2,p1,STOCK,\(Self.WALL),\(Self.MONO)\ns,\(Self.WALL),\(Self.MONO),50.0,50.0,-2.0,-100.0,,0,v1,,,,,,0\n".utf8)
        let automatic = "0000abce-0000-c000-8000-000000000000" // a guess, too short to keep
        let result = try library.restore([(id: id, plain: open), (id: automatic, plain: Data("charge-v2,p1,STOCK,\(Self.WALL + 9),\(Self.MONO)\n".utf8))])
        XCTAssertEqual(result.map { $0.outcome }, [.added, .added])
        XCTAssertEqual(names(dir), [id + ".csv"], "ended and saved; the short automatic one not kept")
        let saved = try XCTUnwrap(library.recording("p1", id: id))
        XCTAssertEqual(saved.stop, .interrupted)
    }

    // MARK: F02: a stop that fails still reports

    private func running(_ dir: URL) throws -> ChargeCapture {
        let c = try capture(dir)
        XCTAssertTrue(try start(c, frame: frame(0)))
        return c
    }
    private func activeFile(_ c: ChargeCapture, _ dir: URL) -> URL { dir.appendingPathComponent(c.recorder.activeId! + ".active") }
    private func readOnly(_ file: URL) throws { try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path) }

    func testAFailingEndLineStillReportsAStop() throws {
        let dir = folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let c = try running(dir)
        try readOnly(activeFile(c, dir))
        XCTAssertEqual(c.finish(.stopped), .stopped(.error, kept: false))
        XCTAssertFalse(c.recorder.isActive)
    }

    func testAFailingMoveToCsvStillReportsAStop() throws {
        let dir = folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let c = try running(dir)
        // Something already stands where the saved journal must go.
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(c.recorder.activeId! + ".csv"), withIntermediateDirectories: false)
        XCTAssertEqual(c.finish(.stopped), .stopped(.error, kept: false))
        XCTAssertFalse(c.recorder.isActive)
    }

    func testALimitStopInsideSampleIsReportedFailingOrNot() throws {
        let link = ChargeCapture.Link(selectedProfile: "p1", savedSerial: "S1", transportSerial: "S1", boundProfile: "p1", intentionalDisconnects: 0,
                                      permissions: true, bluetoothOn: true, connected: true, ready: true, recoverable: true)
        // The recovery policy ends a recording past MAX_SESSION_MS itself; a frame stamped past it while the tick's clock is
        // inside reaches the recorder's own LIMIT (frame.mono - start > MAX_SESSION_MS).
        let late = Store.MAX_SESSION_MS + 1
        func lateFrame() -> Store.Frame { frame(late, age: 0) }
        for failing in [false, true] {
            let dir = folder(); defer { try? FileManager.default.removeItem(at: dir) }
            let c = try running(dir)
            if failing { try readOnly(activeFile(c, dir)) }
            let events = c.update(mono: Self.MONO + late - 2, wall: Self.WALL + late - 2, frame: lateFrame(), link: link, simulating: false, scheduledPause: false,
                                  estimate: nil)
            XCTAssertFalse(c.recorder.isActive)
            XCTAssertEqual(events, [failing ? .stopped(.error, kept: false) : .stopped(.limit, kept: true)], "failing \(failing)")
        }
    }

    // MARK: F04: size before reading

    func testOversizedFilesAreNeverReadWhole() throws {
        let dir = folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let big = dir.appendingPathComponent("00000009-0000-4000-8000-000000000000.active")
        var text = Data("charge-v2,p1,STOCK,\(Self.WALL),\(Self.MONO)\n".utf8)
        text.append(Data(repeating: 0x78, count: Int(Store.MAX_FILE_BYTES) + 4096))
        text.append(Data("\nend,STOPPED\n".utf8))
        try text.write(to: big)
        XCTAssertTrue(ChargeLibrary.ended(big), "streamed: the end line is found past the size limit")
        let library = try ChargeLibrary(directory: dir)
        // Recovered as a .csv that is no readable recording (too large): not listed, as Android.
        XCTAssertEqual(names(dir), ["00000009-0000-4000-8000-000000000000.csv"])
        XCTAssertEqual(try library.history("p1").count, 0)
        XCTAssertEqual(try library.snapshot().sessions, 0)
    }
}
