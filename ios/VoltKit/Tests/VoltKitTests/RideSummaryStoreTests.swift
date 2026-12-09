// The saved ride summaries (RideSummaryStore, RideLibrary's use of it) against ios/Parity/rides-summary-v1.json
// (tests/ParityExportRideSummary.java) and the cases of tests/RideSummaryStoreTest.java. Every value here comes from
// + - * / and comparisons, so summaries are compared bit for bit (RecorderParity.mismatches) and previews through their
// exact encoding.
import Foundation
import XCTest
@testable import VoltKit

final class RideSummaryStoreTests: XCTestCase {
    private static var golden: [String: Any]?
    private func json() throws -> [String: Any] {
        if let golden = Self.golden { return golden }
        let loaded = try Parity.load("rides-summary-v1.json")
        Self.golden = loaded
        return loaded
    }
    private func rides() throws -> [[String: Any]] { try json()["rides"] as! [[String: Any]] }
    /// Two summaries as text (String(reflecting:)), without the warning codes when either is from the saved index (nil:
    /// unknown), as Java's RideSummaryStoreTest skips them (#992); RideWarningCodesTests covers withWarningCodes' replay.
    private func comparable(_ a: RideStore.Summary, _ b: RideStore.Summary) -> (String, String) {
        guard a.warningCodes == nil || b.warningCodes == nil else { return (String(reflecting: a), String(reflecting: b)) }
        func text(_ s: RideStore.Summary) -> String {
            let kept = Mirror(reflecting: s).children.filter { !($0.label ?? "").hasPrefix("warningCodes") }
            return kept.map { ($0.label ?? "") + ": " + String(reflecting: $0.value) }.joined(separator: ", ")
        }
        return (text(a), text(b))
    }

