package com.jjricks.volt;

import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** Pure Java verification; uses isolated temporary journals, no scooter mutation. */
public final class RideStoreTest {
    private static int assertions;
    private static final long WALL = 1791806400000L;
    public static void main(String[] args) throws Exception {
        throughputIsNotInventedConsumption();
        signedIntegrationSplitsZeroCrossings();
        reversedDirectionAndConfigurationPhases();
        pairedFreshMeasurementsAndGaps();
        movingAndStationaryEnergyHaveSeparateCoverage();
        disconnectedHeartbeatAddsExposureWithoutFakeSamples();
        efficiencyRequiresDistanceAndCoverage();
        csvEscapingAndRestartRecovery();
        damagedCommittedFrameIsNotPartiallyAccepted();
        clockChangesDoNotInventEnergy();
        sessionsAreIndependentAndManageable();
        highRateRecordingRemainsBoundedAndReplayable();
        renamePreservesMeasurements();
        fullDetailPreservesUnthinnedSamples();
        completedTrendReusesCachedPreview();
        serviceStartReadIsKept();
        analysisSnapshotsFillTheListCache();
        longHistoryNeverRereadsEveryRide();
        unfinishedJournalsAreNeverServedAsFinished();
        listReplayDoesNotBlockRecording();
        deferredStartReadsOnlyUnfinishedJournals();
        unsignedCurrentIsDirectionUnconfirmed();
        signTransitionsAreCountedByInterval();
        retrySaveAfterATornRowEndsTheRide();
        retrySaveAfterAFailedWriteRepairsATornQuote();
        retrySaveAfterAFailedStopWritesOneStop();
        cleanJournalStopsWithoutARewrite();
        wholeLastRowWithoutNewlineIsDropped();
        retrySaveWhenTheRepairCannotCopyStillEnds();
        repairThatCannotCopyCutsATornRow();
        stopLeftToRecoveryWhenNothingCanBeRepaired();
        writesAfterAFailedWriteAreReadable();
        System.out.println("RideStoreTest: " + assertions + " assertions passed");
    }
    private static File directory() throws Exception { return Files.createTempDirectory("navee-rides-test-").toFile(); }
    private static Map<String, RideStore.Sample> snapshot(long mono, double watts, double speed, double odo) {
        Map<String, RideStore.Sample> values = new LinkedHashMap<String, RideStore.Sample>();
        values.put("voltage_v", new RideStore.Sample(50.0, "50 V", "V", 0x72, mono));
        values.put("current_a", new RideStore.Sample(watts / 50, "current", "A", 0x72, mono));
        values.put("power_w", new RideStore.Sample(watts, "power", "W", 0x72, mono));
        values.put("speed_kmh", new RideStore.Sample(speed, mono));
        values.put("odometer_km", new RideStore.Sample(odo, mono));
        values.put("battery_percent", new RideStore.Sample(80, mono));
        values.put("temperature_c", new RideStore.Sample(21, mono));
        return values;
    }
    private static RideStore.Summary signRide(RideStore store, RideStore.Sample sign, double firstWatts) throws Exception {
        store.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
        store.start("scooter", "Sign", WALL, 0);
        for (int i = 0; i <= 2; i++) {
            Map<String, RideStore.Sample> m = snapshot(i * 1000, i == 0 ? firstWatts : 360, 36, 10 + i * .1);
            if (sign != null) m.put("current_sign_state", sign);
            store.sample(WALL + i * 1000, i * 1000, m);
        }
        return store.stop(WALL + 2000, 2000);
    }
    /** A sign state that was never 0 or 1 and no negative current: no Draw/Input claim, however the ride was recorded. */
    private static void unsignedCurrentIsDirectionUnconfirmed() throws Exception {
        File dir = directory();
        RideStore store = new RideStore(dir);
        RideStore.Summary unsigned = signRide(store, new RideStore.Sample(254.0, "254 (raw)", "", 0x79, 0), 360);
        check(!unsigned.directionConfirmed, "A 254 sign state without a negative current is unconfirmed");
        check(unsigned.drawWh == null && unsigned.regeneratedWh == null && unsigned.returnedWh == null && unsigned.netConsumptionWh == null,
                "It claims no draw, input or net");
        check(unsigned.confirmedDirectionCoverageMs == 0 && unsigned.unconfirmedDirectionCoverageMs == 2000,
                "And its whole coverage counts as unconfirmed, so no partial-direction row shows");
        near(0.2, unsigned.measuredThroughputWh, "Throughput stays measured");
        near(0.2, unsigned.unsignedDrawWh, "Learned range keeps the unsigned energy");
        check(unsigned.netWhPerKm == null && unsigned.energyInterpretation.startsWith("Absolute measured"), "And per-km and the interpretation follow");
        String id = unsigned.id;
        RideStore reloaded = new RideStore(dir);
        RideStore.Summary replayed = reloaded.get(id);
        check(replayed != null && !replayed.directionConfirmed && replayed.drawWh == null && replayed.unsignedDrawWh != null,
                "A saved ride is judged the same when read back");

        RideStore.Summary negative = signRide(new RideStore(directory()), new RideStore.Sample(254.0, "254 (raw)", "", 0x79, 0), -360);
        check(negative.directionConfirmed && negative.regeneratedWh != null && negative.unsignedDrawWh == null, "Any negative current means the ride was signed");
        RideStore.Summary known = signRide(new RideStore(directory()), new RideStore.Sample(0.0, "0", "", 0x79, 0), 360);
        check(known.directionConfirmed && known.drawWh != null, "A sign state of 0 is confirmed");
        // UT5 MAX: the key exists in every frame but never has a value.
        RideStore.Summary empty = signRide(new RideStore(directory()), new RideStore.Sample(null, "", "", -1, -1), 360);
        check(empty.directionConfirmed && empty.drawWh != null && empty.unsignedDrawWh == null, "An empty sign state row is no sign state");
        RideStore.Summary missing = signRide(new RideStore(directory()), null, 360);
        check(missing.directionConfirmed && missing.drawWh != null, "No sign state at all is confirmed, as recordings always were");
    }
    /** A ride under a sequence of sign states (NaN: no sign state in that frame), one second apart, at the given watts. */
    private static RideStore.Summary signSequence(double[] signs, double... watts) throws Exception {
        RideStore store = new RideStore(directory());
        store.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
        store.start("scooter", "Transition", WALL, 0);
        for (int i = 0; i < watts.length; i++) {
            Map<String, RideStore.Sample> m = snapshot(i * 1000, watts[i], 36, 10 + i * .1);
            if (!Double.isNaN(signs[i])) m.put("current_sign_state", new RideStore.Sample(signs[i], "raw", "", 0x79, i * 1000));
            store.sample(WALL + i * 1000L, i * 1000L, m);
        }
        return store.stop(WALL + (watts.length - 1) * 1000L, (watts.length - 1) * 1000L);
    }
    /** Direction is earned interval by interval: an unknown sign state after a known one confirms nothing. */
    private static void signTransitionsAreCountedByInterval() throws Exception {
        double none = Double.NaN;
        // The reviewer's case: sign 1, then 254 for three samples, -100 W throughout.
        RideStore.Summary stale = signSequence(new double[]{1, 254, 254, 254}, -100, -100, -100, -100);
        check(!stale.directionConfirmed && stale.confirmedDirectionCoverageMs == 0 && stale.unconfirmedDirectionCoverageMs == 3000,
                "A known sign going to 254 confirms nothing after it, including the interval that changes");
        check(stale.drawWh == null && stale.regeneratedWh == null && stale.returnedWh == null && stale.netConsumptionWh == null,
                "And claims no draw, input or net");
        check(stale.unsignedDrawWh == null, "A ride with a stale-sign stretch keeps no learned-range energy either");
        near(100 * 3 / 3600.0, stale.measuredThroughputWh, "Throughput stays measured");

        // A real sign before and after an unknown stretch: only the known intervals earn direction, and a negative in the stretch is no evidence.
        RideStore.Summary window = signSequence(new double[]{0, 254, 254, 0, 0}, 100, 100, -100, 100, 100);
        check(!window.directionConfirmed && window.confirmedDirectionCoverageMs == 1000 && window.unconfirmedDirectionCoverageMs == 3000,
                "Only the last interval, both ends known, is confirmed");
        near(100 / 3600.0, window.drawWh, "Draw counts only that interval");
        near(0, window.regeneratedWh, "No input is claimed from the unknown stretch, despite its negative current");
        check(window.netConsumptionWh == null, "Net needs a fully confirmed ride");

        // The other way: unknown first, then a real sign. With no negative in the unknown part, that part stays unconfirmed.
        RideStore.Summary reverse = signSequence(new double[]{254, 254, 254, 1, 1}, 100, 100, 100, 100, 100);
        check(!reverse.directionConfirmed && reverse.confirmedDirectionCoverageMs == 1000 && reverse.unconfirmedDirectionCoverageMs == 3000,
                "Unknown then known: confirmed only from the known interval on, as live does");
        near(100 / 3600.0, reverse.drawWh, "Draw counts only the known interval");
        check(reverse.unsignedDrawWh == null, "A mixed ride isn't an unsigned one");
        // With a negative before any 0 or 1 the value's own sign bit is real, so that stretch counts and the ride is signed, as live says.
        RideStore.Summary signBit = signSequence(new double[]{254, 254, 254, 1, 1}, -100, 100, 100, 100, 100);
        check(signBit.directionConfirmed && signBit.confirmedDirectionCoverageMs == 4000 && signBit.unconfirmedDirectionCoverageMs == 0,
                "A sign-bit negative before the first known sign settles the stretch");
        near((300 + 25) / 3600.0, signBit.drawWh, "Draw includes it"); near(25 / 3600.0, signBit.regeneratedWh, "And input");
        // A negative only after the first known sign confirms nothing earlier.
        RideStore.Summary late = signSequence(new double[]{254, 254, 1, 254, 254}, 100, 100, -100, -100, -100);
        check(!late.directionConfirmed && late.confirmedDirectionCoverageMs == 0 && late.unconfirmedDirectionCoverageMs == 4000,
                "Negatives under a known sign and its stale tail confirm neither unknown stretch");

        // Unchanged: UT5 MAX (no sign state ever), steady 0/1, always-254, and an absent start before a known sign or a 254.
        RideStore.Summary ut5 = signSequence(new double[]{none, none, none, none}, 100, -100, 100, 100);
        check(ut5.directionConfirmed && ut5.confirmedDirectionCoverageMs == 3000 && ut5.unconfirmedDirectionCoverageMs == 0 && ut5.netConsumptionWh != null,
                "No sign state at all stays fully confirmed");
        RideStore.Summary steady = signSequence(new double[]{none, 1, 1, 0}, 100, 100, 100, 100);
        check(steady.directionConfirmed && steady.confirmedDirectionCoverageMs == 3000 && steady.drawWh != null, "A sign that arrives as 0 or 1 confirms the whole ride");
        RideStore.Summary always = signSequence(new double[]{none, 254, 254, 254}, 100, 100, 100, 100);
        check(!always.directionConfirmed && always.confirmedDirectionCoverageMs == 0 && always.unconfirmedDirectionCoverageMs == 3000 && always.drawWh == null,
                "254 throughout stays unsigned, absent start included");
        near(100 * 3 / 3600.0, always.unsignedDrawWh, "And keeps its magnitude for learned range");
        RideStore.Summary negativeOnly = signSequence(new double[]{254, 254, 254}, -100, 100, 100);
        check(negativeOnly.directionConfirmed && negativeOnly.confirmedDirectionCoverageMs == 2000 && negativeOnly.regeneratedWh != null,
                "A negative with no 0 or 1 at all still means a signed ride");
    }
    private static void throughputIsNotInventedConsumption() throws Exception {
        RideStore store = new RideStore(directory());
        store.start("UT5", "Sport + boost", WALL, 0);
        store.sample(WALL, 0, snapshot(0, 360, 36, 10));
        store.sample(WALL + 1000, 1000, snapshot(1000, 360, 36, 10.1));
        store.sample(WALL + 2000, 2000, snapshot(2000, 360, 36, 10.2));
        RideStore.Summary s = store.stop(WALL + 2000, 2000);
        near(0.2, s.measuredThroughputWh, "Unconfirmed direction records measured absolute throughput");
        check(s.drawWh == null && s.regeneratedWh == null && s.netConsumptionWh == null,
                "No battery draw or regeneration assertion without confirmed sign direction");
        near(0.2, s.distanceKm, "Odometer difference in km");
        near(0.2 / 1.609344, s.distanceMiles, "Exact metric to imperial distance conversion");
        near(1, s.throughputWhPerKm, "Throughput per sufficient positive distance");
        near(1.609344, s.throughputWhPerMile, "Wh/km to Wh/mile multiplies by km/mile");
        check(s.netWhPerKm == null && s.efficiencyStatus.contains("unconfirmed"), "Unconfirmed efficiency labelled honestly");
        near(36, s.averageSpeedKmh, "Time-weighted average speed");
        near(0.02, s.speedIntegratedDistanceKm, "Integrated speed distance explicitly separate from odometer");
        near(360, s.averageAbsolutePowerW, "Time-weighted absolute power");
        check(s.movingMs == 2000 && s.stationaryMs == 0 && s.electricalCoverage == 1,
                "Moving time and full power coverage");
        check(!s.toJson().contains("NaN") && s.toJson().contains("\"netConsumptionWh\":null"), "Unavailable JSON quantities are null");
    }
    private static void signedIntegrationSplitsZeroCrossings() throws Exception {
        RideStore store = new RideStore(directory());
        store.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
        store.start("UT5", "Sign test", WALL, 0);
        store.sample(WALL, 0, snapshot(0, 100, 0, 0));
        store.sample(WALL + 1000, 1000, snapshot(1000, -100, 0, 0));
        store.sample(WALL + 2000, 2000, snapshot(2000, -100, 0, 0));
        RideStore.Summary s = store.stop(WALL + 2000, 2000);
        near(25.0 / 3600, s.drawWh, "Crossing positive triangle split at zero");
        near(125.0 / 3600, s.regeneratedWh, "Crossing negative triangle plus full negative interval");
        near(150.0 / 3600, s.measuredThroughputWh, "Zero crossing does not double count absolute trapezoid");
        near(-100.0 / 3600, s.netConsumptionWh, "Confirmed signed net energy");
        check(s.directionConfirmed && s.stationaryMs == 2000, "Confirmed sign and stationary classification");
    }
    private static void reversedDirectionAndConfigurationPhases() throws Exception {
        File dir = directory();
        RideStore store = new RideStore(dir);
        store.setCurrentDirection(RideStore.CurrentDirection.NEGATIVE_IS_DRAW);
        String id = store.start("UT5", "Reverse sign", WALL, 0);
        store.sample(WALL, 0, snapshot(0, -72, 10, 1));
        store.sample(WALL + 1000, 1000, snapshot(1000, -72, 10, 1));
        near(0.02, store.activeSummary().drawWh, "Negative configured as draw");
        store.setCurrentDirection(RideStore.CurrentDirection.UNCONFIRMED);
        store.sample(WALL + 2000, 2000, snapshot(2000, 72, 10, 1));
        store.sample(WALL + 3000, 3000, snapshot(3000, 72, 10, 1));
        RideStore.Summary s = store.stop(WALL + 3000, 3000);
        near(0.04, s.measuredThroughputWh, "Configuration change starts new anchor without rewriting history");
        check(s.confirmedDirectionCoverageMs == 1000 && s.unconfirmedDirectionCoverageMs == 1000,
                "Both interpretation phases retained");
        check(!s.directionConfirmed && s.netConsumptionWh == null, "Partial sign confirmation is not full net consumption");
        RideStore.Summary recovered = new RideStore(dir).get(id);
        near(s.measuredThroughputWh, recovered.measuredThroughputWh, "Interpretation phase recovery matches live state");
        check(s.toJson().equals(recovered.toJson()), "Stopped metadata and analysis replay exactly");
    }
    private static void pairedFreshMeasurementsAndGaps() throws Exception {
        RideStore store = new RideStore(directory());
        store.start("UT5", "Coverage", WALL, 0);
        store.sample(WALL, 0, snapshot(0, 100, 0, 1));
        Map<String, RideStore.Sample> mismatched = snapshot(1000, 100, 0, 1);
        mismatched.put("current_a", new RideStore.Sample(2.0, "old current", "A", 0x72, 0));
        store.sample(WALL + 1000, 1000, mismatched);
        store.sample(WALL + 2000, 2000, snapshot(2000, 100, 0, 1));
        store.sample(WALL + 3000, 3000, snapshot(3000, 100, 0, 1));
        near(100.0 / 3600, store.activeSummary().measuredThroughputWh, "Mismatched V/A pair never combines old current with new voltage");
        store.sample(WALL + 4000, 4000, snapshot(0, 100, 0, 1));
        store.sample(WALL + 8000, 8000, snapshot(8000, 100, 0, 1));
        store.sample(WALL + 9000, 9000, snapshot(9000, 100, 0, 1));
        store.markGap(WALL + 10000, 10000, "Bluetooth disconnected");
        store.sample(WALL + 11000, 11000, snapshot(11000, 100, 0, 1));
        store.sample(WALL + 12000, 12000, snapshot(12000, 100, 0, 1));
        RideStore.Summary s = store.stop(WALL + 12000, 12000);
        near(300.0 / 3600, s.measuredThroughputWh, "Stale, long and explicit disconnected intervals excluded");
        check(s.electricalCoverageMs == 3000 && s.skippedElectricalMs == 9000 && s.gapCount == 2,
                "Missing exposure and discrete gaps visible");
        Map<String, RideStore.Sample> a = snapshot(15000, 100, 0, 1);
        a.put("current_a", new RideStore.Sample(2.0, "Other source", "A", 0x90, 15000));
        store.start("UT5", "Different reports", WALL + 15000, 15000);
        store.sample(WALL + 15000, 15000, a); store.sample(WALL + 16000, 16000, a);
        check(store.activeSummary().measuredThroughputWh == null, "Same timestamp from differing source reports is not a paired measurement");
        store.stop(WALL + 16000, 16000);
    }
    private static void efficiencyRequiresDistanceAndCoverage() throws Exception {
        RideStore store = new RideStore(directory());
        store.start("UT5", "Little distance", WALL, 0);
        store.sample(WALL, 0, snapshot(0, 100, 36, 10));
        store.sample(WALL + 1000, 1000, snapshot(1000, 100, 36, 10.1));
        check(store.activeSummary().throughputWhPerKm == null, "Small odometer delta cannot create misleading efficiency");
        store.sample(WALL + 2000, 2000, snapshot(2000, 100, 36, 11));
        store.markGap(WALL + 10000, 10000, "Disconnected most of the ride");
        check(store.activeSummary().throughputWhPerKm == null && store.activeSummary().electricalCoverage == 0.2,
                "Poor coverage suppresses efficiency despite positive distance");
        store.sample(WALL + 11000, 11000, snapshot(11000, 100, 36, 9));
        check(store.activeSummary().odometerReset && store.activeSummary().distanceKm == null,
                "Odometer reversal doesn't masquerade as negative or absolute distance");
        store.stop(WALL + 11000, 11000);
    }
    private static void disconnectedHeartbeatAddsExposureWithoutFakeSamples() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        String id = store.start("UT5", "Bluetooth gap", WALL, 0);
        store.sample(WALL, 0, snapshot(0, 360, 20, 1));
        store.sample(WALL + 1000, 1000, snapshot(1000, 360, 20, 1));
        store.markGap(WALL + 2000, 2000, "Bluetooth disconnected");
        for (int i = 3; i <= 12; i++) store.heartbeat(WALL + i * 1000, i * 1000);
        RideStore.Summary live = store.activeSummary();
        check(live.elapsedMs == 12000 && live.sampleCount == 2 && live.gapCount == 1,
                "Heartbeat advances one disconnected interval without fake samples or extra gaps");
        near(0.1, live.measuredThroughputWh, "Missing interval never creates energy");
        check(live.electricalCoverageMs == 1000 && live.skippedElectricalMs == 11000,
                "Live missing exposure and coverage remain truthful during disconnect");
        store.sample(WALL + 13000, 13000, snapshot(13000, 360, 20, 1));
        near(0.1, store.activeSummary().measuredThroughputWh, "Reconnect establishes an anchor without bridging gap");
        store.sample(WALL + 14000, 14000, snapshot(14000, 360, 20, 1));
        RideStore.Summary stopped = store.stop(WALL + 14000, 14000);
        near(0.2, stopped.measuredThroughputWh, "Fresh adjacent post-gap samples resume energy integration");
        check(new RideStore(dir).get(id).toJson().equals(stopped.toJson()), "Heartbeat events replay to exactly the same analysis");
    }
    private static void movingAndStationaryEnergyHaveSeparateCoverage() throws Exception {
        RideStore store = new RideStore(directory());
        store.start("UT5", "Idle drain", WALL, 0);
        store.sample(WALL, 0, snapshot(0, 36, 0, 10));
        store.sample(WALL + 1000, 1000, snapshot(1000, 36, 0, 10));
        store.sample(WALL + 2000, 2000, snapshot(2000, 36, 20, 10));
        Map<String, RideStore.Sample> unknown = snapshot(3000, 36, 20, 10);
        unknown.remove("speed_kmh");
        store.sample(WALL + 3000, 3000, unknown);
        RideStore.Summary s = store.stop(WALL + 3000, 3000);
        near(0.01, s.stationaryThroughputWh, "Stationary electrical throughput separated from moving intervals");
        near(0.01, s.movingThroughputWh, "Moving interval throughput distinguished");
        near(0.01, s.unknownMotionThroughputWh, "Missing speed does not imply stationary scooter");
        check(s.stationaryElectricalCoverageMs == 1000 && s.movingElectricalCoverageMs == 1000
                && s.unknownMotionElectricalCoverageMs == 1000, "Motion quality coverage reconciles to electrical coverage");
    }
    private static void csvEscapingAndRestartRecovery() throws Exception {
        File dir = directory();
        RideStore original = new RideStore(dir);
        String label = "Sport, \"boost\"\nHills 🛴";
        String id = original.start("Owner, scooter", label, WALL, 0);
        String notes = "Compare sport\nwith \"boost\", tomorrow";
        original.setNotes(notes);
        Map<String, RideStore.Sample> values = snapshot(0, 90, 20, 3);
        values.put("sensor_text", new RideStore.Sample(null, "Value, \"quoted\"\nsecond line", "unknown", 0x72, 0));
        values.put("owner_identity", new RideStore.Sample(null, "PRIVATE", "", 0x30, 0));
        values.put("api_token", new RideStore.Sample(null, "PRIVATE", "", 0x30, 0));
        original.sample(WALL, 0, values);
        original.sample(WALL + 1000, 1000, snapshot(1000, 90, 20, 3));
        File journal = new File(dir, id + ".csv");
        String truncated = "1,BEGIN,2026-10-12T12:00:02.000Z," + (WALL + 2000) + ",2000,3,,,,,,,,,\n"
                + "1,SENSOR,2026-10-12T12:00:02.000Z," + (WALL + 2000) + ",2000,3,battery_percent,5,\"interrupted";
        FileOutputStream append = new FileOutputStream(journal, true);
        append.write(truncated.getBytes(StandardCharsets.UTF_8)); append.close();
        RideStore recovered = new RideStore(dir);
        RideStore.Summary s = recovered.activeSummary();
        check(s.recovered && s.active && s.sampleCount == 2 && id.equals(recovered.activeId()), "Active ride recovered excluding unfinished sample");
        check(label.equals(s.label) && notes.equals(s.notes), "CSV multiline labels, quotes and Unicode survive recovery");
        near(90.0 / 3600, s.measuredThroughputWh, "Committed energy restored");
        recovered.sample(WALL + 3000, 3000, snapshot(3000, 90, 20, 3));
        near(90.0 / 3600, recovered.activeSummary().measuredThroughputWh, "Restart gap does not integrate across unobserved interval");
        recovered.sample(WALL + 4000, 4000, snapshot(4000, 90, 20, 3));
        RideStore.Summary stopped = recovered.stop(WALL + 4000, 4000);
        near(180.0 / 3600, stopped.measuredThroughputWh, "Recording resumes after anchor re-established");
        File csv = new File(dir, "export.csv"); recovered.exportCsv(id, csv);
        String content = new String(Files.readAllBytes(csv.toPath()), StandardCharsets.UTF_8);
        check(content.startsWith("schema_version,event,recorded_utc") && content.contains("sensor_age_ms"), "Export includes schema version, date and measurement age");
        check(content.contains("\"Sport, \"\"boost\"\"\nHills 🛴\""), "CSV quote escaping is RFC4180 compatible");
        check(!content.contains("PRIVATE") && !content.contains("owner_identity") && !content.contains("api_token"), "Credentials never enter diagnostics exports");
        check(!content.contains("interrupted"), "Incomplete quoted tail removed before new frames append");
        check(new RideStore(dir).get(id).toJson().equals(stopped.toJson()), "Repaired journal replays the complete stopped ride");
    }
    private static void clockChangesDoNotInventEnergy() throws Exception {
        RideStore store = new RideStore(directory());
        store.start("UT5", "Clock", WALL, 10000);
        store.sample(WALL, 10000, snapshot(10000, 100, 10, 1));
        store.sample(WALL - 900000, 11000, snapshot(11000, 100, 10, 1));
        check(store.activeSummary().elapsedMs == 1000, "Wall-clock correction cannot affect measured duration");
        store.sample(WALL - 899000, 100, snapshot(100, 100, 10, 1));
        RideStore.Summary s = store.activeSummary();
        check(s.clockDiscontinuities == 1 && s.gapCount == 1 && s.elapsedMs == 2000,
                "Monotonic reboot counted as missing wall-time exposure");
        near(100.0 / 3600, s.measuredThroughputWh, "Clock discontinuity never creates energy");
        store.sample(WALL - 898000, 1100, snapshot(1100, 100, 10, 1));
        near(200.0 / 3600, store.activeSummary().measuredThroughputWh, "Fresh post-reboot interval recovers");
        store.stop(WALL - 898000, 1100);
    }
    private static void damagedCommittedFrameIsNotPartiallyAccepted() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        String id = store.start("UT5", "Frame integrity", WALL, 0);
        store.sample(WALL, 0, snapshot(0, 100, 0, 1));
        store.sample(WALL + 1000, 1000, snapshot(1000, 100, 0, 1));
        store.stop(WALL + 1000, 1000);
        check(store.get(id).sampleCount == 2, "Original committed frame complete");
        File source = new File(dir, id + ".csv");
        String original = new String(Files.readAllBytes(source.toPath()), StandardCharsets.UTF_8);
        StringBuilder changed = new StringBuilder();
        for (String line : original.split("\n")) if (!line.contains(",1000,2,voltage_v,")) changed.append(line).append('\n');
        check(changed.length() < original.length(), "Fixture removes one row while preserving commit");
        Files.write(source.toPath(), changed.toString().getBytes(StandardCharsets.UTF_8));
        RideStore.Summary s = store.get(id);
        check(s.sampleCount == 1 && s.measuredThroughputWh == null,
                "Changed file invalidates cache; declared sensor count rejects whole damaged frame");
    }
    private static void sessionsAreIndependentAndManageable() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        String first = store.start("UT5-A", "Sport", WALL, 0);
        store.sample(WALL, 0, snapshot(0, 100, 0, 1)); store.stop(WALL, 0);
        String second = store.start("UT5-B", "Boost", WALL + 10000, 10000);
        store.sample(WALL + 10000, 10000, snapshot(10000, -50, 0, 2));
        check(store.activeSummary().measuredThroughputWh == null && store.activeSummary().sampleCount == 1,
                "Session has independent integrator and metadata");
        boolean rejected = false;
        try { store.delete(second); } catch (IllegalStateException expected) { rejected = true; }
        check(rejected, "Active ride cannot be deleted while recording");
        store.stop(WALL + 10000, 10000);
        List<RideStore.Summary> list = store.list();
        check(list.size() == 2 && second.equals(list.get(0).id) && first.equals(list.get(1).id), "Sessions listed newest first");
        rejected = false; try { store.get("../private"); } catch (IllegalArgumentException expected) { rejected = true; }
        check(rejected, "Storage rejects path traversal IDs");
        rejected = false; try { list.get(0).fields().put("netConsumptionWh", 100.0); }
        catch (UnsupportedOperationException expected) { rejected = true; }
        check(rejected, "Summary maps immutable");
        check(store.delete(first) && store.get(first) == null && !store.delete(first), "Delete affects only selected stopped journal");
        check(store.list().size() == 1, "Remaining ride preserved");
    }
    private static void highRateRecordingRemainsBoundedAndReplayable() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        String id = store.start("UT5", "High-rate fixture", WALL, 0);
        final int frames = 7000;
        for (int i = 0; i < frames; i++) {
            long mono = i * 100L;
            Map<String, RideStore.Sample> values = new LinkedHashMap<String, RideStore.Sample>();
            values.put("voltage_v", new RideStore.Sample(50, mono));
            values.put("current_a", new RideStore.Sample(2, mono));
            values.put("speed_kmh", new RideStore.Sample(i % 2 == 0 ? 0 : 20, mono));
            store.sample(WALL + mono, mono, values);
        }
        RideStore.Summary s = store.stop(WALL + (frames - 1) * 100L, (frames - 1) * 100L);
        near((frames - 1) * 100.0 * 100 / 3600000, s.measuredThroughputWh, "High-rate integration counts each adjacent interval exactly once");
        check(s.sampleCount == frames && s.electricalCoverage == 1, "No hidden high-rate data loss");
        List<RideStore.Point> points = store.trend(id, 2000);
        check(points.size() <= RideStore.MAX_TREND_POINTS && points.size() >= 2, "In-memory trend bounded regardless of ride duration");
        check(points.get(0).elapsedMs == 0 && points.get(points.size() - 1).elapsedMs == s.elapsedMs,
                "Trend downsampling retains first and latest measurements");
        List<RideStore.Point> small = store.trend(id, 12);
        check(small.size() == 12 && small.get(11).elapsedMs == s.elapsedMs, "Requested chart resolution respected");
        RideStore.Summary replay = new RideStore(dir).get(id);
        check(s.toJson().equals(replay.toJson()), "High-rate persisted analysis matches live analysis");
    }
    private static void fullDetailPreservesUnthinnedSamples() throws Exception {
        RideStore store = new RideStore(directory()); String id = store.start("UT5", "Full detail", WALL, 0);
        final int frames = 4096, spike = 1235;
        for (int i = 0; i < frames; i++) {
            long mono = i * 1000L;
            if (i == 2048) store.markGap(WALL + mono - 500, mono - 500, "Disconnected");
            Map<String, RideStore.Sample> row = snapshot(mono, i == spike ? 4321 : 100, 20, i * .001);
            if (i == 3001) row.remove("speed_kmh");
            store.sample(WALL + mono, mono, row);
        }
        boolean rejected = false;
        try { store.fullTrend(id); } catch (java.io.IOException expected) { rejected = true; }
        check(rejected, "Full-detail reader refuses an active journal");
        store.stop(WALL + frames * 1000L, frames * 1000L);
        List<RideStore.Point> preview = store.trend(id, 600), full = store.fullTrend(id);
        check(preview.size() <= 600 && full.size() == frames, "Preview bounded; full replay includes every committed frame");
        check(preview.stream().noneMatch(p -> p.elapsedMs == spike * 1000L), "Single-frame spike lies between preview samples");
        near(4321, full.get(spike).powerW, "Full-detail keeps the exact short spike");
        check(full.get(spike).elapsedMs == spike * 1000L && full.get(spike).wallMs == WALL + spike * 1000L
                && full.get(spike).monotonicMs == spike * 1000L, "Full-detail preserves source clocks");
        check(full.get(2047).segment != full.get(2048).segment, "Full-detail retains explicit gap edges");
        check(full.get(3001).speedKmh == null, "Full-detail retains missing values without filling them");
        check(full.get(0).elapsedMs == 0 && full.get(frames - 1).elapsedMs == (frames - 1) * 1000L, "Full-detail retains both endpoints");
        rejected = false; try { full.clear(); } catch (UnsupportedOperationException expected) { rejected = true; }
        check(rejected, "Full snapshot cannot be changed by the UI");
        Thread.currentThread().interrupt(); boolean canceled = false;
        try { store.fullTrend(id); } catch (java.io.InterruptedIOException expected) { canceled = true; } finally { Thread.interrupted(); }
        check(canceled && store.fullTrend(id).size() == frames, "Canceled full replay closes its reader and can be retried");
    }
    private static void renamePreservesMeasurements() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        String id = store.start("UT5", "Original", WALL, 0);
        store.sample(WALL, 0, snapshot(0, 500, 20, 1)); store.sample(WALL + 1000, 1000, snapshot(1000, 500, 20, 1.005));
        RideStore.Summary original = store.stop(WALL + 2000, 2000);
        store.rename(id, "Campus, return \"ride\"");
        RideStore.Summary renamed = new RideStore(dir).get(id);
        check(renamed.label.equals("Campus, return \"ride\""), "Quoted rename survives replay after STOP");
        check(renamed.sampleCount == original.sampleCount && renamed.elapsedMs == original.elapsedMs, "Rename preserves time and samples");
        near(original.measuredThroughputWh, renamed.measuredThroughputWh, "Rename preserves energy");
        check(store.list().get(0).label.equals(renamed.label), "Cached list picks up new title");
        boolean rejected = false; try { store.rename(id, "   "); } catch (IllegalArgumentException expected) { rejected = true; }
        check(rejected, "Empty rename rejected");
        store.rename(id, "Second name"); check(new RideStore(dir).get(id).label.equals("Second name"), "Newest rename wins");
        String prefix=new String(new char[199]).replace('\0','a');
        store.rename(id,prefix+"🛴extra");check(new RideStore(dir).get(id).label.equals(prefix),"Name truncation never leaves half an emoji");
        prefix=prefix.substring(1);store.rename(id,prefix+"🛴extra");check(new RideStore(dir).get(id).label.equals(prefix+"🛴"),"Complete boundary emoji survives journal replay");
    }
    private static void completedTrendReusesCachedPreview() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir); String id = store.start("UT5", "Cached preview", WALL, 0);
        for (int i = 0; i < 1500; i++) store.sample(WALL + i * 1000L, i * 1000L, snapshot(i * 1000L, 100 + i % 7, 20, i * .001));
        check(store.trend(id, 600) != store.trend(id, 600), "An active ride's preview follows new samples instead of a cached copy");
        store.stop(WALL + 1500 * 1000L, 1500 * 1000L);
        List<RideStore.Point> first = store.trend(id, 600);
        check(store.trend(id, 600) == first && store.trend(id, 2000) == first, "Reopening a completed ride reuses its preview instead of replaying the journal");
        check(sameTrend(first, new RideStore(dir).trend(id, 600)), "The cached preview equals a fresh replay");
        check(store.trend(id, 12).size() == 12, "A smaller requested resolution still replays at that resolution");
        new RideStore(dir).rename(id, "Renamed elsewhere");
        List<RideStore.Point> changed = store.trend(id, 600);
        check(changed != first && sameTrend(first, changed), "A journal changed by another store is replayed again");
        store.delete(id);
        check(store.trend(id, 600).isEmpty(), "A deleted ride has no preview");
    }
    /** K finished one-sample-a-second rides, each stopped; returns their ids. */
    private static List<String> finishedRides(RideStore store, int count, int frames) throws Exception {
        List<String> ids = new java.util.ArrayList<>();
        for (int k = 0; k < count; k++) {
            long wall = WALL + k * 86400000L;
            String id = store.start("UT5", "Ride " + k, wall, 0);
            for (int i = 0; i < frames; i++) store.sample(wall + i * 1000L, i * 1000L, snapshot(i * 1000L, 100 + i % 5, 20, i * .001));
            store.stop(wall + frames * 1000L, frames * 1000L);
            ids.add(id);
        }
        return ids;
    }
    private static long replays() { return RideStore.replays.get(); }
    private static void serviceStartReadIsKept() throws Exception {
        File dir = directory(); List<String> ids = finishedRides(new RideStore(dir), 5, 120);
        long before = replays();
        RideStore store = new RideStore(dir);
        check(replays() - before == 5, "The service-start read replays each journal once");
        before = replays();
        List<RideStore.Summary> list = store.list();
        List<RideStore.Point> trend = store.trend(ids.get(2), 600);
        check(replays() == before && list.size() == 5, "After service start, list() and trend() replay nothing");
        for (RideStore.Summary s : list)
            check(s.toJson().equals(RideStore.inspectJournal(new File(dir, s.id + ".csv")).toJson()), "Kept summary equals a fresh replay");
        File copy = directory();
        for (String id : ids) Files.copy(new File(dir, id + ".csv").toPath(), new File(copy, id + ".csv").toPath());
        RideStore other = new RideStore(copy);
        File touched = new File(copy, ids.get(2) + ".csv");
        check(touched.setLastModified(touched.lastModified() + 5000), "Fixture changes the modified time");
        before = replays();
        check(sameTrend(trend, other.trend(ids.get(2), 600)) && replays() - before == 1, "A changed modified time replays, and the kept preview equals it");
        before = replays(); other.get(ids.get(2)); other.list();
        check(replays() == before, "The replayed journal is cached again");
        Files.write(touched.toPath(), "\n".getBytes(StandardCharsets.UTF_8), java.nio.file.StandardOpenOption.APPEND);
        before = replays(); other.get(ids.get(2));
        check(replays() - before == 1, "A changed length replays");
        store.rename(ids.get(0), "Renamed");
        before = replays();
        check(store.get(ids.get(0)).label.equals("Renamed") && replays() - before == 1, "A rename replays that ride once");
        check(store.delete(ids.get(1)) && store.get(ids.get(1)) == null && store.list().size() == 4, "A deleted ride leaves the cache");
    }
    private static void analysisSnapshotsFillTheListCache() throws Exception {
        RideStore store = new RideStore(directory()); finishedRides(store, 4, 30);
        long before = replays();
        check(store.analysisSnapshots("UT5", 0).size() == 4 && replays() - before == 4, "Rides recorded in this process are replayed once for analysis");
        before = replays();
        check(store.list().size() == 4 && replays() == before, "After analysisSnapshots(), list() replays nothing");
    }
    private static void longHistoryNeverRereadsEveryRide() throws Exception {
        File dir = directory(); List<String> ids = finishedRides(new RideStore(dir), 300, 2);
        RideStore store = new RideStore(dir);
        long before = replays();
        store.list(); store.list();
        check(replays() == before, "With 300 rides, list() replays nothing, even twice");
        for (String id : ids) store.trend(id, 600);
        long previews = replays() - before;
        check(previews >= 300 - RideStore.PREVIEW_CAP && previews <= 300, "Only previews past the cap are replayed (" + previews + ")");
        before = replays();
        check(store.list().size() == 300 && replays() == before, "Trimmed previews keep their summaries");
        String recent = ids.get(ids.size() - 1);
        before = replays(); store.trend(recent, 600);
        check(replays() == before, "The most recently used preview stays cached");
    }
    private static void unfinishedJournalsAreNeverServedAsFinished() throws Exception {
        File dir = directory(), older = directory(), newer = directory();
        RideStore first = new RideStore(older); String stale = first.start("UT5", "Older unfinished", WALL, 0);
        first.sample(WALL, 0, snapshot(0, 100, 20, 1));
        RideStore second = new RideStore(newer); String recent = second.start("UT5", "Newer unfinished", WALL + 60000, 0);
        second.sample(WALL + 60000, 0, snapshot(0, 100, 20, 1));
        Files.copy(new File(older, stale + ".csv").toPath(), new File(dir, stale + ".csv").toPath());
        Files.copy(new File(newer, recent + ".csv").toPath(), new File(dir, recent + ".csv").toPath());
        RideStore store = new RideStore(dir);
        check(recent.equals(store.activeId()), "The newest unfinished journal is recovered as the active ride");
        long before = replays();
        RideStore.Summary summary = store.get(stale); store.get(stale);
        check(summary != null && summary.active && replays() - before == 1, "An older unfinished journal's summary is cached by its file stamp");
        before = replays(); store.trend(stale, 600); store.trend(stale, 600);
        check(replays() - before == 2, "An unfinished journal's preview is never cached as finished");
        check(store.analysisSnapshots("UT5", 0).stream().noneMatch(s -> s.summary.id.equals(stale)), "Analysis never includes an unfinished journal");
        store.stop(WALL + 70000, 10000);
    }
    private static void listReplayDoesNotBlockRecording() throws Exception {
        File dir = directory(); RideStore setup = new RideStore(dir); String finished = finishedRides(setup, 1, 20).get(0);
        RideStore store = new RideStore(dir);
        File source = new File(dir, finished + ".csv");
        check(source.setLastModified(source.lastModified() + 5000), "Fixture forces one cache miss");
        store.start("UT5", "Recording", WALL + 9 * 86400000L, 0);
        java.util.concurrent.CountDownLatch entered = new java.util.concurrent.CountDownLatch(1), release = new java.util.concurrent.CountDownLatch(1);
        Thread lister = new Thread(() -> { try { store.list(); } catch (Exception e) { throw new RuntimeException(e); } }, "lister");
        RideStore.replayHook = () -> {
            if (!Thread.currentThread().getName().equals("lister")) return;
            entered.countDown();
            try { release.await(5, java.util.concurrent.TimeUnit.SECONDS); } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
        };
        try {
            lister.start();
            check(entered.await(5, java.util.concurrent.TimeUnit.SECONDS), "list() is replaying");
            Thread recorder = new Thread(() -> { try { store.sample(WALL + 9 * 86400000L + 1000, 1000, snapshot(1000, 100, 20, 1)); } catch (Exception e) { throw new RuntimeException(e); } });
            recorder.start(); recorder.join(2000);
            check(!recorder.isAlive(), "A sample is written while list() replays a journal");
        } finally { release.countDown(); RideStore.replayHook = null; }
        lister.join(5000);
        check(!lister.isAlive() && store.activeSummary().sampleCount == 1, "list() finishes and the sample was kept");
        store.stop(WALL + 9 * 86400000L + 2000, 2000);
    }
    private static void deferredStartReadsOnlyUnfinishedJournals() throws Exception {
        File dir = directory(); RideStore setup = new RideStore(dir);
        List<String> ids = finishedRides(setup, 3, 400);
        File f0 = new File(dir, ids.get(0) + ".csv"), f1 = new File(dir, ids.get(1) + ".csv"), f2 = new File(dir, ids.get(2) + ".csv");
        check(f0.length() > 16384 && RideStore.endsFinished(f0), "A long finished journal ends finished");
        setup.rename(ids.get(1), "Campus loop");
        check(RideStore.endsFinished(f1), "Plain renames after STOP still end finished");
        setup.rename(ids.get(2), "Campus, return");
        check(!RideStore.endsFinished(f2), "A quoted rename is replayed instead of trusted");
        String auto = setup.start("UT5", "Parked", WALL + 5 * 86400000L, 0); setup.sample(WALL + 5 * 86400000L, 0, snapshot(0, 100, 20, 1));
        setup.stop(WALL + 5 * 86400000L + 1000, 1000, RideStore.STOP_AUTO_PARKED);
        check(RideStore.endsFinished(new File(dir, auto + ".csv")), "An automatic parked stop ends finished");
        String open = setup.start("UT5", "Still recording", WALL + 6 * 86400000L, 0);
        setup.sample(WALL + 6 * 86400000L, 0, snapshot(0, 100, 20, 1));
        File openFile = new File(dir, open + ".csv");
        check(!RideStore.endsFinished(openFile), "An unfinished journal never ends finished");
        File empty = new File(dir, java.util.UUID.randomUUID() + ".csv"); Files.write(empty.toPath(), new byte[0]);
        check(!RideStore.endsFinished(empty), "An empty journal is replayed");
        File cut = directory(); File partial = new File(cut, ids.get(0) + ".csv"); Files.copy(f0.toPath(), partial.toPath());
        Files.write(partial.toPath(), "1,RENAME,2026".getBytes(StandardCharsets.UTF_8), java.nio.file.StandardOpenOption.APPEND);
        check(!RideStore.endsFinished(partial), "A partial last row is replayed");
        long before = replays();
        RideStore deferred = new RideStore(dir, true);
        check(open.equals(deferred.activeId()) && replays() - before == 3, "A deferred start replays only the open, quoted and empty journals and recovers the same ride");
        check(empty.delete(), "Fixture removes the unreadable journal");
        before = replays();
        check(deferred.list().size() == 5 && replays() - before == 3, "The worker's list() reads the deferred journals once");
        before = replays(); deferred.list();
        check(replays() == before, "Then Rides opens from the cache");
        deferred.stop(WALL + 6 * 86400000L + 2000, 2000);
    }
    private static boolean sameTrend(List<RideStore.Point> a, List<RideStore.Point> b) {
        if (a.size() != b.size()) return false;
        for (int i = 0; i < a.size(); i++)
            if (a.get(i).elapsedMs != b.get(i).elapsedMs || a.get(i).segment != b.get(i).segment || !a.get(i).powerW.equals(b.get(i).powerW)) return false;
        return true;
    }
    // ---- Retry save: STOP never joins a torn last row (2.0.8, A4) ----
    private static void appendText(File file, String text) throws Exception {
        try (FileOutputStream out = new FileOutputStream(file, true)) { out.write(text.getBytes(StandardCharsets.UTF_8)); }
    }
    private static String text(File file) throws Exception { return new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8); }
    private static int stopRows(String journal) {
        int n = 0;
        for (String line : journal.split("\n", -1)) if (line.startsWith("1,STOP,")) n++;
        return n;
    }
    /** Runs a write with the journal's path taken by a folder, so it fails as a full disk's would; then puts the journal back. */
    private static void failingWrite(File journal, java.util.concurrent.Callable<?> write) throws Exception {
        File aside = new File(journal.getPath() + ".aside");
        check(journal.renameTo(aside) && journal.mkdir(), "fixture: the journal's path is a folder");
        boolean failed = false;
        try { write.call(); } catch (java.io.IOException expected) { failed = true; }
        check(journal.delete() && aside.renameTo(journal), "fixture: the journal is back");
        check(failed, "fixture: the write failed");
    }
    /** A ride with two committed frames, stopped later; its journal. */
    private static File twoFrames(File dir, RideStore store, String label) throws Exception {
        String id = store.start("UT5", label, WALL, 0);
        store.sample(WALL, 0, snapshot(0, 100, 20, 1));
        store.sample(WALL + 1000, 1000, snapshot(1000, 100, 20, 1.01));
        return new File(dir, id + ".csv");
    }
    private static String rideId(File journal) { return journal.getName().substring(0, journal.getName().length() - 4); }
    private static void retrySaveAfterATornRowEndsTheRide() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        File journal = twoFrames(dir, store, "Torn row");
        // What a write cut short leaves: half a row, no newline (sample() failed with it; the service then offers Retry save).
        appendText(journal, "1,HEARTBEAT,2026-10-12T12:00:02.000Z," + (WALL + 2000) + ",20");
        RideStore.Summary stopped = store.stop(WALL + 3000, 3000);
        String after = text(journal);
        check(stopped != null && after.endsWith("\n") && stopRows(after) == 1 && !after.contains("HEARTBEAT"),
                "Torn row before STOP: the half row is dropped as the recovery drops it, and STOP is a row of its own");
        RideStore reopened = new RideStore(dir);
        RideStore.Summary saved = reopened.get(rideId(journal));
        check(reopened.activeId() == null && saved != null && !saved.active && saved.sampleCount == 2,
                "Torn row before STOP: the next launch finds the ride finished, not recovered as unfinished");
        check(saved.toJson().equals(stopped.toJson()), "Torn row before STOP: the saved ride replays as the stop summed it");
        check(!new File(journal.getPath() + ".repair").exists(), "Torn row before STOP: no repair copy is left");
    }
    private static void retrySaveAfterAFailedWriteRepairsATornQuote() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        File journal = twoFrames(dir, store, "Torn quote");
        failingWrite(journal, () -> { store.setNotes("first line\nsecond line"); return null; });
        // The cut came just after the note's own newline: the file ends with one, inside an open quote.
        appendText(journal, "1,NOTE,2026-10-12T12:00:01.000Z," + (WALL + 1000) + ",1000,,,,,,,,,,\"first line\n");
        RideStore.Summary stopped = store.stop(WALL + 3000, 3000);
        RideStore reopened = new RideStore(dir);
        RideStore.Summary saved = reopened.get(rideId(journal));
        check(stopped != null && reopened.activeId() == null && saved != null && !saved.active && saved.sampleCount == 2,
                "After a failed write, a torn quoted row ending in a newline is still repaired before STOP");
        check(stopRows(text(journal)) == 1 && !text(journal).contains("first line"), "Torn quote: the half note is gone, one STOP");
    }
    private static void retrySaveAfterAFailedStopWritesOneStop() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        File journal = twoFrames(dir, store, "Failed stop");
        failingWrite(journal, () -> store.stop(WALL + 3000, 3000));
        check(store.activeId() != null, "A failed stop keeps the ride recording, for Retry save");
        appendText(journal, "1,STOP,2026-10-12T12:00:0");
        RideStore.Summary stopped = store.stop(WALL + 4000, 4000);
        RideStore reopened = new RideStore(dir);
        check(stopped != null && stopRows(text(journal)) == 1 && reopened.activeId() == null && !reopened.get(rideId(journal)).active,
                "Retry save after a torn STOP: one whole STOP, and the ride is finished");
        // Process death after the failure: the launch's own recovery repairs the tail (no Retry save).
        File crashDir = directory(); RideStore crashed = new RideStore(crashDir);
        File crashJournal = twoFrames(crashDir, crashed, "Crash after a torn row");
        appendText(crashJournal, "1,SAMPLE,2026-10-12T12:00:0");
        RideStore relaunched = new RideStore(crashDir);
        check(rideId(crashJournal).equals(relaunched.activeId()) && relaunched.activeSummary().recovered,
                "A torn tail at launch is recovered as before");
        relaunched.stop(WALL + 5000, 5000);
        check(stopRows(text(crashJournal)) == 1 && new RideStore(crashDir).activeId() == null, "and its stop finishes it");
    }
    private static void cleanJournalStopsWithoutARewrite() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        File journal = twoFrames(dir, store, "Clean");
        // A short row repairTail would drop: it stays, so a clean stop only appends (the journal is never copied).
        appendText(journal, "x,y,z\n");
        String before = text(journal);
        RideStore.Summary stopped = store.stop(WALL + 3000, 3000);
        String after = text(journal);
        check(stopped != null && after.startsWith(before) && stopRows(after) == 1 && after.substring(before.length()).startsWith("1,STOP,"),
                "A clean journal: STOP is appended, nothing before it is rewritten");
        check(new RideStore(dir).activeId() == null, "A clean journal: the ride is finished");
    }
    private static void wholeLastRowWithoutNewlineIsDropped() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        File journal = twoFrames(dir, store, "No newline");
        // A whole row that lost only its newline. Its write failed, so the recording never counted it, and the recovery
        // drops an unended last row (csvRecord): the stop does the same.
        String note = "1,NOTE,2026-10-12T12:00:01.000Z," + (WALL + 1000) + ",1000,,,,,,,,,,unended note";
        appendText(journal, note);
        RideStore.Summary stopped = store.stop(WALL + 3000, 3000);
        String after = text(journal);
        check(stopped != null && !after.contains("unended note") && stopRows(after) == 1 && after.endsWith("\n"),
                "No newline at the end: the unended row goes as the recovery drops it, and STOP is a row of its own");
        RideStore reopened = new RideStore(dir);
        RideStore.Summary saved = reopened.get(rideId(journal));
        check(reopened.activeId() == null && saved.toJson().equals(stopped.toJson()), "No newline at the end: the ride is finished as the stop summed it");
        check(RideStore.endsWithNewline(journal) && !RideStore.endsWithNewline(writeTemp("a")) && RideStore.endsWithNewline(writeTemp("")),
                "endsWithNewline: an ended file, an unended one, an empty one");
    }
    private static void appendBytes(File file, byte[] bytes) throws Exception {
        try (FileOutputStream out = new FileOutputStream(file, true)) { out.write(bytes); }
    }
    private static void retrySaveWhenTheRepairCannotCopyStillEnds() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        File journal = twoFrames(dir, store, "No room to copy");
        String before = text(journal);
        appendText(journal, "1,HEARTBEAT,2026-10-12T12:00:02.000Z," + (WALL + 2000) + ",20");
        // The repair's copy can't be written (as with storage still nearly full): the half row is cut off in place, which
        // needs no room, and STOP follows the last whole row (#958 r2 F02/F03: nothing is patched onto the half row).
        File copy = new File(journal.getPath() + ".repair");
        check(copy.mkdir(), "fixture: the repair copy's path is taken");
        RideStore.Summary stopped = store.stop(WALL + 3000, 3000);
        String after = text(journal);
        check(stopped != null && stopRows(after) == 1 && after.startsWith(before) && after.substring(before.length()).startsWith("1,STOP,")
                && !after.contains("HEARTBEAT") && !copy.exists(),
                "A repair that can't copy: the half row is cut off, STOP follows the last whole row, and nothing is left behind");
        RideStore reopened = new RideStore(dir);
        RideStore.Summary saved = reopened.get(rideId(journal));
        check(reopened.activeId() == null && !saved.active && saved.toJson().equals(stopped.toJson()),
                "A repair that can't copy: the ride is finished, as the stop summed it");
    }
    /**
     * A note edit that failed partway, then a stop whose repair can't write its copy (#958 r1 F03, r2 F02/F03). The torn
     * row is cut off, never closed or ended: the ride keeps the note it had, and every row before stays as it was.
     */
    private static void repairThatCannotCopyCutsATornRow() throws Exception {
        String prefix = "1,NOTE,2026-10-12T12:00:01.000Z," + (WALL + 1000) + ",1000,";
        byte[][] torn = {
                // Torn in the note's own column (the 15th), inside its quotes across a newline.
                (prefix + ",,,,,,,,,\"first line\nsecond").getBytes(StandardCharsets.UTF_8),
                // Torn in an earlier quoted column.
                (prefix + "\"half").getBytes(StandardCharsets.UTF_8),
                // r2 F03: an unquoted note torn in its own column already has 15 columns; a newline would make it the note.
                (prefix + ",,,,,,,,,longer not").getBytes(StandardCharsets.UTF_8),
                // r2 F02: torn inside a character (the first byte of "é"), inside quotes; closing them would keep half of it.
                java.util.Arrays.copyOf((prefix + ",,,,,,,,,\"caf\u00e9, ").getBytes(StandardCharsets.UTF_8),
                        (prefix + ",,,,,,,,,\"caf").getBytes(StandardCharsets.UTF_8).length + 1),
        };
        for (byte[] tail : torn) {
            File dir = directory(); RideStore store = new RideStore(dir);
            File journal = twoFrames(dir, store, "Torn row, no room");
            store.setNotes("kept note");
            String before = text(journal);
            failingWrite(journal, () -> { store.setNotes("first line\nsecond line"); return null; });
            appendBytes(journal, tail);
            File copy = new File(journal.getPath() + ".repair");
            check(copy.mkdir(), "fixture: the repair copy's path is taken");
            RideStore.Summary stopped = store.stop(WALL + 3000, 3000);
            String after = text(journal);
            check(stopped != null && !copy.exists() && after.startsWith(before) && after.substring(before.length()).startsWith("1,STOP,")
                    && stopRows(after) == 1, "A torn row the repair can't copy is cut off, and STOP follows the last whole row");
            RideStore reopened = new RideStore(dir);
            RideStore.Summary saved = reopened.get(rideId(journal));
            check(reopened.activeId() == null && saved != null && !saved.active && saved.sampleCount == 2 && "kept note".equals(saved.notes),
                    "Torn row, no room to copy: after a restart the ride is finished, with the note it had before the failed edit");
            RideStore deferred = new RideStore(dir, true);
            check(deferred.activeId() == null && deferred.list().stream().anyMatch(s -> s.id.equals(rideId(journal)) && !s.active),
                    "Torn row, no room to copy: the service's deferred start lists the ride");
        }
        check(RideStore.wholeRowsEnd(writeTemp("a,\"b\"\"c")) == 0 && RideStore.wholeRowsEnd(writeTemp("a,\"b\"\n")) == 6
                && RideStore.wholeRowsEnd(writeTemp("a\n\"x\ny\",\"")) == 2 && RideStore.wholeRowsEnd(writeTemp("")) == 0
                && RideStore.wholeRowsEnd(writeTemp("a\nb")) == 2 && RideStore.wholeRowsEnd(writeTemp("a\nb\n")) == 4
                && RideStore.wholeRowsEnd(writeTemp("a\n\"\"\"\n")) == 2 && RideStore.wholeRowsEnd(writeTemp("a\nx\"\n")) == 5,
                "wholeRowsEnd: inside a quote after an escaped one, a closed quote, a quote across lines, an empty file,"
                        + " an unended row, an ended one, an escaped quote's newline still quoted, a quote mid-field is plain");
    }
    /** Even the cut fails (the journal can't be written at all): no STOP is written; Retry save or the next launch ends it. */
    private static void stopLeftToRecoveryWhenNothingCanBeRepaired() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        File journal = twoFrames(dir, store, "Nothing writable");
        failingWrite(journal, () -> { store.setNotes("first line\nsecond line"); return null; });
        String torn = text(journal) + "1,NOTE,2026-10-12T12:00:01.000Z," + (WALL + 1000) + ",1000,,,,,,,,,,\"first";
        appendText(journal, "1,NOTE,2026-10-12T12:00:01.000Z," + (WALL + 1000) + ",1000,,,,,,,,,,\"first");
        File copy = new File(journal.getPath() + ".repair");
        check(copy.mkdir(), "fixture: the repair copy's path is taken");
        if (!(journal.setWritable(false) && !journal.canWrite())) {
            journal.setWritable(true);
            System.out.println("RideStoreTest: read-only files are writable here (root?); the unrepairable-stop case was not run");
            return;
        }
        boolean failed = false;
        try { store.stop(WALL + 3000, 3000); } catch (java.io.IOException expected) { failed = true; }
        check(failed && store.activeId() != null && text(journal).equals(torn) && stopRows(text(journal)) == 0,
                "Nothing repairable: the stop fails, no STOP is written, and the ride stays recording for Retry save");
        copy.delete(); check(journal.setWritable(true), "fixture: storage is back");
        // A process death now: the launch's own recovery repairs the tail with its full copy and recovers the ride.
        RideStore relaunched = new RideStore(dir);
        check(rideId(journal).equals(relaunched.activeId()) && relaunched.activeSummary().recovered && relaunched.activeSummary().sampleCount == 2,
                "Nothing repairable, then a restart: the recovery picks the ride up unfinished");
        relaunched.stop(WALL + 5000, 5000);
        RideStore.Summary saved = new RideStore(dir).get(rideId(journal));
        check(stopRows(text(journal)) == 1 && !text(journal).contains("\"first") && saved != null && !saved.active && saved.sampleCount == 2,
                "and its stop finishes it, without the half note");
    }
    /** After a failed write, the next write repairs the tail first, so its rows stay readable (#958 r1 F04). */
    private static void writesAfterAFailedWriteAreReadable() throws Exception {
        for (boolean roomToCopy : new boolean[]{true, false}) {
            File dir = directory(); RideStore store = new RideStore(dir);
            File journal = twoFrames(dir, store, "Write after a failure");
            failingWrite(journal, () -> { store.setNotes("first line\nsecond line"); return null; });
            appendText(journal, "1,NOTE,2026-10-12T12:00:01.000Z," + (WALL + 1000) + ",1000,,,,,,,,,,\"first line");
            File copy = new File(journal.getPath() + ".repair");
            if (!roomToCopy) check(copy.mkdir(), "fixture: the repair copy's path is taken");
            store.sample(WALL + 2000, 2000, snapshot(2000, 100, 20, 1.02));
            check(!copy.exists() && !text(journal).contains("first line") && RideStore.wholeRowsEnd(journal) == journal.length(),
                    "The next write drops the torn row first (room to copy: " + roomToCopy + ")");
            RideStore.Summary stopped = store.stop(WALL + 3000, 3000);
            RideStore.Summary saved = new RideStore(dir).get(rideId(journal));
            check(stopped.sampleCount == 3 && saved != null && !saved.active && saved.sampleCount == 3,
                    "A frame written after a failed write is kept in the saved ride (room to copy: " + roomToCopy + ")");
        }
    }
    private static File writeTemp(String content) throws Exception {
        File f = File.createTempFile("navee-tail-", ".csv");
        Files.write(f.toPath(), content.getBytes(StandardCharsets.UTF_8));
        return f;
    }
    private static void near(double expected, Double actual, String message) {
        check(actual != null && Math.abs(expected - actual) <= Math.max(1e-8, Math.abs(expected) * 1e-10),
                message + " (expected " + expected + ", got " + actual + ")");
    }
    private static void check(boolean value, String message) {
        assertions++; if (!value) throw new AssertionError(message);
    }
}
