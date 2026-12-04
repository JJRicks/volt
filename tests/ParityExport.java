package com.jjricks.volt;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Random;

/**
 * The iPhone parity kit's Java side (ios/README.md): writes golden cases from Volt's own Java code to versioned JSON in
 * ios/Parity, which the Swift tests (ios/VoltKit/Tests) replay byte for byte. The inputs are this repository's own test
 * fixtures and vectors (ProtocolTest's frames, TelemetryTest's battery fixture, the identity used in ProtocolTest) and
 * seeded random payloads; every expected value is whatever Volt's Java computes for them now.
 *
 * Run as: ParityExport --check ios/Parity   (tests/run.sh; fails when the committed files differ from the Java output)
 *         ParityExport --write ios/Parity   (tests/parity-export.sh; after a deliberate change to the ported logic)
 *
 * Numbers are written as the 16 hex digits of their IEEE 754 bits, so the comparison is exact on both sides.
 */
public final class ParityExport {
    static final int VERSION = 1;
    /** The owner identity ProtocolTest uses; the parity kit takes no other key material. */
    static final String TEST_IDENTITY = "860012345678";

    public static void main(String[] args) throws Exception {
        if (args.length != 2 || !(args[0].equals("--check") || args[0].equals("--write"))) {
            System.err.println("Usage: ParityExport --check|--write <ios/Parity folder>");
            System.exit(2);
        }
        Path folder = Paths.get(args[1]);
        Map<String, String> files = exports(folder.toAbsolutePath().getParent().getParent());
        int cases = 0;
        if (args[0].equals("--check")) { ParityExportRideExport.selfTest(); ParityExportRideHistory.selfTest(); } // the tolerant checks' own proof
        List<String> stale = new ArrayList<String>();
        for (Map.Entry<String, String> file : files.entrySet()) {
            Path path = folder.resolve(file.getKey());
            byte[] wanted = file.getValue().getBytes(StandardCharsets.UTF_8);
            cases += count(file.getValue());
            if (args[0].equals("--write")) {
                Files.createDirectories(folder);
                Files.write(path, wanted);
            } else if (!Files.exists(path) || !matches(file.getKey(), Files.readAllBytes(path), wanted)) {
                stale.add(file.getKey());
                if (Files.exists(path)) firstDifference(file.getKey(), new String(Files.readAllBytes(path), StandardCharsets.UTF_8), file.getValue());
            }
        }
        if (!stale.isEmpty()) {
            System.err.println("The iPhone parity cases in " + folder + " no longer match Volt's Java output: " + stale);
            System.err.println("If the Java change is deliberate, run: bash tests/parity-export.sh, port the change to ios/VoltKit,");
            System.err.println("and commit both (ios/README.md, \"Parity kit\").");
            System.exit(1);
        }
        System.out.println("iPhone parity cases " + (args[0].equals("--write") ? "written" : "match Volt's Java output")
                + ": " + cases + " cases in " + files.size() + " files");
    }

    /**
     * Every file tests/parity-exports.tsv lists, in its order: each from its exporter's static method, called with the
     * repository root when it takes one. A list, one line per file, so exporters added in parallel don't collide here.
     */
    static Map<String, String> exports(Path repo) throws Exception {
        Map<String, String> files = new LinkedHashMap<String, String>();
        for (String line : Files.readAllLines(repo.resolve("tests/parity-exports.tsv"), StandardCharsets.UTF_8)) {
            if (line.isEmpty() || line.startsWith("#")) continue;
            String[] cells = line.split("\t");
            String target = cells[1];
            Class<?> type = Class.forName("com.jjricks.volt." + target.substring(0, target.lastIndexOf('.')));
            String name = target.substring(target.lastIndexOf('.') + 1);
            Method method;
            Object[] arguments;
            try {
                method = type.getDeclaredMethod(name, Path.class);
                arguments = new Object[] {repo};
            } catch (NoSuchMethodException none) {
                method = type.getDeclaredMethod(name);
                arguments = new Object[0];
            }
            method.setAccessible(true);
            try {
                files.put(cells[0] + "-v" + VERSION + ".json", (String) method.invoke(null, arguments));
            } catch (java.lang.reflect.InvocationTargetException failure) {
                Throwable cause = failure.getCause();
                if (cause instanceof Exception) throw (Exception) cause;
                throw (Error) cause;
            }
        }
        return files;
    }

    /**
     * Files whose cases include values that went through Math.exp, log, log10, tan or pow (the live range, chart scales, map boxes). The JDK
     * computes those on each platform's own math library, so the last bits differ between this Mac and the CI's Linux:
     * there, a finite number (the hex of its bits; in the charging file its Double.toString text) may differ from the committed one by 1e-9 relative. A non-finite number
     * (NaN, an infinity) must have the same bits, and everything else must be byte for byte the same. The Swift tests hold those values to the same tolerance and every other value exactly.
     */
    private static final java.util.Set<String> TOLERANT = new java.util.HashSet<String>(Arrays.asList("rides-v" + VERSION + ".json", "charging-v" + VERSION + ".json",
            "ride-export-v" + VERSION + ".json", "ride-history-v" + VERSION + ".json",
            // The Just back card's map box (JustBackBasemap.box: Math.log and Math.tan).
            "route-map-v" + VERSION + ".json"));
    private static final java.util.regex.Pattern NUMBER = java.util.regex.Pattern.compile("\"([0-9a-f]{16})\"");

