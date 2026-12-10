// The Restore screen's bar (RestoreProgress, RestoreBar; tests/RestoreProgressTest.java's cases) and the engine's
// faster passes giving the same results (2.0.9): the side-by-side checks list what one at a time did, the text check
// agrees with the reading it replaced, a rewrite that fails leaves the backup's journal, the safety copy and the unpack
// fail cleanly, and each wait reports its steps.
import XCTest
@testable import VoltKit

final class RestoreProgressTests: XCTestCase {
    typealias Step = RestoreProgress.Step
    var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("volt-restore-progress-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: scratch) }
    func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

    // MARK: - the bar

    func testBarRules() {
        let p = RestoreProgress()
        var n = p.now()
        XCTAssertTrue(n.step == .idle && n.fraction == 0 && !n.counted && !p.planned, "a new wait is empty, unplanned, with no step")
        p.plan([.unpacking, .unpacking], [1, 9])
        XCTAssertTrue(p.planned)
        p.step(.unpacking, 1000, .uncounted); p.add(500)
        n = p.now()
        XCTAssertTrue(near(n.fraction, 0.05) && !n.counted && n.step == .unpacking, "half of the first tenth, no count for an uncounted step: \(n.fraction)")
        p.add(10_000)
        XCTAssertTrue(near(p.now().fraction, 0.1) && p.now().done == 1000, "a step never fills past its share, nor counts past its total")
        let mid = RestoreProgress()
        mid.step(.unpacking, 10, .bytes); mid.add(4); mid.plan([.rides], [1]); mid.add(3)
        XCTAssertTrue(mid.now().done == 7 && mid.now().step == .unpacking, "a plan given mid-step keeps that step's count going")
        p.plan([.unpacking, .rides, .charges, .history], [50, 40, 10, 0])
        XCTAssertTrue(near(p.now().fraction, 0.1), "planning again keeps the bar where it is and splits what is left")
        let serial = p.now().serial
        p.step(.unpacking, 200, .bytes); p.add(100)
        n = p.now()
        XCTAssertTrue(near(n.fraction, 0.1 + 0.9 * 0.25) && n.counted && n.unit == .bytes && n.done == 100 && n.total == 200 && n.serial == serial + 1,
                      "the second Unpacking entry fills its share by bytes, with a count: \(n.fraction)")
        p.step(.rides, 4, .items)
        XCTAssertTrue(near(p.now().fraction, 0.1 + 0.9 * 0.5), "a step that starts counts the steps before it in full")
        p.add(2)
        XCTAssertTrue(near(p.now().fraction, 0.1 + 0.9 * 0.7) && p.now().done == 2 && p.now().total == 4, "items fill their share")
        p.step(.history, 0, .uncounted)
        n = p.now()
        XCTAssertTrue(near(n.fraction, 1.0) && !n.counted && n.step == .history, "a skipped step (Charges) jumps ahead; no total, no count")
        p.step(.saving, 10, .items); p.add(5)
        n = p.now()
        XCTAssertTrue(near(n.fraction, 1.0) && n.step == .saving && n.counted && n.done == 5, "an unplanned step shows its words and count; the bar holds")
        p.finish()
        XCTAssertTrue(near(p.now().fraction, 1.0) && p.now().step == .idle, "finished: a full bar, no step")

        // An unplanned step before any planned one, then a plan: nothing moves back.
        let q = RestoreProgress()
        q.step(.rides, 10, .items); q.add(10)
        XCTAssertTrue(near(q.now().fraction, 0), "with no plan the bar holds at the start, the count still moves")
        q.plan([.matching, .rides], [3, 1])
        q.step(.rides, 4, .items)
        XCTAssertTrue(near(q.now().fraction, 0.75), "a planned step later in the plan counts the skipped ones in full: \(q.now().fraction)")
        q.add(2)
        XCTAssertTrue(near(q.now().fraction, 0.875))
        q.plan([.saving, .charges], [1, 1])
        XCTAssertTrue(near(q.now().fraction, 0.875), "a new plan starts where the bar is")
        q.step(.saving, 2, .items); q.add(1)
        XCTAssertTrue(near(q.now().fraction, 0.875 + 0.125 * 0.25), "and splits only what is left")
        q.step(.matching, 4, .items)
        XCTAssertTrue(near(q.now().fraction, 0.875 + 0.125 * 0.5) && q.now().step == .matching, "a step the plan doesn't list next ends the one before; the bar holds")
        q.step(.charges, 2, .items)
        XCTAssertTrue(near(q.now().fraction, 0.875 + 0.125 * 0.5), "the next planned step carries on from there")

        let none = RestoreProgress.none
        none.plan([.rides], [1]); none.step(.rides, 5, .items); none.add(3); none.finish()
        n = none.now()
        XCTAssertTrue(n.step == .idle && n.fraction == 0 && n.done == 0 && !none.planned, "none reports nothing")
        XCTAssertTrue(RestoreProgress.cost(.rides, 0) == 0 && RestoreProgress.cost(.rides, 1) == 1
                      && RestoreProgress.cost(.matching, 10_000_000) == 2 * RestoreProgress.cost(.rides, 10_000_000), "weights as Android's")
    }

    /// Several threads add while the screen reads: every item counts once, and the bar never goes back.
    func testThreadsAddingWhileTheScreenReads() {
        let p = RestoreProgress()
        p.plan([.rides, .charges], [1, 1])
        p.step(.rides, 80_000, .items)
        final class Flag: @unchecked Sendable { let lock = NSLock(); var on = true, backwards = false }
        let flag = Flag()
        let reader = Thread {
            var last = 0.0
            while true {
                flag.lock.lock(); let on = flag.on; flag.lock.unlock()
                guard on else { break }
                let f = p.now().fraction
                if f < last { flag.lock.lock(); flag.backwards = true; flag.lock.unlock() }
                last = f
            }
        }
        reader.start()
        DispatchQueue.concurrentPerform(iterations: 8) { _ in for _ in 0..<10_000 { p.add(1) } }
        XCTAssertEqual(p.now().done, 80_000, "every item once")
        p.step(.charges, 3, .items); p.add(3)
        flag.lock.lock(); flag.on = false; flag.lock.unlock()
        while !reader.isFinished { usleep(1000) }
        XCTAssertFalse(flag.backwards, "the bar never went back while threads added")
        XCTAssertTrue(near(p.now().fraction, 1.0) && p.now().done == 3)
    }

    /// The bytes that pass through the counting source and sink, each once; none wraps nothing.
    func testCounting() throws {
        let p = RestoreProgress()
        p.step(.unpacking, 100, .bytes)
        let source = p.counting(ByteSource(bytes: [UInt8](repeating: 1, count: 40)))
        _ = try source.readUpTo(13)
        XCTAssertEqual(p.now().done, 13)
        _ = try source.readUpTo(100)
        XCTAssertEqual(p.now().done, 40, "to the end, every byte once")
        p.step(.unpacking, 100, .bytes)
        let memory = MemorySink()
        let sink = CountingSink.wrap(memory, p)
        try sink.write([1, 2, 3]); try sink.write([UInt8](repeating: 0, count: 10))
        XCTAssertTrue(p.now().done == 13 && memory.bytes.count == 13, "bytes written count, and all reach the file")
        XCTAssertTrue(CountingSink.wrap(memory, .none) === memory, "nothing follows: the sink itself")
    }

    /// The screen's rules (BackupActivity.tick), on a scripted clock.
    func testTheScreensReading() {
        let p = RestoreProgress()
        var bar = RestoreBar()
        bar.tick(p.now(), at: 0)
        XCTAssertTrue(bar.words == nil && bar.count == nil && !bar.moving && bar.fraction == 0, "nothing yet")
        bar.tick(p.now(), at: 700)
        XCTAssertTrue(bar.moving, "no step with a total for 0.6 s: the bar moves on its own")
        p.plan([.unpacking, .rides], [1, 1])
        p.step(.unpacking, 1000, .bytes); p.add(250)
        bar.tick(p.now(), at: 800)
        XCTAssertEqual(bar.words, .unpacking); XCTAssertEqual(bar.wordsSerial, 1)
        XCTAssertEqual(bar.count, RestoreBar.Count(done: 250, total: 1000, bytes: true))
        XCTAssertTrue(!bar.moving && near(bar.fraction, 0.125), "a total: the bar shows how far")
        p.step(.rides, 4, .items); p.add(1)
        bar.tick(p.now(), at: 1500)
        XCTAssertEqual(bar.words, .unpacking, "new words wait 1.5 s after the last")
        XCTAssertEqual(bar.count, RestoreBar.Count(done: 250, total: 1000, bytes: true), "a count shows only under its own words")
        XCTAssertTrue(near(bar.fraction, 0.625), "the bar itself moves on")
        bar.tick(p.now(), at: 2300)
        XCTAssertEqual(bar.words, .rides); XCTAssertEqual(bar.wordsSerial, 2)
        XCTAssertEqual(bar.count, RestoreBar.Count(done: 1, total: 4, bytes: false))
        p.step(.history, 0, .uncounted)
        bar.tick(p.now(), at: 2400)
        XCTAssertEqual(bar.words, .rides, "too soon for new words")
        bar.tick(p.now(), at: 3000)
        XCTAssertTrue(bar.moving && near(bar.fraction, 1.0), "no total for 0.6 s: moving, its value held for later")
        bar.tick(p.now(), at: 3800)
        XCTAssertEqual(bar.words, .history); XCTAssertNil(bar.count, "a step without a total shows no count")
        p.step(.history, 0, .uncounted)
        bar.tick(p.now(), at: 3850)
        XCTAssertEqual(bar.wordsSerial, 3, "the same words again: nothing new to say")
        let stepped = RestoreProgress()
        stepped.plan([.saving, .saving], [1, 1])
        var b = RestoreBar()
        stepped.step(.saving, 2, .items); b.tick(stepped.now(), at: 0)
        stepped.step(.saving, 0, .uncounted); b.tick(stepped.now(), at: 100)
        XCTAssertTrue(b.words == .saving && b.wordsSerial == 1 && b.count == nil, "Saving, then Saving without a count: at once, said once")
        // The words: Android's step names, the categories' own names.
        XCTAssertNil(RestoreBar.words(.idle))
        XCTAssertEqual(RestoreBar.words(.rides), BackupScreenText.label("rides"))
        XCTAssertEqual(RestoreBar.words(.history), BackupScreenText.label("history"))
        XCTAssertEqual(RestoreBar.words(.unpacking), TextCatalog.string("backup_step_unpacking"))
        XCTAssertEqual(RestoreBar.count(RestoreBar.Count(done: 1042, total: 15600, bytes: false), locale: Locale(identifier: "en_US"), size: { "\($0)" }),
                       "1,042 of 15,600")
        XCTAssertEqual(RestoreBar.count(RestoreBar.Count(done: 240, total: 651, bytes: true), locale: Locale(identifier: "en_US"), size: { "\($0) MB" }),
                       "240 MB of 651 MB")
    }

    // MARK: - same results, faster

    /// The text check without a string per character reports what the old reading did, for the same first problem,
    /// on every kind of text a staged ride file may hold.
    func testTheTextCheckAgreesWithTheOldReading() throws {
        let journal = RideArchive.journalHeader + "\n", phone = RideArchive.phoneHeader + "\n", motion = RideArchive.motionHeader + "\n"
        let start = "1,START,2026-02-02T12:00:00.000Z,1,2,,a0000000-0000-4000-8000-00000000000a,,\"Ride, \"\"quoted\"\" é😀\",,,,,POSITIVE_IS_DRAW,\n"
        var cases: [(String, [UInt8], Bool, Bool)] = [
            ("journal", Array((journal + start + "1,STOP,x,3,4,,,,,,,,,,\n").utf8), true, false),
            ("crlf", Array((journal + start).replacingOccurrences(of: "\n", with: "\r\n").utf8), true, false),
            ("cut", Array((journal + start + "1,STOP,x,3").utf8), true, false),
            ("open quote", Array((journal + "1,\"never closed\n").utf8), true, false),
            ("header", Array(("schema_version,event\n" + start).utf8), true, false),
            ("empty", [], true, false),
            ("long", Array((journal + "1," + String(repeating: "x", count: 70_000) + "\n").utf8), true, false),
            ("phone", Array((phone + "START,1,2,pocket\nGPS,1,2,40.1,-111.2,3.5,4,5,6,7\nSTOP,3,4\n").utf8), false, false),
            ("phone bad", Array((phone + "GPS,1,2,north\n").utf8), false, false),
            ("phone long", Array((phone + "GPS," + String(repeating: "1", count: 5000) + "\n").utf8), false, false),
            ("motion", Array((motion + "5,0.1,0.2,9.8,0.01,0.02,0.03,0.1,0.2,9.7,0.1,0.2,0.3,0.9,3\n").utf8), false, true),
            ("motion short", Array((motion + "5,0.1\n").utf8), false, true),
            ("emoji in phone", Array((phone + "START,1,2,😀\n").utf8), false, false),
        ]
        for bad: [UInt8] in [[0xff], [0xc3], [0xe2, 0x82], [0xed, 0xa0, 0x80], [0xf4, 0x90, 0x80, 0x80], [0xc0, 0x80]] {
            cases.append(("malformed \(bad)", Array(journal.utf8) + Array("1,x".utf8) + bad + Array(",y\n".utf8), true, false))
            cases.append(("malformed at the end \(bad)", Array((journal + start).utf8) + bad, true, false))
        }
        var random = Random(seed: 209)
        let alphabet = Array("ab,\"\n\r 09é€😀".unicodeScalars)
        for round in 0..<40 {
            var text = round % 2 == 0 ? journal : phone
            for _ in 0..<(round * 37) { text.unicodeScalars.append(alphabet[random.next() % alphabet.count]) }
            cases.append(("random \(round)", Array(text.utf8), round % 2 == 0, false))
        }
        var problems = Set<String>()
        for (label, bytes, scooter, motion) in cases {
            let file = scratch.appendingPathComponent("text-\(problems.count)-\(UUID().uuidString).csv")
            try Data(bytes).write(to: file)
            let old = outcome { try OldTextCheck.validate(file, scooter: scooter, motion: motion) }
            let new = outcome { try RideArchive.validateText(file, scooter: scooter, motion: motion) }
            XCTAssertEqual(new, old, label)
            problems.insert(old)
        }
        XCTAssertGreaterThan(problems.count, 5, "the cases reach many different outcomes: \(problems)")
    }
    func outcome(_ body: () throws -> Void) -> String {
        do { try body(); return "ok" } catch let e as BackupError { return "\(e.key ?? "") \(e.english)" } catch { return "\(error)" }
    }
    struct Random { var state: UInt64; init(seed: UInt64) { state = seed }; mutating func next() -> Int { state = state &* 6364136223846793005 &+ 1442695040888963407; return Int(state >> 33) } }

    /// The byte-level replay a restore's checks use gives what inspectJournal gives, for every kind of journal: quotes,
    /// CRLF, a RENAME after STOP, unfinished, empty, missing, a record too long, and text that isn't UTF-8 (replayed the
    /// usual way).
    func testTheStagedReplayAgreesWithInspectJournal() throws {
        let header = RideArchive.journalHeader + "\n"
        let start = "1,START,2026-02-02T12:00:00.000Z,1770000000000,100,,a0000000-0000-4000-8000-00000000000a,,\"Ride, \"\"one\"\" é😀\",,,,,POSITIVE_IS_DRAW,time_zone=GMT\n"
        let frame = "1,BEGIN,x,1770000001000,1100,1,,90,,,,,,,\n1,SENSOR,x,1770000001000,1100,1,speed_kmh,12.5,12.5 km/h,,114,600,500,,\n1,COMMIT,x,1770000001000,1100,1,,90,,,,,,,\n"
        let stop = "1,STOP,2026-02-02T12:30:00.000Z,1770000002000,2100,,,,,,,,,,\n"
        let rename = "1,RENAME,x,1770000003000,3100,,,,\"New, name\",,,,,,\n"
        let whole = header + start + frame + stop
        var cases: [(String, [UInt8]?)] = [
            ("whole", Array(whole.utf8)), ("crlf", Array(whole.replacingOccurrences(of: "\n", with: "\r\n").utf8)),
            ("renamed after stop", Array((whole + rename).utf8)), ("unfinished", Array((header + start + frame).utf8)),
            ("cut", Array(String(whole.dropLast(5)).utf8)), ("empty", []), ("missing", nil),
            ("late start", Array((header + "2,NOTE,,0,0,,,,,,,,,,\n2,NOTE,,0,0,,,,,,,,,,\n2,NOTE,,0,0,,,,,,,,,,\n" + start + frame + stop).utf8)),
            ("too long", Array((header + start + "1,SENSOR,\"" + String(repeating: "é", count: 70_000) + "\"\n" + stop).utf8)),
            ("quoted newline", Array((header + start + "1,NOTE,x,1,2,,,,\"two\nlines\",,,,,,\n" + frame + stop).utf8)),
        ]
        for bad: [UInt8] in [[0xff], [0xc3], [0xed, 0xa0, 0x80], [0xf0, 0x9f]] {
            cases.append(("not UTF-8 \(bad)", Array((header + start).utf8) + Array("1,SENSOR,x,1,2,1,k,".utf8) + bad + Array(",1,,,,,,\n".utf8) + Array(stop.utf8)))
            cases.append(("not UTF-8 in the scooter \(bad)", Array((header + "1,START,x,1,2,,a").utf8) + bad + Array(",,,,,,,POSITIVE_IS_DRAW,\n".utf8) + Array(stop.utf8)))
        }
        for (label, bytes) in cases {
            let file = scratch.appendingPathComponent("c0000000-0000-4000-8000-0000000000\(String(format: "%02x", cases.firstIndex { $0.0 == label }!)).csv")
            if let bytes { try Data(bytes).write(to: file) }
            let old = outcome { _ = try RideArchive.inspectJournal(file) }, new = outcome { _ = try RideArchive.inspectStaged(file) }
            XCTAssertEqual(new, old, label)
            if let a = try? RideArchive.inspectJournal(file) { XCTAssertEqual(String(describing: try RideArchive.inspectStaged(file)), String(describing: a), label) }
        }
        XCTAssertEqual(try RideArchive.inspectStaged(scratch.appendingPathComponent("c0000000-0000-4000-8000-000000000000.csv")).scooterId, "a0000000-0000-4000-8000-00000000000a")
    }

    /// A ride this phone has is compared by the digest its journal would have once written for another scooter (#1042 r1
    /// F03): for every kind of journal staging accepts, that digest is the written journal's (one with no START is
    /// refused by both). A rewrite says it can be undone only when writing it back for the journal's own scooter gives
    /// its bytes again. Journals staging refuses (unfinished, cut, not a journal) never reach either.
    func testTheRewritesDigestIsTheWrittenJournals() throws {
        let own = "a0000000-0000-4000-8000-00000000000a", other = "C0000000-0000-4000-8000-00000000000C"
        let header = RideArchive.journalHeader + "\n"
        let start = "1,START,2026-02-02T12:00:00.000Z,1770000000000,100,,\(own),,\"Ride, \"\"one\"\" é😀\",,,,,POSITIVE_IS_DRAW,time_zone=GMT\n"
        let frame = "1,BEGIN,x,1770000001000,1100,1,,90,,,,,,,\n1,SENSOR,x,1770000001000,1100,1,speed_kmh,12.5,12.5 km/h,,114,600,500,,\n1,COMMIT,x,1770000001000,1100,1,,90,,,,,,,\n"
        let stop = "1,STOP,2026-02-02T12:30:00.000Z,1770000002000,2100,,,,,,,,,,\n"
        let whole = header + start + frame + stop
        let cases: [(String, [UInt8], Bool)] = [
            ("as Volt writes it", Array(whole.utf8), true),
            ("crlf", Array(whole.replacingOccurrences(of: "\n", with: "\r\n").utf8), false),
            ("a field quoted that needn't be", Array(whole.replacingOccurrences(of: ",speed_kmh,", with: ",\"speed_kmh\",").utf8), false),
            ("no line feed at the end", Array(whole.dropLast().utf8), false),
            ("unfinished", Array((header + start + frame).utf8), false),
            ("late start", Array((header + "2,NOTE,,0,0,,,,,,,,,,\n" + start + frame + stop).utf8), true),
            ("not UTF-8", Array((header + start).utf8) + Array("1,SENSOR,x,1,2,1,k,".utf8) + [0xff] + Array(",1,,,,,,\n".utf8) + Array(stop.utf8), false),
            ("no start", Array((header + frame + stop).utf8), false),
            ("not a journal", Array("not a journal\n".utf8), false),
        ]
        for (index, (label, bytes, reversible)) in cases.enumerated() {
            let file = scratch.appendingPathComponent(String(format: "d0000000-0000-4000-8000-0000000000%02x.csv", index))
            let copy = scratch.appendingPathComponent(String(format: "e0000000-0000-4000-8000-0000000000%02x.csv", index))
            try Data(bytes).write(to: file)
            if label == "no line feed at the end" || label == "unfinished" || label == "not a journal" {
                XCTAssertThrowsError(try RideArchive.inspectStaged(file), "\(label): staging lists it as unreadable")
                continue
            }
            var said = false
            let written = outcome { said = try RideArchive.reassignJournal(from: file, into: copy, other, reversibleTo: own) }
            var digest: (Int64, [UInt8])?
            let worked = outcome { digest = try RideArchive.reassignedDigest(file, other) }
            XCTAssertEqual(worked, written, label)
            guard written == "ok", let digest else { continue }
            let (size, hash) = try RideArchive.digest(copy)
            XCTAssertEqual(digest.0, size, label); XCTAssertEqual(digest.1, hash, label)
            XCTAssertEqual(said, reversible, label)
            XCTAssertFalse(try RideArchive.reassignJournal(from: file, into: scratch.appendingPathComponent("spare.csv"), other, reversibleTo: other), "\(label): its START names another scooter")
            try RideArchive.reassignJournal(copy, own)
            if said { XCTAssertEqual(try Data(contentsOf: copy), Data(bytes), "\(label): written back, its own bytes") }
        }
    }

    /// Checked side by side, staged rides are listed exactly as one at a time listed them: a cut journal, a phone file
    /// that isn't UTF-8 and an unfinished ride among them, three rounds.
    func testSideBySideChecksListWhatOneAtATimeDid() throws {
        let variant = (BackupPlannerParityTests.golden["variants"] as! [[String: Any]])[0]
        let (store, prepared) = try BackupPlannerParityTests.phone(variant, "side-by-side", scratch: scratch)
        let files = prepared.data.appendingPathComponent("files")
        let template = try Data(contentsOf: files.appendingPathComponent(prepared.rides[0].path))
        let text = String(decoding: template, as: UTF8.self)
        for i in 0..<24 {
            let id = String(format: "%08x-0000-4000-8000-%012x", 0x70000000 + i, i)
            var body = text
            if i % 7 == 3 { body = String(body.dropLast(9)) }                                        // cut
            if i % 7 == 5 { body = body.components(separatedBy: "\n").filter { !$0.contains(",STOP,") }.joined(separator: "\n") }  // unfinished
            try Data(body.utf8).write(to: files.appendingPathComponent("rides/\(id).csv"))
            if i % 5 == 1 { try Data(Array((RideArchive.phoneHeader + "\nSTART,1,2,").utf8) + [0xff, 0x0a]).write(to: files.appendingPathComponent("phone-rides/\(id)-phone.csv")) }
        }
        var table = OrderedMap<BackupSource>()
        for s in prepared.sources { table.put(s.id, s) }
        let names = BackupFiles.sortedNames(files.appendingPathComponent("rides"))
        let expected = names.map { BackupArchive.checkRide(files, id: String($0.dropLast(4)), name: $0) }
        XCTAssertTrue(expected.contains { !$0.readable } && expected.contains { $0.readable }, "both kinds among them")
        for round in 0..<3 {
            let again = try BackupArchive.finish(store, prepared.kind, prepared.directory, prepared.data, prepared.createdAtMs, prepared.complete,
                                                 prepared.categories.keys, prepared.preferences, table, prepared.fileCount, prepared.totalBytes)
            XCTAssertEqual(again.rides, expected, "round \(round)")
            XCTAssertEqual(again.orphans, prepared.orphans, "round \(round)")
        }
    }

    // MARK: - each wait's steps

    func trail(_ progress: RestoreProgress) -> [[Int64]] { progress.trail ?? [] }
    func following(_ size: Int64 = -1) -> RestoreProgress {
        let p = RestoreProgress()
        p.sourceBytes = size
        p.trail = []
        return p
    }
    func steps(_ trail: [[Int64]]) -> [Step] { trail.map { Step(rawValue: Int($0[0]))! } }

    /// Opening an Android backup (every scooter ID in lower case) on the iPhone's stores: decrypting by the file's bytes,
    /// unpacking by the bytes it lists, each ride and charge checked once, the history, then each ride's journal written
    /// for the iPhone's spelling; the bar full at the end.
    func testOpeningAFileReportsItsSteps() throws {
        try skipWithoutBackupCrypto()
        let json = try Parity.load("backup-v1.json")
        let file = scratch.appendingPathComponent("complete.voltbackup")
        let entry = (json["files"] as! [[String: Any]]).first { ($0["name"] as! String) == "complete.voltbackup" && ($0["versionCode"] as! Int) == 36 }!
        try Data(base64Encoded: entry["base64"] as! String)!.write(to: file)
        let suite = "volt-restore-progress-" + UUID().uuidString
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)!
        let storage = try AppBackupStorage(root: scratch.appendingPathComponent("phone"), defaults: defaults,
                                           scooters: SavedScooterStore(storage: UserDefaultsScooterListStorage(defaults: defaults)),
                                           secrets: InMemorySecretBackend(), versionCode: 36, history: FixtureHistoryDatabase(), layouts: FixtureLayoutReader())
        let p = following()
        let prepared = try AppBackup.stage(storage, file: file, password: json["password"] as! String, progress: p)
        let size = BackupArchive.size(file)
        let fraction = p.now().fraction
        p.finish()
        let t = trail(p)
        XCTAssertEqual(steps(t), [.idle, .unpacking, .unpacking, .rides, .charges, .history, .matching, .history], "\(t)")
        XCTAssertEqual(t[1], [Int64(Step.unpacking.rawValue), size, size, 2], "decrypting reads the whole file, counted by its size, not shown")
        XCTAssertEqual(t[2], [Int64(Step.unpacking.rawValue), prepared.totalBytes, prepared.totalBytes, 1], "unpacking writes every listed byte")
        XCTAssertEqual(Array(t[3][0...2]), [Int64(Step.rides.rawValue), 3, 3], "each ride checked once")
        XCTAssertEqual(Array(t[4][0...2]), [Int64(Step.charges.rawValue), 2, 2], "each charge once")
        XCTAssertEqual(Array(t[6][0...2]), [Int64(Step.matching.rawValue), 3, 3], "each ride written once for the iPhone's spelling")
        XCTAssertTrue(prepared.rides.allSatisfy { UUID(uuidString: $0.profile)?.uuidString == $0.profile }, "every ride under the iPhone's spelling")
        XCTAssertGreaterThan(fraction, 0.8, "the bar past every counted step while the history, last and without a count, is checked")
        XCTAssertTrue(storage.progress === RestoreProgress.none, "the storage follows nothing once the call is over")
        try BackupArchive.discard(storage, prepared)
    }

