import XCTest
import VoltKit
@testable import Volt

/// App tests whose model keeps no readings history (TelemetryHistory.recordsOff, DEBUG only), Dec 4 2026, for this Mac's
/// SSD. Each one drives long simulated time, so its model recorded thousands of snapshots, one SQLite transaction and
/// rollback journal each (~100 KB), and none of them reads the history: no Data page, chart, storage line or
/// history-seeded reading, and each passes with history off. The bytes are its test host's writes in one full app suite
/// (ssd-wear/class-writes, Ollie's Mac). A test that starts reading the history comes off this list.
enum TestsWithoutHistory {
    static let names: Set<String> = [
        "RidingScreenTests.testNightOnOffAndTheMoonUntilTheNextSwitch",                              // 608 MB
        "ChargeRecordingTests.testChargeWithAPauseAndAGapRecordedToFull",                            // 410 MB
        "BatteryScheduleTests.testAnOverdueWindowActsOnTheNextEvent",                                // 120 MB
        "BatteryScheduleTests.testAMeasuringResultOutOfSightIsANoticeAndStaysOnThePage",             // 116 MB
        "RideRecordingTests.testNoMotionForTenMinutesEndsTheRide",                                   // 88 MB
        "RideRecordingTests.testTheSwitchOffKeepsTheRideRecording",                                  // 86 MB
        "RideRecordingTests.testAStopPastAnOverdueCountdownSavesTheAutomaticEnd",                    // 81 MB
        "RideRecordingTests.testAnAnnouncedNoMotionEndIsSavedWithItsOwnReason",                      // 80 MB
        "RidingScreenTests.testAnAutomaticEndClosesRidingModeAndPutsThePhoneBack",                   // 77 MB
        "LiveChargingTests.testAChargeThroughTheHoldTheGapTheReconnectAndFull",                      // 71 MB
        "RideRecordingTests.testARideStartedByHandHasOneActivityPacedThenEndedByTheActivitysStop",   // 70 MB
        "BatteryScheduleTests.testAMissedStartOutOfSightIsOneNoticeForItsScooterUntilTheAlertShows", // 51 MB
        "BatteryScheduleTests.testAMissedStartIsOfferedForItsOwnScooterOnly",                        // 47 MB
        "BatteryScheduleTests.testAMissedStartIsOfferedAgainAtEveryReturnUntilAnswered",             // 46 MB
        "BatteryScheduleTests.testAFailedTurnOffOffersTheAlertAgain",                                // 45 MB
        "BackgroundConnectionTests.testLeavingWithAReasonKeepsTheLink",                              // 35 MB
    ]
}

extension XCTestCase {
    /// Whether this test is on TestsWithoutHistory's list ("Class.testName", from XCTest's "-[Module.Class testName]").
    var keepsNoHistory: Bool {
        let parts = name.trimmingCharacters(in: CharacterSet(charactersIn: "-[]")).split(separator: " ")
        guard parts.count == 2, let type = parts[0].split(separator: ".").last else { return false }
        return TestsWithoutHistory.names.contains("\(type).\(parts[1])")
    }

    /// For a test on the list, the model's history keeps nothing; any other model is left as it is.
    func historyOffIfListed(_ model: AppModel) {
        if keepsNoHistory { model.history.recordsOff = true }
    }
}

/// The list names real tests (a renamed test would silently keep its history), and an unlisted test keeps its history.
final class TestsWithoutHistoryTests: XCTestCase {
    func testEveryListedTestExists() {
        var all: Set<String> = []
        for type in Set(TestsWithoutHistory.names.map { String($0.split(separator: ".")[0]) }) {
            guard let cls = NSClassFromString("VoltTests." + type) as? XCTestCase.Type else { XCTFail("no class \(type)"); continue }
            for case let test as XCTestCase in (cls.defaultTestSuite.tests) {
                let parts = test.name.trimmingCharacters(in: CharacterSet(charactersIn: "-[]")).split(separator: " ")
                if parts.count == 2 { all.insert("\(type).\(parts[1])") }
            }
        }
        XCTAssertEqual(TestsWithoutHistory.names.subtracting(all), [], "listed tests that don't exist")
    }

    func testOnlyListedTestsMatch() {
        XCTAssertFalse(keepsNoHistory, "this test isn't listed")
    }
}
