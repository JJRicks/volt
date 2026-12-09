package com.jjricks.volt;

import java.util.ArrayList;
import java.util.List;

/**
 * One tap for the PIN and proximity unlock switches (PinReadHold, 2.0.8 docket item 5): a change tapped on a stale PIN
 * read waits for Volt's own read and goes out once, after the usual checks, only on a fresh read. Every other end of
 * the wait sends nothing. BleController is Android-only, so its wiring is checked in its source (run from the app
 * directory), as ProximityFollowUpTest does.
 */
public final class PinReadHoldTest {
    private static int checks;
    private static final String PIN = "pin", NEAR = ProximityFollowUp.KEY;
    private static final MutationGate.Origin USER = MutationGate.Origin.USER;

    public static void main(String[] args) {
        staleThenOneTap();
        readInFlightCountsAsTheRead();
        freshTapRunsNow();
        readFails();
        readTimesOut();
        alreadyInPlace();
        disconnectMidWait();
        secondTap();
        otherSwitch();
        pageLeft();
        staleAfterReleaseNeverTrusted();
        backstop();
        anotherLinkNeverReleases();
        proximityOffNeverWaits();
        lateAnswerNeverSettlesARetry();
        lateAnswerWindow();
        lostReadCostsOneRetry();
        writeReadbackAfterALostRead();
        heldWaitsForItsOwnRead();
        pinAlreadyInPlaceSaysWhichWay();
        heldOutcomeAndSecondTapWiring();
        readOnOpen();
        controllerWiring();
        System.out.println("PinReadHoldTest: " + checks + " checks passed");
    }

    /** Stale read, one tap: HOLD (one read), then the fresh read releases it exactly once (one write). */
    private static void staleThenOneTap() {
        for (String key : new String[]{PIN, NEAR}) {
            PinReadHold h = new PinReadHold();
            check(h.tap(key, true, false) == PinReadHold.Tap.HOLD, key + ": a stale read holds the change");
            PinReadHold.Change c = h.hold(key, 1, USER, 7, 1_000, 1, null);
            check(key.equals(h.key()) && h.sinceMs() == 1_000, key + ": the Security page sees it as pending");
            PinReadHold.Change released = h.release(7, 1);
            check(released == c && released.value == 1 && released.origin == USER, key + ": the fresh read releases the same change");
            check(h.key() == null && h.release(7, 1) == null, key + ": released once only: a second read sends nothing more");
            check(h.tap(key, false, true) == PinReadHold.Tap.NOW, key + ": the released change runs its checks on the fresh state");
        }
        // Off is the same for the PIN.
        PinReadHold h = new PinReadHold();
        h.hold(PIN, 0, USER, 1, 0, 1, null);
        check(h.release(1, 1).value == 0, "PIN off waits and is released the same way");
    }

    /** A read already on its way (Read PIN state, or an earlier read) holds the change without asking again. */
    private static void readInFlightCountsAsTheRead() {
        PinReadHold h = new PinReadHold();
        // needsRead is !pinFresh()||pinReadPending: a fresh state with a read on its way still waits for that read.
        check(h.tap(PIN, true, false) == PinReadHold.Tap.HOLD, "A read on its way holds the change");
        h.hold(PIN, 1, USER, 1, 0, 1, null);
        check(h.tap(PIN, true, false) == PinReadHold.Tap.CANCEL, "A held change never asks for a second hold (or a second read)");
    }

    private static void freshTapRunsNow() {
        PinReadHold h = new PinReadHold();
        check(h.tap(PIN, false, false) == PinReadHold.Tap.NOW && h.key() == null, "A fresh read: the change's checks run now, nothing held");
        check(h.tap(NEAR, false, false) == PinReadHold.Tap.NOW, "Proximity on a fresh read: now");
    }

    /** The scooter refuses the read, or its answer doesn't parse: nothing is sent; completion says false. */
    private static void readFails() {
        List<Boolean> done = new ArrayList<>();
        PinReadHold h = new PinReadHold();
        h.hold(NEAR, 1, USER, 3, 0, 1, done::add);
        PinReadHold.Change c = h.drop();
        check(c != null && c.completion != null && h.key() == null && h.release(3, 1) == null, "A failed read drops the change; a later read never sends it");
    }

