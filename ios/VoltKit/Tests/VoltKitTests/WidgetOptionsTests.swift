// A widget's options (WidgetOptions, GaugeScaleInput: DashboardScreen.options and GaugeScaleInput.java), the overview
// card's following of Home style's two (HomeReadings.followsHome, resetsHome) and Restore defaults' pending Undo
// across a relaunch (DashboardRestoreUndo: resumeRestoreUndo), against the Java's rules and tests.

import XCTest
@testable import VoltKit

final class WidgetOptionsTests: XCTestCase {
    /// tests/GaugeScaleInputTest.java, case for case.
    func testGaugeScaleInputMatchesTheJavaTest() {
        let temperature = GaugeScaleInput(23.5, 23.5 * 1.8 + 32)
        XCTAssertEqual(temperature.text, "74.3")
        XCTAssertEqual(temperature.resolve("74.3") { ($0 - 32) / 1.8 }, 23.5)
        XCTAssertEqual(temperature.resolve(" 74.3000 ") { _ in XCTFail("unchanged input converted"); return 0 }, 23.5)
        XCTAssertEqual(temperature.resolve("212") { ($0 - 32) / 1.8 }, 100)
        let speed = GaugeScaleInput(50, 50 / 1.609344)
        XCTAssertEqual(speed.text, "31.06856")
        XCTAssertEqual(speed.resolve(speed.text) { $0 * 1.609344 }, 50)
        XCTAssertEqual(speed.resolve("10") { $0 * 1.609344 }, 16.09344)
        let concise = GaugeScaleInput(50, 50 / 1.609344, decimals: 1)
        XCTAssertEqual(concise.text, "31.1")
        XCTAssertEqual(concise.resolve("31.10") { _ in XCTFail("rounded speed changed"); return 0 }, 50)
        XCTAssertEqual(concise.resolve("10") { $0 * 1.609344 }, 16.09344)
        XCTAssertEqual(GaugeScaleInput(50, 50, decimals: 1).text, "50")
        XCTAssertEqual(GaugeScaleInput(-0.01, -0.01, decimals: 1).text, "0")
        XCTAssertEqual(GaugeScaleInput(-0.01, -0.01, decimals: 1).resolve("0") { $0 }, -0.01)
        XCTAssertEqual(GaugeScaleInput(-40, -40).text, "-40")
        XCTAssertEqual(GaugeScaleInput(0, -0.0).text, "0")
        XCTAssertEqual(GaugeScaleInput(12.3456789, 12.3456789).text, "12.345679")
        XCTAssertEqual(GaugeScaleInput(1e-9, 1e-9).text, "0.000000001")
        XCTAssertEqual(GaugeScaleInput(1e-9, 1e-9).resolve("0.000000001") { $0 }, 1e-9)
        for invalid in ["", "NaN", "Infinity", "-Infinity", "74,3", "abc"] {
            XCTAssertNil(temperature.resolve(invalid) { $0 }, invalid)
        }
        XCTAssertNil(temperature.resolve("1e308") { $0 * 100 }, "overflow")
    }

    /// scale: an end saved in Celsius or kilometres, kept only on its side of the other end; scaleSummary in the units.
    func testGaugeScaleEnds() {
        let gauge = DashboardConfig.Widget(id: "g", type: "gauge")
        gauge.metric = "speed_kmh"; gauge.minimum = 0; gauge.maximum = 50
        let field = WidgetOptions.scaleInput(gauge, maximum: true, units: "mi", temperature: "c")
        XCTAssertEqual(field.text, "31.1")
        XCTAssertEqual(WidgetOptions.scale("31.1", field, gauge, maximum: true, units: "mi", temperature: "c"), 50, "unchanged keeps the stored end")
        XCTAssertEqual(WidgetOptions.scale("20", field, gauge, maximum: true, units: "mi", temperature: "c")!, 32.18688, accuracy: 1e-9)
        XCTAssertNil(WidgetOptions.scale("0", field, gauge, maximum: true, units: "mi", temperature: "c"), "a maximum must be above the minimum")
        let low = WidgetOptions.scaleInput(gauge, maximum: false, units: "km", temperature: "c")
        XCTAssertNil(WidgetOptions.scale("50", low, gauge, maximum: false, units: "km", temperature: "c"), "a minimum must be below the maximum")
        XCTAssertEqual(WidgetOptions.scaleSummary(gauge, 50, units: "mi", temperature: "c"), "31.1 mph")
        gauge.metric = "temperature_c"
        XCTAssertEqual(WidgetOptions.scaleSummary(gauge, 100, units: "km", temperature: "f"), "212.00 °F")
        let hot = WidgetOptions.scaleInput(gauge, maximum: true, units: "km", temperature: "f")
        XCTAssertEqual(WidgetOptions.scale("122", hot, gauge, maximum: true, units: "km", temperature: "f"), 50)
    }

