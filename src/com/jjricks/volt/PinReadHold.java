package com.jjricks.volt;

import java.util.ArrayDeque;
import java.util.Iterator;
import java.util.function.Consumer;

/**
 * One tap for the PIN and proximity unlock switches (2.0.8, docket item 5). Turning the handlebar PIN on or off, and
 * turning proximity unlock on, need a PIN read from the last 10 s (BleController.pinFresh). When the read is older, the
 * controller starts the read and remembers the change here; when the read comes back fresh, the change runs through
 * every usual check again (the gate, proximity first, already set, the frame builders) and only then goes out.
 *
 * Pure (no Android), so the JVM tests cover the rules. Nothing here writes. At most one change waits; it is released
 * once, by a fresh read on the link it was tapped on, and every other way a wait ends drops it with nothing sent.
 */
final class PinReadHold {
    static final String PIN = "pin";

    /** What a tap on either switch does. */
    enum Tap {
        /** Nothing waiting and the PIN state needs no read: the change's usual checks run now. */
        NOW,
        /** The PIN state is stale (or a read is on its way): remember the change and read; a read on its way counts. */
        HOLD,
        /** The same switch again while its change waits: the change is dropped and nothing is sent. */
        CANCEL,
        /** The other switch while a change waits: refused with the usual "wait" words; the waiting change stays. */
        WAIT,
        /** The change released by a fresh read, and the read is still not fresh: never trusted, never held again. */
        STALE
    }

    /** How a wait ended without a write. */
    enum End {
        /** The scooter answered the read with an error, or an answer that doesn't parse. */
        READ_FAILED,
        /** No answer within the read's own window. */
        READ_TIMED_OUT,
        /** The backstop: the read never went out or never ended (EXPIRY_MS). */
        EXPIRED,
        /** The same switch tapped again. */
        SECOND_TAP,
        /** The link closed: a disconnect, a drop, Bluetooth off, a pause or another scooter. */
        DISCONNECTED,
        /** The Security page closed (left, or built again), or Volt left the screen. */
        PAGE_LEFT
    }

    /**
     * The backstop's wait: the read's own 4.5 s answer window plus room for the queue ahead of it. The read's timeout
     * normally ends the wait first; this one ends a wait whose read never went out.
     */
    static final long EXPIRY_MS = 8_000;

    /** The remembered change. */
    static final class Change {
        final String key;
        final int value;
        /** Who asked (the switches: USER); the change runs again under the same origin. */
        final MutationGate.Origin origin;
        /** The link it was tapped on (BleController.generation): a read on another link never releases it. */
        final int generation;
        /** Identifies this change for its backstop. */
        final long token;
        /** Monotonic: when it was tapped. */
        final long startedMs;
        /**
         * The first PIN read whose answer may release it (Reads' sequence): the read on its way when it was tapped, else
         * the next one sent. An answer to an earlier read never releases it (#964 review, finding 1).
         */
        final long readSeq;
        /** set()'s completion, carried to the change's real outcome; null for the switches. */
        final Consumer<Boolean> completion;

        Change(String key, int value, MutationGate.Origin origin, int generation, long token, long startedMs, long readSeq, Consumer<Boolean> completion) {
            this.key = key; this.value = value; this.origin = origin; this.generation = generation; this.token = token; this.startedMs = startedMs;
            this.readSeq = readSeq; this.completion = completion;
        }
    }

    private Change held;
    private long sequence;

    /** The waiting change's key ("pin" or "proximity_key"), or null. */
    String key() { return held == null ? null : held.key; }
    /** When the waiting change was tapped, or 0. */
    long sinceMs() { return held == null ? 0 : held.startedMs; }

    /**
     * A tap on a switch. needsRead: the PIN state is not fresh or a PIN read is on its way (a proximity off never needs
     * one: ProximityFollowUp.pinReadFirst). resumed: this is the change a fresh read just released (release()).
     */
    Tap tap(String key, boolean needsRead, boolean resumed) {
        if (resumed) return needsRead ? Tap.STALE : Tap.NOW;
        if (held != null) return held.key.equals(key) ? Tap.CANCEL : Tap.WAIT;
        return needsRead ? Tap.HOLD : Tap.NOW;
    }

    /**
     * Remembers the change (only after tap() said HOLD); the controller reads the PIN state unless a read is on its way.
     * readSeq: the read it waits for (Change.readSeq).
     */
    Change hold(String key, int value, MutationGate.Origin origin, int generation, long now, long readSeq, Consumer<Boolean> completion) {
        if (held != null) throw new IllegalStateException();
        held = new Change(key, value, origin, generation, ++sequence, now, readSeq, completion);
        return held;
    }

    /**
     * A fresh PIN read arrived on this link, answering read {@code answered} (Reads.reply): the change to run now (no
     * longer waiting), else null. Once only, and only by an answer to its own read or a later one.
     */
    Change release(int generation, long answered) {
        if (!answeredBy(generation, answered)) return null;
        Change c = held; held = null; return c;
    }

