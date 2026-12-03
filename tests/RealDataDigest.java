package com.jjricks.volt;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStreamWriter;
import java.io.Writer;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

/**
 * The replay kit's Java side (tools/ios/replay-compare.sh): for each file in a folder of Android files, one JSON line
 * with its name, its size, whether Volt could read it, and a digest of what Volt derives from it. The iPhone's
 * volt-digest (ios/Tools/volt-digest) writes the same lines from VoltKit, and the compare script diffs the two.
 *
 * Usage: RealDataDigest charges|rides|backup <folder> <out.jsonl>
 *
 * The backup kind stages each picked file (.voltbackup, .voltrides, layout and owner files) with BackupArchive.stage in
 * a work folder (BackupTestStore), the password from VOLT_PW only, and lists counts, kinds, the settings' number by type
 * and each entry's path, size and SHA-256: never a value, a key, a serial or an address. A refusal is its verdict.
 *
 * The output must be a new file outside the input folder; every path is checked before anything is created.
 *
 * Privacy by construction: the digest never holds a file's raw contents, and no field carries coordinates, serials,
 * hardware addresses or keys. A scooter profile id, a ride's scooter id, its name and its notes appear only as a short
 * SHA-256 prefix ("h:" + 12 hex digits); nothing else in these journals identifies a scooter or a place. Every number is
 * Java's own text (Double.toString, Long.toString), and every value is a JSON string, so the compare is exact.
 *
 * Files are read one at a time. The library half of the charges digest (history line, learning snapshot) copies the one
 * file into a scratch folder beside the output ("<out>.work"), opens a ChargeSessionStore there exactly as the app does
 * (ChargeAutoRecordPolicy.RULES), and removes the copy afterwards.
 */
public final class RealDataDigest {
    private RealDataDigest() {}

    public static void main(String[] args) throws Exception {
        if (args.length != 3 || !(args[0].equals("charges") || args[0].equals("rides") || args[0].equals("backup"))) {
            System.err.println("usage: RealDataDigest charges|rides|backup <folder> <out.jsonl>");
            System.exit(2);
        }
        File folder = new File(args[1]), out = new File(args[2]);
        String[] names = folder.list();
        if (names == null) { System.err.println("Not a folder: " + folder); System.exit(2); }
        Arrays.sort(names);
        File work = new File(out.getPath() + ".work");
        String problem = pathProblem(folder, out, work);
        if (problem != null) { System.err.println(problem); System.exit(2); }
        try (Writer writer = new OutputStreamWriter(new FileOutputStream(out), StandardCharsets.UTF_8)) {
            for (String name : names) {
                File file = new File(folder, name);
                if (!file.isFile()) continue;
                Map<String, String> digest = new LinkedHashMap<String, String>();
                boolean readable;
                try { readable = args[0].equals("charges") ? charge(file, work, digest) : args[0].equals("backup") ? backup(file, work, digest) : ride(file, digest); }
                // An exception is never a verdict: the compare reports it as an error, never as a match.
                catch (Throwable t) { readable = false; digest.clear(); digest.put("error", "exception"); }
                StringBuilder line = new StringBuilder("{");
                string(line, "name").append(':'); string(line, name).append(',');
                string(line, "size").append(':'); string(line, String.valueOf(file.length())).append(',');
                string(line, "readable").append(':').append(readable).append(',');
                string(line, "digest").append(":{");
                boolean first = true;
                for (Map.Entry<String, String> e : digest.entrySet()) {
                    if (!first) line.append(',');
                    first = false;
                    string(line, e.getKey()).append(':'); string(line, e.getValue());
                }
                writer.write(line.append("}}\n").toString());
            }
        } finally { delete(work); }
    }