    private static boolean matches(String name, byte[] committed, byte[] wanted) {
        if (Arrays.equals(committed, wanted)) return true;
        // The charge recorder's compressed journals come from the JDK's zlib, which the CI's may build differently.
        if (name.startsWith("charge-recorder-")) return ParityExportChargeRecorder.matches(committed, wanted);
        // So are the saved ride summaries' previews: compared after inflating, every other byte exactly.
        if (name.startsWith("rides-summary-")) return ParityExportRideSummary.matches(committed, wanted);
        if (!TOLERANT.contains(name)) return false;
        // The charging file writes numbers as Double.toString text (frames as CSV lines), so it is compared token by token.
        if (name.startsWith("charging-")) return ParityExportCharging.matches(name, committed, wanted);
        if (name.startsWith("ride-export-")) return ParityExportRideExport.matches(committed, wanted);
        if (name.startsWith("ride-history-")) return ParityExportRideHistory.matches(committed, wanted);
        String a = new String(committed, StandardCharsets.UTF_8), b = new String(wanted, StandardCharsets.UTF_8);
        java.util.regex.Matcher x = NUMBER.matcher(a), y = NUMBER.matcher(b);
        int ax = 0, by = 0;
        while (true) {
            boolean fx = x.find(), fy = y.find();
            if (fx != fy) return false;
            if (!fx) return a.substring(ax).equals(b.substring(by));
            if (!a.substring(ax, x.start()).equals(b.substring(by, y.start()))) return false;
            double u = Double.longBitsToDouble(Long.parseUnsignedLong(x.group(1), 16)), v = Double.longBitsToDouble(Long.parseUnsignedLong(y.group(1), 16));
            // Equal bits, or two finite values within 1e-9 relative; a non-finite value (NaN, an infinity) only matches its own bits.
            boolean same = x.group(1).equals(y.group(1))
                    || Double.isFinite(u) && Double.isFinite(v) && Math.abs(u - v) <= 1e-9 * Math.max(Math.abs(u), Math.abs(v));
            if (!same) return false;
            ax = x.end(); by = y.end();
        }
    }

    /** Names the first line where a committed file and the Java output part, to show which cases moved. */
    private static void firstDifference(String name, String committed, String wanted) {
        String[] a = committed.split("\n", -1), b = wanted.split("\n", -1);
        for (int i = 0; i < Math.max(a.length, b.length); i++) {
            String x = i < a.length ? a[i] : "", y = i < b.length ? b[i] : "";
            if (x.equals(y)) continue;
            int at = 0;
            while (at < Math.min(x.length(), y.length()) && x.charAt(at) == y.charAt(at)) at++;
            int from = Math.max(0, at - 200);
            System.err.println(name + " line " + (i + 1) + ", column " + (at + 1) + ":\n  committed: ..." + x.substring(from, Math.min(x.length(), at + 120))
                    + "\n  Java now:  ..." + y.substring(from, Math.min(y.length(), at + 120)));
            return;
        }
    }

    /** Cases: one per object that carries an "expect" (or "changed") field. */
    private static int count(String json) {
        int n = 0;
        for (int i = json.indexOf("\"expect\""); i >= 0; i = json.indexOf("\"expect\"", i + 1)) n++;
        for (int i = json.indexOf("\"changed\""); i >= 0; i = json.indexOf("\"changed\"", i + 1)) n++;
        return n;
    }

    // ---------------------------------------------------------------- frames, crypto and the stream decoder

