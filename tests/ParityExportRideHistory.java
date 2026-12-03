package com.jjricks.volt;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/**
 * The iPhone parity kit's golden cases for All rides &amp; compare (ios/Parity/ride-history-v1.json): what a ride's
 * details say (RidesScreen.buildOverview and detailSections: every tile, row, reason, chip, pill and spoken line), a
 * comparison of two rides (showComparison and compareLine), a history row's words and the list's count, in miles,
 * kilometres and both, with Celsius and Fahrenheit.
 *
 * RidesScreen is an Android view and can't run on the JVM, so the few lines that compose its text are copied here
 * from it, one for one, calling the same plain-Java helpers it calls (RideText, RideAverages, DisplayTemperature, Fmt,
 * T, RideAutoStopText). The rides are ParityExportRides' fixtures (a gap, a recovered ride, an unsigned current, an
 * odometer reset, every automatic end, the recording, short and normal rides), recorded through RideStore, and handed
 * to the Swift side as the journal's own rows. Synthetic data only.
 */
final class ParityExportRideHistory {
    private ParityExportRideHistory() {}

    private static final String[] UNITS = {"mi", "km", "dual"};

    static String build() throws Exception {
        ParityExport.Json out = new ParityExport.Json();
        try {
            out.open('{');
            out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportRideHistory.java")
                    .key("covers").str("RidesScreen's ride details (buildOverview, detailSections, efficiencyReason, battery, duration, percent), "
                            + "showComparison and compareLine, historyRow's words, updateHistoryCount, RideAutoStopText.pill and description");
            List<ParityExportRides.Ride> rides = ParityExportRides.rideFixtures();
            out.key("rides").open('[');
            for (ParityExportRides.Ride ride : rides) {
                RideStore.Summary s = ride.summary;
                out.open('{').key("name").str(ride.name);
                ParityExportRides.rows(out, ride.journal());
                // The chart's Power as ride details builds it (RidesScreen's ChartPanel: inferRegen on an unsigned ride).
                List<RideChartData.Series> chart = RideChartData.build(ride.store.trend(ride.id, RideStore.MAX_TREND_POINTS), null, true, false, s.unsignedCurrent());
                out.key("power").open('{').key("inferred").bool(chart.get(0).directionInferred).key("values").open('[');
                for (RideChartData.Value v : chart.get(0).values) { if (v.value == null) out.nul(); else out.dbl(v.value); }
                out.close(']').close('}');
                out.key("details").open('{');
                for (String units : UNITS) for (String temperature : new String[]{"c", "f"}) {
                    if (units.equals("dual") && temperature.equals("f")) continue;
                    out.key(units + "-" + temperature);
                    details(out, s, units, temperature);
                }
                out.close('}');
                out.key("row").open('{');
                for (String units : UNITS) {
                    String label = nameOf(s);
                    out.key(units).open('[').str(label).str(distance(s.distanceKm, units)).str(duration(s.shownElapsedMs))
                            .str(T.ridesHistoryRow(label + ", " + "LONG DATE" + ", " + distance(s.distanceKm, units) + ", " + duration(s.shownElapsedMs)))
                            .close(']');
                }
                out.close('}');
                out.close('}');
            }
            out.close(']');
            // Each ride beside the next, and the first beside the last.
            out.key("comparisons").open('[');
            for (int i = 0; i < rides.size(); i++) {
                int j = i + 1 < rides.size() ? i + 1 : 0;
                out.open('{').key("a").num(i).key("b").num(j);
                for (String units : UNITS) {
                    out.key(units).open('[');
                    comparison(out, rides.get(i).summary, rides.get(j).summary, units);
                    out.close(']');
                }
                out.close('}');
            }
            out.close(']');
            // RegenInference.wholeRide on scripted unsigned-current rides: riding up and slowing down, rests, a gap.
            out.key("regen").open('[');
            for (int seq = 0; seq < 6; seq++) {
                List<RegenInference.Sample> samples = new ArrayList<>();
                java.util.Random random = new java.util.Random(700 + seq);
                for (int i = 0; i < 360; i++) {
                    long t = i * (seq == 5 ? 1300L : 500L) + (i > 200 ? 40000 : 0);
                    double phase = i / (12.0 + seq * 3), speed = Math.max(0, 18 + 12 * StrictMath.sin(phase) + random.nextGaussian() * 0.3);
                    double next = 18 + 12 * StrictMath.sin((i + 1) / (12.0 + seq * 3));
                    boolean braking = next < speed - 0.2, resting = i % 70 < 8;
                    double amps = resting ? 0.4 : braking ? 3 + random.nextDouble() * 6 : 6 + random.nextDouble() * 14;
                    double volts = 50.5 - i * 0.004 + (braking && !resting ? amps * 0.09 : -amps * 0.09) + random.nextGaussian() * 0.02;
                    double watts = (seq == 3 && braking ? -1 : 1) * amps * volts;
                    if (seq == 4 && i % 37 == 0) volts = Double.NaN;
                    samples.add(new RegenInference.Sample(t, watts, volts, resting && seq != 2 ? 0 : speed, i > 200 ? 1 : 0));
                }
                RegenInference.Label[] labels = RegenInference.wholeRide(samples);
                out.open('{').key("samples").open('[');
                for (int i = 0; i < samples.size(); i++) {
                    RegenInference.Sample x = samples.get(i);
                    out.open('[').num(x.timeMs).dbl(x.watts).dbl(x.volts).dbl(x.speedKmh).num(x.segment).str(labels[i].name()).close(']');
                }
                out.close(']').close('}');
            }
            out.close(']');
            out.key("counts").open('[');
            for (int n : new int[]{0, 1, 2, 3, 21, 135, 1000}) out.open('[').num(n).str(historyCount(n)).close(']');
            out.close(']');
            out.close('}');
        } finally {
            ParityExportRides.removeFixtures();
        }
        return out.toString();
    }

