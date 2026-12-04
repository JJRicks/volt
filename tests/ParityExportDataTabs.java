package com.jjricks.volt;

import java.util.*;

/**
 * The iPhone parity kit's golden cases for Data's tabs (ios/Parity/data-tabs-v1.json; ios/README.md, "Parity kit"):
 * StatsFavouriteOrder (resolve over tables of saved orders, stars and catalogues; move; encode), StatsCharts' windows and
 * StatsLabels' window words and unit symbols, the simulation's chart previews (ScooterSimulation.historyValue in its
 * parked scene, at ScooterService.simulationHistory's 120 fractions), ChartScale.range on a relative axis for the
 * synthetic series the Swift test also builds, the Overview's range headline and detail words, and Diagnostics' payload
 * block and which commands it hides (ScooterCommands.sensitiveCommand, diagnosticReads, Protocol.hex).
 *
 * StatsScreen.rangeHeadline, refreshOverview's detail lines and refresh's payload block are Android views' methods that
 * can't be compiled here: their lines are repeated below, word for word, over the same T and Fmt calls, and marked.
 */
final class ParityExportDataTabs {
    private ParityExportDataTabs() {}

    static String build() {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportDataTabs.java")
                .key("covers").str("StatsFavouriteOrder, StatsCharts.WINDOWS, StatsLabels, ScooterSimulation.historyValue, ChartScale, StatsScreen (overview, payloads), ScooterCommands");
        favourites(out);
        windows(out);
        simulation(out);
        scales(out);
        overview(out);
        diagnostics(out);
        out.close('}');
        return out.toString();
    }

    private static Set<String> set(String... keys) { return new LinkedHashSet<>(Arrays.asList(keys)); }

    private static void strings(ParityExport.Json out, Collection<String> items) {
        out.open('['); for (String s : items) out.str(s); out.close(']');
    }

    private static void favourites(ParityExport.Json out) {
        List<String> catalog = Arrays.asList("battery_percent", "voltage_v", "current_a", "power_w", "speed_kmh", "temperature_c", "odometer_km");
        Object[][] cases = {
            {null, set(), set()},
            {"", set("voltage_v"), set()},
            {"", set("voltage_v", "speed_kmh"), set("battery_percent")},
            {"chart:battery_percent\nreading:speed_kmh", set("voltage_v", "speed_kmh"), set("battery_percent")},
            {"reading:gone\nchart:voltage_v\nreading:voltage_v", set("voltage_v", "gone"), set("voltage_v", "power_w")},
            {"reading:voltage_v\nreading:voltage_v", set("voltage_v"), set()},
            {"reading:odometer_km\n\nchart:odometer_km", set("odometer_km", "battery_percent"), set("odometer_km", "temperature_c")},
            {"garbage", set("current_a"), set("current_a")},
        };
        out.key("favourites").open('[');
        for (Object[] c : cases) {
            @SuppressWarnings("unchecked") Set<String> readings = (Set<String>) c[1];
            @SuppressWarnings("unchecked") Set<String> charts = (Set<String>) c[2];
            List<String> order = StatsFavouriteOrder.resolve((String) c[0], readings, charts, catalog);
            out.open('{').key("saved"); if (c[0] == null) out.nul(); else out.str((String) c[0]);
            out.key("readings"); strings(out, readings);
            out.key("charts"); strings(out, charts);
            out.key("catalog"); strings(out, catalog);
            out.key("order"); strings(out, order);
            out.key("encoded").str(StatsFavouriteOrder.encode(order));
            out.key("moves").open('[');
            for (String id : order) for (int direction : new int[] {-1, 1, 0, 5}) {
                List<String> moved = new ArrayList<>(order);
                boolean result = StatsFavouriteOrder.move(moved, id, direction);
                out.open('{').key("id").str(id).key("direction").num(direction).key("result").bool(result).key("after"); strings(out, moved); out.close('}');
            }
            List<String> missing = new ArrayList<>(order);
            out.open('{').key("id").str("reading:none").key("direction").num(1).key("result").bool(StatsFavouriteOrder.move(missing, "reading:none", 1)).key("after"); strings(out, missing); out.close('}');
            out.close(']');
            out.close('}');
        }
        out.close(']');
    }

