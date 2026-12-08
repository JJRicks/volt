// F4's wording parity (PHASE53, Dec 8 2026), the parts VoltKit owns: the scooter-service verdict behind "Unsupported
// scooter" (never a supported scooter, over every model group), the failure lines the connection activity keeps and
// the Couldn't connect report's SAFE filter shares, Data's battery ring as VoiceOver reads it, and the lock's words
// while it isn't live. English, as BleController's event log and the Android strings are.
import XCTest
@testable import VoltKit

final class WordingParityTests: XCTestCase {
    // MARK: Unsupported scooter: the service verdict

    /// BleController.SERVICE / WRITE / NOTIFY as Android writes them (lowercase).
    private let androidService = "0000d0ff-3c17-d293-8e48-14fe2e4da212"
    private let androidWrite = "0000b002-0000-1000-8000-00805f9b34fb"
    private let androidNotify = "0000b003-0000-1000-8000-00805f9b34fb"

    func testTheIPhonesUUIDsAreAndroids() {
        XCTAssertTrue(ScooterServices.same(ScooterServices.service, androidService))
        XCTAssertTrue(ScooterServices.same(ScooterServices.command, androidWrite))
        XCTAssertTrue(ScooterServices.same(ScooterServices.status, androidNotify))
        // CoreBluetooth's uuidString shortens a Bluetooth base UUID: "B002" is the write characteristic.
        XCTAssertTrue(ScooterServices.same("B002", androidWrite))
        XCTAssertTrue(ScooterServices.same("b003", androidNotify))
        XCTAssertTrue(ScooterServices.same("0000B003", androidNotify))
        XCTAssertFalse(ScooterServices.same("B001", androidWrite))
        XCTAssertFalse(ScooterServices.same("D0FF", androidService), "the scooter's service is a full 128-bit UUID")
    }

    /// Every model group Volt knows (ModelRegistry's layers and transports): the NAVEE GATT table as the owner's UT5 MAX
    /// gave it (ios-probe/NOTES.md: vendor info, TX power and D0FF with B001/B002/B003), in each form CoreBluetooth or
    /// Android may spell it, is supported. Android has one service for every model (no per-model table), so no model
    /// group may ever reach "Unsupported scooter" while the scooter offers it.
    func testEveryModelGroupsServicesAreSupported() {
        var layers = Set<ModelLayer>()
        var pids: [String] = ModelRegistry.listed
        pids += ModelRegistry.golf
        pids += ModelRegistry.otherTransport
        pids += ModelRegistry.exo
        pids += ["2538", "25382", "9999", ""]
        let transports: [TransportKind] = [.standard, .ldEbike, .digitechEbike, .exo, .unverified]
        let serviceTables: [[String]] = [
            [ScooterServices.service],
            [androidService],
            ["87290102-3C51-43B1-A1A9-11B9DC38478B", "1804", ScooterServices.service],
            [ScooterServices.service, "1804", "87290102-3C51-43B1-A1A9-11B9DC38478B", "180A"],
        ]
        let characteristicTables: [[String]] = [
            ["B001", "B002", "B003"],
            ["B003", "B002"],
            [androidWrite, androidNotify],
            [ScooterServices.command, ScooterServices.status, "0000B001-0000-1000-8000-00805F9B34FB"],
        ]
        var checked = 0
        // Advertised model IDs on every transport, and the UT5 MAX known by its serial alone.
        var identities: [DeviceIdentity] = pids.flatMap { pid in transports.map { DeviceIdentity(serial: nil, advertisedPid: pid, transport: $0) } }
        identities.append(DeviceIdentity(serial: "N2538000US0000001", advertisedPid: nil))
        for identity in identities {
            let pid = identity.advertisedPid
            let layer = ModelRegistry.resolve(identity).layer
            layers.insert(layer)
            for services in serviceTables {
                XCTAssertEqual(ScooterServices.afterServices(failed: false, found: services), .supported, "\(pid) \(layer) \(services)")
                for characteristics in characteristicTables {
                    XCTAssertEqual(ScooterServices.afterCharacteristics(failed: false, found: characteristics), .supported,
                                   "\(pid) \(layer) \(characteristics)")
                    checked += 1
                }
            }
        }
        XCTAssertEqual(layers, [.ut5Max, .oemGroup, .shared, .unsupportedProduct, .unsupportedTransport], "every group was covered")
        XCTAssertGreaterThan(checked, 1_000)
    }

    /// A discovery that reported an error never stops the connection, whatever it found: it retries like a drop.
    func testADiscoveryErrorNeverSaysUnsupported() {
        for found in [[], [ScooterServices.service], ["1804"], ["B002"], ["B002", "B003"]] {
            XCTAssertEqual(ScooterServices.afterServices(failed: true, found: found), .retry, "\(found)")
            XCTAssertEqual(ScooterServices.afterCharacteristics(failed: true, found: found), .retry, "\(found)")
        }
    }

