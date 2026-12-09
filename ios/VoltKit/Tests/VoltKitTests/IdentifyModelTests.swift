// IdentifyModel.limited, Android's BleController.limitedBanner since 2.0.8 (#965, #9: owner Dec 7 2026; #979): the
// "Limited controls on this model" banner shows only while a ready link's model can't be told (not identified yet, or an
// identity conflict), always with its Identify pill. An identified model never shows it, whatever Volt maps for it.

import XCTest
@testable import VoltKit

final class IdentifyModelTests: XCTestCase {
    func testOnlyAnUnidentifiedModelShowsTheBanner() {
        let unknown = DeviceDescriptor.of(serial: "N3990000US0000001", advertisedPid: "")
        XCTAssertTrue(IdentifyModel.offered(unknown))
        XCTAssertTrue(IdentifyModel.limited(unknown, ready: true), "no advertised model ID yet: the banner, with Identify")
        XCTAssertFalse(IdentifyModel.limited(unknown, ready: false), "not ready: no banner")

        // Group S's 24431, its serial agreeing: identified, outside the UT5 MAX layer. Before 2.0.8 it had the banner.
        let groupS = DeviceDescriptor.of(serial: "N2443000US0000001", advertisedPid: "24431")
        XCTAssertNotEqual(ModelRegistry.resolve(groupS).layer, .ut5Max)
        XCTAssertFalse(IdentifyModel.limited(groupS, ready: true), "an identified model: no banner")

        let ut5 = DeviceDescriptor.of(serial: "N2538000US0000001", advertisedPid: "25382")
        XCTAssertFalse(IdentifyModel.limited(ut5, ready: true))
        XCTAssertFalse(IdentifyModel.limited(nil, ready: true))
    }

    /// Outside an identity conflict the banner is exactly modelUnidentified (the Compatibility page's Identify); a
    /// conflict shows the banner, with its Identify, but not the Compatibility page's (#979).
    func testOutsideAConflictTheBannerIsModelUnidentified() {
        let conflict = DeviceDescriptor.of(serial: "Q2547ZZ9US7777777", advertisedPid: "25381", advertisedWallMs: 1)
        XCTAssertTrue(IdentifyModel.limited(conflict, ready: true))
        XCTAssertFalse(IdentifyModel.offered(conflict))
        let cases: [DeviceDescriptor] = [
            DeviceDescriptor.of(serial: "N3990000US0000001", advertisedPid: ""),
            DeviceDescriptor.of(serial: "N2443000US0000001", advertisedPid: "24431"),
            DeviceDescriptor.of(serial: "N2443000US0000001", advertisedPid: ""),
            DeviceDescriptor.of(serial: "N2538000US0000001", advertisedPid: "25382"),
            DeviceDescriptor.of(serial: "N2538000US0000001", advertisedPid: "24431"),
            DeviceDescriptor.of(serial: nil, advertisedPid: nil),
        ]
        for d in cases {
            XCTAssertEqual(IdentifyModel.limited(d, ready: true), IdentifyModel.offered(d), "\(d)")
        }
    }
}