    private static void windows(ParityExport.Json out) {
        out.key("windows").open('['); for (long w : StatsCharts_WINDOWS) out.num(w); out.close(']');
        out.key("windowLabels"); strings(out, Arrays.asList(StatsLabels.windows()));
        out.key("unitSymbols").open('[');
        for (String code : new String[] {"km/h", "mph", "km", "mi", "V", "A", "W", "Wh", "Ah", "°C", "°F", "Time", "min", "%", "", "rpm"}) {
            out.open('[').str(code).str(StatsLabels.unitSymbol(code)).close(']');
        }
        out.close(']');
    }

    /** StatsCharts.WINDOWS, repeated (StatsCharts is an Android view). */
    static final long[] StatsCharts_WINDOWS = {120000, 600000, 3600000, 21600000, 86400000, 604800000, 2592000000L, 0};

    private static void simulation(ParityExport.Json out) {
        ScooterSimulation sim = new ScooterSimulation();
        out.key("simulationScene").str(sim.scene().name());
        out.key("simulation").open('[');
        String[] keys = {"power_w", "voltage_v", "temperature_c", "battery_health_percent", "battery_percent", "odometer_km", "speed_kmh", "current_a"};
        double[] bases = {120.5, 51.79, 22, 99.5, 74, 1.2, 18.3, -2.063};
        for (int k = 0; k < keys.length; k++) {
            out.open('{').key("key").str(keys[k]).key("base").dbl(bases[k]).key("values").open('[');
            for (int i = 0; i < 120; i++) {
                double fraction = i / 119d;
                out.dbl(sim.historyValue(keys[k], bases[k], fraction, 3600 * (1 - fraction)));
            }
            out.close(']').close('}');
        }
        out.close(']');
        // ScooterService.simulationHistory's point times for a window.
        out.key("simulationTimes").open('[');
        long[][] spans = {{1764700000000L, 1764700120000L}, {1764613600000L, 1764700000000L}, {0, 7}};
        for (long[] span : spans) {
            out.open('{').key("from").num(span[0]).key("to").num(span[1]).key("times").open('[');
            for (int i = 0; i < 120; i++) out.num(span[0] + (long) ((span[1] - (double) span[0]) * (i / 119d)));
            out.close(']').close('}');
        }
        out.close(']');
    }

    /** The synthetic series both sides build (a seeded walk per unit), with ChartScale.range on a relative axis. */
    private static void scales(ParityExport.Json out) {
        out.key("scales").open('[');
        String[] units = {"%", "V", "A", "W", "mph", "km/h", "°C", "°F", "mi", "", "Wh"};
        for (String unit : units) for (int seed = 1; seed <= 6; seed++) {
            double low = Double.MAX_VALUE, high = -Double.MAX_VALUE, v = seed * 7.5;
            for (int i = 0; i < 400; i++) { v += ((i * 37 + seed * 11) % 17 - 8) * .25 * seed; low = Math.min(low, v); high = Math.max(high, v); }
            ChartScale.Range r = ChartScale.range("", unit, false, low, high);
            out.open('{').key("unit").str(unit).key("seed").num(seed).key("low").dbl(low).key("high").dbl(high)
                    .key("min").dbl(r.min).key("max").dbl(r.max).close('}');
        }
        out.close(']');
    }

    /** StatsScreen.rangeHeadline, repeated (Android view method). */
    static String rangeHeadline(String value, Double number, String units) {
        if (value == null) return T.statsRangeNotReported();
        if (number == null) return T.statsRangeValue(value);
        long km = Math.round(number), miles = Math.round(number / RideStore.KM_PER_MILE);
        String amount = "km".equals(units) ? T.fmtQuantity(Fmt.integer(km), T.unitsKm())
                : "dual".equals(units) ? T.statsRangeDual(Fmt.integer(miles), T.unitsMi(), Fmt.integer(km), T.unitsKm())
                : T.fmtQuantity(Fmt.integer(miles), T.unitsMi());
        return T.statsRangeLeft(amount);
    }

