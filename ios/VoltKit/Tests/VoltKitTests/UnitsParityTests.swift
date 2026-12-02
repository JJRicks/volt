// Replays the display units' golden cases (ios/Parity/units-v1.json, written from Volt's Java by
// tests/ParityExportUnits.java) against VoltKit's ports. Every case is a displayed string, an integer or a double from
// + − × ÷ alone, so all of them match exactly (no libm functions are involved).
import Foundation
import XCTest
@testable import VoltKit

final class UnitsParityTests: XCTestCase {
    private func json() throws -> [String: Any] { try Parity.load("units-v1.json") }

    /// The template with its %1$s… filled, as the Java's own catalog renders it.
    private func fill(_ template: String, _ args: String...) -> String {
        var out = template
        for (i, a) in args.enumerated() { out = out.replacingOccurrences(of: "%\(i + 1)$s", with: a) }
        return out
    }

    func testWordsMatchTheCatalog() throws {
        let w = try XCTUnwrap(try json()["words"] as? [String: String])
        XCTAssertEqual(w["km"], UnitWords.km); XCTAssertEqual(w["mi"], UnitWords.mi)
        XCTAssertEqual(w["kmh"], UnitWords.kmh); XCTAssertEqual(w["mph"], UnitWords.mph)
        XCTAssertEqual(w["celsius"], UnitWords.celsius); XCTAssertEqual(w["fahrenheit"], UnitWords.fahrenheit)
        XCTAssertEqual(w["title"], UnitWords.title); XCTAssertEqual(w["distance"], UnitWords.distance)
        XCTAssertEqual(w["miles"], UnitWords.miles); XCTAssertEqual(w["kilometres"], UnitWords.kilometres)
        XCTAssertEqual(w["both"], UnitWords.both); XCTAssertEqual(w["temperature"], UnitWords.temperature)
        XCTAssertEqual(w["celsiusOption"], UnitWords.celsiusOption); XCTAssertEqual(w["fahrenheitOption"], UnitWords.fahrenheitOption)
        XCTAssertEqual(w["standingStart"], UnitWords.standingStart)
        XCTAssertEqual(fill(w["about"]!, "X"), UnitWords.about("X"))
        XCTAssertEqual(fill(w["rangeLeft"]!, "X"), UnitWords.rangeLeft("X"))
        XCTAssertEqual(fill(w["dual"]!, "A", "B"), UnitWords.dual("A", "B"))
        XCTAssertEqual(fill(w["quantity"]!, "A", "B"), UnitWords.quantity("A", "B"))
        XCTAssertEqual(fill(w["range"]!, "A", "B", "C"), UnitWords.range("A", "B", "C"))
        XCTAssertEqual(fill(w["statsDual"]!, "A", "B"), UnitWords.statsDual("A", "B"))
        XCTAssertEqual(fill(w["speedUnitDual"]!, "A"), UnitWords.speedUnitDual("A"))
        XCTAssertEqual(fill(w["speedSet"]!, "A"), UnitWords.speedSet("A"))
        XCTAssertEqual(fill(w["spokenKm"]!, "A"), UnitWords.spokenKm("A"))
        XCTAssertEqual(fill(w["spokenMi"]!, "A", "B"), UnitWords.spokenMi("A", "B"))
        // The settings rows' options are Android's, in its order, with its stored values and defaults.
        XCTAssertEqual(UnitPreferences.unitsOptions.map(\.label), [w["miles"], w["kilometres"], w["both"]].map { $0! })
        XCTAssertEqual(UnitPreferences.unitsOptions.map(\.value), ["mi", "km", "dual"])
        XCTAssertEqual(UnitPreferences.temperatureOptions.map(\.label), [w["celsiusOption"], w["fahrenheitOption"]].map { $0! })
        XCTAssertEqual(UnitPreferences.temperatureOptions.map(\.value), ["c", "f"])
        XCTAssertEqual([UnitPreferences.unitsKey, UnitPreferences.unitsDefault, UnitPreferences.temperatureKey,
                        UnitPreferences.temperatureDefault], ["units", "mi", "temperature_unit", "c"])
    }

