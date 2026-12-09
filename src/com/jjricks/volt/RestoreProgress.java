package com.jjricks.volt;

import java.io.FilterInputStream;
import java.io.FilterOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.concurrent.atomic.AtomicLong;

/**
 * How far one of the Restore screen's waits has got (2.0.9): opening the file, the review, or the restore itself. The
 * backup engine (BackupArchive, BackupTransaction) reports from its worker threads; the screen reads {@link #now} about
 * ten times a second. Pure Java, so the core tests drive it.
 *
 * The rules (the iPhone mirrors them):
 * - Each wait is one bar, from empty to full.
 * - The engine plans the steps still ahead, each with a weight: about how long it takes, from the sizes it knows. Planning
 *   again later (once the backup's own list of contents is read) splits only what is left of the bar.
 * - A step fills its share by what it has done of its total (bytes or items). When the next planned step starts, every
 *   step before it counts in full, so a skipped step jumps ahead and the bar never moves back.
 * - A step the plan doesn't list shows its words, and the bar holds where it is.
 * - A step with no total (a database check) has no count: the screen shows its words and a moving bar.
 */
final class RestoreProgress {
    /** The steps; each has its words on the screen (BackupActivity). Several plan entries may share one. */
    static final int IDLE = 0, UNPACKING = 1, RIDES = 2, CHARGES = 3, HISTORY = 4, MATCHING = 5, SAFETY_COPY = 6, SAVING = 7;
    /** What a step's count shows: items (rides, files), bytes, or nothing (the bar still fills by it). */
    static final int ITEMS = 0, BYTES = 1, UNCOUNTED = 2;
    /** Reports nothing: the engine's calls cost nothing where no screen is waiting (tests, startup recovery). */
    static final RestoreProgress NONE = new RestoreProgress(false);

    /** What the screen shows at one moment. */
    static final class Now {
        final int step, unit; final long done, total; final double fraction; final int serial;
        Now(int step, int unit, long done, long total, double fraction, int serial) {
            this.step = step; this.unit = unit; this.done = done; this.total = total; this.fraction = fraction; this.serial = serial;
        }
        /** A count to show: a step with a known total that counts items or bytes. */
        boolean counted() { return total > 0 && unit != UNCOUNTED; }
    }

    private static final class Step {
        final int id, unit, entry, serial; final long total; final AtomicLong done;
        Step(int id, long total, int unit, int entry, int serial) { this(id, total, unit, entry, serial, new AtomicLong()); }
        /** The same step under a new plan: its count goes on (the work reporting into it keeps adding to this one). */
        Step(int id, long total, int unit, int entry, int serial, AtomicLong done) { this.id = id; this.total = total; this.unit = unit; this.entry = entry; this.serial = serial; this.done = done; }
    }

    /**
     * Weights are about how many milliseconds a step takes (only ratios count), from tests/RestoreTimingProbe on a
     * synthetic full backup (156 rides of 3.65 MB, 300 phone files, 20 charges) and kept round: unpacking inflates, writes
     * and syncs about 2 ms a megabyte; checking reads each ride's files and replays its journal on a few threads, about 2;
     * matching rewrites a journal for another scooter, about 4; the safety copy copies and syncs, about 2; a readings
     * history check about 5. An item counted rather than sized (comparing a ride with this phone, moving it in place)
     * takes about {@link #PER_ITEM} ms.
     */
    static long cost(int step, long bytes) {
        if (bytes <= 0) return 0;
        long perMegabyte = step == MATCHING ? 4 : step == HISTORY ? 5 : 2;
        return Math.max(1, bytes / 1000 * perMegabyte / 1000);
    }
    static final long PER_ITEM = 2;

    private final boolean on;
    private volatile long sourceBytes = -1;
    private int[] steps = new int[0];
    private long[] weights = new long[0];
    private double base, floor;
    /** The last planned entry started; -1 before the first. */
    private int cursor = -1;
    private boolean planned;
    private volatile Step current = new Step(IDLE, 0, UNCOUNTED, -1, 0);
    /** Tests (RestoreProgressTest): each step as it ends, {id, done, total, unit}, when set. */
    java.util.List<long[]> trail;