    private static void overview(ParityExport.Json out) {
        out.key("headlines").open('[');
        Object[][] ranges = {{null, null}, {"About 20 km", null}, {"32.19 km", 32.19}, {"0.40 km", 0.4}, {"0.81 km", 0.8046}, {"100.00 km", 100.0},
            {"12.07 km", 12.0700}, {"2.41 km", 2.4140}, {"1.00 km", 0.5}, {"-3 km", -3.0}, {"80.47 km", 80.4672}};
        for (Object[] r : ranges) for (String units : new String[] {"mi", "km", "dual"}) {
            out.open('{').key("value"); if (r[0] == null) out.nul(); else out.str((String) r[0]);
            out.key("number"); if (r[1] == null) out.nul(); else out.dbl((Double) r[1]);
            out.key("units").str(units).key("headline").str(rangeHeadline((String) r[0], (Double) r[1], units)).close('}');
        }
        out.close(']');
        // refreshOverview's words, repeated: the pack line's parts and the ring captions.
        out.key("words").open('{').key("pack").str(T.statsPack()).key("health").str(T.statsHealth()).key("healthAfter").str(T.statsHealthAfter())
                .key("chip").str(T.statsHealthChip()).key("chipSaid").str(T.statsHealthChipSaid()).key("noReading").str(T.statsBatteryNoReading())
                .key("lastSeen").str(T.statsBatteryLastSeen()).key("savedNoTime").str(T.statsLastSeen()).key("savedWhen").str(T.statsLastSeenWhen("14:02"))
                .close('}');
    }

    /** StatsScreen.refresh's payload block, repeated (Android view method). */
    static String payloads(Map<Integer, byte[]> frames, Map<Integer, Integer> statuses) {
        StringBuilder raw = new StringBuilder();
        for (Map.Entry<Integer, byte[]> e : frames.entrySet()) {
            if (ScooterCommands.sensitiveCommand(e.getKey())) continue;
            raw.append(String.format(Locale.US, "0x%02X", e.getKey())).append("  status ").append(statuses.get(e.getKey())).append("  ")
                    .append(e.getValue().length).append(" bytes\n").append(Protocol.hex(e.getValue())).append("\n\n");
        }
        return raw.length() == 0 ? null : raw.toString().trim();
    }

    private static void diagnostics(ParityExport.Json out) {
        out.key("sensitive").open('['); for (int cmd = 0; cmd < 256; cmd++) if (ScooterCommands.sensitiveCommand(cmd)) out.num(cmd); out.close(']');
        out.key("diagnosticReads").open('['); for (int cmd : ScooterCommands.diagnosticReads()) out.num(cmd); out.close(']');
        Random random = new Random(41);
        out.key("payloads").open('[');
        int[][] sets = {{}, {0x70}, {0x70, 0x72, 0x79}, {0x30, 0x31, 0x63, 0x7a, 0x50}, {0x90, 0x7a, 0x71, 0x92, 0x0f}};
        for (int[] cmds : sets) {
            LinkedHashMap<Integer, byte[]> frames = new LinkedHashMap<>();
            LinkedHashMap<Integer, Integer> statuses = new LinkedHashMap<>();
            for (int cmd : cmds) {
                byte[] b = new byte[1 + random.nextInt(24)];
                random.nextBytes(b); b[0] = (byte) (cmd % 3 == 0 ? 0 : cmd % 5);
                frames.put(cmd, b); statuses.put(cmd, b[0] & 255);
            }
            out.open('{').key("frames").open('[');
            for (Map.Entry<Integer, byte[]> e : frames.entrySet()) out.open('[').num(e.getKey()).str(Protocol.hex(e.getValue())).close(']');
            out.close(']').key("block");
            String block = payloads(frames, statuses);
            if (block == null) out.nul(); else out.str(block);
            out.close('}');
        }
        out.close(']');
    }
}
