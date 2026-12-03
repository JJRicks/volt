// Ports of tests/HubSummariesTest.java and tests/HomeQuickActionsTest.java (its BackupRegistry rule is the prefs
// registry's own test on the iPhone; its read-only list check has no Swift counterpart: Swift arrays are values).
import Foundation
import XCTest
@testable import VoltKit

final class HubSummariesTests: XCTestCase {
    func testLights() {
        XCTAssertEqual(HubSummaries.lights(autoOffered: true, tailLight: 0, autoSensor: 1), .auto)
        XCTAssertEqual(HubSummaries.lights(autoOffered: true, tailLight: nil, autoSensor: 1), .auto)
        XCTAssertEqual(HubSummaries.lights(autoOffered: true, tailLight: 1, autoSensor: 0), .on)
        XCTAssertNil(HubSummaries.lights(autoOffered: true, tailLight: 1, autoSensor: nil))
        XCTAssertNil(HubSummaries.lights(autoOffered: true, tailLight: 0, autoSensor: nil))
        XCTAssertEqual(HubSummaries.lights(autoOffered: true, tailLight: 0, autoSensor: 0), .off)
        XCTAssertNil(HubSummaries.lights(autoOffered: true, tailLight: nil, autoSensor: 0))
        XCTAssertNil(HubSummaries.lights(autoOffered: true, tailLight: nil, autoSensor: nil))
        XCTAssertEqual(HubSummaries.lights(autoOffered: false, tailLight: 1, autoSensor: nil), .on)
        XCTAssertEqual(HubSummaries.lights(autoOffered: false, tailLight: 0, autoSensor: nil), .off)
        XCTAssertEqual(HubSummaries.lights(autoOffered: false, tailLight: 1, autoSensor: 1), .on)
        XCTAssertNil(HubSummaries.lights(autoOffered: false, tailLight: nil, autoSensor: nil))
        XCTAssertNil(HubSummaries.lights(autoOffered: false, tailLight: nil, autoSensor: 1))
        XCTAssertNil(HubSummaries.lights(autoOffered: false, tailLight: 2, autoSensor: nil))
        XCTAssertNil(HubSummaries.lights(autoOffered: true, tailLight: 2, autoSensor: 0))
        XCTAssertNil(HubSummaries.lights(autoOffered: true, tailLight: 1, autoSensor: 2))
        XCTAssertNil(HubSummaries.lights(autoOffered: true, tailLight: 0, autoSensor: -1))
        XCTAssertEqual(HubSummaries.lights(autoOffered: false, tailLight: 1, autoSensor: 2), .on)
        XCTAssertEqual(HubSummaries.toggle(1), true); XCTAssertEqual(HubSummaries.toggle(0), false)
        for v in [nil, 2, -1, 255] as [Int?] { XCTAssertNil(HubSummaries.toggle(v)) }
    }

    private func liveLevel(_ number: Double, _ live: Bool) -> Int? {
        HubSummaries.live(number, live).map { Int(($0 + 0.5).rounded(.down)) }
    }

