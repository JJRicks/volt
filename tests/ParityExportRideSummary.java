package com.jjricks.volt;

import java.io.ByteArrayInputStream;
import java.io.DataInputStream;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/**
 * The iPhone parity kit's golden cases for the saved ride summaries (ios/Parity/rides-summary-v1.json; ios/README.md,
 * "Parity kit"): RideSummaryStore's file layout, its format number and analysis version, and RideStore's encodeState and
 * encodePoints. Each synthetic ride is recorded through a real RideStore, its journal renamed to a fixed id and given a
 * fixed modified time, and then saved through RideStore's index exactly as the app saves it. Per ride: the journal's
 * text, its length and modified time, Java's whole entry file, the entry's two sections before compression (the state,
 * and the preview as encodePoints writes it), the summary RideStore.get reads, and the preview's size.
 *
 * The Swift side reads Java's entry for the journal and must get Java's summary and preview without a replay; it writes
 * its own entry for the same journal and its sections before compression must equal Java's byte for byte.
 *
 * The "unfinished" ride is a finished ride whose STOP row never reached the disk, with Java's entry for the finished
 * ride re-keyed to the unfinished journal (RideSummaryStoreTest.unfinishedJournalsAreNeverServedFromDisk): it must never
 * be served, and its expected summary is the recovered recording a cold RideStore gives.
 *
 * Synthetic data only: made-up scooter ids, labels and readings.
 */
final class ParityExportRideSummary {
    private ParityExportRideSummary() {}

    private static final long WALL = 1791806400000L, DAY = 86400000L;
    /** Fixed modified times, with milliseconds, so the key's precision is exercised. */
    private static final long MODIFIED = 1791900000123L;

