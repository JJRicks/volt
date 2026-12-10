package com.jjricks.volt;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Paths;

/**
 * The lock is honest (owner, Dec 10 2026): while a lock change waits, no switch names the state it asked for. Every row of
 * the decision table (LockWaitLook), then each way a wait starts and ends, played through LockTapQueue as
 * MainActivity.pumpLockQueue drives it, with the look read on every redraw: the word is Updating… while waiting, the
 * colours are the confirmed state's, the knob is on the asked side, and only a readback brings the new word. Reading the
 * look never changes what is sent: one tap sends exactly one lock command.
 */
public final class LockWaitLookTest {
    private static int checks;
    private static final LockWaitLook.Word UPDATING = LockWaitLook.Word.UPDATING, LOCKED = LockWaitLook.Word.LOCKED,
            UNLOCKED = LockWaitLook.Word.UNLOCKED, NONE = LockWaitLook.Word.NONE;

    public static void main(String[] args) throws Exception {
        table();
        heldWhileRolling();
        heldThenNeverStill();
        sentThenConfirmed();
        sentThenNotConfirmed();
        refusedAtTheGate();
        takenBack();
        linkDrop();
        homeHeldShownInRidingMode();
        automaticWrite();
        oneTapOneCommand();
        talkBackHint();
        if (args.length > 0) source(args[0], args.length > 1 ? args[1] : null);
        System.out.println("LockWaitLookTest: " + checks + " checks passed");
    }

    /** The decision table itself, every input. */
    private static void table() {
        for (boolean ready : new boolean[] {true, false})
            for (boolean queued : new boolean[] {true, false})
                for (boolean write : new boolean[] {true, false})
                    require(LockWaitLook.waiting(ready, queued, write) == (ready && (queued || write)),
                            "waiting: ready " + ready + ", queued " + queued + ", write " + write);
        Boolean[] states = {Boolean.TRUE, Boolean.FALSE, null};
        for (Boolean confirmed : states)
            for (Boolean knob : states) {
                require(eq(LockWaitLook.colours(confirmed, knob, true), confirmed), "waiting: the confirmed colours (" + confirmed + "/" + knob + ")");
                require(eq(LockWaitLook.colours(confirmed, knob, false), knob), "settled: the knob's colours (" + confirmed + "/" + knob + ")");
            }
        for (Boolean confirmed : states) {
            require(LockWaitLook.compactWord(confirmed, true) == UPDATING, "waiting: Updating… whatever the state (" + confirmed + ")");
            require(LockWaitLook.compactWord(confirmed, false) == (confirmed == null ? NONE : confirmed ? LOCKED : UNLOCKED), "settled: the confirmed word (" + confirmed + ")");
        }
        require(LockWaitLook.spoken(true, false, false) == LockWaitLook.Spoken.LOCKED, "TalkBack: locked");
        require(LockWaitLook.spoken(false, false, false) == LockWaitLook.Spoken.UNLOCKED, "TalkBack: unlocked");
        require(LockWaitLook.spoken(true, false, true) == LockWaitLook.Spoken.UPDATING && LockWaitLook.spoken(false, false, true) == LockWaitLook.Spoken.UPDATING,
                "TalkBack: Updating… as the state while waiting");
        for (boolean waiting : new boolean[] {true, false}) {
            require(LockWaitLook.spoken(null, false, waiting) == LockWaitLook.Spoken.UNAVAILABLE, "TalkBack: no state is unavailable");
            require(LockWaitLook.spoken(true, true, waiting) == LockWaitLook.Spoken.UNAVAILABLE && LockWaitLook.spoken(false, true, waiting) == LockWaitLook.Spoken.UNAVAILABLE,
                    "TalkBack: a saved state is unavailable");
        }
    }

    /** Riding mode: Lock tapped while rolling, held, then sent at the stop and confirmed. */
    private static void heldWhileRolling() {
        Scooter s = new Scooter(false);
        s.stoppedOnly = true; s.still = false;
        require(s.tap(true, 0), "a riding tap is taken");
        for (long t = 0; t <= 4000; t += 100) { s.pump(t); s.look("held for a stop", UPDATING, false, true); }
        require(s.sends == 0, "nothing goes out while rolling");
        s.still = true; s.pump(4100);
        require(s.sends == 1, "the stop sends it");
        for (long t = 4100; t <= 4900; t += 100) { s.pump(t); s.look("sent, waiting for the readback", UPDATING, false, true); }
        s.readback(true); s.pump(5000);
        s.look("confirmed", LOCKED, true, true);
        require(s.sends == 1, "one tap, one command");
    }

