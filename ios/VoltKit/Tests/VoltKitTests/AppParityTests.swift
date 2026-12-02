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
