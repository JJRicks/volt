// The DEBUG wake log's rules (WakeLog), on injected clocks: the line format, bg-left at most once a second, the quiet
// window (once, after 20 s in the background), the options, failure names without values, and the file's cap.
#if DEBUG
import Foundation
import XCTest
@testable import VoltKit

private final class Lines: WakeLogSink {
    var lines: [String] = []
    func append(_ line: String) -> Bool { lines.append(line); return true }
}

final class WakeLogCoreTests: XCTestCase {
    private var now: Int64 = 0
    private func log(_ arguments: [String], _ sink: Lines) -> WakeLog {
        WakeLog(options: WakeLogOptions.parse(arguments), sink: sink, monoMs: { [unowned self] in self.now },
                wallMs: { [unowned self] in 1_764_720_000_000 + self.now }, backgroundLeft: { 12.34 })
    }

    func testLinesAndBackgroundTimeAtMostOnceASecond() {
        let sink = Lines()
        let l = log(["-VoltWakeLog"], sink)
        l.header(build: "0.1.0 (7)", model: "UT5 MAX", serial: "N2538000US0000001")
        l.received(cmd: 0x70, count: 44)
        now = 500; l.setState(.background)
        now = 900; l.sent("poll"); l.tick()
        now = 1_600; l.tick(); l.pollStarted(byReply: false); l.pollStarted(byReply: true)
        XCTAssertEqual(sink.lines, [
            "volt wake log · build 0.1.0 (7) · model UT5 MAX · serial …0001",
            "columns: utc, ms since launch, app state, event",
            "2025-12-03T00:00:00.000Z 0 active rx 0x70 44",
            "2025-12-03T00:00:00.500Z 500 background state background",
            "2025-12-03T00:00:00.500Z 500 background bg-left 12.3",
            "2025-12-03T00:00:00.900Z 900 background tx poll",
            "2025-12-03T00:00:01.600Z 1600 background bg-left 12.3",
            "2025-12-03T00:00:01.600Z 1600 background timer",
            "2025-12-03T00:00:01.600Z 1600 background poll-on-reply",
        ])
    }

    func testQuietBeginsAfterTwentySecondsInTheBackgroundOnce() {
        let sink = Lines()
        let l = log(["-VoltWakeLog", "-VoltWakeQuiet", "5"], sink)
        XCTAssertFalse(l.withholdPoll(), "on screen")
        now = 1_000; l.setState(.background)
        now = 20_999; XCTAssertFalse(l.withholdPoll())
        now = 21_000; XCTAssertTrue(l.withholdPoll())
        now = 25_999; XCTAssertTrue(l.withholdPoll())
        now = 26_000; XCTAssertFalse(l.withholdPoll())
        now = 60_000; XCTAssertFalse(l.withholdPoll(), "once per launch")
        XCTAssertEqual(sink.lines.filter { $0.hasSuffix("quiet begin") || $0.hasSuffix("quiet end") }.count, 2)
        XCTAssertFalse(log(["-VoltWakeLog"], Lines()).withholdPoll(), "no -VoltWakeQuiet: never")
        // Back in front mid-window: it ends at once, and for good.
        let back = Lines()
        let b = log(["-VoltWakeLog", "-VoltWakeQuiet", "60"], back)
        now = 100_000; b.setState(.background)
        now = 121_000; XCTAssertTrue(b.withholdPoll())
        now = 130_000; b.setState(.active)
        XCTAssertTrue(back.lines.last?.hasSuffix("quiet end") == true)
        XCTAssertFalse(b.withholdPoll())
    }

    func testOptions() {
        XCTAssertEqual(WakeLogOptions.parse(["-VoltWakeLog", "-VoltWakeHold", "-VoltWakeQuiet", "90"]),
                       WakeLogOptions(log: true, hold: true, quietSeconds: 90))
        XCTAssertFalse(WakeLogOptions.parse(["-VoltWakeLog", "-voltRender", "dashboard"]).any)
        XCTAssertFalse(WakeLogOptions.parse(["-VoltWakeHold", "-VoltHardwareSweep", "run"]).any)
        XCTAssertEqual(WakeLogOptions.parse(["-VoltWakeQuiet", "x"]).quietSeconds, 0)
        let quiet = Lines()
        let l = log(["-VoltWakeHold"], quiet)
        l.header(build: "1", model: "", serial: nil)
        l.received(cmd: 0x70, count: 1)
        XCTAssertTrue(quiet.lines.isEmpty, "no -VoltWakeLog: nothing written")
    }

