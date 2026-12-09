package com.jjricks.volt;

import java.io.File;
import java.nio.file.Files;
import java.util.*;
import java.util.concurrent.TimeUnit;

/**
 * The iPhone parity kit's golden cases for the report diagnostics (ios/Parity/diagnostics-v1.json): Volt's own
 * DiagnosticsBundle built from synthetic sources (the connection and command logs, readings, settings, the scooter's
 * setup, storage, a crash record, clock changes and the drive-mode tally) with the exact file it writes; json()'s
 * refusals for identities, private shapes and chosen names; the two logs' files as bytes; ConnectionReport's events and
 * activity. Every value is synthetic: no key, serial, address or place belongs to anyone.
 */
final class ParityExportDiagnostics {
    private ParityExportDiagnostics() {}

    static final long WALL = 1_792_026_000_000L;
    static final String SERIAL = "N2546ZZ9US1234567", MAC = "C0:FF:EE:12:34:56", OWNER_KEY = "a1b2c3d4e5f60718293a4b5c6d7e8f90",
            PROFILE_ID = "0b9c1e7e-1d2f-4c3a-9f00-123456789abc", NAME = "Synthetic Blue Rocket";

    static List<ConnectionEventLog.Record> connections() {
        List<ConnectionEventLog.Record> r = new ArrayList<>();
        long up = 5 * 86_400_000L;
        r.add(new ConnectionEventLog.Record(WALL, up + 10_000, ConnectionEventLog.Reason.CONNECT_ATTEMPT, -1, true, false, ConnectionEventLog.Phase.CONNECTING, -1, -1));
        r.add(new ConnectionEventLog.Record(WALL + 2_100, up + 12_100, ConnectionEventLog.Reason.AUTHENTICATED_READY, -1, true, false, ConnectionEventLog.Phase.READY, 40, 15));
        r.add(new ConnectionEventLog.Record(WALL + 3_605_000, up + 15_000, ConnectionEventLog.Reason.NATIVE_DISCONNECT, 8, false, true, ConnectionEventLog.Phase.READY, 1000, 500));
        r.add(new ConnectionEventLog.Record(WALL + 3_700_000, 4_000, ConnectionEventLog.Reason.ADAPTER_OFF, -1, false, false, ConnectionEventLog.Phase.WAITING, -1, -1));
        r.add(new ConnectionEventLog.Record(WALL + 3_760_000, 64_000, ConnectionEventLog.Reason.KEEP_ON_RAISED, -1, true, false, ConnectionEventLog.Phase.READY, 12, -1));
        return r;
    }

    static List<CommandLog.Record> commands() {
        List<CommandLog.Record> r = new ArrayList<>();
        r.add(new CommandLog.Session(WALL, "2.0.7", "25462", ModelRegistry.Layer.OEM_GROUP, "2.0.3.1", "1.4", false));
        r.add(new CommandLog.Command(WALL + 1, CommandLog.Kind.SET, MutationGate.Origin.USER, "headlight", 1, CommandLog.Outcome.READBACK_SAME, -1, null, 1, 640));
        r.add(new CommandLog.Command(WALL + 2, CommandLog.Kind.SET, MutationGate.Origin.USER, "headlight", 0, CommandLog.Outcome.REJECTED, 3, null, null, 120));
        r.add(new CommandLog.Command(WALL + 3, CommandLog.Kind.SET, MutationGate.Origin.USER, "pin", null, CommandLog.Outcome.REFUSED, -1, CapabilityResolver.Reason.OWNER_ONLY, null, -1));
        r.add(new CommandLog.Command(WALL + 4, CommandLog.Kind.SET, MutationGate.Origin.USER, "charge_start", null, CommandLog.Outcome.ACK, -1, null, null, 300, 1_792_000_000L, -25200));
        r.add(new CommandLog.Command(WALL + 5, CommandLog.Kind.SET, MutationGate.Origin.USER, "clock_sync", null, CommandLog.Outcome.UNCONFIRMED, -1, null, null, 2000, 1_792_000_100L, -25200));
        r.add(new CommandLog.Command(WALL + 6, CommandLog.Kind.READ, null, "maximum_speed", null, CommandLog.Outcome.UNEXPECTED_VALUE, -1, null, 0, -1));
        r.add(new CommandLog.Session(WALL + 7, "unknown", "", ModelRegistry.Layer.SHARED, "", "", true));
        return r;
    }