    /// A merge review onto this phone's scooter, then its restore: the review matches each moved ride and charge, then
    /// compares; the restore checks again (matching nothing: each journal names its scooter already), merges the
    /// history, makes its safety copy and saves.
    func testReviewAndRestoreReportTheirSteps() throws {
        let variant = (BackupPlannerParityTests.golden["variants"] as! [[String: Any]])[0]
        let request = (variant["requests"] as! [[String: Any]])[0]
        let (store, prepared) = try BackupPlannerParityTests.phone(variant, "review-steps", scratch: scratch)
        var chosen = OrderedMap<String>()
        for (k, v) in (request["used"] as! [String: String]).sorted(by: { $0.key < $1.key }) { chosen.put(k, v) }
        let review = following()
        store.progress = review
        let plan = try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen)
        review.finish()
        let moved = prepared.rides.filter { $0.profile == RestoreSpeedRulesTests.A }.count + prepared.charges.filter { $0.profile == RestoreSpeedRulesTests.A }.count
        XCTAssertEqual(steps(trail(review)), [.idle, .matching, .rides, .charges])
        XCTAssertEqual(Array(trail(review)[1][0...2]), [Int64(Step.matching.rawValue), Int64(moved), Int64(moved)], "each moved journal once")
        XCTAssertEqual(Array(trail(review)[2][1...2]), [Int64(prepared.rides.count), Int64(prepared.rides.count)], "each ride compared once")
        let restore = following()
        store.progress = restore
        try BackupTransaction.apply(store, plan, planner: VoltBackupPlanner())
        restore.finish()
        store.progress = .none
        let s = steps(trail(restore))
        XCTAssertEqual(s.first, .idle)
        XCTAssertEqual(Array(s.dropFirst()), (plan.history ? [.matching, .rides, .charges, .history, .safetyCopy, .saving, .saving] : [.matching, .rides, .charges, .safetyCopy, .saving, .saving]), "\(trail(restore))")
        let saving = trail(restore).filter { $0[0] == Int64(Step.saving.rawValue) }
        XCTAssertEqual(Array(saving[0][1...2]), [Int64(plan.additions.count), Int64(plan.additions.count)], "each added file counted once")
        XCTAssertEqual(saving[1][2], 0, "the last writes have no count")
        XCTAssertEqual(try store.state(), map(request["after"]), "the restore ends as Java's")
    }

    /// A merge that moves nothing: the Rides step (its words and count) starts before this phone's own rides are read, so
    /// that read never runs under no words (#1042 r1 F02). Shown where the read stops: this phone's rides can't be listed.
    func testThisPhonesRidesAreReadUnderTheRidesStep() throws {
        let variant = (BackupPlannerParityTests.golden["variants"] as! [[String: Any]])[0]
        let (store, prepared) = try BackupPlannerParityTests.phone(variant, "read-under-rides", scratch: scratch)
        var chosen = OrderedMap<String>()
        chosen.put(RestoreSpeedRulesTests.A, BackupArchive.SKIP); chosen.put(RestoreSpeedRulesTests.B, RestoreSpeedRulesTests.B)
        let rides = store.files.appendingPathComponent("rides")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: rides.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: rides.path) }
        guard (try? FileManager.default.contentsOfDirectory(atPath: rides.path)) == nil else { throw XCTSkip("this user reads any folder (root): no way to stop the read") }
        let review = following()
        store.progress = review
        defer { store.progress = .none }
        XCTAssertThrowsError(try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen)) {
            XCTAssertEqual(($0 as? BackupError)?.key, "backup_engine_saved_recordings_cannot_read")
        }
        let now = review.now()
        XCTAssertEqual(now.step, .rides, "the read runs under the Rides step's words")
        XCTAssertEqual(now.total, Int64(prepared.rides.count), "with its count")
        XCTAssertEqual(now.done, 0)
    }

    /// A file whose scooter table names no scooter (each one forgotten on Android, its rides kept) whose rides name one in
    /// Android's spelling: opening it writes them for the iPhone's under Matching, and the bar has room for that, so it
    /// isn't full while they're written (#1042 r1 F01).
    func testRidesOfAForgottenScooterGiveMatchingItsShare() throws {
        try skipWithoutBackupCrypto()
        let source = scratch.appendingPathComponent("source")
        _ = try RestoreTimingProbe.fill(source, rides: 3, mb: 0.7)
        var prefs = RestoreTimingProbe.prefs()
        prefs.put("profiles", OrderedMap())
        let file = scratch.appendingPathComponent("forgotten.voltbackup"), password = "forgotten scooter"
        let sink = try FileSink(creating: file)
        try BackupArchive.write(sink, password: password, categories: BackupArchive.CATEGORIES, preferences: prefs,
                                sources: BackupSourceFiles(files: source.appendingPathComponent("files"), database: source.appendingPathComponent("history.db")), versionCode: 36)
        try sink.close()
        let suite = "volt-restore-progress-" + UUID().uuidString
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)!
        let storage = try AppBackupStorage(root: scratch.appendingPathComponent("phone"), defaults: defaults,
                                           scooters: SavedScooterStore(storage: UserDefaultsScooterListStorage(defaults: defaults)),
                                           secrets: InMemorySecretBackend(), versionCode: 36, history: FixtureHistoryDatabase(), layouts: FixtureLayoutReader())
        let p = following()
        p.starts = []
        let prepared = try AppBackup.stage(storage, file: file, password: password, progress: p)
        XCTAssertTrue(prepared.sources.isEmpty || prepared.sources.allSatisfy { $0.name == "Saved scooter" }, "no scooter in the file's table")
        XCTAssertTrue(prepared.rides.allSatisfy { UUID(uuidString: $0.profile)?.uuidString == $0.profile }, "every ride under the iPhone's spelling")
        let matching = try XCTUnwrap(p.starts?.first { $0.0 == .matching }, "the rides written under Matching")
        XCTAssertLessThan(matching.1, 0.9, "the bar has room for Matching when it starts")
        try BackupArchive.discard(storage, prepared)
    }

    /// Replace everything over this phone's own recordings: the safety copy counts every byte it copies, side by side.
    func testReplaceCountsItsSafetyCopy() throws {
        let variant = (BackupPlannerParityTests.golden["variants"] as! [[String: Any]])[0]
        let request = (variant["requests"] as! [[String: Any]])[1]
        XCTAssertEqual(request["replace"] as? Bool, true)
        let (store, prepared) = try BackupPlannerParityTests.phone(variant, "replace-steps", scratch: scratch)
        var mine: Int64 = 0
        for folder in BackupTransaction.FOLDERS { mine += Durable.size(store.files.appendingPathComponent(folder)) }
        if BackupFiles.isFile(store.database) { mine += BackupArchive.size(store.database) }
        XCTAssertGreaterThan(mine, 0, "the phone has recordings of its own")
        let plan = try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil)
        let restore = following()
        store.progress = restore
        try BackupTransaction.apply(store, plan, planner: VoltBackupPlanner())
        restore.finish()
        store.progress = .none
        let copy = try XCTUnwrap(trail(restore).first { $0[0] == Int64(Step.safetyCopy.rawValue) })
        XCTAssertEqual(copy, [Int64(Step.safetyCopy.rawValue), mine, mine, 1], "every byte of the safety copy, once")
        XCTAssertEqual(try store.state(), map(request["after"]), "the restore ends as Java's")
    }
    func map(_ value: Any?) -> [String: String] { Dictionary(uniqueKeysWithValues: (value as! [[String]]).map { ($0[0], $0[1]) }) }

    // MARK: - failures part way

    /// A ride's rewrite for another scooter fails part way: the review refuses, the journal is back as the backup held
    /// it, nothing is kept aside, a retry works, and Replace everything still installs the backup's own files.
    func testARideRewriteThatFailsLeavesTheBackupsJournal() throws {
        let variant = (BackupPlannerParityTests.golden["variants"] as! [[String: Any]])[0]
        let request = (variant["requests"] as! [[String: Any]])[0]
        let (store, prepared) = try BackupPlannerParityTests.phone(variant, "rewrite-fails", scratch: scratch)
        var chosen = OrderedMap<String>()
        for (k, v) in (request["used"] as! [String: String]).sorted(by: { $0.key < $1.key }) { chosen.put(k, v) }
        let ride = try XCTUnwrap(prepared.rides.first { $0.profile == RestoreSpeedRulesTests.A })
        let journal = prepared.data.appendingPathComponent("files/" + ride.path)
        let own = try Data(contentsOf: journal), identity = try Durable.identity(journal)
        // The rewrite's temporary file can't be made: a folder stands where it goes.
        let blocker = prepared.directory.appendingPathComponent(BackupArchive.ORIGINALS + "/" + ride.path + ".mapping")
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        XCTAssertThrowsError(try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen))
        XCTAssertEqual(try Data(contentsOf: journal), own, "the journal as the backup held it")
        XCTAssertEqual(try Durable.identity(journal), identity, "the very file, moved back")
        XCTAssertFalse(FileManager.default.fileExists(atPath: prepared.directory.appendingPathComponent(BackupArchive.ORIGINALS + "/" + ride.path).path), "nothing kept aside")
        try? FileManager.default.removeItem(at: blocker)
        let plan = try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: false, chosen: chosen)
        XCTAssertEqual(try BackupArchive.current(journal, false), RestoreSpeedRulesTests.C, "a retry works")
        XCTAssertTrue(plan.additions.contains(ride.path))
        let replace = try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil)
        XCTAssertEqual(try Data(contentsOf: journal), own, "Replace everything: the backup's own journal back")
        try BackupTransaction.apply(store, replace, planner: VoltBackupPlanner())
        XCTAssertEqual(try Data(contentsOf: store.files.appendingPathComponent(ride.path)), own, "and installed as it was")
    }

    /// Mapped to this phone's scooter, back to the backup's own, mapped again: its own bytes, then byte for byte the
    /// first rewrite.
    func testRemappedBackAndForth() throws {
        let variant = (BackupPlannerParityTests.golden["variants"] as! [[String: Any]])[0]
        let (store, prepared) = try BackupPlannerParityTests.phone(variant, "back-and-forth", scratch: scratch)
        // Spare (B): this phone lacks it, so its rides can go onto C (with Fold's, as Java's cases do) or come with Spare.
        let source = RestoreSpeedRulesTests.B, all = BackupArchive.CATEGORIES
        XCTAssertTrue(try BackupArchive.destinations(store, prepared, all).contains { $0.source == source && $0.addable })
        let ride = try XCTUnwrap(prepared.rides.first { $0.profile == source })
        let journal = prepared.data.appendingPathComponent("files/" + ride.path)
        let own = try Data(contentsOf: journal)
        func choose(_ target: String) -> OrderedMap<String> {
            var m = OrderedMap<String>()
            m.put(RestoreSpeedRulesTests.A, RestoreSpeedRulesTests.C); m.put(source, target)
            return m
        }
        let toC = choose(RestoreSpeedRulesTests.C), home = choose(source)
        _ = try BackupArchive.plan(store, prepared, all, replace: false, chosen: toC)
        let first = try Data(contentsOf: journal)
        XCTAssertNotEqual(first, own)
        _ = try BackupArchive.plan(store, prepared, all, replace: false, chosen: home)
        XCTAssertEqual(try Data(contentsOf: journal), own, "back on its own scooter: its own bytes")
        _ = try BackupArchive.plan(store, prepared, all, replace: false, chosen: toC)
        XCTAssertEqual(try Data(contentsOf: journal), first, "mapped again: byte for byte the first rewrite")
    }

    /// The safety copy fails part way while its copies run side by side: nothing on the phone changed, no restore
    /// record is left, and a retry restores.
    func testASafetyCopyThatFailsChangesNothing() throws {
        let variant = (BackupPlannerParityTests.golden["variants"] as! [[String: Any]])[0]
        let request = (variant["requests"] as! [[String: Any]])[1]
        let (store, prepared) = try BackupPlannerParityTests.phone(variant, "copy-fails", scratch: scratch)
        let before = try store.state()
        let plan = try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil)
        // One of this phone's own rides can't be read.
        let rides = store.files.appendingPathComponent("rides")
        let name = try XCTUnwrap(try FileManager.default.contentsOfDirectory(atPath: rides.path).sorted().first)
        let locked = rides.appendingPathComponent(name)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: locked.path) }
        guard (try? Data(contentsOf: locked)) == nil else { throw XCTSkip("this user reads any file (root): no way to make a copy fail") }
        XCTAssertThrowsError(try BackupTransaction.apply(store, plan, planner: VoltBackupPlanner()))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: locked.path)
        XCTAssertEqual(try store.state(), before, "nothing on the phone changed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.work.appendingPathComponent("transaction").path), "no restore record left")
        try BackupTransaction.apply(store, try BackupArchive.plan(store, prepared, BackupArchive.CATEGORIES, replace: true, chosen: nil), planner: VoltBackupPlanner())
        XCTAssertEqual(try store.state(), map(request["after"]), "a retry restores, as Java's")
    }

    /// The side-by-side workers: every task runs, the first failure comes back once all have stopped, and a failure
    /// skips the tasks not started yet.
    func testWorkersWaitForEveryTask() throws {
        final class Count: @unchecked Sendable { let lock = NSLock(); var n = 0; func add() { lock.lock(); n += 1; lock.unlock() } }
        let ran = Count()
        try RestoreWorkers.with { w in for _ in 0..<200 { w.run { usleep(100); ran.add() } } }
        XCTAssertEqual(ran.n, 200)
        let started = Count(), finished = Count()
        XCTAssertThrowsError(try RestoreWorkers.with { w in
            for i in 0..<400 { w.run { started.add(); usleep(200); if i == 5 { throw BackupError.io("failed") }; finished.add() } }
        }) { XCTAssertEqual(($0 as? BackupError)?.english, "failed") }
        XCTAssertLessThan(started.n, 400, "tasks after a failure never start")
        XCTAssertEqual(finished.n, started.n - 1, "every started task finished before the failure came back")
    }
}

