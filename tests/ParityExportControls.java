package com.jjricks.volt;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.EnumSet;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Random;
import java.util.Set;
import java.util.TreeSet;

/**
 * The iPhone parity kit's controls cases (ios/README.md, "Parity kit"): ios/Parity/controls-v1.json, which
 * ios/VoltKit/Tests/VoltKitTests/ControlsParityTests.swift replays. Registered in ParityExport.main.
 *
 * Every expected value is what Volt's Java computes now: the catalogue and its builders, validPayload over every
 * one- and two-byte payload, every model the registry knows (each official-app model ID and each named model) by
 * region, firmware and identity, each control's rules, decisions and admissions with boundary values and the frame
 * bytes, the write gate by origin, the transmit check, ScooterPowerState, KeepOnCharging, the line-up and the simulator's
 * models. Repeated strings go through a table ("strings") so the file stays small: a case holds the table's index.
 */
final class ParityExportControls {
    private ParityExportControls() {}

    private static final List<String> TABLE = new ArrayList<String>();
    private static final Map<String, Integer> INDEX = new HashMap<String, Integer>();
    private static final Map<String, FeatureVariant> VARIANTS = new LinkedHashMap<String, FeatureVariant>();

    private static int idx(String s) {
        Integer i = INDEX.get(s);
        if (i != null) return i;
        TABLE.add(s);
        INDEX.put(s, TABLE.size() - 1);
        return TABLE.size() - 1;
    }

    /** A row of table indexes, itself kept in the table as space-separated numbers (rows repeat across models). */
    private static int row(List<Integer> indexes) {
        StringBuilder b = new StringBuilder();
        for (int i : indexes) { if (b.length() > 0) b.append(' '); b.append(i); }
        return idx(b.toString());
    }

    static String controls() throws Exception {
        TABLE.clear(); INDEX.clear(); VARIANTS.clear();
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportControls.java")
                .key("covers").str("ModelRegistry, DeviceDescriptor, FeatureVariant, ScooterCommands, WireCommands, CapabilityResolver, "
                        + "MutationGate, ScooterPowerState, KeepOnCharging, NaveeModels, SimulatorModels, SettingsRows, SettingsChange");
        out.key("registryVersion").num(ModelRegistry.VERSION);
        catalogue(out);
        payloads(out);
        List<DeviceDescriptor> descriptors = descriptors();
        List<Object[]> specs = SPECS;
        out.key("descriptors").open('[');
        for (int i = 0; i < descriptors.size(); i++) descriptor(out, (Object[]) specs.get(i), descriptors.get(i));
        out.close(']');
        rules(out, descriptors);
        Map<String, byte[]> statuses = statuses();
        out.key("statuses").open('{');
        for (Map.Entry<String, byte[]> s : statuses.entrySet()) out.key(s.getKey()).str(Protocol.hex(s.getValue()));
        out.close('}');
        Map<String, CapabilityResolver.Runtime> runtimes = runtimes();
        out.key("runtimes").open('{');
        for (Map.Entry<String, CapabilityResolver.Runtime> r : runtimes.entrySet()) { out.key(r.getKey()); runtimeJson(out, r.getValue()); }
        out.close('}');
        admitSweep(out, descriptors, statuses, runtimes);
        scenarioSweep(out, descriptors, statuses, runtimes);
        gateSweep(out, descriptors, statuses, runtimes);
        transmit(out);
        variants(out, statuses);
        power(out);
        keepOn(out);
        lineup(out);
        simulator(out);
        settingsRows(out);
        acceleration(out);
        out.key("strings").open('[');
        for (String s : TABLE) out.str(s);
        out.close(']');
        out.close('}');
        return out.toString();
    }

    // ---------------------------------------------------------------- the catalogue and its builders

    private static List<ScooterCommands.Feature> features() {
        List<ScooterCommands.Feature> all = new ArrayList<ScooterCommands.Feature>(ScooterCommands.catalog());
        all.addAll(ScooterCommands.oemOnly());
        return all;
    }

    private static List<String> keys() {
        List<String> keys = new ArrayList<String>();
        for (ScooterCommands.Feature f : features()) keys.add(f.key);
        keys.add("clock_sync");
        return keys;
    }

    private static void catalogue(ParityExport.Json out) {
        out.key("catalogue").open('[');
        for (ScooterCommands.Feature f : features()) {
            out.open('{').key("key").str(f.key).key("oemOnly").bool(ScooterCommands.oemOnly(f.key)).key("label").str(f.label).key("group").str(f.group)
                    .key("description").str(f.description).key("keywords").str(f.keywords).key("unit").str(f.unit).key("type").str(f.type.name())
                    .key("cmd").num(f.cmd).key("min").num(f.min).key("max").num(f.max).key("step").num(f.step).key("offset").num(f.payloadOffset)
                    .key("mask").num(f.readbackMask).key("shift").num(f.readbackShift).key("readbackCmd").num(f.readbackCmd)
                    .key("readbackKey").str(f.readbackKey).key("capability").str(f.capability);
            out.key("options").open('[');
            for (String o : f.options) out.str(o);
            out.close(']').key("values").open('[');
            for (int v : f.optionValues) out.num(v);
            out.close(']').key("selector").open('[');
            for (int v : f.selector()) out.num(v);
            out.close(']');
            out.key("sensitive").bool(f.sensitive).key("parked").bool(f.requiresParked).key("experimental").bool(f.experimental)
                    .key("bond").bool(f.requiresBond).key("zeroIsOff").bool(f.zeroIsOff()).key("experimentalKey").bool(ModelRegistry.experimentalKey(f.key));
            out.key("offValue");
            if (f.offValue() == null) out.nul(); else out.num(f.offValue());
            out.key("followUp").open('[');
            for (int c : ScooterCommands.followUpReads(f.key)) out.num(c);
            out.close(']');
            // set(key, value) for every probe value: the frame's hex, or "!" and the refusal's English.
            List<Integer> probes = probes(f.key, f.min, f.max, f.optionValues);
            out.key("probes").open('[');
            for (int v : probes) out.num(v);
            out.close(']').key("expect").open('[');
            for (int v : probes) {
                String set;
                try { set = Protocol.hex(ScooterCommands.set(f.key, v)); } catch (IllegalArgumentException e) { set = "!" + e.getMessage(); }
                out.str((f.allows(v) ? "1" : "0") + "|" + f.valueLabel(v) + "|" + set);
            }
            out.close(']');
            out.close('}');
        }
        out.close(']');
        // The UT5 MAX's range estimate choices and the gated builder, by the reported set (status offset 15, data byte 16).
        out.key("rangeChoices").open('[');
        for (int set = -1; set <= 4; set++) {
            byte[] status = statusData(set);
            Protocol.Frame frame = Protocol.parse(notification(0x70, status));
            out.open('{').key("status").str(Protocol.hex(status)).key("expect").open('[');
            for (int c : ScooterCommands.choiceValues("range_algorithm", frame)) out.num(c);
            out.close(']').key("gated").open('[');
            for (int v = -1; v <= 5; v++) {
                String r;
                try { r = Protocol.hex(ScooterCommands.set("range_algorithm", v, frame)); } catch (IllegalArgumentException e) { r = "!" + e.getMessage(); }
                out.str(r);
            }
            out.close(']').close('}');
        }
        out.close(']');
        out.key("localTime").open('[');
        long[][] times = {{1_700_000_000L, 0}, {1_700_000_000L, 3600}, {1_700_000_000L, -25200}, {1, 0}, {0, 0}, {-5, 0}, {4_294_967_295L, 0},
            {4_294_967_296L, 0}, {4_294_967_000L, 3600}, {1_700_000_000L, 18 * 3600}, {1_700_000_000L, 18 * 3600 + 1}, {100, -200}};
        for (long[] t : times) {
            String start, clock;
            try { start = Protocol.hex(ScooterCommands.setChargeStart(t[0], (int) t[1])); } catch (IllegalArgumentException e) { start = "!" + e.getMessage(); }
            try { clock = Protocol.hex(ScooterCommands.setClock(t[0], (int) t[1])); } catch (IllegalArgumentException e) { clock = "!" + e.getMessage(); }
            out.open('{').key("seconds").num(t[0]).key("offset").num(t[1]).key("expect").open('[').str(start).str(clock).close(']').close('}');
        }
        out.close(']');
        out.key("chargeStartAllowed").open('[');
        long now = 1_700_000_000L - 1_700_000_000L % 3600;
        long[][] starts = {{now + 3600, 0}, {now + 1800, 0}, {now, 0}, {now + 48 * 3600, 0}, {now + 49 * 3600, 0}, {now + 3600 + 1800, 1800},
            {now + 7200, -3600}, {now - 3600, 0}, {now + 3601, 0}};
        for (ModelRegistry.Layer layer : new ModelRegistry.Layer[] {ModelRegistry.Layer.UT5_MAX, ModelRegistry.Layer.OEM_GROUP, ModelRegistry.Layer.SHARED})
            for (long[] s : starts)
                out.open('{').key("layer").str(layer.name()).key("seconds").num(s[0]).key("offset").num(s[1]).key("now").num(now)
                        .key("expect").bool(ModelRegistry.chargeStartAllowed(layer, s[0], (int) s[1], now)).close('}');
        out.close(']');
        out.key("sensitiveCommands").open('[');
        for (int c = 0; c < 256; c++) if (ScooterCommands.sensitiveCommand(c)) out.num(c);
        out.close(']');
    }

