// Replays ios/Parity/app-v1.json (tests/ParityExportApp.java): the app shell's ported logic gives Java's answers.
import XCTest
@testable import VoltKit

final class AppParityTests: XCTestCase {
    func testModelNamesMatchJava() throws {
        let json = try Parity.load("app-v1.json")
        let cases = json["modelNames"] as! [[String: Any]]
        XCTAssertGreaterThan(cases.count, 400)
        for item in cases {
            let transport = TransportKind(rawValue: item["transport"] as! String)!
            let identity = DeviceIdentity(serial: item["serial"] as? String, advertisedPid: item["advertisedPid"] as? String,
                                          transport: transport)
            XCTAssertEqual(ModelNames.modelName(identity), item["expect"] as! String, "\(item)")
            XCTAssertEqual(ModelNames.driveModeLabelProduct(identity), item["driveModeProduct"] as! Int, "\(item)")
        }
    }

    func testTypedOwnerKeysMatchJava() throws {
        let json = try Parity.load("app-v1.json")
        let cases = json["typedKeys"] as! [[String: Any]]
        XCTAssertGreaterThan(cases.count, 20)
        for item in cases {
            XCTAssertEqual(OwnerKeyText.isValid(item["input"] as! String), item["expect"] as! Bool, "\(item)")
        }
    }

    func testSimulatedScooterIsAUsUt5Max() throws {
        let json = try Parity.load("app-v1.json")
        let sim = json["simulator"] as! [String: Any], expect = sim["expect"] as! [String: Any]
        let serial = SimulatedScooter.defaultSerial
        XCTAssertEqual(serial, sim["serial"] as? String, "the Java checked this serial")
        XCTAssertEqual(SimulationScene.serial, serial)
        XCTAssertTrue(DeviceIdentity.validSerial(serial))
        // DeviceDescriptor.of: the region is the serial's characters 8-9; US, CN and RU are the official app's USA bucket.
        XCTAssertEqual(String(Array(serial)[8..<10]), expect["region"] as? String)
        XCTAssertEqual(expect["region"] as? String, "US")
        XCTAssertEqual(expect["sku"] as? String, "USA")
        XCTAssertEqual(expect["officialSpeedRegion"] as? Bool, true)
        XCTAssertEqual(expect["ut5Max"] as? Bool, true)
        XCTAssertEqual(ModelRegistry.resolve(DeviceIdentity(serial: serial, advertisedPid: SimulationScene.advertisedPid)).layer, .ut5Max)
    }

    func testChargingRuleMatchesJava() throws {
        let json = try Parity.load("app-v1.json")
        let cases = json["charging"] as! [[String: Any]]
        XCTAssertEqual(cases.count, 750)
        for item in cases {
            let result = ScooterPowerState.charging(chargingState: Parity.double(item["state"]),
                                                    stateAgeMs: Int64(item["stateAgeMs"] as! Int),
                                                    currentA: Parity.double(item["current"]),
                                                    currentAgeMs: Int64(item["currentAgeMs"] as! Int))
            XCTAssertEqual(result, item["expect"] as! Bool, "\(item)")
        }
    }
}