    /**
     * Why the paths can't be used, or null; checked before anything is created. The output must not exist yet and must
     * lie outside the input folder (a hand-typed call naming an input file must never empty it); the work folder, removed
     * recursively afterwards, must be new and apart from the input folder.
     */
    static String pathProblem(File folder, File out, File work) throws IOException {
        String f = folder.getCanonicalPath() + File.separator, o = out.getCanonicalPath() + File.separator;
        if (out.exists() || Files.isSymbolicLink(out.toPath())) return "The output already exists: " + out;
        if (o.startsWith(f)) return "The output is inside the input folder: " + out;
        String w = work.getCanonicalPath() + File.separator;
        if (work.exists() || w.startsWith(f) || f.startsWith(w)) return "The work folder exists or overlaps the input folder: " + work;
        return null;
    }

    // ---------------------------------------------------------------------------------------------- backups

    /** What BackupArchive.stage makes of one picked file, then each entry of the file itself (ReplayDigest+Backup.swift). */
    static boolean backup(File file, File work, Map<String, String> d) throws Exception {
        if (!file.canRead()) throw new IOException("Cannot read the file");
        try {
            BackupTestStore store = new BackupTestStore(work);
            store.version = Integer.MAX_VALUE;
            byte[] head = new byte[64];
            int length = 0;
            try (java.io.InputStream in = new java.io.FileInputStream(file)) {
                for (int n; length < head.length && (n = in.read(head, length, head.length - length)) > 0; ) length += n;
            }
            d.put("sniff", String.valueOf(BackupArchive.sniff(head, length)));
            String pw = System.getenv("VOLT_PW");
            char[] password = pw == null ? null : pw.toCharArray();
            BackupArchive.Prepared p;
            try (java.io.InputStream in = new java.io.FileInputStream(file)) { p = BackupArchive.stage(store, in, password); }
            catch (IOException refusal) {
                d.put("refusal", refusal.getClass().getSimpleName() + ": " + (refusal.getMessage() == null ? "" : refusal.getMessage()));
                return false;
            }
            try {
                d.put("kind", p.kind);
                d.put("appVersionCode", String.valueOf(p.appVersionCode));
                d.put("complete", String.valueOf(p.complete));
                StringBuilder categories = new StringBuilder();
                for (Map.Entry<String, Integer> e : p.categories.entrySet()) categories.append(categories.length() == 0 ? "" : " ").append(e.getKey()).append('=').append(e.getValue());
                d.put("categories", categories.toString());
                d.put("sources", String.valueOf(p.sources.size()));
                d.put("profiles", String.valueOf(p.profiles.size()));
                int readableRides = 0, rideFiles = 0, readableCharges = 0;
                for (BackupArchive.Recording r : p.rides) { if (r.readable) readableRides++; rideFiles += r.group.size(); }
                for (BackupArchive.Recording r : p.charges) if (r.readable) readableCharges++;
                d.put("rides", p.rides.size() + " readable " + readableRides + " files " + rideFiles);
                d.put("charges", p.charges.size() + " readable " + readableCharges);
                d.put("orphans", String.valueOf(p.orphans.size()));
                d.put("history", String.valueOf(p.history.size()));
                d.put("fileCount", String.valueOf(p.fileCount));
                d.put("totalBytes", String.valueOf(p.totalBytes));
                d.put("preferences", typeCounts(p.preferences));
                if (p.kind.equals("v1") || p.kind.equals("v2")) {
                    File payload = new File(work, "payload-digest.zip");
                    try (java.io.InputStream in = new java.io.FileInputStream(file); java.io.OutputStream out = new FileOutputStream(payload)) {
                        AppDataArchive.decrypt(in, out, password);
                    }
                    try (java.util.zip.ZipInputStream zip = new java.util.zip.ZipInputStream(new java.io.FileInputStream(payload))) { entries(zip, d); }
                } else if (p.kind.equals("rides")) {
                    try (java.util.zip.ZipInputStream zip = new java.util.zip.ZipInputStream(new java.io.FileInputStream(file))) { entries(zip, d); }
                }
                return true;
            } finally { BackupArchive.discard(store, p); }
        } finally { delete(work); }
    }
    private static void entries(java.util.zip.ZipInputStream zip, Map<String, String> d) throws Exception {
        for (java.util.zip.ZipEntry e; (e = zip.getNextEntry()) != null; ) {
            String name = e.getName();
            boolean prefs = name.endsWith(".bin") && (name.startsWith("prefs/") || name.equals("preferences.bin"));
            boolean manifest = name.equals("manifest.bin");
            java.security.MessageDigest sha = java.security.MessageDigest.getInstance("SHA-256");
            java.io.ByteArrayOutputStream kept = prefs || manifest ? new java.io.ByteArrayOutputStream() : null;
            long size = 0;
            byte[] buffer = new byte[65536];
            for (int n; (n = zip.read(buffer)) != -1; ) { sha.update(buffer, 0, n); size += n; if (kept != null) kept.write(buffer, 0, n); }
            d.put("entry " + name, size + " " + hex(sha.digest()));
            if (manifest) manifest(kept.toByteArray(), d);
            else if (kept != null) {
                try { d.put("prefs " + name, typeCounts(AppDataArchive.decodePreferences(kept.toByteArray(), !name.equals("preferences.bin")))); }
                catch (IOException unreadable) { /* left out on both sides */ }
            }
        }
    }
    /**
     * The manifest's fields one by one (ReplayDigest+Backup.swift manifestFields): format, version, the creation time
     * (its own field, as the one a rewrite changes), the app version code, and for a version 2 backup the registry
     * version, the complete flag, each category's item count and bytes and the number of saved scooters; for a ride file
     * the number of scooters; then the entry count and total bytes. Never a scooter's id, name or serial, nor a path.
     * An unreadable manifest is one field, "manifest" = "unreadable".
     */
    static void manifest(byte[] bytes, Map<String, String> d) {
        Map<String, String> m = new LinkedHashMap<>();
        try {
            java.io.DataInputStream in = new java.io.DataInputStream(new java.io.ByteArrayInputStream(bytes));
            String format = in.readUTF();
            m.put("manifest format", format);
            m.put("manifest version", String.valueOf(in.readInt()));
            m.put("manifest created", String.valueOf(in.readLong()));
            if (format.equals(BackupArchive.FORMAT)) {
                m.put("manifest appVersionCode", String.valueOf(in.readInt()));
                m.put("manifest registry", String.valueOf(in.readInt()));
                m.put("manifest complete", String.valueOf(in.readBoolean()));
                StringBuilder categories = new StringBuilder();
                for (int i = 0, n = in.readInt(); i < n; i++) {
                    String id = in.readUTF(); int items = in.readInt(); long size = in.readLong();
                    categories.append(i == 0 ? "" : " ").append(id).append('=').append(items).append('/').append(size);
                }
                m.put("manifest categories", categories.toString());
                int profiles = in.readInt();
                for (int i = 0; i < profiles; i++) { in.readUTF(); in.readUTF(); in.readUTF(); }
                m.put("manifest profiles", String.valueOf(profiles));
            } else if (format.equals("volt-full-app-data")) {
                m.put("manifest appVersionCode", String.valueOf(in.readInt()));
            } else if (format.equals("volt-ride-backup")) {
                int profiles = in.readInt();
                for (int i = 0; i < profiles; i++) { in.readUTF(); in.readUTF(); }
                m.put("manifest profiles", String.valueOf(profiles));
            } else throw new IOException("unknown format");
            m.put("manifest entries", String.valueOf(in.readInt()));
            m.put("manifest total", String.valueOf(in.readLong()));
        } catch (IOException unreadable) {
            m.clear();
            m.put("manifest", "unreadable");
        }
        d.putAll(m);
    }
    /** "namespace:type=count,…" for each namespace holding keys (types: string, boolean, int, long, float, stringSet). */
    static String typeCounts(Map<String, Map<String, Object>> prefs) {
        StringBuilder out = new StringBuilder();
        Class<?>[] types = {String.class, Boolean.class, Integer.class, Long.class, Float.class, java.util.Set.class};
        String[] names = {"string", "boolean", "int", "long", "float", "stringSet"};
        for (Map.Entry<String, Map<String, Object>> namespace : prefs.entrySet()) {
            if (namespace.getValue().isEmpty()) continue;
            StringBuilder counts = new StringBuilder();
            for (int i = 0; i < types.length; i++) {
                int n = 0;
                for (Object v : namespace.getValue().values()) if (types[i].isInstance(v)) n++;
                if (n > 0) counts.append(counts.length() == 0 ? "" : ",").append(names[i]).append('=').append(n);
            }
            out.append(out.length() == 0 ? "" : " ").append(namespace.getKey()).append(':').append(counts);
        }
        return out.toString();
    }

