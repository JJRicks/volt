// The iPhone's simulated rides (owner, Dec 9 2026: App Review sees background location without a scooter) are an
// isolated, marked record under the reserved scooter id "simulation": listed with the rest, but never counted in the
// Ride page's totals, never read into a scooter's learned range or usable energy, and never ended by the no-motion rule
// (the Parked simulation never moves while the reviewer walks). Council #1028 r1 F04, F10, F03. Synthetic rides only.
import Foundation
import XCTest
@testable import VoltKit

final class SimulatedRideIsolationTests: XCTestCase {
    private var root: URL!
    private var rides: URL { root.appendingPathComponent("rides") }
    private let day: Int64 = 86_400_000, now: Int64 = 1_800_000_000_000

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("simulated-rides-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func library() throws -> RideLibrary {
        try RideLibrary(directory: rides, heldDirectory: root.appendingPathComponent("rides-held"))
    }

    /// A ten-minute ride of `scooter` at `wall`, about 2.5 km, dropping 10 battery points.
    @discardableResult
    private func ride(_ library: RideLibrary, _ scooter: String, _ wall: Int64) throws -> String {
        let id = try library.start(scooterId: scooter, label: "Ride", wallMs: wall, monoMs: 0)
        for s in stride(from: 0, through: 600, by: 5) {
            let ms = Int64(s) * 1000
            try library.sample(wallMs: wall + ms, monoMs: ms, readings: [
                ("speed_kmh", RideJournal.Reading(number: 15, text: "15", unit: "", sourceCmd: 0x92, updatedMonoMs: ms)),
                ("odometer_km", RideJournal.Reading(number: 100 + Double(s) / 240, text: "", unit: "", sourceCmd: 0x92, updatedMonoMs: ms)),
                ("battery_percent", RideJournal.Reading(number: 80 - Double(s / 60), text: "", unit: "", sourceCmd: 0x90, updatedMonoMs: ms))])
        }
        _ = try library.stop(wallMs: wall + 600_000, monoMs: 600_000)
        return id
    }

    func testTheTotalsCountOnlyRealRides() throws {
        let lib = try library()
        let real = try ride(lib, "A", now - day)
        try ride(lib, "simulation", now - 2 * day)
        let summaries = try lib.list()
        XCTAssertEqual(summaries.count, 2, "both listed")
        let saved = RideTotals.saved(summaries)
        XCTAssertEqual(saved.count, 1, "the simulated ride is no ride of the rider's")
        XCTAssertEqual(saved.first?.startWallMs, summaries.first { $0.id == real }?.startWallMs)
    }

    func testNoEstimateEverReadsASimulatedRide() throws {
        let lib = try library()
        let sim = try ride(lib, "simulation", now - day)
        // Usable ride energy's rides.
        XCTAssertEqual(try RideLibrary.capacityRides(directory: rides, active: nil, profile: "simulation", sinceWallMs: 0).count, 0)
        // Even a ride whose summary says "simulation" handed to the estimates directly is left out.
        let summary = try XCTUnwrap(try lib.list().first { $0.id == sim })
        let input = BatteryCapacityEstimate.Ride(summary: summary, points: [])
        let capacity = BatteryCapacityEstimate.calculate(profileId: "simulation", rides: [input], advertisedWh: 600, now: now)
        XCTAssertEqual(capacity.qualifiedRides + capacity.proxyRides + capacity.rejectedRides, 0, "not even looked at")
        // Learned range.
        let found = [(sim, rides.appendingPathComponent(sim + ".csv"))]
        let learned = RideLibrary.learnedRange(journals: found, excluding: nil, profile: "simulation", now: now)
        XCTAssertEqual(learned.rides, 0)
        XCTAssertEqual(learned.olderRides, 0)
        let evidence = LearnedRangeEstimate.inspect(summary, nil)
        XCTAssertEqual(LearnedRangeEstimate.calculate(profile: "simulation", evidence: [evidence], now: now).rides, 0)
    }