    private static String frames() throws Exception {
        Json out = new Json();
        out.open('{');
        header(out, "Protocol.java: outbound frames, the owner check's challenge replies, inbound parsing and the stream decoder");

        out.key("outbound").open('[');
        int[] reads = {0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0x79, 0x7a, 0x7b};
        for (int cmd : reads) {
            out.open('{').key("kind").str("frame").key("cmd").num(cmd).key("payload").str("")
                    .key("expect").str(Protocol.hex(Protocol.frame(cmd, null))).close('}');
        }
        for (int value : new int[] {0, 1}) {
            out.open('{').key("kind").str("frame").key("cmd").num(0x51).key("payload").str(hex(new byte[] {(byte) value}))
                    .key("expect").str(Protocol.hex(Protocol.frame(0x51, new byte[] {(byte) value}))).close('}');
        }
        for (String identity : new String[] {TEST_IDENTITY, "000000000000"}) {
            for (int key = 0; key < Protocol.KEY_COUNT; key++) {
                for (int role = 0; role <= 1; role++) {
                    for (boolean encrypted : new boolean[] {false, true}) {
                        out.open('{').key("kind").str("auth").key("identity").str(identity).key("keyIndex").num(key)
                                .key("role").num(role).key("encrypted").bool(encrypted)
                                .key("expect").str(Protocol.hex(Protocol.auth(Protocol.fromHex(identity), key, role, encrypted)))
                                .close('}');
                    }
                }
            }
        }
        out.close(']');

        // Frames Protocol.frame refuses. The Swift port refuses at least these (it builds fewer kinds).
        out.key("refused").open('[');
        for (int cmd : new int[] {0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0x79, 0x7a, 0x7b}) refused(out, "frame", cmd, new byte[] {0});
        for (int cmd : new int[] {0x50, 0x59, 0x63, 0x6f, 0x77, 0x78, 0x80, 0xff}) refused(out, "frame", cmd, new byte[] {1});
        refused(out, "frame", 0x51, new byte[] {2});
        refused(out, "frame", 0x51, new byte[0]);
        refused(out, "frame", 0x51, new byte[] {1, 0});
        refused(out, "frame", 0x30, new byte[] {0, 2, 0, 0, 0, 0, 0, 0, 0});
        refused(out, "frame", 0x30, new byte[] {5, 0, 0, 0, 0, 0, 0, 0, 0});
        refused(out, "frame", 0x30, new byte[] {0, 0, 0, 0, 0, 0, 0, 0, 1});
        refused(out, "frame", 0x30, new byte[8]);
        refused(out, "frame", 0x31, new byte[15]);
        out.close(']');

        // The owner check's reply to a challenge: ProtocolTest's challenge, its typed and XOR forms, and seeded random
        // challenges (AES checked against javax.crypto, the JDK's own AES, independent of the Swift side's CommonCrypto).
        out.key("challenge").open('[');
        List<byte[]> notifications = new ArrayList<byte[]>();
        byte[] testChallenge = (byte[]) staticField("ProtocolTest", "CHALLENGE");
        notifications.add(testChallenge);
        byte[] counting = Protocol.fromHex("000102030405060708090a0b0c0d0e0f");
        for (int method : new int[] {0, 1, 2, 255}) notifications.add(notification(0x30, concat(new byte[] {0, (byte) method}, counting)));
        Random random = new Random(20261202);
        for (int i = 0; i < 24; i++) {
            int blocks = 1 + random.nextInt(3);
            byte[] challenge = new byte[16 * blocks];
            random.nextBytes(challenge);
            byte[] data = blocks == 1 && i % 3 == 0 ? concat(new byte[] {0}, challenge)
                    : concat(new byte[] {0, (byte) (1 + random.nextInt(4))}, challenge);
            if (i % 5 == 4 && blocks == 1) data = concat(new byte[] {0, 0}, challenge); // XOR
            notifications.add(notification(0x30, data));
        }
        for (byte[] packet : notifications) {
            for (int key = 0; key < Protocol.KEY_COUNT; key++) {
                out.open('{').key("notification").str(hex(packet)).key("keyIndex").num(key)
                        .key("expect").str(Protocol.hex(Protocol.challengeResponse(Protocol.parse(packet), key))).close('}');
            }
        }
        // Refused: an owner-check success without a challenge, a rejection, a short or partial-block challenge.
        byte[] authOk = (byte[]) staticField("ProtocolTest", "AUTH_OK");
        for (byte[] packet : new byte[][] {authOk, notification(0x30, new byte[] {1, 0}), notification(0x30, new byte[16]),
                notification(0x30, new byte[19]), notification(0x30, concat(new byte[] {0, 0}, new byte[32])),
                notification(0x70, concat(new byte[] {0}, counting))}) {
            boolean refused = false;
            try { Protocol.challengeResponse(Protocol.parse(packet), 1); } catch (IllegalArgumentException expected) { refused = true; }
            if (!refused) throw new AssertionError("Expected a refusal for " + hex(packet));
            out.open('{').key("notification").str(hex(packet)).key("keyIndex").num(1).key("expect").nul().close('}');
        }
        out.close(']');

        // Inbound frames, one at a time.
        out.key("parse").open('[');
        List<byte[]> packets = new ArrayList<byte[]>();
        packets.add(authOk);
        packets.add(testChallenge);
        packets.add(Protocol.fromHex("55aa00300100dbfefd")); // ProtocolTest's N65i capture: the header-free checksum
        packets.add(notification(0x70, new byte[] {0, 1, 2, 1, 0}));
        packets.add(notification(0x51, new byte[] {7}));
        packets.add(notification(0x72, concat(new byte[] {0}, batteryFixture())));
        byte[] encrypted = notification(0x30, new byte[] {0});
        encrypted[2] = 1;
        encrypted[encrypted.length - 3]++;
        packets.add(encrypted);
        packets.add(new byte[0]);
        packets.add(Protocol.fromHex("55aa00706ffefd"));
        packets.add(concat(authOk, new byte[] {0}));
        for (int index : new int[] {0, 1, 2, 4, 6, 7, 8}) {
            byte[] damaged = authOk.clone();
            damaged[index] ^= 0x20;
            packets.add(damaged);
        }
        for (int i = 0; i < 40; i++) {
            byte[] data = new byte[1 + random.nextInt(60)];
            random.nextBytes(data);
            byte[] packet = notification(0x70 + random.nextInt(0x30), data);
            if (i % 4 == 1) packet[packet.length - 3] -= 0x55;
            if (i % 7 == 3) packet[random.nextInt(packet.length)] ^= (byte) (1 + random.nextInt(255));
            packets.add(packet);
        }
        for (byte[] packet : packets) {
            out.open('{').key("packet").str(hex(packet)).key("expect");
            Protocol.Frame frame = null;
            try { frame = Protocol.parse(packet); } catch (IllegalArgumentException refused) { }
            if (frame == null) out.nul(); else frameJson(out, frame);
            out.close('}');
        }
        out.close(']');

        // The bounded stream decoder: chunks fed in order, with the decoder's state after each.
        out.key("decoder").open('[');
        List<List<byte[]>> streams = new ArrayList<List<byte[]>>();
        for (int split = 0; split <= testChallenge.length; split += 3) {
            streams.add(Arrays.asList(Arrays.copyOfRange(testChallenge, 0, split), Arrays.copyOfRange(testChallenge, split, testChallenge.length)));
        }
        List<byte[]> oneByOne = new ArrayList<byte[]>();
        for (byte b : testChallenge) oneByOne.add(new byte[] {b});
        streams.add(oneByOne);
        byte[] bad = authOk.clone();
        bad[6] ^= 1;
        streams.add(Arrays.asList(concat(testChallenge, authOk, notification(0x70, new byte[] {0, 1, 2, 0})),
                concat(new byte[] {2, 3, 0x55}, bad, Protocol.fromHex("55aa003000"), authOk),
                notification(0x90, concat(new byte[] {0}, authOk, Protocol.fromHex("fefd55aa"))),
                Protocol.fromHex("55aa0030ff"), concat(new byte[600], authOk), Arrays.copyOf(testChallenge, 12)));
        byte[] maxData = new byte[255];
        for (int i = 1; i < maxData.length; i++) maxData[i] = (byte) i;
        streams.add(Arrays.asList(notification(0x91, maxData)));
        byte[] n65i = Protocol.fromHex("55aa00300100dbfefd");
        byte[] headerless = notification(0x70, new byte[] {0, 1, 2, 1, 0, 0, 0, 0, 0, 0, 0});
        headerless[headerless.length - 3] -= 0x55;
        streams.add(Arrays.asList(concat(n65i, headerless), authOk, n65i));
        streams.add(Arrays.asList(authOk, n65i, authOk));
        for (int s = 0; s < 12; s++) {
            // Real frames mixed with noise, cut at random points.
            ByteArrayOutputStream joined = new ByteArrayOutputStream();
            for (int f = 0; f < 6; f++) {
                if (random.nextInt(3) == 0) { byte[] noise = new byte[random.nextInt(8)]; random.nextBytes(noise); joined.write(noise); }
                byte[] data = new byte[1 + random.nextInt(40)];
                random.nextBytes(data);
                data[0] = 0;
                byte[] frame = notification(0x70 + random.nextInt(0x30), data);
                if (s % 3 == 2) frame[frame.length - 3] -= 0x55;
                if (random.nextInt(5) == 0) frame[random.nextInt(frame.length)] ^= 0x10;
                joined.write(frame);
            }
            byte[] all = joined.toByteArray();
            List<byte[]> chunks = new ArrayList<byte[]>();
            for (int at = 0; at < all.length; ) {
                int size = Math.min(all.length - at, 1 + random.nextInt(30));
                chunks.add(Arrays.copyOfRange(all, at, at + size));
                at += size;
            }
            streams.add(chunks);
        }
        for (List<byte[]> chunks : streams) {
            Protocol.Decoder decoder = new Protocol.Decoder();
            out.open('[');
            for (byte[] chunk : chunks) {
                List<Protocol.Frame> frames = decoder.feed(chunk);
                out.open('{').key("chunk").str(hex(chunk)).key("expect").open('{').key("frames").open('[');
                for (Protocol.Frame frame : frames) frameJson(out, frame);
                out.close(']').key("buffered").num(decoder.bufferedBytes()).key("rejected").num(decoder.rejectedBytes())
                        .key("invalid").num(decoder.invalidFrames())
                        .key("checksum");
                if (decoder.checksum() == null) out.nul(); else out.str(decoder.checksum().name());
                out.close('}').close('}');
            }
            out.close(']');
        }
        out.close(']');
        out.close('}');
        return out.toString();
    }