    private static void readTimesOut() {
        PinReadHold h = new PinReadHold();
        h.hold(PIN, 1, USER, 3, 0, 1, null);
        check(h.drop() != null && h.release(3, 1) == null, "A timed-out read drops the change; a late answer never sends it");
        check(h.drop() == null, "Dropping twice is harmless");
    }

    /** The fresh read shows the PIN already as asked: nothing to send. */
    private static void alreadyInPlace() {
        ScooterCommands.PinState on = pin(0, 1), off = pin(0, 0), refused = pin(5, -1);
        check(PinReadHold.pinAlreadyInPlace(on, 1) && !PinReadHold.pinAlreadyInPlace(on, 0), "PIN on read: on is in place, off is a change");
        check(PinReadHold.pinAlreadyInPlace(off, 0) && !PinReadHold.pinAlreadyInPlace(off, 1), "PIN off read: off is in place, on is a change");
        check(!PinReadHold.pinAlreadyInPlace(refused, 0) && !PinReadHold.pinAlreadyInPlace(refused, 1), "A refused read proves nothing");
        check(!PinReadHold.pinAlreadyInPlace(null, 1), "No read proves nothing");
    }

    private static void disconnectMidWait() {
        PinReadHold h = new PinReadHold();
        PinReadHold.Change c = h.hold(PIN, 1, USER, 4, 0, 1, null);
        check(h.drop() == c && h.release(4, 1) == null && h.release(5, 1) == null, "A disconnect drops it: no read on this or the next link sends it");
    }

    /** The same switch again: CANCEL, nothing sent, and no new read. */
    private static void secondTap() {
        for (String key : new String[]{PIN, NEAR}) {
            PinReadHold h = new PinReadHold();
            h.hold(key, 1, USER, 1, 0, 1, null);
            check(h.tap(key, true, false) == PinReadHold.Tap.CANCEL && h.tap(key, false, false) == PinReadHold.Tap.CANCEL,
                    key + ": a second tap cancels, fresh or not");
            h.drop();
            check(h.release(1, 1) == null, key + ": the cancelled change is never sent");
        }
    }

    /** The other switch while a change waits: refused as busy; the waiting change stays and still runs once. */
    private static void otherSwitch() {
        PinReadHold h = new PinReadHold();
        PinReadHold.Change c = h.hold(PIN, 1, USER, 1, 0, 1, null);
        check(h.tap(NEAR, false, false) == PinReadHold.Tap.WAIT && h.tap(NEAR, true, false) == PinReadHold.Tap.WAIT, "Proximity while the PIN waits: wait");
        check(h.key().equals(PIN) && h.release(1, 1) == c, "The PIN change still runs on the fresh read");
        h.hold(NEAR, 1, USER, 1, 0, 1, null);
        check(h.tap(PIN, true, false) == PinReadHold.Tap.WAIT, "The PIN while proximity waits: wait");
    }

    private static void pageLeft() {
        PinReadHold h = new PinReadHold();
        h.hold(NEAR, 1, USER, 1, 0, 1, null);
        check(h.drop() != null && h.release(1, 1) == null, "Leaving the page drops it; the read that follows sends nothing");
    }

    /** Released, yet the state is still not fresh: never trusted, never held (or read) again. */
    private static void staleAfterReleaseNeverTrusted() {
        PinReadHold h = new PinReadHold();
        check(h.tap(PIN, true, true) == PinReadHold.Tap.STALE && h.tap(NEAR, true, true) == PinReadHold.Tap.STALE, "A stale state after the read: STALE");
        check(h.key() == null, "STALE holds nothing");
    }

    private static void backstop() {
        PinReadHold h = new PinReadHold();
        PinReadHold.Change first = h.hold(PIN, 1, USER, 1, 0, 1, null);
        check(h.waiting(first.token) && h.expire(first.token) == first && h.key() == null, "The backstop drops a wait whose read never came");
        PinReadHold.Change second = h.hold(PIN, 0, USER, 1, 10, 1, null);
        check(second.token != first.token && h.expire(first.token) == null && h.key().equals(PIN), "An old backstop never drops a newer change");
        check(PinReadHold.EXPIRY_MS > 4_500, "The backstop waits past the read's own answer window");
        boolean threw = false;
        try { h.hold(NEAR, 1, USER, 1, 0, 1, null); } catch (IllegalStateException expected) { threw = true; }
        check(threw, "Never two changes waiting");
    }