    static String build() throws Exception {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportRideSummary.java")
                .key("covers").str("RideSummaryStore (no_backup/rides-index/<id>.sum): header, sections, CRC32, deflate, the "
                        + "analysis version and format number; RideStore.encodeState and encodePoints; a saved entry read back "
                        + "equals a replay; an unfinished journal is never served from a saved entry");
        out.key("analysisVersion").num(RideSummaryStore.ANALYSIS_VERSION).key("format_number").num(RideSummaryStore.FORMAT)
                .key("previewPoints").num(RideStore.MAX_TREND_POINTS).key("previewCap").num(RideStore.PREVIEW_CAP);
        List<File> folders = new ArrayList<>();
        try {
            File rides = folder(folders, "rides"), index = folder(folders, "index"), scratch = folder(folders, "record");
            Map<String, String> kinds = record(scratch);
            // Fixed ids and modified times, then the app's own save path: a cold store replays each finished journal and
            // saves its entry.
            Map<String, String> ids = new LinkedHashMap<>();
            int n = 0;
            for (Map.Entry<String, String> kind : kinds.entrySet()) {
                String id = String.format(Locale.ROOT, "00000000-0000-4000-8000-%012d", ++n);
                File journal = new File(rides, id + ".csv");
                Files.move(new File(scratch, kind.getValue() + ".csv").toPath(), journal.toPath());
                if (!journal.setLastModified(MODIFIED + n * 1001L)) throw new IllegalStateException("setLastModified");
                ids.put(kind.getKey(), id);
            }
            String unfinished = ids.get("unfinished");
            RideStore saver = new RideStore(rides, false, index);
            for (String id : ids.values()) saver.get(id);
            saver.flushIndex();
            // What a replay gives for each finished ride, before the unfinished one loses its STOP row.
            RideStore fresh = new RideStore(rides, false, null);
            Map<String, RideStore.Summary> summaries = new LinkedHashMap<>();
            Map<String, Integer> previews = new LinkedHashMap<>();
            for (String id : ids.values()) {
                summaries.put(id, fresh.get(id));
                previews.put(id, fresh.trend(id, RideStore.MAX_TREND_POINTS).size());
            }
            // The unfinished ride: cut its STOP row, give it a new fixed time and re-key the finished entry to it.
            File journal = new File(rides, unfinished + ".csv");
            String text = new String(Files.readAllBytes(journal.toPath()), StandardCharsets.UTF_8);
            Files.write(journal.toPath(), text.substring(0, text.lastIndexOf("1,STOP,")).getBytes(StandardCharsets.UTF_8));
            if (!journal.setLastModified(MODIFIED + 99_000L)) throw new IllegalStateException("setLastModified");
            File entry = new File(index, unfinished + ".sum");
            int key = 16 + 2 + unfinished.length();
            try (java.io.RandomAccessFile file = new java.io.RandomAccessFile(entry, "rw")) {
                file.seek(key); file.writeLong(journal.length()); file.writeLong(journal.lastModified());
            }
            if (new RideSummaryStore(index, RideStore.MAX_TREND_POINTS).readState(unfinished, journal.length(), journal.lastModified()) == null)
                throw new IllegalStateException("planted entry does not match");

            out.key("rides").open('[');
            for (Map.Entry<String, String> kind : ids.entrySet()) {
                String id = kind.getValue();
                File source = new File(rides, id + ".csv"), sum = new File(index, id + ".sum");
                byte[] bytes = Files.readAllBytes(sum.toPath());
                byte[][] sections = sections(bytes, id);
                out.open('{').key("kind").str(kind.getKey()).key("id").str(id)
                        .key("journal").str(new String(Files.readAllBytes(source.toPath()), StandardCharsets.UTF_8))
                        .key("length").num(source.length()).key("modified").num(source.lastModified())
                        .key("entry").str(Base64.getEncoder().encodeToString(bytes))
                        .key("state").str(hex(sections[0])).key("preview").str(hex(RideSummaryStore.inflate(sections[1])))
                        .key("deflatedPreview").str(hex(sections[1]));
                if (kind.getKey().equals("unfinished")) {
                    // A cold store recovers it; its summary is the recovered recording, never the saved one.
                    File copy = folder(folders, "unfinished");
                    Files.copy(source.toPath(), new File(copy, id + ".csv").toPath());
                    RideStore cold = new RideStore(copy, true, null);
                    RideStore.Summary recovered = cold.get(id);
                    if (recovered == null || !recovered.active || !recovered.recovered) throw new IllegalStateException("not recovered");
                    out.key("served").bool(false).key("expect").open('{');
                    ParityExportRideRecorder.summary(out, recovered);
                    out.close('}');
                } else {
                    out.key("served").bool(true).key("previewSize").num(previews.get(id)).key("expect").open('{');
                    ParityExportRideRecorder.summary(out, summaries.get(id));
                    out.close('}');
                }
                out.close('}');
            }
            out.close(']');
        } finally {
            for (File folder : folders) delete(folder);
        }
        out.close('}');
        return out.toString();
    }