    // ---------------------------------------------------------------------------------------------- charges

    private static Class<?> chargeInner(String name) {
        for (Class<?> c : ChargeSessionStore.class.getDeclaredClasses()) if (c.getSimpleName().equals(name)) return c;
        throw new AssertionError(name);
    }
    private static final Class<?> SESSION = chargeInner("Session"), FACTS = chargeInner("Facts"), POINT = chargeInner("Point");

    /** ChargeSessionStore's reading of one charge recording, then what a library holding only it shows and learns. */
    static boolean charge(File file, File work, Map<String, String> d) throws Exception {
        if (!file.canRead()) throw new IOException("Cannot read the file");
        Object session = method(ChargeSessionStore.class, "read", File.class).invoke(null, file);
        if (session != null) {
            String profile = (String) field(session, "profile");
            d.put("profile", hash(profile));
            d.put("format", String.valueOf(field(session, "format")));
            d.put("charger", String.valueOf(field(session, "charger")));
            d.put("stop", String.valueOf(field(session, "stop")));
            d.put("startedWall", String.valueOf(field(session, "startedWall")));
            d.put("startedMono", String.valueOf(field(session, "startedMono")));
            List<?> points = (List<?>) field(session, "points");
            d.put("readings", String.valueOf(points.size()));
            d.put("pauses", String.valueOf(((List<?>) field(session, "pauses")).size()));
            d.put("firstReading", points.isEmpty() ? "none" : reading(points.get(0)));
            d.put("lastReading", points.isEmpty() ? "none" : reading(points.get(points.size() - 1)));
            // Each reading's parsed estimate: how many have one, and a SHA-256 of them all (one line each, "-" for none).
            java.security.MessageDigest sha = java.security.MessageDigest.getInstance("SHA-256");
            int estimates = 0;
            for (Object p : points) {
                ChargeSessionStore.Estimate e = (ChargeSessionStore.Estimate) field(p, "estimate");
                if (e != null) estimates++;
                sha.update((estimate(e) + "\n").getBytes(StandardCharsets.UTF_8));
            }
            d.put("estimates", String.valueOf(estimates));
            d.put("estimatesSha256", hex(sha.digest()));
            String facts = (String) method(FACTS, "line").invoke(method(FACTS, "of", SESSION).invoke(null, session));
            String[] parts = facts.split(",", -1);
            parts[1] = hash(parts[1]);
            d.put("facts", String.join(",", parts));
            d.put("observedCompletion", String.valueOf(method(SESSION, "observedCompletion").invoke(session)));
            double[] usable = (double[]) method(ChargeSessionStore.class, "usableSteps", SESSION).invoke(null, session);
            d.put("usableSteps", usable[0] + "|" + usable[1]);
            double[] gauge = (double[]) method(ChargeSessionStore.class, "gaugeCharge", SESSION).invoke(null, session);
            d.put("gaugeCharge", gauge == null ? "null" : gauge[0] + "|" + gauge[1]);
            Object e = method(SESSION, "evidence").invoke(session);
            if (e == null) d.put("evidence", "null");
            else {
                d.put("evidenceMinutes", join((double[]) field(e, "minutes")));
                d.put("evidenceWatts", join((double[]) field(e, "watts")));
                StringBuilder flags = new StringBuilder();
                for (boolean b : (boolean[]) field(e, "outsideTemperature")) flags.append(b ? '1' : '0');
                d.put("evidenceOutside", flags.toString());
                int[] jump = (int[]) field(e, "jump");
                d.put("evidenceJump", jump == null ? "null" : jump[0] + "-" + jump[1]);
                Object f = field(e, "finishing");
                if (f == null) d.put("evidenceFinishing", "null");
                else {
                    List<?> fp = (List<?>) field(f, "points");
                    d.put("evidenceFinishing", fp.size() + "@" + field(fp.get(0), "mono"));
                }
            }
            library(file, work, profile, d);
        } else {
            // An unreadable file can still be a running journal the library recovers, or one it ignores.
            library(file, work, null, d);
        }
        return session != null;
    }