    private func folder(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("volt-summary-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    /// A Java ride's journal in `rides`, with Java's length and modified time; with `entry`, Java's saved entry in `index`.
    private func plant(_ ride: [String: Any], rides: URL, index: URL?, entry: Bool = true) throws -> URL {
        let id = ride["id"] as! String
        let journal = rides.appendingPathComponent(id + ".csv")
        try Data((ride["journal"] as! String).utf8).write(to: journal)
        XCTAssertTrue(RideFileTime.setModified(journal, (ride["modified"] as! NSNumber).int64Value))
        let key = try XCTUnwrap(RideFileTime.of(journal))
        XCTAssertEqual(key.length, (ride["length"] as! NSNumber).int64Value, "length \(id)")
        XCTAssertEqual(key.modified, (ride["modified"] as! NSNumber).int64Value, "the iPhone keeps the modified time to the millisecond")
        if let index, entry {
            try FileManager.default.createDirectory(at: index, withIntermediateDirectories: true)
            let url = index.appendingPathComponent(id + ".sum")
            try Data(base64Encoded: ride["entry"] as! String)!.write(to: url)
            // Java's bytes, under the iPhone's own analysis version (IPHONE_ANALYSIS_REVISION folded in): the layout is
            // the same; only the version the iPhone accepts differs.
            try patchInt(url, at: 8, RideSummaryStore.writtenVersion)
        }
        return journal
    }
    private func hex(_ value: Any?) -> [UInt8] { Hex.bytes(value as! String)! }

    // ---------------------------------------------------------------- the versions

    /// Fails when Android's ANALYSIS_VERSION, FORMAT or preview size moves and the Swift value doesn't (re-export the
    /// golden file with tests/parity-export.sh, port the change, then bump here).
    func testSameVersionsAsAndroid() throws {
        let j = try json()
        XCTAssertEqual((j["analysisVersion"] as! NSNumber).int32Value, RideSummaryStore.ANALYSIS_VERSION, "Android's ANALYSIS_VERSION")
        XCTAssertEqual((j["format_number"] as! NSNumber).int32Value, RideSummaryStore.FORMAT, "Android's FORMAT")
        XCTAssertEqual(j["previewPoints"] as? Int, RideStore.maxTrendPoints)
        XCTAssertEqual(j["previewCap"] as? Int, RideLibrary.previewCap)
        for ride in try rides() {
            let entry = [UInt8](Data(base64Encoded: ride["entry"] as! String)!)
            var r = JavaDataInput(entry)
            XCTAssertEqual(try r.int(), RideSummaryStore.MAGIC)
            XCTAssertEqual(try r.int(), RideSummaryStore.FORMAT)
            XCTAssertEqual(try r.int(), RideSummaryStore.ANALYSIS_VERSION)
            XCTAssertEqual(try r.int(), Int32(RideStore.maxTrendPoints))
        }
    }

    // ---------------------------------------------------------------- Java wrote it, Swift reads it

    /// #969 (RideReadingsTest.temperatureFromTheSavedIndex): the saved index's preview keeps no temperatures, so
    /// trendWithTemperatures replays a ride that recorded some, once per launch; trend() never replays for them.
    func testTemperaturesFromTheSavedIndexReplayOnce() throws {
        var replayed = 0
        for ride in try rides() where ride["served"] as! Bool {
            let id = ride["id"] as! String, kind = ride["kind"] as! String
            let ridesDir = try folder("temp-rides"), index = try folder("temp-index")
            _ = try plant(ride, rides: ridesDir, index: index)
            let library = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"), summaryDirectory: index)
            let recorded = try XCTUnwrap(library.get(id)).maximumTemperatureC != nil
            let preview = try library.trend(id)
            XCTAssertFalse(RideChartData.anyTemperature(preview), "\(kind): the index's preview has none")
            XCTAssertEqual(library.replays, 0, kind)
            let warm = try library.trendWithTemperatures(id)
            XCTAssertEqual(library.replays, recorded ? 1 : 0, "\(kind): a replay only for a ride that recorded temperatures")
            XCTAssertEqual(RideChartData.anyTemperature(warm), recorded, kind)
            XCTAssertEqual(warm.count, preview.count, "\(kind): the same 600-point preview, with temperatures")
            XCTAssertEqual(warm.map(\.wallMs), preview.map(\.wallMs), kind)
            _ = try library.trendWithTemperatures(id)
            XCTAssertEqual(library.replays, recorded ? 1 : 0, "\(kind): once per launch; the replay's preview stays in memory")
            XCTAssertEqual(RideChartData.anyTemperature(try library.trend(id)), recorded, "\(kind): trend() serves the replayed preview")
            XCTAssertEqual(library.replays, recorded ? 1 : 0, kind)
            if recorded { replayed += 1 }
        }
        XCTAssertGreaterThan(replayed, 0, "at least one Java ride recorded temperatures")
    }

    func testJavaEntriesReadInSwiftWithoutAReplay() throws {
        var served = 0
        for ride in try rides() {
            let id = ride["id"] as! String, kind = ride["kind"] as! String
            let ridesDir = try folder("java-rides"), index = try folder("java-index")
            let journal = try plant(ride, rides: ridesDir, index: index)
            let expect = ride["expect"] as! [String: Any]
            if ride["served"] as! Bool {
                let library = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"), summaryDirectory: index)
                XCTAssertEqual(library.replays, 0, "\(kind): a finished journal isn't replayed at open")
                let summary = try XCTUnwrap(library.get(id))
                XCTAssertEqual(RecorderParity.mismatches(summary, expect), [], kind)
                let preview = try library.trend(id)
                XCTAssertEqual(library.replays, 0, "\(kind): the summary and the preview come from Java's entry")
                XCTAssertEqual(preview.count, ride["previewSize"] as? Int, kind)
                XCTAssertEqual(RideStore.encodePoints(preview), hex(ride["preview"]), "\(kind): Java's preview points")
                // The decoded state re-encodes to Java's bytes.
                let state = try XCTUnwrap(RideStore.decodeState(hex(ride["state"]), expectedId: id))
                XCTAssertEqual(try RideStore.encodeState(state), hex(ride["state"]), kind)
                served += 1
            } else {
                // Unfinished: Java's entry was re-keyed to this journal, and it must still never be served.
                let direct = RideSummaryStore(directory: index)
                let key = try XCTUnwrap(RideFileTime.of(journal))
                XCTAssertNotNil(direct.readState(id, key.length, key.modified), "the planted entry matches the unfinished journal")
                XCTAssertNil(RideJournal.finishedStop(journal), "the journal doesn't end finished")
                let library = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"), summaryDirectory: index)
                XCTAssertEqual(library.activeId, id, "it is recovered as the recording")
                let summary = try XCTUnwrap(library.get(id))
                XCTAssertTrue(summary.active && summary.recovered)
                XCTAssertEqual(RecorderParity.mismatches(summary, expect), [], "the recovered recording, not the saved summary")
                // Through the library's own path too: the saved-entry read is refused for a journal that isn't finished.
                try library.stop(wallMs: summary.endWallMs + 1000, monoMs: summary.startMonotonicMs + summary.elapsedMs + 1000)
                library.flushIndex()
                let again = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"), summaryDirectory: index)
                let after = try XCTUnwrap(again.get(id))
                XCTAssertEqual(again.replays, 0, "the re-finished ride was saved again when it stopped")
                let replay = try XCTUnwrap(RideJournal.replay(file: journal, id: id))
                let (afterText, replayText) = comparable(after, RideStore.Summary(replay))
                XCTAssertEqual(afterText, replayText)
            }
        }
        XCTAssertEqual(served, 4)
    }

    // ---------------------------------------------------------------- Swift wrote it

    func testSwiftWritesJavasBytes() throws {
        var identicalDeflate = 0, identicalFiles = 0, served = 0
        for ride in try rides() where ride["served"] as! Bool {
            let id = ride["id"] as! String, kind = ride["kind"] as! String
            let ridesDir = try folder("swift-rides"), index = try folder("swift-index")
            let journal = try plant(ride, rides: ridesDir, index: nil)
            let parsed = try XCTUnwrap(RideJournal.replay(file: journal, id: id))
            XCTAssertEqual(try RideStore.encodeState(parsed), hex(ride["state"]), "\(kind): the state before compression is Java's")
            let preview = RideStore.encodePoints(RideLibrary.trendPoints(parsed, RideStore.maxTrendPoints))
            XCTAssertEqual(preview, hex(ride["preview"]), "\(kind): the preview before compression is Java's")
            // Swift's entry, through the library's save.
            let library = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"), summaryDirectory: index)
            _ = try library.get(id)
            library.flushIndex()
            let written = try [UInt8](Data(contentsOf: index.appendingPathComponent(id + ".sum")))
            var java = [UInt8](Data(base64Encoded: ride["entry"] as! String)!)
            // The header's analysis version is the iPhone's own (IPHONE_ANALYSIS_REVISION folded in); the rest is Java's.
            var version = JavaDataOutput(); version.int(RideSummaryStore.writtenVersion)
            java.replaceSubrange(8..<12, with: version.bytes)
            if RideSummaryStore.deflate(preview) == hex(ride["deflatedPreview"]) { identicalDeflate += 1 }
            if written == java { identicalFiles += 1 }
            // Whatever the compressed bytes, Swift's entry reads back to the same values.
            let cold = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"), summaryDirectory: index)
            let summary = try XCTUnwrap(cold.get(id))
            XCTAssertEqual(RecorderParity.mismatches(summary, ride["expect"] as! [String: Any]), [], kind)
            XCTAssertEqual(RideStore.encodePoints(try cold.trend(id)), hex(ride["preview"]), kind)
            XCTAssertEqual(cold.replays, 0, kind)
            // And Java's inflater-equivalent reads Swift's compressed preview.
            XCTAssertEqual(RideSummaryStore.inflate(RideSummaryStore.deflate(preview)!), preview)
            served += 1
        }
        print("RideSummaryStoreTests: compressed previews identical to Java's: \(identicalDeflate)/\(served); whole entry files identical: \(identicalFiles)/\(served)")
        XCTAssertEqual(identicalFiles, identicalDeflate, "the files differ only where the compressed preview does")
    }

    // ---------------------------------------------------------------- a hit equals a replay

    func testHitEqualsReplayForEveryFixture() throws {
        for ride in try rides() where ride["served"] as! Bool {
            let id = ride["id"] as! String, kind = ride["kind"] as! String
            let ridesDir = try folder("hit"), index = try folder("hit-index")
            try plant(ride, rides: ridesDir, index: nil)
            let plain = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"))
            let replayed = try XCTUnwrap(plain.get(id)), replayedPreview = try plain.trend(id)
            XCTAssertGreaterThan(plain.replays, 0)
            // Swift's own entry, then a cold library that reads it.
            let saver = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"), summaryDirectory: index)
            _ = try saver.get(id); saver.flushIndex()
            let cold = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"), summaryDirectory: index)
            let hit = try XCTUnwrap(cold.get(id)), hitPreview = try cold.trend(id)
            XCTAssertEqual(cold.replays, 0, kind)
            let (hitText, replayedText) = comparable(hit, replayed)
            XCTAssertEqual(hitText, replayedText, kind)
            // The saved index keeps no temperatures (its layout is Android's): the same points otherwise (#969).
            XCTAssertFalse(RideChartData.anyTemperature(hitPreview), kind)
            XCTAssertEqual(hitPreview, replayedPreview.map { p -> RideStore.Point in var q = p; q.temperatureC = nil; return q }, kind)
            XCTAssertEqual(try cold.list().map(\.id), [id])
        }
    }

    // ---------------------------------------------------------------- RideSummaryStoreTest's cases

    private static let wall: Int64 = 1_791_806_400_000, day: Int64 = 86_400_000
    private static let ids: [String] = (1...4).map { String(format: "00000000-0000-4000-8000-%012d", $0) }

    func testKeyAndVersionMismatchesMiss() throws {
        let dir = try folder("version"), id = Self.ids[3]
        let v1 = RideSummaryStore(directory: dir, previewPoints: 600, analysisVersion: 1)
        v1.write(id, 10, 20) { ([1, 2, 3], [4]) }
        v1.flush()
        XCTAssertEqual(v1.readState(id, 10, 20), [1, 2, 3], "an entry reads back under its own key")
        XCTAssertNil(v1.readState(id, 11, 20), "another length misses")
        XCTAssertNil(v1.readState(id, 10, 21), "another modified time misses")
        XCTAssertNil(v1.readState(Self.ids[0], 10, 20), "another ride id misses")
        XCTAssertNil(RideSummaryStore(directory: dir, previewPoints: 600, analysisVersion: 2).readState(id, 10, 20), "a version bump misses")
        XCTAssertNil(RideSummaryStore(directory: dir, previewPoints: 300, analysisVersion: 1).readState(id, 10, 20), "another preview size misses")
        XCTAssertEqual(RideSummaryStore.inflate(try XCTUnwrap(v1.readPreview(id, 10, 20))), [4], "the preview reads back")

        // Through the library: a journal whose modified time moved, one that grew with its old time kept, and an entry
        // from another analysis version each replay once and are saved again.
        let ridesDir = try folder("rides"), index = try folder("index")
        let recorded = try record(ridesDir, index: index, count: 4, samples: 120)
        let touched = ridesDir.appendingPathComponent(recorded[0] + ".csv")
        let stamp0 = try XCTUnwrap(RideFileTime.of(touched)).modified
        XCTAssertTrue(RideFileTime.setModified(touched, stamp0 + 7000))
        let longer = ridesDir.appendingPathComponent(recorded[1] + ".csv")
        let stamp1 = try XCTUnwrap(RideFileTime.of(longer)).modified
        let handle = try FileHandle(forWritingTo: longer)
        try handle.seekToEnd(); try handle.write(contentsOf: Data("1,RENAME,x,0,0,,,,,,,,,,Grown\n".utf8)); try handle.close()
        XCTAssertTrue(RideFileTime.setModified(longer, stamp1))
        try patchInt(index.appendingPathComponent(recorded[2] + ".sum"), at: 8, RideSummaryStore.writtenVersion + 1)
        let cold = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"), summaryDirectory: index)
        XCTAssertEqual(try cold.list().count, 4)
        XCTAssertEqual(cold.replays, 3, "a changed modified time, a changed length and another version each replay once")
        XCTAssertEqual(try cold.get(recorded[1])?.label, "Grown", "the grown journal's new row shows, never the stale entry")
        cold.flushIndex()
        let again = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"), summaryDirectory: index)
        XCTAssertEqual(try again.list().count, 4)
        XCTAssertEqual(again.replays, 0, "the misses were saved again")
    }

    /// #895 r1: an entry written at Android's bare version (the iPhone's old combined value, before its own revision)
    /// misses and is rebuilt from the journal once; ANALYSIS_VERSION itself stays Android's.
    func testAnEntryFromBeforeTheIphoneRevisionIsRebuilt() throws {
        XCTAssertEqual(RideSummaryStore.writtenVersion, RideSummaryStore.ANALYSIS_VERSION * 100 + RideSummaryStore.IPHONE_ANALYSIS_REVISION)
        XCTAssertGreaterThan(RideSummaryStore.IPHONE_ANALYSIS_REVISION, 0)
        let ridesDir = try folder("rides"), index = try folder("index")
        let recorded = try record(ridesDir, index: index, count: 2, samples: 60)
        try patchInt(index.appendingPathComponent(recorded[0] + ".sum"), at: 8, RideSummaryStore.ANALYSIS_VERSION)
        let cold = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"), summaryDirectory: index)
        XCTAssertEqual(try cold.list().count, 2)
        XCTAssertEqual(cold.replays, 1, "the old-version entry replays; the current one is served")
        cold.flushIndex()
        var r = JavaDataInput([UInt8](try Data(contentsOf: index.appendingPathComponent(recorded[0] + ".sum"))))
        _ = try r.int(); _ = try r.int()
        XCTAssertEqual(try r.int(), RideSummaryStore.writtenVersion, "saved again at the iPhone's version")
        let again = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"), summaryDirectory: index)
        XCTAssertEqual(try again.list().count, 2)
        XCTAssertEqual(again.replays, 0)
    }

    func testDamagedEntriesMissAndAreRebuilt() throws {
        let ridesDir = try folder("rides"), index = try folder("index")
        let ids = try record(ridesDir, index: index, count: 8, samples: 700)
        let file = { (i: Int) in index.appendingPathComponent(ids[i] + ".sum") }
        // A damaged header (the magic), a damaged checksum (a flipped byte in the state), a cut-short file, an empty
        // one, a foreign one, a section size over its cap, a negative one, and a cut inside the preview.
        try flip(file(0), at: 1)
        try flip(file(1), at: 90)
        try truncate(file(2), to: 40)
        try Data().write(to: file(3))
        try Data("not a summary at all".utf8).write(to: file(4))
        let stateAt = try stateSizeOffset(file(5), id: ids[5])
        try patchInt(file(5), at: stateAt, Int32(RideSummaryStore.MAX_STATE_BYTES + 1))
        try patchInt(file(6), at: stateAt, -1)
        let cut = try XCTUnwrap(RideFileTime.of(file(7))).length
        try truncate(file(7), to: cut - 50)
        for i in 0..<7 {
            let key = try XCTUnwrap(RideFileTime.of(ridesDir.appendingPathComponent(ids[i] + ".csv")))
            XCTAssertNil(RideSummaryStore(directory: index).readState(ids[i], key.length, key.modified), "damaged entry \(i) misses")
        }
        let cold = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"), summaryDirectory: index)
        XCTAssertEqual(try cold.list().count, 8, "damaged entries never throw")
        XCTAssertEqual(cold.replays, 7, "each damaged summary replays once; the cut preview's summary still reads")
        let preview = try cold.trend(ids[7])
        XCTAssertEqual(cold.replays, 8, "a cut preview replays")
        let plain = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"))
        XCTAssertEqual(preview, try plain.trend(ids[7]), "rebuilt preview")
        cold.flushIndex()
        let rebuilt = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"), summaryDirectory: index)
        for id in ids {
            let (rebuiltText, plainText) = comparable(try XCTUnwrap(rebuilt.get(id)), try XCTUnwrap(plain.get(id)))
            XCTAssertEqual(rebuiltText, plainText)
            XCTAssertEqual(try rebuilt.trend(id), try plain.trend(id))
        }
        XCTAssertEqual(rebuilt.replays, 0, "every damaged entry was replaced by a whole one")
    }

    func testOverLongFilesAsJava() throws {
        // A section size over the cap is refused before anything is set aside (above). Bytes after the preview are not
        // read at all: Java's readState and readPreview stop after their section, so an entry with a tail still serves.
        let ridesDir = try folder("rides"), index = try folder("index")
        let id = try record(ridesDir, index: index, count: 1, samples: 60)[0]
        let url = index.appendingPathComponent(id + ".sum")
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd(); try handle.write(contentsOf: Data(repeating: 0xab, count: 4096)); try handle.close()
        let cold = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"), summaryDirectory: index)
        XCTAssertNotNil(try cold.get(id)); XCTAssertFalse(try cold.trend(id).isEmpty)
        XCTAssertEqual(cold.replays, 0, "as Java: trailing bytes after both checked sections don't make a miss")
        // Inside a section, extra bytes are damage: decodeState and decodePoints refuse trailing bytes.
        let state = try XCTUnwrap(RideSummaryStore(directory: index).readState(id, RideFileTime.of(ridesDir.appendingPathComponent(id + ".csv"))!.length,
                                                                                RideFileTime.of(ridesDir.appendingPathComponent(id + ".csv"))!.modified))
        XCTAssertThrowsError(try RideStore.decodeState(state + [0], expectedId: id))
        XCTAssertThrowsError(try RideStore.decodeState(Array(state.dropLast()), expectedId: id))
        XCTAssertNil(try RideStore.decodeState(state, expectedId: Self.ids[1]), "another ride's state")
        XCTAssertThrowsError(try RideStore.decodePoints(RideStore.encodePoints([]) + [0]))
        var big = JavaDataOutput(); big.int(601)
        XCTAssertThrowsError(try RideStore.decodePoints(big.bytes), "over 600 points is refused before anything is set aside")
        var negative = JavaDataOutput(); negative.int(-1)
        XCTAssertThrowsError(try RideStore.decodePoints(negative.bytes))
    }

    // ---------------------------------------------------------------- delete, Undo, rename, prune, the journal gone

    func testDeleteUndoRenameAndPrune() throws {
        let ridesDir = try folder("rides"), index = try folder("index"), held = try folder("held")
        let library = try RideLibrary(directory: ridesDir, heldDirectory: held, summaryDirectory: index, makeId: counter())
        let kept = try ride(library, "Kept", Self.wall, 60), deleted = try ride(library, "Deleted", Self.wall + Self.day, 60)
        let vanished = try ride(library, "Removed elsewhere", Self.wall + 2 * Self.day, 60)
        library.flushIndex()
        for id in [kept, deleted, vanished] { XCTAssertTrue(exists(index, id), "a finished ride is saved when it stops") }
        XCTAssertTrue(try library.delete(deleted)); library.flushIndex()
        XCTAssertFalse(exists(index, deleted), "deleting a ride deletes its saved summary")
        // The cache is never the record: a journal removed elsewhere is gone, whatever its entry says.
        try FileManager.default.removeItem(at: ridesDir.appendingPathComponent(vanished + ".csv"))
        XCTAssertNil(try library.get(vanished)); XCTAssertEqual(try library.trend(vanished), [])
        XCTAssertNil(try RideLibrary(directory: ridesDir, heldDirectory: held, summaryDirectory: index).get(vanished))
        // Rename: the journal grows, so the entry misses, and the replay saves it again.
        try library.rename(id: kept, name: "Renamed")
        let renamed = try RideLibrary(directory: ridesDir, heldDirectory: held, summaryDirectory: index)
        XCTAssertEqual(try renamed.get(kept)?.label, "Renamed"); XCTAssertEqual(renamed.replays, 1)
        renamed.flushIndex()
        let after = try RideLibrary(directory: ridesDir, heldDirectory: held, summaryDirectory: index)
        XCTAssertEqual(try after.get(kept)?.label, "Renamed"); XCTAssertEqual(after.replays, 0)
        // Each store opened here queued its own prune at its open; let it run now, not during the Undo below.
        after.flushIndex()
        // A short ride held for Undo: its entry goes with it, and Undo saves it again.
        let short = try library.start(scooterId: "UT5", label: "Too short", wallMs: Self.wall + 5 * Self.day, monoMs: 0)
        try library.sample(wallMs: Self.wall + 5 * Self.day, monoMs: 0, readings: readings(0, 0, 0))
        try library.stop(wallMs: Self.wall + 5 * Self.day + 2000, monoMs: 2000, discardShort: true)
        XCTAssertTrue(library.lastStopDiscarded); library.flushIndex()
        XCTAssertFalse(exists(index, short), "a discarded ride has no saved summary")
        XCTAssertTrue(library.restoreHeld(short)); library.flushIndex()
        XCTAssertTrue(exists(index, short), "Undo saves it again, as a kept ride")
        let undone = try RideLibrary(directory: ridesDir, heldDirectory: held, summaryDirectory: index)
        XCTAssertEqual(try undone.get(short)?.label, "Too short"); XCTAssertEqual(undone.replays, 0)
        // Prune at open: entries without a journal and leftover temporary files go.
        try Data([1]).write(to: index.appendingPathComponent(UUID().uuidString.lowercased() + ".sum"))
        try Data([2]).write(to: index.appendingPathComponent(kept + ".1f.sum.tmp"))
        let pruned = try RideLibrary(directory: ridesDir, heldDirectory: held, summaryDirectory: index)
        pruned.flushIndex()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: index.path).sorted(), [kept + ".sum", short + ".sum"].sorted())
        // Prune deletes only its own regular files (a deliberate difference from Java, which deletes any file there):
        // a stray file, a non-empty folder, a folder named like an entry and a link to a journal all survive an open.
        let fm = FileManager.default
        try Data([3]).write(to: index.appendingPathComponent("notes.txt"))
        let nested = index.appendingPathComponent("rides"); try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data([4]).write(to: nested.appendingPathComponent(kept + ".csv"))
        let lookalike = index.appendingPathComponent(UUID().uuidString.lowercased() + ".sum")
        try fm.createDirectory(at: lookalike, withIntermediateDirectories: true)
        try Data([5]).write(to: lookalike.appendingPathComponent("inside.csv"))
        let tmpFolder = index.appendingPathComponent("x.sum.tmp"); try fm.createDirectory(at: tmpFolder, withIntermediateDirectories: true)
        try Data([6]).write(to: tmpFolder.appendingPathComponent("inside"))
        let link = index.appendingPathComponent(UUID().uuidString.lowercased() + ".sum")
        try fm.createSymbolicLink(at: link, withDestinationURL: ridesDir.appendingPathComponent(kept + ".csv"))
        let strayed = try RideLibrary(directory: ridesDir, heldDirectory: held, summaryDirectory: index)
        strayed.flushIndex()
        XCTAssertTrue(fm.fileExists(atPath: index.appendingPathComponent("notes.txt").path), "a stray file survives")
        XCTAssertTrue(fm.fileExists(atPath: nested.appendingPathComponent(kept + ".csv").path), "a non-empty folder survives")
        XCTAssertTrue(fm.fileExists(atPath: lookalike.appendingPathComponent("inside.csv").path), "a folder named *.sum survives")
        XCTAssertTrue(fm.fileExists(atPath: tmpFolder.appendingPathComponent("inside").path), "a folder named *.sum.tmp survives")
        XCTAssertNotNil(try? fm.destinationOfSymbolicLink(atPath: link.path), "a link is not followed or removed")
        XCTAssertTrue(fm.fileExists(atPath: ridesDir.appendingPathComponent(kept + ".csv").path), "the journal is untouched")
        XCTAssertEqual(try strayed.list().count, 2)
        for junk in ["notes.txt", "rides", lookalike.lastPathComponent, "x.sum.tmp", link.lastPathComponent] {
            try fm.removeItem(at: index.appendingPathComponent(junk))
        }
        // An index path that is a file only costs replays; a missing one is created on the first save.
        let blocked = try folder("blocked").appendingPathComponent("rides-index")
        try Data([0]).write(to: blocked)
        let unusable = try RideLibrary(directory: ridesDir, heldDirectory: held, summaryDirectory: blocked)
        XCTAssertEqual(try unusable.list().count, 2); unusable.flushIndex()
        let missing = try folder("absent").appendingPathComponent("rides-index")
        let fresh = try RideLibrary(directory: ridesDir, heldDirectory: held, summaryDirectory: missing)
        _ = try fresh.list(); fresh.flushIndex()
        XCTAssertTrue(exists(missing, kept))
    }

