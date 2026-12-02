package com.jjricks.volt;

import java.util.Locale;

/**
 * The iPhone parity kit's golden cases for the display units (ios/Parity/units-v1.json; ios/README.md, "Parity kit"):
 * DisplayUnits (speeds, speed ranges, the speed settings' labels and slider ends, metricText), DisplayTemperature,
 * ChargingPillStatus.degrees, ReadingUnits.smallPart's plain split, the unit words and settings wording, and the unit
 * rules of three Android screens that can't be compiled here (DashboardScreen.format, StatsScreen.display and
 * MainActivity's Maximum speed card), built from the same pure calls those screens make, in their order.
 *
 * Every expected value is what the Java computes, in English. Display only: units never change a value sent.
 */
final class ParityExportUnits {
    private ParityExportUnits() {}

    private static final String[] UNITS = {"mi", "km", "dual"}, TEMPS = {"c", "f"};
    private static final double[] SPEEDS = {0, 0.04, 0.05, 0.15, 0.25, 1.005, 8, 12.5, 15.0, 16.09344, 20, 24.95, 25, 25.05, 31.5, 32,
            49.99, 99.95, 100, 1234.5678, -0.04, -3.2, 1e-7};
    private static final double[] TEMPERATURES = {-40, -17.8, -17.7777, -0.4, -0.5, -0.6, 0, 0.4, 0.5, 1.5, 2.5, 12.345, 23.5, 24, 31,
            37.5, 45.25, 60, 100, Double.NaN, Double.POSITIVE_INFINITY};
    private static final double[] DISTANCES = {0, 0.004, 0.005, 1.005, 7.5, 12.345, 31, 31.4, 49.5, 100, 160.9344, 707.1, 1234.5678,
            99999.99};
    private static final String[] TEXTS = {"12.5 km", "15.0 km/h", "3 trips · 12.50 km · 25.0 km/h top", "012.5 km", "12.5 kms",
            "12.5 km/hx", "no distance", "", "1 km, 2 km and 3.25 km/h", "7.80 km (estimate)"};
    private static final String[] SPEED_FEATURES = {"start_speed", "speed_limit", "maximum_speed", "drive_speed_limit"};
    private static final String[] OTHER_FEATURES = {"lock", "cruise_control", "tail_light"};