    private static String reading(Object p) throws Exception {
        Object t = field(p, "temperature");
        return field(p, "wall") + "|" + field(p, "mono") + "|" + field(p, "soc") + "|" + field(p, "voltage") + "|" + field(p, "current")
                + "|" + field(p, "signedPower") + "|" + (t == null ? "" : t.toString()) + "|" + ((Boolean) field(p, "gap") ? "1" : "0")
                + "|" + estimate((ChargeSessionStore.Estimate) field(p, "estimate"));
    }
    /** A reading's parsed estimate: version, the three numbers, the two sources and the learned sessions; "-" for none. */
    private static String estimate(ChargeSessionStore.Estimate e) {
        if (e == null) return "-";
        return e.version + "/" + e.remainingMinutesToFull + "/" + e.remainingMinutesToLimit + "/" + e.targetPercent + "/" + e.fullSource
                + "/" + e.limitSource + "/" + e.learnedSessions;
    }

    private static void library(File source, File work, String profile, Map<String, String> d) throws Exception {
        delete(work);
        if (!work.mkdirs()) throw new IOException("Cannot make the scratch folder");
        File copy = new File(work, source.getName());
        Files.copy(source.toPath(), copy.toPath(), StandardCopyOption.COPY_ATTRIBUTES);
        // Writable whatever the source's permissions, so a running journal can take its recovery append.
        if (!copy.setWritable(true, true)) throw new IOException("Cannot make the copy writable");
        if (!copy.setLastModified(source.lastModified())) throw new IOException("Cannot set the copy's time");
        ChargeSessionStore store = new ChargeSessionStore(work, ChargeAutoRecordPolicy.RULES);
        String[] listing = work.list();
        Arrays.sort(listing);
        d.put("libraryFiles", String.join(" ", listing));
        if (profile == null) {
            // A recovered running journal: its profile comes from the file the store saved.
            for (String name : listing) {
                File saved = new File(work, name);
                if (!name.endsWith(".csv")) continue;
                try { profile = ChargeSessionStore.inspectJournal(saved).profile; break; } catch (IOException unreadable) { }
            }
        }
        if (profile != null) {
            List<ChargeSessionStore.HistorySession> history = store.history(profile, Integer.MAX_VALUE);
            d.put("historyCount", String.valueOf(history.size()));
            if (!history.isEmpty()) {
                ChargeSessionStore.HistorySession h = history.get(0);
                d.put("history", h.id + "|" + h.charger.name() + "|" + h.stop + "|" + h.startedWall + "|" + h.startedMono + "|" + h.points.size()
                        + "|" + h.observedCompleteWall + "|" + h.pausedMs + "|" + h.pauses + "|" + h.chargerPausedMs + "|" + h.chargerPauses
                        + "|" + h.labelSource + "|" + h.automatic + "|" + h.firstPercent + "|" + h.lastPercent + "|" + h.lastSampleMono + "|" + h.light
                        + "|" + (h.points.isEmpty() ? "" : h.points.get(h.points.size() - 1).batteryPercent + "/" + h.points.get(0).power));
            }
        }
        ChargeSessionStore.Snapshot snapshot = store.snapshot();
        d.put("snapshotSessions", String.valueOf(snapshot.sessions));
        d.put("snapshotBytes", String.valueOf(snapshot.bytes));
        if (profile != null) {
            StringBuilder q = new StringBuilder();
            for (ChargeSessionStore.Charger c : ChargeSessionStore.Charger.values()) q.append(q.length() == 0 ? "" : "|").append(snapshot.qualifiedRecordings(profile, c));
            d.put("snapshotQualified", q.toString());
        }
        StringBuilder gauge = new StringBuilder();
        for (Map.Entry<String, BatteryCapacityEstimate.ChargeEvidence> e : new TreeMap<String, BatteryCapacityEstimate.ChargeEvidence>(snapshot.gaugeCharge).entrySet())
            gauge.append(gauge.length() == 0 ? "" : ";").append(hashKey(e.getKey())).append('|').append(e.getValue().ah).append('|').append(e.getValue().points).append('|').append(e.getValue().sessions);
        d.put("snapshotGauge", gauge.toString());
        StringBuilder usable = new StringBuilder();
        for (Map.Entry<String, UsableCapacity.Learned> e : new TreeMap<String, UsableCapacity.Learned>(snapshot.usableCapacity).entrySet())
            usable.append(usable.length() == 0 ? "" : ";").append(hashKey(e.getKey())).append('|').append(e.getValue().ahPer100).append('|').append(e.getValue().recordings).append('|').append(e.getValue().provisional);
        d.put("snapshotUsable", usable.toString());
        StringBuilder keys = new StringBuilder();
        for (Map.Entry<String, ChargeSessionStore.Curve> e : new TreeMap<String, ChargeSessionStore.Curve>(snapshot.curves).entrySet()) {
            String key = hashKey(e.getKey());
            keys.append(keys.length() == 0 ? "" : " ").append(key);
            ChargeSessionStore.Curve curve = e.getValue();
            ChargeSessionStore.Summary summary = curve.summary();
            StringBuilder coverage = new StringBuilder(), bins = new StringBuilder(), starts = new StringBuilder();
            for (double start : summary.finishStarts) starts.append(starts.length() == 0 ? "" : " ").append(start);
            for (ChargeSessionStore.Summary.Bin bin : summary.bins) {
                coverage.append(bin.coverage.name().charAt(0));
                bins.append(bins.length() == 0 ? "" : " ").append(bin.sessions).append('/').append(bin.minutes).append('/').append(bin.watts)
                        .append('/').append(bin.finishCovered ? 1 : 0).append(bin.outsideTemperature ? 1 : 0);
            }
            d.put("curve " + key, curve.qualifiedSessions + "|" + summary.jumpFrom + "-" + summary.jumpTo + "x" + summary.jumpRecordings + "|" + starts + "|" + coverage);
            d.put("curveBins " + key, bins.toString());
        }
        d.put("snapshotCurves", keys.toString());
        delete(work);
    }

