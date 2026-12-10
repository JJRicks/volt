package com.jjricks.volt;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Paths;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * Riding mode and the phone's volume buttons (RidingVolumeKeys; owner, Dec 9 2026): which key events riding mode keeps
 * from Android, the held-button watch behind the one-time offer, the setting and its backup round trip, the volume
 * slider's label ladder, steps and place, the label slot both sliders share (brightness's sun lines up with the volume
 * label), and the wiring in MainActivity, RidingScreen, the tune menu and the sliders.
 * Run from the repository root (it reads the sources it checks).
 */
public final class RidingVolumeKeysTest {
    private static final int UP = RidingVolumeKeys.KEYCODE_VOLUME_UP, DOWN = RidingVolumeKeys.KEYCODE_VOLUME_DOWN;
    private static final int PRESS = RidingVolumeKeys.ACTION_DOWN, RELEASE = RidingVolumeKeys.ACTION_UP;
    /** Other keys riding mode must never keep: Back, mute, play/pause, headset hook, Enter, D-pad centre, camera, power. */
    private static final int[] OTHER_KEYS = {4, 164, 85, 79, 66, 23, 27, 26, 0, -1};
    private static int assertions;

    public static void main(String[] args) throws Exception {
        androidCodes();
        setting();
        normalPressesPass();
        ignoredKeepsEveryVolumeEvent();
        otherKeysNeverKept();
        holdByRepeats();
        holdWithoutRepeats();
        holdSeenOnlyAtRelease();
        tapsNeverAddUp();
        alreadyHeldWhenOpened();
        declinedNeverAsksAgain();
        acceptedPutsTheVolumeBack();
        buttonsWorkWhileAsked();
        ignoredNeverOffers();
        twoButtons();
        tapDuringHoldKeepsTheVolume();
        burstNeverRaisesTheVolume();
        burstKeepsItsFirstVolume();
        volumeBackOnlyOnItsOutput();
        unwatchedReleasesDontCount();
        questionOnlyBelowSpeed();
        fastMovingKeepsTheQuestionAway();
        rebuiltScreenLooksAgain();
        ladder();
        labelSlot();
        steps();
        placement();
        backup();
        wiring();
        System.out.println("RidingVolumeKeysTest: " + assertions + " assertions passed");
    }

    /** The codes copied from android.view.KeyEvent (the JVM tests have no Android). */
    private static void androidCodes() {
        check(UP == 24 && DOWN == 25 && PRESS == 0 && RELEASE == 1, "KeyEvent's KEYCODE_VOLUME_UP/DOWN and ACTION_DOWN/UP");
        check(RidingVolumeKeys.volumeKey(UP) && RidingVolumeKeys.volumeKey(DOWN), "both volume buttons count");
        for (int key : OTHER_KEYS) check(!RidingVolumeKeys.volumeKey(key), "key " + key + " is not a volume button");
    }

    /** Only a stored "ignored" ignores; missing, old or unknown values keep the buttons working (the default). */
    private static void setting() {
        check(RidingVolumeKeys.ignored("ignored"), "ignored");
        for (String stored : new String[]{null, "", "normal", "IGNORED", "ignore", "true", "1"})
            check(!RidingVolumeKeys.ignored(stored), "\"" + stored + "\" keeps the buttons working");
        check("riding_volume_keys".equals(RidingVolumeKeys.KEY) && "normal".equals(RidingVolumeKeys.NORMAL), "the stored key and default");
    }

    /** Normal: a short press of either button goes to Android, down and up. */
    private static void normalPressesPass() {
        RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
        for (int key : new int[]{UP, DOWN}) {
            check(!offer.key(false, PRESS, key, 0, 1000, 1000, 5), "a press passes");
            check(!offer.key(false, RELEASE, key, 0, 1000, 1200, 6), "its release passes");
        }
        check(offer.state() == RidingVolumeKeys.Offer.State.WATCHING, "short presses owe no question");
    }

    /** Ignored: the press, every repeat and the release are kept, for both buttons, however long. */
    private static void ignoredKeepsEveryVolumeEvent() {
        RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
        for (int key : new int[]{UP, DOWN}) {
            check(offer.key(true, PRESS, key, 0, 0, 0, 5), "the press is kept");
            for (int r = 1; r < 200; r++) check(offer.key(true, PRESS, key, r, 0, 400 + 50L * r, 5), "repeat " + r + " is kept");
            check(offer.key(true, RELEASE, key, 0, 0, 60_000, 5), "the release is kept");
        }
    }

    /** No other key is ever kept: not in Normal, not in Ignored, not while the question is owed. */
    private static void otherKeysNeverKept() {
        RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
        offer.key(false, PRESS, UP, 0, 0, 0, 3);
        offer.key(false, PRESS, UP, 30, 0, 2000, 15);
        check(offer.pending(), "fixture: the question is owed");
        for (int key : OTHER_KEYS) for (boolean ignored : new boolean[]{false, true}) {
            check(!offer.key(ignored, PRESS, key, 0, 0, 0, 3), "key " + key + " press passes (ignored " + ignored + ")");
            check(!offer.key(ignored, RELEASE, key, 0, 0, 10, 3), "key " + key + " release passes (ignored " + ignored + ")");
        }
    }

    /** Android's repeats (every 50 ms after 400 ms): 1499 ms owes nothing, 1500 ms owes the question; all of it passes. */
    private static void holdByRepeats() {
        RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
        check(!offer.key(false, PRESS, UP, 0, 10_000, 10_000, 4), "the press passes");
        check(!offer.key(false, PRESS, UP, 1, 10_000, 10_400, 5), "the first repeat passes");
        check(!offer.key(false, PRESS, UP, 22, 10_000, 11_499, 15), "1499 ms held still passes");
        check(!offer.pending(), "1499 ms owes no question");
        check(!offer.key(false, PRESS, UP, 23, 10_000, 11_500, 15), "at 1500 ms the repeat still passes");
        check(offer.pending(), "1500 ms owes the question");
        check(offer.checkAt() == -1, "nothing to watch once owed");
    }

    /** A phone that sends no repeats: the look at down + 1500 ms finds it still down. */
    private static void holdWithoutRepeats() {
        RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
        check(offer.checkAt() == -1, "nothing to watch before a press");
        offer.key(false, PRESS, DOWN, 0, 5_000, 5_000, 7);
        check(offer.checkAt() == 6_500, "the look is due 1500 ms after the press: " + offer.checkAt());
        check(!offer.check(6_499), "1499 ms: not yet");
        check(offer.check(6_500), "1500 ms with no release: held");
        check(offer.pending() && !offer.check(7_000), "owed once; a second look changes nothing");

        RidingVolumeKeys.Offer released = new RidingVolumeKeys.Offer();
        released.key(false, PRESS, DOWN, 0, 5_000, 5_000, 7);
        released.key(false, RELEASE, DOWN, 0, 5_000, 5_300, 6);
        check(released.checkAt() == -1 && !released.check(6_500), "a press released in time is not a hold");
    }

    /** No repeats and the look missed (the window paused): the release's own length still counts. */
    private static void holdSeenOnlyAtRelease() {
        RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
        offer.key(false, PRESS, UP, 0, 0, 0, 2);
        check(!offer.key(false, RELEASE, UP, 0, 0, 1_800, 2), "a 1.8 s press's release passes");
        check(offer.pending(), "owed");
    }

    /** Many short taps add up to no hold, however long they go on. */
    private static void tapsNeverAddUp() {
        RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
        for (long t = 0; t < 60_000; t += 300) {
            check(!offer.key(false, PRESS, UP, 0, t, t, 3), "tap at " + t);
            check(!offer.key(false, RELEASE, UP, 0, t, t + 200, 4), "release at " + t);
            offer.check(t + 250);
        }
        check(!offer.pending(), "taps owe nothing");
    }

    /** Held already when riding mode opened: the first event seen is a late repeat; it counts at once. */
    private static void alreadyHeldWhenOpened() {
        RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
        check(!offer.key(false, PRESS, UP, 80, 1_000, 5_000, 15), "a repeat 4 s into a press passes");
        check(offer.pending(), "and owes the question at once");
        check(offer.accepted() == 15, "the volume put back is the first one Volt saw");
    }