    private static void anotherLinkNeverReleases() {
        PinReadHold h = new PinReadHold();
        h.hold(PIN, 1, USER, 8, 0, 1, null);
        check(h.release(9, 1) == null && h.key().equals(PIN), "A read on another link never releases it");
    }

    /** Proximity off never needs a PIN read (ProximityFollowUp.pinReadFirst), so it never waits. */
    private static void proximityOffNeverWaits() {
        PinReadHold h = new PinReadHold();
        check(h.tap(NEAR, ProximityFollowUp.pinReadFirst(0, false), false) == PinReadHold.Tap.NOW, "Proximity off on a stale read: now");
        check(h.tap(NEAR, ProximityFollowUp.pinReadFirst(1, false), false) == PinReadHold.Tap.HOLD, "Proximity on on a stale read: hold");
    }

    /** Where BleController and More apply the rules. Each fails on the code before one tap (it said "read first" and dropped the change). */
    private static void controllerWiring() {
        String ble = source("src/com/jjricks/volt/BleController.java"), more = source("src/com/jjricks/volt/MoreScreen.java");
        check(!ble.contains("M.blePinReadFirst()") && !ble.contains("M.bleProximityReadPin()"), "No \"read first\" line: the change waits instead");
        String enable = body(ble, "private void enablePin(boolean enabled,boolean resumed){");
        int held = enable.indexOf("whileHeld(request)"), gate = enable.indexOf("if(!gate(request))return;"),
                first = enable.indexOf("notice(M.blePinProximityFirst())"), tap = enable.indexOf("pinHold.tap(request.feature,!pinFresh()||pinReadPending,resumed)"),
                same = enable.indexOf("&&PinReadHold.pinAlreadyInPlace(pinState,value)"), begin = enable.indexOf("begin(request,");
        check(held >= 0 && held < gate && gate < first && first < tap && tap < same && same < begin,
                "enablePin: a waiting change's tap, then the gate, proximity first, the fresh-read rule, already set, then the write");
        check(enable.indexOf("holdForRead(request,null);return;") > tap && enable.indexOf("holdForRead(request,null);return;") < same, "A stale read holds; nothing is sent");
        check(enable.contains("if(tap!=PinReadHold.Tap.NOW){pinReadMissing();return;}"), "Anything but NOW sends nothing");
        String set = body(ble, "private boolean set(String key,int value,MutationGate.Origin origin,boolean force,Consumer<Boolean> completion,boolean resumed){");
        int setHeld = set.indexOf("if(proximity&&!resumed&&whileHeld(request))"), setCheck = set.indexOf("CapabilityResolver.Decision d=check(request);", Math.max(setHeld, 0)) /* past the simulator's own branch */,
                setTap = set.indexOf("pinHold.tap(key,ProximityFollowUp.pinReadFirst(value,pinFresh()&&!pinReadPending),resumed)"),
                setBuild = set.indexOf("ScooterCommands.setProximity(value==1,profile.role==0,bonded,pinState)");
        check(setHeld >= 0 && setHeld < setCheck && setCheck < setTap && setTap < setBuild, "set(): the waiting change's tap, the gate, the fresh-read rule, then the builder");
        check(set.contains("if(tap==PinReadHold.Tap.HOLD){holdForRead(request,completion);return false;}if(tap!=PinReadHold.Tap.NOW){pinReadMissing();return completed(completion,false);}"),
                "set(): a stale read holds; anything but NOW sends nothing");
        String resume = body(ble, "private void resumeHeld(PinReadHold.Change held){");
        check(resume.contains("enablePin(held.value==1,true)") && resume.contains("set(held.key,held.value,held.origin,false,held.completion,true)"),
                "The released change re-enters the tap's own path: every check runs again");
        int read = ble.indexOf("if(f.cmd==0x7a&&profile.role==0){pinReadPending=false;");
        String reply = read < 0 ? "" : ble.substring(read, ble.indexOf("// Release this scooter's reply", read));
        check(reply.contains("if(pinStateMs!=0&&pinState!=null&&pinState.status==0){PinReadHold.Change held=pinHold.release(generation,answered);if(held!=null)resumeHeld(held);}"),
                "Only a read that parsed with status 0 releases the change, on this link, answering its own read");
        check(reply.contains("endHeld(PinReadHold.End.READ_FAILED)") && reply.indexOf("endHeld(PinReadHold.End.READ_FAILED)") < reply.indexOf("pinHold.release(generation,answered)"),
                "A read that fails to parse drops the change before anything could release it");
        check(reply.contains("else if(pinHold.answeredBy(generation,answered)){if(pinStateMs!=0)pinStateUnavailable();endHeld(PinReadHold.End.READ_FAILED);}"), "A refused read drops it and says so");
        // #964 review, finding 1: every answer is matched to its read first; a late one touches nothing (no state, no release).
        int match = ble.indexOf("long answered=f.cmd==0x7a&&profile.role==0?pinReads.reply(now(),generation):PinReadHold.Reads.UNASKED;"),
                skip = ble.indexOf("if(PinReadHold.Reads.ignored(answered,ownPinReadback(f)))continue;");
        check(match >= 0 && skip > match && read > skip && ble.indexOf("\n", skip) < read && ble.indexOf("\n", ble.indexOf("\n", skip) + 1) > read,
                "A late answer is told apart first, and then touches nothing: no state, no pending flag, no release");
        int counted = ble.indexOf("if(cmd==0x7a){int link=generation;long read=pinReadSequence+1;pinReads.sent(read,link);handler.postDelayed(()->{if(link==generation)pinReads.timedOut(read,now());},4500);}");
        check(counted >= 0 && counted < ble.indexOf("long request=++pinReadSequence;", counted), "Every PIN read sent and timed out is counted on its link, with the number the read then takes");
        check(ble.contains("pinReadMissing();endHeld(PinReadHold.End.READ_TIMED_OUT);}},4500);"), "The read's timeout says so and drops it");
        check(ble.contains("endHeld(PinReadHold.End.DISCONNECTED);clearMutation();endCommandSession();pinState=null;"), "Every closed link drops it");
        check(ble.contains("pinHold.hold(request.feature,request.value,request.origin,generation,now(),reading?pinReadSequence:pinReadSequence+1,completion)"),
                "A held change waits for the read on its way, else the next one sent");
        check(ble.contains("if(left)applyHold();if(left)endHeld(PinReadHold.End.PAGE_LEFT);"), "Volt leaving the screen drops it");
        check(ble.contains("public void securityLeft(){endHeld(PinReadHold.End.PAGE_LEFT);heldOutcome=null;openReadLink=-1;}") && more.contains("if (pinRow != null && service() != null) service().ble.securityLeft();"),
                "Security closing drops it");
        String whileHeld = body(ble, "private boolean whileHeld(MutationGate.Request request){");
        check(whileHeld.contains("if(tap==PinReadHold.Tap.CANCEL){endHeld(PinReadHold.End.SECOND_TAP);return true;}")
                && whileHeld.contains("refused(request,CapabilityResolver.withReason(check(request),CapabilityResolver.Reason.BUSY))"),
                "A second tap cancels; the other switch is refused as busy");
        check(!whileHeld.contains("begin(") && !whileHeld.contains("send(") && !body(ble, "private void endHeld(PinReadHold.End why){").contains("begin("),
                "Ending a wait never writes");
        String hold = body(ble, "private void holdForRead(MutationGate.Request request,Consumer<Boolean> completion){");
        check(hold.contains("if(!reading&&!requestPinRead()){pinHold.drop();completed(completion,false);return;}") && !hold.contains("begin("),
                "Holding reads once (none when a read is on its way) and never writes; a refused read ends the wait");
        check(more.contains("String pending = s.ble.pending() != null ? s.ble.pending() : s.ble.heldChange();") && more.contains("busy = pending != null;"),
                "Security shows the waiting change as pending (spinner, switches held)");
    }