    /** Boundary values for a control: each domain value and its neighbours, the bounds and one past each, and invalid ones. */
    private static List<Integer> probes(String key, int min, int max, int[] values) {
        TreeSet<Integer> set = new TreeSet<Integer>(Arrays.asList(-1, 0, 1, 2, 255, 256, Integer.MIN_VALUE, Integer.MAX_VALUE));
        for (int v : values) { set.add(v - 1); set.add(v); set.add(v + 1); }
        if (max - min <= 200) for (int v = min - 1; v <= max + 1; v++) set.add(v);
        else { set.add(min - 1); set.add(min); set.add(min + 1); set.add(max - 1); set.add(max); if (max < Integer.MAX_VALUE) set.add(max + 1); }
        if (!"charge_start".equals(key)) set.remove(Integer.MIN_VALUE);
        return new ArrayList<Integer>(set);
    }

    // ---------------------------------------------------------------- validPayload and Protocol.frame's write branch

    private static void payloads(ParityExport.Json out) {
        // Every opcode with every payload of length 0, 1 and 2, and 0x6d's three-byte light form over targets and subs
        // 0-7: the accepted payloads, concatenated hex. An opcode not listed accepts none of them.
        out.key("payloads").open('[');
        for (int cmd = 0; cmd < 256; cmd++) {
            StringBuilder one = new StringBuilder(), two = new StringBuilder(), three = new StringBuilder();
            boolean empty = ScooterCommands.validPayload(cmd, new byte[0]);
            for (int a = 0; a < 256; a++) {
                if (ScooterCommands.validPayload(cmd, new byte[] {(byte) a})) one.append(String.format("%02x", a));
                for (int b = 0; b < 256; b++) if (ScooterCommands.validPayload(cmd, new byte[] {(byte) a, (byte) b})) two.append(String.format("%02x%02x", a, b));
            }
            for (int a = 0; a < 8; a++) for (int b = 0; b < 8; b++) for (int c = 0; c < 256; c++)
                if (ScooterCommands.validPayload(cmd, new byte[] {(byte) a, (byte) b, (byte) c})) three.append(String.format("%02x%02x%02x", a, b, c));
            if (!empty && one.length() == 0 && two.length() == 0 && three.length() == 0) continue;
            out.open('{').key("cmd").num(cmd).key("empty").bool(empty).key("one").str(one.toString()).key("two").str(two.toString())
                    .key("three").str(three.toString()).close('}');
        }
        out.close(']');
        // Longer payloads (0x6f's times, 0x63's PIN form) and Protocol.frame over chosen writes, including what it refuses.
        Random random = new Random(0x6f63);
        List<Object[]> frames = new ArrayList<Object[]>();
        for (int i = 0; i < 300; i++) {
            int cmd = new int[] {0x6f, 0x63, 0x6c, 0x6d, 0x6e, 0x50, 0x61, 0x7a}[random.nextInt(8)];
            byte[] p = new byte[random.nextInt(8)];
            for (int j = 0; j < p.length; j++) p[j] = (byte) (random.nextInt(3) == 0 ? random.nextInt(256) : random.nextInt(10));
            frames.add(new Object[] {cmd, p});
        }
        frames.add(new Object[] {0x50, new byte[] {1}});
        frames.add(new Object[] {0x63, new byte[] {1, 1, 1, 2, 3, 4}});
        frames.add(new Object[] {0x63, new byte[] {0, 0, 0, 0, 0, 0}});
        frames.add(new Object[] {0x61, new byte[] {1}});
        frames.add(new Object[] {0x61, new byte[] {0}});
        frames.add(new Object[] {0x6f, new byte[] {3, 0x65, 0x53, (byte) 0xf1, 0x00}});
        frames.add(new Object[] {0x6f, new byte[] {6, 0, 0, 0, 0}});
        for (int cmd : new int[] {0x40, 0x41, 0x42, 0x5a, 0x5b, 0x62, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x80, 0x83, 0x90, 0xa0, 0xf0, 0xff})
            frames.add(new Object[] {cmd, new byte[] {1}});
        out.key("frames").open('[');
        for (Object[] f : frames) {
            int cmd = (Integer) f[0]; byte[] p = (byte[]) f[1];
            String r;
            try { r = Protocol.hex(Protocol.frame(cmd, p)); } catch (IllegalArgumentException e) { r = "!"; }
            out.open('{').key("cmd").num(cmd).key("payload").str(Protocol.hex(p)).key("valid").bool(ScooterCommands.validPayload(cmd, p))
                    .key("expect").str(r).close('}');
        }
        out.close(']');
    }

    // ---------------------------------------------------------------- descriptors: every model by region, firmware and identity

    private static final List<Object[]> SPECS = new ArrayList<Object[]>();

    /** spec: {kind "of"|"sim", serial, advertised pid, wall, transport, role, meter, meter this session, owner model, sim region} */
    private static void spec(String kind, String serial, String pid, long wall, String transport, int role, String meter, boolean fwThis, String owner, String simRegion) {
        SPECS.add(new Object[] {kind, serial, pid, wall, transport, role, meter, fwThis, owner, simRegion});
    }

    private static String serial(String pid4, String region) { return "N" + pid4 + "000" + region + "1234567"; }