    /** Not now: the buttons work again for the rest of the session, however long they're held again. */
    private static void declinedNeverAsksAgain() {
        RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
        offer.declined();
        check(offer.state() == RidingVolumeKeys.Offer.State.WATCHING, "declining nothing changes nothing");
        offer.key(false, PRESS, UP, 0, 0, 0, 3);
        offer.key(false, PRESS, UP, 30, 0, 1_600, 15);
        check(offer.pending(), "fixture: owed");
        offer.declined();
        check(offer.state() == RidingVolumeKeys.Offer.State.DECLINED && !offer.pending(), "Not now");
        check(!offer.key(false, PRESS, UP, 31, 0, 1_650, 15), "the same press now passes");
        check(!offer.key(false, PRESS, UP, 0, 10_000, 10_000, 15), "a new press passes");
        check(!offer.key(false, PRESS, UP, 60, 10_000, 13_000, 15), "and a new long hold passes");
        check(!offer.check(20_000) && !offer.pending(), "never owed again this session");
        check(offer.accepted() == -1, "a late Ignore after Not now does nothing");
    }

    /** Ignore volume buttons: the volume before the held press (as first seen) is what goes back, once. */
    private static void acceptedPutsTheVolumeBack() {
        RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
        check(offer.accepted() == -1, "nothing to accept before it's owed");
        offer.key(false, PRESS, UP, 0, 100, 100, 4);
        offer.key(false, RELEASE, UP, 0, 100, 300, 5);
        offer.key(false, PRESS, UP, 0, 1_000, 1_000, 5);
        for (int r = 1; r <= 23; r++) offer.key(false, PRESS, UP, r, 1_000, 1_000 + 400 + 50L * (r - 1), Math.min(15, 5 + r));
        check(offer.pending(), "fixture: owed once the repeats reach 1.5 s");
        // The mount lets go and presses again while the question waits: those pass (and change the volume), and the
        // volume to put back stays 5, from before the first held press (3bf24a7).
        check(!offer.key(false, RELEASE, UP, 0, 1_000, 3_000, 15), "the release while owed passes");
        check(!offer.key(false, PRESS, UP, 0, 4_000, 4_000, 15) && !offer.key(false, PRESS, DOWN, 0, 5_000, 5_000, 14),
                "new presses while owed pass");
        for (int r = 1; r <= 40; r++) offer.key(false, PRESS, UP, r, 6_000, 6_400 + 50L * r, 15);
        check(offer.pending(), "a second long hold while owed keeps it owed, once");
        check(offer.accepted() == 5, "the volume before the held press, not the first tap's, the loud one or a later press's");
        check(offer.state() == RidingVolumeKeys.Offer.State.ACCEPTED && offer.accepted() == -1, "accepted once");
        check(!offer.key(false, PRESS, UP, 0, 5_000, 5_000, 15), "with the setting back at Normal, presses pass (the setting rules)");
        check(offer.key(true, PRESS, UP, 0, 6_000, 6_000, 15), "Ignored keeps them");

        RidingVolumeKeys.Offer unseen = new RidingVolumeKeys.Offer();
        unseen.key(false, PRESS, DOWN, 0, 0, 0, -1);
        check(unseen.check(1_500) && unseen.accepted() == -1, "a volume Volt couldn't read is not put back");
    }

    /**
     * Owner, Dec 9: the buttons still change the volume while the question waits (moving) or shows (stopped). Every
     * volume event in Normal reaches Android, from the hold that makes it owed to the answer, for both buttons, repeats
     * and releases; Ignore then puts back the volume from before the first held press, and Not now leaves them working.
     */
    private static void buttonsWorkWhileAsked() {
        for (boolean ignore : new boolean[]{true, false}) {
            RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
            int volume = 6;
            check(!offer.key(false, PRESS, UP, 0, 1_000, 1_000, volume++), "the held press passes");
            for (int r = 1; r <= 40; r++) {
                check(!offer.key(false, PRESS, UP, r, 1_000, 1_000 + 400 + 50L * (r - 1), Math.min(15, volume)),
                        "repeat " + r + " passes, before and after the question is owed");
                volume = Math.min(15, volume + 1);
            }
            check(offer.pending(), "fixture: owed");
            check(!offer.key(false, RELEASE, UP, 0, 1_000, 3_500, 15), "its release passes");
            // The rider turns it down by hand while the question waits for a stop, then the mount holds up again.
            for (int t = 0; t < 6; t++) {
                check(!offer.key(false, PRESS, DOWN, 0, 10_000 + 300L * t, 10_000 + 300L * t, 15 - t), "volume down " + t + " passes");
                check(!offer.key(false, RELEASE, DOWN, 0, 10_000 + 300L * t, 10_080 + 300L * t, 14 - t), "its release passes");
            }
            check(!offer.key(false, PRESS, UP, 0, 20_000, 20_000, 9), "a new hold's press passes");
            for (int r = 1; r <= 30; r++) check(!offer.key(false, PRESS, UP, r, 20_000, 20_400 + 50L * r, 10), "its repeat " + r + " passes");
            check(!offer.check(25_000) && offer.checkAt() == -1, "no second question is owed");
            check(offer.pending(), "still owed until the rider answers");
            if (ignore) check(offer.accepted() == 6, "Ignore puts back 6, the volume before the first held press");
            else {
                offer.declined();
                check(!offer.key(false, PRESS, UP, 0, 30_000, 30_000, 9) && !offer.key(false, RELEASE, UP, 0, 30_000, 30_100, 10),
                        "after Not now presses pass as before");
            }
        }
    }

    /** Already Ignored: presses never owe the question. */
    private static void ignoredNeverOffers() {
        RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
        offer.key(true, PRESS, UP, 0, 0, 0, 3);
        offer.key(true, PRESS, UP, 60, 0, 5_000, 3);
        check(!offer.check(5_000) && !offer.pending() && offer.checkAt() == -1, "Ignored owes nothing");
    }

    /** Each button's press is watched on its own: the look is due for the earliest one still down. */
    private static void twoButtons() {
        RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
        offer.key(false, PRESS, UP, 0, 0, 0, 3);
        offer.key(false, PRESS, DOWN, 0, 1_000, 1_000, 4);
        check(offer.checkAt() == 1_500, "the earliest press still down is looked at first: " + offer.checkAt());
        offer.key(false, RELEASE, UP, 0, 0, 1_200, 4);
        check(offer.checkAt() == 2_500, "once it's released, the other button's press: " + offer.checkAt());
        offer.key(false, RELEASE, DOWN, 0, 1_000, 1_300, 4);
        check(offer.checkAt() == -1 && !offer.check(2_500), "its own release ends it");

        // Both down with no repeats (a phone that sends none): the earlier one's look finds it held.
        RidingVolumeKeys.Offer both = new RidingVolumeKeys.Offer();
        both.key(false, PRESS, UP, 0, 0, 0, 3);
        both.key(false, PRESS, DOWN, 0, 1_000, 1_000, 4);
        both.key(false, RELEASE, DOWN, 0, 1_000, 1_100, 3);
        check(!both.check(1_499) && both.check(1_500), "the up press, still down 1.5 s on, is a hold");
    }