    static String units() {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportUnits.java")
                .key("covers").str("DisplayUnits, DisplayTemperature, ChargingPillStatus.degrees, ReadingUnits.smallPart, the unit "
                        + "words, MoreScreen's Units settings, and the unit rules of DashboardScreen.format, StatsScreen.display and "
                        + "MainActivity's Maximum speed card");
        words(out);
        out.key("cases").open('[');
        for (double v : SPEEDS)
            for (String u : UNITS) {
                one(out, "speed", v, u, null, null, DisplayUnits.speed(v, u));
                one(out, "dashboard", v, u, "c", "speed_kmh", dashboard("speed_kmh", v, u, "c"));
                one(out, "liveStats", v, u, "c", "speed_kmh", liveStats("speed_kmh", Telemetry.format(v, 1) + " km/h", v, u, "c"));
            }
        for (int low : new int[] {0, 5, 8})
            for (int high : new int[] {20, 25, 32})
                for (String u : UNITS)
                    out.open('{').key("kind").str("speedRange").key("low").num(low).key("high").num(high).key("units").str(u)
                            .key("expect").str(DisplayUnits.speedRange(low, high, u)).close('}');
        for (double v : DISTANCES)
            for (String u : UNITS) {
                one(out, "dashboard", v, u, "c", "odometer_km", dashboard("odometer_km", v, u, "c"));
                one(out, "liveStats", v, u, "c", "odometer_km", liveStats("odometer_km", Telemetry.format(v, 1) + " km", v, u, "c"));
                one(out, "liveStats", v, u, "c", "remaining_range_km", liveStats("remaining_range_km", Telemetry.format(v, 0) + " km", v, u, "c"));
                one(out, "rangeLeft", v, u, null, null, T.dashboardRangeLeft(T.dashboardAbout(RangeFigure.of(v, u))));
            }
        for (double v : TEMPERATURES)
            for (String t : TEMPS) {
                for (int decimals : new int[] {0, 1}) one(out, "temperature", v, null, t, String.valueOf(decimals), DisplayTemperature.format(v, t, decimals));
                one(out, "temperatureRange", v, null, t, null, DisplayTemperature.range(v - 2.5, v, t, 0));
                one(out, "dashboard", v, "mi", t, "temperature_c", dashboard("temperature_c", v, "mi", t));
                one(out, "liveStats", v, "mi", t, "battery_temperature_c", liveStats("battery_temperature_c", Telemetry.format(v, 0) + " °C", v, "mi", t));
                if (Double.isFinite(v)) {
                    one(out, "pillDegrees", v, null, t, null, Long.toString(ChargingPillStatus.degrees(v, "f".equals(t))));
                    out.open('{').key("kind").str("fromCelsius").key("value").dbl(v).key("temperature").str(t)
                            .key("number").dbl(DisplayTemperature.fromCelsius(v, t)).key("back").dbl(DisplayTemperature.toCelsius(v, t)).close('}');
                }
            }
        one(out, "temperature", null, null, "c", "0", DisplayTemperature.format(null, "c", 0));
        for (String key : new String[] {"temperature_c", "battery_temperature_c", "controller_temperature_c", "temperature_exposure_s",
                "temperature_sign", "voltage_v", "temperature_c_raw"})
            out.open('{').key("kind").str("isTemperature").key("key").str(key).key("expect").bool(DisplayTemperature.isTemperature(key)).close('}');
        for (String text : TEXTS)
            for (String u : UNITS) {
                out.open('{').key("kind").str("metricText").key("text").str(text).key("units").str(u)
                        .key("expect").str(DisplayUnits.metricText(text, u)).close('}');
                out.open('{').key("kind").str("liveStatsText").key("key").str("stored_trips").key("text").str(text).key("units").str(u)
                        .key("expect").str(liveStats("stored_trips", text, null, u, "c")).close('}');
            }
        for (String key : SPEED_FEATURES) features(out, ScooterCommands.find(key));
        for (String key : OTHER_FEATURES) if (ScooterCommands.known(key)) features(out, ScooterCommands.find(key));
        for (int kmh = 0; kmh <= 60; kmh++)
            for (String u : UNITS)
                out.open('{').key("kind").str("topSpeed").key("kmh").num(kmh).key("units").str(u)
                        .key("number").str(topNumber(kmh, u)).key("unit").str(topUnit(kmh, u)).key("spoken").str(topSpoken(kmh, u))
                        .key("set").str(T.mainSpeedSet(topSpoken(kmh, u))).close('}');
        for (String u : UNITS) out.open('{').key("kind").str("topSpeedUnitNone").key("units").str(u).key("expect").str(topUnit(null, u)).close('}');
        for (String u : UNITS)
            for (String t : TEMPS)
                out.open('{').key("kind").str("summary").key("units").str(u).key("temperature").str(t).key("expect").str(summary(u, t)).close('}');
        for (String value : new String[] {"24 °C", "75 °F", "100.00 mi", "62.14 mi / 100.00 km", "25.0 km/h", "15.5 mph", "31 mi",
                "930 W", "98 %", "SPORT", "—", "12", "3 (raw)", "4 abcdef", "12 μs", "1 2", " mi"})
            out.open('{').key("kind").str("split").key("text").str(value).key("small").str(small(value)).close('}');
        // The tiles' parts (ReadingUnits.gaugeParts), with the screens' Formatted parts where they have them and without.
        for (double v : SPEEDS)
            for (String u : UNITS) {
                gauge(out, DisplayUnits.speed(v, u), DisplayUnits.speedQuantity(v, u));
                gauge(out, dashboard("odometer_km", Math.abs(v) * 7, u, "c"), null);
                gauge(out, RangeFigure.of(Math.abs(v), u).toString(), RangeFigure.of(Math.abs(v), u));
            }
        for (double v : TEMPERATURES)
            for (String t : TEMPS) if (Double.isFinite(v)) gauge(out, DisplayTemperature.format(v, t, 0), DisplayTemperature.quantity(v, t, 0));
        for (String text : new String[] {"SPORT", "3 (raw)", "—", "12", "1 2 / 3 4", "x 5 km"}) gauge(out, text, null);
        out.close(']');
        out.close('}');
        return out.toString();
    }

    private static void one(ParityExport.Json out, String kind, Double value, String units, String temperature, String key, String expect) {
        out.open('{').key("kind").str(kind);
        out.key("value");
        if (value == null) out.nul(); else out.dbl(value);
        if (units != null) out.key("units").str(units);
        if (temperature != null) out.key("temperature").str(temperature);
        if (key != null) out.key("key").str(key);
        out.key("expect").str(expect);
        out.close('}');
    }

    /** Every value a speed setting may hold (and one past each end), labelled and sent. */
    private static void features(ParityExport.Json out, ScooterCommands.Feature f) {
        for (String u : UNITS) {
            out.open('{').key("kind").str("feature").key("key").str(f.key).key("units").str(u).key("labels").open('[');
            for (int v = f.min - 1; v <= f.max + 1; v++) {
                out.open('[').num(v).str(DisplayUnits.featureValue(f, v, u)).str(DisplayUnits.featureValueText(f, v, u))
                        .str(f.key.equals("start_speed") && v == 0 ? T.mainValueStandingStart() : DisplayUnits.featureValueText(f, v, u)).close(']');
            }
            out.close(']');
            String[] ends = DisplayUnits.sliderEnds(f, u);
            out.key("ends").open('[').str(ends[0]).str(ends[1]).close(']');
            out.close('}');
        }
    }