    // ---------------------------------------------------------------- a ride's details (RidesScreen, copied)

    private static void details(ParityExport.Json out, RideStore.Summary ride, String units, String temperatureUnit) {
        out.open('{');
        out.key("title").str(nameOf(ride));
        Double average = RideAverages.speedKmh(ride);
        tiles(out, "journey", new String[]{"route", T.ridesTileDistance(), ride.odometerReset ? "—" : distance(ride.distanceKm, units), "clock", T.ridesTileDuration(), duration(ride.shownElapsedMs),
                "speed", T.ridesTileAvgSpeed(), speed(average, units), "speed", T.ridesTileMaxSpeed(), speed(ride.maximumSpeedKmh, units)});
        str(out, "journeyReason", ride.odometerReset ? T.ridesReasonOdometerReset() : null);
        boolean batteryGain = ride.batteryDropPercent != null && ride.batteryDropPercent < 0;
        tiles(out, "energyTiles", new String[]{"battery", batteryGain ? T.ridesTileBatteryGain() : T.ridesTileBatteryDrop(), battery(ride), "route", T.ridesTilePerDistance(), efficiency(ride, units),
                "bolt", T.ridesTileThroughput(), quantity(ride.measuredThroughputWh, T.unitsWattHour(), 2), "bolt", T.ridesPowerCoverage(), percent(ride.electricalCoverage)});
        String batteryDescription = null;
        if (ride.batteryDropPercent != null && Double.isFinite(ride.batteryDropPercent))
            batteryDescription = batteryGain ? T.ridesBatteryGainDescriptionCount(Math.round(Math.abs(ride.batteryDropPercent)), Math.round(Math.abs(ride.batteryDropPercent)))
                    : T.ridesBatteryDropDescriptionCount(Math.round(Math.abs(ride.batteryDropPercent)), Math.round(Math.abs(ride.batteryDropPercent)));
        str(out, "batteryDescription", batteryDescription);
        str(out, "efficiencyReason", efficiencyReason(ride));
        RideStore.Summary s = ride;
        out.key("directionChip").str(s.directionConfirmed ? T.ridesDirectionChipConfirmed() : RidesScreenText.directionUnconfirmedChip());
        out.key("directionReason").str(s.directionConfirmed ? T.ridesDirectionConfirmed() : T.ridesDirectionUnconfirmed());
        boolean partialDirection = s.confirmedDirectionCoverageMs > 0 && !s.directionConfirmed;
        out.key("energyRows").open('[');
        String draw = quantity(s.drawWh, "Wh", 2), input = quantity(s.returnedWh, "Wh", 2);
        row(out, partialDirection ? T.ridesDrawShort() : T.ridesDraw(), draw, partialDirection ? T.ridesDrawPartial() : null, null);
        row(out, partialDirection ? T.ridesInputShort() : T.ridesInput(), input, partialDirection ? T.ridesInputPartial() : null, null);
        row(out, T.ridesNetEnergy(), quantity(s.netConsumptionWh, "Wh", 2), null, null);
        row(out, s.netWhPerKm == null ? T.ridesThroughputPerDistance() : T.ridesNetPerDistance(), efficiency(s, units), null, efficiencyReason(s));
        out.close(']');
        if (partialDirection) {
            out.key("split").open('[').str(T.ridesDirectionConfirmedFor(duration(s.confirmedDirectionCoverageMs)))
                    .str(T.ridesDirectionUnconfirmedFor(duration(s.unconfirmedDirectionCoverageMs)))
                    .str(T.ridesDirectionSplitDescription(duration(s.confirmedDirectionCoverageMs), duration(s.unconfirmedDirectionCoverageMs))).close(']');
        } else out.key("split").nul();
        out.key("qualityRows").open('[');
        row(out, T.ridesPowerCoverage(), percent(s.electricalCoverage), null, null);
        row(out, T.ridesObservedRecorded(), duration(s.electricalCoverageMs) + " / " + duration(s.elapsedMs), null, null);
        row(out, T.ridesUnobservedPower(), duration(s.skippedElectricalMs), null, null);
        row(out, T.ridesSamplesGaps(), String.format(Fmt.locale(Locale.US), "%,d / %,d", s.sampleCount, s.gapCount), null, null);
        row(out, T.ridesMovingStationary(), duration(s.movingMs) + " / " + duration(s.stationaryMs), null, null);
        row(out, T.ridesMovingThroughput(), quantity(s.movingThroughputWh, "Wh", 2), null, null);
        row(out, T.ridesStationaryThroughput(), quantity(s.stationaryThroughputWh, "Wh", 2), null, null);
        row(out, T.ridesUnknownMotion(), quantity(s.unknownMotionThroughputWh, "Wh", 2), null, null);
        // A min / max pair whose minimum is missing reads quiet (quiet(quality, 2) and quiet(quality, 0)).
        quietRow(out, T.ridesVoltageMinMax(), T.fmtDual(measured(quantity(s.minimumVoltageV, "V", 2)), measured(quantity(s.maximumVoltageV, "V", 2))), s.minimumVoltageV == null);
        row(out, T.ridesPeakPower(), quantity(s.peakAbsolutePowerW, "W", 0), null, null);
        quietRow(out, T.ridesTemperature(), T.fmtDual(measured(temperature(s.minimumTemperatureC, temperatureUnit)), measured(temperature(s.maximumTemperatureC, temperatureUnit))), s.minimumTemperatureC == null);
        out.close(']');
        str(out, "recoveredPill", s.recovered ? T.ridesRecoveredGap() : null);
        boolean automatic = s.automaticStop || s.noMotionStop;
        str(out, "automaticPill", automatic ? RideAutoStopText.pill(s) : null);
        str(out, "automaticDescription", automatic ? RideAutoStopText.description(s) : null);
        str(out, "notes", s.notes.isEmpty() ? null : s.notes);
        out.close('}');
    }

