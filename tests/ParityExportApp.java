package com.jjricks.volt;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/**
 * The iPhone app shell's golden cases (ios/README.md, "Parity kit"): ios/Parity/app-v1.json, replayed by
 * ios/VoltKit/Tests/VoltKitTests/AppParityTests.swift. Registered in ParityExport.main's files map, so tests/run.sh
 * checks it and tests/parity-export.sh rewrites it like the others.
 *
 * Covers the logic the app shell ports: a scooter's model name (ModelRegistry.modelName, for the scooter list) and its
 * drive-mode names (ModelRegistry.driveModeLabelProduct, for the dashboard), whether
 * typed text is an owner key (KeyRoute.ofIdentityInput's TYPED shape, for Add a scooter), and the charging rule
 * (ScooterPowerState.charging, for the dashboard).
 */
final class ParityExportApp {
    private ParityExportApp() { }

    static String app() {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportApp.java")
                .key("covers").str("ModelRegistry.modelName and driveModeLabelProduct, KeyRoute.ofIdentityInput (typed owner keys) and ScooterPowerState.charging");

        out.key("modelNames").open('[');
        List<String> pids = new ArrayList<String>(Arrays.asList("", "2538", "25382", "25381", "2547", "9999", "12345", "65535",
                "2435", "24352", "27361", "27391", "27681", "2213", "2808", "65536", "0", "02538", "23452x"));
        // Every model ID Volt names, plus the neighbours of a few (a prefix match must not borrow a name).
        for (String pid : new String[] {"22131", "23452", "25462", "24182", "25852", "24162", "26202", "26192", "25472", "27452",
                "25431", "25432", "26572", "26582", "24492", "25292", "24432", "25092", "25093", "24012", "24412", "25172", "24022",
                "24032", "25452", "25463", "24422", "25182", "25192", "25362", "26142", "23221", "23222", "23341", "23342", "23263",
                "23141", "23142", "23271", "23272", "24362", "23281", "23282", "24372", "26232", "23291", "23292", "24382", "23261",
                "23262", "24172", "24222", "26342", "25732", "26112", "26122", "26432", "23531", "25042", "25052", "25062",
                "22132", "23453", "25464", "2346", "2546"}) pids.add(pid);
        String[] serials = {"", "N25380000US123456", "N23452000EU123456", "N25460000IT123456", "X9999ABCDEFGHIJKL", "bad"};
        for (String serial : serials) {
            for (String pid : pids) {
                for (DeviceDescriptor.Transport transport : new DeviceDescriptor.Transport[] {DeviceDescriptor.Transport.STANDARD,
                        DeviceDescriptor.Transport.EXO}) {
                    if (transport != DeviceDescriptor.Transport.STANDARD && !(serial.isEmpty() && (pid.equals("2538") || pid.equals("25382")))) continue;
                    DeviceDescriptor d = DeviceDescriptor.of(serial, pid, pid.isEmpty() ? 0 : 1, null, false, transport, 0);
                    out.open('{').key("serial").str(serial).key("advertisedPid").str(pid).key("transport").str(transport.name())
                            .key("expect").str(ModelRegistry.modelName(d))
                            .key("driveModeProduct").num(ModelRegistry.driveModeLabelProduct(d)).close('}');
                }
            }
        }
        out.close(']');

        out.key("typedKeys").open('[');
        String[] typed = {"860012345678", "86 00 12 34 56 78", "86:00:12:34:56:78", "86-00-12-34-56-78", "abcdef012345",
                "ABCDEF012345", "aBcDeF012345", " 860012345678 ", "860012345678\n", "\t86 0012 345678\r\n", "86001234567",
                "8600123456789", "86001234567g", "86_00_12_34_56_78", "86.00.12.34.56.78", "0x8600123456", "", "   ",
                "86 00 12 34 56 7", "86::00::12::34::56::78", "8600 1234 5678 ", " 860012345678", "８６0012345678",
                "860012345678 860012345678", "xyz", "FFFFFFFFFFFF", "000000000000"};
        for (String input : typed) {
            out.open('{').key("input").str(input).key("expect").bool(KeyRoute.TYPED.equals(KeyRoute.ofIdentityInput(input))).close('}');
        }
        out.close(']');

        out.key("charging").open('[');
        Double[] states = {null, 0d, 1d, 2d, 255d};
        Double[] currents = {null, 0d, 0.1, 0.19, 0.2, -0.2, -0.199, 2.16, -2.16, -10.09};
        long[] ages = {-1, 0, 3500, CapabilityResolver.STATUS_MAX_AGE_MS, CapabilityResolver.STATUS_MAX_AGE_MS + 1};
        for (Double state : states) {
            for (long stateAge : ages) {
                for (Double current : currents) {
                    for (long currentAge : new long[] {-1, 0, CapabilityResolver.STATUS_MAX_AGE_MS + 1}) {
                        out.open('{');
                        if (state == null) out.key("state").nul(); else out.key("state").dbl(state);
                        out.key("stateAgeMs").num(stateAge);
                        if (current == null) out.key("current").nul(); else out.key("current").dbl(current);
                        out.key("currentAgeMs").num(currentAge)
                                .key("expect").bool(ScooterPowerState.charging(state, stateAge, current, currentAge)).close('}');
                    }
                }
            }
        }
        out.close(']');
        // The iPhone simulator's made-up serial (SimulatedScooter.defaultSerial): a UT5 MAX in the official app's USA bucket.
        String simulated = "N2538000US0000001";
        DeviceDescriptor sim = DeviceDescriptor.of(simulated, "25382", 1, null, false, DeviceDescriptor.Transport.STANDARD, 0);
        out.key("simulator").open('{').key("serial").str(simulated).key("expect").open('{').key("region").str(sim.region)
                .key("sku").str(sim.sku()).key("ut5Max").bool(ModelRegistry.ut5Max(sim))
                .key("officialSpeedRegion").bool(ModelRegistry.officialSpeedRegion(sim)).close('}').close('}');
        out.close('}');
        return out.toString();
    }
}
