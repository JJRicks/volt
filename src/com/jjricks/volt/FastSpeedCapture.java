package com.jjricks.volt;

import java.util.ArrayDeque;
import java.util.Locale;

/**
 * Development builds only (VersionName.dev): while Faster live readings is on, the last REPLIES 0x71 answers and the
 * ride pushes (0x91/0x92) among them, raw, each with its elapsed time, so a capture above 25.5 km/h can show how 0x71
 * reports speed there (FastSpeedReads uses it only below 20 km/h). BleController writes it to the app's external files
 * folder (FILE_NAME), where adb can pull it read-only. Only the opcodes in KEPT are ever taken: never the owner check
 * (0x30, 0x31), the PIN (0x7A) or anything else. A release build never creates one.
 */
final class FastSpeedCapture {
    static final String FILE_NAME = "fast-speed-capture.tsv";
    static final int REPLIES = 2000;
    /** Pushes kept alongside: a 0x71 every ~300 ms, 0x90 and 0x92 each about once a second, so both rings span about 11 minutes. */
    static final int PUSHES = 1500;
    private static final int[] KEPT = {0x71, 0x90, 0x91, 0x92};

    private final ArrayDeque<String> replies = new ArrayDeque<>(), pushes = new ArrayDeque<>();
    private long added;

    static boolean kept(int cmd) { for (int c : KEPT) if (c == cmd) return true; return false; }

    /** One frame: its opcode and data as received (status byte first). Others than KEPT are ignored. */
    void add(long elapsedMs, int cmd, byte[] dataWithStatus) {
        if (!kept(cmd) || dataWithStatus == null) return;
        StringBuilder hex = new StringBuilder(dataWithStatus.length * 2);
        for (byte b : dataWithStatus) hex.append(String.format(Locale.ROOT, "%02x", b & 255));
        String line = elapsedMs + "\t" + String.format(Locale.ROOT, "0x%02X", cmd) + "\t" + hex;
        ArrayDeque<String> into = cmd == 0x71 ? replies : pushes;
        into.addLast(line);
        while (into.size() > (cmd == 0x71 ? REPLIES : PUSHES)) into.removeFirst();
        added++;
    }
    long added() { return added; }
    int size() { return replies.size() + pushes.size(); }

    /** The file's text: a header, then every kept line in time order. */
    String text() {
        StringBuilder out = new StringBuilder("# Volt faster live readings capture (development build)\n# elapsed_ms\topcode\tdata (status byte first)\n");
        java.util.List<String> all = new java.util.ArrayList<>(replies); all.addAll(pushes);
        all.sort((a, b) -> Long.compare(Long.parseLong(a.substring(0, a.indexOf('\t'))), Long.parseLong(b.substring(0, b.indexOf('\t')))));
        for (String line : all) out.append(line).append('\n');
        return out.toString();
    }
}