    /**
     * Council round 1, F09: a mount holds volume up from 5; the rider taps volume down to fight it; Android then repeats
     * the up press again (its own down time); the hold is seen; Ignore puts back 5, not a level the blast reached. With
     * repeats and without (the look finds the up press still down).
     */
    private static void tapDuringHoldKeepsTheVolume() {
        for (boolean repeats : new boolean[]{true, false}) {
            RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
            check(!offer.key(false, PRESS, UP, 0, 1_000, 1_000, 5), "the mount's press passes");
            int volume = 6;
            if (repeats) for (int r = 1; r <= 6; r++) offer.key(false, PRESS, UP, r, 1_000, 1_000 + 400 + 50L * (r - 1), volume++);
            // The rider's brief volume down, 0.7 s in, at the loud level.
            check(!offer.key(false, PRESS, DOWN, 0, 1_700, 1_700, 11) && !offer.key(false, RELEASE, DOWN, 0, 1_700, 1_780, 10),
                    "the rider's tap passes");
            check(!offer.pending(), "fixture: not owed yet");
            if (repeats) {
                // Android repeats the up key again (it is still held): its down time is the mount's, 1 000.
                for (int r = 1; r <= 20 && !offer.pending(); r++) offer.key(false, PRESS, UP, r, 1_000, 1_800 + 50L * r, Math.min(15, 10 + r));
            } else {
                check(offer.checkAt() == 2_500, "the up press is still watched after the tap's release: " + offer.checkAt());
                check(offer.check(2_500), "and the look finds it held");
            }
            check(offer.pending(), "owed (repeats " + repeats + ")");
            check(offer.accepted() == 5, "Ignore puts back 5, from before the mount's press (repeats " + repeats + ")");
        }
        // The other way round: the rider's down tap comes first, the mount's up press lands while it's down.
        RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
        offer.key(false, PRESS, DOWN, 0, 0, 0, 7);
        offer.key(false, PRESS, UP, 0, 100, 100, 6);
        offer.key(false, RELEASE, DOWN, 0, 0, 150, 7);
        for (int r = 1; r <= 30 && !offer.pending(); r++) offer.key(false, PRESS, UP, r, 100, 500 + 50L * r, Math.min(15, 7 + r));
        check(offer.pending() && offer.accepted() == 7, "the burst's first press, at 7, is the volume that goes back");
    }

    /**
     * A burst (presses overlapping, or one within BURST_GAP_MS of the last release: a mount bouncing on a bump) never
     * replaces the volume to put back; a press after a pause starts afresh, so a level the rider chose sticks.
     */
    private static void burstNeverRaisesTheVolume() {
        long gap = RidingVolumeKeys.Offer.BURST_GAP_MS;
        check(gap == 500, "a 0.5 s burst gap");
        // A bouncing mount: 1.2 s up from 5, let go for 0.3 s, then held again from 10.
        RidingVolumeKeys.Offer bounce = new RidingVolumeKeys.Offer();
        bounce.key(false, PRESS, UP, 0, 0, 0, 5);
        for (int r = 1; r <= 16; r++) bounce.key(false, PRESS, UP, r, 0, 400 + 50L * (r - 1), Math.min(15, 5 + r / 3));
        bounce.key(false, RELEASE, UP, 0, 0, 1_200, 10);
        check(!bounce.pending(), "fixture: 1.2 s is no hold");
        bounce.key(false, PRESS, UP, 0, 1_200 + gap - 1, 1_200 + gap - 1, 10);
        for (int r = 1; r <= 40 && !bounce.pending(); r++) bounce.key(false, PRESS, UP, r, 1_200 + gap - 1, 1_600 + gap + 50L * r, Math.min(15, 10 + r));
        check(bounce.pending() && bounce.accepted() == 5, "a press 0.499 s after the release continues the burst: 5 goes back");

        // The rider sets 10 by hand, pauses, then a mount holds: 10 goes back, not an older, quieter level.
        RidingVolumeKeys.Offer chosen = new RidingVolumeKeys.Offer();
        for (int t = 0; t < 5; t++) {
            chosen.key(false, PRESS, UP, 0, 300L * t, 300L * t, 5 + t);
            chosen.key(false, RELEASE, UP, 0, 300L * t, 300L * t + 100, 6 + t);
        }
        long last = 300L * 4 + 100;
        chosen.key(false, PRESS, UP, 0, last + gap, last + gap, 10);
        for (int r = 1; r <= 40 && !chosen.pending(); r++) chosen.key(false, PRESS, UP, r, last + gap, last + gap + 400 + 50L * r, Math.min(15, 10 + r));
        check(chosen.pending() && chosen.accepted() == 10, "a press 0.5 s after the last release starts afresh: 10 goes back");
        // During a burst nothing replaces it: not a higher level, not a lower one (round 1 kept the lowest: council round
        // 2, F05), not an unknown one (-1).
        RidingVolumeKeys.Offer lows = new RidingVolumeKeys.Offer();
        lows.key(false, PRESS, UP, 0, 0, 0, 8);
        lows.key(false, PRESS, DOWN, 0, 100, 100, 12);
        lows.key(false, RELEASE, DOWN, 0, 100, 150, 11);
        lows.key(false, PRESS, DOWN, 0, 200, 200, -1);
        lows.key(false, RELEASE, DOWN, 0, 200, 250, 10);
        lows.key(false, PRESS, DOWN, 0, 300, 300, 3);
        lows.key(false, RELEASE, DOWN, 0, 300, 350, 2);
        check(lows.check(1_500) && lows.accepted() == 8, "the burst's first press, at 8, goes back, not the 3 a later press saw");
    }

    /**
     * Council round 2, F05: the volume Ignore puts back is the one at the burst's FIRST press, whichever way the mount
     * holds. Round 1 kept the lowest seen, so a mount holding volume DOWN (each later press at a level it already
     * lowered) left the music near-muted after Ignore. Each case below failed under round 1's rule except the up-hold.
     * Repeats come every 50 ms after 400 ms, each moving the volume one step, as Android's do.
     */
    private static void burstKeepsItsFirstVolume() {
        long gap = RidingVolumeKeys.Offer.BURST_GAP_MS;
        for (boolean repeats : new boolean[]{true, false}) {
            String how = " (repeats " + repeats + ")";
            // An up-hold from 5, the rider taps down at the loud level: 5.
            RidingVolumeKeys.Offer up = new RidingVolumeKeys.Offer();
            up.key(false, PRESS, UP, 0, 0, 0, 5);
            if (repeats) for (int r = 1; r <= 6; r++) up.key(false, PRESS, UP, r, 0, 400 + 50L * (r - 1), 5 + r);
            up.key(false, PRESS, DOWN, 0, 700, 700, 11);
            up.key(false, RELEASE, DOWN, 0, 700, 780, 10);
            check(up.check(1_500) && up.accepted() == 5, "an up-hold from 5 with a down tap puts back 5" + how);

            // A down-hold from 10, the rider taps up at the near-muted level: 10, not 3 or 4.
            RidingVolumeKeys.Offer down = new RidingVolumeKeys.Offer();
            down.key(false, PRESS, DOWN, 0, 0, 0, 10);
            if (repeats) for (int r = 1; r <= 6; r++) down.key(false, PRESS, DOWN, r, 0, 400 + 50L * (r - 1), 10 - r);
            down.key(false, PRESS, UP, 0, 700, 700, 3);
            down.key(false, RELEASE, UP, 0, 700, 780, 4);
            if (repeats) for (int r = 7; r <= 40 && !down.pending(); r++) down.key(false, PRESS, DOWN, r, 0, 800 + 50L * r, Math.max(0, 4 - r));
            else check(down.check(1_500), "the down press, still down 1.5 s on, is a hold" + how);
            check(down.pending() && down.accepted() == 10, "a down-hold from 10 with an up tap puts back 10" + how);

            // A down-hold that bounces: 1.2 s down from 10 to 3, let go under 0.5 s, pressed again at 3 and held: 10.
            RidingVolumeKeys.Offer bounce = new RidingVolumeKeys.Offer();
            bounce.key(false, PRESS, DOWN, 0, 0, 0, 10);
            if (repeats) for (int r = 1; r <= 16; r++) bounce.key(false, PRESS, DOWN, r, 0, 400 + 50L * (r - 1), Math.max(3, 10 - r));
            bounce.key(false, RELEASE, DOWN, 0, 0, 1_200, 3);
            check(!bounce.pending(), "fixture: 1.2 s is no hold" + how);
            long again = 1_200 + gap - 1;
            bounce.key(false, PRESS, DOWN, 0, again, again, 3);
            if (repeats) for (int r = 1; r <= 40 && !bounce.pending(); r++) bounce.key(false, PRESS, DOWN, r, again, again + 400 + 50L * r, Math.max(0, 3 - r));
            else check(bounce.check(again + 1_500), "the second press, held, is a hold" + how);
            check(bounce.pending() && bounce.accepted() == 10, "a down-hold that bounces puts back 10, not the 3 the second press saw" + how);

            // An up-hold from 5 to 8, then the rider HOLDS down (Android repeats the newest key: down, lowering it to 3)
            // while the mount still holds up: 5, from before the up hold, not 8 and not 3. And the mirror: a down-hold
            // from 10 that the rider fights by holding up.
            for (boolean mountUp : new boolean[]{true, false}) {
                int mount = mountUp ? UP : DOWN, rider = mountUp ? DOWN : UP, start = mountUp ? 5 : 10, step = mountUp ? 1 : -1;
                RidingVolumeKeys.Offer fight = new RidingVolumeKeys.Offer();
                fight.key(false, PRESS, mount, 0, 0, 0, start);
                if (repeats) for (int r = 1; r <= 3; r++) fight.key(false, PRESS, mount, r, 0, 400 + 50L * (r - 1), start + step * r);
                int level = start + step * 3;
                fight.key(false, PRESS, rider, 0, 700, 700, level);
                if (repeats) for (int r = 1; r <= 5; r++) fight.key(false, PRESS, rider, r, 700, 1_100 + 50L * (r - 1), level -= step);
                check(!fight.pending(), "fixture: not owed before 1.5 s" + how);
                if (mountUp) check(level == 3 || !repeats, "fixture: the rider's held down reached 3: " + level);
                check(fight.check(1_500), "the mount's press, still down 1.5 s on, is a hold" + how);
                check(fight.accepted() == start, (mountUp ? "an up-hold the rider fights by holding down" : "a down-hold the rider fights by holding up")
                        + " puts back " + start + how);
            }
        }
    }

