// Port of tests/ChargeSendTest.java, case for case: Email to Volt's refusals, the hand-over mailbox (files, failures and
// attachments, across a screen rebuild and after the app closed), the attachment's name and type, gzip over 25 MB, and
// the leftovers of an interrupted compression.
import Foundation
import XCTest
@testable import VoltKit

final class ChargeSendTests: XCTestCase {
    typealias S = ChargeSend
    func folder(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + "-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    func file(_ dir: URL, _ name: String) -> URL { let f = dir.appendingPathComponent(name); FileManager.default.createFile(atPath: f.path, contents: Data([1])); return f }
    func exists(_ f: URL) -> Bool { FileManager.default.fileExists(atPath: f.path) }
    func size(_ f: URL) -> Int64 { ((try? FileManager.default.attributesOfItem(atPath: f.path))?[.size] as? NSNumber)?.int64Value ?? -1 }

    func testRefusals() {
        XCTAssertEqual(S.refusal(true, false), .stopRecording); XCTAssertEqual(S.refusal(true, true), .stopRecording)
        XCTAssertEqual(S.refusal(false, true), .quiet); XCTAssertEqual(S.refusal(false, false), .quiet)
        XCTAssertTrue(S.refusal(true, false, false) == .chooseScooter && S.refusal(true, true, true) == .chooseScooter, "No scooter: choose one first")
        XCTAssertTrue(S.refusal(false, true, false) == .stopRecording && S.refusal(false, false, true) == .quiet && S.refusal(false, false, false) == .quiet)
        XCTAssertTrue(S.rowEnabled(true, true, false))
        XCTAssertTrue(!S.rowEnabled(true, false, false) && !S.rowEnabled(false, false, false) && !S.rowEnabled(true, true, true))
        XCTAssertEqual(S.outcome(false, false), .exportFailed); XCTAssertEqual(S.outcome(true, false), .noEmailApp); XCTAssertEqual(S.outcome(true, true), .sent)
        let now: Int64 = 10_000_000
        XCTAssertTrue(!S.dropTemporary(now, now) && !S.dropTemporary(now - 59_999, now) && !S.dropTemporary(now + 30_000, now), "A young temporary file stays")
        XCTAssertTrue(S.dropTemporary(now - 60_000, now) && S.dropTemporary(now - 3_600_000, now) && S.dropTemporary(now + 3_600_000, now), "A left-over one goes")
    }

    func testMailbox() throws {
        let dir = try folder("charge-send")
        var mailed: [URL?] = []
        let first = S.Receiver { mailed.append($0.file) }, second = S.Receiver { mailed.append($0.file) }
        let box = S.Mailbox()
        box.register(first, 0)
        let a = file(dir, "a"); box.deliver(S.Export(a, "M"), 1)
        XCTAssertEqual(mailed, [a], "Delivered to the registered activity")
        box.unregister(first, true)
        let b = file(dir, "b"); box.deliver(S.Export(b, "M"), 1_000)
        XCTAssertTrue(mailed.count == 1 && exists(b), "Held while no activity shows Volt")
        box.register(second, 2_000); XCTAssertEqual(mailed, [a, b], "The next activity emails it")
        box.unregister(first, false)
        let c = file(dir, "c"); box.deliver(S.Export(c, "M"), 3_000)
        XCTAssertTrue(mailed.count == 3 && mailed[2] == c, "Only its own receiver unregisters")
        box.unregister(second, true)
        let d = file(dir, "d"); box.deliver(S.Export(d, "M"), 4_000); box.register(first, 4_000 + S.Mailbox.HOLD_MS)
        XCTAssertTrue(mailed.count == 3 && !exists(d), "A stale held export is deleted")
        box.unregister(first, true)
        let e = file(dir, "e"); box.deliver(S.Export(e, "M"), 5_000); box.unregister(first, false)
        XCTAssertTrue(exists(e), "Unregistering another receiver changes nothing")
        box.register(first, 5_100); XCTAssertTrue(mailed.count == 4 && mailed[3] == e, "Held one delivered")
        box.unregister(first, false)
        let f = file(dir, "f"); box.deliver(S.Export(f, "M"), 6_000)
        XCTAssertTrue(mailed.count == 4 && !exists(f), "After the app closed, an export is deleted, never emailed later")
        let two = S.Mailbox(); let g = file(dir, "g"), h = file(dir, "h")
        two.deliver(S.Export(g, "M"), 0); two.deliver(S.Export(h, "M"), 1)
        XCTAssertTrue(!exists(g) && exists(h), "One held at a time")
        two.deliver(nil, 2); two.deliver(S.Export(nil, "M"), 2)
        var got: [URL?] = []; two.register(S.Receiver { got.append($0.file) }, 3)
        XCTAssertEqual(got, [h], "Null is no export")
        // The model line taken at the tap travels with the file, held or not.
        var exports: [S.Export] = []
        let modelBox = S.Mailbox(); modelBox.register(S.Receiver { exports.append($0) }, 0)
        let ma = file(dir, "model-a"); modelBox.deliver(S.Export(ma, "Model: Navee N65"), 1)
        XCTAssertTrue(exports.count == 1 && exports[0].file == ma && exports[0].model == "Model: Navee N65", "Delivered with its model")
        let held = S.Mailbox(); let mb = file(dir, "model-b"); held.deliver(S.Export(mb, "Model: Navee S65C"), 1_000); held.register(S.Receiver { exports.append($0) }, 2_000)
        XCTAssertTrue(exports.count == 2 && exports[1].file == mb && exports[1].model == "Model: Navee S65C", "Held, it keeps its model")
        XCTAssertTrue(S.Export(mb, nil).model.isEmpty, "No model is empty, never null")
        try? FileManager.default.removeItem(at: dir)
    }

    func testAttachment() {
        XCTAssertTrue(S.NAME == "volt-charge-recordings.json" && S.NAME != "volt-diagnostics.json")
        for bytes: Int64 in [0, 1, 1_000_000, 25_000_000] {
            let a = S.attachment(bytes); XCTAssertTrue(!a.compressed && a.name == "volt-charge-recordings.json" && a.type == "application/json", "\(bytes)")
        }
        for bytes: Int64 in [25_000_001, 41_500_000, 4_000_000_000] {
            let a = S.attachment(bytes); XCTAssertTrue(a.compressed && a.name == "volt-charge-recordings.json.gz" && a.type == "application/gzip", "\(bytes)")
        }
        XCTAssertTrue(S.named(S.NAME) == S.attachment(0) && S.named(S.COMPRESSED_NAME) == S.attachment(Int64.max), "Each name finds its attachment")
        XCTAssertTrue(S.named("volt-diagnostics.json") == nil && S.named(nil) == nil && S.named("") == nil && S.named("volt-charge-recordings.json.zip") == nil)
    }

    /// Decompresses a gzip file written by gzip() (Java's 10-byte header) and checks its trailer.
    func gunzip(_ f: URL) throws -> Data {
        let bytes = [UInt8](try Data(contentsOf: f))
        XCTAssertEqual(Array(bytes.prefix(4)), [0x1f, 0x8b, 8, 0])
        let (plain, used) = try XCTUnwrap(ChargeGzip.inflate(Array(bytes[10...]), limit: Int.max))
        let t = 10 + used
        let size = UInt32(bytes[t + 4]) | UInt32(bytes[t + 5]) << 8 | UInt32(bytes[t + 6]) << 16 | UInt32(bytes[t + 7]) << 24
        let crc = UInt32(bytes[t]) | UInt32(bytes[t + 1]) << 8 | UInt32(bytes[t + 2]) << 16 | UInt32(bytes[t + 3]) << 24
        XCTAssertEqual(size, UInt32(truncatingIfNeeded: plain.count)); XCTAssertEqual(crc, ChargeGzip.crc32(plain)); XCTAssertEqual(t + 8, bytes.count)
        return Data(plain)
    }

    /// A generated recordings-like file over 25 MB: compressed, it is much smaller and decompresses to the same bytes; then
    /// prepare() compresses it beside itself, and a blocked temporary file leaves nothing behind.
    func testCompressionAndPrepare() throws {
        let dir = try folder("charge-gzip")
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("charges.json"), zipped = dir.appendingPathComponent("manual.json.gz"), prepared = dir.appendingPathComponent("charges.json.gz")
        var text = "{\"format\":\"volt-charge-sessions-v1\",\"sessions\":[{\"readings\":["
        var i = 0, seed: UInt64 = 387
        func next(_ n: UInt64) -> UInt64 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return (seed >> 33) % n }
        var rows: [String] = [], bytes = text.utf8.count
        while bytes <= Int(S.COMPRESS_OVER_BYTES) + 1_000_000 {
            rows.append("{\"t\":\(1_700_000_000_000 + Int64(i) * 1000),\"soc\":\(i / 600 % 100),\"v\":\(36 + Double(next(1300)) / 100),\"a\":\(Double(next(400)) / 100),\"w\":\(next(200)),\"c\":\(20 + next(10))}")
            bytes += rows[rows.count - 1].utf8.count + 1; i += 1
        }
        text += rows.joined(separator: ",") + "]}]}"
        try Data(text.utf8).write(to: source)
        XCTAssertTrue(S.attachment(size(source)).compressed, "The generated file is over the threshold")
        FileManager.default.createFile(atPath: zipped.path, contents: nil)
        let input = try FileHandle(forReadingFrom: source), output = try FileHandle(forWritingTo: zipped)
        try S.gzip(input, output); try input.close(); try output.close()
        XCTAssertTrue(size(zipped) > 0 && size(zipped) * 3 < size(source), "The text shrinks a lot")
        XCTAssertEqual(try gunzip(zipped), try Data(contentsOf: source), "Decompressed to the same bytes")

        XCTAssertFalse(S.ready(source), "A raw export over 25 MB is not ready to attach")
        let blocked = dir.appendingPathComponent("charges.json.gz.tmp")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false)
        let before = size(source)
        XCTAssertThrowsError(try S.prepare(source))
        XCTAssertTrue(!exists(prepared) && exists(source) && size(source) == before, "A failed compression leaves no .gz, and the export")
        try FileManager.default.removeItem(at: blocked)
        let ready = try S.prepare(source)
        XCTAssertTrue(S.refusal(false, false, true) == .quiet && !S.rowEnabled(true, true, true))
        XCTAssertTrue(ready.lastPathComponent == prepared.lastPathComponent && exists(prepared) && !exists(source) && !exists(blocked), "Compressed beside the export")
        let again = try S.prepare(ready)
        XCTAssertTrue(S.ready(ready) && S.of(ready).compressed && S.of(ready).name == S.COMPRESSED_NAME && again == ready, "Prepared, it is ready")
        XCTAssertEqual(try gunzip(ready), try gunzip(zipped), "The prepared attachment decompresses to the export's bytes")
        let box = S.Mailbox(); var got: [S.Export] = []
        let old = S.Receiver { got.append($0) }, recreated = S.Receiver { got.append($0) }
        box.register(old, 0); box.unregister(old, true); box.deliver(S.Export(ready, "M"), 1); box.register(recreated, 2)
        XCTAssertTrue(got.count == 1 && got[0].file == ready && S.ready(got[0].file!) && exists(ready), "The recreated screen gets the final, compressed file")
    }

    func testPrepareSmall() throws {
        let dir = try folder("charge-prepare")
        let small = file(dir, "charges-small.json")
        let same = try S.prepare(small)
        XCTAssertTrue(S.ready(small) && same == small && exists(small) && size(small) == 1 && !exists(dir.appendingPathComponent("charges-small.json.gz")))
        XCTAssertTrue(!S.of(small).compressed && S.of(small).name == S.NAME)
        try? FileManager.default.removeItem(at: dir)
    }

    func testFailureHandover() throws {
        let dir = try folder("charge-failure")
        let failed = "Charge recordings could not be exported"
        var got: [S.Export] = []
        let old = S.Receiver { got.append($0) }, recreated = S.Receiver { got.append($0) }, later = S.Receiver { got.append($0) }
        let failure = S.Export.failed(failed)
        XCTAssertTrue(failure.failed && failure.file == nil && failure.failure?() == failed && failure.model.isEmpty && !S.Export(file(dir, "ok"), "M").failed)
        XCTAssertTrue(S.Export.failed(nil as String?).failed && S.Export.failed(nil as String?).failure?() == "", "A failure without text is still one")
        let box = S.Mailbox(); box.register(old, 0); box.deliver(S.Export.failed(failed), 1)
        XCTAssertTrue(got.count == 1 && got[0].failed && got[0].file == nil)
        box.unregister(old, true); box.deliver(S.Export.failed(failed), 1_000); XCTAssertEqual(got.count, 1, "Held while no screen shows Volt")
        box.register(recreated, 2_000); XCTAssertTrue(got.count == 2 && got[1].failed && got[1].failure?() == failed)
        box.unregister(recreated, true); box.register(later, 3_000); XCTAssertEqual(got.count, 2, "Shown once")
        box.unregister(later, false); box.deliver(S.Export.failed(failed), 4_000); box.register(later, 4_100); XCTAssertEqual(got.count, 2, "Never shown after the app closed")
        box.unregister(later, true); box.deliver(S.Export.failed(failed), 5_000); box.register(later, 5_000 + S.Mailbox.HOLD_MS); XCTAssertEqual(got.count, 2, "A stale failure is dropped")
        let two = S.Mailbox(); let a = file(dir, "a"); two.deliver(S.Export(a, "M"), 0); two.deliver(S.Export.failed(failed), 1)
        var only: [S.Export] = []; two.register(S.Receiver { only.append($0) }, 2)
        XCTAssertTrue(!exists(a) && only.count == 1 && only[0].failed, "The newer failure replaces a held file, which is deleted")
        let three = S.Mailbox(); let b = file(dir, "b"); three.deliver(S.Export.failed(failed), 0); three.deliver(S.Export(b, "M"), 1)
        var next: [S.Export] = []; three.register(S.Receiver { next.append($0) }, 2)
        XCTAssertTrue(exists(b) && next.count == 1 && next[0].file == b && !next[0].failed, "A newer file replaces a held failure")
        XCTAssertFalse(got.contains { $0.failed && $0.file != nil })
        // Held as the message, rendered when shown: a language change while held shows the new language.
        var language = "en"
        let message = S.Export.failed { language == "en" ? "Charge recordings could not be exported" : "Les enregistrements de charge n'ont pas pu etre exportes" }
        let held = S.Mailbox(); var shown: [S.Export] = []; let r1 = S.Receiver { shown.append($0) }, r2 = S.Receiver { shown.append($0) }
        held.register(r1, 0); held.unregister(r1, true); held.deliver(message, 1_000); language = "fr"; held.register(r2, 2_000)
        XCTAssertTrue(shown.count == 1 && shown[0] === message && shown[0].failure!().hasPrefix("Les enregistrements"), "Rendered when shown")
        try? FileManager.default.removeItem(at: dir)
    }

    func testAttachedHandover() throws {
        let dir = try folder("charge-attached")
        let snapshot = file(dir, "0123.volt-charge-recordings.json")
        let uri = "content://com.jjricks.volt.diagnostics/0123/volt-charge-recordings.json"
        let ready = S.Export.attached(uri, snapshot, "Model: Navee N65")
        XCTAssertTrue(ready.attached && !ready.failed && ready.file == nil && ready.attachment == uri && ready.snapshot == snapshot && ready.model == "Model: Navee N65")
        XCTAssertTrue(!S.Export(snapshot, "M").attached && !S.Export.failed("x").attached && S.Export.attached(uri, nil, nil).model.isEmpty)
        let box = S.Mailbox(); var a: [S.Export] = [], b: [S.Export] = [], c: [S.Export] = []
        let first = S.Receiver { a.append($0) }, second = S.Receiver { b.append($0) }, third = S.Receiver { c.append($0) }
        box.register(first, 0)
        let export = file(dir, "charges-1.json"); box.deliver(S.Export(export, "Model: Navee N65"), 100)
        XCTAssertTrue(a.count == 1 && a[0].file == export && !a[0].attached)
        box.unregister(first, true); box.deliver(ready, 300); XCTAssertTrue(a.count == 1 && exists(snapshot), "Held, its snapshot kept")
        box.register(second, 1_000); XCTAssertTrue(b.count == 1 && b[0] === ready && a.count == 1)
        box.unregister(second, true); box.register(third, 2_000); XCTAssertTrue(c.isEmpty, "Exactly once")
        box.deliver(S.Export.attached(uri, snapshot, "M"), 2_100); XCTAssertTrue(c.count == 1 && c[0].attached)
        let twice = S.Mailbox(); twice.deliver(ready, 0); twice.deliver(ready, 1); var once: [S.Export] = []; twice.register(S.Receiver { once.append($0) }, 2)
        XCTAssertTrue(exists(snapshot) && once.count == 1 && once[0] === ready, "The same attachment held twice is still one")
        let stale = S.Mailbox(); stale.deliver(ready, 0); var late: [S.Export] = []; stale.register(S.Receiver { late.append($0) }, S.Mailbox.HOLD_MS)
        XCTAssertTrue(late.isEmpty && !exists(snapshot), "A stale attachment is dropped with its snapshot")
        let closed = S.Mailbox(); let gone = S.Receiver { late.append($0) }; closed.register(gone, 0); closed.unregister(gone, false)
        let after = file(dir, "89ab.volt-charge-recordings.json"); closed.deliver(S.Export.attached(uri, after, "M"), 2); closed.register(gone, 3)
        XCTAssertTrue(late.isEmpty && !exists(after), "After the app closed, an attachment is never emailed later")
        let older = file(dir, "cdef.volt-charge-recordings.json"); let fails = S.Mailbox()
        fails.deliver(S.Export.attached(uri, older, "M"), 0); fails.deliver(S.Export.failed("Charge recordings could not be exported"), 1)
        var shown: [S.Export] = []; fails.register(S.Receiver { shown.append($0) }, 2)
        XCTAssertTrue(!exists(older) && shown.count == 1 && shown[0].failed && !shown[0].attached, "One held at a time: the newer wins")
        try? FileManager.default.removeItem(at: dir)
    }

    func testLeftovers() throws {
        let killedMid: Set = ["charges-1.json", "charges-1.json.gz.tmp"]
        XCTAssertTrue(S.leftover("charges-1.json.gz.tmp", killedMid) && S.leftover("charges-1.json", killedMid))
        let killedAfter: Set = ["charges-2.json", "charges-2.json.gz"]
        XCTAssertTrue(S.leftover("charges-2.json", killedAfter) && !S.leftover("charges-2.json.gz", killedAfter))
        let finished: Set = ["charges-3.json", "charges-4.json.gz", "charges-5.json", "charges-6.json.gz.tmp"]
        XCTAssertTrue(!S.leftover("charges-3.json", finished) && !S.leftover("charges-4.json.gz", finished) && !S.leftover("charges-5.json", finished))
        XCTAssertTrue(S.leftover("charges-6.json.gz.tmp", finished) && S.leftover("x.tmp", []))
        XCTAssertFalse(S.leftover("charges-7.json", ["charges-7.json", "charges-70.json.gz", "other.json.gz.tmp"]))
        let dir = try folder("charge-leftovers")
        let killed = file(dir, "charges-1.json"), partial = file(dir, "charges-1.json.gz.tmp"), raw = file(dir, "charges-2.json")
        let zipped = file(dir, "charges-2.json.gz"), plain = file(dir, "charges-3.json"), held = file(dir, "charges-4.json.gz")
        XCTAssertEqual(S.clearLeftovers(dir), 3)
        XCTAssertTrue(!exists(killed) && !exists(partial) && !exists(raw))
        XCTAssertTrue(exists(zipped) && exists(plain) && exists(held))
        XCTAssertTrue(S.clearLeftovers(dir) == 0 && exists(zipped) && exists(plain) && exists(held))
        XCTAssertEqual(S.clearLeftovers(dir.appendingPathComponent("missing")), 0)
        try? FileManager.default.removeItem(at: dir)
    }

    /// Java's synchronized mailbox: the receiver is called under the lock, and may call back in (a recursive lock), so a
    /// screen registering its replacement from inside the hand-over neither deadlocks nor loses an export.
    func testReceiverMayCallBackIn() throws {
        let dir = try folder("charge-reentry")
        let box = S.Mailbox(); var later: [S.Export] = []
        let next = S.Receiver { later.append($0) }
        let first = S.Receiver { _ in box.unregister(next, false); box.register(next, 5) }
        box.register(first, 0)
        box.deliver(S.Export(file(dir, "a"), "M"), 1)
        box.deliver(S.Export(file(dir, "b"), "M"), 2)
        XCTAssertEqual(later.count, 1, "the newest receiver gets what follows")
        try? FileManager.default.removeItem(at: dir)
    }
}