    private static List<DeviceDescriptor> descriptors() {
        SPECS.clear();
        Set<String> pids = new LinkedHashSet<String>(Arrays.asList(ModelRegistry.LISTED));
        pids.addAll(ModelRegistry.knownModels().keySet());
        pids.addAll(Arrays.asList("25382", "25381", "25471", "25472", "25851", "25852", "24431", "39991", "9999", "12345", "0", "65535", "25433",
            "23141", "23142", "23143", "25431", "24011", "27453", "26201", "27011", "27451", "25062", "25092", "25052"));
        // Every model ID: no serial, and serials in the US (USA bucket) and Spain (EUR bucket).
        for (String pid : pids) {
            spec("of", "", pid, 1, "STANDARD", 0, null, false, "", null);
            if (pid.length() >= 4) {
                spec("of", serial(pid.substring(0, 4), "US"), pid, 1, "STANDARD", 0, null, false, "", null);
                spec("of", serial(pid.substring(0, 4), "ES"), pid, 1, "STANDARD", 0, null, false, "", null);
            }
        }
        // Region rules on the models that have them.
        String[] regional = {"2538", "25382", "2547", "2585", "25851", "2620", "26202", "2745", "2543", "25431", "25432", "2799", "27991", "27992",
            "2506", "2782", "2345", "2403", "2657", "2658", "2781", "2701", "24182", "25462", "2416", "2417", "2422", "2213", "2509", "2443"};
        String[] regions = {"DE", "NL", "RU", "EU", "AT", "CN", "IT", "XX", "SE", "us"};
        for (String pid : regional) for (String region : regions) spec("of", serial(pid.substring(0, 4), region), pid, 1, "STANDARD", 0, null, false, "", null);
        // A UT5 MAX known only by its serial, in every region.
        for (String region : regions) spec("of", serial("2538", region), "", 0, "STANDARD", 0, null, false, "", null);
        spec("of", serial("2538", "US"), "", 0, "STANDARD", 0, null, false, "", null);
        spec("of", "N2538", "", 0, "STANDARD", 0, null, false, "", null);
        spec("of", "N25380000", "", 0, "STANDARD", 0, null, false, "", null);
        // Firmware gates: none, stored (not this session) and read this session, either side of each official threshold.
        String[] gated = {"2401", "24011", "2402", "2403", "2418", "2704", "2442", "2509", "2345", "2714", "2314", "23141", "23142", "23143"};
        String[] meters = {"0.0.0.7", "0.0.0.8", "2.0.0.4", "2.0.0.9", "2.0.1.1", "2.0.1.2", "2.0.10.0", "2.0.3.5", "2.0.5.3", "2.0.5.4", "bad value!"};
        for (String pid : gated) {
            spec("of", serial(pid.substring(0, 4), "US"), pid, 1, "STANDARD", 0, "9.9.9.9", false, "", null);
            for (String meter : meters) spec("of", serial(pid.substring(0, 4), "US"), pid, 1, "STANDARD", 0, meter, true, "", null);
        }
        // Identity: mismatches, serial-only models, transports, roles, the owner's answer, bad input.
        String[][] mismatch = {{"2538", "25462"}, {"2538", "2547"}, {"2585", "2547"}, {"2547", "25851"}, {"2546", "25462"}, {"2213", "2538"},
            {"9999", "2547"}, {"2435", "2435"}, {"2547", ""}, {"2585", ""}, {"9999", ""}, {"2435", ""}, {"2736", "27361"}};
        for (String[] m : mismatch) for (String region : new String[] {"US", "DE"})
            spec("of", serial(m[0], region), m[1], 1, "STANDARD", 0, null, false, "", null);
        for (String t : new String[] {"EXO", "LD_EBIKE", "DIGITECH_EBIKE", "UNVERIFIED"}) {
            spec("of", "", "2538", 1, t, 0, null, false, "", null);
            spec("of", serial("2538", "US"), "", 0, t, 0, null, false, "", null);
            spec("of", "", "2547", 1, t, 0, null, false, "", null);
        }
        for (String pid : new String[] {"2538", "2585", "24182", "9999", ""}) spec("of", pid.isEmpty() ? serial("2538", "US") : "", pid, 1, "STANDARD", 1, null, false, "", null);
        for (String owner : new String[] {"GT3 Max", "gt3max", "UT5 Max", "V40i", "E20 (EasyRide 20)", "E20", "Nope 9000", "", "V25", "K100 Plus", "N40"}) {
            spec("of", "", "9999", 1, "STANDARD", 0, null, false, owner, null);
            spec("of", "", "", 0, "STANDARD", 0, null, false, owner, null);
            spec("of", "", "24182", 1, "STANDARD", 0, null, false, owner, null);
            spec("of", serial("2538", "US"), "", 0, "STANDARD", 0, null, false, owner, null);
        }
        for (String bad : new String[] {"02538", "25380x", "-2538", "655360", "123456", " 2538", "2538 "})
            spec("of", "", bad, 1, "STANDARD", 0, null, false, "", null);
        for (String s : new String[] {"n25380000us1234567", "N25380000US123456", "N25380000US12345678", "9253800000US12345", "N2538-000US1234567",
                "NABCD0000US1234567", "N2538000ÜUS123456"})
            spec("of", s, "", 0, "STANDARD", 0, null, false, "", null);
        // The developer simulator.
        for (String pid : new String[] {"", "24431", "39991", "24182", "25462", "2547", "99999", "x"})
            for (String region : new String[] {null, "US", "DE", "ES", "us", "USA"})
                spec("sim", "", pid, 0, "STANDARD", 0, null, false, "", region);
        spec("sim", "", null, 0, "STANDARD", 0, null, false, "", null);

        List<DeviceDescriptor> out = new ArrayList<DeviceDescriptor>();
        for (Object[] s : SPECS) out.add(build(s));
        return out;
    }

    private static DeviceDescriptor build(Object[] s) {
        if (s[0].equals("sim")) return DeviceDescriptor.simulated((String) s[2], (Integer) s[5], (String) s[9]);
        DeviceDescriptor d = DeviceDescriptor.of((String) s[1], (String) s[2], (Long) s[3], null, false,
                DeviceDescriptor.Transport.valueOf((String) s[4]), (Integer) s[5]);
        if (s[6] != null) d = d.withFirmware(new DeviceDescriptor.Firmware((String) s[6], null, null, null, null, 500), (Boolean) s[7]);
        if (!((String) s[8]).isEmpty()) d = d.withOwnerModel((String) s[8]);
        return d;
    }

    private static void descriptor(ParityExport.Json out, Object[] s, DeviceDescriptor d) {
        out.open('{').key("kind").str((String) s[0]).key("serial").str((String) s[1]).key("pid");
        if (s[2] == null) out.nul(); else out.str((String) s[2]);
        out.key("wall").num((Long) s[3]).key("transport").str((String) s[4]).key("role").num((Integer) s[5]).key("meter");
        if (s[6] == null) out.nul(); else out.str((String) s[6]);
        out.key("fwThis").bool((Boolean) s[7]).key("owner").str((String) s[8]).key("region");
        if (s[9] == null) out.nul(); else out.str((String) s[9]);
        ModelRegistry.Resolution r = ModelRegistry.resolve(d);
        ModelRegistry.Handlebar h = ModelRegistry.unlockHandlebar(d);
        Double wh = ModelRegistry.ratedWh(d);
        List<String> fields = new ArrayList<String>(Arrays.asList(
            d.advertisedPid, Long.toString(d.advertisedWallMs), d.serialPid, String.valueOf(d.region), String.valueOf(d.firmware.meter),
            Boolean.toString(d.firmwareThisSession), d.transport.name(), d.ownerModel, d.pidSource().name(), d.family(), Boolean.toString(d.conflict()),
            Boolean.toString(d.fullPid()), Integer.toString(d.variantDigit()), String.valueOf(d.oemArea()), d.sku(),
            r.layer.name(), r.matchedPrefix, Boolean.toString(r.conflict),
            Boolean.toString(ModelRegistry.ut5Max(d)), ModelRegistry.modelName(d), ModelRegistry.photo(d), Boolean.toString(ModelRegistry.showsPhoto(d)),
            ModelRegistry.modelLine(d), ModelRegistry.modelLineWithId(d), ModelRegistry.ownerModel(d), h == null ? "null" : h.name(),
            Boolean.toString(ModelRegistry.twoBrakeLevers(h)), wh == null ? "null" : Double.toString(wh), Boolean.toString(ModelRegistry.reported(d)),
            Integer.toString(ModelRegistry.chargeReferenceProduct(d)), Integer.toString(ModelRegistry.chargeFinishProduct(d)),
            Integer.toString(ModelRegistry.driveModeLabelProduct(d)), Boolean.toString(ModelRegistry.settingsByteIsAcceleration(d)),
            Integer.toString(ModelRegistry.rangeFollowProduct(d)), Boolean.toString(ModelRegistry.noChargeLimit(d)),
            Boolean.toString(ModelRegistry.topSpeedBeforeRegionRule(d)), Boolean.toString(ModelRegistry.lowStartBesideOrdinary(d)),
            String.join(",", ModelRegistry.verifiable(d)), String.join(",", ModelRegistry.experimental(d)),
            Boolean.toString(ModelRegistry.unconfirmed(d, "maximum_speed")), d.toString()));
        out.key("expect").open('[');
        for (String f : fields) out.num(idx(f));
        out.close(']').close('}');
    }

    // ---------------------------------------------------------------- rules