    /** tiles(): [glyph, label, value], a null value read as rides_not_measured. */
    private static void tiles(ParityExport.Json out, String key, String[] cells) {
        out.key(key).open('[');
        for (int i = 0; i < cells.length; i += 3)
            out.open('[').str(cells[i]).str(cells[i + 1]).str(cells[i + 2] == null ? T.ridesNotMeasured() : cells[i + 2]).close(']');
        out.close(']');
    }
    /** valueRow(): [label, shown value, quiet, partial spoken or null, reason or null]. */
    private static void row(ParityExport.Json out, String title, String value, String partial, String reason) {
        String shown = measured(value);
        out.open('[').str(title).str(shown).bool(value == null || value.equals("—"));
        if (partial == null) out.nul(); else out.str(partial + ", " + shown);
        if (reason == null) out.nul(); else out.str(reason);
        out.close(']');
    }
    private static void quietRow(ParityExport.Json out, String title, String value, boolean quiet) {
        out.open('[').str(title).str(value).bool(quiet).nul().nul().close(']');
    }
    private static void str(ParityExport.Json out, String key, String value) {
        out.key(key);
        if (value == null) out.nul(); else out.str(value);
    }

    // ---------------------------------------------------------------- comparison (RidesScreen, copied)

    private static void comparison(ParityExport.Json out, RideStore.Summary a, RideStore.Summary b, String units) {
        compareLine(out, T.ridesTileDistance(), distance(a.distanceKm, units), distance(b.distanceKm, units), null, null);
        compareLine(out, T.ridesTileDuration(), duration(a.shownElapsedMs), duration(b.shownElapsedMs), null, null);
        compareLine(out, T.ridesTileAvgSpeed(), speed(RideAverages.speedKmh(a), units), speed(RideAverages.speedKmh(b), units), null, null);
        compareLine(out, T.ridesCompareBatteryChange(), change(a.batteryDropPercent), change(b.batteryDropPercent), null, null);
        compareLine(out, T.ridesCompareMeasuredThroughput(), quantity(a.measuredThroughputWh, "Wh", 2), quantity(b.measuredThroughputWh, "Wh", 2), null, null);
        compareLine(out, T.ridesNetEnergy(), quantity(a.netConsumptionWh, "Wh", 2), quantity(b.netConsumptionWh, "Wh", 2), null, null);
        compareLine(out, T.ridesCompareEnergyPerDistance(), efficiency(a, units), efficiency(b, units), efficiencyReason(a), efficiencyReason(b));
        compareLine(out, T.ridesPowerCoverage(), percent(a.electricalCoverage), percent(b.electricalCoverage), null, null);
        compareLine(out, T.ridesCompareGaps(), Long.toString(a.shownGapCount), Long.toString(b.shownGapCount), null, null);
        compareLine(out, T.ridesCompareMinVoltage(), quantity(a.minimumVoltageV, "V", 2), quantity(b.minimumVoltageV, "V", 2), null, null);
        compareLine(out, T.ridesStationaryThroughput(), quantity(a.stationaryThroughputWh, "Wh", 2), quantity(b.stationaryThroughputWh, "Wh", 2), null, null);
    }
    /** [title, first, second, reason on tap or null, spoken]. */
    private static void compareLine(ParityExport.Json out, String title, String firstIn, String secondIn, String firstReason, String secondReason) {
        String first = measured(firstIn), second = measured(secondIn);
        String spokenFirst = firstReason == null ? first : first + " (" + firstReason + ")", spokenSecond = secondReason == null ? second : second + " (" + secondReason + ")";
        String reason = null;
        if (firstReason != null || secondReason != null) {
            reason = firstReason != null && firstReason.equals(secondReason) ? firstReason
                    : firstReason == null ? T.ridesCompareReasonSecond(secondReason) : secondReason == null ? T.ridesCompareReasonFirst(firstReason)
                    : T.ridesCompareReasonBoth(firstReason, secondReason);
        }
        out.open('[').str(title).str(first).str(second);
        if (reason == null) out.nul(); else out.str(reason);
        out.str(T.ridesCompareLineDescription(title, spokenFirst, spokenSecond)).close(']');
    }

