// RideExportEverythingTest's lifecycle and one-hour cases, ported (the shape, round-trip, numbers and choice cases are
// the byte goldens in RideExportParityTests): each export writes into a staging folder of its own, removing one
// leaves the other whole, a failed write leaves nothing, a day-old lost folder is swept by the next export and a
// recent one kept, only staging folders are touched; an hour at Volt's rates is written streamed, smaller than its
// recordings, with every frame and motion sample. Synthetic data.
import Foundation
import XCTest
@testable import VoltKit

final class RideExportFilesTests: XCTestCase {
    private var root: URL!
    private var cache: URL { root.appendingPathComponent("cache", isDirectory: true) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-export-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    }
    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func stagings() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: cache.path)) ?? []).filter { RideExportFiles.isStaging(cache.appendingPathComponent($0)) }.sorted()
    }

    /// A short ride with a phone recording: its id, the library, the phone files.
    private func ride(seconds: Int = 30) throws -> (String, RideLibrary, URL, URL) {
        let library = try RideLibrary(directory: root.appendingPathComponent("rides"))
        let wall: Int64 = 1_762_400_000_000
        let id = try library.start(scooterId: "PROFILE-1", label: "Ride", wallMs: wall, monoMs: 1000, timeZone: "America/Boise")
        var phone = "event,wall_ms,monotonic_ms,a,b,c,d,e,f,g,h,i,j\nSTART,\(wall),1000,\n"
        for i in 1...seconds {
            let mono = 1000 + Int64(i) * 1000
            try library.sample(wallMs: wall + mono, monoMs: mono, readings: [
                ("speed_kmh", RideJournal.Reading(number: 18, text: "18", unit: "", sourceCmd: 0x92, updatedMonoMs: mono)),
                ("voltage_v", RideJournal.Reading(number: 50.1, text: "50.1", unit: "", sourceCmd: 0x72, updatedMonoMs: mono))])
            phone += "GPS,\(wall + mono - 40),\(mono - 40),\(0.5 + Double(i) * 1e-5),-150.25,3.5,5.25,0.2,1500.5,4.0\n"
        }
        _ = try library.stop(wallMs: wall + Int64(seconds + 2) * 1000, monoMs: Int64(seconds + 2) * 1000)
        let raw = root.appendingPathComponent(id + "-phone.csv")
        try Data(phone.utf8).write(to: raw)
        return (id, library, try library.journal(id), raw)
    }

    private func everything(_ id: String, _ library: RideLibrary, _ journal: URL, _ raw: URL, into dir: URL) throws -> URL {
        let summary = try library.get(id)
        let track = try PhoneTrack.load(id: id, raw: raw)
        let url = dir.appendingPathComponent(RideExportFiles.fileName(.EVERYTHING_JSON, RideExportFiles.stem(id, summary)))
        try RideExportFiles.write(.EVERYTHING_JSON, rideId: id, summary: summary,
                                  sources: RideExportFiles.Sources(journal: journal, phoneRaw: raw, motion: nil), track: track,
                                  appVersion: "1.0", to: url)
        return url
    }

    func testEachExportHasItsOwnStagingFolderAndLeavesNothing() throws {
        let (id, library, journal, raw) = try ride()
        let now: Int64 = 1_792_000_000_000
        let a = try RideExportFiles.newStaging(cache, now: now), b = try RideExportFiles.newStaging(cache, now: now)
        XCTAssertNotEqual(a, b, "Two saves, two folders")
        let fileA = try everything(id, library, journal, raw, into: a), fileB = try everything(id, library, journal, raw, into: b)
        XCTAssertTrue(RideExportFiles.isStaging(a) && a.deletingLastPathComponent().standardizedFileURL == cache.standardizedFileURL)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: a.path), [fileA.lastPathComponent], "Under its saved name, alone")
        let bytes = try Data(contentsOf: fileA)
        RideExportFiles.remove(a)
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.path))
        XCTAssertEqual(try Data(contentsOf: fileB), bytes, "Removing one save leaves the other's file whole")
        RideExportFiles.remove(b)
        RideExportFiles.remove(b)
        XCTAssertEqual(stagings(), [])
        // Only staging folders: anything else in the cache is never removed.
        let other = cache.appendingPathComponent("not-ours", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        RideExportFiles.remove(other)
        RideExportFiles.removeStale(cache, now: now, all: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
        XCTAssertFalse(RideExportFiles.isStaging(nil))
    }

    func testAFailedWriteThrowsAndTheCallerLeavesNothing() throws {
        let (id, library, journal, raw) = try ride()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: journal.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.path) }
        guard !FileManager.default.isReadableFile(atPath: journal.path) else { throw XCTSkip("running as a user who reads everything") }
        let dir = try RideExportFiles.newStaging(cache, now: 1_792_000_000_000)
        XCTAssertThrowsError(try everything(id, library, journal, raw, into: dir))
        RideExportFiles.remove(dir)
        XCTAssertEqual(stagings(), [])
    }

    func testTheNextExportSweepsADayOldLostFolderAndKeepsRecentOnes() throws {
        let now: Int64 = 1_792_000_000_000
        let lost = try RideExportFiles.newStaging(cache, now: now - 1), recent = try RideExportFiles.newStaging(cache, now: now - 2)
        let old = Date(timeIntervalSince1970: Double(now - RideExportFiles.staleMs - 60_000) / 1000)
        let fresh = Date(timeIntervalSince1970: Double(now - 60_000) / 1000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: lost.path)
        try FileManager.default.setAttributes([.modificationDate: fresh], ofItemAtPath: recent.path)
        let next = try RideExportFiles.newStaging(cache, now: now)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lost.path), "a day-old lost save is swept")
        XCTAssertTrue(FileManager.default.fileExists(atPath: recent.path) && FileManager.default.fileExists(atPath: next.path))
        RideExportFiles.removeStale(cache, now: now, all: true)
        XCTAssertEqual(stagings(), [])
    }

    /// An hour at Volt's rates (1 Hz frames of 94 keys, 1 Hz GPS, pressure and telemetry, 20 Hz motion), streamed.
    func testAnHourIsSmallerThanItsRecordingsAndWhole() throws {
        let library = try RideLibrary(directory: root.appendingPathComponent("rides"))
        let wall: Int64 = 1_792_030_000_000, seconds = 3600
        let id = try library.start(scooterId: "PROFILE-1", label: "Long ride", wallMs: wall, monoMs: 1000, timeZone: "America/Boise")
        var random = SystemRandomNumberGenerator()
        var phone = "event,wall_ms,monotonic_ms,a,b,c,d,e,f,g,h,i,j\nSTART,\(wall),1000,\n"
        var motion = "monotonic_ms,raw_x_mps2,raw_y_mps2,raw_z_mps2,linear_x_mps2,linear_y_mps2,linear_z_mps2,earth_east_mps2,"
            + "earth_north_mps2,earth_up_mps2,rotation_x,rotation_y,rotation_z,rotation_w,accuracy\n"
        phone.reserveCapacity(1 << 20); motion.reserveCapacity(8 << 20)
        for i in 1...seconds {
            let mono = 1000 + Int64(i) * 1000
            var readings: [(key: String, reading: RideJournal.Reading?)] = []
            for k in 0..<94 {
                let live = k < 14
                let updated: Int64 = live ? mono - 200 : 1000 + Int64(i / 300) * 300_000
                let value: Double = live ? Double(Int.random(in: 0...100_000, using: &random)) / 1000 : Double(k)
                readings.append(("key_\(k)", RideJournal.Reading(number: value, text: live ? "" : "setting \(k)", unit: "", sourceCmd: 0x90 + k % 4,
                                                                 updatedMonoMs: updated)))
            }
            try library.sample(wallMs: wall + mono, monoMs: mono, readings: readings)
            phone += "GPS,\(wall + mono - 40),\(mono - 40),\(0.5 + Double(i) * 1e-5),\(-150.25 - Double(i) * 1e-5),3.5,5.25,0.2,1500.5,4.0\n"
            phone += "PRESSURE,\(wall + mono),\(mono - 10),851.25\nTELEMETRY,\(wall + mono),\(mono),18.0,379.0,80.0,\(mono - 200),\(mono - 200),\(mono - 200)\n"
            phone += "MOTION,\(wall + mono),\(mono),20,1.25\n"
            for k in 0..<20 {
                motion += String(mono - 1000 + Int64(k) * 50)
                for _ in 0..<13 { motion += "," + String(Float.random(in: -2...2, using: &random)) }
                motion += ",3\n"
            }
        }
        _ = try library.stop(wallMs: wall + Int64(seconds) * 1000 + 2000, monoMs: Int64(seconds) * 1000 + 2000)
        let raw = root.appendingPathComponent(id + "-phone.csv"), motionURL = root.appendingPathComponent(id + "-motion.csv")
        try Data(phone.utf8).write(to: raw); try Data(motion.utf8).write(to: motionURL)
        let journal = try library.journal(id)
        func size(_ url: URL) throws -> Int64 { Int64(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as! UInt64) }
        let rawBytes = try size(journal) + size(raw) + size(motionURL)
        let out = root.appendingPathComponent("hour.json")
        try RideExportFiles.write(.EVERYTHING_JSON, rideId: id, summary: try library.get(id),
                                  sources: RideExportFiles.Sources(journal: journal, phoneRaw: raw, motion: motionURL),
                                  track: try PhoneTrack.load(id: id, raw: raw), appVersion: "1.13.0", to: out)
        let made = try size(out)
        print("RideExportFilesTests: one hour: \(rawBytes / 1_000_000) MB of recordings -> \(made / 1_000_000) MB Everything")
        XCTAssertLessThan(Double(made), Double(rawBytes) * 0.75, "smaller than the recordings together")
        XCTAssertLessThan(made, 25_000_000, "under 25 MB for an hour")
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: out)) as! [String: Any]
        let frames = ((root["scooter"] as! [String: Any])["frames"] as! [String: Any])["rows"] as! [Any]
        let samples = ((root["phone"] as! [String: Any])["motion"] as! [String: Any])["rows"] as! [Any]
        XCTAssertEqual(frames.count, seconds)
        XCTAssertEqual(samples.count, seconds * 20)
    }

    /// Cancelled part-way, Everything stops (the page left) and says so.
    func testACancelledEverythingStops() throws {
        let (id, library, journal, raw) = try ride()
        let out = root.appendingPathComponent("cancelled.json")
        XCTAssertThrowsError(try RideExportFiles.write(.EVERYTHING_JSON, rideId: id, summary: try library.get(id),
                                                       sources: RideExportFiles.Sources(journal: journal, phoneRaw: raw, motion: nil),
                                                       track: nil, appVersion: "1.0", to: out, cancelled: { true }))
    }

    /// #729 F04: a chunk that fails to write fails the export (Java's BufferedWriter): flush() throws the first error and
    /// nothing after it is written.
    func testAFailedChunkFailsTheExport() throws {
        struct Full: Error {}
        let url = root.appendingPathComponent("out.json")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        let out = RideExportEverything.Out(handle)
        var chunks = 0
        out.writeChunk = { _, _ in chunks += 1; throw Full() }
        out.write(String(repeating: "x", count: 70_000))
        out.write(String(repeating: "y", count: 70_000))
        XCTAssertThrowsError(try out.flush()) { XCTAssertTrue($0 is Full) }
        XCTAssertEqual(chunks, 1, "nothing written after the first failure")
        XCTAssertEqual(try Data(contentsOf: url).count, 0)
    }

    /// #729 F05: a gap marker left by a kill between STOP and its removal goes at the next open when no ride is
    /// recording (rides backups refuse it); a recording's own marker stays for its recovery.
    func testAnOrphanedGapMarkerGoesAtOpen() throws {
        let dir = root.appendingPathComponent("rides", isDirectory: true)
        let marker = dir.appendingPathComponent(".recording-gap")
        let (id, _, _, _) = try ride()
        try Data((id + ",PHONE_BLUETOOTH_OFF").utf8).write(to: marker)
        _ = try RideLibrary(directory: dir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "no ride recording: the marker goes")
        let library = try RideLibrary(directory: dir)
        let active = try library.start(scooterId: "PROFILE-1", label: "Ride", wallMs: 1_762_500_000_000, monoMs: 1000)
        try library.sample(wallMs: 1_762_500_000_500, monoMs: 1500, readings: [
            ("speed_kmh", RideJournal.Reading(number: 18, text: "18", unit: "", sourceCmd: 0x92, updatedMonoMs: 1500))])
        try library.markGap(wallMs: 1_762_500_001_000, monoMs: 2000, reason: "Bluetooth disconnected", kind: "PHONE_BLUETOOTH_OFF")
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
        let reopened = try RideLibrary(directory: dir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path), "a recording keeps its marker")
        XCTAssertEqual(reopened.recoveredTail?.gapKind, "PHONE_BLUETOOTH_OFF")
        _ = active
    }
}