    private static String preconditions(EnumSet<CapabilityResolver.Precondition> p) {
        StringBuilder b = new StringBuilder();
        for (CapabilityResolver.Precondition c : p) { if (b.length() > 0) b.append('+'); b.append(c.name()); }
        return b.toString();
    }

    private static String variantId(FeatureVariant v) {
        if (v == null) return "-";
        FeatureVariant seen = VARIANTS.get(v.id);
        if (seen == null) VARIANTS.put(v.id, v);
        else if (seen != v && !describe(seen).equals(describe(v))) throw new IllegalStateException("Two variants share the id " + v.id);
        return v.id;
    }

    private static String rule(ModelRegistry.Rule r) {
        return r.support.name() + "," + r.reason.name() + "," + r.evidence.name() + "," + variantId(r.variant) + "," + preconditions(r.preconditions) + "," + r.oemNote;
    }

    /** Per descriptor and control (keys() order): the rule, test rule, experimental rule and Help verify rule, as table indexes. */
    private static void rules(ParityExport.Json out, List<DeviceDescriptor> descriptors) {
        List<String> keys = keys();
        out.key("keys").open('[');
        for (String k : keys) out.str(k);
        out.close(']');
        out.key("rules").open('[');
        for (DeviceDescriptor d : descriptors) {
            ModelRegistry.Resolution r = ModelRegistry.resolve(d);
            List<Integer> row = new ArrayList<Integer>();
            for (String k : keys) {
                row.add(idx(rule(ModelRegistry.rule(k, d, r, StatusFields.NONE))));
                row.add(idx(rule(ModelRegistry.testRule(k, d, r, StatusFields.NONE))));
                row.add(idx(rule(ModelRegistry.experimentalRule(k, d, r, StatusFields.NONE))));
                row.add(idx(rule(ModelRegistry.verifyRule(k, d, r, StatusFields.NONE))));
            }
            out.num(row(row));
        }
        out.close(']');
    }

    // ---------------------------------------------------------------- statuses and runtimes

    /** A 0x70 reply's data (status byte first) with every field a variant reads set to a plausible value. */
    private static byte[] statusData(int rangeSet) {
        byte[] d = new byte[46];
        int[][] fields = {{1, 3}, {2, 0}, {3, 0}, {4, 1}, {5, 30}, {6, 0}, {7, 1}, {8, 0}, {10, 0x81}, {11, 1}, {12, 0}, {13, 0}, {16, 0x10},
            {17, 0x82}, {18, 0x21}, {19, 3}, {20, 0}, {21, 2}, {23, 1}, {24, 0}, {25, 25}, {26, 1}, {27, 0x65}, {28, 0x53}, {29, 0xf1}, {30, 0x00},
            {31, 80}, {32, 0}, {33, 0}, {34, 1}, {35, 1}, {37, 0x05}, {38, 0}, {39, 1}, {42, 0}};
        for (int[] f : fields) d[f[0] + 1] = (byte) f[1];
        if (rangeSet >= 0) d[16] = (byte) rangeSet; else d = Arrays.copyOf(d, 16);
        return d;
    }

    private static Map<String, byte[]> statuses() {
        Map<String, byte[]> out = new LinkedHashMap<String, byte[]>();
        out.put("unlocked", statusData(1));
        byte[] locked = statusData(2);
        int[][] other = {{1, 5}, {2, 1}, {3, 1}, {4, 0}, {5, 1}, {6, 4}, {7, 0}, {8, 1}, {10, 0x02}, {11, 0}, {12, 1}, {13, 1}, {19, 1}, {20, 0x8f},
            {21, 9}, {25, 45}, {26, 0}, {31, 0}, {32, 1}, {33, 1}, {34, 3}, {35, 0}, {37, 0x02}, {38, 1}, {39, 0}, {42, 0x8a}};
        for (int[] f : other) locked[f[0] + 1] = (byte) f[1];
        out.put("locked", locked);
        byte[] odd = statusData(0);
        int[][] odds = {{1, 4}, {2, 0}, {5, 45}, {6, 1}, {7, 7}, {19, 9}, {20, 0x85}, {25, 33}, {31, 82}, {34, 0}, {37, 0x07}};
        for (int[] f : odds) odd[f[0] + 1] = (byte) f[1];
        out.put("odd", odd);
        // The N65i's ten-byte settings read: most fields absent.
        out.put("short", Arrays.copyOf(statusData(1), 11));
        out.put("rejected", new byte[] {5, 0, 0, 0});
        return out;
    }

    private static CapabilityResolver.Runtime rt(String spec) {
        CapabilityResolver.Runtime rt = new CapabilityResolver.Runtime();
        rt.ready = true; rt.stationary = true; rt.motionSeen = true; rt.owner = true; rt.nowMs = 12_000;
        for (String part : spec.split(",")) {
            if (part.isEmpty()) continue;
            switch (part) {
                case "notReady": rt.ready = false; break;
                case "simulation": rt.simulation = true; break;
                case "busy": rt.busy = true; break;
                case "moving": rt.stationary = false; break;
                case "noMotion": rt.stationary = false; rt.motionSeen = false; break;
                case "warning": rt.warningActive = true; break;
                case "shared": rt.owner = false; break;
                case "bonded": rt.bonded = true; break;
                case "pin": rt.pinEnabledFresh = true; break;
                case "discovery": rt.discovery = true; break;
                case "test": rt.test = true; break;
                case "recording": rt.recording = true; break;
                case "parkedConfirmed": rt.parkedConfirmed = true; break;
                case "testTry": rt.testTry = true; break;
                case "off": rt.scooterOff = true; break;
                case "offCharging": rt.scooterOff = true; rt.offWordsSuspended = true; break;
                case "stale": rt.nowMs = 20_000; break;
                case "future": rt.nowMs = 9_000; break;
                default:
                    if (part.startsWith("feature=")) rt.testFeature = part.substring(8);
                    else throw new IllegalArgumentException(part);
            }
        }
        return rt;
    }

    private static Map<String, CapabilityResolver.Runtime> runtimes() {
        Map<String, CapabilityResolver.Runtime> out = new LinkedHashMap<String, CapabilityResolver.Runtime>();
        for (String s : new String[] {"", "notReady", "simulation", "simulation,busy", "simulation,off", "busy", "moving", "noMotion", "warning", "shared",
                "bonded", "bonded,pin", "discovery", "test", "recording", "off", "offCharging", "off,noMotion", "stale", "future", "noMotion,parkedConfirmed",
                "moving,shared,warning", "simulation,recording"})
            out.put(s.isEmpty() ? "ideal" : s, rt(s));
        return out;
    }

    private static void runtimeJson(ParityExport.Json out, CapabilityResolver.Runtime rt) {
        out.open('{').key("simulation").bool(rt.simulation).key("ready").bool(rt.ready).key("busy").bool(rt.busy).key("stationary").bool(rt.stationary)
                .key("motionSeen").bool(rt.motionSeen).key("warningActive").bool(rt.warningActive).key("owner").bool(rt.owner).key("bonded").bool(rt.bonded)
                .key("pinEnabledFresh").bool(rt.pinEnabledFresh).key("discovery").bool(rt.discovery).key("test").bool(rt.test)
                .key("testFeature").str(rt.testFeature).key("recording").bool(rt.recording).key("parkedConfirmed").bool(rt.parkedConfirmed)
                .key("testTry").bool(rt.testTry).key("scooterOff").bool(rt.scooterOff).key("offWordsSuspended").bool(rt.offWordsSuspended)
                .key("nowMs").num(rt.nowMs).close('}');
    }

    private static StatusFields status(Map<String, byte[]> statuses, String name) {
        return StatusFields.of(Protocol.parse(notification(0x70, statuses.get(name))), 10_000);
    }

    private static String ints(int[] values) {
        StringBuilder b = new StringBuilder();
        for (int v : values) { if (b.length() > 0) b.append('/'); b.append(v); }
        return b.toString();
    }