    func testBattery() {
        let limit = HubSummaries.battery(limitOffered: true, limit: 80, level: 55, charging: false)
        XCTAssertEqual(limit, HubSummaries.Battery(percent: 80, limit: true, charging: false))
        XCTAssertEqual(HubSummaries.battery(limitOffered: true, limit: 90, level: nil, charging: true), HubSummaries.Battery(percent: 90, limit: true, charging: true))
        XCTAssertEqual(HubSummaries.battery(limitOffered: false, limit: nil, level: 64, charging: true), HubSummaries.Battery(percent: 64, limit: false, charging: true))
        XCTAssertNil(HubSummaries.battery(limitOffered: true, limit: nil, level: 64, charging: false))
        XCTAssertNil(HubSummaries.battery(limitOffered: false, limit: 80, level: nil, charging: false))
        XCTAssertNil(HubSummaries.battery(limitOffered: false, limit: nil, level: 101, charging: false))
        XCTAssertNil(HubSummaries.battery(limitOffered: false, limit: nil, level: -1, charging: false))
        XCTAssertNotNil(HubSummaries.battery(limitOffered: false, limit: nil, level: 0, charging: false))
        XCTAssertNotNil(HubSummaries.battery(limitOffered: false, limit: nil, level: 100, charging: false))
        XCTAssertNil(HubSummaries.battery(limitOffered: true, limit: 80, level: 55, charging: nil))
        XCTAssertNil(HubSummaries.battery(limitOffered: false, limit: nil, level: 72, charging: nil))
        XCTAssertNil(HubSummaries.battery(limitOffered: false, limit: nil, level: liveLevel(60, false), charging: true))
        XCTAssertEqual(HubSummaries.battery(limitOffered: false, limit: nil, level: liveLevel(59.6, true), charging: true)?.percent, 60)
        XCTAssertNotNil(HubSummaries.battery(limitOffered: true, limit: 80, level: liveLevel(60, false), charging: true))
        XCTAssertEqual(HubSummaries.live(64, true), 64); XCTAssertNil(HubSummaries.live(64, false)); XCTAssertNil(HubSummaries.live(nil, true))
        XCTAssertNil(HubSummaries.live(.nan, true)); XCTAssertNil(HubSummaries.live(.infinity, true))
        let oem = ModelRegistry.oemChargeLimit
        XCTAssertNil(HubSummaries.known(oem, 0))
        XCTAssertNil(HubSummaries.battery(limitOffered: true, limit: HubSummaries.known(oem, 0), level: 55, charging: false))
        XCTAssertEqual(HubSummaries.known(oem, 80), 80); XCTAssertEqual(HubSummaries.known(oem, 100), 100)
        XCTAssertNil(HubSummaries.known(oem, 83)); XCTAssertNil(HubSummaries.known(oem, nil))
        XCTAssertEqual(HubSummaries.known(nil, 0), 0)
    }

    func testBatteryCardAndFacts() {
        XCTAssertEqual(HubSummaries.card(charging: true, levelLive: true, limit: nil), .charging)
        XCTAssertEqual(HubSummaries.card(charging: true, levelLive: true, limit: 90), .chargingToLimit)
        XCTAssertEqual(HubSummaries.card(charging: true, levelLive: true, limit: 101), .charging)
        XCTAssertEqual(HubSummaries.card(charging: true, levelLive: true, limit: -1), .charging)
        XCTAssertEqual(HubSummaries.card(charging: false, levelLive: true, limit: 90), .notCharging)
        XCTAssertEqual(HubSummaries.card(charging: false, levelLive: true, limit: nil), .notCharging)
        XCTAssertNil(HubSummaries.card(charging: nil, levelLive: true, limit: 90))
        XCTAssertNil(HubSummaries.card(charging: true, levelLive: false, limit: 90))
        XCTAssertNil(HubSummaries.card(charging: false, levelLive: false, limit: nil))
        XCTAssertEqual(HubSummaries.health(97, live: true), 97); XCTAssertEqual(HubSummaries.health(96.6, live: true), 97)
        XCTAssertEqual(HubSummaries.health(100, live: true), 100); XCTAssertEqual(HubSummaries.health(1, live: true), 1)
        XCTAssertNil(HubSummaries.health(97, live: false)); XCTAssertNil(HubSummaries.health(nil, live: true))
        for v in [0, 101, -3, .nan, .infinity] as [Double] { XCTAssertNil(HubSummaries.health(v, live: true)) }
        XCTAssertEqual(HubSummaries.packTemperature(23, live: true), 23); XCTAssertEqual(HubSummaries.packTemperature(-5, live: true), -5)
        XCTAssertEqual(HubSummaries.packTemperature(-40, live: true), -40); XCTAssertEqual(HubSummaries.packTemperature(100, live: true), 100)
        XCTAssertNil(HubSummaries.packTemperature(23, live: false)); XCTAssertNil(HubSummaries.packTemperature(nil, live: true))
        for v in [-41, 101, .nan] as [Double] { XCTAssertNil(HubSummaries.packTemperature(v, live: true)) }
    }