    func testCasesMatchJava() throws {
        let cases = try XCTUnwrap(try json()["cases"] as? [[String: Any]])
        var counts: [String: Int] = [:]
        for c in cases {
            let kind = c["kind"] as! String
            let value = c["value"] is NSNull ? nil : Parity.double(c["value"])
            let units = c["units"] as? String ?? "", temp = c["temperature"] as? String ?? ""
            let key = c["key"] as? String ?? ""
            let expect = c["expect"] as? String
            let got: String?
            switch kind {
            case "speed": got = DisplayUnits.speed(value!, units: units)
            case "speedRange": got = DisplayUnits.speedRange(c["low"] as! Int, c["high"] as! Int, units: units)
            case "dashboard": got = ReadingText.dashboard(key: key, number: value!, units: units, temperature: temp)
            case "liveStats":
                // The reading's text as Telemetry writes it, as the exporter gives it.
                let decimals = key == "speed_kmh" || key == "odometer_km" ? 1 : 0
                let unit = key == "speed_kmh" ? " km/h" : key.hasSuffix("_km") ? " km" : " °C"
                let text = value!.isNaN ? "NaN" : value!.isInfinite ? (value! < 0 ? "-Infinity" : "Infinity") : JavaFormat.fixed(value!, decimals)
                got = ReadingText.liveStats(key: key, value: text + unit, number: value, units: units, temperature: temp)
            case "liveStatsText": got = ReadingText.liveStats(key: key, value: c["text"] as? String, number: nil, units: units, temperature: temp)
            case "rangeLeft":
                got = UnitWords.rangeLeft(UnitWords.about(RangeFigure.of(value!, units: units).text))
                // And as the dashboard builds it from a reading.
                let r = readings(range: value!).shown(units: units, temperature: "c")
                XCTAssertEqual(r.rangeLeftText, expect, "\(c)")
            case "temperature": got = DisplayTemperature.format(value, temp, decimals: Int(key)!)
            case "temperatureRange": got = DisplayTemperature.range(value.map { $0 - 2.5 }, value, temp, decimals: 0)
            case "pillDegrees": got = String(ChargingPillKind.degrees(value!, fahrenheit: temp == "f"))
            case "fromCelsius":
                XCTAssertEqual(DisplayTemperature.fromCelsius(value!, temp).bitPattern, Parity.double(c["number"])!.bitPattern, "\(c)")
                XCTAssertEqual(DisplayTemperature.toCelsius(value!, temp).bitPattern, Parity.double(c["back"])!.bitPattern, "\(c)")
                got = nil
            case "isTemperature":
                XCTAssertEqual(DisplayTemperature.isTemperature(key), c["expect"] as? Bool, key)
                got = nil
            case "metricText": got = DisplayUnits.metricText(c["text"] as? String, units: units)
            case "feature":
                let feature = try XCTUnwrap(ScooterCommands.feature(key))
                for label in c["labels"] as! [[Any]] {
                    let v = label[0] as! Int
                    XCTAssertEqual(DisplayUnits.featureValue(feature, v, units: units), label[1] as? String, "\(key) \(v) \(units)")
                    XCTAssertEqual(DisplayUnits.featureValueText(feature, v, units: units), label[2] as? String, "\(key) \(v) \(units)")
                    let row = ControlPanel.Row(key: key, label: feature.label, about: "", kind: .slider, unit: feature.unit,
                                               options: [ControlPanel.Option(value: v, label: feature.valueLabel(v))], current: v,
                                               currentText: feature.valueLabel(v), enabled: true, pendingValue: nil, note: nil).shown(units: units)
                    XCTAssertEqual(row.options.map(\.label), [label[3] as! String], "\(key) \(v) \(units)")
                    XCTAssertEqual(row.currentText, label[3] as? String)
                    XCTAssertEqual(row.options.map(\.value), [v], "a label never changes the value")
                }
                XCTAssertEqual(DisplayUnits.sliderEnds(feature, units: units), c["ends"] as? [String], "\(key) \(units)")
                got = nil
            case "topSpeed":
                let kmh = c["kmh"] as! Int
                XCTAssertEqual(DisplayUnits.topSpeedNumber(kmh, units: units), c["number"] as? String, "\(kmh) \(units)")
                XCTAssertEqual(DisplayUnits.topSpeedUnit(kmh, units: units), c["unit"] as? String, "\(kmh) \(units)")
                XCTAssertEqual(DisplayUnits.topSpeedSpoken(kmh, units: units), c["spoken"] as? String, "\(kmh) \(units)")
                XCTAssertEqual(UnitWords.speedSet(DisplayUnits.topSpeedSpoken(kmh, units: units)), c["set"] as? String)
                got = nil
            case "topSpeedUnitNone": got = DisplayUnits.topSpeedUnit(nil, units: units)
            case "summary": got = UnitPreferences.summary(units: units, temperature: temp)
            case "split":
                let split = ShownValue.split(c["text"] as! String)
                XCTAssertEqual(split.unit, c["small"] as? String, "\(c)")
                if !split.unit.isEmpty { XCTAssertEqual(split.text, c["text"] as? String) }
                got = nil
            case "gauge":
                let g = ShownValue.gauge(c["text"] as! String)
                XCTAssertEqual([g.number, g.unit, g.secondary], c["expect"] as? [String], "\(c)")
                XCTAssertEqual([g.number, g.unit, g.secondary], c["plain"] as? [String], "\(c)")
                if !g.unit.isEmpty { XCTAssertEqual(g.text, c["text"] as? String, "\(c)") }
                got = nil
            default: XCTFail("unknown kind \(kind)"); got = nil
            }
            if let expect, kind != "isTemperature" { XCTAssertEqual(got, expect, "\(c)") }
            counts[kind, default: 0] += 1
        }
        XCTAssertGreaterThanOrEqual(cases.count, 900)
        XCTAssertEqual(Set(counts.keys).count, 18, "\(counts)")
    }

    func testPreferencesUseAndroidsNamesAndDefaults() throws {
        let suite = "units-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(UnitPreferences.units(defaults), "mi")
        XCTAssertEqual(UnitPreferences.temperature(defaults), "c")
        defaults.set("dual", forKey: "units")
        defaults.set("f", forKey: "temperature_unit")
        XCTAssertEqual(UnitPreferences.units(defaults), "dual")
        XCTAssertEqual(UnitPreferences.temperature(defaults), "f")
        // A value Android doesn't know reads as Android's default, so the Units page always shows a choice.
        defaults.set("furlongs", forKey: "units")
        defaults.set("k", forKey: "temperature_unit")
        XCTAssertEqual(UnitPreferences.units(defaults), "mi")
        XCTAssertEqual(UnitPreferences.temperature(defaults), "c")
        XCTAssertEqual(UnitPreferences.normalizedUnits(nil), "mi")
        XCTAssertEqual(UnitPreferences.normalizedUnits("km"), "km")
        XCTAssertEqual(UnitPreferences.normalizedTemperature("F"), "c", "Android compares exactly")
    }

    private func readings(range km: Double) -> DashboardReadings {
        var r = DashboardReadings.empty
        r.range = ReadingValue(number: JavaFormat.fixed(km, 0), unit: "km", raw: km, live: true)
        return r
    }
}
