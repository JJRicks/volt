// The charger in effect (ScooterService.chargerBasis): a running recording's label that counts comes first, then the
// owner's setting, then detection; a guessed label never counts, and the plug-in hold takes a DETECTED label only while
// detection names a charger (ChargeEstimateHold.inEffect). #730 r1 F01.
import XCTest
@testable import VoltKit

final class ChargeBasisTests: XCTestCase {
    private func estimator(chosen: ChargeSessionStore.Charger?, recording: ChargeEstimator.Setup.Recording?) -> ChargeEstimator {
        var setup = ChargeEstimator.Setup(profile: "A", serial: "S", referenceProduct: 25382, finishProduct: 0, chosenCharger: chosen)
        setup.recording = recording
        return ChargeEstimator(setup: setup)
    }

    func testARecordingsLabelComesBeforeTheSetting() {
        XCTAssertEqual(estimator(chosen: .stock, recording: .init(charger: .highSpeed, source: nil)).charger(0), .highSpeed, "manual")
        XCTAssertEqual(estimator(chosen: .stock, recording: .init(charger: .highSpeed, source: .chosen)).charger(0), .highSpeed)
        XCTAssertEqual(estimator(chosen: .stock, recording: .init(charger: .highSpeed, source: .detected)).charger(0), .highSpeed)
        // A guess labels the file only: the setting, else nothing until detection.
        XCTAssertEqual(estimator(chosen: .stock, recording: .init(charger: .highSpeed, source: .guess)).charger(0), .stock)
        XCTAssertNil(estimator(chosen: nil, recording: .init(charger: .highSpeed, source: .guess)).charger(0))
        XCTAssertEqual(estimator(chosen: .stock, recording: nil).charger(0), .stock)
    }

    func testTheHoldTakesADetectedLabelOnlyWithDetection() {
        // No detection yet: a DETECTED label isn't the hold's charger, and isn't an explicit choice.
        let detected = estimator(chosen: nil, recording: .init(charger: .highSpeed, source: .detected)).holdCharger(0)
        XCTAssertNil(detected.charger)
        XCTAssertFalse(detected.chosen)
        let chosen = estimator(chosen: nil, recording: .init(charger: .highSpeed, source: .chosen)).holdCharger(0)
        XCTAssertEqual(chosen.charger, .highSpeed)
        XCTAssertTrue(chosen.chosen)
        let setting = estimator(chosen: .stock, recording: nil).holdCharger(0)
        XCTAssertEqual(setting.charger, .stock)
        XCTAssertTrue(setting.chosen)
        let automatic = estimator(chosen: nil, recording: nil).holdCharger(0)
        XCTAssertNil(automatic.charger)
        XCTAssertFalse(automatic.chosen)
    }
}