    func testControlsSecurityService() {
        XCTAssertEqual(HubSummaries.cruise(1), true); XCTAssertEqual(HubSummaries.cruise(0), false)
        XCTAssertNil(HubSummaries.cruise(nil)); XCTAssertNil(HubSummaries.cruise(2)); XCTAssertNil(HubSummaries.cruise(-1))
        XCTAssertNil(HubSummaries.known(ModelRegistry.oemCruise, 2))
        XCTAssertEqual(HubSummaries.cruise(HubSummaries.known(ModelRegistry.oemCruise, 1)), true)
        XCTAssertNil(HubSummaries.known(ModelRegistry.oemTail, 3)); XCTAssertNil(HubSummaries.known(ModelRegistry.oemAuto, 3))
        XCTAssertEqual(HubSummaries.driveMode(Telemetry.drivingModeLabel(productId: 2538, code: 3)), "SPORT")
        let raw = Telemetry.drivingModeLabel(productId: 0, code: 7)
        XCTAssertTrue(raw.hasSuffix("(raw)")); XCTAssertNil(HubSummaries.driveMode(raw))
        XCTAssertNil(HubSummaries.driveMode(Telemetry.drivingModeLabel(productId: 2538, code: nil)))
        XCTAssertNil(HubSummaries.driveMode(nil)); XCTAssertNil(HubSummaries.driveMode(""))
        XCTAssertNil(HubSummaries.driveMode(Telemetry.drivingModeLabel(productId: 2538, code: HubSummaries.live(3, false))))
        XCTAssertEqual(HubSummaries.driveMode(Telemetry.drivingModeLabel(productId: 2538, code: HubSummaries.live(3, true))), "SPORT")
        XCTAssertEqual(HubSummaries.security(pin: true, proximity: false), HubSummaries.Security(pin: true, proximity: false))
        XCTAssertNil(HubSummaries.security(pin: nil, proximity: true)); XCTAssertNil(HubSummaries.security(pin: false, proximity: nil))
        XCTAssertEqual(HubSummaries.service(on: false, due: 3, soon: 1), .off); XCTAssertEqual(HubSummaries.service(on: false, due: 0, soon: 0), .off)
        XCTAssertEqual(HubSummaries.service(on: true, due: 1, soon: 2), .due)
        XCTAssertEqual(HubSummaries.service(on: true, due: 0, soon: 2), .soon)
        XCTAssertEqual(HubSummaries.service(on: true, due: 0, soon: 0), .clear)
    }

    func testRide() {
        XCTAssertEqual(HubSummaries.rideLine(recording: true), .recording)
        XCTAssertEqual(HubSummaries.rideLine(recording: false), .lastRide)
        let every: Int64 = 30_000
        XCTAssertFalse(HubSummaries.rescanRides(recording: true, ended: false, known: false, sinceMs: every * 2, everyMs: every))
        XCTAssertFalse(HubSummaries.rescanRides(recording: true, ended: true, known: true, sinceMs: every * 2, everyMs: every))
        XCTAssertTrue(HubSummaries.rescanRides(recording: false, ended: true, known: true, sinceMs: 0, everyMs: every))
        XCTAssertTrue(HubSummaries.rescanRides(recording: false, ended: false, known: false, sinceMs: 0, everyMs: every))
        XCTAssertFalse(HubSummaries.rescanRides(recording: false, ended: false, known: true, sinceMs: every - 1, everyMs: every))
        XCTAssertTrue(HubSummaries.rescanRides(recording: false, ended: false, known: true, sinceMs: every, everyMs: every))
        let saved: Int64 = 1_700_000_000_000
        XCTAssertTrue(HubSummaries.takeFoundRide(recording: false, ownEndMs: nil, foundEndMs: saved))
        XCTAssertTrue(HubSummaries.takeFoundRide(recording: false, ownEndMs: saved - 60_000, foundEndMs: saved))
        XCTAssertFalse(HubSummaries.takeFoundRide(recording: false, ownEndMs: saved, foundEndMs: saved))
        XCTAssertFalse(HubSummaries.takeFoundRide(recording: false, ownEndMs: saved, foundEndMs: saved - 60_000))
        XCTAssertFalse(HubSummaries.takeFoundRide(recording: false, ownEndMs: nil, foundEndMs: nil))
        XCTAssertFalse(HubSummaries.takeFoundRide(recording: false, ownEndMs: saved, foundEndMs: nil))
        XCTAssertFalse(HubSummaries.takeFoundRide(recording: true, ownEndMs: nil, foundEndMs: saved))
    }
}

