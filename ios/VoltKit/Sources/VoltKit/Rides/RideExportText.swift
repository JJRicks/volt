// The text rules Export ride data's files share with Android's, byte for byte: RideStore.quote and json (the analysis,
// Summary.toJson), RideExportEverything.value, isNumber and quote, and Java's Double.toString and String.valueOf for
// every number (ChargeJava.double). English and locale-independent; nothing here reads the text catalog.
import Foundation

public enum RideExportText {
    /// RideStore.quote and RideExportEverything.quote (the same escaping): ", \ and \n \r \t escaped, any other
    /// control character as \u00xx, everything else as it is.
    static func quote(_ value: String) -> String {
        var out = "\""
        out.reserveCapacity(value.utf8.count + 2)
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 32 { out += String(format: "\\u%04x", scalar.value) }
                else { out.unicodeScalars.append(scalar) }
            }
        }
        out += "\""
        return out
    }

    /// RideExportEverything.value: empty is null, a field already shaped like a JSON number stays as written, the rest a
    /// string.
    static func value(_ field: String) -> String {
        if field.isEmpty { return "null" }
        return isNumber(field) ? field : quote(field)
    }

    /// RideExportEverything.isNumber: RFC 8259's number grammar, ASCII digits only.
    static func isNumber(_ s: String) -> Bool {
        let c = Array(s.utf16)
        var i = 0
        let n = c.count
        func digit(_ k: Int) -> Bool { k < n && c[k] >= 0x30 && c[k] <= 0x39 }
        if i < n && c[i] == 0x2D { i += 1 }
        if i >= n { return false }
        if c[i] == 0x30 { i += 1 }
        else if c[i] >= 0x31 && c[i] <= 0x39 { while digit(i) { i += 1 } }
        else { return false }
        if i < n && c[i] == 0x2E {
            i += 1
            let d = i
            while digit(i) { i += 1 }
            if i == d { return false }
        }
        if i < n && (c[i] == 0x65 || c[i] == 0x45) {
            i += 1
            if i < n && (c[i] == 0x2B || c[i] == 0x2D) { i += 1 }
            let d = i
            while digit(i) { i += 1 }
            if i == d { return false }
        }
        return i == n
    }

    /// Java's Double.toString.
    static func double(_ x: Double) -> String { ChargeJava.double(x) }
    /// A boxed Double as StringBuilder.append(Object) writes it: "null" for none.
    static func double(_ x: Double?) -> String { x.map(double) ?? "null" }

    /// Summary.toJson: RideStore.json(fields()), keys in Summary.fields' order.
    public static func summaryJson(_ s: RideStore.Summary) -> String {
        var out = "{"
        func key(_ k: String) { if out.count > 1 { out += "," }; out += quote(k) + ":" }
        func str(_ k: String, _ v: String?) { key(k); out += v.map(quote) ?? "null" }
        func num(_ k: String, _ v: Int64) { key(k); out += String(v) }
        func dbl(_ k: String, _ v: Double?) { key(k); out += double(v) }
        func bool(_ k: String, _ v: Bool) { key(k); out += v ? "true" : "false" }
        num("schemaVersion", 1)  // RideStore.SCHEMA_VERSION
        str("id", s.id); str("scooterId", s.scooterId); str("label", s.label); str("notes", s.notes)
        str("currentDirection", s.currentDirection); bool("directionConfirmed", s.directionConfirmed)
        bool("active", s.active); bool("recovered", s.recovered); bool("odometerReset", s.odometerReset)
        num("startWallMs", s.startWallMs); num("endWallMs", s.endWallMs); num("elapsedMs", s.elapsedMs)
        num("sampleCount", s.sampleCount); num("gapCount", s.gapCount); num("directionChanges", s.directionChanges)
        num("clockDiscontinuities", s.clockDiscontinuities)
        num("electricalCoverageMs", s.electricalCoverageMs); num("skippedElectricalMs", s.skippedElectricalMs)
        dbl("electricalCoverage", s.electricalCoverage); num("speedCoverageMs", s.speedCoverageMs)
        dbl("speedCoverage", s.speedCoverage); num("movingMs", s.movingMs); num("stationaryMs", s.stationaryMs)
        num("confirmedDirectionCoverageMs", s.confirmedDirectionCoverageMs)
        num("unconfirmedDirectionCoverageMs", s.unconfirmedDirectionCoverageMs)
        num("movingElectricalCoverageMs", s.movingElectricalCoverageMs)
        num("stationaryElectricalCoverageMs", s.stationaryElectricalCoverageMs)
        num("unknownMotionElectricalCoverageMs", s.unknownMotionElectricalCoverageMs)
        dbl("movingThroughputWh", s.movingThroughputWh)
        dbl("stationaryThroughputWh", s.stationaryThroughputWh)
        dbl("unknownMotionThroughputWh", s.unknownMotionThroughputWh)
        dbl("startBatteryPercent", s.startBatteryPercent); dbl("endBatteryPercent", s.endBatteryPercent)
        dbl("batteryDropPercent", s.batteryDropPercent); dbl("startVoltageV", s.startVoltageV)
        dbl("minimumVoltageV", s.minimumVoltageV); dbl("maximumVoltageV", s.maximumVoltageV)
        dbl("observedVoltageDropV", s.observedVoltageDropV)
        dbl("minimumTemperatureC", s.minimumTemperatureC); dbl("maximumTemperatureC", s.maximumTemperatureC)
        dbl("startOdometerKm", s.startOdometerKm); dbl("endOdometerKm", s.endOdometerKm)
        dbl("distanceKm", s.distanceKm); dbl("distanceMiles", s.distanceMiles)
        dbl("speedIntegratedDistanceKm", s.speedIntegratedDistanceKm)
        dbl("averageSpeedKmh", s.averageSpeedKmh); dbl("movingAverageSpeedKmh", s.movingAverageSpeedKmh)
        dbl("maximumSpeedKmh", s.maximumSpeedKmh); dbl("averageAbsolutePowerW", s.averageAbsolutePowerW)
        dbl("peakAbsolutePowerW", s.peakAbsolutePowerW); dbl("maximumAbsoluteCurrentA", s.maximumAbsoluteCurrentA)
        dbl("measuredThroughputWh", s.measuredThroughputWh); dbl("drawWh", s.drawWh)
        dbl("regeneratedWh", s.regeneratedWh); dbl("netConsumptionWh", s.netConsumptionWh)
        dbl("returnedWh", s.returnedWh); str("energyInterpretation", s.energyInterpretation)
        dbl("throughputWhPerKm", s.throughputWhPerKm); dbl("throughputWhPerMile", s.throughputWhPerMile)
        dbl("netWhPerKm", s.netWhPerKm); dbl("netWhPerMile", s.netWhPerMile)
        str("efficiencyStatus", s.efficiencyStatus)
        str("stopReason", s.stopReasonName)
        num("shownEndWallMs", s.shownEndWallMs); num("shownElapsedMs", s.shownElapsedMs)
        return out + "}"
    }
}
