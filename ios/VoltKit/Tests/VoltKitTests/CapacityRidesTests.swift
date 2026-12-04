// The rides Usable ride energy reads from a real (temporary) ride folder (RideLibrary.capacityRides, Java's
// RideStore.analysisSnapshots): the recording from memory first, the scooter's finished journals inside the window, a
// journal still open left out, and an unreadable one making the whole read fail. Synthetic rides only.
import Foundation
import XCTest
@testable import VoltKit

final class CapacityRidesTests: XCTestCase {
    private var root: URL!
    private var rides: URL { root.appendingPathComponent("rides") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("capacity-rides-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func library() throws -> RideLibrary {
        try RideLibrary(directory: rides, heldDirectory: root.appendingPathComponent("rides-held"))
    }

    /// A ten-minute ride of `scooter` starting at `wall`, dropping 10 battery points; left recording when `stop` is false.
    @discardableResult
    private func ride(_ library: RideLibrary, _ scooter: String, _ wall: Int64, stop: Bool = true) throws -> String {
        let id = try library.start(scooterId: scooter, label: "Ride", wallMs: wall, monoMs: 0)
        for s in stride(from: 0, through: 600, by: 5) {
            let ms = Int64(s) * 1000
            try library.sample(wallMs: wall + ms, monoMs: ms, readings: [
                ("speed_kmh", RideJournal.Reading(number: 15, text: "15", unit: "", sourceCmd: 0x92, updatedMonoMs: ms)),
                ("odometer_km", RideJournal.Reading(number: 100 + Double(s) / 240, text: "", unit: "", sourceCmd: 0x92, updatedMonoMs: ms)),
                ("battery_percent", RideJournal.Reading(number: 80 - Double(s / 60), text: "", unit: "", sourceCmd: 0x90, updatedMonoMs: ms))])
        }
        if stop { _ = try library.stop(wallMs: wall + 600_000, monoMs: 600_000) }
        return id
    }

    func testTheScootersFinishedRidesInsideTheWindow() throws {
        let day: Int64 = 86_400_000, now: Int64 = 1_800_000_000_000
        let lib = try library()
        let recent = try ride(lib, "A", now - 2 * day)
        try ride(lib, "B", now - day) // another scooter's
        try ride(lib, "A", now - 100 * day) // outside a 90-day window
        let recording = try ride(lib, "A", now - 3_600_000, stop: false)
        let active = try XCTUnwrap(lib.activeCapacityRide)
        XCTAssertEqual(active.summary.id, recording)
        // The same trend its journal gives.
        let journal = try XCTUnwrap(RideJournal.replay(file: rides.appendingPathComponent(recording + ".csv"), id: recording))
        XCTAssertEqual(active.points.count, RideLibrary.trendPoints(journal, RideStore.maxTrendPoints).count)
        XCTAssertFalse(active.points.isEmpty)

        let read = try RideLibrary.capacityRides(directory: rides, active: active, profile: "A", sinceWallMs: now - 90 * day)
        XCTAssertEqual(read.map(\.summary.id), [recording, recent], "the recording first (from memory), then the saved one")
        XCTAssertFalse(read[1].points.isEmpty)
        // Without the recording's snapshot its open journal is no finished ride.
        let saved = try RideLibrary.capacityRides(directory: rides, active: nil, profile: "A", sinceWallMs: now - 90 * day)
        XCTAssertEqual(saved.map(\.summary.id), [recent])
        // Another scooter's recording is left out.
        let other = try RideLibrary.capacityRides(directory: rides, active: active, profile: "B", sinceWallMs: now - 90 * day)
        XCTAssertEqual(other.count, 1)
        XCTAssertEqual(other.first?.summary.scooterId, "B")
    }

    func testAnUnreadableJournalFailsTheRead() throws {
        let lib = try library()
        let id = try ride(lib, "A", 1_800_000_000_000)
        let file = rides.appendingPathComponent(id + ".csv")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false) // a folder where the journal was
        XCTAssertThrowsError(try RideLibrary.capacityRides(directory: rides, active: nil, profile: "A", sinceWallMs: 0))
        // A folder that can't be listed fails too.
        XCTAssertThrowsError(try RideLibrary.capacityRides(directory: root.appendingPathComponent("missing"), active: nil,
                                                           profile: "A", sinceWallMs: 0))
    }
}