    /**
     * #964 review, finding 1: a read times out, the rider taps again (a second read goes out), then the first read's
     * answer arrives late. It belongs to the first read: it neither releases nor ends the retry; the retry's own answer
     * releases it. Fails on the code before (answers matched by link only).
     */
    private static void lateAnswerNeverSettlesARetry() {
        PinReadHold h = new PinReadHold();
        PinReadHold.Reads reads = new PinReadHold.Reads();
        reads.sent(1, 1);
        PinReadHold.Change first = h.hold(PIN, 1, USER, 2, 0, 1, null);
        reads.timedOut(1, 4_500);
        check(h.drop() == first, "The first read's timeout drops its change");
        // The retry: no read on its way, so it waits for the next one sent (2).
        PinReadHold.Change retry = h.hold(PIN, 1, USER, 2, 5_000, 2, null);
        reads.sent(2, 1);
        long late = reads.reply(5_200, 1);
        check(late == PinReadHold.Reads.LATE, "The first answer belongs to the read that timed out: late");
        check(h.release(2, late) == null && !h.answeredBy(2, late) && h.key().equals(PIN), "A late answer neither releases nor ends the retry");
        long own = reads.reply(5_300, 1);
        check(own == 2 && h.answeredBy(2, own) && h.release(2, own) == retry, "The retry's own answer releases it, once");
        // Off, and proximity, the same.
        for (String key : new String[]{PIN, NEAR}) {
            PinReadHold k = new PinReadHold(); PinReadHold.Reads r = new PinReadHold.Reads();
            r.sent(5, 1); r.timedOut(5, 100); k.hold(key, 0, USER, 1, 200, 6, null); r.sent(6, 1);
            long a = r.reply(300, 1);
            check(k.release(1, a) == null && k.key() != null, key + " off: a late answer leaves the retry waiting");
            check(k.release(1, r.reply(400, 1)) != null, key + " off: its own answer releases it");
        }
        // An answer to an older read that hadn't timed out (the read on its way when tapped) is the change's own.
        PinReadHold i = new PinReadHold(); PinReadHold.Reads ir = new PinReadHold.Reads();
        ir.sent(3, 1); i.hold(PIN, 1, USER, 1, 0, 3, null);
        check(i.release(1, ir.reply(50, 1)) != null, "The read on its way when tapped releases it");
    }