    func testAFailureIsNamedWithoutItsValues() {
        XCTAssertEqual(WakeTapKind.name(.ownerRejected(5)), "ownerRejected")
        XCTAssertEqual(WakeTapKind.name(.signalLost), "signalLost")
    }

    func testTheFileIsAppendedLineByLineAndCapped() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wake-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try XCTUnwrap(WakeLogFile(folder: folder, startedAtMs: 1_764_720_000_000))
        XCTAssertEqual(file.url.lastPathComponent, "wake-log-2025-12-03T00-00-00.000Z.txt")
        XCTAssertTrue(file.append("one"))
        XCTAssertEqual(try String(contentsOf: file.url, encoding: .utf8), "one\n", "written at once, before any close")
        let big = String(repeating: "x", count: 1024 * 1024 - 1)
        for _ in 0..<4 { XCTAssertTrue(file.append(big)) }
        XCTAssertFalse(file.append(big), "5 MB cap")
        let size = try FileManager.default.attributesOfItem(atPath: file.url.path)[.size] as? Int
        XCTAssertLessThanOrEqual(size ?? .max, WakeLog.capBytes)
    }

    /// #722 review 5: a write that fails (here a handle that can't be written) never raises: append says no, and
    /// logging stops quietly.
    func testAFailedWriteStopsLoggingWithoutRaising() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wake-ro-\(UUID().uuidString).txt")
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: nil))
        defer { try? FileManager.default.removeItem(at: url) }
        let file = WakeLogFile(url: url, handle: try XCTUnwrap(FileHandle(forReadingAtPath: url.path)))
        XCTAssertFalse(file.failed)
        XCTAssertFalse(file.append("one"))
        XCTAssertTrue(file.failed)
        XCTAssertFalse(file.append("two"), "stays stopped")
        let sink = Lines()
        let l = WakeLog(options: WakeLogOptions.parse(["-VoltWakeLog"]), sink: file, monoMs: { 0 }, wallMs: { 0 }, backgroundLeft: { 1 })
        l.received(cmd: 0x70, count: 44) // no throw, no crash
        XCTAssertTrue(sink.lines.isEmpty)
        XCTAssertEqual(try Data(contentsOf: url).count, 0)
    }

    /// #726 F09: Volt back in front ends a quiet window between ticks, after a suspension in which nothing ran (no
    /// withheld tick, no frame). The silence watchdog counts from that moment, so the next poll goes out and the link
    /// stays.
    func testAWindowEndedOnReturnAfterASuspensionKeepsTheLink() throws {
        let clock = ManualScheduler(startMs: 0)
        let scooter = SimulatedScooter(owner: testOwner, style: .aes, serial: "N2538000US1234567", scheduler: clock)
        let session = Session(owner: OwnerIdentity(hex: testOwner)!, expectedSerial: "N2538000US1234567", advertisedPid: "2538",
                              link: scooter, scheduler: clock)
        scooter.session = session
        let sink = Lines()
        let l = WakeLog(options: WakeLogOptions.parse(["-VoltWakeLog", "-VoltWakeQuiet", "120"]), sink: sink,
                        monoMs: { clock.nowMs }, wallMs: { clock.nowMs }, backgroundLeft: { 1 })
        session.wakeTap = l
        session.linkReady()
        clock.advance(3_000)
        XCTAssertEqual(session.state, .ready)
        l.setState(.background)
        clock.advance(22_000) // the window begins at a tick after 20 s
        XCTAssertTrue(sink.lines.contains { $0.hasSuffix(" quiet begin") })
        clock.suspend(30_000) // suspended: no tick, no frame
        l.setState(.active)
        XCTAssertTrue(sink.lines.last?.hasSuffix(" quiet end") == true)
        clock.advance(2_500)
        XCTAssertEqual(session.state, .ready, sink.lines.suffix(6).joined(separator: "\n"))
        XCTAssertTrue(sink.lines.suffix(6).contains { $0.hasSuffix(" tx poll") }, "polls resume")
    }
}
#endif
