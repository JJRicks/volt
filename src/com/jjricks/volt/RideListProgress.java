package com.jjricks.volt;

/**
 * The rides list's loading line under its placeholder rows (RidesScreen.showHistorySkeleton): "Reading rides… N of M",
 * as the iPhone's RideLoadingLine shows it. One per load. The reading thread reports through {@link #read}; the screen
 * asks {@link #shown} at most every {@link #TICK_MS}. Pure Java, no Android.
 * <ul>
 * <li>Nothing until the load has run {@link #DELAY_MS}, so a quick load never shows it; nothing before the rides are
 *     counted.</li>
 * <li>The count never goes backwards and never passes the total.</li>
 * </ul>
 */
final class RideListProgress implements RideStore.ListProgress {
    /** A quick load never shows the line (the iPhone's RideLoadingLine.delayMs). */
    static final long DELAY_MS = 1500;
    /** The line changes at most four times a second (the iPhone's TimelineView period). */
    static final long TICK_MS = 250;
    /** The longest count the line keeps room for from the start (the iPhone's 8888 of 8888). */
    static final long ROOM = 8888;

    private final long startedMs;
    private int done, total;

    RideListProgress(long startedMs) { this.startedMs = startedMs; }

    /** From the reading thread: done journals of total. A lower count than one already given is ignored. */
    @Override public synchronized void read(int done, int total) {
        if (total < 0 || done < 0) return;
        this.total = total;
        this.done = Math.max(this.done, Math.min(done, total));
    }

    /** {done, total} to show at nowMs, or null while the load is younger than DELAY_MS or nothing is counted yet. */
    synchronized int[] shown(long nowMs) {
        if (nowMs - startedMs < DELAY_MS || total <= 0) return null;
        return new int[] {done, total};
    }
}