    /**
     * Council round 2, F03: Android keeps a volume per output, so Ignore puts the saved volume back only on the output
     * it was read on (RidingVolumeKeys.Route; RidingVolumeSlider reads AudioManager's). A Bluetooth headset that
     * connects while the question waits keeps its own level, and so does the speaker after the headset goes.
     */
    private static void volumeBackOnlyOnItsOutput() {
        final int speaker = 2, headset = 8;
        int[] output = {speaker};
        RidingVolumeKeys.Route route = () -> output[0];
        // The same output: put back.
        RidingVolumeKeys.Offer same = new RidingVolumeKeys.Offer();
        same.key(false, PRESS, UP, 0, 0, 0, 8, route.device());
        check(same.check(1_500) && same.accepted(route.device()) == 8, "the speaker's 8 goes back on the speaker");
        // A headset connects while the question waits: the volume is left alone, and the answer still counts.
        RidingVolumeKeys.Offer moved = new RidingVolumeKeys.Offer();
        moved.key(false, PRESS, UP, 0, 0, 0, 8, route.device());
        check(moved.check(1_500), "fixture: owed");
        output[0] = headset;
        check(moved.accepted(route.device()) == -1, "a headset that connected meanwhile is left at its own level");
        check(moved.state() == RidingVolumeKeys.Offer.State.ACCEPTED, "the setting is still the rider's answer");
        // The headset was on at the press and went before the answer: the speaker keeps its level too.
        RidingVolumeKeys.Offer gone = new RidingVolumeKeys.Offer();
        gone.key(false, PRESS, DOWN, 0, 0, 0, 3, route.device());
        output[0] = speaker;
        check(gone.check(1_500) && gone.accepted(route.device()) == -1, "the headset's level never goes onto the speaker");
        // The output read at the burst's first press is the one: a later press in the burst on another output changes
        // neither the volume nor its output.
        RidingVolumeKeys.Offer burst = new RidingVolumeKeys.Offer();
        burst.key(false, PRESS, UP, 0, 0, 0, 6, route.device());
        output[0] = headset;
        burst.key(false, PRESS, DOWN, 0, 300, 300, 2, route.device());
        burst.key(false, RELEASE, DOWN, 0, 300, 350, 1, route.device());
        output[0] = speaker;
        check(burst.check(1_500) && burst.accepted(route.device()) == 6, "the first press's output and volume stay");
        // A phone that names no output (-1 both times): the volume goes back, as before.
        RidingVolumeKeys.Offer unknown = new RidingVolumeKeys.Offer();
        unknown.key(false, PRESS, UP, 0, 0, 0, 7, -1);
        check(unknown.check(1_500) && unknown.accepted(-1) == 7, "no output known either time: it goes back");
        // Not owed: nothing to put back, whatever the output.
        check(new RidingVolumeKeys.Offer().accepted(speaker) == -1, "nothing owed: -1");
    }

    /** A release only counts toward a hold when it ends a press being watched. */
    private static void unwatchedReleasesDontCount() {
        RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
        // A release from a press Volt never saw go down (pressed before riding mode opened, its repeats unseen).
        check(!offer.key(false, RELEASE, UP, 0, 0, 5_000, 4), "it passes");
        check(!offer.pending() && offer.checkAt() == -1, "a 5 s release with no press seen is no hold");
        // A release that doesn't match the press down now (another down time).
        offer.key(false, PRESS, UP, 0, 10_000, 10_000, 4);
        offer.key(false, RELEASE, UP, 0, 6_000, 10_200, 4);
        check(!offer.pending(), "a release of an older press is no hold");
        check(offer.checkAt() == 11_500, "and doesn't end the press down now: " + offer.checkAt());
        offer.key(false, RELEASE, DOWN, 0, 10_000, 12_000, 4);
        check(!offer.pending() && offer.checkAt() == 11_500, "nor does the other button's release with the same down time");
        offer.key(false, RELEASE, UP, 0, 10_000, 10_300, 4);
        check(!offer.pending() && offer.checkAt() == -1, "its own short release ends it");
    }

    /**
     * Council round 1, F06 (F07): the question opens only under the tune menu's close speed by the live speed, whichever
     * way it became owed (repeats, seen by the refresh that follows, or the hold's look with no repeats); after it closes
     * at speed it waits for a real stop, however the stopped gate's 2 s hold reads; a peak of null (no push since the last
     * look) doesn't keep it open while the live speed is past the close speed.
     */
    private static void questionOnlyBelowSpeed() {
        double close = RidingFrames.MENU_CLOSE_KMH;
        check(close > 6.4 && close < 6.5, "4 mph");
        for (boolean byLook : new boolean[]{false, true}) {
            String how = byLook ? " (hold look)" : " (refresh)";
            RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
            check(!offer.shows(true, null, true), "nothing owed: nothing shows" + how);
            offer.key(false, PRESS, UP, 0, 0, 0, 5);
            if (byLook) check(offer.check(1_500), "fixture: the look finds it held");
            else for (int r = 1; r <= 23; r++) offer.key(false, PRESS, UP, r, 0, 400 + 50L * (r - 1), 6);
            check(offer.pending(), "fixture: owed" + how);
            // Pulling away inside the stopped gate's 2 s hold: the gate says stopped, the live speed says otherwise.
            check(!offer.shows(true, close, false), "at 4 mph live, never" + how);
            check(!offer.shows(true, 25.0, false), "at 25 km/h live, never" + how);
            check(!offer.shows(false, null, false) && !offer.shows(false, 0.0, true), "the gate closed: never" + how);
            check(offer.shows(true, close - 0.01, false), "under 4 mph, gate open: it shows" + how);
            check(offer.shows(true, null, false), "no fresh reading (disconnected, or none yet), gate open: it shows" + how);
            // It showed, and the refresh's look saw a peak (or, with no push since, the live speed) past 4 mph: it closes.
            check(RidingVolumeKeys.closes(close, null) && RidingVolumeKeys.closes(null, close) && RidingVolumeKeys.closes(3.0, 9.0),
                    "the peak or the live speed past 4 mph closes it" + how);
            check(!RidingVolumeKeys.closes(null, null) && !RidingVolumeKeys.closes(close - 0.01, 2.0), "under 4 mph or no reading: it stays" + how);
            offer.closedBySpeed();
            check(offer.pending(), "closed at speed, still owed" + how);
            // Back under 4 mph inside the gate's hold, or rolling slowly with the gate open: not yet.
            check(!offer.shows(true, 3.0, false) && !offer.shows(true, null, false) && !offer.shows(true, 0.5, false),
                    "after a close at speed it waits for a real stop, not just the gate" + how);
            // A real stop (stationary at 0): it may show again, and stays allowed until another close.
            check(offer.shows(true, 0.0, true), "a real stop brings it back" + how);
            check(offer.shows(true, 2.0, false), "and it stays allowed under 4 mph" + how);
            offer.closedBySpeed();
            check(!offer.shows(true, 2.0, false), "a second close waits again" + how);
            check(!offer.shows(false, 0.0, true), "a real stop clears the wait, but the gate must be open too" + how);
            check(offer.shows(true, 0.0, false), "the wait is over once a real stop was seen" + how);
            offer.declined();
            check(!offer.shows(true, 0.0, true), "answered: never again" + how);
        }
        RidingVolumeKeys.Offer watching = new RidingVolumeKeys.Offer();
        watching.closedBySpeed();
        watching.key(false, PRESS, UP, 0, 0, 0, 5);
        check(watching.check(1_500) && watching.shows(true, null, false), "a close before it was owed changes nothing");
    }

