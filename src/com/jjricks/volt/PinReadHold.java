package com.jjricks.volt;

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
        /** set()'s completion, carried to the change's real outcome; null for the switches. */
        final Consumer<Boolean> completion;

        Change(String key, int value, MutationGate.Origin origin, int generation, long token, long startedMs, Consumer<Boolean> completion) {
            this.key = key; this.value = value; this.origin = origin; this.generation = generation; this.token = token; this.startedMs = startedMs;
            this.completion = completion;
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

    /** Remembers the change (only after tap() said HOLD); the controller reads the PIN state unless a read is on its way. */
    Change hold(String key, int value, MutationGate.Origin origin, int generation, long now, Consumer<Boolean> completion) {
        if (held != null) throw new IllegalStateException();
        held = new Change(key, value, origin, generation, ++sequence, now, completion);
        return held;
    }

    /** A fresh PIN read arrived on this link: the change to run now (no longer waiting), else null. Once only. */
    Change release(int generation) {
        if (held == null || held.generation != generation) return null;
        Change c = held; held = null; return c;
    }

    /** The wait ends with nothing sent: the dropped change (to complete with false and say why), else null. */
    Change drop() { Change c = held; held = null; return c; }

    /** Whether this change (by its token) is still the one waiting. */
    boolean waiting(long token) { return held != null && held.token == token; }

    /** The backstop for one change: drops it only while it is still the one waiting. */
    Change expire(long token) { return waiting(token) ? drop() : null; }

    /** Whether a fresh PIN read shows the PIN already as asked (on: 1, off: 0), so nothing is sent. */
    static boolean pinAlreadyInPlace(ScooterCommands.PinState s, int value) {
        return s != null && s.status == 0 && s.enabled != null && s.enabled == (value == 1);
    }
}
