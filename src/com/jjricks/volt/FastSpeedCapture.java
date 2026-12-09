package com.jjricks.volt;

import java.util.ArrayDeque;
import java.util.Locale;

/**
 * Development builds only (VersionName.dev): while Faster live readings is on, the last REPLIES 0x71 answers, the last
 * BATTERY 0x72 battery reads (capture 3: does 0x72's voltage and current refresh faster than the 1 Hz 0x90 push?) and the
 * ride pushes (0x90/0x91/0x92) among them, raw, each with its elapsed time, so a capture above 25.5 km/h can show how 0x71
 * reports speed there (FastSpeedReads uses it only below 20 km/h). BleController writes it to the app's external files
 * folder (FILE_NAME), where adb can pull it read-only. Only the opcodes in KEPT are ever taken: never the owner check
 * (0x30, 0x31), the PIN (0x7A) or anything else. A release build never creates one.
 */
final class FastSpeedCapture {
    static final String FILE_NAME = "fast-speed-capture.tsv";
    static final int REPLIES = 2000;
    /** 0x72 battery reads kept: one every ~350 ms (BatteryReads), so about 11 minutes like the others. */
    static final int BATTERY = 2000;
    /** Pushes kept alongside: a 0x71 every ~300 ms, 0x90 and 0x92 each about once a second, so both rings span about 11 minutes. */
    static final int PUSHES = 1500;
    private static final int[] KEPT = {0x71, 0x72, 0x90, 0x91, 0x92};

    private final ArrayDeque<String> replies = new ArrayDeque<>(), battery = new ArrayDeque<>(), pushes = new ArrayDeque<>();
    private long added;

    static boolean kept(int cmd) { for (int c : KEPT) if (c == cmd) return true; return false; }

    /** One frame: its opcode and data as received (status byte first). Others than KEPT are ignored. */
    void add(long elapsedMs, int cmd, byte[] dataWithStatus) {
        if (!kept(cmd) || dataWithStatus == null) return;
        StringBuilder hex = new StringBuilder(dataWithStatus.length * 2);
        for (byte b : dataWithStatus) hex.append(String.format(Locale.ROOT, "%02x", b & 255));
        String line = elapsedMs + "\t" + String.format(Locale.ROOT, "0x%02X", cmd) + "\t" + hex;
        ArrayDeque<String> into = cmd == 0x71 ? replies : cmd == 0x72 ? battery : pushes;
        into.addLast(line);
        while (into.size() > (cmd == 0x71 ? REPLIES : cmd == 0x72 ? BATTERY : PUSHES)) into.removeFirst();
        added++;
    }
    long added() { return added; }
    int size() { return replies.size() + battery.size() + pushes.size(); }

    /** The file's text: a header, then every kept line in time order. */
    String text() {
        StringBuilder out = new StringBuilder("# Volt faster live readings capture (development build)\n# elapsed_ms\topcode\tdata (status byte first)\n");
        java.util.List<String> all = new java.util.ArrayList<>(replies); all.addAll(battery); all.addAll(pushes);
        all.sort((a, b) -> Long.compare(Long.parseLong(a.substring(0, a.indexOf('\t'))), Long.parseLong(b.substring(0, b.indexOf('\t')))));
        for (String line : all) out.append(line).append('\n');
        return out.toString();
    }

    /**
     * CAPTURE BUILD ONLY (capture 3). The extra 0x72 battery read a development capture asks between the 0x71 reads, pure
     * and on one clock (elapsed ms), exactly the read Volt's battery poll already sends (Protocol.frame(CMD, null)).
     * - Only while the 0x71 loop wants reads and a capture runs; never while a write is in flight (writeBusy); never while
     *   the 0x71 read is queued or out (speedBusy), and BleController holds the 0x71 read while this one is queued or out
     *   (busy()), so the two alternate with one read on the link at a time.
     * - One at a time; the next no sooner than PERIOD_MS after the previous ask. Unanswered ANSWER_TIMEOUT_MS: a miss.
     * - Stops for the rest of the link after MISSES_TO_STOP misses in a row or an error status.
     * - Its replies are captured but not fed to the readings (BleController.fastFrame), so what the app shows stays on the
     *   pushes and the 2 s battery poll as before; a reply shared with the poll's own 0x72 (send()'s duplicate check) is fed.
     */
    static final class BatteryReads {
        static final int CMD = 0x72;
        static final long PERIOD_MS = 350;
        static final long ANSWER_TIMEOUT_MS = 1000;
        static final int MISSES_TO_STOP = 3;

        private boolean outstanding, shared, stopped;
        private long askedMs = -1;
        private int missesInRow;
        private long reads, answers, misses;

        /** A new link: everything starts again. */
        void reset() { outstanding = shared = stopped = false; askedMs = -1; missesInRow = 0; reads = answers = misses = 0; }
        /** The link ended or its pending work was cancelled: nothing is out any more (the counts and stop stay). */
        void cancel() { outstanding = shared = false; }

        /**
         * Whether to ask for a 0x72 now. wanted: the 0x71 loop's wanted() with the capture; allowed: the read policy still
         * sends 0x72 on this link.
         */
        boolean due(boolean capture, boolean wanted, boolean allowed, boolean writeBusy, boolean speedBusy, long nowMs) {
            if (!capture || !wanted || !allowed || stopped || writeBusy || speedBusy || outstanding) return false;
            return askedMs < 0 || nowMs - askedMs >= PERIOD_MS;
        }
        /** A read went to the radio (BleController.pump). shared: the battery poll's own 0x72 joined it in the queue. */
        void asked(long nowMs, boolean shared) { outstanding = true; this.shared = shared; askedMs = nowMs; reads++; }
        boolean outstanding() { return outstanding; }
        /** True while this read is out: the 0x71 read waits for it. */
        boolean busy() { return outstanding; }
        boolean stopped() { return stopped; }

        /** An unanswered read past ANSWER_TIMEOUT_MS is a miss; true when this call counted one. */
        boolean expire(long nowMs) {
            if (!outstanding || nowMs - askedMs < ANSWER_TIMEOUT_MS) return false;
            outstanding = shared = false; misses++;
            if (++missesInRow >= MISSES_TO_STOP) stopped = true;
            return true;
        }
        /** While this read is out: whether it is also the battery poll's own read (so the readings take its reply). */
        boolean shared() { return outstanding && shared; }
        /**
         * A 0x72 reply while this read is out takes it (true). With none out it is the battery poll's own: false, and it
         * goes on as before.
         */
        boolean answered(int status, long nowMs) {
            if (!outstanding) return false;
            outstanding = shared = false; answers++; missesInRow = 0;
            if (status != 0) stopped = true;
            return true;
        }
        long reads() { return reads; }
        long answers() { return answers; }
        long misses() { return misses; }
    }
}