    /**
     * Council round 2, F02: the question's speed check takes the same fast moving evidence the stopped gate does
     * (RidingValues.gateKmh with ble.fastMovingKmh()/fastMovingMs(), RidingScreen.gateKmh). With Faster live readings,
     * the last push still at 0 and an unaccepted fast reply at 7 km/h, the rider is moving: the hold's look and a
     * refresh never open the question, and an open one closes. Round 1 passed null, -1 for that evidence and read 0.
     */
    private static void fastMovingKeepsTheQuestionAway() {
        long now = 50_000;
        Double moving = RidingValues.gateKmh(0.0, null, -1, 7.0, now - 300, now);
        check(moving != null && moving == 7.0, "the push at 0 and a fresh fast reply at 7: 7 km/h");
        Double round1 = RidingValues.gateKmh(0.0, null, -1, null, -1, now);
        check(round1 != null && round1 == 0.0, "fixture: without the moving evidence it read 0");
        RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
        offer.key(false, PRESS, UP, 0, 0, 0, 5);
        check(offer.check(1_500), "fixture: owed");
        // The stopped gate may still say stopped (its 2 s hold while pulling away); the live speed says moving.
        check(!offer.shows(true, moving, false), "the hold's look or a refresh at 7 km/h: no question");
        check(offer.shows(true, round1, false), "fixture: round 1's reading would have opened it");
        check(RidingVolumeKeys.closes(null, moving) && RidingVolumeKeys.closes(0.0, moving), "an open question closes at 7 km/h");
        // The fast reply goes stale (1.5 s): only the push counts again.
        Double stale = RidingValues.gateKmh(0.0, null, -1, 7.0, now - 1_501, now);
        check(stale != null && stale == 0.0 && offer.shows(true, stale, true), "a stale fast reply no longer counts");
    }

    /**
     * Council round 1, F04: a fold or rotation mid-hold closes the screen (its look cancelled); the offer lives in the
     * session, so the screen built next asks it when the look is due and posts it again (RidingScreen.armVolumeHold).
     */
    private static void rebuiltScreenLooksAgain() {
        RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
        offer.key(false, PRESS, UP, 0, 2_000, 2_000, 5);
        long due = offer.checkAt();
        check(due == 3_500, "the look is due 1.5 s after the press");
        // The old screen closes at 2.6 s; the new one asks the session's offer.
        check(offer.checkAt() == due && !offer.check(2_600), "still due at the same time on the new screen");
        check(offer.check(due), "the new screen's look finds it held");
    }

    /** The label ladder: Volume, then Vol., then the icon; the track keeps 120 dp; never a shrunk or broken word. */
    private static void ladder() {
        float fixed = RidingVolumeKeys.BUTTONS_DP, track = RidingVolumeKeys.MIN_TRACK_DP, gap = RidingVolumeKeys.LABEL_GAP_DP;
        check(fixed == 132 && track == 120 && gap == 10, "the fixed parts");
        // A synthetic 60 dp "Volume" and 32 dp "Vol." (1 px = 1 dp here).
        check(RidingVolumeKeys.rung(fixed + track + 70, 60, 32, fixed, track, gap) == 0, "exact fit: the full word");
        check(RidingVolumeKeys.rung(fixed + track + 69, 60, 32, fixed, track, gap) == 1, "one short: Vol.");
        check(RidingVolumeKeys.rung(fixed + track + 42, 60, 32, fixed, track, gap) == 1, "exact fit for Vol.");
        check(RidingVolumeKeys.rung(fixed + track + 41, 60, 32, fixed, track, gap) == -1, "one short of that: the icon");
        check(RidingVolumeKeys.rung(100, 60, 32, fixed, track, gap) == -1, "a row narrower than its buttons: the icon");
        check(RidingVolumeKeys.rung(10_000, 60, 32, fixed, track, gap) == 0, "a wide row: the full word");
        // Riding mode's rows lose 2 × 16 dp of padding and 2 × 4 dp of burn-in drift: a 344 dp phone leaves 304 dp, so
        // Volume (about 58 dp at 15 sp) gives way to Vol. (about 30), and at 2× text Vol. (about 62) to the icon. A 411 dp
        // phone leaves 371: Volume fits at 15 sp; at 2× text (about 116 dp) Vol. fits.
        check(RidingVolumeKeys.rung(304, 58, 30, fixed, track, gap) == 1, "344 dp phone, default text: Vol.");
        check(RidingVolumeKeys.rung(304, 116, 62, fixed, track, gap) == -1, "344 dp phone, largest text: the icon");
        check(RidingVolumeKeys.rung(371, 58, 30, fixed, track, gap) == 0, "411 dp phone, default text: Volume");
        check(RidingVolumeKeys.rung(371, 116, 62, fixed, track, gap) == 1, "411 dp phone, largest text: Vol.");
    }

    /** − and + step one index inside the stream's range; a tap along the track picks the nearest notch, clamped. */
    private static void steps() {
        check(RidingVolumeKeys.step(7, 1, 0, 15) == 8 && RidingVolumeKeys.step(7, -1, 0, 15) == 6, "one step");
        check(RidingVolumeKeys.step(15, 1, 0, 15) == 15 && RidingVolumeKeys.step(0, -1, 0, 15) == 0, "held at the ends");
        check(RidingVolumeKeys.step(1, -1, 1, 25) == 1, "a stream whose least is 1 never goes to 0");
        check(RidingVolumeKeys.step(40, -1, 0, 25) == 25, "an index above the range comes back inside it");
        check(RidingVolumeKeys.notch(0f, 15) == 0 && RidingVolumeKeys.notch(1f, 15) == 15, "the ends");
        check(RidingVolumeKeys.notch(-0.4f, 15) == 0 && RidingVolumeKeys.notch(1.7f, 15) == 15, "past the ends");
        check(RidingVolumeKeys.notch(0.5f, 15) == 8 && RidingVolumeKeys.notch(0.49f, 10) == 5 && RidingVolumeKeys.notch(0.44f, 10) == 4,
                "the nearest notch (as the brightness track picks)");
    }

