// Lane P7's sizes and rules against Android's: Settings' index rows (MoreScreen.indexRow, SettingsRows 48 dp / 8 dp)
// and the rows of Settings' own pages (MoreScreen.row, 58 dp / 9 dp with a 34 dp icon tile), measured as laid out;
// My scooters' link words (refreshProfiles); About's permission states (refreshPermissions); the bundled notices.

import CoreBluetooth
import CoreLocation
import SwiftUI
import UserNotifications
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class SettingsIndexLayoutTests: XCTestCase {
    /// The height SwiftUI gives a row at a width, at the default text size.
    private func height<V: View>(_ view: V, width: CGFloat) -> CGFloat {
        // No NavigationStack around it (a stack takes all the height offered); the row at its own height.
        let host = UIHostingController(rootView: view.fixedSize(horizontal: false, vertical: true).environmentObject(Router()))
        return host.sizeThatFits(in: CGSize(width: width, height: 1000)).height
    }

    func testRowSizesAreAndroids() {
        XCTAssertEqual(VoltMetrics.indexRowMinHeight, 48)
        XCTAssertEqual(VoltMetrics.indexRowPaddingVertical, 8)
        XCTAssertEqual(VoltMetrics.indexRowMinHeight, CGFloat(SettingsRows.minHeightDp))
        XCTAssertEqual(VoltMetrics.indexRowPaddingVertical, CGFloat(SettingsRows.padDp))
        XCTAssertEqual(VoltMetrics.moreRowMinHeight, 58)
        XCTAssertEqual(VoltMetrics.moreRowPaddingVertical, 9)
        XCTAssertEqual(VoltMetrics.moreRowIcon, 34)
        XCTAssertEqual(SettingsRowStyle.setting.minHeight, 56)
    }

    /// P9 docket row 9: MoreScreen.reportLink under Settings' version footer (and on Service › Issue reports), 13.5 sp
    /// medium in the accent, at least 48 dp tall with 16 dp at each side: one line at every width is the 48.
    func testReportAnIssueLinkIsAndroids() {
        XCTAssertEqual(IssueReportLink.type, VoltTypeSpec(.medium, 13.5, .footnote))
        XCTAssertEqual(IssueReportLink.minHeight, 48)
        XCTAssertEqual(IssueReportLink.sidePadding, 16)
        for width: CGFloat in [375, 393, 440] {
            XCTAssertEqual(height(IssueReportLink(), width: width), 48, accuracy: 0.5, "Report an issue at \(width)")
        }
    }

    func testRowHeightsAsLaidOut() {
        // Android at text scale 1: a one-line row is its minimum (the words and padding are shorter), at every width.
        for width: CGFloat in [375, 393, 440] {
            let index = height(SettingsLinkRow(title: "Home style", value: "Clean", style: .index, route: .settings), width: width)
            XCTAssertEqual(index, 48, accuracy: 0.5, "index row at \(width)")
            let toggle = height(SettingsToggleRow(title: "Haptic feedback", style: .index, isOn: .constant(true)), width: width)
            XCTAssertEqual(toggle, 48, accuracy: 0.5, "index switch row at \(width)")
            let more = height(SettingsActionRow(title: "Licenses & attribution", style: .more, icon: "copy") {}, width: width)
            XCTAssertEqual(more, 58, accuracy: 0.5, "About row at \(width)")
            let setting = height(SettingsLinkRow(title: "Units", route: .units), width: width)
            XCTAssertEqual(setting, 56, accuracy: 0.5, "setting row at \(width)")
        }
    }

    func testMyScootersLinkWords() {
        XCTAssertEqual(SettingsView.link(nil), .disconnected)
        XCTAssertEqual(SettingsView.link(.ready), .connected)
        // #754 F06: Bluetooth off, not allowed or missing is Android's DISCONNECTED: "not connected".
        for phase: ScooterConnection.Phase in [.idle, .closed, .stopped("x"), .waitingForBluetooth(.off), .waitingForBluetooth(.unauthorized),
                                               .waitingForBluetooth(.unsupported)] {
            XCTAssertEqual(SettingsView.link(phase), .disconnected, "\(phase)")
        }
        for phase: ScooterConnection.Phase in [.searching, .connecting, .reconnecting, .checkingOwner, .opening, .waitingForBluetooth(.unknown),
                                               .waitingForBluetooth(.ready)] {
            XCTAssertEqual(SettingsView.link(phase), .connecting, "\(phase)")
        }
    }

    func testLanguageRowShowsWithTheTenLanguages() {
        XCTAssertTrue(AppLanguages.offered(), "Android's ten languages ship: Settings has its Language row")
    }

    func testPermissionStates() {
        XCTAssertEqual(AboutPermissions.bluetooth(.allowedAlways), .init(words: "Allowed", good: true))
        for auth: CBManagerAuthorization in [.notDetermined, .denied, .restricted] {
            XCTAssertEqual(AboutPermissions.bluetooth(auth), .init(words: "Not allowed", good: false))
        }
        XCTAssertEqual(AboutPermissions.location(.authorizedWhenInUse, precise: true), .init(words: "Allowed", good: true))
        XCTAssertEqual(AboutPermissions.location(.authorizedAlways, precise: false), .init(words: "Approximate", good: true))
        XCTAssertEqual(AboutPermissions.location(.denied, precise: true), .init(words: "Not allowed", good: false))
        XCTAssertEqual(AboutPermissions.location(.notDetermined, precise: false), .init(words: "Not allowed", good: false))
        XCTAssertEqual(AboutPermissions.notifications(.authorized), .init(words: "Allowed", good: true))
        XCTAssertEqual(AboutPermissions.notifications(.provisional), .init(words: "Allowed", good: true))
        XCTAssertEqual(AboutPermissions.notifications(.denied), .init(words: "Off", good: false))
    }

    /// #754 F03: a permission row asks iOS while iOS has never asked; after that it opens iOS's Settings.
    func testPermissionRowsAskFirst() {
        XCTAssertTrue(AboutPermissions.asks(CBManagerAuthorization.notDetermined))
        for auth: CBManagerAuthorization in [.allowedAlways, .denied, .restricted] { XCTAssertFalse(AboutPermissions.asks(auth)) }
        XCTAssertTrue(AboutPermissions.asks(CLAuthorizationStatus.notDetermined))
        for status: CLAuthorizationStatus in [.authorizedWhenInUse, .authorizedAlways, .denied, .restricted] {
            XCTAssertFalse(AboutPermissions.asks(status))
        }
    }

    /// #754 F04: Connect selected scooter says why when Bluetooth can't be used.
    func testConnectSaysWhyBluetoothIsUnusable() {
        XCTAssertEqual(AboutPermissions.bluetoothWords(.off), L.bluetoothOff)
        XCTAssertEqual(AboutPermissions.bluetoothWords(.unauthorized), L.bluetoothDenied)
        XCTAssertEqual(AboutPermissions.bluetoothWords(.unsupported), L.bluetoothUnsupported)
        XCTAssertNil(AboutPermissions.bluetoothWords(.ready))
        XCTAssertNil(AboutPermissions.bluetoothWords(.unknown))
    }

    /// #875 r1: Bluetooth is refused when the hub says so, or when iOS does and the hub never started (a relaunch with
    /// no saved scooter leaves it unknown); the rows and the Allow card read this one rule.
    func testBluetoothRefusedReadsTheHubOrIOS() {
        XCTAssertTrue(SetupChecklist.bluetoothRefused(.unauthorized, authorization: .allowedAlways))
        XCTAssertTrue(SetupChecklist.bluetoothRefused(.unknown, authorization: .denied))
        XCTAssertTrue(SetupChecklist.bluetoothRefused(.unknown, authorization: .restricted))
        XCTAssertFalse(SetupChecklist.bluetoothRefused(.unknown, authorization: .notDetermined))
        XCTAssertFalse(SetupChecklist.bluetoothRefused(.ready, authorization: .allowedAlways))
        XCTAssertFalse(SetupChecklist.bluetoothRefused(.off, authorization: .allowedAlways), "off is the hint, not Allow")
        // #886 r1: My scooters and About's Connect, while simulating: nothing refused (the simulation has no radio).
        XCTAssertFalse(SetupChecklist.bluetoothRefused(.unauthorized, simulating: true, authorization: .denied))
        XCTAssertTrue(SetupChecklist.bluetoothRefused(.unknown, simulating: false, authorization: .denied))
        XCTAssertFalse(SetupChecklist.bluetoothRefused(.ready, simulating: false, authorization: .allowedAlways))
    }

    func testFullNoticesAreTheBundledLicences() {
        let files = FullNoticesView.files()
        XCTAssertEqual(files.map(\.name), ["Saira OFL"])
        XCTAssertTrue(files[0].text.hasPrefix("Copyright"), files[0].text.prefix(40).description)
    }

    func testFirmwareRefusalIsAndroids() {
        XCTAssertEqual(L.failure(.unsupportedFirmware), "Unsupported firmware")
    }

    /// About's Connect selected scooter (#754 review): no words for the simulation (it stays), and while Bluetooth
    /// hasn't answered yet the words wait for its first answer.
    func testAboutConnectAnswers() {
        XCTAssertEqual(AboutView.connectAnswer(.noScooter, .ready), .open([.settings, .scooters]))
        XCTAssertEqual(AboutView.connectAnswer(.notConfigured, .off), .open([.settings]))
        XCTAssertEqual(AboutView.connectAnswer(.simulation, .off), .nothing, "never 'Bluetooth is off' for the simulation")
        XCTAssertEqual(AboutView.connectAnswer(.alreadyConnecting, .unknown), .waitForBluetooth)
        XCTAssertEqual(AboutView.connectAnswer(.connecting(UUID()), .off), .say(L.bluetoothOff))
        XCTAssertEqual(AboutView.connectAnswer(.connecting(UUID()), .ready), .nothing)
    }
}
