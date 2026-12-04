package com.jjricks.volt;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Random;

/**
 * The iPhone parity kit's golden cases for the compatibility report (ios/Parity/compat-v1.json): reports Volt's own
 * CompatibilityReport.Builder writes from a finished read-only check (seeded report IDs, a settings read seeded with
 * values that must not appear, a hand-made PIN row the whitelist drops, every control's decision), with their JSON
 * and summary; reports carrying guided tests and Experimental tries (built here, re-imported on the iPhone); and
 * hostile imports with what the whitelist keeps. Every value is synthetic: no key, serial, address or place belongs
 * to anyone.
 */
final class ParityExportCompat {
    private ParityExportCompat() {}

    static final long T0 = 80000;
    static final DeviceDescriptor.Firmware FW = new DeviceDescriptor.Firmware("2.0.3.1", "1.1.0", "BMS7", null, null, T0);

    /** The settings read: CapabilityResolverTest.full() with the start-charge time (27–30) and presence-only bytes seeded. */
    static byte[] statusPayload() {
        byte[] d = CapabilityResolverTest.full();
        d[27] = (byte) 0xDE; d[28] = (byte) 0xAD; d[29] = (byte) 0xC0; d[30] = (byte) 0xDE; d[41] = 0x5A; d[40] = 0x33; d[0] = 0x44; d[14] = 0x55;
        return d;
    }
    static CapabilityResolver.Runtime runtime() {
        CapabilityResolver.Runtime rt = new CapabilityResolver.Runtime();
        rt.ready = true; rt.stationary = true; rt.motionSeen = true; rt.owner = true; rt.bonded = true; rt.pinEnabledFresh = true; rt.nowMs = T0 + 1000;
        return rt;
    }
    /** A check where 0x7B is rejected, 0x75 stays silent, a 0x90 report arrives at +500 ms and the rest answer. */
    static DiscoveryCoordinator finishedCheck() {
        DiscoveryCoordinator d = new DiscoveryCoordinator(T0); long t = T0;
        while (!d.finished(t)) {
            Integer cmd = d.nextRead(t);
            if (cmd != null) {
                d.transmitted(cmd, t);
                if (cmd == 0x7b) d.onFrame(cmd, 3, 0, t + 30);
                else if (cmd != 0x75) d.onFrame(cmd, 0, cmd == 0x70 ? 44 : cmd == 0x74 ? 17 : cmd == 0x71 ? 4 : 12, t + 30);
            }
            if (t == T0 + 500) d.onFrame(0x90, 0, 18, t);
            t += 100;
        }
        return d;
    }

    /** A built case: the descriptor's inputs, the auth word and the seed, then what the builder wrote. */
    static final class Case {
        final String name, serial, pid, auth; final long wall; final boolean fw, simulated; final int role; final long seed;
        Case(String name, String serial, String pid, long wall, boolean fw, int role, boolean simulated, String auth, long seed) {
            this.name = name; this.serial = serial; this.pid = pid; this.wall = wall; this.fw = fw; this.role = role; this.simulated = simulated; this.auth = auth; this.seed = seed;
        }
        DeviceDescriptor descriptor() {
            return simulated ? DeviceDescriptor.simulated(pid, role)
                : DeviceDescriptor.of(serial, pid, wall, fw ? FW : null, fw, DeviceDescriptor.Transport.STANDARD, role);
        }
    }
    static final Case[] CASES = {
        new Case("oem_group", "Q2443ZZ9US7777777", "24431", 1700000000000L, true, 0, false, "aes", 1),
        new Case("ut5_serial_shared", "Q2538ZZ9US7777777", "", 0, false, 1, false, "aes", 7),
        new Case("ut5_mismatch", "Q2538ZZ9US7777777", "26201", 1, false, 0, false, "xor", 7),
        new Case("group_s", "Q2585ZZ9DE7777777", "25851", 1700000000000L, true, 0, false, "aes_extended", 31),
        new Case("unmapped", "", "39991", 1700000000000L, true, 0, false, "challenge_free", 31),
        new Case("no_auth", "Q2443ZZ9US7777777", "24431", 1700000000000L, true, 0, false, null, 6),
        new Case("simulated", "", "24431", 0, false, 0, true, null, 5),
    };