    /**
     * The label slot both rows share (owner, Dec 9): brightness's sun sits in a slot as wide as the volume label's rung,
     * so at every width and text size the two − buttons and tracks line up, and the track keeps 120 dp where the row has
     * room for it. With the volume row hidden, the sun is brightness's label at every width, in the icon's slot.
     */
    private static void labelSlot() {
        int fixed = RidingVolumeKeys.BUTTONS_DP, track = RidingVolumeKeys.MIN_TRACK_DP, gap = RidingVolumeKeys.LABEL_GAP_DP,
                icon = RidingVolumeKeys.ICON_DP;
        check(icon == 24, "the speaker and the sun are 24 dp");
        // Riding mode's rows as measured (1 px = 1 dp): 344 and 360 dp phones and the folded Fold stack the rows; the
        // unfolded Fold puts them side by side. "Volume" and "Vol." as laid out at 15 sp, at default text and at 2x.
        int[][] windows = {{304, 53, 27, -1}, {304, 95, 48, -1}, {320, 53, 27, 0}, {320, 95, 48, 1}, {371, 53, 27, 0},
                {371, 95, 48, 0}, {363, 53, 27, 0}, {363, 95, 48, 0}};
        int[] rungs = {1, -1, 0, 1, 0, 0, 0, 0};
        for (int i = 0; i < windows.length; i++) {
            int row = windows[i][0], full = windows[i][1], brief = windows[i][2];
            int volumeSlot = RidingVolumeKeys.slot(true, row, full, brief, icon, fixed, track, gap);
            int expected = rungs[i] == 0 ? full : rungs[i] == 1 ? brief : icon;
            check(volumeSlot == expected, "window " + i + ": the volume label's rung " + rungs[i] + " sets the slot: " + volumeSlot);
            // Both rows ask the same rule for the same row width: the brightness row's sun gets the volume label's slot.
            int brightnessSlot = RidingVolumeKeys.slot(true, row, full, brief, icon, fixed, track, gap);
            check(brightnessSlot == volumeSlot, "window " + i + ": the sun's slot is the volume label's");
            int volumeTrack = RidingVolumeKeys.track(row, volumeSlot, fixed, gap), brightnessTrack = RidingVolumeKeys.track(row, brightnessSlot, fixed, gap);
            check(volumeTrack == brightnessTrack && volumeTrack >= track, "window " + i + ": both tracks " + volumeTrack + " dp, at least 120");
            check(RidingVolumeKeys.rung(row, full, brief, fixed, track, gap) == rungs[i], "window " + i + ": the ladder agrees");
        }
        // Every row from 200 to 1200 dp and label widths up to 200 dp: the slot is the full word, the short one or the
        // icon; it never leaves the track under 120 dp where the row has room for the icon's; both rows match.
        for (int row = 200; row <= 1200; row += 7)
            for (int full = 20; full <= 200; full += 9)
                for (int brief = 10; brief <= full; brief += 11) {
                    int slot = RidingVolumeKeys.slot(true, row, full, brief, icon, fixed, track, gap);
                    check(slot == full || slot == brief || slot == icon, "the slot is a rung's width");
                    int left = RidingVolumeKeys.track(row, slot, fixed, gap);
                    if (slot != icon || row >= fixed + gap + icon + track) check(left >= track, "row " + row + ", label " + full + "/" + brief + ": track " + left);
                    check(slot == RidingVolumeKeys.slot(true, row, full, brief, icon, fixed, track, gap), "the same width gives the same slot");
                }
        // The volume row hidden (the default, Normal): the sun alone, at every width and text size.
        for (int row = 200; row <= 1200; row += 13)
            for (int full : new int[]{53, 95, 200})
                check(RidingVolumeKeys.slot(false, row, full, full / 2, icon, fixed, track, gap) == icon, "brightness alone: the sun's slot at " + row);
        check(RidingVolumeKeys.track(304, icon, fixed, gap) == 138, "brightness alone on a 344 dp phone keeps a 138 dp track");
        // A 286 dp row (a 326 dp window less riding mode's padding and drift) is the narrowest with the sun and 120 dp.
        check(RidingVolumeKeys.track(286, icon, fixed, gap) == 120, "a 286 dp row: the sun and a 120 dp track");
    }

    /** The width riding mode's frame gives its rows (dp): the window less the root's cutout and bar insets and the padding. */
    private static int content(int windowDp, int insetsDp, int paddingDp) { return windowDp - insetsDp - paddingDp; }

    /**
     * Beside brightness only with both sliders and room for both tracks at 120 dp (the label at its icon); otherwise
     * rows (or none). Council round 1, F03: at exactly 600 dp the halves would leave about 102 dp each, so they stack.
     * Council round 2, F01: the width is the one the frame really gives (RidingSlider.Pair measures it), so a display
     * cutout's inset counts: round 1 judged screenWidthDp less the padding, and a 644 dp window with a 24 dp cutout got
     * side-by-side tracks of about 108 dp.
     */
    private static void placement() {
        int pad = 2 * (16 + 4), sidePad = 2 * (20 + 4);
        check(RidingVolumeKeys.BESIDE_GAP_DP == 24, "24 dp between the two rows");
        check(RidingVolumeKeys.beside(content(790, 0, sidePad), true, true), "the unfolded Fold, both: beside");
        check(!RidingVolumeKeys.beside(content(600, 0, pad), true, true) && !RidingVolumeKeys.beside(content(600, 0, sidePad), true, true), "600 dp, both: stacked");
        check(!RidingVolumeKeys.beside(content(411, 0, pad), true, true) && !RidingVolumeKeys.beside(content(344, 0, pad), true, true), "phones, both: stacked");
        check(!RidingVolumeKeys.beside(content(790, 0, sidePad), true, false) && !RidingVolumeKeys.beside(content(790, 0, sidePad), false, true)
                && !RidingVolumeKeys.beside(content(790, 0, sidePad), false, false), "one or none: no shared row");
        // F01: 644 dp with no cutout has room; a 24 dp cutout (or bars) takes it away, and each track would be ~108 dp.
        check(RidingVolumeKeys.beside(content(644, 0, pad), true, true) && RidingVolumeKeys.beside(content(644, 0, sidePad), true, true),
                "644 dp, no insets: beside");
        check(!RidingVolumeKeys.beside(content(644, 24, pad), true, true) && !RidingVolumeKeys.beside(content(644, 24, sidePad), true, true),
                "644 dp with a 24 dp cutout: stacked");
        int squeezed = RidingVolumeKeys.track((content(644, 24, pad) - RidingVolumeKeys.BESIDE_GAP_DP) / 2, RidingVolumeKeys.ICON_DP,
                RidingVolumeKeys.BUTTONS_DP, RidingVolumeKeys.LABEL_GAP_DP);
        check(squeezed < RidingVolumeKeys.MIN_TRACK_DP, "fixture: beside there, each track would be " + squeezed + " dp");
        // The first width with room: each half 286 dp (the icon, its gap, the buttons and a 120 dp track).
        int need = 2 * (RidingVolumeKeys.ICON_DP + RidingVolumeKeys.LABEL_GAP_DP + RidingVolumeKeys.BUTTONS_DP + RidingVolumeKeys.MIN_TRACK_DP)
                + RidingVolumeKeys.BESIDE_GAP_DP;
        check(need == 596, "two 286 dp halves and the gap: " + need);
        check(RidingVolumeKeys.beside(need, true, true) && !RidingVolumeKeys.beside(need - 1, true, true),
                "beside from " + need + " dp of content, stacked below");
        for (int w = 300; w <= 1400; w++) {
            for (int p : new int[]{pad, sidePad, pad + 24, sidePad + 48}) {
                if (!RidingVolumeKeys.beside(w - p, true, true)) continue;
                int half = (w - p - RidingVolumeKeys.BESIDE_GAP_DP) / 2;
                check(RidingVolumeKeys.track(half, RidingVolumeKeys.ICON_DP, RidingVolumeKeys.BUTTONS_DP, RidingVolumeKeys.LABEL_GAP_DP)
                        >= RidingVolumeKeys.MIN_TRACK_DP, "beside at " + w + " dp keeps both tracks at 120 dp");
            }
        }
    }