    /// Only a clean discovery that lacks the service (BleController: s == null, code 0) or a characteristic (code -1)
    /// is an unsupported scooter.
    func testOnlyAMissingServiceOrCharacteristicIsUnsupported() {
        XCTAssertEqual(ScooterServices.afterServices(failed: false, found: []), .unsupported(code: 0))
        XCTAssertEqual(ScooterServices.afterServices(failed: false, found: ["1804", "180A", "87290102-3C51-43B1-A1A9-11B9DC38478B"]),
                       .unsupported(code: 0))
        XCTAssertEqual(ScooterServices.afterServices(failed: false, found: ["0000D0FE-3C17-D293-8E48-14FE2E4DA212"]), .unsupported(code: 0))
        XCTAssertEqual(ScooterServices.afterCharacteristics(failed: false, found: []), .unsupported(code: -1))
        XCTAssertEqual(ScooterServices.afterCharacteristics(failed: false, found: ["B001", "B002"]), .unsupported(code: -1), "no notify")
        XCTAssertEqual(ScooterServices.afterCharacteristics(failed: false, found: ["B001", "B003"]), .unsupported(code: -1), "no write")
    }

    // MARK: failure lines and the report's SAFE filter

    private func safe(_ text: String) -> Bool { ConnectionReport.safe("12:34:56  " + text) }

    func testFailureLinesAreAndroidsWordsAndTheReportSharesThem() {
        let lines: [(String, String)] = [
            (ConnectionFailureLine.line("Owner identity rejected", reconnect: false, code: 1), "Owner identity rejected (1)"),
            (ConnectionFailureLine.line("Owner check failed", reconnect: false), "Owner check failed"),
            (ConnectionFailureLine.line("Unrecognised scooter", reconnect: false), "Unrecognised scooter"),
            (ConnectionFailureLine.line("Not the saved scooter", reconnect: false), "Not the saved scooter"),
            (ConnectionFailureLine.line("Unsupported firmware", reconnect: false), "Unsupported firmware"),
            (ConnectionFailureLine.line("Unsupported scooter", reconnect: false, code: 0), "Unsupported scooter (0)"),
            (ConnectionFailureLine.line("Timed out", reconnect: true), "Timed out · retrying"),
            (ConnectionFailureLine.line("Send failed", reconnect: true), "Send failed · retrying"),
            (ConnectionFailureLine.line("Signal lost", reconnect: true), "Signal lost · retrying"),
            (ConnectionFailureLine.line("Connection lost", reconnect: true, nativeDrop: true, code: 8), "Connection lost · retrying (8)"),
            (ConnectionFailureLine.line("Connection failed", reconnect: true, code: 10), "Connection failed · retrying (10)"),
            (ConnectionFailureLine.line("Connection lost", reconnect: false), "Connection lost"),
        ]
        for (line, expected) in lines {
            XCTAssertEqual(line, expected)
            XCTAssertTrue(safe(line), "SAFE shares \(line)")
        }
        // Android's words come from the catalog: the keys the connection uses render exactly these.
        for (key, english) in [("ble_owner_rejected", "Owner identity rejected"), ("ble_failed_owner_check", "Owner check failed"),
                               ("ble_failed_send", "Send failed"), ("ble_failed_unrecognised", "Unrecognised scooter"),
                               ("ble_failed_not_saved", "Not the saved scooter"), ("ble_failed_timed_out", "Timed out"),
                               ("ble_failed_unsupported_scooter", "Unsupported scooter"), ("ble_failed_connection", "Connection failed"),
                               ("ble_failed_connection_lost", "Connection lost"), ("ble_failed_signal_lost", "Signal lost")] {
            XCTAssertEqual(TextCatalog.render(key, language: "en"), english, key)
        }
        // A line that names a scooter is never shared.
        XCTAssertFalse(safe("This isn't Commuter: its serial number is different. Nothing was saved."))
    }

    func testTheTransportsReasonsKeepAndroidsWords() {
        XCTAssertEqual(ConnectionFailureLine.key(.NATIVE_DISCONNECT), "ble_failed_connection_lost")
        XCTAssertEqual(ConnectionFailureLine.key(.CONNECT_FAILED), "ble_failed_connection")
        XCTAssertEqual(ConnectionFailureLine.key(.SERVICE_DISCOVERY_FAILED), "ble_failed_connection")
        XCTAssertEqual(ConnectionFailureLine.key(.NOTIFICATION_FAILED), "ble_failed_connection")
        XCTAssertEqual(ConnectionFailureLine.key(.WRITE_FAILED), "ble_failed_send")
        XCTAssertEqual(ConnectionFailureLine.key(.WRITE_TIMEOUT), "ble_failed_send")
        XCTAssertEqual(ConnectionFailureLine.key(.CONNECT_TIMEOUT), "ble_failed_timed_out")
        XCTAssertEqual(ConnectionFailureLine.key(.READ_TIMEOUT), "ble_failed_signal_lost")
    }