    // ---------------------------------------------------------------- RidesScreen's helpers, copied

    private static String historyCount(int savedCount) { return savedCount == 0 ? T.ridesHistoryNone() : T.ridesHistoryCount(savedCount, savedCount); }
    static String nameOf(RideStore.Summary s) { return s.label.isEmpty() ? T.ridesDefaultName() : s.label; }
    private static String measured(String value) { return value == null ? T.ridesNotMeasured() : value; }
    private static String percent(double coverage) { return T.fmtPercent(Fmt.decimal(Locale.US, coverage * 100, 0)); }
    static String duration(long millis) {
        long seconds = Math.max(0, millis) / 1000;
        return seconds >= 3600 ? String.format(Locale.US, "%dh %02dm", seconds / 3600, seconds % 3600 / 60)
                : seconds >= 60 ? String.format(Locale.US, "%dm %02ds", seconds / 60, seconds % 60) : seconds + "s";
    }
    private static String distance(Double km, String units) { return km == null ? T.ridesNotMeasured() : RideText.distance(km, units).toString(); }
    private static String speed(Double kmh, String units) { return kmh == null ? T.ridesNotMeasured() : RideText.speed(kmh, units).toString(); }
    private static String efficiency(RideStore.Summary s, String units) {
        Double km = s.netWhPerKm == null ? s.throughputWhPerKm : s.netWhPerKm;
        Double mi = s.netWhPerMile == null ? s.throughputWhPerMile : s.netWhPerMile;
        if (km == null || mi == null) return "—";
        return RideText.efficiency(km, mi, s.netWhPerKm != null, units).toString();
    }
    private static String quantity(Double value, String unit, int decimals) { return value == null ? null : RideText.quantity(value, unit, decimals).toString(); }
    private static String temperature(Double celsius, String unit) { return celsius == null ? null : DisplayTemperature.format(celsius, unit, 0); }
    private static String change(Double drop) {
        if (drop == null) return null;
        long points = Math.round(Math.abs(drop));
        return points == 0 ? T.fmtPercent(Fmt.integer(points)) : (drop >= 0 ? "−" : "+") + T.fmtPercent(Fmt.integer(points));
    }
    private static String battery(RideStore.Summary s) {
        return s.batteryDropPercent == null || !Double.isFinite(s.batteryDropPercent) ? T.ridesNotMeasured()
                : T.fmtPercent(Fmt.integer(Math.round(Math.abs(s.batteryDropPercent))));
    }
    private static String efficiencyReason(RideStore.Summary s) {
        if ((s.netWhPerKm == null ? s.throughputWhPerKm : s.netWhPerKm) != null) return null;
        if (s.odometerReset) return T.ridesReasonOdometerReset();
        if (s.distanceKm == null) return T.ridesReasonNoOdometer();
        if (s.distanceKm + 1e-9 < RideStore.MIN_EFFICIENCY_DISTANCE_KM) return T.ridesReasonTooShort();
        if (s.electricalCoverage < RideStore.MIN_EFFICIENCY_COVERAGE) return T.ridesReasonLowCoverage();
        return T.ridesNotMeasured();
    }

