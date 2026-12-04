package com.jjricks.volt;

import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Random;

/**
 * The Security page's golden cases (ios/README.md, "Parity kit"): ios/Parity/security-v1.json, replayed by
 * ios/VoltKit/Tests/VoltKitTests/SecurityParityTests.swift. Listed in tests/parity-exports.tsv.
 *
 * The write gate for the Security page's kinds (MutationGate.check with PIN_READ, PIN_SET, PIN_ENABLE, BOND, PROXIMITY and
 * RELEASE, CapabilityResolver.decideRelease) on the controls exporter's scenario models, statuses and runtimes; and the
 * frames they send, byte for byte (ScooterCommands.setPin over a spread of four-digit PINs and every refusal, enablePin,
 * setProximity with each precondition, readPin, Protocol.ownerRelease), with MutationGate.mayTransmit for each. Synthetic
 * PINs only.
 */
final class ParityExportSecurity {
    private ParityExportSecurity() { }

    private static final Map<String, Integer> STRINGS = new LinkedHashMap<String, Integer>();

    private static int idx(String s) {
        Integer i = STRINGS.get(s);
        if (i == null) { i = STRINGS.size(); STRINGS.put(s, i); }
        return i;
    }

    @SuppressWarnings("unchecked")
    private static <T> T call(String name, Class<?>[] types, Object... args) throws Exception {
        Method m = ParityExportControls.class.getDeclaredMethod(name, types);
        m.setAccessible(true);
        return (T) m.invoke(null, args);
    }

    static String build() throws Exception {
        STRINGS.clear();
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportSecurity.java")
                .key("covers").str("MutationGate's PIN_READ, PIN_SET, PIN_ENABLE, BOND, PROXIMITY and RELEASE kinds, CapabilityResolver.decideRelease, "
                        + "ScooterCommands.readPin, setPin, enablePin, setProximity, Protocol.ownerRelease, MutationGate.mayTransmit");
        gate(out);
        frames(out);
        out.key("strings").open('[');
        for (String s : STRINGS.keySet()) out.str(s);
        out.close(']');
        out.close('}');
        return out.toString();
    }

    /** One request per entry: kind, feature key given, value, origin. */
    private static final Object[][] REQUESTS = {
        {MutationGate.Kind.PIN_READ, "pin", 0, MutationGate.Origin.USER},
        {MutationGate.Kind.PIN_SET, "pin", 1, MutationGate.Origin.USER},
        {MutationGate.Kind.PIN_ENABLE, "pin", 1, MutationGate.Origin.USER},
        {MutationGate.Kind.PIN_ENABLE, "pin", 0, MutationGate.Origin.USER},
        {MutationGate.Kind.BOND, "proximity_key", 1, MutationGate.Origin.USER},
        {MutationGate.Kind.PROXIMITY, "proximity_key", 1, MutationGate.Origin.USER},
        {MutationGate.Kind.PROXIMITY, "proximity_key", 0, MutationGate.Origin.USER},
        {MutationGate.Kind.RELEASE, OwnerRelease.KEY, 1, MutationGate.Origin.USER},
        {MutationGate.Kind.RELEASE, OwnerRelease.KEY, 0, MutationGate.Origin.USER},
        {MutationGate.Kind.RELEASE, "lock", 1, MutationGate.Origin.USER},
        {MutationGate.Kind.RELEASE, OwnerRelease.KEY, 1, MutationGate.Origin.AUTOMATIC_KEEP_ON},
        {MutationGate.Kind.RELEASE, OwnerRelease.KEY, 1, MutationGate.Origin.GUIDED_TEST},
        {MutationGate.Kind.PIN_SET, "pin", 1, MutationGate.Origin.EXPERIMENTAL},
        {MutationGate.Kind.PROXIMITY, "proximity_key", 1, MutationGate.Origin.GUIDED_TEST},
        {MutationGate.Kind.SET, "pin", 1, MutationGate.Origin.USER},
        {MutationGate.Kind.SET, "proximity_key", 1, MutationGate.Origin.USER},
        {MutationGate.Kind.SET, "proximity_key", 0, MutationGate.Origin.USER},
    };