    /** A read's late answer is expected for Reads.LATE_MS after its timeout; after that an answer is the next read's again. */
    private static void lateAnswerWindow() {
        PinReadHold.Reads reads = new PinReadHold.Reads();
        reads.sent(1, 1); reads.timedOut(1, 4_500);
        reads.sent(2, 1);
        check(reads.reply(4_500 + PinReadHold.Reads.LATE_MS + 1, 1) == 2, "Past the late window, the answer is the newer read's");
        check(reads.reply(20_000, 1) == PinReadHold.Reads.UNASKED, "No read open: an answer nobody asked for");
        PinReadHold h = new PinReadHold(); h.hold(PIN, 1, USER, 1, 0, 1, null);
        check(h.release(1, PinReadHold.Reads.UNASKED) == null && !h.answeredBy(1, PinReadHold.Reads.UNASKED), "An answer nobody asked for never releases a change");
        // A timed-out read with no newer read: its late answer is ignored too.
        PinReadHold.Reads alone = new PinReadHold.Reads();
        alone.sent(4, 1); alone.timedOut(4, 0);
        check(alone.reply(1_000, 1) == PinReadHold.Reads.LATE && alone.reply(1_100, 1) == PinReadHold.Reads.UNASKED, "A late answer alone is ignored, once");
        // Timing out twice or after the answer changes nothing.
        PinReadHold.Reads twice = new PinReadHold.Reads();
        twice.sent(7, 1); check(twice.reply(10, 1) == 7, "An answer in time is its read's");
        twice.timedOut(7, 4_500);
        twice.sent(8, 1);
        check(twice.reply(4_600, 1) == 8, "A read answered in time leaves no late window when its timer fires");
        // A new link (a reconnect) forgets every read of the old one: its late answers can't arrive there.
        PinReadHold.Reads gone = new PinReadHold.Reads();
        gone.sent(9, 1); gone.timedOut(9, 0); gone.sent(10, 2);
        check(gone.reply(100, 2) == 10, "An answer on a new link is never an old link's late answer");
        gone.sent(11, 2);
        check(gone.reply(200, 3) == PinReadHold.Reads.UNASKED, "An answer on yet another link answers none of the old links' reads");
        // At most MAX_OPEN open reads: the oldest go first.
        PinReadHold.Reads many = new PinReadHold.Reads();
        for (int i = 1; i <= PinReadHold.Reads.MAX_OPEN + 3; i++) many.sent(i, 1);
        check(many.reply(0, 1) == 4, "The oldest open reads go first past MAX_OPEN");
    }