final class HomeQuickActionsTests: XCTestCase {
    private let max = "feature:maximum_speed", cruise = "feature:cruise_control"
    private func offers(_ keys: String...) -> (String) -> Bool { { keys.contains($0) } }

    func testCleanOnly() {
        XCTAssertTrue(HomeQuickActions.known(HomeQuickActions.riding) && HomeQuickActions.known(HomeQuickActions.record))
        XCTAssertNil(QuickAccessActions.find(HomeQuickActions.riding)); XCTAssertNil(QuickAccessActions.find(HomeQuickActions.record))
        XCTAssertTrue(HomeQuickActions.cleanOnly("riding") && HomeQuickActions.cleanOnly("record") && HomeQuickActions.cleanOnly("charge_alerts"))
        XCTAssertFalse(HomeQuickActions.cleanOnly("rides"))
        XCTAssertNotNil(QuickAccessActions.find(HomeQuickActions.chargeAlerts))
        for entry in QuickAccessActions.catalog() { XCTAssertTrue(HomeQuickActions.known(entry.id), entry.id) }
        XCTAssertFalse(HomeQuickActions.known("bogus")); XCTAssertFalse(HomeQuickActions.known(nil)); XCTAssertFalse(HomeQuickActions.known(""))
        XCTAssertFalse(HomeQuickActions.iconRiding.isEmpty || HomeQuickActions.iconRecord.isEmpty || HomeQuickActions.iconChargeAlerts.isEmpty)
    }

    func testStartsAndEndsRide() {
        XCTAssertTrue(HomeQuickActions.endsRide(HomeQuickActions.record, recording: true))
        XCTAssertFalse(HomeQuickActions.endsRide(HomeQuickActions.record, recording: false))
        XCTAssertFalse(HomeQuickActions.endsRide(HomeQuickActions.riding, recording: true) || HomeQuickActions.endsRide("rides", recording: true))
        XCTAssertTrue(HomeQuickActions.startsRide(HomeQuickActions.record, recording: false))
        XCTAssertFalse(HomeQuickActions.startsRide(HomeQuickActions.record, recording: true))
        XCTAssertFalse(HomeQuickActions.startsRide(HomeQuickActions.riding, recording: false) || HomeQuickActions.startsRide("rides", recording: false))
        for recording in [false, true] {
            XCTAssertNotEqual(HomeQuickActions.startsRide(HomeQuickActions.record, recording: recording),
                              HomeQuickActions.endsRide(HomeQuickActions.record, recording: recording))
        }
    }

