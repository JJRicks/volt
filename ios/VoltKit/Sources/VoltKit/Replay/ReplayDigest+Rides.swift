// The replay kit's rides digest (tools/ios/replay-compare.sh rides): RideStore's replay of one ride journal, as
// tests/RealDataDigest.java's ride() writes it. The ride's scooterId, name (label) and notes appear only hashed.
import Foundation

extension ReplayDigest {
    /// RideStore's replay of one ride journal: Summary.fields() in Java's order and text, readings, gaps, whether it
    /// finished, and the keep verdict as RideStore.stop with discardShort judges it (no phone track). The file is read
    /// one record at a time (RideJournal.replay(file:)). Returns whether Volt could read it.
    public static func ride(file: URL) throws -> (readable: Bool, fields: Fields) {
        let name = file.lastPathComponent
        guard name.hasSuffix(".csv") else { return (false, [("skipped", "not a ride journal name")]) }
        guard FileManager.default.isReadableFile(atPath: file.path) else { throw Unreadable() }
        guard let a = try RideJournal.replay(file: file, id: String(name.dropLast(4))) else { return (false, []) }
        return (true, rideFields(RideStore.Summary(a), stopped: a.stopped, keep: keepVerdict(a)))
    }

    /// The keep verdict as RideStore.stop with discardShort judges it (no phone track), or "unfinished".
    static func keepVerdict(_ a: RideStore.Accumulator) -> String {
        a.stopped ? (RideStore.tooShort(a, phoneKm: nil) ? "discard" : "keep") : "unfinished"
    }

    /// A summary's digest fields, in RealDataDigest.java's order.
    static func rideFields(_ s: RideStore.Summary, stopped: Bool, keep: String) -> Fields {
        let D = ChargeJava.double
        func n(_ v: Double?) -> String { v.map(D) ?? "null" }
        var d: Fields = []
        func put(_ key: String, _ value: String) { d.append((key, value)) }
        put("schemaVersion", "1")
        put("id", s.id); put("scooterId", hash(s.scooterId)); put("label", hash(s.label)); put("notes", hash(s.notes))
        put("currentDirection", s.currentDirection); put("directionConfirmed", String(s.directionConfirmed))
        put("active", String(s.active)); put("recovered", String(s.recovered)); put("odometerReset", String(s.odometerReset))
        put("startWallMs", String(s.startWallMs)); put("endWallMs", String(s.endWallMs)); put("elapsedMs", String(s.elapsedMs))
        put("sampleCount", String(s.sampleCount)); put("gapCount", String(s.gapCount)); put("directionChanges", String(s.directionChanges))
        put("clockDiscontinuities", String(s.clockDiscontinuities))
        put("electricalCoverageMs", String(s.electricalCoverageMs)); put("skippedElectricalMs", String(s.skippedElectricalMs))
        put("electricalCoverage", D(s.electricalCoverage)); put("speedCoverageMs", String(s.speedCoverageMs))
        put("speedCoverage", D(s.speedCoverage)); put("movingMs", String(s.movingMs)); put("stationaryMs", String(s.stationaryMs))
        put("confirmedDirectionCoverageMs", String(s.confirmedDirectionCoverageMs))
        put("unconfirmedDirectionCoverageMs", String(s.unconfirmedDirectionCoverageMs))
        put("movingElectricalCoverageMs", String(s.movingElectricalCoverageMs))
        put("stationaryElectricalCoverageMs", String(s.stationaryElectricalCoverageMs))
        put("unknownMotionElectricalCoverageMs", String(s.unknownMotionElectricalCoverageMs))
        put("movingThroughputWh", n(s.movingThroughputWh)); put("stationaryThroughputWh", n(s.stationaryThroughputWh))
        put("unknownMotionThroughputWh", n(s.unknownMotionThroughputWh))
        put("startBatteryPercent", n(s.startBatteryPercent)); put("endBatteryPercent", n(s.endBatteryPercent))
        put("batteryDropPercent", n(s.batteryDropPercent)); put("startVoltageV", n(s.startVoltageV))
        put("minimumVoltageV", n(s.minimumVoltageV)); put("maximumVoltageV", n(s.maximumVoltageV))
        put("observedVoltageDropV", n(s.observedVoltageDropV))
        put("minimumTemperatureC", n(s.minimumTemperatureC)); put("maximumTemperatureC", n(s.maximumTemperatureC))
        put("startOdometerKm", n(s.startOdometerKm)); put("endOdometerKm", n(s.endOdometerKm))
        put("distanceKm", n(s.distanceKm)); put("distanceMiles", n(s.distanceMiles))
        put("speedIntegratedDistanceKm", n(s.speedIntegratedDistanceKm))
        put("averageSpeedKmh", n(s.averageSpeedKmh)); put("movingAverageSpeedKmh", n(s.movingAverageSpeedKmh))
        put("maximumSpeedKmh", n(s.maximumSpeedKmh)); put("averageAbsolutePowerW", n(s.averageAbsolutePowerW))
        put("peakAbsolutePowerW", n(s.peakAbsolutePowerW)); put("maximumAbsoluteCurrentA", n(s.maximumAbsoluteCurrentA))
        put("measuredThroughputWh", n(s.measuredThroughputWh)); put("drawWh", n(s.drawWh))
        put("regeneratedWh", n(s.regeneratedWh)); put("netConsumptionWh", n(s.netConsumptionWh))
        put("returnedWh", n(s.returnedWh)); put("energyInterpretation", s.energyInterpretation)
        put("throughputWhPerKm", n(s.throughputWhPerKm)); put("throughputWhPerMile", n(s.throughputWhPerMile))
        put("netWhPerKm", n(s.netWhPerKm)); put("netWhPerMile", n(s.netWhPerMile))
        put("efficiencyStatus", s.efficiencyStatus)
        put("stopReason", s.stopReasonName ?? "null")
        put("shownEndWallMs", String(s.shownEndWallMs)); put("shownElapsedMs", String(s.shownElapsedMs))
        put("readings", String(s.sampleCount))
        put("gaps", String(s.gapCount))
        put("stopped", String(stopped))
        put("keep", keep)
        return d
    }
}