    private static String decision(CapabilityResolver.Decision d) {
        return d.support.name() + "," + d.reason.name() + "," + d.evidence.name() + "," + variantId(d.variant) + "," + preconditions(d.preconditions)
                + "," + d.layer.name() + "," + d.switchedOff + "," + d.available() + "," + d.experimental() + "," + d.blockedByRide() + "," + d.parkedOnly()
                + "," + d.rowTappable() + "," + ints(d.values()) + "," + d.current() + "," + d.offValue() + "," + d.registryVersion + "," + d.rowRefusal()
                + "," + String.join("/", d.labels()) + "," + d.oemNote;
    }

    /** The frame BleController would send for an admitted SET: ScooterCommands' gated builder on the UT5 MAX layer, else the variant's. */
    private static String frameFor(CapabilityResolver.Decision d, String key, int value, Protocol.Frame status) {
        if (!d.available()) return "-";
        try {
            byte[] bytes = d.variant.decode == FeatureVariant.Decode.UT5_FEATURE ? ScooterCommands.set(key, value, status) : d.variant.encode(value);
            return Protocol.hex(bytes);
        } catch (IllegalArgumentException e) { return "!" + e.getMessage(); }
    }

    /** One descriptor per distinct set of rules (the first in the list), so the sweep covers every distinct model once. */
    private static List<Integer> distinct(List<DeviceDescriptor> descriptors) {
        List<Integer> chosen = new ArrayList<Integer>();
        Set<String> seen = new LinkedHashSet<String>();
        for (int i = 0; i < descriptors.size(); i++) {
            DeviceDescriptor d = descriptors.get(i);
            ModelRegistry.Resolution r = ModelRegistry.resolve(d);
            StringBuilder sig = new StringBuilder(r.layer.name());
            for (String k : keys()) sig.append('|').append(rule(ModelRegistry.rule(k, d, r, StatusFields.NONE)))
                    .append('|').append(rule(ModelRegistry.experimentalRule(k, d, r, StatusFields.NONE)))
                    .append('|').append(ModelRegistry.caution(CapabilityResolver.decide(k, d, StatusFields.NONE, null), 0));
            sig.append('|').append(ModelRegistry.unconfirmed(d, KeepOnCharging.FEATURE)).append('|').append(ModelRegistry.officialLowStart(d));
            if (seen.add(sig.toString())) chosen.add(i);
        }
        return chosen;
    }

    /**
     * Every distinct model × every control × its boundary values, on a fresh unlocked status with an ideal runtime: the
     * decision, then per value admit's reason, the write gate's reason (a USER SET), the frame when admitted, the
     * caution and the experimental caution.
     */
    private static void admitSweep(ParityExport.Json out, List<DeviceDescriptor> descriptors, Map<String, byte[]> statuses,
            Map<String, CapabilityResolver.Runtime> runtimes) {
        List<String> keys = keys();
        Map<String, List<Integer>> probes = new LinkedHashMap<String, List<Integer>>();
        for (String k : keys) {
            TreeSet<Integer> set = new TreeSet<Integer>(Arrays.asList(-1, 0, 1, 2, 3, 255, 256));
            ScooterCommands.Feature f = k.equals("clock_sync") ? null : ScooterCommands.find(k);
            if (f != null && !k.equals("charge_start")) set.addAll(probes(k, f.min, f.max, f.optionValues));
            if (k.equals("maximum_speed") || k.equals("speed_limit")) for (int v = 0; v <= 72; v++) set.add(v);
            if (k.startsWith("line_") || k.startsWith("star_")) for (int v = -1; v <= 7; v++) set.add(v);
            if (k.equals("charge_limit")) for (int v = 78; v <= 102; v++) set.add(v);
            set.remove(Integer.MIN_VALUE); set.remove(Integer.MAX_VALUE);
            probes.put(k, new ArrayList<Integer>(set));
        }
        out.key("probes").open('{');
        for (Map.Entry<String, List<Integer>> p : probes.entrySet()) {
            out.key(p.getKey()).open('[');
            for (int v : p.getValue()) out.num(v);
            out.close(']');
        }
        out.close('}');
        StatusFields s = status(statuses, "unlocked");
        CapabilityResolver.Runtime rt = runtimes.get("ideal");
        out.key("admit").open('[');
        for (int i : distinct(descriptors)) {
            DeviceDescriptor d = descriptors.get(i);
            out.open('{').key("d").num(i).key("expect").open('[');
            for (String k : keys) {
                CapabilityResolver.Decision decided = CapabilityResolver.decide(k, d, s, rt);
                List<Integer> row = new ArrayList<Integer>();
                row.add(idx(decision(decided)));
                for (int v : probes.get(k)) {
                    CapabilityResolver.Decision admitted = CapabilityResolver.admit(k, v, d, s, rt);
                    CapabilityResolver.Decision gated = MutationGate.check(new MutationGate.Request(MutationGate.Kind.SET, k, v, MutationGate.Origin.USER), d, s, rt);
                    row.add(idx(admitted.reason.name() + "," + gated.reason.name() + "," + frameFor(gated, k, v, s.frame()) + ","
                            + ModelRegistry.caution(decided, v) + "," + ModelRegistry.experimentalCaution(k, v, d)));
                }
                out.num(row(row));
            }
            out.close(']').close('}');
        }
        out.close(']');
    }

    /** Chosen models × every control × every runtime and status: decide, admit, the test, experimental and try decisions. */
    private static final String[][] SCENARIO_MODELS = {{"", "2538", "US"}, {"", "2538", "DE"}, {"2585", "2585", "US"}, {"2547", "2547", "ES"},
        {"24182", "2418", "ES"}, {"25462", "2546", "DE"}, {"2504", "2504", "US"}, {"2416", "2416", "US"}, {"9999", "9999", "US"},
        {"", "2547", "US"}, {"25462", "2538", "US"}, {"22131", "2213", "US"}, {"2620", "2620", "EU"}, {"2701", "2701", "RU"}};

    private static List<Integer> scenarioModels(List<DeviceDescriptor> descriptors) {
        List<Integer> out = new ArrayList<Integer>();
        for (String[] m : SCENARIO_MODELS) {
            String serial = serial(m[1], m[2]);
            for (int i = 0; i < SPECS.size(); i++) {
                Object[] s = SPECS.get(i);
                if (s[0].equals("of") && serial.equals(s[1]) && m[0].equals(s[2]) && s[6] == null && ((String) s[8]).isEmpty() && s[4].equals("STANDARD")
                        && (Integer) s[5] == 0) { out.add(i); break; }
            }
        }
        if (out.size() != SCENARIO_MODELS.length) throw new IllegalStateException("A scenario model is missing from the descriptors");
        return out;
    }

    private static int firstValue(CapabilityResolver.Decision d) {
        int[] values = d.values();
        if (values.length > 0) return values[values.length - 1];
        return d.variant == null ? 1 : d.variant.min;
    }

    private static void scenarioSweep(ParityExport.Json out, List<DeviceDescriptor> descriptors, Map<String, byte[]> statuses,
            Map<String, CapabilityResolver.Runtime> runtimes) {
        out.key("scenarios").open('[');
        for (int i : scenarioModels(descriptors)) {
            DeviceDescriptor d = descriptors.get(i);
            for (String statusName : statuses.keySet()) {
                StatusFields s = status(statuses, statusName);
                for (Map.Entry<String, CapabilityResolver.Runtime> r : runtimes.entrySet()) {
                    if (!statusName.equals("unlocked") && !r.getKey().equals("ideal") && !r.getKey().equals("simulation")) continue;
                    out.open('{').key("d").num(i).key("status").str(statusName).key("runtime").str(r.getKey()).key("expect").open('[');
                    for (String k : keys()) {
                        CapabilityResolver.Runtime rt = r.getValue();
                        if (rt.test && rt.testFeature.isEmpty()) { rt = rt(r.getKey() + ",feature=" + k); }
                        CapabilityResolver.Decision decided = CapabilityResolver.decide(k, d, s, rt);
                        int v = firstValue(decided);
                        List<Integer> row = new ArrayList<Integer>();
                        row.add(idx(decision(decided)));
                        row.add(idx(v + ";" + decision(CapabilityResolver.admit(k, v, d, s, rt))));
                        row.add(idx(decision(CapabilityResolver.admit(k, 0, d, s, rt))));
                        row.add(idx(decision(CapabilityResolver.decideTest(k, d, s, rt))));
                        row.add(idx(decision(CapabilityResolver.decideExperimental(k, d, s, rt))));
                        CapabilityResolver.Decision tried = CapabilityResolver.decideTry(k, d, s, rt);
                        row.add(idx(decision(tried)));
                        row.add(idx(decision(CapabilityResolver.admitTry(k, firstValue(tried), d, s, rt))));
                        out.num(row(row));
                    }
                    out.close(']').close('}');
                }
            }
        }
        out.close(']');
        // all(): catalogue order, the mapped other-model controls, then the clock.
        out.key("all").open('[');
        StatusFields s = status(statuses, "unlocked");
        for (int i : scenarioModels(descriptors)) {
            out.open('{').key("d").num(i).key("expect").open('[');
            for (CapabilityResolver.Decision decision : CapabilityResolver.all(descriptors.get(i), s, runtimes.get("ideal"))) out.str(decision.feature);
            out.close(']').close('}');
        }
        out.close(']');
    }

