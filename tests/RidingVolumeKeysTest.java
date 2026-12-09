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

    /** The newest press is the one watched; a press of the other button starts its own watch. */
    private static void twoButtons() {
        RidingVolumeKeys.Offer offer = new RidingVolumeKeys.Offer();
        offer.key(false, PRESS, UP, 0, 0, 0, 3);
        offer.key(false, PRESS, DOWN, 0, 1_000, 1_000, 4);
        check(offer.checkAt() == 2_500, "the newest press is watched");
        offer.key(false, RELEASE, UP, 0, 0, 1_200, 4);
        check(offer.checkAt() == 2_500, "the other button's release doesn't end the watch");
        offer.key(false, RELEASE, DOWN, 0, 1_000, 1_300, 4);
        check(offer.checkAt() == -1 && !offer.check(2_500), "its own release ends it");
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

    /** Beside brightness only on a wide window with both sliders; otherwise rows (or none). */
    private static void placement() {
        check(RidingVolumeKeys.beside(false, true, true), "wide, both: beside");
        check(!RidingVolumeKeys.beside(true, true, true), "narrow, both: stacked");
        check(!RidingVolumeKeys.beside(false, true, false) && !RidingVolumeKeys.beside(false, false, true)
                && !RidingVolumeKeys.beside(true, false, false), "one or none: no shared row");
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
        check(count(screen, "volumeKeys(shown);") == 3, "the tune menu, the still-learning sheet and the question follow the setting too");
        check(screen.contains("offerVolume(shownNow);"), "the question waits for the stopped gate");
        check(screen.contains("if (closed || !stopped || !session.volumeOffer.pending() || volumeSheet != null || sheet != null || learningSheet != null")
                && screen.contains("|| host.dialogShowing() || host.activity() == null || volumeIgnored()) return;"),
                "the question shows only while stopped, owed, with nothing else open and the buttons not Ignored already");
        check(screen.contains("if (peakKmh != null && peakKmh >= RidingFrames.MENU_CLOSE_KMH) dismissVolumeOffer();"), "riding off closes it, still owed");
        check(screen.contains("shown.setOnCancelListener(d -> { if (volumeSheet == shown) volumeOfferNotNow(); });"), "Back or a tap outside is Not now");
        check(screen.contains("preferences.edit().putString(RidingVolumeKeys.KEY, RidingVolumeKeys.IGNORED).apply();")
                && screen.contains("if (before >= 0) volume.set(before);"), "Ignore saves the setting and puts the volume back");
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