    /** Every request on the scenario models, each status and each runtime (ParityExportControls' own). */
    private static void gate(ParityExport.Json out) throws Exception {
        List<DeviceDescriptor> descriptors = call("descriptors", new Class<?>[0]);
        List<Integer> models = call("scenarioModels", new Class<?>[] {List.class}, descriptors);
        Map<String, byte[]> statuses = call("statuses", new Class<?>[0]);
        Map<String, CapabilityResolver.Runtime> runtimes = call("runtimes", new Class<?>[0]);
        out.key("requests").open('[');
        for (Object[] r : REQUESTS) out.str(((MutationGate.Kind) r[0]).name() + " " + r[1] + " " + r[2] + " " + ((MutationGate.Origin) r[3]).name());
        out.close(']');
        out.key("gate").open('[');
        for (int i : models) {
            DeviceDescriptor d = descriptors.get(i);
            for (String statusName : statuses.keySet()) {
                StatusFields s = call("status", new Class<?>[] {Map.class, String.class}, statuses, statusName);
                for (Map.Entry<String, CapabilityResolver.Runtime> rt : runtimes.entrySet()) {
                    out.open('{').key("d").num(i).key("status").str(statusName).key("runtime").str(rt.getKey()).key("expect").open('[');
                    for (Object[] r : REQUESTS) {
                        MutationGate.Request req = new MutationGate.Request((MutationGate.Kind) r[0], (String) r[1], (Integer) r[2], (MutationGate.Origin) r[3]);
                        CapabilityResolver.Decision g = MutationGate.check(req, d, s, rt.getValue());
                        out.num(idx(req.feature + ";" + g.feature + ";" + g.reason.name() + ";" + g.support.name() + ";" + g.layer.name() + ";"
                                + g.switchedOff + ";" + g.available() + ";" + g.evidence.name()));
                    }
                    CapabilityResolver.Decision release = CapabilityResolver.decideRelease(d, s, rt.getValue());
                    out.num(idx("release;" + release.reason.name() + ";" + release.support.name() + ";" + release.evidence.name() + ";"
                            + release.preconditions + ";" + release.switchedOff));
                    out.close(']').close('}');
                }
            }
        }
        out.close(']');
    }

    private static void frame(ParityExport.Json out, String name, java.util.concurrent.Callable<byte[]> build) {
        out.open('{').key("name").str(name);
        try {
            byte[] bytes = build.call();
            out.key("bytes").str(Protocol.hex(bytes)).key("mayTransmitUnadmitted").bool(MutationGate.mayTransmit(bytes, null))
                    .key("mayTransmitAdmitted").bool(MutationGate.mayTransmit(bytes, bytes));
        } catch (Exception refused) {
            out.key("refused").str(String.valueOf(refused.getMessage()));
        }
        out.close('}');
    }

    private static ScooterCommands.PinState pin(int status, int enabled, int digit) throws Exception {
        byte[] data = status != 0 ? new byte[] {(byte) status} : new byte[] {0, (byte) enabled, (byte) digit, 2, 3, 4};
        byte[] packet = call("notification", new Class<?>[] {int.class, byte[].class}, 0x7a, data);
        return ScooterCommands.parsePin(Protocol.parse(packet), true);
    }

    private static void frames(ParityExport.Json out) throws Exception {
        out.key("frames").open('[');
        // setPin: every PIN with the same digit four times, every first digit, a seeded spread, and the refusals.
        List<String> pins = new ArrayList<String>();
        for (int i = 0; i < 10; i++) { pins.add("" + i + i + i + i); pins.add(i + "000"); pins.add("000" + i); pins.add("12" + i + "4"); }
        for (String p : new String[] {"4821", "5050", "7319", "1234"}) if (!pins.contains(p)) pins.add(p);
        Random random = new Random(42);
        for (int i = 0; i < 300; i++) pins.add(String.format(java.util.Locale.ROOT, "%04d", random.nextInt(10000)));
        for (String bad : new String[] {"", "123", "12345", "12a4", "12 4", "-123", "+123", "١٢٣٤", "１２３４", "1.23"})
            pins.add(bad);
        for (String p : pins) {
            for (boolean owner : new boolean[] {true, false}) {
                if (!owner && !p.equals("1234")) continue;
                frame(out, "setPin " + p + " " + owner, () -> ScooterCommands.setPin(p, owner));
            }
        }
        frame(out, "setPin null true", () -> ScooterCommands.setPin(null, true));
        for (boolean enabled : new boolean[] {true, false})
            for (boolean owner : new boolean[] {true, false})
                for (boolean known : new boolean[] {true, false})
                    frame(out, "enablePin " + enabled + " " + owner + " " + known, () -> ScooterCommands.enablePin(enabled, owner, known));
        // setProximity: each precondition, with PIN states read from 0x7A replies (refused, off, on, on but not set).
        Object[][] states = {{"none", null}, {"refused", pin(5, 0, 1)}, {"off", pin(0, 0, 1)}, {"on", pin(0, 1, 1)}, {"onUnset", pin(0, 1, 0xff)}};
        for (boolean enabled : new boolean[] {true, false})
            for (boolean owner : new boolean[] {true, false})
                for (boolean bonded : new boolean[] {true, false})
                    for (Object[] st : states)
                        frame(out, "setProximity " + enabled + " " + owner + " " + bonded + " " + st[0],
                                () -> ScooterCommands.setProximity(enabled, owner, bonded, (ScooterCommands.PinState) st[1]));
        frame(out, "readPin true", () -> ScooterCommands.readPin(true));
        frame(out, "readPin false", () -> ScooterCommands.readPin(false));
        frame(out, "ownerRelease", Protocol::ownerRelease);
        out.close(']');
    }
}
