import XCTest
@testable import VoltKit

/// MainActivity.offered for Home's shortcuts (#750 r1 F09): the Range estimate is Volt's own source choice, so it is
/// offered on every model, mapped or not; every other control follows BleController.controlOffered.
final class HomeQuickOfferedTests: XCTestCase {
    func testTheRangeEstimateIsAlwaysOffered() {
        let pids = ["25382", "22131", "23452", "24162", "24182", "25462", "25852", "99999", "12345"]
        let models = pids.map { DeviceDescriptor.of(serial: nil, advertisedPid: $0, advertisedWallMs: 1) }
        for d in models {
            XCTAssertTrue(HomeQuickActions.offered(d, "range_algorithm"), d.rulePid)
            for key in ["cruise_control", "traction_control", "timed_charging", "headlight"] {
                XCTAssertEqual(HomeQuickActions.offered(d, key), HomeQuickActions.controlOffered(d, key), "\(d.rulePid) \(key)")
            }
        }
        XCTAssertTrue(models.contains { !HomeQuickActions.controlOffered($0, "range_algorithm") },
                      "a model without a mapped range mode, where the shortcut used to be hidden")
    }
}
