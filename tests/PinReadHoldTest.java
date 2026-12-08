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
        controllerWiring();
        System.out.println("PinReadHoldTest: " + checks + " checks passed");
    }

    /** Stale read, one tap: HOLD (one read), then the fresh read releases it exactly once (one write). */
    private static void staleThenOneTap() {
        for (String key : new String[]{PIN, NEAR}) {
            PinReadHold h = new PinReadHold();
            check(h.tap(key, true, false) == PinReadHold.Tap.HOLD, key + ": a stale read holds the change");
            PinReadHold.Change c = h.hold(key, 1, USER, 7, 1_000, null);
            check(key.equals(h.key()) && h.sinceMs() == 1_000, key + ": the Security page sees it as pending");
            PinReadHold.Change released = h.release(7);
            check(released == c && released.value == 1 && released.origin == USER, key + ": the fresh read releases the same change");
            check(h.key() == null && h.release(7) == null, key + ": released once only: a second read sends nothing more");
            check(h.tap(key, false, true) == PinReadHold.Tap.NOW, key + ": the released change runs its checks on the fresh state");
        }
        // Off is the same for the PIN.
        PinReadHold h = new PinReadHold();
        h.hold(PIN, 0, USER, 1, 0, null);
        check(h.release(1).value == 0, "PIN off waits and is released the same way");
    }

    /** A read already on its way (Read PIN state, or an earlier read) holds the change without asking again. */
    private static void readInFlightCountsAsTheRead() {
        PinReadHold h = new PinReadHold();
        // needsRead is !pinFresh()||pinReadPending: a fresh state with a read on its way still waits for that read.
        check(h.tap(PIN, true, false) == PinReadHold.Tap.HOLD, "A read on its way holds the change");
        h.hold(PIN, 1, USER, 1, 0, null);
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
        h.hold(NEAR, 1, USER, 3, 0, done::add);
        PinReadHold.Change c = h.drop();
        check(c != null && c.completion != null && h.key() == null && h.release(3) == null, "A failed read drops the change; a later read never sends it");
    }

    private static void readTimesOut() {
        PinReadHold h = new PinReadHold();
        h.hold(PIN, 1, USER, 3, 0, null);
        check(h.drop() != null && h.release(3) == null, "A timed-out read drops the change; a late answer never sends it");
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
        PinReadHold.Change c = h.hold(PIN, 1, USER, 4, 0, null);
        check(h.drop() == c && h.release(4) == null && h.release(5) == null, "A disconnect drops it: no read on this or the next link sends it");
    }

    /** The same switch again: CANCEL, nothing sent, and no new read. */
    private static void secondTap() {
        for (String key : new String[]{PIN, NEAR}) {
            PinReadHold h = new PinReadHold();
            h.hold(key, 1, USER, 1, 0, null);
            check(h.tap(key, true, false) == PinReadHold.Tap.CANCEL && h.tap(key, false, false) == PinReadHold.Tap.CANCEL,
                    key + ": a second tap cancels, fresh or not");
            h.drop();
            check(h.release(1) == null, key + ": the cancelled change is never sent");
        }
    }

    /** The other switch while a change waits: refused as busy; the waiting change stays and still runs once. */
    private static void otherSwitch() {
        PinReadHold h = new PinReadHold();
        PinReadHold.Change c = h.hold(PIN, 1, USER, 1, 0, null);
        check(h.tap(NEAR, false, false) == PinReadHold.Tap.WAIT && h.tap(NEAR, true, false) == PinReadHold.Tap.WAIT, "Proximity while the PIN waits: wait");
        check(h.key().equals(PIN) && h.release(1) == c, "The PIN change still runs on the fresh read");
        h.hold(NEAR, 1, USER, 1, 0, null);
        check(h.tap(PIN, true, false) == PinReadHold.Tap.WAIT, "The PIN while proximity waits: wait");
    }

    private static void pageLeft() {
        PinReadHold h = new PinReadHold();
        h.hold(NEAR, 1, USER, 1, 0, null);
        check(h.drop() != null && h.release(1) == null, "Leaving the page drops it; the read that follows sends nothing");
    }

    /** Released, yet the state is still not fresh: never trusted, never held (or read) again. */
    private static void staleAfterReleaseNeverTrusted() {
        PinReadHold h = new PinReadHold();
        check(h.tap(PIN, true, true) == PinReadHold.Tap.STALE && h.tap(NEAR, true, true) == PinReadHold.Tap.STALE, "A stale state after the read: STALE");
        check(h.key() == null, "STALE holds nothing");
    }

    private static void backstop() {
        PinReadHold h = new PinReadHold();
        PinReadHold.Change first = h.hold(PIN, 1, USER, 1, 0, null);
        check(h.waiting(first.token) && h.expire(first.token) == first && h.key() == null, "The backstop drops a wait whose read never came");
        PinReadHold.Change second = h.hold(PIN, 0, USER, 1, 10, null);
        check(second.token != first.token && h.expire(first.token) == null && h.key().equals(PIN), "An old backstop never drops a newer change");
        check(PinReadHold.EXPIRY_MS > 4_500, "The backstop waits past the read's own answer window");
        boolean threw = false;
        try { h.hold(NEAR, 1, USER, 1, 0, null); } catch (IllegalStateException expected) { threw = true; }
        check(threw, "Never two changes waiting");
    }

    private static void anotherLinkNeverReleases() {
        PinReadHold h = new PinReadHold();
        h.hold(PIN, 1, USER, 8, 0, null);
        check(h.release(9) == null && h.key().equals(PIN), "A read on another link never releases it");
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
                same = enable.indexOf("PinReadHold.pinAlreadyInPlace(pinState,value)"), begin = enable.indexOf("begin(request,");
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
        check(reply.contains("if(pinStateMs!=0&&pinState!=null&&pinState.status==0){PinReadHold.Change held=pinHold.release(generation);if(held!=null)resumeHeld(held);}"),
                "Only a read that parsed with status 0 releases the change, on this link");
        check(reply.contains("endHeld(PinReadHold.End.READ_FAILED)") && reply.indexOf("endHeld(PinReadHold.End.READ_FAILED)") < reply.indexOf("pinHold.release(generation)"),
                "A read that fails to parse drops the change before anything could release it");
        check(reply.contains("else if(pinHold.key()!=null){if(pinStateMs!=0)pinStateUnavailable();endHeld(PinReadHold.End.READ_FAILED);}"), "A refused read drops it and says so");
        check(ble.contains("pinReadMissing();endHeld(PinReadHold.End.READ_TIMED_OUT);}},4500);"), "The read's timeout says so and drops it");
        check(ble.contains("endHeld(PinReadHold.End.DISCONNECTED);clearMutation();endCommandSession();pinState=null;"), "Every closed link drops it");
        check(ble.contains("if(left)applyHold();if(left)endHeld(PinReadHold.End.PAGE_LEFT);"), "Volt leaving the screen drops it");
        check(ble.contains("public void securityLeft(){endHeld(PinReadHold.End.PAGE_LEFT);}") && more.contains("if (pinRow != null && service() != null) service().ble.securityLeft();"),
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
