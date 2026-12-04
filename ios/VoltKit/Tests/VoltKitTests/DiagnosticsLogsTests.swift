// ConnectionEventLogTest, CommandLogTest and CrashRecordTest, ported: the on-phone logs' caps, restart, recovery from a
// bad file, and their typed privacy boundary (no slot can take a key, serial, address, name or location).
import Foundation
import XCTest
@testable import VoltKit

final class DiagnosticsLogsTests: XCTestCase {
    var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("diag-logs-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    static let WALL: Int64 = 1_792_026_000_000
    /// Synthetic private values; none can be expressed by a record.
    static let SERIAL = "N2546ZZ9US1234567", MAC = "C0:FF:EE:12:34:56", OWNER_KEY = "a1b2c3d4e5f6", NAME = "Synthetic Blue Rocket"
    static let PIN = 7395

    func event(_ time: Int64) -> ConnectionEventLog.Record {
        ConnectionEventLog.Record(wallMs: Self.WALL + time, elapsedMs: time, reason: .NATIVE_DISCONNECT, statusCode: 8, visible: false,
                                  recording: true, phase: .READY, statusAgeMs: 1000, frameAgeMs: 500)!
    }

    // MARK: ConnectionEventLog

    func testConnectionLogIsBoundedAndSurvivesARestart() throws {
        let path = folder.appendingPathComponent("events")
        let log = ConnectionEventLog.open(path)
        for i in 0..<1000 { log.record(event(Int64(i))) }
        log.flush()
        let records = log.snapshot()
        XCTAssertTrue(log.loaded && log.storageHealthy)
        XCTAssertEqual(records.count, ConnectionEventLog.MAX_RECORDS)
        XCTAssertEqual(records.first?.elapsedMs, 800); XCTAssertEqual(records.last?.elapsedMs, 999)
        let size = try FileManager.default.attributesOfItem(atPath: path.path)[.size] as! Int
        XCTAssertLessThanOrEqual(size, ConnectionEventLog.MAX_FILE_BYTES)
        // A new process reads the committed journal (the file read as a fresh start reads it).
        let reread = try ConnectionEventLog.read(path)
        XCTAssertEqual(reread.count, 200)
        XCTAssertEqual(reread.last, records.last, "loss context round-trips")
    }

    func testAReplacedModelSharesOneWriter() throws {
        let path = folder.appendingPathComponent("events")
        let old = ConnectionEventLog.open(path)
        old.record(event(1))
        let replacement = ConnectionEventLog.open(folder.appendingPathComponent("./events"))
        XCTAssertTrue(old === replacement)
        replacement.record(event(2)); old.record(event(3))
        old.flush()
        XCTAssertEqual(replacement.snapshot().count, 3)
        XCTAssertEqual(try ConnectionEventLog.read(path).map(\.elapsedMs), [1, 2, 3])
    }

    func testABadConnectionJournalIsReplacedWithoutLosingTheNewEvent() throws {
        for kind in 0..<3 {
            let path = folder.appendingPathComponent("events-\(kind)")
            if kind == 0 { try Data([1, 2, 3]).write(to: path) }
            else if kind == 1 { try Data(count: ConnectionEventLog.MAX_FILE_BYTES + 1).write(to: path) }
            else {
                var bytes = try ConnectionEventLog.encode([event(50)])
                bytes[24] ^= 1
                try Data(bytes).write(to: path)
            }
            let log = ConnectionEventLog.open(path)
            log.record(event(99))
            log.flush()
            XCTAssertTrue(log.loaded && log.storageHealthy, "kind \(kind)")
            XCTAssertEqual(log.snapshot().map(\.elapsedMs), [99], "kind \(kind)")
            XCTAssertEqual(try ConnectionEventLog.read(path).map(\.elapsedMs), [99], "kind \(kind)")
        }
    }

    func testConnectionStorageErrorsAreReportedAndTheLogStillWorks() throws {
        let parent = folder.appendingPathComponent("not-a-directory")
        try Data([0]).write(to: parent)
        let log = ConnectionEventLog.open(parent.appendingPathComponent("events"))
        log.record(event(17)); log.flush()
        XCTAssertFalse(log.storageHealthy)
        XCTAssertTrue(log.loaded); XCTAssertEqual(log.snapshot().count, 1)
        try FileManager.default.removeItem(at: parent)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
        log.record(event(18)); log.flush()
        XCTAssertTrue(log.storageHealthy); XCTAssertEqual(log.snapshot().count, 2)
    }

    func testConnectionRecordsAreTypedAndChecked() {
        // Every stored field is a number, a switch or one of the log's own enums: no slot for text or bytes.
        let mirror = Mirror(reflecting: event(1))
        for child in mirror.children {
            let ok = child.value is Int64 || child.value is Int || child.value is Bool
                || child.value is ConnectionEventLog.Reason || child.value is ConnectionEventLog.Phase
            XCTAssertTrue(ok, "field \(child.label ?? "?")")
        }
        XCTAssertNil(ConnectionEventLog.Record(wallMs: -1, elapsedMs: 1, reason: .READ_TIMEOUT, statusCode: -1, visible: false, recording: false,
                                               phase: .READY, statusAgeMs: -1, frameAgeMs: -1))
        XCTAssertNil(ConnectionEventLog.Record(wallMs: 1, elapsedMs: 1, reason: .READ_TIMEOUT, statusCode: -1, visible: false, recording: false,
                                               phase: .READY, statusAgeMs: -2, frameAgeMs: -1))
    }

    func testAdapterOffAndFirstLossCode() {
        func r(_ reason: ConnectionEventLog.Reason, _ elapsed: Int64, _ code: Int = -1) -> ConnectionEventLog.Record {
            ConnectionEventLog.Record(wallMs: 1, elapsedMs: elapsed, reason: reason, statusCode: code, visible: true, recording: false,
                                      phase: .WAITING, statusAgeMs: -1, frameAgeMs: -1)!
        }
        XCTAssertTrue(ConnectionEventLog.adapterOffLast([r(.ADAPTER_OFF, 1), r(.CONNECT_ATTEMPT, 2), r(.CHARGE_STOPPED, 3)]))
        XCTAssertFalse(ConnectionEventLog.adapterOffLast([r(.ADAPTER_OFF, 1), r(.CONNECT_FAILED, 2)]))
        XCTAssertEqual(ConnectionEventLog.firstLossCode([r(.NATIVE_DISCONNECT, 5, 19), r(.NATIVE_DISCONNECT, 20, 8)], 10), 8)
        XCTAssertEqual(ConnectionEventLog.firstLossCode([r(.CONNECT_ATTEMPT, 20), r(.NATIVE_DISCONNECT, 30, 8)], 10), -1)
        XCTAssertEqual(ConnectionEventLog.firstLossCode([r(.NATIVE_DISCONNECT, 20, 8)], 0), -1)
    }

    // MARK: CommandLog

    func set(_ i: Int64) -> CommandLog.Command {
        CommandLog.Command(wallMs: Self.WALL + i, kind: .SET, origin: .user, key: "headlight", value: 1, outcome: .READBACK_SAME, code: -1,
                           reason: nil, read: 1, elapsedMs: 640)!
    }
    func session(_ i: Int64) -> CommandLog.Session {
        CommandLog.Session(wallMs: Self.WALL + i, appVersion: "1.7.0", modelId: "25462", layer: .oemGroup, meter: "2.0.3.1", controller: "1.4", simulated: false)!
    }

    func testCommandLogIsBoundedAndSurvivesARestart() throws {
        let path = folder.appendingPathComponent("command-events")
        let log = CommandLog.open(path)
        for i in 0..<1200 { log.record(i % 100 == 0 ? .session(session(Int64(i))) : .command(set(Int64(i)))) }
        log.flush()
        let records = log.snapshot()
        XCTAssertTrue(log.loaded && log.storageHealthy)
        XCTAssertEqual(records.count, CommandLog.MAX_RECORDS)
        XCTAssertEqual(records.first?.wallMs, Self.WALL + 200); XCTAssertEqual(records.last?.wallMs, Self.WALL + 1199)
        XCTAssertEqual(try CommandLog.read(path, CommandLog.MAX_RECORDS, CommandLog.MAX_FILE_BYTES), records)
    }

    func testTheByteCapBindsBeforeTheCount() throws {
        let path = folder.appendingPathComponent("command-events")
        let cap = 2048
        let log = CommandLog.openForTest(path, maxRecords: CommandLog.MAX_RECORDS, maxBytes: cap)
        for i in 0..<400 { log.record(i % 50 == 0 ? .session(session(Int64(i))) : .command(set(Int64(i)))) }
        log.flush()
        let records = log.snapshot()
        let size = try FileManager.default.attributesOfItem(atPath: path.path)[.size] as! Int
        XCTAssertTrue(log.storageHealthy); XCTAssertLessThanOrEqual(size, cap)
        XCTAssertTrue(records.count < 400 && records.count > 10)
        XCTAssertEqual(records.last?.wallMs, Self.WALL + 399)
        for i in 1..<records.count { XCTAssertGreaterThan(records[i].wallMs, records[i - 1].wallMs) }
        // The real caps: 1,000 of the largest records fit in 256 KB, so the count is the usual limit.
        let longest = (ScooterCommands.catalog() + ScooterCommands.oemOnly()).map(\.key).max { $0.count < $1.count }!
        let largest = CommandLog.Command(wallMs: Self.WALL, kind: .RESTORE, origin: .automaticRangeFollow, key: longest, value: nil, outcome: .REFUSED,
                                         code: -1, reason: .parkedUnconfirmed, read: nil, elapsedMs: 86_400_000)!.bytes
        XCTAssertLessThan(largest * CommandLog.MAX_RECORDS + 20, CommandLog.MAX_FILE_BYTES)
    }

    func testABadCommandJournalIsReplaced() throws {
        for kind in 0..<3 {
            let path = folder.appendingPathComponent("command-\(kind)")
            if kind == 0 { try Data([1, 2, 3]).write(to: path) }
            else if kind == 1 { try Data(count: CommandLog.MAX_FILE_BYTES + 1).write(to: path) }
            else {
                var bytes = try CommandLog.encode([.command(set(5))], CommandLog.MAX_FILE_BYTES)
                bytes[20] ^= 1
                try Data(bytes).write(to: path)
            }
            let log = CommandLog.open(path)
            log.record(.command(set(99))); log.flush()
            XCTAssertTrue(log.loaded && log.storageHealthy, "kind \(kind)")
            XCTAssertEqual(log.snapshot().map(\.wallMs), [Self.WALL + 99], "kind \(kind)")
        }
        let parent = folder.appendingPathComponent("not-a-directory")
        try Data([0]).write(to: parent)
        let log = CommandLog.open(parent.appendingPathComponent("command-events"))
        log.record(.command(set(1))); log.flush()
        XCTAssertFalse(log.storageHealthy); XCTAssertEqual(log.snapshot().count, 1)
    }

    func testCommandRecordsRefuseIdentitiesNamesAndLocations() {
        // Every free-text slot refuses identities, names and locations.
        for key in [Self.SERIAL, Self.SERIAL.lowercased(), Self.MAC, Self.OWNER_KEY, Self.NAME, "synthetic_blue_rocket", "40.7128,-74.0060", ""] {
            XCTAssertNil(CommandLog.Command(wallMs: Self.WALL, kind: .SET, origin: .user, key: key, value: nil, outcome: .ACK, code: -1, reason: nil,
                                            read: nil, elapsedMs: 10), "key \(key)")
        }
        for text in [Self.SERIAL, Self.MAC, Self.NAME, "40.7128,-74.0060", "1.7.0 " + Self.OWNER_KEY] {
            XCTAssertNil(CommandLog.Session(wallMs: Self.WALL, appVersion: text, modelId: "", layer: .shared, meter: "", controller: "", simulated: false), text)
        }
        XCTAssertNil(CommandLog.Session(wallMs: Self.WALL, appVersion: "1.7.0", modelId: Self.SERIAL, layer: .shared, meter: "", controller: "", simulated: false))
        XCTAssertNil(CommandLog.Session(wallMs: Self.WALL, appVersion: "1.7.0", modelId: "25462", layer: .shared, meter: Self.NAME, controller: "", simulated: false))
        XCTAssertNil(CommandLog.Session(wallMs: Self.WALL, appVersion: "1.7.0", modelId: "25462", layer: .shared, meter: "", controller: Self.MAC, simulated: false))
        // The PIN, times and the clock never carry a value, sent or read.
        XCTAssertNil(CommandLog.Command(wallMs: Self.WALL, kind: .SET, origin: .user, key: "pin", value: Self.PIN, outcome: .ACK, code: -1, reason: nil, read: nil, elapsedMs: 10))
        XCTAssertNil(CommandLog.Command(wallMs: Self.WALL, kind: .READ, origin: nil, key: "pin", value: nil, outcome: .READBACK_SAME, code: -1, reason: nil, read: Self.PIN, elapsedMs: 10))
        XCTAssertNil(CommandLog.Command(wallMs: Self.WALL, kind: .SET, origin: .user, key: "charge_start", value: 1_792_026, outcome: .ACK, code: -1, reason: nil, read: nil, elapsedMs: 10))
        XCTAssertNil(CommandLog.Command(wallMs: Self.WALL, kind: .SET, origin: .user, key: "clock_sync", value: 12, outcome: .ACK, code: -1, reason: nil, read: nil, elapsedMs: 10))
        XCTAssertNil(CommandLog.loggable("pin", Self.PIN)); XCTAssertNil(CommandLog.loggable("charge_start", 5)); XCTAssertNil(CommandLog.loggable("clock_sync", 5))
        XCTAssertEqual(CommandLog.loggable("headlight", 1), 1); XCTAssertNil(CommandLog.loggable("headlight", 70000))
        // Bounded numbers and consistent outcomes.
        XCTAssertNil(CommandLog.Command(wallMs: Self.WALL, kind: .SET, origin: .user, key: "headlight", value: 0x1234567, outcome: .ACK, code: -1, reason: nil, read: nil, elapsedMs: 10))
        XCTAssertNil(CommandLog.Command(wallMs: Self.WALL, kind: .SET, origin: .user, key: "headlight", value: 1, outcome: .REFUSED, code: -1, reason: nil, read: nil, elapsedMs: -1))
        XCTAssertNil(CommandLog.Command(wallMs: Self.WALL, kind: .SET, origin: .user, key: "headlight", value: 1, outcome: .REJECTED, code: -1, reason: nil, read: nil, elapsedMs: 10))
        XCTAssertNil(CommandLog.Command(wallMs: Self.WALL, kind: .SET, origin: .user, key: "headlight", value: 1, outcome: .ACK, code: 300, reason: nil, read: nil, elapsedMs: 10))
        XCTAssertNil(CommandLog.Command(wallMs: Self.WALL, kind: .SET, origin: .user, key: "headlight", value: 1, outcome: .ACK, code: -1, reason: nil, read: 1, elapsedMs: 10))
        XCTAssertNil(CommandLog.Command(wallMs: -1, kind: .SET, origin: .user, key: "headlight", value: 1, outcome: .ACK, code: -1, reason: nil, read: nil, elapsedMs: 10))
        XCTAssertNil(CommandLog.Command(wallMs: Self.WALL, kind: .SET, origin: .user, key: "headlight", value: nil, outcome: .ACK, code: -1, reason: nil, read: nil, elapsedMs: 10, time: 5, offset: nil),
                     "only a charge start or a clock sync carries a time")
        XCTAssertNotNil(CommandLog.Command(wallMs: Self.WALL, kind: .SET, origin: .user, key: "clock_sync", value: nil, outcome: .ACK, code: -1, reason: nil, read: nil, elapsedMs: 120))
        XCTAssertNotNil(CommandLog.Command(wallMs: Self.WALL, kind: .SET, origin: .user, key: "pin", value: nil, outcome: .REFUSED, code: -1, reason: .ownerOnly, read: nil, elapsedMs: -1))
        XCTAssertNotNil(CommandLog.Command(wallMs: Self.WALL, kind: .READ, origin: nil, key: "maximum_speed", value: nil, outcome: .UNEXPECTED_VALUE, code: -1, reason: nil, read: 0, elapsedMs: -1))
    }

    func testMutationOutcomes() {
        XCTAssertEqual(CommandLog.reply(0), .ACK); XCTAssertEqual(CommandLog.reply(3), .REJECTED)
        XCTAssertEqual(CommandLog.expired(ack: false, readable: true, lastRead: nil, target: 1), .TIMEOUT)
        XCTAssertEqual(CommandLog.expired(ack: true, readable: true, lastRead: 0, target: 1), .READBACK_OTHER)
        XCTAssertEqual(CommandLog.expired(ack: true, readable: true, lastRead: nil, target: 1), .UNCONFIRMED)
        XCTAssertEqual(CommandLog.expired(ack: true, readable: false, lastRead: 0, target: 1), .UNCONFIRMED)
        XCTAssertEqual(CommandLog.expired(ack: true, readable: true, lastRead: 1, target: 1), .UNCONFIRMED)
        XCTAssertEqual(CommandLog.closed(sent: false, ack: false), .CANCELLED)
        XCTAssertEqual(CommandLog.closed(sent: true, ack: false), .INTERRUPTED)
        XCTAssertEqual(CommandLog.closed(sent: true, ack: true), .UNCONFIRMED)
        XCTAssertEqual(CommandLog.sentTime(true, 1_792_000_000), 1_792_000_000); XCTAssertEqual(CommandLog.sentOffset(true, -21600), -21600)
        XCTAssertNil(CommandLog.sentTime(false, 1_792_000_000)); XCTAssertNil(CommandLog.sentOffset(false, -21600))
    }

    func testJournalVersions() {
        XCTAssertEqual(CommandLog.journalVersion("1.7.0"), "1.7.0")
        XCTAssertEqual(CommandLog.journalVersion("1.11.1-dev+abc1234-dirty"), "1.11.1-dev")
        XCTAssertEqual(CommandLog.journalVersion("not a version"), "unknown")
        XCTAssertEqual(CommandLog.journalVersion(nil), "unknown")
    }

    func testAVersionTwoClockSyncTimeReadsAsUnknown() throws {
        // Version 2 logged a clock sync's UTC seconds: its time and offset read as unknown, a charge start's are kept.
        var out = JavaDataOutput()
        out.int(CommandLog.MAGIC); out.int(CommandLog.VERSION_2); out.int(2)
        for key in ["clock_sync", "charge_start"] {
            out.long(Self.WALL); out.byte(Int(UInt8(ascii: "C"))); try out.utf("SET"); try out.utf("USER"); try out.utf(key)
            out.int(-1); try out.utf("ACK"); out.int(-1); try out.utf(""); out.int(-1); out.long(10); out.long(1_792_000_000); out.int(-21600)
        }
        out.long(Int64(ChargeGzip.crc32(out.bytes)))
        let records = try CommandLog.decode(out.bytes, CommandLog.MAX_RECORDS, CommandLog.MAX_FILE_BYTES)
        guard case .command(let clock) = records[0], case .command(let start) = records[1] else { return XCTFail() }
        XCTAssertNil(clock.time); XCTAssertNil(clock.offset)
        XCTAssertEqual(start.time, 1_792_000_000); XCTAssertEqual(start.offset, -21600)
    }

    // MARK: CrashRecord

    func testACrashKeepsNamesAndVoltsOwnFramesOnly() throws {
        let crash = CrashRecord.Crash(name: "NSInvalidArgumentException", addresses: [0x1000, 0x2000, 0x3000, 0x4000])
        let text = CrashRecord.encode(crash, appVersion: "2.0.7", wallMs: Self.WALL) { $0 == 0x2000 || $0 == 0x4000 ? "Volt+0x\(String($0, radix: 16))" : nil }
        let record = try XCTUnwrap(CrashRecord.decode(text))
        XCTAssertEqual(record.wallMs, Self.WALL); XCTAssertEqual(record.appVersion, "2.0.7")
        XCTAssertEqual(record.chain, [CrashRecord.Thrown(exception: "NSInvalidArgumentException", frames: ["Volt+0x2000", "Volt+0x4000"], otherFrames: 2)])
        // A message, a path or a name never fits a field: the line is dropped or the name reads unknown.
        let hostile = CrashRecord.encode(CrashRecord.Crash(name: "Blue Rocket at /var/mobile/x", addresses: [1]), appVersion: Self.NAME, wallMs: 1) { _ in "/private/var/" + Self.SERIAL }
        XCTAssertFalse(hostile.contains(Self.SERIAL)); XCTAssertFalse(hostile.contains("Rocket")); XCTAssertFalse(hostile.contains("/var/"))
        XCTAssertEqual(CrashRecord.decode(hostile)?.chain.first?.exception, "unknown")
        XCTAssertEqual(CrashRecord.decode(hostile)?.appVersion, "unknown")
    }

    func testCrashBoundsAndDamage() throws {
        let many = CrashRecord.Crash(name: "SIGTRAP", addresses: (0..<100).map { UInt($0) })
        let record = try XCTUnwrap(CrashRecord.decode(CrashRecord.encode(many, appVersion: "2.0.7", wallMs: 5) { "Volt+0x\(String($0, radix: 16))" }))
        XCTAssertEqual(record.chain[0].frames.count, CrashRecord.MAX_FRAMES)
        XCTAssertEqual(record.chain[0].otherFrames, 100 - CrashRecord.MAX_FRAMES)
        XCTAssertNil(CrashRecord.decode("not a crash")); XCTAssertNil(CrashRecord.decode(CrashRecord.FORMAT + "\nwall=5\n"))
        let file = folder.appendingPathComponent(CrashRecord.FILE_NAME)
        XCTAssertNil(CrashRecord.read(file))
        XCTAssertTrue(CrashRecord.write(file, CrashRecord.encode(many, appVersion: "2.0.7", wallMs: 5) { _ in nil }))
        XCTAssertEqual(CrashRecord.read(file)?.chain.first?.exception, "SIGTRAP")
        try Data(count: CrashRecord.MAX_FILE_BYTES + 1).write(to: file)
        XCTAssertNil(CrashRecord.read(file), "too large: not one of ours")
    }

    /// The charge recordings' ages and the newest one's length come from each file's head and the newest one's tail only
    /// (#770 r1 F11): a compressed recording's start is read without inflating the rest of it, so one cut short after its
    /// first kilobytes (which the full, checked read refuses) still gives its start, as Java's stream does.
    func testChargeRecordingsAreReadByTheirHeadsAndTheNewestsTail() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("charges-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // A journal ChargeSessionStore.Session.parse reads (the compressed ones run past its sample cap; their reads
        // aren't parsed).
        func journal(_ start: Int64, samples: Int, end: String) -> String {
            var text = "charge-v2,p1,STOCK,\(start),5\n"
            for i in 0..<samples { text += "s,\(start + Int64(i) * 1_000),\(5 + i * 1_000),\(i % 100),52,2,104,,0,,,,,,,0\n" }
            return text + "end,\(end)\n"
        }
        let plain = dir.appendingPathComponent("a.csv")
        try journal(1_000_000, samples: 10, end: "STOPPED").write(to: plain, atomically: true, encoding: .utf8)
        let newest = dir.appendingPathComponent("b.csv")
        let big = journal(2_000_000, samples: 60_000, end: "COMPLETE")
        try XCTUnwrap(ChargeGzip.write(Data(big.utf8), comment: "facts")).write(to: newest)
        let cut = dir.appendingPathComponent("c.csv")
        let whole = try XCTUnwrap(ChargeGzip.write(Data(journal(500_000, samples: 60_000, end: "COMPLETE").utf8), comment: "facts"))
        try whole.prefix(3_000).write(to: cut)
        XCTAssertNil(ChargeGzip.open(try Data(contentsOf: cut)), "cut short: the full read refuses it")
        XCTAssertEqual(DiagnosticsBundle.chargeStart(cut), 500_000, "its head is enough")
        XCTAssertEqual(DiagnosticsBundle.chargeStart(plain), 1_000_000)
        XCTAssertEqual(DiagnosticsBundle.chargeStart(newest), 2_000_000)
        XCTAssertEqual(ChargeGzip.head(newest, count: DiagnosticsBundle.CHARGE_HEAD_BYTES)?.count, DiagnosticsBundle.CHARGE_HEAD_BYTES)
        XCTAssertEqual(ChargeGzip.head(newest, count: 28).map { String(decoding: $0, as: UTF8.self) }, "charge-v2,p1,STOCK,2000000,5")
        let last = try XCTUnwrap(DiagnosticsBundle.lastCharge(dir))
        XCTAssertEqual(last["duration_s"], .long(59_999))
        XCTAssertEqual(last["end"], .string("complete"))
        XCTAssertEqual(last["bytes"], .long(Int64(try Data(contentsOf: newest).count)))
        // A plain newest recording's tail: its last few kilobytes, once the journal reads.
        try journal(3_000_000, samples: 5_000, end: "STOPPED").write(to: plain, atomically: true, encoding: .utf8)
        XCTAssertNotNil(ChargeSessionStore.Session.parse(try Data(contentsOf: plain)))
        XCTAssertEqual(DiagnosticsBundle.chargeTail(plain).map { $0.count }, DiagnosticsBundle.CHARGE_TAIL_BYTES)
        XCTAssertEqual(DiagnosticsBundle.lastCharge(dir)?["end"], .string("stopped"))
        // A newer compressed recording cut short after its start: its end can't be read, so the last readable charge
        // (the plain one) still shows (#783 r1 F02).
        let damaged = dir.appendingPathComponent("d.csv")
        let newer = try XCTUnwrap(ChargeGzip.write(Data(journal(4_000_000, samples: 60_000, end: "COMPLETE").utf8), comment: "facts"))
        try newer.prefix(3_000).write(to: damaged)
        XCTAssertEqual(DiagnosticsBundle.chargeStart(damaged), 4_000_000)
        XCTAssertNil(DiagnosticsBundle.chargeTail(damaged))
        XCTAssertEqual(DiagnosticsBundle.lastCharge(dir)?["end"], .string("stopped"))
        XCTAssertEqual(DiagnosticsBundle.lastCharge(dir)?["duration_s"], .long(4_999))
        // A newer plain journal cut mid-sample: ChargeSessionStore's parse refuses it, so it gives way too, rather than
        // showing as a one-second charge with an unknown end (#788 r1 P3).
        let cutPlain = dir.appendingPathComponent("e.csv")
        let text = journal(5_000_000, samples: 2, end: "COMPLETE")
        let cutAt = try XCTUnwrap(text.range(of: "s,5001000,")).upperBound
        try String(text[..<cutAt]).write(to: cutPlain, atomically: true, encoding: .utf8)
        XCTAssertEqual(DiagnosticsBundle.chargeStart(cutPlain), 5_000_000)
        XCTAssertNil(ChargeSessionStore.Session.parse(try Data(contentsOf: cutPlain)))
        XCTAssertNil(DiagnosticsBundle.chargeTail(cutPlain))
        XCTAssertEqual(DiagnosticsBundle.lastCharge(dir)?["end"], .string("stopped"))
        XCTAssertEqual(DiagnosticsBundle.lastCharge(dir)?["duration_s"], .long(4_999))
        // Newer still, cut just after a sample's last comma: parse reads it (the empty field is an optional estimate's),
        // but its last line isn't complete, so it gives way too (#788 r2 P3).
        let comma = dir.appendingPathComponent("f.csv")
        let full = journal(6_000_000, samples: 2, end: "COMPLETE")
        let endLine = try XCTUnwrap(full.range(of: "end,COMPLETE")).lowerBound
        let cutText = String(full[..<endLine].dropLast(2))
        XCTAssertTrue(cutText.hasSuffix(","))
        try cutText.write(to: comma, atomically: true, encoding: .utf8)
        XCTAssertNotNil(ChargeSessionStore.Session.parse(Data(cutText.utf8)), "parse alone takes it")
        XCTAssertNil(DiagnosticsBundle.chargeTail(comma))
        XCTAssertEqual(DiagnosticsBundle.lastCharge(dir)?["end"], .string("stopped"))
        XCTAssertEqual(DiagnosticsBundle.lastCharge(dir)?["duration_s"], .long(4_999))
        // A complete plain journal with no end line (Volt went away mid-charge) still counts: its end is unknown.
        try String(full[..<endLine]).write(to: comma, atomically: true, encoding: .utf8)
        XCTAssertEqual(DiagnosticsBundle.lastCharge(dir)?["end"], .string("unknown"))
        XCTAssertEqual(DiagnosticsBundle.lastCharge(dir)?["duration_s"], .long(1))
    }

    /// DiagnosticsProvider's snapshots: each write makes its own new file (it used to trap on .atomic with
    /// .withoutOverwriting, which Foundation doesn't allow together), and only the newest ten, a day at most, stay.
    func testEachSnapshotIsANewFileAndOldOnesGo() throws {
        let caches = FileManager.default.temporaryDirectory.appendingPathComponent("snapshots-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: caches) }
        var files: [URL] = []
        for i in 0..<12 {
            let file = try DiagnosticsSnapshots.write("{\"n\": \(i)}\n", in: caches, nowMs: Int64(Date().timeIntervalSince1970 * 1000))
            XCTAssertEqual(file.lastPathComponent, DiagnosticsSnapshots.NAME)
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "{\"n\": \(i)}\n")
            XCTAssertFalse(files.contains(file))
            files.append(file)
        }
        let folder = caches.appendingPathComponent(DiagnosticsSnapshots.DIRECTORY)
        DiagnosticsSnapshots.prune(folder, nowMs: Int64(Date().timeIntervalSince1970 * 1000))
        XCTAssertLessThanOrEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, DiagnosticsSnapshots.KEEP)
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.last!.path), "the newest stays")
        DiagnosticsSnapshots.prune(folder, nowMs: Int64(Date().timeIntervalSince1970 * 1000) + DiagnosticsSnapshots.KEEP_MS + 60_000)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 0, "older than a day: gone")
    }
}
