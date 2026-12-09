// The iPhone screen halves of Android 2.0.8's controls follow-up (#979), against a real (not simulated) link:
// (a) a scooter whose advertised Model ID conflicts with its serial shows the "Limited controls on this model" banner,
// with Identify, on every scooter page (BleController.limitedBanner), and Identify runs for it; a UT5 MAX an
// advertisement disagrees with keeps its controls and has none. (b) group S's unset charge limit ("Default (80%)"),
// freshly read, which the resolver refuses to change from (VALUE_UNKNOWN): its Widgets Setting tile takes the short
// form "80%" as the narrow rung, is muted with no lead accent, and says "unknown value · can't change safely" after its
// value; Clean Home's circle is at 65% and says the same; a tap says the Controls row's words instead of opening the
// page. Not connected, it reads as last seen, never refused; an offered 90% reads as usual.

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class ControlsFollowupAppTests: XCTestCase {
    private var rigs: [FollowupRig] = []

    @MainActor
    private func rig(_ who: (serial: String, pid: String), chargeLimit: UInt8? = nil) -> FollowupRig {
        let r = FollowupRig(serial: who.serial, pid: who.pid, chargeLimit: chargeLimit)
        rigs.append(r)
        return r
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            for r in rigs { r.tearDown() }
            rigs = []
        }
    }

    /// The scooter pages hosted as the app hosts them, and those that drew the banner (and with its Identify).
    @MainActor
    private func bannerPages(_ model: AppModel) -> (shown: [String], withIdentify: [String]) {
        let pages = [HubPages.controls, HubPages.controlsAssists, HubPages.controlsLimits, HubPages.battery,
                     HubPages.batteryModes, HubPages.batteryEstimates, HubPages.lights, HubPages.security]
        var shown: [String] = [], identify: [String] = []
        for page in pages {
            LimitedModelBanner.appearances = 0
            LimitedModelBanner.withIdentify = 0
            let host = UIHostingController(rootView: NavigationStack { AreaRegistry.shared.view(for: Route(page)) }
                .environmentObject(model).environmentObject(Router()))
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 4000))
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.layoutIfNeeded()
            let end = Date().addingTimeInterval(0.6)
            while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            if LimitedModelBanner.appearances > 0 { shown.append(page) }
            if LimitedModelBanner.withIdentify > 0 { identify.append(page) }
            window.isHidden = true
            window.rootViewController = nil
        }
        return (shown, identify)
    }

    // MARK: (a) the banner on an identity conflict

    @MainActor
    func testAnIdentityConflictShowsTheBannerWithIdentifyOnEveryScooterPage() throws {
        let r = rig(FollowupRig.conflict)
        let c = try r.connected()
        let resolved = ModelRegistry.resolve(c.session?.descriptor)
        XCTAssertTrue(resolved.conflict, "the advertised 2538x conflicts with the 2547 serial")
        XCTAssertEqual(resolved.layer, .shared)
        XCTAssertTrue(r.model.limitedModel(c), "BleController.limitedBanner: an identity conflict")
        XCTAssertFalse(r.model.identifyOffered(c), "the Compatibility page's Identify stays modelUnidentified's")
        let all = [HubPages.controls, HubPages.controlsAssists, HubPages.controlsLimits, HubPages.battery,
                   HubPages.batteryModes, HubPages.batteryEstimates, HubPages.lights, HubPages.security]
        let pages = bannerPages(r.model)
        XCTAssertEqual(pages.shown, all, "the banner on every scooter page")
        XCTAssertEqual(pages.withIdentify, all, "always with Identify")
        // Identify reads the advertisement again: the intentional disconnect, then the search.
        XCTAssertNil(r.model.identifyModel())
        XCTAssertEqual(r.transport.identifies, 1)
        XCTAssertEqual(c.phase, .searching)
    }

    @MainActor
    func testAUT5MaxAnAdvertisementDisagreesWithKeepsItsControls() throws {
        let r = rig((serial: "N2538000US0000001", pid: "25471"))
        let c = try r.connected()
        let resolved = ModelRegistry.resolve(c.session?.descriptor)
        XCTAssertTrue(resolved.conflict)
        XCTAssertEqual(resolved.layer, .ut5Max)
        XCTAssertFalse(r.model.limitedModel(c))
        XCTAssertTrue(bannerPages(r.model).shown.isEmpty)
    }

    // MARK: (b) the unset charge limit on Quick access

    private static let full = "Default (80%)"
    private static let spokenRefused = "Default (80%), unknown value · can't change safely"

    @MainActor
    private func unsetLimit() throws -> (FollowupRig, ScooterConnection, ControlPanel.Row) {
        let r = rig(FollowupRig.groupS, chargeLimit: 0)
        let c = try r.connected()
        r.settle()
        let d = try XCTUnwrap(c.session?.decision("charge_limit"))
        XCTAssertEqual(d.variant?.id, "charge_limit.oem")
        XCTAssertEqual(d.reason, .valueUnknown, "a real scooter's fresh unset limit: the resolver won't change from it")
        let row = try XCTUnwrap(CleanHomeQuickLogic.row(c, "charge_limit"))
        XCTAssertEqual(row.current, 0)
        XCTAssertEqual(row.currentText, Self.full)
        return (r, c, row)
    }

    @MainActor
    func testTheRefusedSentinelsTileIsMutedAndSaysWhy() throws {
        let (_, c, row) = try unsetLimit()
        let look = SettingTile.controlLook(row, c.controls, units: UnitPreferences.unitsDefault,
                                           variant: c.controlVariant("charge_limit"), decision: c.session?.decision("charge_limit"))
        XCTAssertEqual(look.value, Self.full, "shown by its label")
        XCTAssertEqual(look.short, "80%", "the narrow rung after the full label")
        XCTAssertTrue(look.live)
        XCTAssertTrue(look.refused, "muted, with no lead accent, at 65%")
        XCTAssertFalse(look.unreadable)
        XCTAssertEqual(SettingTile.spokenValue(look), Self.spokenRefused, "the Controls row's words, as Android's tile")
    }

    @MainActor
    func testTheRefusedSentinelsCircleIsDimmedAndSaysWhy() throws {
        let (_, c, _) = try unsetLimit()
        let entry = try XCTUnwrap(QuickAccessActions.find("feature:charge_limit"))
        let item = CleanHomeQuickLogic.item(entry.id, entry, connection: c, recording: false)
        XCTAssertTrue(item.dimmed, "at 65%")
        XCTAssertEqual(item.spokenState, Self.spokenRefused)
        XCTAssertFalse(item.unreadable)
        // The Widgets Shortcuts square: at 65%, said the same way.
        XCTAssertEqual(ShortcutsWidget.refusedWords(entry, c), Self.spokenRefused)
    }

    @MainActor
    func testATapOnTheRefusedSentinelSaysWhyInsteadOfOpening() throws {
        let (r, c, _) = try unsetLimit()
        var opened: [String] = []
        CleanHomeQuickLogic.perform("feature:charge_limit", connection: c, rides: r.model.rides, open: { opened.append($0) })
        XCTAssertEqual(opened, [], "no page whose choices it would refuse")
        XCTAssertEqual(r.model.rides.message?.text, "Unknown value · can't change safely", "the Controls row's words")
    }

    /// The same tile once the scooter holds an offered limit: a plain value that opens its page; and not connected, the
    /// unset 0 is last seen, never refused.
    @MainActor
    func testAnOfferedLimitAndALastSeenOneAreNotRefused() throws {
        let (r, c, _) = try unsetLimit()
        r.transport.scooter?.replies[.vehicle]?[FollowupRig.chargeLimitByte + 1] = 90
        r.settle()
        let row = try XCTUnwrap(CleanHomeQuickLogic.row(c, "charge_limit"))
        XCTAssertEqual(row.current, 90)
        let look = SettingTile.controlLook(row, c.controls, units: UnitPreferences.unitsDefault,
                                           variant: c.controlVariant("charge_limit"), decision: c.session?.decision("charge_limit"))
        XCTAssertFalse(look.refused)
        XCTAssertNil(look.short)
        XCTAssertEqual(SettingTile.spokenValue(look), "90%")
        var opened: [String] = []
        CleanHomeQuickLogic.perform("feature:charge_limit", connection: c, rides: r.model.rides, open: { opened.append($0) })
        XCTAssertEqual(opened.count, 1, "an offered limit opens its page")

        r.transport.scooter?.replies[.vehicle]?[FollowupRig.chargeLimitByte + 1] = 0
        r.settle()
        c.close()
        r.flushMain()
        let kept = try XCTUnwrap(CleanHomeQuickLogic.row(c, "charge_limit"))
        XCTAssertEqual(kept.current, 0)
        let offline = SettingTile.controlLook(kept, c.controls, units: UnitPreferences.unitsDefault,
                                              variant: c.controlVariant("charge_limit"), decision: c.session?.decision("charge_limit"))
        XCTAssertFalse(offline.refused, "not connected: last seen, not refused")
        XCTAssertEqual(offline.short, "80%", "the short form needs no connection")
        XCTAssertFalse(SettingTile.spokenValue(offline).contains("can't change"))
        let entry = try XCTUnwrap(QuickAccessActions.find("feature:charge_limit"))
        XCTAssertFalse(CleanHomeQuickLogic.item(entry.id, entry, connection: c, recording: false).spokenState?.contains("can't change") ?? false)
        XCTAssertNil(ShortcutsWidget.refusedWords(entry, c))
    }
}