    /** The write gate by origin and kind, on the scenario models. */
    private static void gateSweep(ParityExport.Json out, List<DeviceDescriptor> descriptors, Map<String, byte[]> statuses,
            Map<String, CapabilityResolver.Runtime> runtimes) {
        String[] runtimeNames = {"ideal", "simulation", "test", "off"};
        out.key("gate").open('[');
        for (int i : scenarioModels(descriptors)) {
            DeviceDescriptor d = descriptors.get(i);
            for (String statusName : new String[] {"unlocked", "locked"}) {
                StatusFields s = status(statuses, statusName);
                for (String rtName : runtimeNames) {
                    if (statusName.equals("locked") && !rtName.equals("ideal")) continue;
                    for (boolean tryRunning : new boolean[] {false, true}) {
                        out.open('{').key("d").num(i).key("status").str(statusName).key("runtime").str(rtName).key("testTry").bool(tryRunning).key("expect").open('[');
                        for (String k : keys()) {
                            CapabilityResolver.Runtime rt = rt((rtName.equals("ideal") ? "" : rtName) + (tryRunning ? ",testTry,test,feature=" + k : ""));
                            int v = firstValue(CapabilityResolver.decide(k, d, s, rt));
                            List<Integer> row = new ArrayList<Integer>();
                            for (MutationGate.Kind kind : new MutationGate.Kind[] {MutationGate.Kind.SET, MutationGate.Kind.CHARGE_START, MutationGate.Kind.CLOCK})
                                for (MutationGate.Origin origin : MutationGate.Origin.values()) {
                                    if (kind != MutationGate.Kind.SET && origin != MutationGate.Origin.USER && origin != MutationGate.Origin.AUTOMATIC_KEEP_ON) continue;
                                    MutationGate.Request req = new MutationGate.Request(kind, k, kind == MutationGate.Kind.SET ? v : 0, origin);
                                    CapabilityResolver.Decision g = MutationGate.check(req, d, s, rt);
                                    row.add(idx(req.feature + ";" + g.reason.name() + ";" + g.support.name() + ";" + variantId(g.variant) + ";" + g.switchedOff));
                                }
                            CapabilityResolver.Decision lock = CapabilityResolver.decide(KeepOnCharging.FEATURE, d, s, rt);
                            row.add(idx(KeepOnCharging.confirmed(lock, false) + ";" + KeepOnCharging.offered(lock, false) + ";" + KeepOnCharging.confirmed(lock, true)));
                            out.num(row(row));
                        }
                        out.close(']').close('}');
                    }
                }
            }
        }
        out.close(']');
    }

    private static void transmit(ParityExport.Json out) {
        byte[] read = Protocol.frame(0x70, null);
        byte[] lock = Protocol.frame(0x51, new byte[] {1});
        byte[] unlock = Protocol.frame(0x51, new byte[] {0});
        byte[] auth = Protocol.frame(0x30, new byte[] {1, 0, (byte) 0x86, 0, 0x12, 0x34, 0x56, 0x78, 0});
        byte[] release = Protocol.ownerRelease();
        byte[] pinRead = Protocol.frame(0x7a, null);
        byte[] cruise = Protocol.frame(0x52, new byte[] {1});
        byte[][] frames = {null, new byte[0], new byte[6], read, lock, unlock, auth, release, pinRead, cruise, Arrays.copyOf(lock, 7), lock.clone()};
        byte[][] admitted = {null, lock, unlock, release, cruise};
        out.key("transmit").open('[');
        for (byte[] f : frames) for (byte[] a : admitted) {
            out.open('{').key("frame");
            if (f == null) out.nul(); else out.str(Protocol.hex(f));
            out.key("admitted");
            if (a == null) out.nul(); else out.str(Protocol.hex(a));
            out.key("expect").bool(MutationGate.mayTransmit(f, a)).close('}');
        }
        out.close(']');
    }

    // ---------------------------------------------------------------- variants

    private static String describe(FeatureVariant v) {
        StringBuilder b = new StringBuilder();
        b.append(v.feature).append(',').append(v.cmd).append(',').append(ints(v.selector)).append(',').append(ints(v.values)).append(',')
                .append(String.join("/", v.labels)).append(',').append(v.unit).append(',').append(v.min).append(',').append(v.max).append(',')
                .append(v.step).append(',').append(v.offset).append(',').append(v.mask).append(',').append(v.shift).append(',').append(v.decode.name())
                .append(',').append(v.parked).append(',').append(v.owner).append(',').append(v.lab).append(',').append(v.dynamicChoices).append(',')
                .append(v.readable).append(',').append(v.sentinel).append(',').append(v.sentinelLabel)
                // The narrow tiles' short form (2.0.8), only where there is one, so every other variant's line stays as it was.
                .append(v.sentinelShort.isEmpty() ? "" : "|" + v.sentinelShort).append(',').append(v.valueMask());
        return b.toString();
    }

    /** Every variant the cases met: its fields, then per probe value allows, shows, label and encode, then read and choices per status. */
    private static void variants(ParityExport.Json out, Map<String, byte[]> statuses) {
        // KickStartTry and the guided-test-only variants are reached through the rules; these two only exist in tables.
        variantId(ModelRegistry.Ut5.START_3_5);
        variantId(KickStartTry.UT5);
        out.key("variants").open('[');
        for (FeatureVariant v : new ArrayList<FeatureVariant>(VARIANTS.values())) {
            out.open('{').key("id").str(v.id).key("fields").str(describe(v)).key("probes").open('[');
            TreeSet<Integer> probes = new TreeSet<Integer>(Arrays.asList(-1, 0, 1, 2, 3, 4, 5, 6, 255, 256));
            for (int x : v.values) { probes.add(x - 1); probes.add(x); probes.add(x + 1); }
            if (v.max - v.min <= 100) for (int x = v.min - 1; x <= v.max + 1; x++) probes.add(x);
            for (int x : probes) out.num(x);
            out.close(']').key("expect").open('[');
            for (int x : probes) {
                String enc;
                try { enc = Protocol.hex(v.encode(x)); } catch (IllegalArgumentException e) { enc = "!" + e.getMessage(); }
                out.num(idx(v.allows(x) + "," + v.shows(x) + "," + v.label(x) + "," + enc));
            }
            out.close(']').key("reads").open('[');
            for (String name : statuses.keySet()) {
                StatusFields s = status(statuses, name);
                out.num(idx(v.read(s) + "," + v.readTime(s) + "," + ints(v.choices(s))));
            }
            out.num(idx(v.read(StatusFields.NONE) + "," + v.readTime(StatusFields.NONE) + "," + ints(v.choices(StatusFields.NONE))));
            out.close(']').close('}');
        }
        out.close(']');
    }

    // ---------------------------------------------------------------- ScooterPowerState

