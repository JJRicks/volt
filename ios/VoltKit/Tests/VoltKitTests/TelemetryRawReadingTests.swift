import XCTest
@testable import VoltKit

/// Telemetry.rawReading (Telemetry.java): a value kept raw (" (raw)" at its end) or a reading stored under a raw name.
final class TelemetryRawReadingTests: XCTestCase {
    func testRawReading() {
        XCTAssertTrue(Telemetry.rawReading(label: "Something", value: "1A2B (raw)"))
        XCTAssertTrue(Telemetry.rawReading(label: "Tail light setting (raw)", value: "3"))
        XCTAssertTrue(Telemetry.rawReading(label: "Line lighting state / pattern (raw; unit unknown)", value: "3"))
        XCTAssertFalse(Telemetry.rawReading(label: "Battery", value: "92 %"))
        XCTAssertFalse(Telemetry.rawReading(label: nil, value: nil))
        XCTAssertTrue(Telemetry.rawReading(label: nil, value: Telemetry.drivingModeLabel(productId: 2538, code: 7)))
        XCTAssertFalse(Telemetry.rawReading(label: nil, value: Telemetry.drivingModeLabel(productId: 2538, code: 3)))
    }
}