    /// A change in flight when the link ended: Android's dropNotice forms, all of which SAFE shares.
    func testADroppedChangeKeepsAndroidsDropForm() {
        let lock = Session.FailedChange(feature: "lock", kind: .set, origin: .user, sent: true)
        XCTAssertEqual(ConnectionFailureLine.line("Connection lost", change: lock, reconnect: true, nativeDrop: true),
                       "Connection lost · change cancelled")
        let proximity = Session.FailedChange(feature: ProximityFollowUp.KEY, kind: .proximity, origin: .user, sent: true)
        XCTAssertEqual(ConnectionFailureLine.line("Send failed", change: proximity, reconnect: true),
                       "Send failed · reconnecting to confirm")
        XCTAssertEqual(ConnectionFailureLine.line("Connection lost", change: proximity, reconnect: true, nativeDrop: true),
                       "Scooter may have restarted Bluetooth · reconnecting to confirm")
        XCTAssertEqual(ConnectionFailureLine.line("Connection lost", change: proximity, reconnect: false),
                       "Connection lost · change not confirmed")
        let release = Session.FailedChange(feature: "release", kind: .release, origin: .user, sent: true)
        XCTAssertEqual(ConnectionFailureLine.line("Connection lost", change: release, reconnect: false), "Connection lost · change not confirmed")
        let guided = Session.FailedChange(feature: ProximityFollowUp.KEY, kind: .proximity, origin: .guidedTest, sent: true)
        XCTAssertEqual(ConnectionFailureLine.line("Signal lost", change: guided, reconnect: true), "Signal lost · change cancelled")
        for line in ["Connection lost · change cancelled", "Send failed · reconnecting to confirm",
                     "Scooter may have restarted Bluetooth · reconnecting to confirm", "Connection lost · change not confirmed"] {
            XCTAssertTrue(safe(line), line)
        }
    }

    // MARK: Data's battery ring, spoken

    func testDatasBatteryRingSpeaksAsAndroids() {
        XCTAssertEqual(StatsOverview.ringDescription(percent: 82, caption: "", charging: false, live: true), "Battery 82 percent")
        XCTAssertEqual(StatsOverview.ringDescription(percent: 82.5, caption: "Last seen", charging: false, live: false),
                       "Battery 83 percent, last seen reading, Last seen", "Math.round, then the last-seen template")
        XCTAssertEqual(StatsOverview.ringDescription(percent: 40, caption: "", charging: true, live: true), "Battery 40 percent, charging")
        XCTAssertEqual(StatsOverview.ringDescription(percent: 40, caption: "", charging: true, live: false),
                       "Battery 40 percent, charging, last seen reading")
        XCTAssertEqual(StatsOverview.ringDescription(percent: nil, caption: "No reading", charging: false, live: false),
                       "Battery not reported, last seen reading, No reading")
        XCTAssertEqual(StatsOverview.ringDescription(percent: 140, caption: "", charging: false, live: true), "Battery not reported",
                       "outside 0 to 100: not reported")
    }

    // MARK: the lock while it isn't live

    private func bar(_ state: ControlPanel.LockBar.State, live: Bool = false) -> ControlPanel.LockBar {
        ControlPanel.LockBar(state: state, live: live, pending: false, pendingLocks: nil, target: nil, note: nil, confirmations: 0)
    }

    func testTheLocksLastKnownWordsAreAndroids() {
        XCTAssertEqual(bar(.locked).accessibilityLabel, "Last known lock state: locked. Reconnect to verify.")
        XCTAssertEqual(bar(.unlocked).accessibilityLabel, "Last known lock state: unlocked. Reconnect to verify.")
        XCTAssertEqual(bar(.unknown).accessibilityLabel, ControlsText.lockSwitchUnavailable, "no state: the switch is unavailable")
        XCTAssertEqual(bar(.locked, live: true).accessibilityLabel, ControlsText.lockSwitchLocked)
        XCTAssertEqual(bar(.unknown).offlineSpoken(compact: false, connectingTo: nil), "Lock state unverified")
        XCTAssertEqual(bar(.unknown).offlineSpoken(compact: true, connectingTo: nil), "Lock state unknown")
        XCTAssertEqual(bar(.locked).offlineSpoken(compact: true, connectingTo: "Commuter"),
                       "Connecting to Commuter. Last known lock state: locked. Reconnect to verify.")
        XCTAssertEqual(bar(.unknown).offlineSpoken(compact: false, connectingTo: ""), "Connecting to your scooter. Lock state unverified")
    }
}
