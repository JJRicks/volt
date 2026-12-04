package com.jjricks.volt;

import java.io.File;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * The iPhone parity kit's golden cases for Usable ride energy (ios/Parity/capacity-v1.json; ios/README.md, "Parity kit"):
 * BatteryCapacityEstimate.calculate over the synthetic rides of tests/BatteryCapacityEstimateTest.java, recorded through a
 * real RideStore. Per case: each ride's journal rows at the moment its snapshot was taken (an active ride twice, before
 * and after more samples), a fixed id per recording (a ride given twice shares it), the scooter, the time, the window,
 * the model's reference and any charge evidence; then every field of Java's Result. Also studentT90 and the short
 * reasons. The Swift side replays each journal (RideStore.replay, the trend's 600 points) and must get Java's Result:
 * exactly, except the 90% ranges, which pass through sqrt (within 1e-9 relative).
 *
 * Synthetic data only: made-up scooter ids and readings.
 */
final class ParityExportCapacity {
    private ParityExportCapacity() {}

    private static final long NOW = 1800000000000L, DAY = 86400000L;
    private static final List<File> folders = new ArrayList<>();
    /** The distinct journals, by their bytes, in the order first met. */
    private static final Map<String, File> journals = new LinkedHashMap<>();
    private static final RideStore.CurrentDirection POS = RideStore.CurrentDirection.POSITIVE_IS_DRAW,
            NEG = RideStore.CurrentDirection.NEGATIVE_IS_DRAW, UNC = RideStore.CurrentDirection.UNCONFIRMED;

    /** A ride as BatteryCapacityEstimate takes it, with the journal as it was when the snapshot was taken. */
    private static final class Snap {
        final BatteryCapacityEstimate.Ride ride;
        final File journal;
        Snap(BatteryCapacityEstimate.Ride ride, File journal) { this.ride = ride; this.journal = journal; }
    }

    private static final class Fixture {
        final RideStore store;
        final File directory;
        final String id;
        final long wall;
        Fixture(RideStore store, File directory, String id, long wall) { this.store = store; this.directory = directory; this.id = id; this.wall = wall; }

        Snap snap() throws Exception {
            File copy = new File(folder(), id + ".csv");
            Files.copy(new File(directory, id + ".csv").toPath(), copy.toPath(), StandardCopyOption.REPLACE_EXISTING);
            return new Snap(new BatteryCapacityEstimate.Ride(store.get(id), store.trend(id, 600)), copy);
        }
    }

    static String build() throws Exception {
        ParityExport.Json out = new ParityExport.Json();
        try {
            out.open('{');
            out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportCapacity.java")
                    .key("covers").str("BatteryCapacityEstimate (Usable ride energy): calculate, unavailable, studentT90, shortReason, drawSign");
            out.key("cases").open('[');
            cases(out);
            out.close(']');
            // Each distinct journal once (fixtures of one shape record the same bytes); a case's rides name them by index.
            out.key("journals").open('[');
            for (File journal : journals.values()) { out.open('{'); ParityExportRides.rows(out, journal); out.close('}'); }
            out.close(']');
            out.key("studentT90").open('[');
            for (int df = -1; df <= 70; df++) out.open('[').num(df).dbl(BatteryCapacityEstimate.studentT90(df)).close(']');
            out.close(']');
            out.key("reasons").open('[');
            for (String reason : new String[] {"recording clock changed", "recording has gaps or recovery",
                    "current direction changed during the ride", "record at least 1 minute", "battery end readings are missing",
                    "battery drop is below 5 percentage points", "electrical coverage is below 95%",
                    "at least 30 seconds of measured movement is needed", "measured energy is unavailable",
                    "net measured energy is not positive", "endpoint power and battery readings are missing",
                    "power and battery readings do not align with both ride ends", "battery gauge rebounded or rose while recording",
                    BatteryCapacityEstimate.GAUGE_JUMP, "insufficient data", "something new"}) {
                Msg msg = BatteryCapacityEstimate.shortReasonMsg(reason);
                out.open('[').str(reason).str(BatteryCapacityEstimate.shortReason(reason)).str(T.key(msg.id())).close(']');
            }
            out.close(']');
            BatteryCapacityEstimate.Result failed = BatteryCapacityEstimate.unavailable("A", 716.04, 400, "Recorded rides could not be analyzed");
            out.key("unavailable").open('{');
            result(out, failed, false);
            out.close('}');
            out.close('}');
        } finally {
            for (File folder : folders) remove(folder);
            folders.clear();
            journals.clear();
        }
        return out.toString();
    }

    // ---------------------------------------------------------------- the cases (BatteryCapacityEstimateTest's)

    private static void cases(ParityExport.Json out) throws Exception {
        // Evidence minimums and labels.
        write(out, "five rides", "A", rides(5, 80, 65, 750, POS, "normal"), 716.04, NOW, 90, null);
        write(out, "54 points", "A", rides(6, 80, 71, 450, POS, "normal"), 716.04, NOW, 90, null);
        write(out, "six 10-point rides", "A", rides(6, 80, 70, 600, POS, "normal"), 716.04, NOW, 90, null);
        // Gauge jumps.
        List<Snap> normal = rides(6, 80, 70, 600, POS, "normal");
        write(out, "gauge jump", "A", with(normal, fixture("A", 80, 60, 800, 360, POS, "normal", false).snap()), 716.04, NOW, 90, null);
        write(out, "within tolerance", "A", with(normal, fixture("A", 80, 60, 1400, 360, POS, "normal", false).snap()), 716.04, NOW, 90, null);
        write(out, "rounding tolerance", "A", with(normal, fixture("A", 80, 75, 400, 360, POS, "normal", false).snap()), 716.04, NOW, 90, null);
        write(out, "too few to judge", "A", with(rides(3, 80, 70, 600, POS, "normal"), fixture("A", 80, 60, 800, 360, POS, "normal", false).snap()),
                716.04, NOW, 90, null);
        // Range and charge.
        List<Snap> mixed = rides(3, 80, 70, 600, POS, "normal");
        mixed.addAll(rides(3, 80, 70, 660, POS, "normal"));
        write(out, "spread", "A", mixed, 716.04, NOW, 90, null);
        write(out, "charging check", "A", mixed, 716.04, NOW, 90, new BatteryCapacityEstimate.ChargeEvidence(26.6, 200, 4));
        // Draw conventions and regeneration.
        write(out, "positive draw", "A", rides(6, 80, 70, 600, POS, "normal"), 716.04, NOW, 90, null);
        write(out, "negative draw", "A", rides(6, 80, 70, -600, NEG, "normal"), 716.04, NOW, 90, null);
        write(out, "regen positive", "A", rides(6, 80, 70, 600, POS, "regen"), 716.04, NOW, 90, null);
        write(out, "regen negative", "A", rides(6, 80, 70, -600, NEG, "regen"), 716.04, NOW, 90, null);
        write(out, "direction flip", "A", rides(1, 80, 70, 600, POS, "direction_flip"), 716.04, NOW, 90, null);
        // Empty history.
        write(out, "empty", "A", Collections.emptyList(), 716.04, NOW, 90, null);
        // Weighted, deduplicated.
        Fixture a = fixture("A", 80, 70, 600, 360, POS, "normal", false), b = fixture("A", 70, 50, 1200, 360, POS, "normal", false);
        List<Snap> baseline = rides(4, 80, 70, 600, POS, "normal");
        Snap aSnap = a.snap();
        write(out, "deduplicated", "A", with(baseline, aSnap, b.snap(), aSnap), 716.04, NOW, 90, null);
        write(out, "different ratio", "A", with(baseline, aSnap, fixture("A", 90, 70, 1400, 360, POS, "normal", false).snap()), 500.0, NOW, 90, null);
        // Proxy and separate pools.
        write(out, "proxy", "A", with(rides(5, 80, 60, 1000, UNC, "normal"), fixture("A", 80, 60, 1000, 360, UNC, "normal", false).snap()),
                716.04, NOW, 90, null);
        List<Snap> pools = new ArrayList<>(rides(2, 80, 70, 600, POS, "normal"));
        pools.add(fixture("A", 80, 70, 600, 360, POS, "normal", false).snap());
        pools.addAll(rides(2, 80, 70, 500, UNC, "normal"));
        pools.add(fixture("A", 80, 70, 500, 360, UNC, "normal", false).snap());
        write(out, "separate pools", "A", pools, 716.04, NOW, 90, null);
        write(out, "returned energy", "A", Collections.singletonList(fixture("A", 80, 60, -1000, 360, POS, "normal", false).snap()),
                716.04, NOW, 90, null);
        // An active ride's earlier snapshot replaced by its later one.
        Fixture active = fixture("A", 80, 70, 600, 360, POS, "normal", true);
        Snap earlier = active.snap();
        for (int sec = 361; sec <= 720; sec++)
            active.store.sample(active.wall + sec * 1000L, sec * 1000L, values(sec * 1000L, 600, 80 - 20 * sec / 720.0, "normal", sec));
        write(out, "active replaced", "A", with(rides(5, 80, 70, 600, POS, "normal"), earlier, active.snap()), 716.04, NOW, 90, null);
        // Endpoint and gauge quality.
        for (String mode : new String[] {"missing_first_soc", "missing_last_soc", "missing_first_power", "missing_last_power", "rebound"})
            write(out, mode, "A", Collections.singletonList(fixture("A", 80, 60, 1000, 360, POS, mode, false).snap()), 716.04, NOW, 90, null);
        write(out, "no drop", "A", Collections.singletonList(fixture("A", 80, 80, 1000, 360, POS, "normal", false).snap()), 716.04, NOW, 90, null);
        write(out, "small drop", "A", Collections.singletonList(fixture("A", 80, 76, 1000, 360, POS, "normal", false).snap()), 716.04, NOW, 90, null);
        // Gaps, coverage, movement.
        write(out, "gap", "A", Collections.singletonList(fixture("A", 80, 60, 1000, 360, POS, "gap", false).snap()), 716.04, NOW, 90, null);
        write(out, "low coverage", "A", Collections.singletonList(fixture("A", 80, 60, 1000, 360, POS, "low_coverage", false).snap()), 716.04, NOW, 90, null);
        write(out, "small loss", "A", with(rides(5, 80, 60, 1000, POS, "normal"), fixture("A", 80, 60, 1000, 360, POS, "small_loss", false).snap()),
                716.04, NOW, 90, null);
        write(out, "stationary", "A", Collections.singletonList(fixture("A", 80, 60, 1000, 360, POS, "stationary", false).snap()), 716.04, NOW, 90, null);
        write(out, "brief", "A", Collections.singletonList(fixture("A", 80, 60, 1000, 30, POS, "normal", false).snap()), 716.04, NOW, 90, null);
        // Direction set before and during the ride.
        write(out, "initial direction", "A", with(rides(5, 80, 60, 1000, POS, "normal"), fixture("A", 80, 60, 1000, 360, POS, "initial_direction", false).snap()),
                716.04, NOW, 90, null);
        // Scope and cautions.
        List<Snap> colds = with(rides(5, 100, 80, 1000, POS, "cold"), fixture("A", 100, 80, 1000, 360, POS, "cold", false).snap());
        write(out, "cold", "A", colds, 716.04, NOW, 90, null);
        write(out, "another scooter", "B", colds, 716.04, NOW, 90, null);
        write(out, "out of window", "A", colds, 716.04, NOW + 100 * DAY, 90, null);
        write(out, "no reference", "A", colds, Double.NaN, NOW, 90, null);
        write(out, "no reference null", "A", colds, null, NOW, 90, null);
        write(out, "window bounded", "A", colds, 716.04, NOW, 0, null);
        write(out, "no rides only charging", "A", Collections.emptyList(), 716.04, NOW, 90, new BatteryCapacityEstimate.ChargeEvidence(13.0, 100, 2));
    }

    private static void write(ParityExport.Json out, String name, String profile, List<Snap> snaps, Double advertised, long now, int window,
            BatteryCapacityEstimate.ChargeEvidence charging) throws Exception {
        List<BatteryCapacityEstimate.Ride> rides = new ArrayList<>();
        for (Snap s : snaps) rides.add(s.ride);
        BatteryCapacityEstimate.Result r = BatteryCapacityEstimate.calculate(profile, rides, advertised, now, window, charging);
        out.open('{').key("name").str(name).key("profile").str(profile).key("now").num(now).key("window").num(window);
        out.key("advertised");
        if (advertised == null) out.nul(); else out.dbl(advertised);
        out.key("charging");
        if (charging == null) out.nul();
        else out.open('{').key("ah").dbl(charging.ah).key("points").dbl(charging.points).key("sessions").num(charging.sessions).close('}');
        // Fixed ids by recording (a ride given twice, or an active ride's two snapshots, share one).
        Map<String, String> ids = new LinkedHashMap<>();
        out.key("rides").open('[');
        for (Snap s : snaps) {
            String id = ids.computeIfAbsent(s.ride.summary.id, k -> "ride-" + (ids.size() + 1));
            String bytes = new String(Files.readAllBytes(s.journal.toPath()), java.nio.charset.StandardCharsets.UTF_8);
            if (!journals.containsKey(bytes)) journals.put(bytes, s.journal);
            int index = new ArrayList<>(journals.keySet()).indexOf(bytes);
            out.open('{').key("id").str(id).key("journal").num(index).key("trendPoints").num(s.ride.points.size()).close('}');
        }
        out.close(']');
        out.key("expect").open('{');
        result(out, r, true);
        out.close('}');
        out.close('}');
    }

    private static void result(ParityExport.Json out, BatteryCapacityEstimate.Result r, boolean withTime) {
        out.key("profileId").str(r.profileId).key("label").str(r.label);
        s(out, "unavailableReason", r.unavailableReason);
        s(out, "reason", r.reason);
        s(out, "reasonKey", r.reasonMsg == null ? null : T.key(r.reasonMsg.id()));
        out.key("progressPoints").dbl(r.progressPoints);
        d(out, "estimatedUsableWh", r.estimatedUsableWh); d(out, "estimatedLowWh", r.estimatedLowWh); d(out, "estimatedHighWh", r.estimatedHighWh);
        d(out, "throughputEquivalentWh", r.throughputEquivalentWh); d(out, "throughputLowWh", r.throughputLowWh); d(out, "throughputHighWh", r.throughputHighWh);
        d(out, "ahPerGauge", r.ahPerGauge); d(out, "ahPerGaugeLow", r.ahPerGaugeLow); d(out, "ahPerGaugeHigh", r.ahPerGaugeHigh);
        d(out, "chargingAhPerGauge", r.chargingAhPerGauge); d(out, "percentOfAdvertised", r.percentOfAdvertised);
        d(out, "throughputPercentOfAdvertised", r.throughputPercentOfAdvertised); d(out, "advertisedWh", r.advertisedWh);
        d(out, "minimumTemperatureC", r.minimumTemperatureC); d(out, "maximumTemperatureC", r.maximumTemperatureC);
        out.key("qualifiedRides").num(r.qualifiedRides).key("proxyRides").num(r.proxyRides).key("rejectedRides").num(r.rejectedRides)
                .key("windowDays").num(r.windowDays).key("chargingSessions").num(r.chargingSessions);
        out.key("batteryDropPoints").dbl(r.batteryDropPoints).key("energyWh").dbl(r.energyWh).key("proxyBatteryDropPoints").dbl(r.proxyBatteryDropPoints)
                .key("proxyEnergyWh").dbl(r.proxyEnergyWh).key("electricalCoverage").dbl(r.electricalCoverage);
        out.key("includesActive").bool(r.includesActive);
        if (withTime) out.key("computedWallMs").num(r.computedWallMs);
        out.key("rejectionReasons").open('[');
        for (Map.Entry<String, Integer> e : r.rejectionReasons.entrySet()) out.open('[').str(e.getKey()).num(e.getValue()).close(']');
        out.close(']');
    }

    private static void d(ParityExport.Json out, String key, Double value) { out.key(key); if (value == null) out.nul(); else out.dbl(value); }
    private static void s(ParityExport.Json out, String key, String value) { out.key(key); if (value == null) out.nul(); else out.str(value); }

    // ---------------------------------------------------------------- fixtures (BatteryCapacityEstimateTest's)

    private static Fixture fixture(String profile, double start, double end, double watts, int duration, RideStore.CurrentDirection direction,
            String mode, boolean active) throws Exception {
        File directory = folder();
        RideStore store = new RideStore(directory);
        long wall = NOW - 2 * DAY;
        if (!mode.equals("initial_direction")) store.setCurrentDirection(direction);
        String id = store.start(profile, "Synthetic fixture", wall, 0);
        if (mode.equals("initial_direction")) store.setCurrentDirection(direction);
        for (int sec = 0; sec <= duration; sec++) {
            double soc = start - (start - end) * sec / duration;
            if (mode.equals("rebound") && sec >= 180 && sec < 185) soc += 3;
            if (mode.equals("gap") && sec == 180) store.markGap(wall + sec * 1000L, sec * 1000L, "Synthetic disconnection");
            if (mode.equals("direction_flip") && sec == 180) {
                store.setCurrentDirection(RideStore.CurrentDirection.UNCONFIRMED);
                store.setCurrentDirection(direction);
            }
            Map<String, RideStore.Sample> data = values(sec * 1000L, watts, soc, mode, sec);
            if ((mode.equals("missing_first_soc") && sec == 0) || (mode.equals("missing_last_soc") && sec == duration)) data.remove("battery_percent");
            if ((mode.equals("missing_first_power") && sec == 0) || (mode.equals("missing_last_power") && sec == duration)) data.remove("current_a");
            store.sample(wall + sec * 1000L, sec * 1000L, data);
        }
        if (!active) store.stop(wall + duration * 1000L, duration * 1000L);
        return new Fixture(store, directory, id, wall);
    }

    private static Map<String, RideStore.Sample> values(long mono, double watts, double soc, String mode, int sec) {
        Map<String, RideStore.Sample> data = new LinkedHashMap<>();
        data.put("voltage_v", new RideStore.Sample(50.0, "50V", "V", 0x72, mono));
        data.put("current_a", new RideStore.Sample(watts / 50, "current", "A", 0x72, mono));
        data.put("speed_kmh", new RideStore.Sample(mode.equals("stationary") ? 0.0 : 20.0, mono));
        data.put("battery_percent", new RideStore.Sample(soc, mono));
        data.put("temperature_c", new RideStore.Sample(mode.equals("cold") ? 2.0 : 22.0, mono));
        if (mode.equals("regen") && sec >= 120 && sec < 180) data.put("current_a", new RideStore.Sample(-watts / 100, "current", "A", 0x72, mono));
        if ((mode.equals("low_coverage") && sec % 4 == 1) || (mode.equals("small_loss") && sec == 180)) data.remove("current_a");
        return data;
    }

    private static List<Snap> rides(int count, double start, double end, double watts, RideStore.CurrentDirection direction, String mode) throws Exception {
        List<Snap> result = new ArrayList<>();
        for (int i = 0; i < count; i++) result.add(fixture("A", start, end, watts, 360, direction, mode, false).snap());
        return result;
    }

    private static List<Snap> with(List<Snap> more, Snap... first) {
        List<Snap> result = new ArrayList<>(Arrays.asList(first));
        result.addAll(more);
        return result;
    }

    private static File folder() throws Exception {
        File directory = Files.createTempDirectory("capacity-parity-").toFile();
        folders.add(directory);
        return directory;
    }

    private static void remove(File file) {
        File[] children = file.listFiles();
        if (children != null) for (File child : children) remove(child);
        file.delete();
    }
}