    private static void refused(Json out, String kind, int cmd, byte[] payload) {
        boolean refused = false;
        try { Protocol.frame(cmd, payload); } catch (IllegalArgumentException expected) { refused = true; }
        if (!refused) throw new AssertionError("Protocol.frame accepted " + cmd + " " + hex(payload));
        out.open('{').key("kind").str(kind).key("cmd").num(cmd).key("payload").str(hex(payload)).close('}');
    }

    private static void frameJson(Json out, Protocol.Frame frame) {
        out.open('{').key("cmd").num(frame.cmd).key("flag").num(frame.flag).key("data").str(hex(frame.data))
                .key("checksum").str(frame.checksum.name()).close('}');
    }

    // ---------------------------------------------------------------- readings

    private static String readings() throws Exception {
        Json out = new Json();
        out.open('{');
        header(out, "Telemetry.java: the readings catalogue, decoded readings after each reply, and number formatting");
        Telemetry blank = new Telemetry();
        out.key("catalog").open('[');
        for (Telemetry.Metric metric : blank.metrics()) out.open('[').str(metric.group).str(metric.key).str(metric.label).close(']');
        out.close(']');

        out.key("scenarios").open('[');
        byte[] battery = batteryFixture();
        // TelemetryTest's own sequences, step for step.
        scenario(out, "rejected and missing data never fabricate readings", new Object[][] {
            {0x72, new byte[] {0}, 10L}, {0x72, response(new byte[] {0, 54}), 20L}, {0x72, new byte[] {7, 0, 99}, 30L},
            {0x72, null, 40L}, {0x72, response(new byte[] {0, (byte) 255}), 50L}, {0x72, response(new byte[] {0, 80}), 15L},
            {0x72, response(new byte[] {0, 0}), 60L}});
        byte[] voltageOnly = Arrays.copyOf(battery, 6);
        scenario(out, "battery units, endianness and signs", new Object[][] {
            {0x72, response(battery), 120L}, {0x79, response(new byte[] {1, 1}), 200L}, {0x79, response(new byte[] {0, 0}), 150L},
            {0x79, response(new byte[] {0, 0}), 250L}, {0x72, response(battery), 300L}, {0x72, response(voltageOnly), 400L},
            {0x72, response(battery), 450L}, {0x72, response(voltageOnly), 450L}, {0x72, response(new byte[] {0, 60}), 500L},
            {0x72, response(battery), 600L}});
        byte[] signed = battery.clone();
        write(signed, 6, 1800, 4, false);
        signed[11] = 7;
        List<Object[]> signSteps = new ArrayList<Object[]>();
        signSteps.add(new Object[] {0x72, response(signed), 100L});
        signSteps.add(new Object[] {0x79, response(new byte[] {1, 1}), 200L});
        for (int flag = 2; flag < 256; flag += 37) signSteps.add(new Object[] {0x79, response(new byte[] {(byte) flag, (byte) flag}), 300L + flag});
        signSteps.add(new Object[] {0x79, response(new byte[] {0, 0}), 400L});
        signSteps.add(new Object[] {0x79, response(new byte[] {0, 0}), 600L});
        signSteps.add(new Object[] {"clear"});
        signSteps.add(new Object[] {0x79, response(new byte[] {(byte) 254, (byte) 254}), 700L});
        signSteps.add(new Object[] {0x72, response(signed), 800L});
        signSteps.add(new Object[] {0x72, response(signed), 900L});
        scenario(out, "sign states", signSteps.toArray(new Object[0][]));
        byte[] ride = new byte[18];
        ride[0] = 77; ride[1] = 3;
        write(ride, 2, 253, 2, false); ride[4] = 41; write(ride, 5, 1234, 2, false); ride[7] = 52;
        write(ride, 8, 321, 2, false); write(ride, 10, 187, 2, false); write(ride, 12, 4321, 2, false);
        write(ride, 14, 123456, 4, false);
        byte[] rideZero = ride.clone();
        write(rideZero, 14, 0, 4, false);
        byte[] home = new byte[18];
        home[0] = 5; home[1] = 3; home[2] = 66; home[3] = 0; home[4] = 1; home[5] = 0; home[6] = 38; home[7] = 2;
        write(home, 8, 52000, 4, false); write(home, 12, 0x80000064L, 4, false); home[17] = 1;
        scenario(out, "ride reports v0 and v1, home report, odometer", new Object[][] {
            {0x91, response(new byte[] {90, 1, 25, 30, 5, 18, 29, 19, (byte) 220}), 10L}, {0x92, response(ride), 20L},
            {0x92, response(rideZero), 30L}, {0x92, response(ride), 40L}, {0x92, response(Arrays.copyOf(ride, 14)), 50L},
            {0x71, response(new byte[] {1, 2, 3, 4}), 60L}, {0x71, response(new byte[0]), 61L}, {0x90, response(home), 70L},
            {0x90, response(Arrays.copyOf(home, 8)), 80L}, {0x90, response(new byte[16]), 90L}, {0x90, response(home), 95L},
            {0x72, response(new byte[10]), 100L}});
        byte[] settings = new byte[43];
        for (int i = 0; i < settings.length; i++) settings[i] = (byte) (i * 7 + 1);
        settings[2] = 1; settings[7] = 0; settings[31] = 80;
        write(settings, 27, 1764633600L, 4, true);
        byte[] settingsMetric = settings.clone();
        settingsMetric[7] = 1; settingsMetric[2] = 0; settingsMetric[31] = (byte) 101;
        byte[] settingsOdd = settings.clone();
        settingsOdd[7] = 9; settingsOdd[2] = 4;
        scenario(out, "settings read offsets", new Object[][] {
            {0x70, response(settings), 200L}, {0x70, response(settingsMetric), 300L}, {0x70, response(settingsOdd), 400L},
            {0x70, response(Arrays.copyOf(settings, 8)), 500L}, {0x70, response(new byte[] {0, 11}), 600L}});
        scenario(out, "driving mode: home report wins over the settings byte", new Object[][] {
            {0x70, response(new byte[] {0, 11}), 100L}, {0x90, response(new byte[] {0, 3}), 200L},
            {0x70, response(new byte[] {0, 2}), 150L}, {0x92, response(new byte[] {50, 2}), 250L}, {0x70, response(new byte[] {0, 2}), 260L}});
        scenario(out, "driving mode: a model whose settings byte is its acceleration", new Object[][] {
            {"acceleration", Boolean.TRUE}, {0x90, response(new byte[] {0, 11}), 100L}, {0x70, response(new byte[] {0, 3}), 200L},
            {0x90, response(new byte[] {0, 2}), 300L}, {0x70, response(new byte[] {0, 3}), 400L}, {"clear"},
            {0x70, response(new byte[] {0, 3}), 500L}});
        byte[] history = new byte[17];
        write(history, 0, 15, 2, false); write(history, 2, 42, 2, false); write(history, 4, 168, 2, false); write(history, 6, 250, 2, false);
        write(history, 8, 0, 2, false); write(history, 10, 0, 2, false);
        history[16] = 1;
        byte[] historyV0 = Arrays.copyOf(history, 16);
        byte[] historyV7 = history.clone();
        historyV7[16] = 7;
        scenario(out, "firmware, serial, battery serial, history and faults", new Object[][] {
            {0x73, response("12345678".getBytes(StandardCharsets.US_ASCII)), 10L}, {0x73, response(new byte[] {1, 2, 3, 4}), 20L},
            {0x73, response(concat("0.0.0.5\u0000\u0000\u00011234ABCDabcdzzzz".getBytes(StandardCharsets.ISO_8859_1))), 21L},
            {0x74, response("UT5SERIAL123456789extra".getBytes(StandardCharsets.UTF_8)), 30L},
            {0x74, response(new byte[] {'N', '2', 0, 0}), 31L}, {0x74, response(new byte[] {0, 0}), 32L},
            {0x74, response(new byte[] {'A', 7, 'B'}), 33L}, {0x74, response(new byte[] {(byte) 0xc3, (byte) 0xa9, 'x'}), 34L},
            {0x74, response(new byte[] {(byte) 0xff, 'x'}), 35L},
            {0x75, response(new byte[] {65, 66, 67}), 40L}, {0x76, response(history), 50L}, {0x76, response(historyV0), 51L},
            {0x76, response(historyV7), 52L}, {0x76, response(new byte[8]), 53L}, {0x76, response(Arrays.copyOf(history, 7)), 60L},
            {0x7b, response(new byte[] {1, 2, (byte) 255}), 70L}, {0x7b, response(new byte[0]), 71L},
            {0x7a, response(new byte[] {1, 2, 3, 4}), 72L}, {0x30, response(new byte[] {1}), 73L}});
        List<Object[]> truncated = new ArrayList<Object[]>();
        for (int length = 0; length <= battery.length; length++) truncated.add(new Object[] {0x72, response(Arrays.copyOf(battery, length)), (long) length});
        scenario(out, "truncated battery replies", truncated.toArray(new Object[0][]));
        // Seeded random replies over every opcode the decoder reads.
        int[] commands = {0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0x79, 0x7b, 0x90, 0x91, 0x92};
        Random random = new Random(270426);
        for (int s = 0; s < 4; s++) {
            List<Object[]> steps = new ArrayList<Object[]>();
            for (int i = 0; i < 90; i++) {
                byte[] data = new byte[random.nextInt(s == 0 ? 255 : 48) + 1];
                random.nextBytes(data);
                if (random.nextInt(4) != 0) data[0] = 0;
                steps.add(new Object[] {commands[random.nextInt(commands.length)], data, (long) (i * 10 + random.nextInt(25))});
            }
            scenario(out, "seeded random replies " + (s + 1), steps.toArray(new Object[0][]));
        }
        out.close(']');

        out.key("drivingModeLabels").open('[');
        for (int pid : new int[] {2538, 25462, 23452, 22131, 0}) {
            for (double code : new double[] {0, 2, 3, 5, 11, 12, 2.5}) {
                out.open('{').key("productId").num(pid).key("code").dbl(code).key("expect").str(Telemetry.drivingModeLabel(pid, code)).close('}');
            }
        }
        out.close(']');

        out.key("formats").open('[');
        double[] values = {0, -0.0, 0.125, 0.375, 1.005, 2.5, 3.5, -2.5, 12.25, -64.59373, 52.345, 13.095, 0.05, -0.05, 1e-7, 123456.7891,
            9.995, 0.0005, 99.95, 1.45, 2.675, 1234567.125, 0.1 + 0.2, 4.35, 8.345, -0.0049};
        for (double value : values) for (int decimals = 0; decimals <= 3; decimals++) format(out, value, decimals);
        Random formats = new Random(5);
        for (int i = 0; i < 200; i++) {
            long raw = formats.nextInt(1 << 20), amps = formats.nextInt(1 << 16);
            format(out, raw / 1000.0 * ((formats.nextBoolean() ? -1 : 1) * amps / 1000.0), 1);
            format(out, raw / 1000.0, 3);
            format(out, raw / 10.0, 1);
            format(out, raw * (formats.nextInt(101)) / 10000.0, 2);
        }
        out.close(']');
        out.close('}');
        return out.toString();
    }