    /** "profile" or "profile:CHARGER" with the profile hashed. */
    private static String hashKey(String key) {
        int colon = key.lastIndexOf(':');
        return colon < 0 ? hash(key) : hash(key.substring(0, colon)) + key.substring(colon);
    }

    // ---------------------------------------------------------------------------------------------- rides

    private static Class<?> rideInner(String name) {
        for (Class<?> c : RideStore.class.getDeclaredClasses()) if (c.getSimpleName().equals(name)) return c;
        throw new AssertionError(name);
    }

    /** RideStore's replay of one ride journal: the summary, the keep verdict (as stop() judges it, no phone track), totals. */
    static boolean ride(File file, Map<String, String> d) throws Exception {
        if (!file.getName().endsWith(".csv")) { d.put("skipped", "not a ride journal name"); return false; }
        if (!file.canRead()) throw new IOException("Cannot read the file");
        Object a = method(RideStore.class, "read", File.class).invoke(null, file);
        if (a == null) return false;
        Class<?> acc = rideInner("Accumulator");
        java.lang.reflect.Constructor<RideStore.Summary> make = RideStore.Summary.class.getDeclaredConstructor(acc);
        make.setAccessible(true);
        RideStore.Summary s = make.newInstance(a);
        for (Map.Entry<String, Object> e : s.fields().entrySet()) {
            String key = e.getKey();
            Object v = e.getValue();
            if (key.equals("scooterId") || key.equals("label") || key.equals("notes")) d.put(key, v == null ? "null" : hash(String.valueOf(v)));
            else d.put(key, String.valueOf(v));
        }
        d.put("readings", String.valueOf(s.sampleCount));
        d.put("gaps", String.valueOf(s.gapCount));
        boolean stopped = (Boolean) field(a, "stopped");
        d.put("stopped", String.valueOf(stopped));
        d.put("keep", stopped ? (tooShort(a, s) ? "discard" : "keep") : "unfinished");
        return true;
    }