    func testTheNoMotionRuleNeverEndsASimulatedRide() throws {
        func dueAfterTenStillMinutes(_ profile: String) throws -> Bool {
            let policy = try XCTUnwrap(RideAutoStopPolicy(rideId: "r", profile: profile, serial: "S"))
            var t: Int64 = 1_000
            var due = false
            while t <= 700_000 {
                policy.connected(now: t, boundProfile: profile, transportSerial: "S", transport: 1, frameMono: t, motionMono: t,
                                 speedRaw: 0, driving: 0)
                if policy.dueNoMotion(now: t) { due = true }
                t += 1_000
            }
            return due
        }
        XCTAssertTrue(try dueAfterTenStillMinutes("A"), "a real scooter standing still ten minutes ends its ride")
        XCTAssertFalse(try dueAfterTenStillMinutes("simulation"), "the Parked simulation never moves: the walk goes on")
        let policy = try XCTUnwrap(RideAutoStopPolicy(rideId: "r", profile: "simulation", serial: "S"))
        policy.connected(now: 1_000, boundProfile: "simulation", transportSerial: "S", transport: 1, frameMono: 1_000, motionMono: 1_000,
                         speedRaw: 0, driving: 0)
        XCTAssertNil(policy.nextDeadline, "no countdown to wake for")
        XCTAssertEqual(policy.nextCountdown, .NONE)
    }

    /// Council #1028 r2 F05 (P2): no backup and no .voltrides file ever holds a simulated ride or its phone files (its
    /// GPS route and motion), so neither Android nor another iPhone can restore one onto a real scooter. The real
    /// ride beside it travels as before.
    func testNoBackupOrRideFileCarriesASimulatedRideOrItsPhoneFiles() throws {
        let lib = try library()
        let real = try ride(lib, "A", now - day)
        let sim = try ride(lib, "simulation", now - 2 * day)
        let phone = try PhoneRideJournal(directory: root.appendingPathComponent("phone-rides"))
        for id in [real, sim] { try phone.start(id, wallMs: now - day, monoMs: 0); try phone.stop(id, wallMs: now - day + 600_000, monoMs: 600_000) }
        // The files a backup of the rides (or a complete one) writes: collect's list, the writer's every recording file.
        let collected = try BackupArchive.collect(BackupSourceFiles(files: root, database: nil), ["rides"]).map(\.name)
        XCTAssertTrue(collected.contains("files/rides/\(real).csv"), "\(collected)")
        XCTAssertTrue(collected.contains("files/phone-rides/\(real)-phone.csv"))
        XCTAssertFalse(collected.contains { $0.contains(sim) }, "no simulated ride nor its phone files: \(collected)")
        #if canImport(Darwin)
        // The sealed backup itself (its encryption is Apple-only: Linux checks the list above).
        let password = "a long backup password"
        let sealed = MemorySink()
        try BackupArchive.write(sealed, password: password, categories: ["rides"], preferences: BackupPrefs(),
                                sources: BackupSourceFiles(files: root, database: nil), versionCode: 1)
        let plain = MemorySink()
        try BackupContainer.decrypt(ByteSource(bytes: sealed.bytes), plain, password: password)
        let names = try zipNames(plain.bytes)
        XCTAssertTrue(names.contains("files/rides/\(real).csv"), "\(names)")
        XCTAssertTrue(names.contains("files/phone-rides/\(real)-phone.csv"))
        XCTAssertTrue(names.contains("files/phone-rides/\(real)-motion.csv"))
        XCTAssertFalse(names.contains { $0.contains(sim) }, "no simulated ride nor its phone files: \(names)")
        #endif
        // A .voltrides file.
        let rides = MemorySink()
        XCTAssertEqual(try RideArchive.write(files: root, rides, profileNames: [:]), 1, "only the real ride")
        let archived = try zipNames(rides.bytes)
        XCTAssertTrue(archived.contains("rides/\(real).csv"), "\(archived)")
        XCTAssertTrue(archived.contains("phone-rides/\(real)-phone.csv"))
        XCTAssertFalse(archived.contains { $0.contains(sim) }, "no simulated ride nor its phone files: \(archived)")
    }