    /**
     * The committed file against a fresh one. The deflated preview (in "entry" and "deflatedPreview") comes from the
     * JDK's zlib, which another build may compress to different valid bytes, so each entry is compared with its
     * preview inflated (and that section's checksum checked against its own deflated bytes); every other byte, the
     * header, the state section and its checksum included, must be the same.
     */
    static boolean matches(byte[] committed, byte[] wanted) {
        try {
            return normalise(new String(committed, StandardCharsets.UTF_8)).equals(normalise(new String(wanted, StandardCharsets.UTF_8)));
        } catch (Exception e) {
            return false;
        }
    }
    private static final java.util.regex.Pattern ENTRY = java.util.regex.Pattern.compile("\"entry\":\"([A-Za-z0-9+/=]*)\""),
            DEFLATED = java.util.regex.Pattern.compile("\"deflatedPreview\":\"([0-9a-f]*)\"");
    private static String normalise(String json) throws Exception {
        StringBuilder out = new StringBuilder();
        java.util.regex.Matcher m = ENTRY.matcher(json);
        int at = 0;
        while (m.find()) {
            out.append(json, at, m.start()).append("\"entry\":\"").append(inflated(Base64.getDecoder().decode(m.group(1)))).append('"');
            at = m.end();
        }
        out.append(json.substring(at));
        String text = out.toString();
        out.setLength(0);
        m = DEFLATED.matcher(text);
        at = 0;
        while (m.find()) {
            out.append(text, at, m.start()).append("\"deflatedPreview\":\"").append(hex(RideSummaryStore.inflate(unhex(m.group(1))))).append('"');
            at = m.end();
        }
        return out.append(text.substring(at)).toString();
    }
    /** The entry as hex up to its preview section, then the inflated preview; throws when a checksum is wrong. */
    private static String inflated(byte[] entry) throws Exception {
        DataInputStream in = new DataInputStream(new ByteArrayInputStream(entry));
        in.readInt(); in.readInt(); in.readInt(); in.readInt();
        in.readUTF();
        in.readLong(); in.readLong();
        byte[] state = new byte[in.readInt()];
        in.readFully(state);
        if (in.readLong() != crc(state)) throw new IllegalStateException("state checksum");
        int head = entry.length - in.available();
        byte[] preview = new byte[in.readInt()];
        in.readFully(preview);
        if (in.readLong() != crc(preview)) throw new IllegalStateException("preview checksum");
        if (in.read() != -1) throw new IllegalStateException("trailing");
        return hex(java.util.Arrays.copyOf(entry, head)) + ":" + hex(RideSummaryStore.inflate(preview));
    }
    private static long crc(byte[] data) { java.util.zip.CRC32 crc = new java.util.zip.CRC32(); crc.update(data, 0, data.length); return crc.getValue(); }
    private static byte[] unhex(String hex) {
        byte[] bytes = new byte[hex.length() / 2];
        for (int i = 0; i < bytes.length; i++) bytes[i] = (byte) Integer.parseInt(hex.substring(2 * i, 2 * i + 2), 16);
        return bytes;
    }

    /** The entry's state section and its still-deflated preview section, checked as RideSummaryStore reads them. */
    private static byte[][] sections(byte[] entry, String id) throws Exception {
        DataInputStream in = new DataInputStream(new ByteArrayInputStream(entry));
        in.readInt(); in.readInt(); in.readInt(); in.readInt();
        if (!id.equals(in.readUTF())) throw new IllegalStateException("id");
        in.readLong(); in.readLong();
        byte[][] result = new byte[2][];
        for (int i = 0; i < 2; i++) {
            result[i] = new byte[in.readInt()];
            in.readFully(result[i]);
            in.readLong();
        }
        if (in.read() != -1) throw new IllegalStateException("trailing");
        return result;
    }

    private static Map<String, RideStore.Sample> sample(long mono, double watts, double speed, double odo, double soc) {
        Map<String, RideStore.Sample> values = new LinkedHashMap<>();
        values.put("voltage_v", new RideStore.Sample(50.0 + (mono % 7000) / 1000.0, "V", "V", 0x72, mono));
        values.put("current_a", new RideStore.Sample(watts / 50, "A", "A", 0x72, mono));
        values.put("speed_kmh", new RideStore.Sample(speed, mono));
        values.put("odometer_km", new RideStore.Sample(odo, mono));
        values.put("battery_percent", new RideStore.Sample(soc, mono));
        values.put("temperature_c", new RideStore.Sample(21 + (mono % 5000) / 1000.0, mono));
        return values;
    }