    /**
     * The first read was really lost (its late answer never comes): the retry's answer is taken for it, so the retry
     * times out and ends unsent, saying so; that retry leaves no late window, so the next tap works. Never sent on an
     * answer that might not be its own.
     */
    private static void lostReadCostsOneRetry() {
        PinReadHold h = new PinReadHold();
        PinReadHold.Reads reads = new PinReadHold.Reads();
        reads.sent(1, 1); reads.timedOut(1, 4_500);
        h.hold(PIN, 1, USER, 1, 5_000, 2, null); reads.sent(2, 1);
        long taken = reads.reply(5_100, 1);
        check(taken == PinReadHold.Reads.LATE && h.release(1, taken) == null, "The retry's answer, taken for the lost read, sends nothing");
        reads.timedOut(2, 9_600);
        check(h.drop() != null, "The retry's read times out: it ends unsent");
        PinReadHold.Change next = h.hold(PIN, 1, USER, 1, 10_000, 3, null); reads.sent(3, 1);
        long own = reads.reply(10_100, 1);
        check(own == 3 && h.release(1, own) == next, "The next tap's read is answered and released: one lost read costs one retry");
    }

    /**
     * #991 review, finding 1: a PIN read times out, then (its state still fresh from the read before) the rider turns the
     * PIN on. The write is acknowledged and its own readback goes out within the lost read's late window, so its answer is
     * taken for the lost read's: LATE. Before the fix every LATE answer was skipped, so the change the scooter applied
     * ended "Change not confirmed" and the link was retried. Now the write's own readback, showing the PIN as asked,
     * confirms it; it still releases no waiting change, and any other late answer is still ignored.
     */
    private static void writeReadbackAfterALostRead() {
        PinReadHold.Reads reads = new PinReadHold.Reads();
        reads.sent(1, 1); reads.timedOut(1, 4_500);
        reads.sent(2, 1);
        long answered = reads.reply(6_600, 1);
        check(answered == PinReadHold.Reads.LATE, "The readback's answer is taken for the lost read's late answer");
        check(!PinReadHold.Reads.ignored(answered, true), "The write's own readback, showing the PIN as asked, is not ignored: it confirms the write");
        check(PinReadHold.Reads.ignored(answered, false), "Any other late answer is still ignored");
        check(!PinReadHold.Reads.ignored(2, false) && !PinReadHold.Reads.ignored(PinReadHold.Reads.UNASKED, false), "An answer in time, or one nobody asked for, is never ignored");
        PinReadHold h = new PinReadHold(); h.hold(PIN, 1, USER, 1, 6_000, 3, null);
        check(h.release(1, answered) == null && !h.answeredBy(1, answered) && h.key() != null, "A late answer, even a write's readback, never releases a waiting change");
        // In the controller: only the acknowledged PIN write's own readback (the read sent for it) that matches the asked state.
        String ble = source("src/com/jjricks/volt/BleController.java");
        String own = body(ble, "private boolean ownPinReadback(Protocol.Frame f){");
        check(own.contains("f.cmd==0x7a&&profile.role==0&&mutation!=null&&mutation.key.equals(PinReadHold.PIN)&&mutation.sent&&mutation.ack&&pinReadToken==mutation.token&&ScooterCommands.pinReadbackMatches(f,mutation.target==1,mutation.desiredPin,true)"),
                "Only the acknowledged PIN write's own readback, matching what it asked, counts");
        int skip = ble.indexOf("if(PinReadHold.Reads.ignored(answered,ownPinReadback(f)))continue;"),
                confirm = ble.indexOf("logMutation(mutation,CommandLog.Outcome.READBACK_SAME,-1,null);finishMutation(M.blePinConfirmed());");
        check(skip >= 0 && confirm > skip && ble.indexOf("pinHold.release(generation,answered)", confirm) > confirm,
                "The readback is let through to the usual confirmation, and the release still checks which read it answers");
    }