    /** Readings as the simulator publishes them: key, value text, number. */
    static final String[][] READINGS = {
            {"battery_percent", "78 %", "78"}, {"speed_kmh", "22.4 km/h", "22.4"}, {"temperature_c", "31 °C", "31"},
            {"scooter_serial", SERIAL, null}, {"warning_code", "None (0)", null}, {"driving_mode", "2 (raw)", "2"},
            {"meter_version", "2.0.3.1", null}, {"ride_read_raw", "0a0b0c0d0e0f101112131415", null}, {"odometer_km", "1234.5 km", "1234.5"}};

    static Telemetry telemetry() {
        Telemetry t = new Telemetry();
        long time = 10;
        for (String[] r : READINGS) t.putSimulationSample(r[0], r[1], r[2] == null ? null : Double.valueOf(r[2]), time++);
        return t;
    }

    static Map<String, Object> settings() {
        Map<String, Object> s = new LinkedHashMap<>();
        s.put("background_connection", true); s.put("poll_interval_ms", 2000L); s.put("units", "imperial"); s.put("text_scale", 1.15f);
        s.put("theme", "dark"); s.put("map_storage_limit_mb", 1000); s.put("time_format", "12:30"); s.put("app_language", NAME);
        s.put("report_diagnostics", false); s.put("riding_brightness", Double.NaN); s.put("map_tile_url", "https://tiles.example/x");
        s.put("charge_alerts_" + PROFILE_ID, "charge=1;at=80"); s.put("range_source_" + PROFILE_ID, "SCOOTER");
        s.put("home_reading_1_v1_" + PROFILE_ID, SERIAL);
        return s;
    }

    static final String CRASH = CrashRecord.FORMAT + "\nwall=" + (WALL - 60_000) + "\nversion=2.0.6\nexception=java.lang.IllegalStateException\n"
            + "at=BleController.onWrite:1042\nat=Session.handle:88\nat=not a frame\nother=31\nexception=java.io.IOException\nat=ChargeSessionStore.write:77\nother=12\n";

    static DiagnosticsTally tally() {
        DiagnosticsTally t = new DiagnosticsTally();
        double[][] feed = {{1, 20}, {1, 31.26}, {2, 12}};
        long time = 1;
        for (double[] f : feed) { t.note("driving_mode", f[0], DiagnosticsTally.MODE_REPORT, time++); t.note("speed_kmh", f[1], DiagnosticsTally.MODE_REPORT, time++); }
        t.note("driving_mode", 7.0, 0x91, time++); // another report's byte is never a mode
        t.note("current_sign_state", 254.0, 0x90, time); t.note("current_a", 3.0, 0x90, time); t.note("current_a", 3.0, 0x90, time++);
        t.note("current_sign_state", 0.0, 0x90, time++);
        return t;
    }

    static DiagnosticsBundle bundle() {
        DiagnosticsBundle b = new DiagnosticsBundle("2.0.7", WALL, false);
        List<ConnectionEventLog.Record> connections = connections();
        b.connections(connections, true, true).commands(commands(), true, false);
        b.readings(telemetry().metrics(), 5_000);
        b.settings(settings(), PROFILE_ID);
        DiagnosticsBundle.ScooterSetup s = new DiagnosticsBundle.ScooterSetup();
        s.saved = 2; s.selected = true; s.keyRoute = "typed"; s.role = 0; s.keySaved = true; s.addressSaved = true; s.serialSaved = true; s.advertisedPid = "25462";
        b.scooterSetup(s);
        b.storage(3L * 1024 * 1024 * 1024, true, false, null);
        b.crash(CrashRecord.decode(CRASH));
        b.clockChanges(connections);
        b.tally(tally(), false);
        return b;
    }