    private static void format(Json out, double value, int decimals) {
        out.open('{').key("value").dbl(value).key("decimals").num(decimals).key("expect").str(Telemetry.format(value, decimals)).close('}');
    }

    /** Steps: {cmd, dataWithStatus or null, ms}, {"clear"} or {"acceleration", Boolean}. */
    private static void scenario(Json out, String name, Object[][] steps) {
        Telemetry model = new Telemetry();
        Map<String, String> before = snapshot(model);
        out.open('{').key("name").str(name).key("steps").open('[');
        for (Object[] step : steps) {
            out.open('{');
            if (step[0] instanceof String && step[0].equals("clear")) {
                model.clear();
                out.key("op").str("clear");
            } else if (step[0] instanceof String && step[0].equals("acceleration")) {
                model.settingsByteIsAcceleration((Boolean) step[1]);
                out.key("op").str("acceleration").key("value").bool((Boolean) step[1]);
            } else {
                int cmd = (Integer) step[0];
                byte[] data = (byte[]) step[1];
                long ms = (Long) step[2];
                model.accept(cmd, data, ms);
                out.key("op").str("accept").key("cmd").num(cmd).key("data");
                if (data == null) out.nul(); else out.str(hex(data));
                out.key("ms").num(ms);
            }
            Map<String, String> after = snapshot(model);
            out.key("changed").open('{');
            for (Telemetry.Metric metric : model.metrics()) {
                if (after.get(metric.key).equals(before.get(metric.key))) continue;
                out.key(metric.key);
                metricJson(out, metric);
            }
            out.close('}');
            before = after;
            out.close('}');
        }
        out.close(']');
        out.key("final").open('{');
        for (Telemetry.Metric metric : model.metrics()) {
            if (metric.value == null && metric.updatedMs == -1) continue;
            out.key(metric.key);
            metricJson(out, metric);
        }
        out.close('}');
        out.key("statuses").open('{');
        for (Map.Entry<Integer, Integer> status : model.statuses().entrySet()) out.key(String.format(Locale.ROOT, "%02x", status.getKey())).num(status.getValue());
        out.close('}');
        out.key("odometerBits").num(model.odometerBits()).key("odometerExtended").bool(model.odometerExtended());
        out.close('}');
    }