    private static void words(ParityExport.Json out) {
        out.key("words").open('{')
                .key("km").str(T.unitsKm()).key("mi").str(T.unitsMi()).key("kmh").str(T.unitsKmh()).key("mph").str(T.unitsMph())
                .key("celsius").str(UnitCode.CELSIUS.symbol()).key("fahrenheit").str(UnitCode.FAHRENHEIT.symbol())
                .key("title").str(T.moreUnitsTitle()).key("distance").str(T.moreUnitsDistance())
                .key("miles").str(T.moreUnitsMiles()).key("kilometres").str(T.moreUnitsKm()).key("both").str(T.moreUnitsBoth())
                .key("temperature").str(T.moreUnitsTemperature()).key("celsiusOption").str(T.moreUnitsCelsius())
                .key("fahrenheitOption").str(T.moreUnitsFahrenheit()).key("standingStart").str(T.mainValueStandingStart())
                .key("about").str(T.dashboardAbout("%1$s")).key("rangeLeft").str(T.dashboardRangeLeft("%1$s"))
                .key("dual").str(T.fmtDual("%1$s", "%2$s")).key("quantity").str(T.fmtQuantity("%1$s", "%2$s"))
                .key("range").str(T.fmtRange("%1$s", "%2$s", "%3$s")).key("statsDual").str(T.statsValueDual("%1$s", "%2$s"))
                .key("speedUnitDual").str(T.mainSpeedUnitDual("%1$s")).key("speedSet").str(T.mainSpeedSet("%1$s"))
                .key("spokenKm").str(T.mainSpeedSpokenKm("%1$s")).key("spokenMi").str(T.mainSpeedSpokenMi("%1$s", "%2$s"));
        out.close('}');
    }

    /** DashboardScreen.format for a reading with a number (its unit branches, in its order). */
    private static String dashboard(String key, double number, String units, String temperature) {
        if (DisplayTemperature.isTemperature(key)) return DisplayTemperature.format(number, temperature, 0);
        if (key.endsWith("_kmh")) return DisplayUnits.speed(number, units);
        if (key.endsWith("_km")) return DisplayUnits.metricText(String.format(Locale.US, "%.2f km", number), units);
        throw new IllegalArgumentException(key);
    }

    /** StatsScreen.display's unit branches (Live Stats), after its drive-mode branch; value is the reading's text. */
    private static String liveStats(String key, String value, Double number, String units, String temperature) {
        if (DisplayTemperature.isTemperature(key) && number != null) return DisplayTemperature.format(number, temperature, 0);
        if (key.equals("stored_trips")) return DisplayUnits.metricText(value, units);
        if (number == null || "km".equals(units)) return value;
        boolean speed = key.endsWith("_kmh"), distance = key.endsWith("_km");
        if (!speed && !distance) return value;
        String converted = T.fmtQuantity(Fmt.decimal(Locale.US, number / RideStore.KM_PER_MILE, 2), speed ? T.unitsMph() : T.unitsMi());
        return "dual".equals(units) ? T.statsValueDual(value, converted) : converted;
    }

    /** MainActivity's speed card: number(kmh, units). */
    private static String topNumber(int kmh, String units) { return "km".equals(units) ? Fmt.integer(kmh) : Fmt.integer(Math.round(kmh / 1.609344)); }

    /** MainActivity's speed card: its unit line. */
    private static String topUnit(Integer actual, String units) {
        return "km".equals(units) ? T.unitsKmh() : "dual".equals(units) && actual != null ? T.mainSpeedUnitDual(Fmt.integer(actual)) : T.unitsMph();
    }

    /** MainActivity's speed card: spoken(kmh, units). */
    private static String topSpoken(int kmh, String units) {
        return "km".equals(units) ? T.mainSpeedSpokenKm(Fmt.integer(kmh)) : T.mainSpeedSpokenMi(topNumber(kmh, units), Fmt.integer(kmh));
    }

    /** MoreScreen.unitsSummary's units part (the time format is not on the iPhone yet). */
    private static String summary(String units, String temperature) {
        return ("km".equals(units) ? "km" : "dual".equals(units) ? "mi + km" : "mi") + " · " + ("f".equals(temperature) ? "°F" : "°C");
    }

    /** ReadingUnits.gaugeParts with and without the Formatted parts: both must give the same three parts. */
    private static void gauge(ParityExport.Json out, String text, Formatted parts) {
        String[] plain = ReadingUnits.gaugeParts(text, null);
        String[] withParts = parts == null ? plain : ReadingUnits.gaugeParts(text, parts);
        out.open('{').key("kind").str("gauge").key("text").str(text)
                .key("expect").open('[').str(withParts[0]).str(withParts[1]).str(withParts[2]).close(']')
                .key("plain").open('[').str(plain[0]).str(plain[1]).str(plain[2]).close(']').close('}');
    }

    /** ReadingUnits.smallPart's plain split: the unit part, or "" for none. */
    private static String small(String value) {
        int[] part = ReadingUnits.smallPart(value, null);
        return part == null ? "" : value.substring(part[0] + 1, part[1]);
    }
}