    /** Held while rolling and never still: back after HOLD_MS, the confirmed word at once, nothing sent. */
    private static void heldThenNeverStill() {
        Scooter s = new Scooter(true);
        s.stoppedOnly = true; s.still = false;
        s.tap(false, 0);
        for (long t = 0; t <= LockTapQueue.HOLD_MS; t += 250) { s.pump(t); s.look("held", UPDATING, true, false); }
        s.pump(LockTapQueue.HOLD_MS + 1);
        require(s.reverts == 1 && s.sends == 0, "the hold ends: put back, nothing sent");
        s.look("timed out", LOCKED, true, true);
    }

    /** Home: sent at once, the readback is slow, then it confirms. */
    private static void sentThenConfirmed() {
        Scooter s = new Scooter(true);
        s.tap(false, 0); s.pump(0);
        require(s.sends == 1, "Home's tap with the gate open goes out at once");
        for (long t = 0; t < 3000; t += 100) { s.pump(t); s.look("sent", UPDATING, true, false); }
        s.readback(false); s.pump(3000);
        s.look("confirmed", UNLOCKED, false, false);
    }

    /** Sent, the scooter never confirms: back with the confirmed word at once. */
    private static void sentThenNotConfirmed() {
        Scooter s = new Scooter(false);
        s.tap(true, 0); s.pump(0);
        s.pump(1000); s.look("sent", UPDATING, false, true);
        s.writeEnds(); s.pump(3500);
        require(s.reverts == 1 && s.sends == 1, "not confirmed: put back, nothing more sent");
        s.look("not confirmed", UNLOCKED, false, false);
    }

    /** The send is refused at the gate (riding, a warning): the confirmed word at once. */
    private static void refusedAtTheGate() {
        Scooter s = new Scooter(false);
        s.refuseSet = true;
        s.tap(true, 0); s.look("before the first look", UPDATING, false, true);
        s.pump(0);
        require(s.sends == 1 && !s.q.waiting(), "the refused send clears the wait");
        s.look("refused", UNLOCKED, false, false);
    }

    /** A tap back before it went out takes it back: the confirmed word at once, nothing sent. */
    private static void takenBack() {
        Scooter s = new Scooter(false);
        s.gate = LockTapQueue.Gate.WAIT;
        s.tap(true, 0); s.pump(0); s.look("held behind a post-connect write", UPDATING, false, true);
        require(s.tap(false, 200), "the tap back is taken");
        s.pump(200);
        s.look("taken back", UNLOCKED, false, false);
        require(s.sends == 0, "nothing sent");
    }

    /** The link drops mid-wait: nothing waits once it isn't ready, and the queue puts the tap back. */
    private static void linkDrop() {
        Scooter s = new Scooter(true);
        s.tap(false, 0); s.pump(0);
        s.drop();
        require(!s.waiting(), "not ready: no wait is shown");
        s.pump(100);
        require(s.reverts == 1 && !s.q.waiting(), "the drop puts the tap back");
        s.ready = true; s.pump(200);
        s.look("after the drop", LOCKED, true, true);
    }

    /**
     * Android has one queue for every switch: a Home tap held behind a post-connect write is what riding mode's switch
     * draws too, so it reads Updating… there (#1063 follow-up (1), which the iPhone needed separately).
     */
    private static void homeHeldShownInRidingMode() {
        Scooter s = new Scooter(false);
        s.gate = LockTapQueue.Gate.WAIT;
        s.tap(true, 0); s.pump(0);
        // Both switches read the same queue: the same look.
        s.look("Home's switch", UPDATING, false, true);
        s.look("riding mode's switch", UPDATING, false, true);
        s.gate = LockTapQueue.Gate.OPEN; s.pump(300);
        require(s.sends == 1, "it goes out once the gate opens");
        s.readback(true); s.pump(600);
        s.look("confirmed", LOCKED, true, true);
    }

    /** A lock write with no tap in this queue (automatic, or from before a recreated activity): Updating…, knob unmoved. */
    private static void automaticWrite() {
        Scooter s = new Scooter(true);
        s.lockWrite = true;
        s.look("a lock write in flight", UPDATING, true, true);
        s.lockWrite = false;
        s.look("settled", LOCKED, true, true);
    }

    /**
     * One tap, exactly one command, however many times the look is read between the queue's steps: the look only reads
     * waiting() and shown(). Played for a riding tap held for a stop and a Home tap behind a post-connect write.
     */
    private static void oneTapOneCommand() {
        for (boolean riding : new boolean[] {true, false}) {
            Scooter s = new Scooter(false);
            s.stoppedOnly = riding; s.still = !riding; s.gate = riding ? LockTapQueue.Gate.OPEN : LockTapQueue.Gate.WAIT;
            s.tap(true, 0);
            for (long t = 0; t <= 6000; t += 50) {
                if (t == 2000) { s.still = true; s.gate = LockTapQueue.Gate.OPEN; }
                if (t == 4000) s.readback(true);
                for (int i = 0; i < 20; i++) s.waiting();
                s.pump(t);
            }
            require(s.sends == 1, (riding ? "riding" : "Home") + ": one tap sent " + s.sends + " commands");
            s.look("confirmed", LOCKED, true, true);
        }
    }

