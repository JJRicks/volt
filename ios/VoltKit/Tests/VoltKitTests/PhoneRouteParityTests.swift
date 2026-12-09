// Ride details' Phone & route below its tiles, and Compare two rides' GPS lines (lane R3, Rides parity with Android):
// - PhoneTrack.load reads what PhoneRideStore.load reads from every script of ios/Parity/phone-journal-v1.json
//   (tests/ParityExportPhoneJournal.java): the counts, distance, ascent and descent, and the Acceleration group's
//   extremes (GPS and scooter speed change, min and max; the motion summaries' linear peak), bit for bit;
// - PhoneRouteText's words for them: the Acceleration rows (RidesScreen.acceleration), the motion samples line, the
//   caption's spoken words (Track.statusText), when the section shows (RidesScreen.PhoneOverview), and Compare's GPS
//   distance, Estimated ascent and Estimated descent (RidesScreen.showComparison).
// Synthetic data only: the route is open ocean near 0.5 N, 160 W.
import Foundation
import XCTest
@testable import VoltKit

final class PhoneRouteParityTests: XCTestCase {
    private func double(_ any: Any?) -> Double? {
        guard let bits = any as? String else { return nil }
        return Double(bitPattern: UInt64(bits, radix: 16)!)
    }

    /// The script's phone file, written where PhoneTrack.load reads it; nil when the script deleted it.
    private func track(_ script: [String: Any]) throws -> PhoneTrack? {
        guard let text = script["phone"] as? String else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("phone-route-parity-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = script["id"] as! String
        let raw = folder.appendingPathComponent(id + "-phone.csv")
        try Data(text.utf8).write(to: raw)
        return try PhoneTrack.load(id: id, raw: raw)
    }

    func testLoadReadsWhatJavaReads() throws {
        let json = try Parity.load("phone-journal-v1.json")
        var compared = 0, withExtremes = 0
        for s in json["scripts"] as! [[String: Any]] {
            let name = s["name"] as! String
            guard let t = try track(s) else { continue }
            let java = s["track"] as! [String: Any]
            XCTAssertEqual(t.placement, java["placement"] as? String, name)
            XCTAssertEqual(t.locationCount, java["locationCount"] as? Int, name)
            XCTAssertEqual(t.rejectedLocationCount, java["rejectedLocationCount"] as? Int, name)
            XCTAssertEqual(t.rejectedElevationCount, java["rejectedElevationCount"] as? Int, name)
            XCTAssertEqual(t.motionSampleCount, Int64(java["motionSampleCount"] as! Int), name)
            let fields: [(String, Double?)] = [
                ("distanceMeters", t.distanceMeters), ("ascentMeters", t.ascentMeters), ("descentMeters", t.descentMeters),
                ("maxLinearAccelerationMps2", t.maxLinearAccelerationMps2),
                ("minGpsAccelerationMps2", t.minGpsAccelerationMps2), ("maxGpsAccelerationMps2", t.maxGpsAccelerationMps2),
                ("minScooterAccelerationMps2", t.minScooterAccelerationMps2), ("maxScooterAccelerationMps2", t.maxScooterAccelerationMps2)]
            for (key, mine) in fields {
                XCTAssertTrue(java.keys.contains(key), "\(name): the case has \(key)")
                XCTAssertEqual(mine?.bitPattern, double(java[key])?.bitPattern, "\(name): \(key)")
            }
            if java["maxScooterAccelerationMps2"] is String && java["minGpsAccelerationMps2"] is String { withExtremes += 1 }
            compared += 1
        }
        XCTAssertEqual(compared, 7, "every script but the deleted one")
        XCTAssertGreaterThanOrEqual(withExtremes, 1, "a script with GPS and scooter speed changes")
    }

    /// RidesScreen.phoneRide's rows under Ascent / descent, for the parity kit's ride: the Acceleration rows (each value
    /// with its g), then the motion samples line.
    func testTheAccelerationGroupAndMotionSamples() throws {
        let json = try Parity.load("phone-journal-v1.json")
        let ride = try XCTUnwrap((json["scripts"] as! [[String: Any]]).first { $0["name"] as? String == "a ride" })
        let t = try XCTUnwrap(try track(ride))
        let section = PhoneRouteText.section(t, units: "km")
        XCTAssertEqual(section.accelerationTitle, "Acceleration")
        XCTAssertEqual(section.acceleration.map(\.label),
                       ["GPS speed change · min / max", "Scooter speed change · min / max", "Phone linear acceleration · peak"])
        // -0.1 / 0.1 m/s² (GPS), -0.4167 / 0.2778 m/s² (the scooter's 1 km/h a second), 1.19 m/s² (MOTION's peak).
        XCTAssertEqual(section.acceleration.map(\.value),
                       ["-0.10 m/s² (-0.01 g) / 0.10 m/s² (0.01 g)", "-0.42 m/s² (-0.04 g) / 0.28 m/s² (0.03 g)", "1.19 m/s² (0.12 g)"])
        XCTAssertEqual(section.acceleration.map(\.quiet), [false, false, false])
        XCTAssertEqual(section.motionSamples, "80 motion samples")
        XCTAssertEqual(section.spokenCaption, "40 GPS fixes")
        XCTAssertTrue(PhoneRouteText.shows(t))
    }

    /// A track without the readings: "— / —" stays loud (it isn't a bare dash), the linear peak's "—" reads quiet; one
    /// sample is singular; the spoken caption counts the excluded fixes; a track with neither a fix nor a motion sample
    /// shows no section.
    func testMissingReadingsAndCounts() throws {
        let json = try Parity.load("phone-journal-v1.json")
        let scripts = json["scripts"] as! [[String: Any]]
        let lost = try XCTUnwrap(try track(try XCTUnwrap(scripts.first { $0["name"] as? String == "a lost fix and a gap" })))
        let section = PhoneRouteText.section(lost, units: "mi")
        XCTAssertEqual(section.acceleration.map(\.value), ["— / —", "— / —", "—"])
        XCTAssertEqual(section.acceleration.map(\.quiet), [false, false, true])
        XCTAssertEqual(section.motionSamples, "12 motion samples")
        XCTAssertEqual(section.spokenCaption, "4 GPS fixes · 1 low-quality fix excluded")
        XCTAssertTrue(PhoneRouteText.shows(lost))
        let one = try XCTUnwrap(try track(try XCTUnwrap(scripts.first { $0["name"] as? String == "a ride of one fix" })))
        XCTAssertEqual(PhoneRouteText.section(one, units: "km").spokenCaption, "1 GPS fix")
        XCTAssertEqual(PhoneRouteText.section(one, units: "km").motionSamples, "0 motion samples")
        let empty = try XCTUnwrap(try track(try XCTUnwrap(scripts.first { $0["name"] as? String == "an empty ride" })))
        XCTAssertFalse(PhoneRouteText.shows(empty), "no fix and no motion sample: no Phone & route")
        XCTAssertEqual(PhoneRouteText.section(empty, units: "km").spokenCaption, "No usable GPS fixes recorded")
        XCTAssertEqual(PhoneRouteText.acceleration(9.80665), "9.81 m/s² (1.00 g)")
        XCTAssertEqual(PhoneRouteText.acceleration(nil), "—")
    }

    /// Compare two rides' GPS lines: the ride with a recording against one without (Not measured, "—"), in each unit.
    func testCompareGpsLines() throws {
        let json = try Parity.load("phone-journal-v1.json")
        let ride = try XCTUnwrap((json["scripts"] as! [[String: Any]]).first { $0["name"] as? String == "a ride" })
        let t = try XCTUnwrap(try track(ride))
        let lines = PhoneRouteText.comparison(t, nil, units: "km")
        XCTAssertEqual(lines.map(\.title), ["GPS distance", "Estimated ascent", "Estimated descent"])
        let ascent = PhoneRouteText.height(t.ascentMeters, units: "km"), descent = PhoneRouteText.height(t.descentMeters, units: "km")
        XCTAssertEqual(lines.map(\.first), [RideHistoryText.distance(t.distanceMeters! / 1000, units: "km"), "≈" + ascent, "≈" + descent])
        XCTAssertEqual(lines.map(\.second), ["Not measured", "—", "—"])
        XCTAssertEqual(lines.map(\.reason), [nil, nil, nil])
        XCTAssertEqual(lines[1].spoken, "Estimated ascent: first ride ≈" + ascent + ", second ride —")
        let both = PhoneRouteText.comparison(nil, nil, units: "dual")
        XCTAssertEqual(both.map(\.first), ["Not measured", "—", "—"])
        XCTAssertEqual(PhoneRouteText.comparison(t, t, units: "dual")[2].second, "≈" + PhoneRouteText.height(t.descentMeters, units: "dual"))
    }
}