/// RideArchive.validateText as it read before 2.0.9 (a string per character), kept to show the new one agrees.
enum OldTextCheck {
    static func validate(_ file: URL, scooter: Bool, motion: Bool) throws {
        guard BackupFiles.isFile(file) else { throw BackupError("backup_engine_unexpected_recording_file") }
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64) ?? 0
        guard size <= RideArchive.MAX_FILE_BYTES else { throw BackupError("backup_engine_ride_file_too_large") }
        let source = try ByteSource(file: file)
        var decoder = StrictUTF8()
        var first: [UInt16] = [], phoneRecord: [UInt16] = []
        var count = 0, header = true, quoted = false, afterQuote = false, rows: Int64 = 0
        let limit = scooter ? 65536 : 4096
        var failure: BackupError?
        func take(_ c: UInt16) throws {
            count += 1
            if count > limit { throw BackupError("backup_engine_ride_record_too_large") }
            if header { first.append(c) } else if !scooter { phoneRecord.append(c) }
            if scooter && c == 0x22 {
                if quoted { quoted = false; afterQuote = true } else if afterQuote { quoted = true; afterQuote = false } else { quoted = true }
            } else {
                afterQuote = false
                if c == 0x0a && !quoted {
                    rows += 1; count = 0
                    if header {
                        header = false
                        let prefix = scooter ? RideArchive.journalHeader : motion ? RideArchive.motionHeader : RideArchive.phoneHeader
                        guard JavaText.trim(String(decoding: first, as: UTF16.self)) == prefix else { throw BackupError("backup_engine_unsupported_ride_journal_format") }
                    } else if !scooter {
                        try RideArchive.validatePhoneRecord(JavaText.trim(String(decoding: phoneRecord, as: UTF16.self)), motion: motion)
                        phoneRecord.removeAll(keepingCapacity: true)
                    }
                }
            }
        }
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 65536, alignment: 1)
        defer { buffer.deallocate() }
        while true {
            let n = try source.read(buffer)
            if n == 0 { break }
            for b in UnsafeRawBufferPointer(rebasing: buffer[0..<n]) {
                let ok = decoder.feed(b) { scalar in
                    guard failure == nil else { return }
                    do { for unit in String(scalar).utf16 { try take(unit) } } catch { failure = error as? BackupError }
                }
                if !ok { throw BackupError(java: "MalformedInputException", "Input length = 1") }
                if let failure { throw failure }
            }
        }
        if !decoder.idle { throw BackupError(java: "MalformedInputException", "Input length = 1") }
        if header || count != 0 || quoted || rows < 1 { throw BackupError("backup_engine_incomplete_ride_record_was") }
    }
}