    static CompatibilityReport build(Case c) {
        DeviceDescriptor d = c.descriptor();
        StatusFields s = CapabilityResolverTest.status(statusPayload(), T0);
        DiscoveryCoordinator check = finishedCheck();
        List<DiscoveryCoordinator.Read> reads = new ArrayList<>(check.reads());
        // A hand-made 0x7A row (PIN digits 4321) is offered to the builder; the whitelist must drop it.
        DiscoveryCoordinator.Read pin = new DiscoveryCoordinator.Read(0x7a, ReadPolicy.Cls.CORE);
        pin.outcome = DiscoveryCoordinator.Outcome.READ_SUPPORTED; pin.status = 0; pin.length = 4321; pin.attempts = 1; pin.firstMs = T0 + 4321;
        reads.add(pin);
        return new CompatibilityReport.Builder("1.3.1", new Random(c.seed)).device(d, ModelRegistry.resolve(d), c.auth)
            .reads(reads, check.passive(), T0).fields(s).decisions(CapabilityResolver.all(d, s, runtime())).tests(null).build();
    }

    /** Reports the iPhone can't build (it runs no guided tests or tries), for its importer and summary. */
    static List<CompatibilityReport> journalled() {
        DeviceDescriptor d = CASES[0].descriptor();
        List<CompatibilityReport> out = new ArrayList<>();
        out.add(new CompatibilityReport.Builder("1.3.1", new Random(8)).device(d, null, "aes").tests(Arrays.asList(
            CompatibilityReportTest.entry("turn_sound", "turn_sound.oem", 0, 1, Arrays.asList("setting_confirmed", "effect_observed", "restoration_confirmed"), Arrays.asList(120L, 640L, 900L), "observed", "confirmed"),
            CompatibilityReportTest.entry("turn_sound", "turn_sound.oem", 0, 1, Arrays.asList("rejected_3", "ack_unconfirmed", "readback_unchanged_3", "readback_different_3", "setting_confirmed", "restoration_confirmed", "interrupted"),
                Arrays.asList(10L, 20L, 30L, 40L, 50L, 70L, 80L), "not_checked", "outstanding"),
            CompatibilityReportTest.entry("pin", "x", 4, 3, null, null, "not_checked", "confirmed"))).build());
        TestJournal.Entry worked = CompatibilityReportTest.entry("start_speed", "start_speed.0_5.lab", 3, 0, Arrays.asList("setting_confirmed", "effect_observed"), Arrays.asList(400L, 800L), "observed", "declined");
        worked.kind = TestJournal.EXPERIMENTAL; worked.layer = "oem_group"; worked.resolution = "kept";
        TestJournal.Entry verify = CompatibilityReportTest.entry("display_units", "display_units.oem", 1, 0, Arrays.asList("readback_unchanged_1", "restoration_confirmed"), Arrays.asList(500L, 500L), "not_checked", "confirmed");
        verify.kind = TestJournal.VERIFY; verify.layer = "oem_group";
        TestJournal.Entry unsent = CompatibilityReportTest.entry("turn_sound", "turn_sound.oem.lab", 0, 1, Arrays.asList("not_sent", "restoration_confirmed"), Arrays.asList(10L, 90L), "not_checked", "confirmed");
        unsent.kind = TestJournal.EXPERIMENTAL;
        TestJournal.Entry cap = CompatibilityReportTest.entry("speed_limit", "speed_limit.ut5", 0, 10, Arrays.asList("setting_confirmed", "restoration_confirmed"), Arrays.asList(400L, 5000L), "observed", "confirmed");
        cap.kind = TestJournal.EXPERIMENTAL; cap.layer = "ut5_max"; cap.resolution = "restored";
        out.add(new CompatibilityReport.Builder("1.6.0", new Random(4)).device(d, null, "aes").tests(Arrays.asList(worked, verify, unsent, cap)).build());
        return out;
    }

