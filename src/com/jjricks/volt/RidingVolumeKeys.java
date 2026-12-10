package com.jjricks.volt;

/**
 * Riding mode and the phone's volume buttons (owner, Dec 9 2026): phone mounts often press and hold one, and a held
 * volume up turns music up to an unsafe level. Pure Java; RidingScreen feeds it the key events MainActivity's window
 * gets, and RidingVolumeSlider shows the on-screen volume.
 * <ul>
 * <li>Normal (the default): the buttons work as Android has them.
 * <li>Ignored: while riding mode's window has the keys (it is in front, the screen on), every volume up or down event,
 *     its repeats and its release included, is kept from Android, so the volume never changes and Android's volume
 *     panel never shows. Riding mode shows its own volume slider instead. Outside riding mode, with the screen off or
 *     with another window in front (the notification shade, another app), the buttons work as usual.
 * <li>The one-time offer: in Normal, a volume button held {@link #HOLD_MS} or longer is most likely a mount, so riding
 *     mode offers to ignore the buttons, once a session, when the rider is stopped. Until the rider answers, the
 *     buttons keep working as usual (owner, Dec 9): "Ignore volume buttons" saves Ignored and puts the volume back to
 *     where it was before the first held press; "Not now" (or closing the question) never asks again in that session.
 * </ul>
 * Nothing here talks to the scooter: it is the phone's volume only.
 */
final class RidingVolumeKeys {
    private RidingVolumeKeys() {}

    /** app_settings: "normal" (the default, and anything unknown) or "ignored". */
    static final String KEY = "riding_volume_keys", NORMAL = "normal", IGNORED = "ignored";
    /** android.view.KeyEvent's codes and actions (KEYCODE_VOLUME_UP, KEYCODE_VOLUME_DOWN, ACTION_DOWN, ACTION_UP). */
    static final int KEYCODE_VOLUME_UP = 24, KEYCODE_VOLUME_DOWN = 25, ACTION_DOWN = 0, ACTION_UP = 1;
    /** A volume button held this long in Normal is taken for a mount pressing it. */
    static final long HOLD_MS = 1500;
    /** The volume slider's track never gets narrower than this to make room for its label (dp). */
    static final int MIN_TRACK_DP = 120;
    /** The slider row's fixed parts: the − and + buttons (56 dp each) and the track's margins (10 dp each side). */
    static final int BUTTONS_DP = 56 * 2 + 10 * 2;
    /** The space after the label or the icon, before the − button (dp). */
    static final int LABEL_GAP_DP = 10;
    /** The label slot's icon (dp): the volume row's speaker, and the brightness row's sun, its only label. */
    static final int ICON_DP = 24;

    /** Only a stored "ignored" ignores: a missing, old or unknown value keeps the buttons working. */
    static boolean ignored(String stored) { return IGNORED.equals(stored); }

    /** The two volume buttons; mute, media and every other key are never touched. */
    static boolean volumeKey(int keyCode) { return keyCode == KEYCODE_VOLUME_UP || keyCode == KEYCODE_VOLUME_DOWN; }

    /** The space between the volume row and the brightness row when they share a row (dp). */
    static final int BESIDE_GAP_DP = 24;

    /**
     * Where the volume row goes: beside the brightness row when both show and the width riding mode's frame really gives
     * its rows is wide enough that each half keeps a track of MIN_TRACK_DP with its label at the narrowest rung (the
     * icon); otherwise each in its own row, the volume row above, so brightness keeps the bottom edge. contentDp is that
     * width as measured: the window less the root's display-cutout and system-bar insets and riding mode's padding (its
     * drift included). At 600 dp, riding mode's wide rule, two halves would leave each track about 100 dp (council round
     * 1, F03), so they stack until the halves have room; a cutout's inset counts too (council round 2, F01).
     */
    static boolean beside(int contentDp, boolean volumeShown, boolean brightnessShown) {
        if (!volumeShown || !brightnessShown) return false;
        int halfDp = (contentDp - BESIDE_GAP_DP) / 2;
        return track(halfDp, ICON_DP, BUTTONS_DP, LABEL_GAP_DP) >= MIN_TRACK_DP;
    }