    /// applyTitle, editText, advertisedCapacity, windowOptions, shortWindow and ratingLabel.
    func testOptionRules() {
        XCTAssertNil(WidgetOptions.titleToSave("  ", saved: "Gauge", shown: "Gauge"), "empty keeps the title")
        XCTAssertNil(WidgetOptions.titleToSave("Messgerät", saved: "Gauge", shown: "Messgerät"), "a default left as shown keeps its English")
        XCTAssertEqual(WidgetOptions.titleToSave(" Speed ", saved: "Gauge", shown: "Gauge"), "Speed")
        XCTAssertEqual(WidgetOptions.noteToSave("Shown", saved: "Saved", shown: "Shown"), "Saved")
        XCTAssertEqual(WidgetOptions.noteToSave("Typed", saved: "Saved", shown: "Shown"), "Typed")
        XCTAssertEqual(WidgetOptions.capacity(""), 0, "empty uses the model's rating")
        XCTAssertEqual(WidgetOptions.capacity(" 650.5 "), 650.5)
        XCTAssertNil(WidgetOptions.capacity("10001"))
        XCTAssertNil(WidgetOptions.capacity("-1"))
        XCTAssertEqual(WidgetOptions.capacity("716,04"), 716.04, "a comma decimal (#813 r1 F08)")
        XCTAssertNil(WidgetOptions.capacity("1,000.5"), "a thousands comma with a point isn't a decimal comma")
        XCTAssertEqual(WidgetOptions.capacityText(0), "")
        XCTAssertEqual(WidgetOptions.capacityText(716), "716")
        XCTAssertEqual(WidgetOptions.capacityText(716.04), "716.04")
        XCTAssertEqual(WidgetOptions.windowOptions("capacity").count, 6)
        XCTAssertEqual(WidgetOptions.windowOptions("live").count, 11)
        XCTAssertEqual(WidgetOptions.windowOptions("live").map(WidgetOptions.shortWindow),
                       ["2 min", "5 min", "15 min", "1 h", "6 h", "1 day", "7 days", "30 days", "90 days", "1 year", "2 years"])
        let capacity = DashboardConfig.Widget(id: "c", type: "capacity")
        XCTAssertEqual(WidgetOptions.ratingLabel(capacity, nil), "Set comparison value")
        capacity.advertisedWh = 650
        XCTAssertEqual(WidgetOptions.ratingLabel(capacity, nil), "650.00 Wh")
    }

    /// HomeReadings.followsHome and resetsHome (HomeReadingsTest's cases).
    func testOverviewFollowsHomeStyle() {
        XCTAssertTrue(HomeReadings.followsHome(["odometer_km", "driving_mode"]))
        XCTAssertFalse(HomeReadings.followsHome(["driving_mode", "odometer_km"]))
        XCTAssertTrue(HomeReadings.resetsHome(true, HomeReadings.defaults, ["voltage_v", "driving_mode"]))
        XCTAssertFalse(HomeReadings.resetsHome(true, HomeReadings.defaults, HomeReadings.defaults), "already the stock pair")
        XCTAssertFalse(HomeReadings.resetsHome(false, HomeReadings.defaults, ["voltage_v", "driving_mode"]), "only an overview card")
        XCTAssertFalse(HomeReadings.resetsHome(true, ["voltage_v"], ["voltage_v", "driving_mode"]))
    }