    /// Council #1028 r3 F05: finding the simulated rides (Back up's counts, every restore pick, every backup) reads only
    /// each journal's head, never the whole journal. Here each journal goes on past its START with a record longer than
    /// any reader takes and a megabyte of rows: a parse of the journal (as before) refuses it and misses the simulated
    /// ride. F04 (r3): a phone holding only simulated rides has data (Replace everything isn't preselected over them),
    /// though no backup counts them.
    func testFindingSimulatedRidesReadsOnlyEachJournalsHead() throws {
        let store = try BackupRestoreStore(root.appendingPathComponent("app"))
        let lib = try RideLibrary(directory: store.files.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("held"))
        let sim = try ride(lib, "simulation", now - 2 * day)
        XCTAssertEqual(try BackupArchive.inventory(store)["rides"]?[0], 0, "a simulated ride is never counted for a backup")
        XCTAssertTrue(BackupArchive.hasData(store), "but it is this phone's data")
        let real = try ride(lib, "A", now - day)
        let long = "1,NOTE," + String(repeating: "x", count: 70_000) + "\n"
        let tail = Data((long + String(repeating: "1,GAP,,0,0,,,,,,,,,,\n", count: 50_000)).utf8)
        for id in [sim, real] {
            var journal = try Data(contentsOf: try lib.journal(id))
            journal.append(tail)
            try journal.write(to: try lib.journal(id))
        }
        XCTAssertEqual(RideArchive.simulatedRides(store.files), [sim], "found from its head alone")
        XCTAssertLessThanOrEqual(RideArchive.journalHeadBytes, 4096)
        XCTAssertEqual(RideArchive.journalHead(try lib.journal(sim))?.count, RideArchive.journalHeadBytes, "of a journal over 1 MB")
        XCTAssertGreaterThan(try Data(contentsOf: try lib.journal(sim)).count, 1_000_000)
        let collected = try BackupArchive.collect(BackupSourceFiles(files: store.files, database: nil), ["rides"]).map(\.name)
        XCTAssertTrue(collected.contains("files/rides/\(real).csv"), "\(collected)")
        XCTAssertFalse(collected.contains { $0.contains(sim) }, "\(collected)")
        XCTAssertEqual(try BackupArchive.inventory(store)["rides"]?[0], 1, "Back up counts the real ride only")
    }

    /// #1028 r4: a START row longer than the 4 KB head (only a crafted file has one) isn't complete in the head, so the
    /// bounded read decides: the simulated ride is still found and never travels; a real ride with as long a START
    /// still does.
    func testAStartLongerThanTheHeadIsStillFound() throws {
        let store = try BackupRestoreStore(root.appendingPathComponent("app"))
        let lib = try RideLibrary(directory: store.files.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("held"))
        let sim = try ride(lib, "simulation", now - 2 * day)
        let real = try ride(lib, "A", now - day)
        // RideLibrary caps a label, so the outsized START is made by hand: its label 5,000 characters long.
        for id in [sim, real] {
            let url = try lib.journal(id)
            let text = try String(contentsOf: url, encoding: .utf8)
            let range = try XCTUnwrap(text.range(of: ",Ride,"))
            try Data(text.replacingCharacters(in: range, with: "," + String(repeating: "x", count: 5_000) + ",").utf8).write(to: url)
        }
        let head = try XCTUnwrap(RideArchive.journalHead(try lib.journal(sim)))
        XCTAssertNil(RideJournal.start(String(decoding: head, as: UTF8.self)), "no complete START in the head")
        XCTAssertEqual(RideArchive.simulatedRides(store.files), [sim])
        let collected = try BackupArchive.collect(BackupSourceFiles(files: store.files, database: nil), ["rides"]).map(\.name)
        XCTAssertTrue(collected.contains("files/rides/\(real).csv"), "\(collected)")
        XCTAssertFalse(collected.contains { $0.contains(sim) }, "\(collected)")
    }

