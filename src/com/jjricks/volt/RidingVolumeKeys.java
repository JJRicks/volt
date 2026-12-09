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

    /**
     * Where the volume row goes: beside the brightness row when the window is wide (riding mode's own narrow rule, under
     * 600 dp) and both show; otherwise each in its own row, the volume row above, so brightness keeps the bottom edge.
     */
    static boolean beside(boolean narrow, boolean volumeShown, boolean brightnessShown) {
        return !narrow && volumeShown && brightnessShown;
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
     * One riding session's hold watch and its one-time offer (kept in RidingSession, so a fold, a rotation or a theme
     * change keeps it; leaving riding mode starts the next session afresh).
     */
    static final class Offer {
        enum State { WATCHING, PENDING, DECLINED, ACCEPTED }

        private State state = State.WATCHING;
        /** The press being watched: its key, its down time, whether its release has come, and the volume first seen. */
        private int pressKey = -1;
        private long pressDownMs = Long.MIN_VALUE;
        private boolean pressOpen;
        private int volumeBefore = -1;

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
            if (!volumeKey(keyCode)) return false;
            if (ignored) { pressOpen = false; return true; }
            // Owed, declined or accepted: no press is watched any more, so a mount letting go and pressing again while
            // the question waits never replaces the volume from before the first held press.
            if (state != State.WATCHING) return false;
            if (action == ACTION_DOWN) {
                // A new press (or one already held when riding mode opened): the volume before it, as far as Volt saw.
                if (keyCode != pressKey || downMs != pressDownMs) {
                    pressKey = keyCode;
                    pressDownMs = downMs;
                    volumeBefore = volume;
                }
                pressOpen = true;
                held(eventMs - downMs);
            } else if (action == ACTION_UP) {
                if (keyCode == pressKey && downMs == pressDownMs) pressOpen = false;
                // A press whose repeats never came (a phone that sends none) still counts by its length.
                held(eventMs - downMs);
            }
            return false;
        }

        /** The look HOLD_MS after a press went down: still down with no release means held (no repeats needed). */
        boolean check(long nowMs) {
            if (state != State.WATCHING || !pressOpen || nowMs - pressDownMs < HOLD_MS) return false;
            state = State.PENDING;
            return true;
        }

        /** When the look for the press now held is due (uptime ms), or -1 with none to watch. */
        long checkAt() { return state == State.WATCHING && pressOpen ? pressDownMs + HOLD_MS : -1; }

        /** "Not now", or the question closed without an answer: the buttons work, and this session never asks again. */
        void declined() { if (state == State.PENDING) state = State.DECLINED; }

        /**
         * "Ignore volume buttons": the stream index to put back (the volume first seen for the held press), or -1 when
         * Volt never saw one. The setting itself is the caller's to save.
         */
        int accepted() {
            if (state != State.PENDING) return -1;
            state = State.ACCEPTED;
            return volumeBefore;
        }

        private void held(long ms) {
            if (state == State.WATCHING && ms >= HOLD_MS) state = State.PENDING;
        }
    }
}