    /** Whether an answer to read {@code answered} on this link is the waiting change's own read (or a later one). */
    boolean answeredBy(int generation, long answered) {
        return held != null && held.generation == generation && answered >= held.readSeq && held.readSeq > 0;
    }

    /** The wait ends with nothing sent: the dropped change (to complete with false and say why), else null. */
    Change drop() { Change c = held; held = null; return c; }

    /** Whether this change (by its token) is still the one waiting. */
    boolean waiting(long token) { return held != null && held.token == token; }

    /** The backstop for one change: drops it only while it is still the one waiting. */
    Change expire(long token) { return waiting(token) ? drop() : null; }

    /**
     * Which PIN read a 0x7a answer belongs to (#964 review, finding 1). The scooter's answers carry no number, so they are
     * matched to Volt's reads in order: an answer belongs to the oldest read still open. A read that timed out stays open
     * for LATE_MS, in case its answer comes late; an answer that belongs to it is ignored, so it can never release (or
     * end) a change that waits for a newer read. If that late answer never comes (the read was lost), the newer read's
     * answer is the one taken for it: the newer read then times out and its change ends unsent, saying so, never sent on
     * the wrong answer. A read whose answer may have been taken that way leaves no late window of its own when it times
     * out, so one lost read costs at most one retry. Pure. Each read carries its link (BleController.generation): an
     * answer on a new link never belongs to an old link's read, which is forgotten.
     */
    static final class Reads {
        /** How long after its timeout a read's late answer is still expected. */
        static final long LATE_MS = 6_000;
        /** At most this many reads open; the oldest go first (a backstop; reads go one at a time). */
        static final int MAX_OPEN = 8;
        /** An answer that belongs to a read that already timed out: ignored. */
        static final long LATE = -1;
        /** An answer with no read open: no read of Volt's asked for it. */
        static final long UNASKED = 0;

        private static final class Read {
            final long seq; final int link; long timedOutMs = -1; boolean ambiguous;
            Read(long seq, int link) { this.seq = seq; this.link = link; }
        }
        private final ArrayDeque<Read> open = new ArrayDeque<>();

        /**
         * Whether an answer is ignored: a late one (LATE), unless it is the acknowledged PIN write's own readback showing the
         * scooter as asked (#991 review). After a read that timed out, the write's readback answer is taken for that read's
         * late answer; ignoring it would report a change the scooter applied as not confirmed. Whichever read it answers,
         * it shows the PIN as asked, so it confirms the write; it still releases no waiting change (answeredBy: LATE never
         * does).
         */
        static boolean ignored(long answered, boolean ownReadback) { return answered == LATE && !ownReadback; }

        /** A PIN read went out on this link with this sequence number (increasing). */
        void sent(long seq, int link) {
            while (open.size() >= MAX_OPEN) open.removeFirst();
            open.addLast(new Read(seq, link));
        }

        /** Read seq got no answer within its window. One whose answer may already have been taken leaves no late window. */
        void timedOut(long seq, long now) {
            for (Iterator<Read> it = open.iterator(); it.hasNext(); ) {
                Read r = it.next();
                if (r.seq != seq || r.timedOutMs >= 0) continue;
                if (r.ambiguous) it.remove(); else r.timedOutMs = now;
                return;
            }
        }

        /** An answer arrived on this link: the read it answers (its sequence), LATE for a read that already timed out, or UNASKED. */
        long reply(long now, int link) {
            for (Iterator<Read> it = open.iterator(); it.hasNext(); ) {
                Read r = it.next();
                if (r.link != link || r.timedOutMs >= 0 && now - r.timedOutMs > LATE_MS) it.remove();
            }
            Read r = open.pollFirst();
            if (r == null) return UNASKED;
            if (r.timedOutMs < 0) return r.seq;
            // A late answer: the reads after it may have lost theirs to it if it was really lost.
            for (Read newer : open) newer.ambiguous = true;
            return LATE;
        }
    }

    /**
     * Whether Security, on screen, starts Volt's own PIN read by itself (owner's Ultra X, Dec 8: the page opened with the
     * PIN "Not read" and its switch disabled until Read PIN state was tapped). A read changes nothing on the scooter
     * (0x7a); it only makes the switches usable at once, and every change still waits for a fresh read of its own. It
     * reads once per visit and link, and never: while simulating (a simulated session sends nothing), before the link is
     * ready, for a scooter this phone isn't the owner of, when the PIN read isn't offered for the model, while riding,
     * when the state is already fresh, while a read is on its way, or while a change is in flight or waiting.
     */
    static boolean readOnOpen(boolean simulating, boolean ready, boolean owner, boolean offered, boolean riding, boolean fresh,
                              boolean reading, boolean busy, boolean readThisVisit) {
        return !simulating && ready && owner && offered && !riding && !fresh && !reading && !busy && !readThisVisit;
    }

    /** Whether a fresh PIN read shows the PIN already as asked (on: 1, off: 0), so nothing is sent. */
    static boolean pinAlreadyInPlace(ScooterCommands.PinState s, int value) {
        return s != null && s.status == 0 && s.enabled != null && s.enabled == (value == 1);
    }
}