    static final String[] HOSTILE = {
        "{\"format\":\"volt-compat-report-v1\",\"reads\":[{\"cmd\":\"0x7A\",\"outcome\":\"read_supported\"},{\"cmd\":\"0x51\",\"outcome\":\"rejected\"},{\"cmd\":\"0x70\",\"class\":\"probe\",\"outcome\":\"rejected\",\"status\":3,\"length\":0,\"attempts\":9}]}",
        "{\"format\":\"volt-compat-report-v1\",\"fields\":[{\"offset\":28,\"name\":\"x\",\"present\":true,\"value\":5},{\"offset\":41,\"name\":\"unread_41\",\"present\":true,\"value\":90},{\"offset\":3,\"name\":\"evil\",\"present\":true}]}",
        "{\"format\":\"volt-compat-report-v1\",\"registry_version\":2.5,\"app_version\":\"1.3.1\\u0000\"}",
        "{\"format\":\"volt-compat-report-v1\",\"decisions\":[{\"feature\":\"logo_light\",\"support\":\"known_encoding\",\"available\":true,\"reason\":\"none\",\"evidence\":\"oem_mapped\"},{\"feature\":\"fog_light\",\"available\":true}]}",
        "{\"format\":\"volt-compat-report-v1\",\"serial\":\"Q2443ZZ9US7777777\",\"mac\":\"C0:FF:EE:12:34:56\",\"device\":{\"pid\":\"99999\",\"pid_source\":\"advertised\",\"region\":\"us<script>\",\"firmware\":{\"meter\":\"Q2443ZZ9US7777777\"},\"sku\":\"USA\"},\"status_length\":4096}",
        "{\"format\":\"volt-compat-report-v1\",\"x\":[[[[[[[[[[]]]]]]]]]]}",
        "{\"format\":\"volt-compat-report-v1\",\"tests\":[{\"feature\":\"turn_sound\",\"packet_evidence\":{\"outcomes\":[\"setting_confirmed\",\"rejected\",\"magic\"],\"elapsed_ms\":[1,2,3],\"step_values\":[4,999,7]},\"restoration\":\"restored!\"}],\"experimental\":[{\"feature\":\"start_speed\",\"group\":\"anything\"},{\"feature\":\"pin\",\"group\":\"experimental\"}]}",
        "{\"format\":\"other\"}", "not json", "[1,2]", "{\"format\":\"volt-compat-report-v1\",\"a\":1,}", "{\"format\":\"volt-compat-report-v1\"} x",
        "{\"format\":\"volt-compat-report-v1\",\"format\":\"other\",\"app_version\":\"1.0\"}",
    };

    static String build() throws Exception {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportCompat.java")
            .key("covers").str("CompatibilityReport (builder, whitelist, json, summary, parse), DiscoveryCoordinator");
        out.key("t0").num(T0).key("status_payload").str(Protocol.hex(statusPayload()));
        out.key("built").open('[');
        for (Case c : CASES) {
            CompatibilityReport r = build(c);
            out.open('{').key("name").str(c.name).key("serial").str(c.serial).key("pid").str(c.pid).key("wall").num(c.wall).key("firmware").bool(c.fw)
                .key("role").num(c.role).key("simulated").bool(c.simulated);
            if (c.auth == null) out.key("auth").nul(); else out.key("auth").str(c.auth);
            out.key("seed").num(c.seed).key("json").str(r.json()).key("summary").str(r.summary()).close('}');
        }
        out.close(']');
        out.key("journalled").open('[');
        for (CompatibilityReport r : journalled()) out.open('{').key("json").str(r.json()).key("summary").str(r.summary()).close('}');
        out.close(']');
        out.key("imports").open('[');
        for (String input : HOSTILE) {
            CompatibilityReport r = CompatibilityReport.parse(input);
            out.open('{').key("input").str(input);
            if (r == null) out.key("json").nul(); else out.key("json").str(r.json());
            out.close('}');
        }
        out.close(']');
        out.close('}');
        return out.toString();
    }
}