    /**
     * TalkBack's hint follows the queue (the waiting-state hint, #1065 builder note): an unsent tap toward the other side
     * offers Cancel, and a tap back does take it back; a sent one offers nothing, and a tap then changes nothing; with no
     * tap waiting (settled, or a lock write with no tap here) the usual offer. Every row of the table, then played through.
     */
    private static void talkBackHint() {
        Boolean[] sides = {Boolean.TRUE, Boolean.FALSE, null};
        for (Boolean confirmed : sides)
            for (Boolean asked : sides)
                for (boolean waiting : new boolean[] {true, false})
                    for (boolean sent : new boolean[] {true, false})
                        for (boolean enabled : new boolean[] {true, false}) {
                            LockWaitLook.Hint hint = LockWaitLook.hint(confirmed, enabled, waiting, asked, sent);
                            boolean toOther = confirmed != null && asked != null && !asked.equals(confirmed);
                            LockWaitLook.Hint expected = enabled && waiting && toOther ? (sent ? LockWaitLook.Hint.SENT : LockWaitLook.Hint.CANCEL) : LockWaitLook.Hint.CHANGE;
                            require(hint == expected, "hint: confirmed " + confirmed + ", asked " + asked + ", waiting " + waiting + ", sent " + sent + ", enabled " + enabled + " gave " + hint);
                            if (!enabled) require(hint != LockWaitLook.Hint.CANCEL, "a disabled switch never offers Cancel");
                        }
        Scooter held = new Scooter(false);
        held.gate = LockTapQueue.Gate.WAIT;
        require(hintOf(held) == LockWaitLook.Hint.CHANGE, "settled: the usual offer");
        held.tap(true, 0); held.pump(0);
        require(hintOf(held) == LockWaitLook.Hint.CANCEL, "held behind a post-connect write: cancel");
        require(held.tap(false, 100), "the double-tap the hint offers is taken");
        held.pump(100);
        require(!held.q.waiting() && held.sends == 0 && hintOf(held) == LockWaitLook.Hint.CHANGE, "cancelled: nothing sent, the usual offer");
        Scooter sent = new Scooter(true);
        sent.tap(false, 0);
        require(hintOf(sent) == LockWaitLook.Hint.CANCEL, "before the first look: cancel");
        sent.pump(0);
        require(sent.sends == 1 && hintOf(sent) == LockWaitLook.Hint.SENT, "sent: waiting for the scooter");
        require(!sent.tap(true, 100) && sent.q.waiting(), "a tap once sent changes nothing, as the hint says");
        sent.readback(false); sent.pump(200);
        require(hintOf(sent) == LockWaitLook.Hint.CHANGE, "confirmed: the usual offer");
        Scooter riding = new Scooter(false);
        riding.stoppedOnly = true; riding.still = false;
        riding.tap(true, 0); riding.pump(0);
        require(hintOf(riding) == LockWaitLook.Hint.CANCEL, "riding, held for a stop: cancel");
        require(LockWaitLook.hint(riding.confirmed, false, riding.waiting(), riding.q.target(), riding.q.isSent()) == LockWaitLook.Hint.CHANGE,
                "held, but the switch is disabled (Widgets edit mode): no cancel offered");
        Scooter automatic = new Scooter(true);
        automatic.lockWrite = true;
        require(automatic.waiting() && hintOf(automatic) == LockWaitLook.Hint.CHANGE, "a lock write with no tap here: the usual offer");
        Scooter dropped = new Scooter(true);
        dropped.tap(false, 0); dropped.drop();
        require(hintOf(dropped) == LockWaitLook.Hint.CHANGE, "not ready: nothing waits, so no cancel");
    }

    private static LockWaitLook.Hint hintOf(Scooter s) { return LockWaitLook.hint(s.confirmed, true, s.waiting(), s.q.target(), s.q.isSent()); }

