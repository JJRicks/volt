package com.jjricks.volt;

/**
 * What a lock switch shows while a lock change waits (owner, Dec 10 2026: the lock is honest on both apps). No switch names
 * a state the scooter hasn't confirmed: while a tap waits (held by LockTapQueue for a complete stop or a post-connect gate,
 * or sent and waiting for the readback) the compact switch (Home's lock bar, Clean Home's, riding mode's) says Updating…
 * in the confirmed state's colours, with the knob on the asked side (MainActivity.LockControl), and its spinner after a
 * second (PendingControl). Only a readback brings the word Locked or Unlocked. A refusal, a timeout, a tap back or a
 * dropped link clears the wait, so the confirmed or last-known words return at once. TalkBack keeps the confirmed state
 * and hears Updating… as its state.
 *
 * Display only: it reads the queue's state and never changes it, so what is sent, and when, is LockTapQueue's alone.
 */
final class LockWaitLook {
    private LockWaitLook() {}

    /** The compact switch's word; NONE where the switch has no state to name (MainActivity draws Unavailable there). */
    enum Word { UPDATING, LOCKED, UNLOCKED, NONE }

    /** TalkBack's state for the switch. */
    enum Spoken { UPDATING, LOCKED, UNLOCKED, UNAVAILABLE }

    /**
     * A lock change waits: the link is ready, and a tap waits in the queue (held or sent) or a lock write is in flight
     * (an automatic one, or a tap from before a recreated activity: the write remembers it, the new queue doesn't).
     */
    static boolean waiting(boolean ready, boolean queued, boolean lockWrite) { return ready && (queued || lockWrite); }

    /**
     * The state the switch's colours show (track, stroke, thumb, padlock, word): the confirmed one while a change waits,
     * else the knob's side (the same thing then: only a waiting tap moves the knob off the confirmed side).
     */
    static Boolean colours(Boolean confirmed, Boolean knob, boolean waiting) { return waiting ? confirmed : knob; }

    /** The compact switch's word: Updating… while a change waits, else the confirmed state's. */
    static Word compactWord(Boolean confirmed, boolean waiting) {
        if (waiting) return Word.UPDATING;
        return confirmed == null ? Word.NONE : confirmed ? Word.LOCKED : Word.UNLOCKED;
    }

    /**
     * TalkBack's state: Unavailable with no state or only a saved one (no live link), Updating… while a change waits,
     * else the confirmed state. The content description says the confirmed state throughout (MainActivity).
     */
    static Spoken spoken(Boolean confirmed, boolean saved, boolean waiting) {
        if (confirmed == null || saved) return Spoken.UNAVAILABLE;
        if (waiting) return Spoken.UPDATING;
        return confirmed ? Spoken.LOCKED : Spoken.UNLOCKED;
    }

    /** What TalkBack's description offers after the confirmed state (a live one; MainActivity says the rest). */
    enum Hint {
        /** "Double-tap or slide to lock/unlock": a tap is taken (nothing waits, or only a lock write with no tap in the queue). */
        CHANGE,
        /** "Double-tap to cancel unlocking/locking": a tap toward the other side waits unsent, and a tap back takes it back. */
        CANCEL,
        /** "Waiting for the scooter to unlock/lock": that tap has gone out; a tap does nothing until the readback settles it. */
        SENT
    }

    /**
     * TalkBack's hint while the state is live. asked is the queue's waiting tap (null with none), sent whether it has gone
     * out (LockTapQueue.request refuses taps then). Only a tap toward the side not confirmed can be cancelled or awaited:
     * one the readback already matches is settling, and a tap then is taken as usual. A disabled switch (Widgets edit
     * mode) takes no tap, so it never offers Cancel: it keeps the usual words, and TalkBack says it's disabled.
     */
    static Hint hint(Boolean confirmed, boolean enabled, boolean waiting, Boolean asked, boolean sent) {
        if (confirmed == null || !waiting || asked == null || asked.equals(confirmed)) return Hint.CHANGE;
        if (!enabled) return Hint.CHANGE;
        return sent ? Hint.SENT : Hint.CANCEL;
    }
}