    /**
     * The slider label's rung (narrow-label ladder: full, then short, then the speaker icon): 0 for the full word, 1
     * for the short one, -1 for the icon alone. rowPx is the row's width; fullPx and shortPx the label's measured widths
     * at its size (never shrunk); fixedPx the buttons and margins; minTrackPx the narrowest the track may get; gapPx the
     * space after the label.
     */
    static int rung(float rowPx, float fullPx, float shortPx, float fixedPx, float minTrackPx, float gapPx) {
        float room = rowPx - fixedPx - minTrackPx;
        return TileRung.first(new float[]{fullPx + gapPx, shortPx + gapPx}, room);
    }

    /**
     * The label slot's width (px) in a slider row rowPx wide. The volume row and the brightness row both take it, so
     * their − buttons and tracks line up, stacked or side by side: while the volume row shows, the volume label's rung
     * (its full or short word as laid out, else the icon); otherwise the icon (brightness's sun has no words).
     */
    static int slot(boolean volumeShown, int rowPx, int fullPx, int shortPx, int iconPx, int fixedPx, int minTrackPx, int gapPx) {
        if (!volumeShown) return iconPx;
        int rung = rung(rowPx, fullPx, shortPx, fixedPx, minTrackPx, gapPx);
        return rung == 0 ? fullPx : rung == 1 ? shortPx : iconPx;
    }

    /** The track's width (px) in a row rowPx wide whose label slot is slotPx: what the slot, its gap and the buttons leave. */
    static int track(int rowPx, int slotPx, int fixedPx, int gapPx) { return rowPx - slotPx - gapPx - fixedPx; }

    /** One step of the − or + button from the stream's index now, kept between its least and most. */
    static int step(int now, int delta, int min, int max) { return clamp(now + delta, min, max); }

    static int clamp(int index, int min, int max) { return Math.max(min, Math.min(max, index)); }

    /** The slider's notch from a tap or drag along the track (t from 0 at the left end to 1 at the right). */
    static int notch(float t, int notches) {
        return Math.max(0, Math.min(notches, Math.round(t * notches)));
    }

    /**
     * Whether the question, open now, closes: the tune menu's close speed reached by the peak since the last look or by
     * the live speed (either may be null: no reading since, or none fresh).
     */
    static boolean closes(Double peakKmh, Double liveKmh) { return atSpeed(peakKmh) || atSpeed(liveKmh); }

    /** At or above the tune menu's close speed (RidingFrames.MENU_CLOSE_KMH, 4 mph); null (no reading) is not. */
    static boolean atSpeed(Double kmh) { return kmh != null && kmh >= RidingFrames.MENU_CLOSE_KMH; }

    /**
     * The media output now (council round 2, F03): Android keeps a volume per output, so a level saved on the speaker
     * must never be put back on a headset that connected while the question waited. RidingVolumeSlider reads it from
     * AudioManager; any int naming the output works (-1 when the phone gives none).
     */
    interface Route { int device(); }

    /**
     * One riding session's hold watch and its one-time offer (kept in RidingSession, so a fold, a rotation or a theme
     * change keeps it; leaving riding mode starts the next session afresh).
     */
    static final class Offer {
        enum State { WATCHING, PENDING, DECLINED, ACCEPTED }

        /** A press of a volume button that starts within this long of the last release continues the same burst. */
        static final long BURST_GAP_MS = 500;

        private State state = State.WATCHING;
        /**
         * Each button's press (index 0 up, 1 down): its down time and whether its release is still to come. Android
         * repeats only the newest held key, so a mount's held up comes back with its own down time after the rider's tap
         * of down; tracking each button keeps that press known (council round 1, F09).
         */
        private final long[] downMs = {Long.MIN_VALUE, Long.MIN_VALUE};
        private final boolean[] open = new boolean[2];
        /** When the last watched press was released (event ms), so a press right after it continues its burst. */
        private long releasedMs = Long.MIN_VALUE;
        /**
         * The volume before the burst that held: its first press's, never replaced within the burst (council round 2,
         * F05). Every later press in a burst happens at a level the burst already moved, up or down.
         */
        private int volumeBefore = -1;
        /** The media output (Route) volumeBefore was read on. */
        private int routeBefore = -1;
        /** The question closed at riding speed: it waits for a real stop (stationary at 0) before it shows again. */
        private boolean waitStop;

        State state() { return state; }
        /** The question is owed: waiting for the rider to stop, or showing. */
        boolean pending() { return state == State.PENDING; }