    private static void power(ParityExport.Json out) {
        out.key("power").open('[');
        Random random = new Random(0x92);
        for (int run = 0; run < 40; run++) {
            ScooterPowerState p = new ScooterPowerState();
            long now = 1000;
            boolean loggedOff = false;
            out.open('{').key("steps").open('[');
            for (int step = 0; step < 40; step++) {
                int op = random.nextInt(10);
                now += random.nextInt(4) == 0 ? random.nextInt(20_000) : random.nextInt(3000);
                String result;
                if (op == 0) { p.start(now); result = "start"; }
                else if (op == 1 && random.nextInt(4) == 0) { p.reset(); result = "reset"; }
                else if (op <= 4) {
                    int cmd = new int[] {0x90, 0x91, 0x92, 0x70, 0x72}[random.nextInt(5)];
                    result = "frame " + cmd + " " + p.frame(cmd, now);
                } else {
                    boolean sim = random.nextInt(10) == 0, ready = random.nextInt(6) != 0, armed = random.nextInt(5) != 0, fresh = random.nextInt(5) != 0,
                            charging = random.nextInt(5) == 0;
                    ScooterPowerState.Result r = p.verdict(now, sim, ready, armed, fresh, charging);
                    ScooterPowerState.Logged l = ScooterPowerState.logged(loggedOff, r, op == 5);
                    if (l == ScooterPowerState.Logged.SWITCHED_OFF) loggedOff = true; else if (l != ScooterPowerState.Logged.NONE) loggedOff = false;
                    result = "verdict " + sim + " " + ready + " " + armed + " " + fresh + " " + charging + " " + r + " " + p.awaitingPush(r, armed) + " "
                            + p.shownOff(r) + " " + ScooterPowerState.shownOff(r, !charging) + " " + (op == 5) + " " + l;
                }
                out.open('[').num(now).str(result).bool(p.pushed()).num(p.lastPush()).close(']');
            }
            out.close(']').close('}');
        }
        out.close(']');
        out.key("powerStatic").open('[');
        for (String f : keys()) out.str(f + "," + ScooterPowerState.usableWhileOff(f) + "," + ScooterPowerState.parkedWaivedWhileOff(f));
        for (boolean a : new boolean[] {false, true}) for (boolean b : new boolean[] {false, true}) out.str("armed," + a + "," + b + "," + ScooterPowerState.armed(a, b));
        Double[] states = {null, 0.0, 1.0, 2.0};
        Double[] currents = {null, 0.0, 0.19, 0.2, -0.2, -0.21, 3.5, Double.NaN};
        long[] ages = {-1, 0, 7000, 7001};
        for (Double st : states) for (long sa : ages) for (Double c : currents) for (long ca : ages)
            out.str("charging," + st + "," + sa + "," + c + "," + ca + "," + ScooterPowerState.charging(st, sa, c, ca));
        out.close(']');
    }

    // ---------------------------------------------------------------- KeepOnCharging

    private static final class MemoryStore implements KeepOnCharging.Store {
        final Map<String, KeepOnCharging.Note> notes = new HashMap<String, KeepOnCharging.Note>();
        public KeepOnCharging.Note read(String profile) { return notes.get(profile); }
        public void write(String profile, KeepOnCharging.Note note) { if (note == null) notes.remove(profile); else notes.put(profile, note); }
    }

    private static String note(KeepOnCharging.Note n) { return n == null ? "null" : String.join(" ", n.encode()); }

    private static void keepOn(ParityExport.Json out) {
        out.key("keepOn").open('[');
        Random random = new Random(0x24);
        for (int run = 0; run < 30; run++) {
            MemoryStore store = new MemoryStore();
            KeepOnCharging k = new KeepOnCharging(store);
            long mono = 5000, wall = 1_700_000_000_000L;
            int connection = 1;
            out.open('{').key("steps").open('[');
            for (int step = 0; step < 40; step++) {
                long dt = random.nextInt(5) == 0 ? random.nextInt(15 * 60_000) : random.nextInt(90_000);
                mono += dt; wall += dt + (random.nextInt(20) == 0 ? 13L * 3600_000 : 0);
                if (random.nextInt(15) == 0) connection++;
                String profile = random.nextInt(8) == 0 ? "b" : "a";
                int op = random.nextInt(12);
                out.open('{').key("mono").num(mono).key("wall").num(wall).key("connection").num(connection);
                if (op <= 7) {
                    KeepOnCharging.Facts f = new KeepOnCharging.Facts();
                    f.profile = random.nextInt(30) == 0 ? "" : profile; f.connected = random.nextInt(10) != 0; f.connection = connection;
                    f.enabled = random.nextInt(6) != 0; f.confirmed = random.nextInt(8) != 0; f.writable = random.nextInt(7) != 0;
                    int c = random.nextInt(5); f.charging = c == 0 ? null : c <= 2; int l = random.nextInt(4); f.locked = l == 0 ? null : l <= 2;
                    int v = random.nextInt(6); f.value = v == 0 ? null : v == 5 ? 0 : v; f.finished = random.nextInt(6) == 0;
                    KeepOnCharging.Step s = k.step(f, mono, wall);
                    out.key("op").str("step").key("facts").open('[').str(f.profile).bool(f.connected).num(f.connection).bool(f.enabled).bool(f.confirmed)
                            .bool(f.writable);
                    if (f.charging == null) out.nul(); else out.bool(f.charging);
                    if (f.locked == null) out.nul(); else out.bool(f.locked);
                    if (f.value == null) out.nul(); else out.num(f.value);
                    out.bool(f.finished).close(']').key("result").str(s.action + " " + s.target + " " + s.event);
                } else if (op == 8) {
                    boolean ok = random.nextInt(3) != 0;
                    out.key("op").str("raised").key("ok").bool(ok).key("result").str(k.raised(ok).name());
                } else if (op == 9) {
                    boolean ok = random.nextInt(3) != 0;
                    out.key("op").str("restored").key("ok").bool(ok).key("connection").num(connection).key("result").str(k.restored(ok, connection, mono, wall).name());
                } else if (op == 10) {
                    int c = random.nextInt(3); Boolean charging = c == 0 ? null : c == 1;
                    k.riderChanged(profile, charging, wall);
                    out.key("op").str("rider").key("profile").str(profile).key("charging");
                    if (charging == null) out.nul(); else out.bool(charging);
                    out.key("result").str("");
                } else {
                    if (random.nextBoolean()) { k.forget(profile); out.key("op").str("forget").key("profile").str(profile).key("result").str(""); }
                    else { k.dropped(); out.key("op").str("dropped").key("result").str(""); }
                }
                out.key("after").str(note(store.read("a")) + "|" + note(store.read("b")) + "|" + k.riderValue("a") + "|" + k.writing() + "|"
                        + k.holdsSleep("a", connection, mono) + "|" + k.holdEnd("a"));
                out.close('}');
            }
            out.close(']').close('}');
        }
        out.close(']');
        out.key("keepOnStatic").open('[');
        Boolean[] tri = {null, false, true};
        Integer[] values = {null, 0, 1, 2, 3, 4};
        Double[] minutes = {null, Double.NaN, 360.0, 361.0, 721.0};
        for (boolean shown : new boolean[] {false, true}) for (boolean enabled : new boolean[] {false, true}) for (boolean confirmed : new boolean[] {false, true})
            for (Boolean charging : tri) for (Boolean locked : tri) for (Integer v : values) for (Double m : minutes)
                out.str("suggest," + shown + "," + enabled + "," + confirmed + "," + charging + "," + locked + "," + v + "," + m + ","
                        + KeepOnCharging.suggest(shown, enabled, confirmed, charging, locked, v, m));
        Integer[] percents = {null, 0, 78, 79, 80, 89, 90, 98, 99, 100};
        Integer[] limits = {null, 0, 1, 80, 90, 99, 100, 120};
        for (Boolean c : tri) for (Integer p : percents) for (Integer l : limits) out.str("finished," + c + "," + p + "," + l + "," + KeepOnCharging.finished(c, p, l));
        for (int v = -1; v <= 4; v++) out.str("hours," + v + "," + KeepOnCharging.hours(v) + "," + KeepOnCharging.lockValue(v));
        for (String stored : new String[] {null, "shown", "answered", "other"}) for (boolean now : new boolean[] {false, true})
            out.str("tip," + stored + "," + now + "," + KeepOnCharging.tipMayShow(stored, now));
        out.close(']');
        out.key("keepOnNotes").open('[');
        String[][] notes = {{"phaseRAISED", "rider1", "set3", "wall100", "failures1", "seen200"}, {"phaseSENT", "rider2", "set3", "wall5"},
            {"phaseDONE", "rider0", "set0", "wall7", "seen9", "off11"}, {"phaseRAISED", "rider3", "set3", "wall1"}, {"phaseRAISED", "rider4", "set3", "wall1"},
            {"phaseRAISED", "rider1", "set2", "wall1"}, {"phaseNOPE", "rider1", "set3", "wall1"}, {"phaseSENT", "riderx", "set3", "wall1"},
            {"phaseSENT", "rider1", "set3"}, {}, {"phaseDONE", "rider0", "set0", "wall7", "failures-4", "off-3"}, {"phaseSENT", "rider+1", "set3", "wall1"},
            {"phaseSENT", "rider1", "set3", "wall99999999999999999999"}, {"junk", "phaseDONE", "rider9", "set9", "wall1"}};
        for (String[] n : notes) {
            KeepOnCharging.Note decoded = KeepOnCharging.Note.decode(new LinkedHashSet<String>(Arrays.asList(n)));
            out.open('{').key("fields").open('[');
            for (String f : n) out.str(f);
            out.close(']').key("expect").str(note(decoded)).close('}');
        }
        out.close(']');
    }