    /** Backed up with the other riding preferences; Replace everything and Add both bring it back. */
    private static void backup() throws Exception {
        BackupRegistry.Rule rule = BackupRegistry.rule("app_settings", RidingVolumeKeys.KEY);
        check(rule != null && rule.type == String.class && !rule.perProfile && BackupRegistry.PREFERENCES.equals(rule.category),
                "registered: a global String in App preferences");
        File root = Files.createTempDirectory("volt-riding-volume-keys-").toFile();
        try {
            BackupTestStore source = BackupTestStore.rich(new File(root, "source"));
            source.put("app_settings", RidingVolumeKeys.KEY, RidingVolumeKeys.IGNORED);
            byte[] complete = source.export(BackupTestStore.all());

            BackupTestStore fresh = new BackupTestStore(new File(root, "fresh"));
            fresh.restore(complete, BackupTestStore.all(), true, null);
            Object restored = fresh.preferences().get("app_settings").get(RidingVolumeKeys.KEY);
            check(RidingVolumeKeys.IGNORED.equals(restored), "Replace everything brings Ignored back: " + restored);

            BackupTestStore phone = BackupArchiveTest.phone(new File(root, "merge"));
            BackupArchive.Prepared staged = phone.stage(complete);
            Map<String, String> chosen = new LinkedHashMap<>();
            chosen.put(BackupTestStore.A, BackupArchiveTest.C); chosen.put(BackupTestStore.B, BackupTestStore.B);
            BackupTransaction.apply(phone, BackupArchive.plan(phone, staged, BackupTestStore.all(), false, chosen));
            Object added = phone.preferences().get("app_settings").get(RidingVolumeKeys.KEY);
            check(RidingVolumeKeys.IGNORED.equals(added), "Add with App preferences brings Ignored too: " + added);

            BackupTestStore empty = BackupTestStore.rich(new File(root, "normal"));
            byte[] none = empty.export(BackupTestStore.all());
            BackupTestStore after = new BackupTestStore(new File(root, "after"));
            after.restore(none, BackupTestStore.all(), true, null);
            Object missing = after.preferences().get("app_settings").get(RidingVolumeKeys.KEY);
            check(missing == null && !RidingVolumeKeys.ignored((String) missing), "a backup from before it restores to Normal");
        } finally {
            BackupTestStore.delete(root);
        }
    }