    private static Map<String, String> snapshot(Telemetry model) {
        Map<String, String> result = new LinkedHashMap<String, String>();
        for (Telemetry.Metric metric : model.metrics()) {
            Json one = new Json();
            metricJson(one, metric);
            result.put(metric.key, one.toString());
        }
        return result;
    }

    /** [value or null, number bits or null, source opcode, updated ms]. */
    private static void metricJson(Json out, Telemetry.Metric metric) {
        out.open('[');
        if (metric.value == null) out.nul(); else out.str(metric.value);
        if (metric.numericValue == null) out.nul(); else out.dbl(metric.numericValue);
        out.num(metric.sourceCmd).num(metric.updatedMs);
        out.close(']');
    }

    // ---------------------------------------------------------------- models

    private static String models() throws Exception {
        Json out = new Json();
        out.open('{');
        header(out, "AdvertisedIdentity.java and ModelRegistry.resolve: the advertised Model ID and the model layer");
        // iOS hands an app the manufacturer data (the type-0xFF AD structure's bytes), never the raw scan record, so each
        // case wraps its manufacturer data in a scan record for the Java parser.
        out.key("advertised").open('[');
        List<byte[]> manufacturer = new ArrayList<byte[]>();
        manufacturer.add(new byte[] {1, (byte) 0xea, 0x09, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66}); // 2538
        manufacturer.add(new byte[] {2, 0x76, 0x63}); // 25462
        manufacturer.add(new byte[] {5, 0x21, 0x6c}); // 27681 with marker 5: Exo
        manufacturer.add(new byte[] {4, 0x21, 0x6c});
        manufacturer.add(new byte[] {0, (byte) 0xe1, 0x6a}); // 27361
        manufacturer.add(new byte[] {0, (byte) 0xff, 0x6a}); // 27391
        manufacturer.add(new byte[] {0, (byte) 0xff, (byte) 0xff});
        manufacturer.add(new byte[] {0, 0, 0});
        Random random = new Random(2538);
        for (int i = 0; i < 20; i++) {
            byte[] m = new byte[3 + random.nextInt(8)];
            random.nextBytes(m);
            manufacturer.add(m);
        }
        for (byte[] m : manufacturer) {
            byte[] record = concat(new byte[] {2, 1, 6, (byte) (m.length + 1), (byte) 0xff}, m);
            AdvertisedIdentity.Result result = AdvertisedIdentity.parse(record);
            out.open('{').key("manufacturerData").str(hex(m)).key("expect").open('{').key("pid").str(result.pid)
                    .key("marker").num(result.marker).key("transport").str(result.hint.name()).close('}').close('}');
        }
        out.close(']');

        out.key("layers").open('[');
        List<String> pids = new ArrayList<String>(Arrays.asList("", "2538", "25381", "2547", "25462", "23452", "22131", "2619", "2435",
                "27361", "27391", "27681", "9999", "12345", "65535", "2700", "2213", "2808"));
        String[] serials = {"", "N25380000US123456", "N23452000EU123456", "N25460000IT123456", "X9999ABCDEFGHIJKL", "bad", "N2538", "N22131000US12345"};
        for (String serial : serials) {
            for (String pid : pids) {
                for (DeviceDescriptor.Transport transport : new DeviceDescriptor.Transport[] {DeviceDescriptor.Transport.STANDARD, DeviceDescriptor.Transport.EXO,
                        DeviceDescriptor.Transport.LD_EBIKE}) {
                    if (transport != DeviceDescriptor.Transport.STANDARD && !(serial.isEmpty() && (pid.equals("2538") || pid.isEmpty()))) continue;
                    DeviceDescriptor d = DeviceDescriptor.of(serial, pid, pid.isEmpty() ? 0 : 1, null, false, transport, 0);
                    ModelRegistry.Resolution r = ModelRegistry.resolve(d);
                    out.open('{').key("serial").str(serial).key("advertisedPid").str(pid).key("transport").str(transport.name())
                            .key("expect").open('{').key("layer").str(r.layer.name()).key("prefix").str(r.matchedPrefix)
                            .key("conflict").bool(r.conflict).close('}').close('}');
                }
            }
        }
        out.close(']');
        out.close('}');
        return out.toString();
    }