    /// restoreDefaults + resumeRestoreUndo: the offer survives a relaunch while editing and the defaults are still stored;
    /// anything else ends it.
    func testRestoreDefaultsUndoSurvivesARelaunch() throws {
        let store = MemoryDashboardStore()
        let config = DashboardConfig(store: store, profileId: "p1")
        config.save()
        config.widgets.removeLast()
        config.save()
        let custom = config.widgetsJson()
        let history = try DashboardEditHistory()
        XCTAssertEqual(config.restoreUndoKey, "dashboard_restore_undo_v1_p1")
        let columns = config.columnPreference()
        XCTAssertTrue(DashboardEdits.restoreDefaults(config, history: history))
        DashboardRestoreUndo.remember(config, previousWidgets: custom, columns: columns)
        XCTAssertTrue(DashboardRestoreUndo.pending(config))

        // Relaunch while editing: Undo brings the custom dashboard back.
        let again = DashboardConfig(store: store, profileId: "p1")
        let fresh = try DashboardEditHistory()
        XCTAssertTrue(DashboardRestoreUndo.resume(again, editing: true, history: fresh))
        XCTAssertTrue(fresh.canUndo)
        XCTAssertTrue(try fresh.undo(again))
        XCTAssertEqual(again.widgets.map(\.id), DashboardConfig.parseWidgets(custom)?.map(\.id))

        // Not editing, or the defaults replaced since: the offer ends.
        DashboardRestoreUndo.remember(config, previousWidgets: custom, columns: columns)
        XCTAssertFalse(DashboardRestoreUndo.resume(DashboardConfig(store: store, profileId: "p1"), editing: false, history: try DashboardEditHistory()))
        XCTAssertFalse(DashboardRestoreUndo.pending(config))
        DashboardRestoreUndo.remember(config, previousWidgets: custom, columns: columns)
        let replaced = DashboardConfig(store: store, profileId: "p1")
        replaced.widgets.removeFirst()
        replaced.save()
        XCTAssertFalse(DashboardRestoreUndo.resume(DashboardConfig(store: store, profileId: "p1"), editing: true, history: try DashboardEditHistory()))
        XCTAssertFalse(DashboardRestoreUndo.pending(config))
    }

    /// #813 r1 F13: an option change after Restore defaults moves the pending Undo along, so a relaunch keeps it.
    func testRestoreUndoFollowsAnOptionChange() throws {
        let store = MemoryDashboardStore()
        let config = DashboardConfig(store: store, profileId: "p2")
        config.widgets.removeLast()
        config.save()
        let custom = config.widgetsJson()
        let history = try DashboardEditHistory()
        XCTAssertTrue(DashboardEdits.restoreDefaults(config, history: history))
        DashboardRestoreUndo.remember(config, previousWidgets: custom, columns: -1)
        let before = config.storedWidgetsJson()
        config.widgets.first?.color = 2
        config.save()
        DashboardRestoreUndo.moveAlong(config, before: before)
        XCTAssertTrue(DashboardRestoreUndo.resume(DashboardConfig(store: store, profileId: "p2"), editing: true, history: try DashboardEditHistory()))
    }

    /// #813 r3: Setting tiles adapted to the model after a restore (reconcileModelTiles) keep the pending Undo.
    func testRestoreUndoFollowsAdaptedSettingTiles() throws {
        let store = MemoryDashboardStore()
        let config = DashboardConfig(store: store, profileId: "p3")
        config.widgets.removeLast()
        config.save()
        let custom = config.widgetsJson()
        XCTAssertTrue(DashboardEdits.restoreDefaults(config, history: try DashboardEditHistory()))
        DashboardRestoreUndo.remember(config, previousWidgets: custom, columns: -1)
        let model = Array(ModelTiles.defaultTiles.reversed())
        XCTAssertNotEqual(model, ModelTiles.defaultTiles)
        XCTAssertTrue(config.adaptSettingTiles(model))
        DashboardRestoreUndo.saveMovingAlong(config)
        XCTAssertTrue(DashboardRestoreUndo.resume(DashboardConfig(store: store, profileId: "p3"), editing: true, history: try DashboardEditHistory()))
    }
}