    /** The Android wiring, in the source. */
    private static void wiring() throws Exception {
        String main = read("src/com/jjricks/volt/MainActivity.java"), screen = read("src/com/jjricks/volt/RidingScreen.java"),
                more = read("src/com/jjricks/volt/MoreScreen.java"), slider = read("src/com/jjricks/volt/RidingVolumeSlider.java"),
                keys = read("src/com/jjricks/volt/RidingVolumeKeys.java"), display = read("src/com/jjricks/volt/RidingDisplay.java"),
                session = read("src/com/jjricks/volt/RidingSession.java"), manifest = read("AndroidManifest.xml");
        int dispatch = main.indexOf("@Override public boolean dispatchKeyEvent(android.view.KeyEvent event) {");
        check(dispatch > 0, "MainActivity takes key events first");
        String body = main.substring(dispatch, main.indexOf("\n    }", dispatch));
        check(body.indexOf("((RidingScreen) screen).volumeKey(event)) return true;") > 0
                && body.indexOf("((RidingScreen) screen).volumeKey(event)") < body.indexOf("super.dispatchKeyEvent(event)"),
                "riding mode decides before the window's own volume handling");
        check(body.contains("riding != null && screen instanceof RidingScreen"), "only while riding mode is the screen");
        check(screen.contains("boolean volumeKey(android.view.KeyEvent event) {")
                && screen.contains("if (closed || !RidingVolumeKeys.volumeKey(event.getKeyCode())) return false;"), "only volume buttons, only an open screen");
        check(screen.contains("RidingVolumeKeys.ignored(preferences.getString(RidingVolumeKeys.KEY, RidingVolumeKeys.NORMAL))"), "read afresh, Normal by default");
        check(screen.contains("clockHandler.postAtTime(volumeHoldCheck, at + 1);") && screen.contains("clockHandler.removeCallbacks(volumeHoldCheck);"),
                "the no-repeats look is posted and cancelled");
        // F04: the screen built after a fold or rotation posts the look again, before its first refresh.
        int arm = screen.indexOf("        armVolumeHold();\n        refresh();\n    }");
        check(arm > 0 && arm < screen.indexOf("private android.app.Application.ActivityLifecycleCallbacks cueLifecycle()"),
                "the constructor re-arms the hold's look from the session's offer");
        check(count(screen, "armVolumeHold();") == 2 && screen.contains("long at = session.volumeOffer.checkAt();"), "a press and a new screen both arm it");
        // F05: every dialog riding mode's tune menu opens takes the same key rule.
        check(screen.contains(".keys(volumeKeyListener());") && screen.contains("return (d, code, event) -> volumeKey(event); }"),
                "the tune menu hands its dialogs riding mode's key rule");
        int track = more.indexOf("private void track(Dialog dialog) {");
        check(track > 0 && more.indexOf("if (keys != null) dialog.setOnKeyListener(keys);", track) == track + "private void track(Dialog dialog) {".length() + 13,
                "the menu's track() installs it on every dialog it opens");
        int menu = more.indexOf("static final class RidingSettingsMenu {"), menuEnd = more.indexOf("\n    }\n", menu);
        String menuBody = more.substring(menu, menuEnd);
        int showSheets = count(menuBody, "host.showSheet("), dialogs = count(menuBody, "Dialog("),
                tracked = count(menuBody, "track(dialog);") + count(menuBody, "track(picker);"), shows = count(menuBody, ".show();");
        check(showSheets == 1 && dialogs == 1 && shows == 1 && tracked == 2,
                "the menu opens two dialogs, the consent sheet and the time picker, and tracks both: " + showSheets + "/" + dialogs + "/" + shows + "/" + tracked);
        check(count(screen, "volumeKeys(shown);") == 3, "the tune menu, the still-learning sheet and the question follow the setting too");
        check(screen.contains("offerVolume(shownNow);"), "the question waits for the stopped gate");
        // F06: every way in (a refresh, a press, the hold's look) goes through offerVolume, which asks the offer's speed rule.
        check(screen.contains("if (closed || !session.volumeOffer.shows(stopped, liveGateKmh(SystemClock.elapsedRealtime()), still())) return;")
                && screen.contains("if (volumeSheet != null || sheet != null || learningSheet != null")
                && screen.contains("|| host.dialogShowing() || host.activity() == null || volumeIgnored()) return;"),
                "the question shows only while stopped under 4 mph live, owed, with nothing else open and the buttons not Ignored already");
        check(screen.contains("if (!closed && session.volumeOffer.check(SystemClock.uptimeMillis())) offerVolume(controlsShown(SystemClock.elapsedRealtime()));"),
                "the hold's look opens it only through offerVolume");
        check(count(screen, "session.volumeOffer.shows(") == 1 && count(screen, "offerVolume(") == 4,
                "offerVolume is the one way the question opens (its definition and three callers)");
        int gate = screen.indexOf("private Double liveGateKmh(long now) {");
        String gateBody = gate < 0 ? "" : screen.substring(gate, screen.indexOf("\n    }", gate));
        check(gate > 0 && !gateBody.contains("takeSpeedPeak"), "the live speed takes no peak");
        // F02: the stopped gate's own speed, fast moving evidence included (not round 1's null, -1).
        check(gateBody.contains("return ble == null || !ble.connected() ? null : gateKmh(ble, now);") && !gateBody.contains("null, -1")
                && screen.contains("ble.telemetry.liveSpeedKmh(now), ble.fastSpeedKmh(), ble.fastSpeedMs(), ble.fastMovingKmh(), ble.fastMovingMs(), now);"),
                "the question's speed takes the fast moving evidence controlsShown takes");
        check(screen.contains("if (RidingVolumeKeys.closes(liveKmh(), liveGateKmh(now))) { session.volumeOffer.closedBySpeed(); dismissVolumeOffer(); }"),
                "riding off closes it, still owed, and it waits for a real stop");
        check(screen.contains("shown.setOnCancelListener(d -> { if (volumeSheet == shown) volumeOfferNotNow(); });"), "Back or a tap outside is Not now");
        check(screen.contains("preferences.edit().putString(RidingVolumeKeys.KEY, RidingVolumeKeys.IGNORED).apply();")
                && screen.contains("if (before >= 0) volume.set(before);"), "Ignore saves the setting and puts the volume back");
        // F03: the output goes with the volume, and Ignore asks the output now.
        check(screen.contains("event.getDownTime(), event.getEventTime(), volume.level(), volume.device());")
                && screen.contains("int before = session.volumeOffer.accepted(volume.device());") && !screen.contains("volumeOffer.accepted()"),
                "the press saves the output with the volume, and Ignore puts it back only on that output");
        check(slider.contains("final class RidingVolumeSlider implements RidingVolumeKeys.Route {")
                && slider.contains("audio.getAudioDevicesForAttributes(") && slider.contains("audio.isBluetoothA2dpOn()"),
                "the slider reads AudioManager's media output (Android 13+, and before)");
        check(session.contains("final RidingVolumeKeys.Offer volumeOffer = new RidingVolumeKeys.Offer();"), "the offer lives in the session");
        check(more.contains("selector(T.ridingVolumeKeys(), RidingVolumeKeys.KEY, new String[]{T.ridingVolumeKeysNormal(), T.ridingVolumeKeysIgnored()},")
                && more.contains("new String[]{RidingVolumeKeys.NORMAL, RidingVolumeKeys.IGNORED}, RidingVolumeKeys.NORMAL, null);"),
                "the tune menu's choice, Normal by default");
        check(slider.contains("audio.setStreamVolume(AudioManager.STREAM_MUSIC, RidingVolumeKeys.clamp(index, min, max), 0);"),
                "the slider sets media volume with no panel and no sound");
        check(!slider.contains("FLAG_SHOW_UI") && !slider.contains("adjustStreamVolume") && !slider.contains("adjustSuggestedStreamVolume"),
                "the slider never shows Android's volume panel");
        check(slider.contains("shown = ignored && changeable && max > min;"), "the slider shows only for Ignored, on a phone whose volume changes");
        check(slider.contains("track.speaks(T.ridingVolumeSlider());") && slider.contains("plus ? T.ridingVolumeUp() : T.ridingVolumeDown()"),
                "screen readers hear the track and the buttons by name");
        check(display.contains("new RidingSlider.Track(context, ui, new RidingSlider.Notches() {")
                && slider.contains("new RidingSlider.Track(activity, ui, new RidingSlider.Notches() {"), "both sliders draw with the same parts");
        // Brightness's sun: Volt's own drawn icon, its label at every width, named for TalkBack, in the shared slot.
        String ui = read("src/com/jjricks/volt/Ui.java"), parts = read("src/com/jjricks/volt/RidingSlider.java");
        check(ui.contains("} else if (key.equals(\"sun\")) {"), "Volt's icon set draws a sun");
        check(display.contains("View sun = ui.icon(\"sun\", RidingVolumeKeys.ICON_DP, ui.muted);")
                && display.contains("sun.setContentDescription(T.ridingBrightnessLabel());")
                && display.contains("sun.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);"), "the sun is drawn and read as Brightness");
        check(display.contains("controls = new RidingSlider.Row(context);") && slider.contains("private final class Row extends RidingSlider.Row {"),
                "both rows are the shared row");
        check(display.indexOf("controls.addView(labelSlot,") >= 0 && display.indexOf("controls.addView(labelSlot,") < display.indexOf("controls.addView(minus, minusSize);")
                && slider.indexOf("row.addView(labelSlot,") >= 0 && slider.indexOf("row.addView(labelSlot,") < slider.indexOf("row.addView(button(false), minusSize);"),
                "the label slot comes first in both rows");
        check(count(display, "minusSize.setMarginStart(ui.dp(RidingVolumeKeys.LABEL_GAP_DP));") == 1
                && count(slider, "minusSize.setMarginStart(ui.dp(RidingVolumeKeys.LABEL_GAP_DP));") == 1, "the same gap before both − buttons");
        check(parts.contains("getChildAt(0).getLayoutParams().width = slot.applyAsInt(MeasureSpec.getSize(widthSpec) - getPaddingLeft() - getPaddingRight());"),
                "the shared row sizes its slot from its own width each time it's measured");
        // F01: the two rows' places are decided from the width the frame really gives them, each time they're measured.
        check(screen.contains("frame.addView(new RidingSlider.Pair(host.activity(), ui, volume.view(), display.controls()), new LinearLayout.LayoutParams(-1, -2));")
                && !screen.contains("RidingVolumeKeys.beside("), "riding mode leaves the rows' places to RidingSlider.Pair");
        int pair = parts.indexOf("static final class Pair extends LinearLayout {");
        String pairBody = pair < 0 ? "" : parts.substring(pair, parts.indexOf("\n    }\n", pair));
        check(pairBody.contains("int contentDp = (int) ((MeasureSpec.getSize(widthSpec) - getPaddingLeft() - getPaddingRight()) / getResources().getDisplayMetrics().density);")
                && pairBody.contains("RidingVolumeKeys.beside(contentDp, volume.getVisibility() != View.GONE, brightness.getVisibility() != View.GONE)")
                && pairBody.indexOf("RidingVolumeKeys.beside(") < pairBody.indexOf("super.onMeasure(widthSpec, heightSpec);")
                && !pairBody.contains("screenWidthDp"), "Pair judges its measured width, not the window's");
        // Council round 3, F03: setMarginStart alone is never resolved during measure (LinearLayout reads leftMargin and
        // rightMargin), so the side-by-side rows touched. The gap is set on the resolved side for the layout direction,
        // and only when it changes.
        check(pairBody.contains("boolean rtl = getLayoutDirection() == View.LAYOUT_DIRECTION_RTL;")
                && pairBody.contains("int gap = beside && row == brightness ? ui.dp(RidingVolumeKeys.BESIDE_GAP_DP) : 0;")
                && pairBody.contains("int left = rtl ? 0 : gap, right = rtl ? gap : 0;")
                && pairBody.contains("if (size.getMarginStart() != gap || size.leftMargin != left || size.rightMargin != right) {")
                && pairBody.contains("size.leftMargin = left;") && pairBody.contains("size.rightMargin = right;")
                && count(pairBody, "setMarginStart(") == 1 && pairBody.contains("size.setMarginStart(gap);")
                && !pairBody.contains("setLayoutParams(") && !pairBody.contains("requestLayout()"),
                "the side-by-side gap is really applied (resolved left/right for the direction), changed only when it changes");
        check(slider.contains("row.slot(this::labelSlot);") && screen.contains("display.labelSlot(volume::labelSlot);"),
                "both rows take the volume slider's slot rule");
        check(slider.contains("return RidingVolumeKeys.slot(shown, rowPx, fullPx, shortPx, ui.dp(RidingVolumeKeys.ICON_DP)"),
                "the slot follows the volume row's ladder, the icon when it's hidden");
        // Kit run at 0c9ee38: the off-screen measuring TextView had no LayoutParams, so its second setText crashed
        // (TextView.checkForRelayout reads them) the first time riding mode measured the row.
        check(slider.indexOf("measurer.setLayoutParams(new android.view.ViewGroup.LayoutParams(-2, -2));") > slider.indexOf("measurer = label(labelSp);")
                && slider.indexOf("measurer = label(labelSp);") > 0, "the measuring label has a size before its first setText");
        // Phone side only: nothing here reaches the scooter, and no permission is needed.
        for (String source : new String[]{slider, keys})
            for (String scooter : new String[]{"BleController", "ScooterCommands", "WireCommands", "Protocol.", "ScooterService"})
                check(!source.contains(scooter), "the volume code never reaches the scooter (" + scooter + ")");
        check(!manifest.contains("SET_VOLUME_KEY_LONG_PRESS_LISTENER") && !manifest.contains("MODIFY_AUDIO_SETTINGS"),
                "no new permission");
    }

    private static int count(String text, String part) {
        int n = 0;
        for (int at = text.indexOf(part); at >= 0; at = text.indexOf(part, at + 1)) n++;
        return n;
    }

    private static String read(String path) throws Exception {
        return new String(Files.readAllBytes(Paths.get(path)), StandardCharsets.UTF_8);
    }

    private static void check(boolean condition, String message) { assertions++; if (!condition) throw new AssertionError(message); }
}