    /** RidesScreen.directionUnconfirmedChip. */
    static final class RidesScreenText {
        static String directionUnconfirmedChip() { return T.ridesDirectionChipUnconfirmed(); }
    }

    // ---- The check on another machine ------------------------------------------------------------------------------

    /**
     * Whether the committed file still matches this JDK's output where the bytes differ: the doubles (16 hex digits of
     * their bits) in the columns that hold them (each ride's power values; a regen sample's watts, volts and speed) may
     * be within 1e-9 relative of the committed ones, as charts and inference run Java's Math, whose last bits differ
     * between JDKs and platforms. Every other token, a 16-hex-digit string anywhere else included, is exact.
     */
    static boolean matches(byte[] committed, byte[] wanted) {
        List<String[]> a = tokens(new String(committed, java.nio.charset.StandardCharsets.UTF_8));
        List<String[]> b = tokens(new String(wanted, java.nio.charset.StandardCharsets.UTF_8));
        if (a.size() != b.size()) { if (!quiet) System.err.println("ride-history-v1.json: " + a.size() + " tokens committed, " + b.size() + " now"); return false; }
        int close = 0;
        for (int i = 0; i < a.size(); i++) {
            String x = a.get(i)[0], y = b.get(i)[0], path = a.get(i)[1];
            if (x.equals(y)) continue;
            boolean column = path.equals(b.get(i)[1]) && (path.matches(".*/power/values\\[[0-9]+\\]") || path.matches(".*/samples\\[\\]\\[[123]\\]"));
            if (column && x.matches("\"[0-9a-f]{16}\"") && y.matches("\"[0-9a-f]{16}\"")) {
                double u = Double.longBitsToDouble(Long.parseUnsignedLong(x.substring(1, 17), 16));
                double v = Double.longBitsToDouble(Long.parseUnsignedLong(y.substring(1, 17), 16));
                if (Double.isFinite(u) && Double.isFinite(v) && Math.abs(u - v) <= 1e-9 * Math.max(Math.abs(u), Math.abs(v))) { close++; continue; }
            }
            if (!quiet) System.err.println("ride-history-v1.json: token " + i + " at " + path + ": committed " + x + ", now " + y);
            return false;
        }
        if (!quiet) System.out.println("ride-history-v1.json: " + close + " doubles differ from this JDK's in the last bits only (within 1e-9)");
        return true;
    }