    // ---------------------------------------------------------------- the line-up, the simulator and settings rows

    private static void lineup(ParityExport.Json out) {
        out.key("lineup").open('{');
        out.key("all").open('[');
        for (String m : NaveeModels.all()) out.str(m);
        out.close(']');
        String[] queries = {"", "ut", "UT5 MAX", "ut-5 max", "max", "series", "uts", "useries", "nt", "kids", "commuting", "off road", "off-road", "v40",
            "(", "e20", "easyride", "easy ride", "k100+", "Pro II", "zzz", "S", "gt3max", " ", "SUV"};
        out.key("search").open('[');
        for (String q : queries) out.open('{').key("query").str(q).key("expect").str(String.join(",", NaveeModels.search(q))).close('}');
        out.close(']');
        String[] texts = {"", "ut5max", "UT5 MAX", "ut-5 max", "GT3 Max", "E20", "E20 (EasyRide 20)", "e20(easyride20)", "E25 Pro", "V40i", "v40 i",
            "Nope", "  K100   Plus ", "N65i II", "x\tUT5_Max", "NT5 Max+"};
        out.key("exact").open('[');
        for (String t : texts) {
            NaveeModels.Choice c = NaveeModels.Choice.typedName(t);
            out.open('{').key("text").str(t).key("expect").str(NaveeModels.exact(t) + "|" + NaveeModels.fold(t) + "|" + NaveeModels.typed(t) + "|" + c.source + "|"
                    + c.name + "|" + c.known()).close('}');
        }
        String[] typed = {"  a\u0001b\t\tc  ", "0123456789012345678901234567890123456789XYZ", "0123456789012345678901234567890123456789 ",
            "012345678901234567890123456789012345678 9", "\u0000\u007f", "Mon  scooter\n2"};
        for (String t : typed) out.open('{').key("text").str(t).key("expect").str(NaveeModels.exact(t) + "|" + NaveeModels.fold(t) + "|"
                + NaveeModels.typed(t) + "|" + NaveeModels.Choice.typedName(t).source + "|" + NaveeModels.Choice.typedName(t).name + "|"
                + NaveeModels.Choice.typedName(t).known()).close('}');
        out.close(']');
        out.key("series").open('[');
        for (NaveeModels.Series s : NaveeModels.SERIES) out.str(s.name + "|" + s.about + "|" + String.join(",", s.models));
        out.close(']');
        out.close('}');
    }

    private static void simulator(ParityExport.Json out) {
        out.key("simulator").open('[');
        for (SimulatorModels.Entry e : SimulatorModels.entries()) {
            DeviceDescriptor d = e.descriptor();
            boolean[] facts = SimulatorModels.facts(d);
            out.str(e.pid + "|" + e.region + "|" + e.name + "|" + e.label() + "|" + SimulatorModels.shortLabel(e) + "|" + facts[0] + "," + facts[1] + ","
                    + facts[2] + "|" + ints(SimulatorModels.driveModes(d)));
        }
        out.close(']');
        out.key("simulatorFind").open('[');
        for (String pid : new String[] {null, "", "2547", "24182", "25462", "39991", "11111"})
            for (String region : new String[] {null, "US", "DE", "ES", "JP", "XX"}) {
                SimulatorModels.Entry e = SimulatorModels.find(pid, region);
                out.str(pid + "|" + region + "|" + e.label());
            }
        out.close(']');
    }

    private static void settingsRows(ParityExport.Json out) {
        out.key("settingsRows").open('[');
        out.str("const," + SettingsRows.MIN_HEIGHT_DP + "," + SettingsRows.PAD_DP + "," + SettingsRows.VALUE_MAX_DP + "," + SettingsRows.VALUE_GAP_DP + ","
                + SettingsRows.CHEVRON_DP);
        for (int before : new int[] {-1, 0, 2, 5, 6, 9}) for (int count : new int[] {-3, 0, 5, 6})
            out.str("language," + before + "," + count + "," + SettingsRows.languageIndex(before, count));
        float[] values = {-10f, 0f, 10f, 23f, 140f, 300.5f};
        for (float a : values) for (float b : values) {
            out.str("room," + a + "," + b + "," + SettingsRows.valueRoom(300f, a, 10f, b) + "," + SettingsRows.valueRoom(a, b, -1f, 23f));
            out.str("beside," + a + "," + b + "," + SettingsRows.valueBeside(a, b));
        }
        for (String key : new String[] {null, "theme", "units", "temperature_unit", "stats_density", HomeStyle.KEY, "text_scale", "language", "haptics", ""})
            out.str("change," + key + "," + SettingsChange.of(key));
        out.close(']');
    }

    /** settingsByteIsAcceleration as BleController.feed sets it before each 0x70, and what the reading then shows. */
    private static void acceleration(ParityExport.Json out) {
        out.key("acceleration").open('[');
        String[] pids = {"", "2538", "25382", "2545", "25451", "2566", "2584", "2619", "2620", "26202", "2646", "2345", "2714", "2509", "24182", "24181",
            "25462", "2547", "9999", "2416"};
        for (String pid : pids) for (String serial : new String[] {"", serial("2538", "US")}) {
            DeviceDescriptor d = DeviceDescriptor.of(serial, pid, pid.isEmpty() ? 0 : 1, null, false, DeviceDescriptor.Transport.STANDARD, 0);
            boolean flag = ModelRegistry.settingsByteIsAcceleration(d);
            StringBuilder shown = new StringBuilder();
            for (int mode : new int[] {2, 3, 5, 11}) {
                Telemetry t = new Telemetry();
                t.settingsByteIsAcceleration(flag);
                byte[] data = statusData(1);
                data[2] = (byte) mode;
                t.accept(0x70, data, 100);
                String drive = "-", raw = "-";
                for (Telemetry.Metric m : t.metrics()) {
                    if (m.key.equals("driving_mode")) drive = String.valueOf(m.value);
                    if (m.key.equals("settings_mode_raw")) raw = String.valueOf(m.value);
                }
                shown.append(mode).append('=').append(drive).append('/').append(raw).append(';');
            }
            out.open('{').key("serial").str(serial).key("pid").str(pid).key("expect").str(flag + "|" + shown).close('}');
        }
        out.close(']');
    }

    private static byte[] notification(int cmd, byte[] data) {
        byte[] result = new byte[data.length + 8];
        result[0] = 0x55;
        result[1] = (byte) 0xaa;
        result[3] = (byte) cmd;
        result[4] = (byte) data.length;
        System.arraycopy(data, 0, result, 5, data.length);
        int sum = 0;
        for (int i = 0; i < result.length - 3; i++) sum += result[i] & 255;
        result[result.length - 3] = (byte) sum;
        result[result.length - 2] = (byte) 0xfe;
        result[result.length - 1] = (byte) 0xfd;
        return result;
    }
}