    /**
     * The source: LockControl's look reads the queue and never steps it, the waiting flag is set just before update, and
     * LockWaitLook never names the queue.
     */
    private static void source(String mainPath, String lookPath) throws Exception {
        String main = new String(Files.readAllBytes(Paths.get(mainPath)), StandardCharsets.UTF_8);
        int from = main.indexOf("private final class LockControl extends View"), to = main.indexOf("@Override public void connect()", from);
        require(from > 0 && to > from, "LockControl found");
        String control = main.substring(from, to);
        for (String step : new String[] {"lockQueue.step(", "lockQueue.sent(", "lockQueue.refused(", "lockQueue.reject(", "lockQueue.untilStill(", "lockQueue.stoppedGateClosed(", "lockQueue.sending(", "ble.set("})
            require(!control.contains(step), "LockControl never calls " + step);
        require(main.contains("boolean lockWaiting=LockWaitLook.waiting(ready,lockQueue.waiting(),\"lock\".equals(pending));")
                && main.indexOf("lockControl.setWaiting(lockWaiting);") > 0
                && main.indexOf("lockControl.setWaiting(lockWaiting);") < main.indexOf("lockControl.update(shownLock,")
                && main.contains("lockControl.pending(lockWaiting,"), "the wait is the spinner's, set before update");
        require(control.contains("Boolean look=LockWaitLook.colours(this.value,value,waiting);")
                && control.contains("LockWaitLook.Word state=LockWaitLook.compactWord(this.value,waiting);")
                && control.contains("LockWaitLook.spoken(locked,saved,waiting)"), "LockControl draws and says the look");
        require(control.contains("LockWaitLook.hint(locked,enabled,waiting,lockQueue.target(),lockQueue.isSent())"), "LockControl's hint follows the queue and the switch's enabled state");
        if (lookPath != null) {
            String look = new String(Files.readAllBytes(Paths.get(lookPath)), StandardCharsets.UTF_8);
            require(!look.contains("LockTapQueue q") && !look.contains("lockQueue") && !look.contains(".step(") && !look.contains(".sent("), "LockWaitLook takes values, never the queue");
        }
    }

    /**
     * The queue as MainActivity.pumpLockQueue drives it (the same calls in the same order), a scooter that confirms on
     * readback(), and the look the switch draws from waiting() and shown().
     */
    private static final class Scooter {
        final LockTapQueue q = new LockTapQueue();
        Boolean confirmed;
        boolean ready = true, lockWrite, stoppedOnly, still = true, refuseSet, controlsShown = true;
        LockTapQueue.Gate gate = LockTapQueue.Gate.OPEN;
        int sends, reverts;

        Scooter(boolean locked) { confirmed = locked; }

        boolean tap(boolean target, long now) { return q.request(confirmed, target, now, stoppedOnly); }

        /** pumpLockQueue: the stopped gate, the complete stop, the lock's gate, then step. */
        void pump(long now) {
            if (!q.waiting()) return;
            if (ready && q.stoppedGateClosed(controlsShown, "moving") == LockTapQueue.Action.REVERT) { reverts++; return; }
            if (ready) {
                LockTapQueue.Action held = q.untilStill(now, still, "moving");
                if (held == LockTapQueue.Action.HOLD) return;
                if (held == LockTapQueue.Action.REVERT) { reverts++; return; }
            }
            LockTapQueue.Action action = q.step(now, ready, confirmed, lockWrite, gate);
            if (action == LockTapQueue.Action.SEND) {
                q.sending(true);
                q.sent(); sends++;
                if (refuseSet) q.refused(); else lockWrite = true;
                q.sending(false);
            } else if (action == LockTapQueue.Action.REVERT) reverts++;
        }

        void readback(boolean locked) { confirmed = locked; lockWrite = false; }
        void writeEnds() { lockWrite = false; }
        /** The link drops: BleController drops the write in flight with it. */
        void drop() { ready = false; lockWrite = false; }
        boolean waiting() { return LockWaitLook.waiting(ready, q.waiting(), lockWrite); }

        /** What the switch shows now: its word, its colours (true: locked) and its knob's side. */
        void look(String when, LockWaitLook.Word word, boolean colours, boolean knob) {
            boolean waiting = waiting();
            Boolean shown = q.shown(confirmed);
            require(LockWaitLook.compactWord(confirmed, waiting) == word, when + ": the word is " + LockWaitLook.compactWord(confirmed, waiting) + ", not " + word);
            require(eq(LockWaitLook.colours(confirmed, shown, waiting), colours), when + ": the colours");
            require(eq(shown, knob), when + ": the knob's side");
            // The rule itself: a word naming a state names the confirmed one.
            LockWaitLook.Word w = LockWaitLook.compactWord(confirmed, waiting);
            require(w == UPDATING || w == NONE || (w == LOCKED) == Boolean.TRUE.equals(confirmed), when + ": never the asked state's word");
            require(!waiting || eq(LockWaitLook.colours(confirmed, shown, true), confirmed), when + ": waiting shows the confirmed colours");
        }
    }

    private static boolean eq(Boolean a, Boolean b) { return a == null ? b == null : a.equals(b); }
    private static void require(boolean condition, String message) { checks++; if (!condition) throw new AssertionError(message); }
}