    static String build() throws Exception {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportDiagnostics.java")
                .key("covers").str("DiagnosticsBundle, DiagnosticsSettings, DiagnosticsTally, ConnectionEventLog, CommandLog, CrashRecord, ConnectionReport");
        out.key("wall").num(WALL).key("profile_id").str(PROFILE_ID).key("crash_text").str(CRASH);
        out.key("readings").open('[');
        for (Telemetry.Metric m : telemetry().metrics()) {
            out.open('{').key("group").str(m.group).key("key").str(m.key).key("label").str(m.label);
            if (m.value == null) out.key("value").nul(); else out.key("value").str(m.value);
            out.key("source").num(m.sourceCmd).key("updated").num(m.updatedMs).close('}');
        }
        out.close(']');
        List<String> ids = Arrays.asList(SERIAL, MAC, MAC.replace(":", ""), OWNER_KEY, PROFILE_ID);
        out.key("bundle").str(bundle().json(ids, Arrays.asList(NAME, "Scooter")));
        // json()'s refusals: a chosen name each (null: none looked for), and whether the file still goes.
        out.key("names").open('[');
        for (String name : new String[]{"Scooter", "Selected Scooter", "Battery", "GT5 Max", "UT5 MAX", "headlight", "auto_quiet_disconnect",
                "Rocket", "dark", "imperial", "2.0.3.1", "25462", "BlueRocket7", "Synthetic Blue Rocket", "Phone"}) {
            String json = bundle().json(ids, Collections.singletonList(name));
            out.open('{').key("name").str(name).key("file").bool(json != null).close('}');
        }
        out.close(']');
        // A private shape or an identity anywhere withholds the file.
        out.key("withheld").open('[');
        for (String bad : new String[]{MAC, "c0-ff-ee-12-34-56", "someone@example.com", "43.61567", "-116.20219", "/storage/emulated/0/x",
                "content://media/x", "Pixel " + SERIAL.substring(0, 6), "ok"}) {
            Telemetry t = new Telemetry(); t.putSimulationSample("warning_code", bad, null, 10);
            String json = new DiagnosticsBundle("2.0.7", WALL, false).readings(t.metrics(), 20).json(Collections.singletonList(SERIAL.substring(0, 6)));
            out.open('{').key("value").str(bad).key("file").bool(json != null).close('}');
        }
        out.close(']');
        // The two logs' files, byte for byte.
        File dir = Files.createTempDirectory("volt-parity-diagnostics").toFile();
        ConnectionEventLog c = ConnectionEventLog.open(new File(dir, "connection-events.bin"));
        for (ConnectionEventLog.Record r : connections()) c.record(r);
        c.flush().get(10, TimeUnit.SECONDS);
        out.key("connection_file").str(Protocol.hex(Files.readAllBytes(new File(dir, "connection-events.bin").toPath())));
        CommandLog l = CommandLog.open(new File(dir, "command-events.bin"));
        for (CommandLog.Record r : commands()) l.record(r);
        l.flush().get(10, TimeUnit.SECONDS);
        out.key("command_file").str(Protocol.hex(Files.readAllBytes(new File(dir, "command-events.bin").toPath())));
        // ConnectionReport: the events and the activity lines shared (a notice naming a scooter is not).
        List<String> activity = Arrays.asList("12:00:01  Send 0x51 (20 bytes)", "12:00:01  Receive 0x51 · status 0 · 36 bytes", "12:00:02  Bluetooth MTU 185",
                "12:00:03  Connected to " + NAME, "12:00:04  Owner check failed · retrying (-3)", "12:00:05  Reconnect in 4s", "12:00:06  Timed out");
        out.key("activity").open('[');
        for (String a : activity) out.str(a);
        out.close(']');
        out.key("connection_report").str(ConnectionReport.json("2.0.7", 35, "Pixel 8", "25462", "ble", 185, connections(), activity));
        out.key("connection_failed_attempts").num(ConnectionReport.failedAttempts(connections()));
        // 2.0.8 (#994): the setup section, for a route word and setup's record (and a damaged one).
        out.key("connection_report_setup").open('[');
        String[][] setups = {{"made", null, null, null}, {"account_id", "account", "not_asked", "account_refused"},
            {"chrome_usb", "webadb", "yes", "none"}, {"typed", "identity", "maybe", "OWNER"}, {"future_route", null, null, null}};
        for (String[] s : setups) {
            Map<String, Object> setup = s[1] == null ? null : SetupWays.report(s[1], s[2], s[3]);
            out.open('{').key("keyRoute").str(s[0]).key("way"); if (s[1] == null) out.nul(); else out.str(s[1]);
            out.key("keeps"); if (s[2] == null) out.nul(); else out.str(s[2]);
            out.key("shown"); if (s[3] == null) out.nul(); else out.str(s[3]);
            out.key("json").str(ConnectionReport.json("2.0.8", 35, "Pixel 8", "25462", "ble", 185, connections(), activity, s[0], setup)).close('}');
        }
        out.close(']');
        out.key("connection_report_no_setup").str(ConnectionReport.json("2.0.8", 35, "Pixel 8", "25462", "ble", 185, connections(), activity, null, null));
        out.close('}');
        return out.toString();
    }
}