    /** The read a change waits for: never an earlier one, even one answered in time on this link. */
    private static void heldWaitsForItsOwnRead() {
        PinReadHold h = new PinReadHold();
        PinReadHold.Change c = h.hold(PIN, 1, USER, 1, 0, 5, null);
        check(c.readSeq == 5 && !h.answeredBy(1, 4) && h.release(1, 4) == null, "An answer to an earlier read never releases it");
        check(!h.answeredBy(2, 5) && h.answeredBy(1, 5) && h.answeredBy(1, 6), "Its own read (or a later one) on its own link releases it");
        check(h.release(1, 6) == c, "A later read releases it too (it is fresher still)");
    }

    /** #964 review, finding 2: turning off a PIN already off says "already off", never "already set" (which reads as on). */
    private static void pinAlreadyInPlaceSaysWhichWay() {
        String ble = source("src/com/jjricks/volt/BleController.java"), en = source("res/values/strings_ble.xml");
        String enable = body(ble, "private void enablePin(boolean enabled,boolean resumed){");
        int off = enable.indexOf("if(!enabled&&PinReadHold.pinAlreadyInPlace(pinState,value)){notice(M.blePinAlreadyOff());return;}"),
                on = enable.indexOf("if(PinReadHold.pinAlreadyInPlace(pinState,value)){alreadySet(ScooterCommands.find(\"pin\").label());return;}");
        check(off >= 0 && on > off && enable.indexOf("begin(request,") > on, "Off already off says so before the general notice; on keeps \"already set\"; both before any write");
        check(en.contains(">Handlebar PIN is already off.</string>"), "The off notice is in the catalog");
    }

    /**
     * #964 review, findings 4 and 5: a wait that ends after the tap by a timed-out or failed read, the backstop, or a
     * refusal on the fresh read, is said once on Security; the held switch stays tappable so a second tap cancels it.
     */
    private static void heldOutcomeAndSecondTapWiring() {
        String ble = source("src/com/jjricks/volt/BleController.java"), more = source("src/com/jjricks/volt/MoreScreen.java");
        String end = body(ble, "private void endHeld(PinReadHold.End why){");
        check(end.contains("if(why==PinReadHold.End.READ_TIMED_OUT||why==PinReadHold.End.READ_FAILED)heldOutcome=message;"),
                "A held change's timed-out or failed read is kept for Security to say");
        check(!end.contains("PAGE_LEFT)heldOutcome") && !end.contains("DISCONNECTED)heldOutcome") && !end.contains("SECOND_TAP)heldOutcome"),
                "A closed page or link stays quiet; a second tap says its own words at the tap");
        check(body(ble, "private void heldBackstop(long token){").contains("pinReadMissing();heldOutcome=message;"), "The backstop says so too");
        check(body(ble, "private void resumeHeld(PinReadHold.Change held){").contains("if(mutation==null&&message!=null&&message!=before)heldOutcome=message;"),
                "A released change refused (or already in place) on the fresh read says why");
        check(ble.contains("public CharSequence takeHeldOutcome(){CharSequence t=heldOutcome;heldOutcome=null;return t;}"), "Said once");
        check(more.contains("CharSequence heldEnded = s.ble.takeHeldOutcome();") && more.contains("if (heldEnded != null && pinRow.view.isShown()) host.toast(heldEnded.toString());"),
                "Security shows it");
        check(more.contains("String held = s.ble.pending() == null ? s.ble.heldChange() : null;")
                && more.contains("owner && (!busy || PinReadHold.PIN.equals(held)) && pin != null && pin.status == 0 && pin.configured)")
                && more.contains("ProximityFollowUp.switchEnabled(owner, busy && !ProximityFollowUp.KEY.equals(held), proximity, paired, pinOn)"),
                "The held switch stays tappable (the other waits), so a second tap cancels");
    }