    func testDefaults() {
        let ut5 = HomeQuickActions.defaults(chargeDoneOffered: true, chargeAlertsOffered: false,
                                            controlOffered: offers("cruise_control", "traction_control", "maximum_speed", "timed_charging"))
        XCTAssertEqual(ut5, ["riding", "record", "charge_done_by", cruise])
        XCTAssertFalse(ut5.contains("lights")); XCTAssertFalse(ut5.contains(max))
        XCTAssertEqual(HomeQuickActions.defaults(chargeDoneOffered: false, chargeAlertsOffered: true, controlOffered: offers("cruise_control")),
                       ["riding", "record", "charge_alerts", cruise])
        XCTAssertEqual(HomeQuickActions.defaults(chargeDoneOffered: true, chargeAlertsOffered: true, controlOffered: offers("cruise_control"))[2], "charge_done_by")
        XCTAssertEqual(HomeQuickActions.defaults(chargeDoneOffered: false, chargeAlertsOffered: false, controlOffered: offers("cruise_control", "traction_control")),
                       ["riding", "record", cruise, "feature:traction_control"])
        XCTAssertEqual(HomeQuickActions.defaults(chargeDoneOffered: true, chargeAlertsOffered: false, controlOffered: offers("traction_control", "hill_start_assist"))[3],
                       "feature:hill_start_assist")
        XCTAssertEqual(HomeQuickActions.defaults(chargeDoneOffered: true, chargeAlertsOffered: false, controlOffered: offers("parking_assist", "traction_control"))[3],
                       "feature:traction_control")
        XCTAssertEqual(HomeQuickActions.defaults(chargeDoneOffered: true, chargeAlertsOffered: false, controlOffered: offers("parking_assist"))[3], "feature:parking_assist")
        XCTAssertEqual(HomeQuickActions.defaults(chargeDoneOffered: true, chargeAlertsOffered: false, controlOffered: offers("maximum_speed", "headlight", "acceleration"))[3], "rides")
        XCTAssertEqual(HomeQuickActions.defaults(chargeDoneOffered: false, chargeAlertsOffered: false, controlOffered: nil), ["riding", "record", "rides", "controls"])
        for key in HomeQuickActions.controlOrder {
            let feature = ScooterCommands.feature(key)
            XCTAssertTrue(feature != nil && !feature!.sensitive, key)
            XCTAssertTrue(HomeQuickActions.known(QuickAccessActions.featurePrefix + key), key)
        }
        for key in ["maximum_speed", "dual_drive", "acceleration"] { XCTAssertFalse(HomeQuickActions.controlOrder.contains(key)) }
        XCTAssertFalse(HomeQuickActions.known("driving_mode") || HomeQuickActions.known(QuickAccessActions.featurePrefix + "driving_mode"))
        let predicates: [((String) -> Bool)?] = [nil, { _ in true }, { _ in false }, { $0 == "hill_descent_control" }]
        for a in [false, true] {
            for b in [false, true] {
                for p in predicates {
                    let ids = HomeQuickActions.defaults(chargeDoneOffered: a, chargeAlertsOffered: b, controlOffered: p)
                    XCTAssertEqual(ids.count, 4); XCTAssertEqual(Set(ids).count, 4)
                    XCTAssertTrue(ids.allSatisfy { HomeQuickActions.known($0) })
                    XCTAssertEqual(Array(ids.prefix(2)), ["riding", "record"])
                }
            }
        }
    }

    func testNormalize() {
        let d = HomeQuickActions.defaults(chargeDoneOffered: true, chargeAlertsOffered: false, controlOffered: offers("cruise_control"))
        XCTAssertEqual(HomeQuickActions.normalize(nil, d), d)
        XCTAssertEqual(HomeQuickActions.normalize(["lights", "stats", "record", "rides"], d), ["lights", "stats", "record", "rides"])
        XCTAssertEqual(HomeQuickActions.normalize(["lights", "bogus", "lights"], d), ["lights", "riding", "record", "charge_done_by"])
        XCTAssertEqual(HomeQuickActions.normalize(["a", "b", "c", "d", "lights", "stats", "rides", "controls", "more:App"], d), ["lights", "stats", "rides", "controls"])
        XCTAssertEqual(HomeQuickActions.normalize([], nil), QuickAccessActions.defaultIds)
        XCTAssertEqual(HomeQuickActions.normalize(["riding"], ["riding"]), ["riding", "lights", "controls", "stats"])
    }