        /**
         * A key event riding mode's window got. ignored: the setting is Ignored now. volume: the media stream's index
         * before Android acts on this event (-1 unknown). True when riding mode keeps the event from Android: a volume
         * key in Ignored. In Normal every event passes, while the question is owed too (owner, Dec 9); any other key
         * always passes.
         */
        boolean key(boolean ignored, int action, int keyCode, int repeat, long downMs, long eventMs, int volume) {
            return key(ignored, action, keyCode, repeat, downMs, eventMs, volume, -1);
        }

        /** As above, with the media output (Route.device()) the volume was read on. */
        boolean key(boolean ignored, int action, int keyCode, int repeat, long downMs, long eventMs, int volume, int route) {
            if (!volumeKey(keyCode)) return false;
            if (ignored) { open[0] = open[1] = false; return true; }
            // Owed, declined or accepted: no press is watched any more, so a mount letting go and pressing again while
            // the question waits never replaces the volume from before the first held press.
            if (state != State.WATCHING) return false;
            int i = keyCode == KEYCODE_VOLUME_UP ? 0 : 1;
            if (action == ACTION_DOWN) {
                // A press not seen yet (or one already held when riding mode opened). A fresh first press, with no other
                // press down and none just let go, starts a burst: the volume before it is the one to put back. A press
                // during a burst (the rider tapping or holding the other button while a mount holds one, a mount bouncing
                // on a bump) or a late repeat never replaces it: its level is one the burst already moved, louder after an
                // up hold, near-muted after a down hold.
                if (downMs != this.downMs[i]) {
                    boolean fresh = repeat == 0 && !open[1 - i] && (releasedMs == Long.MIN_VALUE || downMs - releasedMs >= BURST_GAP_MS);
                    if (fresh || volumeBefore < 0) { volumeBefore = volume; routeBefore = route; }
                    this.downMs[i] = downMs;
                }
                open[i] = true;
                held(eventMs - downMs);
            } else if (action == ACTION_UP) {
                // Only the release of a press being watched counts: one from a press Volt never saw down is not a hold.
                if (open[i] && downMs == this.downMs[i]) {
                    open[i] = false;
                    releasedMs = eventMs;
                    // A press whose repeats never came (a phone that sends none) still counts by its length.
                    held(eventMs - downMs);
                }
            }
            return false;
        }

        /** The look HOLD_MS after a press went down: still down with no release means held (no repeats needed). */
        boolean check(long nowMs) {
            if (state != State.WATCHING) return false;
            for (int i = 0; i < 2; i++) {
                if (open[i] && nowMs - downMs[i] >= HOLD_MS) { state = State.PENDING; return true; }
            }
            return false;
        }

        /** When the next look is due (uptime ms): the earliest open press's down time plus HOLD_MS, or -1 with none. */
        long checkAt() {
            if (state != State.WATCHING) return -1;
            long at = -1;
            for (int i = 0; i < 2; i++) {
                if (open[i] && (at < 0 || downMs[i] + HOLD_MS < at)) at = downMs[i] + HOLD_MS;
            }
            return at;
        }

        /**
         * Whether the owed question may show now (council round 1, F06): stopped (the tune disc's gate), the live speed
         * under the tune menu's close speed (null: no fresh reading, as the tune menu's own reopening reads it), and, after
         * the question closed at riding speed, a real stop since (still: stationary at 0), so the gate's 2 s hold while
         * pulling away never brings it back.
         */
        boolean shows(boolean stopped, Double liveKmh, boolean still) {
            if (still) waitStop = false;
            return state == State.PENDING && stopped && !waitStop && !atSpeed(liveKmh);
        }

        /** The question closed at riding speed: still owed, it waits for the next real stop. */
        void closedBySpeed() { if (state == State.PENDING) waitStop = true; }

        /** "Not now", or the question closed without an answer: the buttons work, and this session never asks again. */
        void declined() { if (state == State.PENDING) state = State.DECLINED; }

        /**
         * "Ignore volume buttons": the stream index to put back (the volume before the burst that held), or -1 when
         * Volt never saw one or the media output changed since it was read (routeNow: Route.device() now; council round
         * 2, F03), so a headset that connected meanwhile keeps its own level. The setting itself is the caller's to save.
         */
        int accepted(int routeNow) {
            if (state != State.PENDING) return -1;
            state = State.ACCEPTED;
            return routeNow == routeBefore ? volumeBefore : -1;
        }

        /** accepted(routeNow) for presses fed without an output (the 7-argument key): the same output. */
        int accepted() { return accepted(-1); }

        private void held(long ms) {
            if (state == State.WATCHING && ms >= HOLD_MS) state = State.PENDING;
        }
    }
}
