// Replays Usable ride energy's golden cases (ios/Parity/capacity-v1.json, written from Volt's Java by
// tests/ParityExportCapacity.java): each case's rides are Java's journals, replayed here (RideStore.replay, the trend's
// 600 points), and BatteryCapacityEstimate must give Java's Result.
//
// Precision: counts, labels, reasons and every figure from + - * / match exactly. The 90% ranges pass through sqrt, so
// they're compared within 1e-9 relative.
import Foundation
import XCTest
@testable import VoltKit

final class CapacityParityTests: XCTestCase {
    private static var cached: [String: Any]?
    private static func json() throws -> [String: Any] {
        if let cached { return cached }
        let loaded = try Parity.load("capacity-v1.json")
        cached = loaded
        return loaded
    }

    private func ride(_ entry: [String: Any], _ journals: [[String: Any]]) throws -> BatteryCapacityEstimate.Ride {
        let journal = journals[(entry["journal"] as! NSNumber).intValue]
        let id = entry["id"] as! String
        let a = try XCTUnwrap(RideStore.replay(R.rows(journal), id: id))
        let points = RideLibrary.trendPoints(a, RideStore.maxTrendPoints)
        XCTAssertEqual(points.count, (entry["trendPoints"] as! NSNumber).intValue, "\(id): Java's trend has as many points")
        return BatteryCapacityEstimate.Ride(summary: RideStore.Summary(a), points: points)
    }

    private func check(_ r: BatteryCapacityEstimate.Result, _ e: [String: Any], _ name: String) {
        XCTAssertEqual(r.profileId, e["profileId"] as! String, name)
        XCTAssertEqual(r.label, e["label"] as! String, name)
        // The card's words (ios_dashboard_capacity_label_*) say Java's English label exactly, in English.
        XCTAssertEqual(TextCatalog.withLanguage("en") { r.labelText }, r.label, name)
        XCTAssertEqual(r.unavailableReason, R.string(e["unavailableReason"]), name)
        XCTAssertEqual(r.reason, R.string(e["reason"]), name)
        XCTAssertEqual(r.reasonKey, R.string(e["reasonKey"]), name)
        let exact: [(String, Double?)] = [
            ("progressPoints", r.progressPoints), ("estimatedUsableWh", r.estimatedUsableWh),
            ("throughputEquivalentWh", r.throughputEquivalentWh), ("ahPerGauge", r.ahPerGauge),
            ("chargingAhPerGauge", r.chargingAhPerGauge), ("percentOfAdvertised", r.percentOfAdvertised),
            ("throughputPercentOfAdvertised", r.throughputPercentOfAdvertised), ("advertisedWh", r.advertisedWh),
            ("minimumTemperatureC", r.minimumTemperatureC), ("maximumTemperatureC", r.maximumTemperatureC),
            ("batteryDropPoints", r.batteryDropPoints), ("energyWh", r.energyWh), ("proxyBatteryDropPoints", r.proxyBatteryDropPoints),
            ("proxyEnergyWh", r.proxyEnergyWh), ("electricalCoverage", r.electricalCoverage)]
        for (key, value) in exact {
            XCTAssertTrue(R.same(value, R.double(e[key])), "\(name) \(key): \(String(describing: value)) vs \(String(describing: R.double(e[key])))")
        }
        // Through sqrt (the jackknife's spread).
        let ranges: [(String, Double?)] = [
            ("estimatedLowWh", r.estimatedLowWh), ("estimatedHighWh", r.estimatedHighWh), ("throughputLowWh", r.throughputLowWh),
            ("throughputHighWh", r.throughputHighWh), ("ahPerGaugeLow", r.ahPerGaugeLow), ("ahPerGaugeHigh", r.ahPerGaugeHigh)]
        for (key, value) in ranges {
            XCTAssertTrue(R.close(value, R.double(e[key])), "\(name) \(key): \(String(describing: value)) vs \(String(describing: R.double(e[key])))")
        }
        XCTAssertEqual(r.qualifiedRides, (e["qualifiedRides"] as! NSNumber).intValue, name)
        XCTAssertEqual(r.proxyRides, (e["proxyRides"] as! NSNumber).intValue, name)
        XCTAssertEqual(r.rejectedRides, (e["rejectedRides"] as! NSNumber).intValue, name)
        XCTAssertEqual(r.windowDays, (e["windowDays"] as! NSNumber).intValue, name)
        XCTAssertEqual(r.chargingSessions, (e["chargingSessions"] as! NSNumber).intValue, name)
        XCTAssertEqual(r.includesActive, e["includesActive"] as! Bool, name)
        if let wall = e["computedWallMs"] as? NSNumber { XCTAssertEqual(r.computedWallMs, wall.int64Value, name) }
        let reasons = (e["rejectionReasons"] as! [[Any]]).map { "\($0[0] as! String)=\(($0[1] as! NSNumber).intValue)" }
        XCTAssertEqual(r.rejectionReasons.map { "\($0.0)=\($0.1)" }, reasons, name)
    }

    func testEstimatesMatchJava() throws {
        let json = try Self.json()
        let journals = json["journals"] as! [[String: Any]]
        let cases = json["cases"] as! [[String: Any]]
        XCTAssertGreaterThan(cases.count, 30)
        for c in cases {
            let name = c["name"] as! String
            let rides = try (c["rides"] as! [[String: Any]]).map { try ride($0, journals) }
            var charging: BatteryCapacityEstimate.ChargeEvidence?
            if let ch = c["charging"] as? [String: Any] {
                charging = .init(ah: R.double(ch["ah"])!, points: R.double(ch["points"])!, sessions: (ch["sessions"] as! NSNumber).intValue)
            }
            let r = BatteryCapacityEstimate.calculate(profileId: c["profile"] as? String, rides: rides, advertisedWh: R.double(c["advertised"]),
                                                      now: R.int(c["now"])!, windowDays: Int(R.int(c["window"])!), charging: charging)
            check(r, c["expect"] as! [String: Any], name)
        }
        print("capacity parity: \(cases.count) cases, \(journals.count) journals")
    }

    func testUnavailableStudentTAndReasonsMatchJava() throws {
        let json = try Self.json()
        let failed = BatteryCapacityEstimate.unavailable(profileId: "A", advertisedWh: 716.04, windowDays: 400,
                                                         reason: "Recorded rides could not be analyzed", now: 0)
        check(failed, json["unavailable"] as! [String: Any], "unavailable")
        for row in json["studentT90"] as! [[Any]] {
            let df = (row[0] as! NSNumber).intValue
            XCTAssertTrue(R.same(BatteryCapacityEstimate.studentT90(df), R.double(row[1])), "df \(df)")
        }
        for row in json["reasons"] as! [[Any]] {
            let reason = row[0] as! String
            XCTAssertEqual(BatteryCapacityEstimate.shortReason(reason), row[1] as? String, reason)
            XCTAssertEqual(BatteryCapacityEstimate.shortReasonKey(reason), row[2] as? String, reason)
        }
    }
}