    RestoreProgress() { this(true); }
    private RestoreProgress(boolean on) { this.on = on; }

    /** The size of the chosen file, when its provider tells: decrypting it fills the first part of the bar by it. */
    void source(long bytes) { sourceBytes = bytes; }
    long sourceBytes() { return sourceBytes; }

    /** True once a plan was given: the review's own plan stays out of the restore's (BackupTransaction plans first). */
    synchronized boolean planned() { return planned; }

    /** Splits what is left of the bar among these steps, in order, by weight (any unit; only ratios count). */
    synchronized void plan(int[] ids, long[] shares) {
        if (!on) return;
        if (ids.length != shares.length) throw new IllegalArgumentException();
        floor = base = Math.max(floor, fraction(current));
        steps = ids.clone(); weights = shares.clone(); planned = true; cursor = -1;
        current = new Step(current.id, current.total, current.unit, -1, current.serial, current.done);
    }

    /** Starts the next planned entry for this step (or an unplanned step: words only). A total of 0 or less: no count. */
    synchronized void step(int id, long total, int unit) {
        if (!on) return;
        Step was = current;
        if (trail != null) trail.add(new long[]{was.id, was.done.get(), was.total, was.unit});
        floor = Math.max(floor, fraction(was));
        int entry = -2 - cursor;
        for (int i = cursor + 1; i < steps.length; i++) if (steps[i] == id) { entry = cursor = i; break; }
        current = new Step(id, total, unit, entry, was.serial + 1);
        floor = Math.max(floor, fraction(current));
    }

    /** Work done in the current step; any thread (the parallel checks report here). */
    void add(long amount) { if (on && amount > 0) current.done.addAndGet(amount); }

    /** The whole wait is done: the bar is full. */
    synchronized void finish() { if (on) { if (trail != null) trail.add(new long[]{current.id, current.done.get(), current.total, current.unit}); steps = new int[0]; weights = new long[0]; base = floor = 1; cursor = -1; current = new Step(IDLE, 0, UNCOUNTED, -1, current.serial + 1); } }

    /** What to show now; the fraction never goes back. */
    synchronized Now now() {
        Step s = current;
        floor = Math.max(floor, fraction(s));
        return new Now(s.id, s.unit, Math.min(s.done.get(), Math.max(0, s.total)), s.total, floor, s.serial);
    }

    /** The bar for this step's progress. An entry of -2-k is an unplanned step after planned entry k (-1: before any):
     * entries up to k count in full. */
    private double fraction(Step s) {
        double sum = 0, before = 0;
        for (long w : weights) sum += w;
        if (sum <= 0) return base;
        int whole = s.entry >= 0 ? s.entry : -1 - s.entry;
        for (int i = 0; i < whole && i < weights.length; i++) before += weights[i];
        if (s.entry >= 0 && s.total > 0) before += weights[s.entry] * Math.min(1.0, s.done.get() / (double) s.total);
        return Math.min(1.0, base + (1 - base) * before / sum);
    }

    /** Counts the bytes read through it into the current step (the encrypted file as it is decrypted). */
    InputStream counting(InputStream in) {
        if (!on) return in;
        return new FilterInputStream(in) {
            @Override public int read() throws IOException { int b = super.read(); if (b >= 0) add(1); return b; }
            @Override public int read(byte[] b, int off, int len) throws IOException { int n = super.read(b, off, len); if (n > 0) add(n); return n; }
            @Override public long skip(long n) throws IOException { long skipped = super.skip(n); add(skipped); return skipped; }
        };
    }

    /** Counts the bytes written through it into the current step (each file as it is unpacked). */
    OutputStream counting(OutputStream out) {
        if (!on) return out;
        return new FilterOutputStream(out) {
            @Override public void write(int b) throws IOException { out.write(b); add(1); }
            @Override public void write(byte[] b, int off, int len) throws IOException { out.write(b, off, len); add(len); }
        };
    }
}
