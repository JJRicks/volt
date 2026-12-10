// The display sites that format through Java's Fmt (Fmt.decimal, signedDecimal, grouped, groupedInteger and
// decimalNumber with Locale.US): in English they keep Locale.US's ASCII byte for byte; in German they write a decimal
// comma and a point between thousands, as Android does. Each pair is one site's English and German text.

import Foundation
import XCTest
@testable import VoltKit

final class FmtSitesTests: XCTestCase {
    private func both(_ english: String, _ german: String, _ site: () -> String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(TextCatalog.withLanguage("en", site), english, file: file, line: line)
        XCTAssertEqual(TextCatalog.withLanguage("de", site), german, file: file, line: line)
    }
    private func q(_ number: String, _ unit: String, _ language: String) -> String {
        TextCatalog.withLanguage(language) { UnitWords.quantity(number, TextCatalog.string(unit)) }
    }

    func testUnitsAndTemperatures() {
        both(q("25.0", "units_kmh", "en"), q("25,0", "units_kmh", "de")) { DisplayUnits.speed(25, units: "km") }
        both(q("21.5", "units_celsius", "en"), q("21,5", "units_celsius", "de")) { DisplayTemperature.format(21.5, "c", decimals: 1) }
        both(q("7.77", "units_mi", "en"), q("7,77", "units_mi", "de")) { DisplayUnits.metricText("12.50 km", units: "mi")! }
        // In km the stored trip text is rewritten only outside English (DisplayUnits.metricOnly).
        both("Trip 12.5 km", "Trip " + q("12,5", "units_km", "de")) { DisplayUnits.metricText("Trip 12.5 km", units: "km")! }
        both("Trip 012.5 km", "Trip 012.5 km") { DisplayUnits.metricText("Trip 012.5 km", units: "km")! }
    }

    func testRides() {
        both(q("12.35", "units_km", "en"), q("12,35", "units_km", "de")) { RideText.distance(12.345, units: "km").text }
        both(q("3.4", "rides_unit_megabyte", "en"), q("3,4", "rides_unit_megabyte", "de")) { RideHistoryText.storageSize(3_400_000) }
        both("12,345", "12.345") { RideHistoryText.grouped(12345) }
        both("+2.5", "+2,5") { RouteMapText.signed(2.5, 1) }
        both("-0", "-0") { RouteMapText.signed(-0.0, 0) }
        both("1,234", "1.234") { RouteMapText.grouped(1234.4, 0) }
        both("12.5", "12,5") { RideChartLabels.number(12.5) }
        both("88.8", "88,8") { RidingShownFormat.decimal(88.8, 1) }
    }

    func testDataAndService() {
        both(q("12,345.6", "units_km", "en"), q("12.345,6", "units_km", "de")) { MaintenanceView.odometer(12345.6, "km") }
        both("450", "450") { StatsChartSeries.number(450) }
        both("3.2", "3,2") { StatsChartSeries.number(3.2) }
    }

    /// Live Stats' value column (Telemetry.displayValue): Telemetry's stored English worded from the catalog, numbers
    /// written again through Fmt.
    func testLiveStatsValues() {
        func shown(_ key: String, _ value: String, _ number: Double?) -> String {
            ReadingText.liveStats(key: key, value: value, number: number, units: "km", temperature: "c")!
        }
        both(q("36.5", "units_volt", "en"), q("36,5", "units_volt", "de")) { shown("voltage_v", "36.5 V", 36.5) }
        both("Locked", TextCatalog.withLanguage("de") { TextCatalog.string("readings_value_locked") }) { shown("lock_status", "Locked (1)", 1) }
        both("Normal", TextCatalog.withLanguage("de") { TextCatalog.string("readings_value_battery_normal") }) { shown("battery_status", "Normal (0)", 0) }
        both("92 %", TextCatalog.withLanguage("de") { TextCatalog.string("readings_value_percent", "92") }) { shown("battery_percent", "92 %", 92) }
        // Not in Telemetry's own form: the text as stored, less a raw marker.
        both("0x1A", "0x1A") { shown("lock_status", "0x1A (raw)", nil) }
        both("Abnormal", TextCatalog.withLanguage("de") { TextCatalog.string("readings_value_battery_abnormal") }) {
            shown("battery_status", "Abnormal; code 3", 3)
        }
        XCTAssertEqual(TextCatalog.withLanguage("en") { Telemetry.displayValue("ride_report_format", "v1: 12 bytes", nil) }, "v1")
        XCTAssertEqual(TextCatalog.withLanguage("en") { Telemetry.displayValue("remaining_range_km", "12.3 km (estimate) soon", nil) },
                       "12.3 km soon")
        let note = Telemetry.unknownFormat + "7" + Telemetry.unknownFormatSeparator + "12" + Telemetry.unknownFormatRecords
        XCTAssertEqual(TextCatalog.withLanguage("en") { Telemetry.displayValue("stored_trips", note, nil) },
                       TextCatalog.withLanguage("en") { TextCatalog.plural("readings_value_unknown_format_records", 12, "7", 12) })
    }
}