    func testStorage() {
        XCTAssertEqual(HomeQuickActions.key("abc-1"), "home_quick_v1_abc-1")
        let four = ["riding", "section:Line lights", "feature:maximum_speed", "more:App"]
        XCTAssertEqual(HomeQuickActions.encode(four), "riding,section:Line lights,feature:maximum_speed,more:App")
        XCTAssertEqual(HomeQuickActions.parse(HomeQuickActions.encode(four)), four)
        XCTAssertNil(HomeQuickActions.parse(nil)); XCTAssertNil(HomeQuickActions.parse(" ")); XCTAssertNil(HomeQuickActions.parse(",,"))
        XCTAssertEqual(HomeQuickActions.parse(" lights , stats "), ["lights", "stats"])
        XCTAssertEqual(HomeQuickActions.encode(["lights", "a,b", "", "stats"]), "lights,stats")
        let d = HomeQuickActions.defaults(chargeDoneOffered: true, chargeAlertsOffered: false, controlOffered: offers("cruise_control"))
        XCTAssertEqual(HomeQuickActions.load(nil, d), d)
        XCTAssertEqual(HomeQuickActions.load("record,lights", d), ["record", "lights", "riding", "charge_done_by"])
        XCTAssertEqual(HomeQuickActions.load(" , ", d), d); XCTAssertEqual(HomeQuickActions.load("bogus,nonsense", d), d)
        XCTAssertEqual(HomeQuickActions.load("feature:maximum_speed,lights,stats,rides", d), [max, "lights", "stats", "rides"])
    }

    func testEntries() {
        for id in [HomeQuickActions.riding, HomeQuickActions.record, HomeQuickActions.chargeAlerts] {
            let entry = HomeQuickActions.entry(id)
            XCTAssertNotNil(entry, id)
            XCTAssertEqual(entry?.id, id); XCTAssertNil(entry?.featureKey); XCTAssertNil(entry?.feature)
            XCTAssertEqual(entry?.icon, id == HomeQuickActions.riding ? HomeQuickActions.iconRiding
                           : id == HomeQuickActions.record ? HomeQuickActions.iconRecord : HomeQuickActions.iconChargeAlerts)
            XCTAssertEqual(entry?.directToggle, false)
        }
        XCTAssertEqual(HomeQuickActions.entry(HomeQuickActions.riding)?.label, TextCatalog.string("riding_ride_button"))
        XCTAssertEqual(HomeQuickActions.entry(HomeQuickActions.record)?.shortLabel, TextCatalog.string("home_qa_record_short"))
        for id in [HomeQuickActions.riding, HomeQuickActions.record] {
            XCTAssertNil(QuickAccessActions.find(id)); XCTAssertFalse(QuickAccessActions.catalog().contains { $0.id == id })
        }
        XCTAssertEqual(HomeQuickActions.entry("lights"), QuickAccessActions.find("lights"))
        XCTAssertNil(HomeQuickActions.entry("bogus")); XCTAssertNil(HomeQuickActions.entry(nil))
        XCTAssertEqual(HomeQuickActions.ownEntries(chargeAlertsOffered: false).map(\.id), ["riding", "record"])
        XCTAssertEqual(HomeQuickActions.ownEntries(chargeAlertsOffered: true).map(\.id), ["riding", "record", "charge_alerts"])
        XCTAssertEqual(QuickAccessActions.find("lights")?.shortLabel, TextCatalog.string("dashboard_model_qa_lights_short"))
        for id in HomeQuickActions.defaults(chargeDoneOffered: false, chargeAlertsOffered: true, controlOffered: offers("cruise_control")) {
            XCTAssertNotNil(HomeQuickActions.entry(id), id)
        }
        let listed = QuickAccessActions.find(HomeQuickActions.chargeAlerts)!, clean = HomeQuickActions.entry(HomeQuickActions.chargeAlerts)!
        XCTAssertEqual(listed.id, clean.id); XCTAssertEqual(listed.icon, clean.icon)
        XCTAssertEqual(listed.label, TextCatalog.string("dashboard_model_qa_charge_alerts"))
        XCTAssertEqual(listed.shortLabel, TextCatalog.string("dashboard_model_qa_charge_alerts_short"))
        XCTAssertEqual(clean.label, TextCatalog.string("home_qa_charge_alerts"))
        XCTAssertEqual(clean.shortLabel, TextCatalog.string("home_qa_charge_alerts_short"))
    }
}