    func testARecordingNeverGetsAnEntry() throws {
        let ridesDir = try folder("rides"), index = try folder("index")
        let library = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"), summaryDirectory: index, makeId: counter())
        let id = try library.start(scooterId: "UT5", label: "Live", wallMs: Self.wall, monoMs: 0)
        for i in 0..<30 { try library.sample(wallMs: Self.wall + Int64(i) * 1000, monoMs: Int64(i) * 1000, readings: readings(Int64(i) * 1000, 20, Double(i) * 0.005)) }
        _ = try library.get(id); _ = try library.trend(id); _ = try library.list()
        library.flushIndex()
        XCTAssertFalse(exists(index, id), "only a finished journal is saved")
        try library.stop(wallMs: Self.wall + 30_000, monoMs: 30_000); library.flushIndex()
        XCTAssertTrue(exists(index, id), "saved once it stops")
    }

    // ---------------------------------------------------------------- two writers

    func testTwoWritersLeaveOneWholeEntry() throws {
        let ridesDir = try folder("rides"), index = try folder("index")
        let id = try record(ridesDir, index: nil, count: 1, samples: 300)[0]
        let url = ridesDir.appendingPathComponent(id + ".csv")
        let key = try XCTUnwrap(RideFileTime.of(url))
        let parsed = try XCTUnwrap(RideJournal.replay(file: url, id: id))
        let state = try RideStore.encodeState(parsed), preview = RideStore.encodePoints(RideLibrary.trendPoints(parsed, 600))
        for round in 0..<20 {
            let store = RideSummaryStore(directory: index)
            if round > 0 { try FileManager.default.removeItem(at: store.file(id)) }
            DispatchQueue.concurrentPerform(iterations: 8) { _ in store.write(id, key.length, key.modified) { (state, preview) } }
            store.flush()
            XCTAssertEqual(store.readState(id, key.length, key.modified), state)
            XCTAssertEqual(store.readPreview(id, key.length, key.modified).flatMap(RideSummaryStore.inflate), preview)
        }
        // Different stores (a listing and a chart in two libraries) racing on the same ride: still one whole entry.
        try FileManager.default.removeItem(at: index.appendingPathComponent(id + ".sum"))
        let stores = (0..<4).map { _ in RideSummaryStore(directory: index) }
        DispatchQueue.concurrentPerform(iterations: 16) { i in stores[i % 4].write(id, key.length, key.modified) { (state, preview) } }
        stores.forEach { $0.flush() }
        XCTAssertEqual(stores[0].readState(id, key.length, key.modified), state)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: index.path), [id + ".sum"], "no temporary file is left")
    }

    // ---------------------------------------------------------------- speed

    func testListingSpeedSavedAgainstReplay() throws {
        let ridesDir = try folder("speed"), index = try folder("speed-index")
        // One recorded ride (300 samples, 6 readings each), copied under 199 more ids; then saved as the app saves them.
        let first = try record(ridesDir, index: nil, count: 1, samples: 300)[0]
        var ids = [first]
        for n in 2...200 {
            let id = String(format: "00000000-0000-4000-9000-%012d", n)
            try FileManager.default.copyItem(at: ridesDir.appendingPathComponent(first + ".csv"), to: ridesDir.appendingPathComponent(id + ".csv"))
            ids.append(id)
        }
        let saver = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"), summaryDirectory: index)
        _ = try saver.list(); saver.flushIndex()
        let byReplay = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"))
        var start = DispatchTime.now().uptimeNanoseconds
        let replayed = try byReplay.list()
        let replayMs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        start = DispatchTime.now().uptimeNanoseconds
        let saved = try RideLibrary(directory: ridesDir, heldDirectory: try folder("held"), summaryDirectory: index)
        let listed = try saved.list()
        let savedMs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        XCTAssertEqual(listed.count, 200); XCTAssertEqual(saved.replays, 0)
        XCTAssertEqual(listed.map(\.id), replayed.map(\.id))
        XCTAssertEqual(Set(ids), Set(listed.map(\.id)))
        print(String(format: "RideSummaryStoreTests: listing 200 rides (300 samples each): saved entries %.1f ms, replay %.1f ms", savedMs, replayMs))
        XCTAssertLessThan(savedMs, replayMs)
    }

    // ---------------------------------------------------------------- helpers

    private func counter() -> () -> String { RecorderParity.ids() }
    private func readings(_ mono: Int64, _ speed: Double, _ odo: Double) -> [(key: String, reading: RideJournal.Reading?)] {
        [("voltage_v", RideJournal.Reading(number: 50 + Double(mono % 7000) / 1000, text: "V", unit: "V", sourceCmd: 0x72, updatedMonoMs: mono)),
         ("current_a", RideJournal.Reading(number: 3, text: "A", unit: "A", sourceCmd: 0x72, updatedMonoMs: mono)),
         ("speed_kmh", RideJournal.Reading(number: speed, updatedMonoMs: mono)),
         ("odometer_km", RideJournal.Reading(number: odo, updatedMonoMs: mono)),
         ("battery_percent", RideJournal.Reading(number: 80, updatedMonoMs: mono))]
    }
    @discardableResult
    private func ride(_ library: RideLibrary, _ label: String, _ wall: Int64, _ samples: Int) throws -> String {
        let id = try library.start(scooterId: "UT5", label: label, wallMs: wall, monoMs: 0)
        for i in 0..<samples {
            try library.sample(wallMs: wall + Int64(i) * 1000, monoMs: Int64(i) * 1000, readings: readings(Int64(i) * 1000, 18 + Double(i % 5), Double(i) * 0.005))
        }
        try library.stop(wallMs: wall + Int64(samples) * 1000, monoMs: Int64(samples) * 1000)
        return id
    }
    /// `count` finished rides recorded through a library (saving to `index`), their saves flushed.
    private func record(_ rides: URL, index: URL?, count: Int, samples: Int) throws -> [String] {
        let library = try RideLibrary(directory: rides, heldDirectory: try folder("held"), summaryDirectory: index, makeId: counter())
        let ids = try (0..<count).map { try ride(library, "Ride \($0)", Self.wall + Int64($0) * Self.day, samples) }
        library.flushIndex()
        if let index { for id in ids { XCTAssertTrue(exists(index, id)) } }
        return ids
    }
    /// The cause of a miss seen once under load (#721's Mac check): a second store over the same folder (opened before a
    /// ride was restored) ran its open's prune after the restore's save, with the journal list of its open, and removed
    /// the restored ride's new entry. Forced here without timing: the first store's queue is held while the other saves.
    func testALatePruneKeepsAnEntryWhoseJournalIsThere() throws {
        let ridesDir = try folder("rides"), index = try folder("index")
        let early = RideSummaryStore(directory: index)
        let release = DispatchSemaphore(value: 0)
        early.submit { release.wait() }
        early.prune([], journalDirectory: ridesDir)          // the list at its open: no journals yet
        // Meanwhile a ride is saved (as an Undo's restore does) by the library over the same folders.
        let library = try RideLibrary(directory: ridesDir, summaryDirectory: index, makeId: counter())
        let id = try ride(library, "Restored", Self.wall, 60)
        library.flushIndex()
        XCTAssertTrue(exists(index, id))
        release.signal(); early.flush()
        XCTAssertTrue(exists(index, id), "the late prune leaves the entry of a journal that is there")
        let reopened = try RideLibrary(directory: ridesDir, summaryDirectory: index)
        XCTAssertNotNil(try reopened.get(id)); XCTAssertEqual(reopened.replays, 0, "served from the entry, no replay")
        reopened.flushIndex()
        // A journal that really is gone still loses its entry.
        try FileManager.default.removeItem(at: ridesDir.appendingPathComponent(id + ".csv"))
        let later = RideSummaryStore(directory: index)
        later.prune([], journalDirectory: ridesDir); later.flush()
        XCTAssertFalse(exists(index, id))
    }

    private func exists(_ index: URL, _ id: String) -> Bool { FileManager.default.fileExists(atPath: index.appendingPathComponent(id + ".sum").path) }
    private func patchInt(_ url: URL, at offset: Int, _ value: Int32) throws {
        var bytes = try [UInt8](Data(contentsOf: url))
        var out = JavaDataOutput(); out.int(value)
        bytes.replaceSubrange(offset..<offset + 4, with: out.bytes)
        try Data(bytes).write(to: url)
    }
    private func flip(_ url: URL, at offset: Int) throws {
        var bytes = try [UInt8](Data(contentsOf: url)); bytes[offset] ^= 0x40; try Data(bytes).write(to: url)
    }
    private func truncate(_ url: URL, to length: Int64) throws {
        let bytes = try Data(contentsOf: url); try bytes.prefix(Int(length)).write(to: url)
    }
    /// Where the state section's size sits: after the four ints, the id and the two longs.
    private func stateSizeOffset(_ url: URL, id: String) throws -> Int { 16 + 2 + id.utf8.count + 16 }
}