    /** JSON tokens with their path: /key in an object, [] in an outer array, [n] in the innermost (samples[][1]). */
    private static List<String[]> tokens(String json) {
        List<String[]> out = new ArrayList<>();
        List<Object[]> frames = new ArrayList<>(); // {Boolean array, String key, int[] index}
        int i = 0, n = json.length();
        while (i < n) {
            char c = json.charAt(i);
            if (Character.isWhitespace(c) || c == ':') { i++; continue; }
            Object[] top = frames.isEmpty() ? null : frames.get(frames.size() - 1);
            if (c == ',') { if (top != null && (Boolean) top[0]) ((int[]) top[2])[0]++; i++; continue; }
            if (c == '}' || c == ']') { frames.remove(frames.size() - 1); out.add(new String[]{String.valueOf(c), ""}); i++; continue; }
            if (c == '{' || c == '[') {
                out.add(new String[]{String.valueOf(c), path(frames)});
                frames.add(new Object[]{c == '[', null, new int[]{0}});
                i++; continue;
            }
            int j = i;
            if (c == '"') { j = i + 1; while (json.charAt(j) != '"') j += json.charAt(j) == '\\' ? 2 : 1; j++; }
            else while (j < n && ",:]}".indexOf(json.charAt(j)) < 0 && !Character.isWhitespace(json.charAt(j))) j++;
            String token = json.substring(i, j);
            if (c == '"' && top != null && !(Boolean) top[0] && skip(json, j) < n && json.charAt(skip(json, j)) == ':') {
                top[1] = token.substring(1, token.length() - 1);
                out.add(new String[]{token, "key"});
            } else out.add(new String[]{token, path(frames)});
            i = j;
        }
        return out;
    }
    private static String path(List<Object[]> frames) {
        StringBuilder p = new StringBuilder();
        for (int k = 0; k < frames.size(); k++) {
            Object[] f = frames.get(k);
            if (!(Boolean) f[0]) p.append('/').append(f[1]);
            else p.append(k == frames.size() - 1 ? "[" + ((int[]) f[2])[0] + "]" : "[]");
        }
        return p.toString();
    }
    private static int skip(String s, int j) { while (j < s.length() && Character.isWhitespace(s.charAt(j))) j++; return j; }

    /** The check's own proof, run before every --check: a last-bit change in a double column passes; a 1e-6 change, or
     *  a last-bit change anywhere else, fails. */
    static void selfTest() {
        quiet = true;
        try { selfTestCases(); } finally { quiet = false; }
    }
    /** Messages off while the self-test runs its failing cases on purpose. */
    private static boolean quiet;
    private static void selfTestCases() {
        String v = String.format(java.util.Locale.ROOT, "%016x", Double.doubleToLongBits(6.85));
        String up = String.format(java.util.Locale.ROOT, "%016x", Double.doubleToLongBits(Math.nextUp(6.85)));
        String far = String.format(java.util.Locale.ROOT, "%016x", Double.doubleToLongBits(6.85 * (1 + 1e-6)));
        String base = "{\"rides\":[{\"name\":\"" + v + "\",\"power\":{\"inferred\":false,\"values\":[null,\"" + v + "\"]}}],"
                + "\"regen\":[{\"samples\":[[0,\"" + v + "\",\"" + v + "\",\"" + v + "\",0,\"UNKNOWN\"]]}]}";
        java.util.function.BiFunction<Integer, String, String> at = (k, with) -> {
            int from = -1; for (int m = 0; m <= k; m++) from = base.indexOf(v, from + 1);
            return base.substring(0, from) + with + base.substring(from + 16);
        };
        check(matches(utf8(base), utf8(base)), "the same file");
        for (int k = 1; k <= 4; k++) check(matches(utf8(base), utf8(at.apply(k, up))), "a last-bit change in double column " + k);
        for (int k = 1; k <= 4; k++) check(!matches(utf8(base), utf8(at.apply(k, far))), "a 1e-6 change in double column " + k);
        check(!matches(utf8(base), utf8(at.apply(0, up))), "a last-bit change in a name");
        check(!matches(utf8(base), utf8(base.replace("UNKNOWN", "REGEN"))), "a label");
        check(!matches(utf8(base), utf8(base.replace("false", "true"))), "a flag");
    }
    private static byte[] utf8(String s) { return s.getBytes(java.nio.charset.StandardCharsets.UTF_8); }
    private static void check(boolean ok, String what) { if (!ok) throw new AssertionError("ParityExportRideHistory.matches: " + what); }
}