    // ---------------------------------------------------------------- helpers

    private static void header(Json out, String covers) {
        out.key("format").str("volt-parity").key("version").num(VERSION).key("generator").str("tests/ParityExport.java")
                .key("covers").str(covers);
    }

    private static byte[] batteryFixture() throws Exception {
        Method method = Class.forName("com.jjricks.volt.TelemetryTest").getDeclaredMethod("batteryFixture");
        method.setAccessible(true);
        return (byte[]) method.invoke(null);
    }

    private static Object staticField(String testClass, String name) throws Exception {
        Field field = Class.forName("com.jjricks.volt." + testClass).getDeclaredField(name);
        field.setAccessible(true);
        return ((byte[]) field.get(null)).clone();
    }

    private static byte[] response(byte[] payload) {
        byte[] data = new byte[payload.length + 1];
        System.arraycopy(payload, 0, data, 1, payload.length);
        return data;
    }

    private static void write(byte[] data, int offset, long value, int length, boolean bigEndian) {
        for (int i = 0; i < length; i++) {
            int index = bigEndian ? offset + length - 1 - i : offset + i;
            data[index] = (byte) (value >>> (8 * i));
        }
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

    private static byte[] concat(byte[]... parts) {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        for (byte[] part : parts) out.write(part, 0, part.length);
        return out.toByteArray();
    }

    private static String hex(byte[] data) { return Protocol.hex(data); }

    /** A small deterministic JSON writer: one value per line inside arrays and objects, no trailing spaces. */
    static final class Json {
        private final StringBuilder text = new StringBuilder();
        private final List<int[]> stack = new ArrayList<int[]>(); // {kind, count}; kind '{' or '['
        private boolean afterKey;

        Json open(char kind) { value(); text.append(kind); stack.add(new int[] {kind, 0}); return this; }
        Json close(char kind) {
            int[] top = stack.remove(stack.size() - 1);
            if (top[0] != (kind == '}' ? '{' : '[')) throw new IllegalStateException("Unbalanced JSON");
            if (top[1] > 0 && stack.size() < 2) newline(stack.size());
            text.append(kind);
            if (stack.isEmpty()) text.append('\n');
            return this;
        }
        Json key(String key) { value(); quote(key); text.append(':'); afterKey = true; return this; }
        Json str(String value) { value(); quote(value); return this; }
        Json num(long value) { value(); text.append(value); return this; }
        // A NaN is written as Java's one NaN (Double.doubleToLongBits): the sign of a NaN made by arithmetic (Infinity * 0,
        // Infinity - Infinity) is the CPU's (x86 sets it, ARM doesn't), and a golden file must not depend on where it was made.
        Json dbl(double value) { value(); quote(String.format(Locale.ROOT, "%016x", Double.doubleToLongBits(value))); return this; }
        Json bool(boolean value) { value(); text.append(value); return this; }
        Json nul() { value(); text.append("null"); return this; }

        private void value() {
            if (afterKey) { afterKey = false; return; }
            if (stack.isEmpty()) return;
            int[] top = stack.get(stack.size() - 1);
            if (top[1]++ > 0) text.append(',');
            if (stack.size() <= 2) newline(stack.size());
        }
        private void newline(int depth) {
            text.append('\n');
            for (int i = 0; i < depth; i++) text.append("  ");
        }
        private void quote(String value) {
            text.append('"');
            for (int i = 0; i < value.length(); i++) {
                char c = value.charAt(i);
                if (c == '"' || c == '\\') text.append('\\').append(c);
                else if (c == '\n') text.append("\\n");
                else if (c < 0x20 || c > 0x7e) text.append(String.format(Locale.ROOT, "\\u%04x", (int) c));
                else text.append(c);
            }
            text.append('"');
        }
        @Override public String toString() { return text.toString(); }
    }
}