    /**
     * Security on screen reads the PIN state itself (owner's Ultra X, Dec 8): only for the owner on a ready, real link,
     * not riding, once per visit and link, never while simulating, fresh, reading or busy. Read-only: it never writes.
     */
    private static void readOnOpen() {
        check(PinReadHold.readOnOpen(false, true, true, true, false, false, false, false, false), "Owner, ready, parked, stale: Security reads");
        boolean[] base = {false, true, true, true, false, false, false, false, false};
        String[] why = {"simulating", "not ready", "not the owner", "PIN read not offered", "riding", "already fresh", "a read on its way", "a change in flight or waiting", "already read this visit"};
        for (int i = 0; i < base.length; i++) {
            boolean[] a = base.clone(); a[i] = !a[i];
            check(!PinReadHold.readOnOpen(a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8]), "No read when " + why[i]);
        }
        String ble = source("src/com/jjricks/volt/BleController.java"), more = source("src/com/jjricks/volt/MoreScreen.java");
        String shown = body(ble, "public boolean securityShown(){");
        check(shown.contains("openReadLink=generation;send(ScooterCommands.readPin(true));return true;") && !shown.contains("begin(") && !shown.contains("notice(")
                && !shown.contains("enablePin(") && !shown.contains("set("), "Security's own read sends only the PIN read, quietly");
        check(shown.indexOf("PinReadHold.readOnOpen(!real,ready(),owner,") < shown.indexOf("send("), "The rule comes before the read");
        check(more.contains("if (pinRow.view.isShown()) s.ble.securityShown(); else s.ble.securityHidden();"), "Security asks for it while on screen; leaving resets the visit");
        check(ble.contains("public void securityHidden(){openReadLink=-1;}"), "A new visit reads again");
    }

    /** The method body that starts at signature (to its first line that closes at the method's indent). */
    private static String body(String source, String signature) {
        int at = source.indexOf(signature);
        if (at < 0) throw new AssertionError("Not found: " + signature);
        int end = source.indexOf("\n    private ", at + signature.length()), pub = source.indexOf("\n    public ", at + signature.length());
        if (end < 0 || pub >= 0 && pub < end) end = pub;
        int doc = source.indexOf("\n    /**", at + signature.length());
        if (doc >= 0 && doc < end) end = doc;
        return source.substring(at, end < 0 ? source.length() : end);
    }

    /** A synthesized 0x7a answer: status 0 with on/off and a set PIN, or a refusal (ScooterCommandsTest's framing). */
    private static ScooterCommands.PinState pin(int status, int enabled) {
        byte[] payload = status != 0 ? new byte[0] : new byte[]{(byte) enabled, 1, 2, 3, 4};
        byte[] d = new byte[payload.length + 1]; d[0] = (byte) status; System.arraycopy(payload, 0, d, 1, payload.length);
        byte[] p = new byte[d.length + 8]; p[0] = 0x55; p[1] = (byte) 0xaa; p[3] = 0x7a; p[4] = (byte) d.length;
        System.arraycopy(d, 0, p, 5, d.length); int sum = 0; for (int i = 0; i < p.length - 3; i++) sum += p[i] & 255;
        p[p.length - 3] = (byte) sum; p[p.length - 2] = (byte) 0xfe; p[p.length - 1] = (byte) 0xfd;
        return ScooterCommands.parsePin(Protocol.parse(p), true);
    }

    private static String source(String path) {
        try { return new String(java.nio.file.Files.readAllBytes(java.nio.file.Paths.get(path)), java.nio.charset.StandardCharsets.UTF_8); }
        catch (java.io.IOException e) { throw new AssertionError("Cannot read " + path + " (run from the app directory)", e); }
    }

    private static void check(boolean ok, String what) {
        checks++;
        if (!ok) throw new AssertionError(what);
    }
}
