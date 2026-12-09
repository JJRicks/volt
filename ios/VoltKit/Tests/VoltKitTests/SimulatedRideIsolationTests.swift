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
}
