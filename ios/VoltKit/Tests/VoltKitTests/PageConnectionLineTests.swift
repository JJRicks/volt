// Android's HubPagesTest.connectionLine, case for case, and the line's words (MainActivity.connectionRungs,
// main_status_description*) in English.

import XCTest
@testable import VoltKit

final class PageConnectionLineTests: XCTestCase {
    func testEveryPageKindByEveryConnectionState() {
        let subjects = [HubPages.ride, HubPages.battery, HubPages.controls, HubPages.lights, HubPages.security, HubPages.service, HubPages.data, HubPages.search]
        let subPages = [HubPages.batteryModes, HubPages.batteryHistory, HubPages.rideRides, HubPages.rideRecording, HubPages.serviceCompatibility, HubPages.dataStorage]
        let appPages = [HubPages.settings, HubPages.settingsHome, HubPages.settingsUnits, HubPages.settingsScooters, HubPages.settingsDeveloper, HubPages.settingsAbout]
        for state in ["connected", "disconnected", "connecting", "searching", "Bluetooth off", "release held"] {
            let connected = state == "connected"
            XCTAssertTrue(HubPages.headerConnectionLine(HubPages.home, connected: connected), "Home keeps its own line: \(state)")
            for page in subjects + subPages {
                XCTAssertEqual(HubPages.headerConnectionLine(page, connected: connected), !connected, "\(page) \(state)")
            }
            for page in appPages {
                XCTAssertFalse(HubPages.headerConnectionLine(page, connected: connected), "\(page) never shows the line: \(state)")
            }
        }
        for page in HubPages.all {
            XCTAssertEqual(HubPages.appPage(page), HubPages.path(page).contains(HubPages.settings), page)
            if page == HubPages.home || HubPages.appPage(page) { continue }
            XCTAssertFalse(HubPages.headerConnectionLine(page, connected: true), "Connected: no line and no gap: \(page)")
            XCTAssertTrue(HubPages.headerConnectionLine(page, connected: false), "Not connected: the line: \(page)")
        }
        XCTAssertFalse(HubPages.headerConnectionLine("more", connected: false), "More (Settings): never")
        XCTAssertTrue(HubPages.headerConnectionLine("stats", connected: false), "Live Stats (Data): not connected")
        let walk = [false, true, false, true].map { HubPages.headerConnectionLine(HubPages.battery, connected: $0) }
        XCTAssertEqual(walk, [true, false, true, false], "Drop, connect, drop, connect on an open page")
    }

    func testTheLinesWords() {
        XCTAssertEqual(PageConnectionLine.rungs(connecting: true, lastSeen: "2:49 AM"), ["Connecting"], "Connecting, beside its spinner")
        XCTAssertEqual(PageConnectionLine.rungs(connecting: false, lastSeen: nil), ["Disconnected", "Disconnected"])
        XCTAssertEqual(PageConnectionLine.rungs(connecting: false, lastSeen: "2:49 AM"),
                       ["Disconnected · last seen 2:49 AM", "Disconnected · 2:49 AM", "Disconnected", "Disconnected"])
        XCTAssertEqual(PageConnectionLine.spoken(connecting: false, lastSeenFull: "Dec 2, 2:49 AM"),
                       "Disconnected, last connected Dec 2, 2:49 AM. Connection details")
        XCTAssertEqual(PageConnectionLine.spoken(connecting: true, lastSeenFull: "Dec 2, 2:49 AM"), "Connecting. Connection details")
        XCTAssertEqual(PageConnectionLine.spoken(connecting: false, lastSeenFull: nil), "Disconnected. Connection details")
    }
}