    /// Council #1028 r2 F06: a phone journal left empty (Volt ended while its header was written) gets its header back
    /// when a recovery ends the ride, so a restore reads it; a journal with whole lines keeps them, an absent one stays
    /// absent. Real rides go through the same repair.
    func testTailRepairGivesAnEmptyPhoneJournalItsHeaderBack() throws {
        let directory = root.appendingPathComponent("phone-rides")
        let phone = try PhoneRideJournal(directory: directory)
        let torn = "00000000-0000-4000-8000-000000000001", whole = "00000000-0000-4000-8000-000000000002"
        let absent = "00000000-0000-4000-8000-000000000003"
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("event,wall_ms,mono".utf8).write(to: try phone.rawURL(torn))
        try Data().write(to: try phone.motionURL(torn))
        try phone.start(whole, wallMs: now, monoMs: 0)
        try phone.appendBatch(whole, journal: "GPS,170", motion: "")
        try phone.repairTails(torn)
        try phone.repairTails(whole)
        try phone.repairTails(absent)
        XCTAssertEqual(try String(contentsOf: try phone.rawURL(torn), encoding: .utf8), PhoneRideJournal.header)
        XCTAssertEqual(try String(contentsOf: try phone.motionURL(torn), encoding: .utf8), PhoneRideJournal.motionHeader)
        XCTAssertNoThrow(try RideArchive.validateText(try phone.rawURL(torn), scooter: false, motion: false), "readable at restore")
        XCTAssertNoThrow(try RideArchive.validateText(try phone.motionURL(torn), scooter: false, motion: true))
        let kept = try String(contentsOf: try phone.rawURL(whole), encoding: .utf8)
        XCTAssertTrue(kept.hasPrefix(PhoneRideJournal.header + "START,"), kept)
        XCTAssertFalse(kept.contains("GPS,170"), "only the torn row goes")
        XCTAssertFalse(FileManager.default.fileExists(atPath: try phone.rawURL(absent).path))
    }

    /// Council #1028 r2 F03: Retry save after a recovery whose save failed (finishRecoveredAsStale) counts the phone's
    /// GPS distance as the recovery's own stop does: a short walk is kept, not held as too short.
    func testRetrySaveCountsThePhonesDistance() throws {
        func recovered() throws -> RideRecorder {
            try? FileManager.default.removeItem(at: root)
            let lib = try library()
            _ = try lib.start(scooterId: "simulation", label: "Ride", wallMs: now, monoMs: 0)
            try lib.sample(wallMs: now + 10_000, monoMs: 10_000, readings: [
                ("speed_kmh", RideJournal.Reading(number: 0, text: "0", unit: "", sourceCmd: 0x92, updatedMonoMs: 10_000))])
            return RideRecorder(library: try library(), autoStart: AutoStartPolicy()) // relaunched: recovers the ride
        }
        let without = try XCTUnwrap(try recovered().finishRecoveredAsStale(nowWallMs: now + 60_000))
        XCTAssertTrue(without.discarded, "ten still seconds alone: too short")
        let walked = try XCTUnwrap(try recovered().finishRecoveredAsStale(nowWallMs: now + 60_000, phoneKm: { 0.08 }))
        XCTAssertFalse(walked.discarded, "an 80 m walk on the phone's GPS is kept")
    }

    private func zipNames(_ bytes: [UInt8]) throws -> [String] {
        let zip = ZipReader(ByteSource(bytes: bytes))
        var names: [String] = []
        while let entry = try zip.nextEntry() { names.append(entry.name); _ = try BackupFiles.readBounded(zip, 64 << 20) }
        return names
    }
}