    /** Every kind of ride, recorded through a RideStore; returns each kind's journal id. */
    private static Map<String, String> record(File rides) throws Exception {
        Map<String, String> kinds = new LinkedHashMap<>();
        RideStore store = new RideStore(rides);
        // Short: a minute in town.
        String id = store.start("UT5", "Short", WALL, 0);
        for (int i = 0; i < 60; i++) store.sample(WALL + i * 1000L, i * 1000L, sample(i * 1000L, 150 + i % 7, 18 + i % 3, i * .005, 80 - i / 100.0));
        store.stop(WALL + 60_000, 60_000);
        kinds.put("short", id);
        // Long: 700 samples (the preview thins to 600), a confirmed direction part-way, regeneration, notes.
        long w = WALL + DAY;
        id = store.start("UT5", "Long, \"quoted\"", w, 0);
        for (int i = 0; i < 700; i++) {
            if (i == 300) store.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
            Map<String, RideStore.Sample> m = sample(i * 1000L, i % 40 == 0 ? -120 : 150 + i % 9, 18 + i % 5, i * .005, 90 - i / 60.0);
            if (i >= 400) m.put("current_sign_state", new RideStore.Sample(i % 50 == 0 ? 254.0 : 1.0, "raw", "", 0x79, i * 1000L));
            store.sample(w + i * 1000L, i * 1000L, m);
        }
        store.setNotes("Synthetic note\nsecond line, ünïcödé ✓ 🛴");
        store.stop(w + 700_000, 700_000);
        store.setCurrentDirection(RideStore.CurrentDirection.UNCONFIRMED);
        kinds.put("long", id);
        // Gaps: an explicit gap, a long silent interval, a clock jump backwards, and a quiet automatic end.
        w = WALL + 2 * DAY;
        id = store.start("UT6", "Patchy", w, 50_000);
        for (int i = 0; i < 60; i++) store.sample(w + i * 1000L, 50_000 + i * 1000L, sample(50_000 + i * 1000L, 130, 22, i * .006, 55));
        store.markGap(w + 61_000, 111_000, "Scooter out of range");
        for (int i = 0; i < 60; i++) store.sample(w + 70_000 + i * 1000L, 120_000 + i * 1000L, sample(120_000 + i * 1000L, 130, 22, .4 + i * .006, 54));
        for (int i = 0; i < 30; i++) store.sample(w + 200_000 + i * 1000L, 1000 + i * 1000L, sample(1000 + i * 1000L, 130, 22, .8 + i * .006, 53));
        store.markGap(w + 235_000, 36_000, "Link lost");
        for (int i = 0; i < 5; i++) store.heartbeat(w + 240_000 + i * 10_000L, 41_000 + i * 10_000L);
        store.stop(w + 300_000, 101_000, RideStore.quietStopReason(8, true));
        kinds.put("gaps", id);
        // Switch-off: the scooter switched off while still answering; the verdict's gap, then the switched-off end.
        w = WALL + 3 * DAY;
        id = store.start("UT5", "Switched off", w, 0);
        for (int i = 0; i < 90; i++) store.sample(w + i * 1000L, i * 1000L, sample(i * 1000L, i < 80 ? 160 : 0, i < 80 ? 20 : 0, i * .005, 60));
        store.markGap(w + 95_000, 95_000, "Scooter switched off");
        store.markGapSwitchedOff();
        for (int i = 0; i < 3; i++) store.heartbeat(w + 100_000 + i * 10_000L, 100_000 + i * 10_000L);
        store.stop(w + 130_000, 130_000, RideStore.switchedOffStopReason(RideStore.STOP_AUTO_PARKED));
        kinds.put("switchOff", id);
        // Unfinished: a ride whose STOP row is cut after its entry was saved (see build()).
        w = WALL + 4 * DAY;
        id = store.start("UT5", "Crashed", w, 0);
        for (int i = 0; i < 120; i++) store.sample(w + i * 1000L, i * 1000L, sample(i * 1000L, 150, 20, i * .005, 70 - i / 100.0));
        store.stop(w + 120_000, 120_000);
        kinds.put("unfinished", id);
        return kinds;
    }

    private static File folder(List<File> folders, String name) throws Exception {
        File folder = Files.createTempDirectory("volt-parity-summary-" + name + "-").toFile();
        folders.add(folder);
        return folder;
    }
    private static String hex(byte[] bytes) {
        StringBuilder text = new StringBuilder(bytes.length * 2);
        for (byte b : bytes) text.append(String.format(Locale.ROOT, "%02x", b & 0xff));
        return text.toString();
    }
    private static void delete(File file) {
        File[] children = file.listFiles();
        if (children != null) for (File child : children) delete(child);
        file.delete();
    }
}