    /** RideStore.stop's discardShort verdict for a replayed finished ride, from the same accumulator facts (no phone track). */
    private static boolean tooShort(Object a, RideStore.Summary result) throws Exception {
        Class<?> endKind = rideInner("EndKind");
        Object end = method(RideStore.class, "endKind", RideStore.Summary.class).invoke(null, result);
        String endName = ((Enum<?>) end).name();
        long motionElapsed = (Long) field(a, "motionElapsed"), elapsed = (Long) field(a, "elapsed"), firstSpeed = (Long) field(a, "firstSpeed");
        boolean atMotion = endName.equals("AFTER_WAIT") && motionElapsed >= 0;
        boolean linkGap = (Boolean) method(a.getClass(), "linkGap").invoke(a);
        boolean skipped = linkGap || (!endName.equals("AFTER_WAIT") ? (Boolean) field(a, "speedSkipped") : atMotion && (Boolean) field(a, "skippedAtMotion"));
        long windowEnd = atMotion ? (Long) field(a, "speedAtMotion") : (Long) field(a, "lastSpeedMeasured");
        boolean covered = (Boolean) method(RideStore.class, "covered", endKind, long.class, long.class, long.class, boolean.class)
                .invoke(null, end, elapsed, firstSpeed, windowEnd, skipped);
        double firstKmh = (Double) field(a, "firstSpeedKmh"), lastKmh = (Double) field(a, "lastSpeedKmh");
        long lastSpeed = (Long) field(a, "lastSpeed");
        double heldKm = firstSpeed < 0 ? 0 : (firstKmh * firstSpeed + (endName.equals("AT_STOP") ? lastKmh * Math.max(0, elapsed - lastSpeed) : 0)) / 3_600_000.0;
        int odometerReadings = (Integer) field(a, "odoReadings");
        return !RideStore.kept(result, covered, odometerReadings, heldKm, null);
    }

    // ---------------------------------------------------------------------------------------------- helpers

    private static String hex(byte[] bytes) {
        StringBuilder b = new StringBuilder();
        for (byte x : bytes) b.append(String.format("%02x", x));
        return b.toString();
    }
    static String hash(String value) {
        try {
            java.security.MessageDigest sha = java.security.MessageDigest.getInstance("SHA-256");
            StringBuilder hex = new StringBuilder("h:");
            byte[] bytes = sha.digest(value.getBytes(StandardCharsets.UTF_8));
            for (int i = 0; i < 6; i++) hex.append(String.format("%02x", bytes[i]));
            return hex.toString();
        } catch (java.security.NoSuchAlgorithmException e) { throw new AssertionError(e); }
    }
    private static String join(double[] values) {
        StringBuilder b = new StringBuilder();
        for (double v : values) b.append(b.length() == 0 ? "" : " ").append(v);
        return b.toString();
    }
    private static Method method(Class<?> type, String name, Class<?>... args) throws Exception {
        for (Class<?> c = type; c != null; c = c.getSuperclass()) {
            try { Method m = c.getDeclaredMethod(name, args); m.setAccessible(true); return m; } catch (NoSuchMethodException ignored) { }
        }
        throw new NoSuchMethodException(type.getName() + "." + name);
    }
    private static Object field(Object owner, String name) throws Exception {
        for (Class<?> c = owner.getClass(); c != null; c = c.getSuperclass()) {
            try { Field f = c.getDeclaredField(name); f.setAccessible(true); return f.get(owner); } catch (NoSuchFieldException ignored) { }
        }
        throw new NoSuchFieldException(owner.getClass().getName() + "." + name);
    }
    private static StringBuilder string(StringBuilder b, String s) {
        b.append('"');
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '"' || c == '\\') b.append('\\').append(c);
            else if (c < 0x20) b.append(String.format("\\u%04x", (int) c));
            else b.append(c);
        }
        return b.append('"');
    }
    private static void delete(File file) {
        File[] items = file.listFiles();
        if (items != null) for (File item : items) delete(item);
        file.delete();
    }
}
