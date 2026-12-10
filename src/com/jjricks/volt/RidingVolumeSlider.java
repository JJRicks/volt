package com.jjricks.volt;

import android.app.Activity;
import android.content.Context;
import android.database.ContentObserver;
import android.media.AudioManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

/**
 * Riding mode's media volume slider, shown while the volume buttons are Ignored (RidingVolumeKeys): a label, −, the
 * notched track and +, from the brightness slider's parts (RidingSlider) and in its style. It sets the media stream
 * (STREAM_MUSIC, what music and navigation voices play on) straight through AudioManager with no flags, so Android's
 * volume panel never shows and no sound plays. It follows a change made anywhere else (a headset's buttons, the
 * notification shade) while it is on screen. A phone whose volume can't be changed (AudioManager.isVolumeFixed) gets
 * no slider.
 *
 * The label follows the narrow-label ladder: "Volume", then "Vol.", then the speaker icon alone, whichever first leaves
 * the track {@link RidingVolumeKeys#MIN_TRACK_DP}; the words are never shrunk or broken. The brightness row's sun takes
 * a label slot as wide as this one ({@link #labelSlot}), so the two tracks line up. Screen readers hear the − and + by
 * name and the track as "Media volume" with its percent.
 */
final class RidingVolumeSlider implements RidingVolumeKeys.Route {
    private final Activity activity;
    private final Ui ui;
    private final AudioManager audio;
    private final int min, max;
    private final boolean shown;
    private final Row row;
    private final RidingSlider.Track track;
    /** Lays the label's words out off screen, as the label would, for the slot's width. */
    private final TextView measurer;
    private int fullPx = -1, shortPx = -1;
    private boolean listening;

    /** Android keeps each stream's volume in its system settings: a change there may be the media volume's. */
    private final ContentObserver changes = new ContentObserver(new Handler(Looper.getMainLooper())) {
        @Override public void onChange(boolean selfChange) { track.invalidate(); }
    };

    /** ignored: the volume buttons are Ignored, so riding mode shows the slider (unless the phone's volume is fixed). */
    RidingVolumeSlider(Activity activity, Ui ui, float labelSp, boolean ignored) {
        this.activity = activity;
        this.ui = ui;
        audio = activity.getSystemService(AudioManager.class);
        boolean changeable = audio != null && !audio.isVolumeFixed();
        max = changeable ? audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC) : 0;
        min = changeable && Build.VERSION.SDK_INT >= 28 ? Math.min(max, audio.getStreamMinVolume(AudioManager.STREAM_MUSIC)) : 0;
        shown = ignored && changeable && max > min;

        measurer = label(labelSp);
        // Never attached: it needs its own wrap_content size for setText and measure (TextView reads it on a new text).
        measurer.setLayoutParams(new android.view.ViewGroup.LayoutParams(-2, -2));
        row = new Row(activity, labelSp);
        row.slot(this::labelSlot);
        row.setTag("riding_volume_slider");
        track = new RidingSlider.Track(activity, ui, new RidingSlider.Notches() {
            @Override public int count() { return max - min; }
            @Override public int notch() { int level = level(); return level < 0 ? -1 : level - min; }
            @Override public void choose(int notch) { set(min + notch); }
        });
        track.speaks(T.ridingVolumeSlider());
        track.setTag("riding_volume_track");
        // The label slot: the words or the speaker at its start; its width is labelSlot's, like the brightness row's.
        FrameLayout labelSlot = new FrameLayout(activity);
        labelSlot.addView(row.label, new FrameLayout.LayoutParams(-2, -2, Gravity.START | Gravity.CENTER_VERTICAL));
        labelSlot.addView(row.icon, new FrameLayout.LayoutParams(ui.dp(RidingVolumeKeys.ICON_DP), ui.dp(RidingVolumeKeys.ICON_DP),
                Gravity.START | Gravity.CENTER_VERTICAL));
        row.addView(labelSlot, new LinearLayout.LayoutParams(ui.dp(RidingVolumeKeys.ICON_DP), -1));
        LinearLayout.LayoutParams minusSize = new LinearLayout.LayoutParams(ui.dp(56), ui.dp(56));
        minusSize.setMarginStart(ui.dp(RidingVolumeKeys.LABEL_GAP_DP));
        row.addView(button(false), minusSize);
        LinearLayout.LayoutParams trackSize = new LinearLayout.LayoutParams(0, ui.dp(56), 1);
        trackSize.setMarginStart(ui.dp(10));
        trackSize.setMarginEnd(ui.dp(10));
        row.addView(track, trackSize);
        row.addView(button(true), new LinearLayout.LayoutParams(ui.dp(56), ui.dp(56)));
        row.setVisibility(shown ? View.VISIBLE : View.GONE);
        row.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener() {
            @Override public void onViewAttachedToWindow(View v) { listen(true); }
            @Override public void onViewDetachedFromWindow(View v) { listen(false); }
        });
    }

    /**
     * The label slot's width (px) for a slider row rowPx wide, for this row and the brightness row alike
     * (RidingVolumeKeys.slot): the label's words as laid out or the speaker while this row shows, else the icon's.
     */
    int labelSlot(int rowPx) {
        widths();
        return RidingVolumeKeys.slot(shown, rowPx, fullPx, shortPx, ui.dp(RidingVolumeKeys.ICON_DP), ui.dp(RidingVolumeKeys.BUTTONS_DP),
                ui.dp(RidingVolumeKeys.MIN_TRACK_DP), ui.dp(RidingVolumeKeys.LABEL_GAP_DP));
    }

    /**
     * The label's full and short words as laid out (px), measured once: the screen is built again for a new text size.
     * Only the widths are kept, never the words (catalog rule R2).
     */
    private void widths() {
        if (fullPx >= 0) return;
        int full = laidOut(T.ridingVolume()), brief = laidOut(T.ridingVolumeShort());
        fullPx = full;
        shortPx = brief;
    }

    /** How wide the label lays these words out on one line (px), as it would at wrap_content. */
    private int laidOut(String words) {
        measurer.setText(words);
        measurer.measure(View.MeasureSpec.UNSPECIFIED, View.MeasureSpec.UNSPECIFIED);
        return measurer.getMeasuredWidth();
    }

    private TextView label(float labelSp) {
        TextView label = ui.text(T.ridingVolume(), labelSp, true);
        label.setTextColor(ui.muted);
        label.setMaxLines(1);
        return label;
    }

    /** The row: gone unless the volume buttons are Ignored. */
    View view() { return row; }
    boolean shown() { return shown; }

    /** The media stream's index now, or -1 when the phone gives none. */
    int level() {
        if (audio == null) return -1;
        try { return audio.getStreamVolume(AudioManager.STREAM_MUSIC); } catch (RuntimeException e) { return -1; }
    }

    /**
     * The media output now (RidingVolumeKeys.Route; council round 2, F03): from Android 13 the devices media plays on
     * (AudioManager.getAudioDevicesForAttributes), folded into one number; before that, Bluetooth audio, a wired headset or
     * the phone itself. -1 when the phone gives none.
     */
    @Override public int device() {
        if (audio == null) return -1;
        try {
            if (Build.VERSION.SDK_INT >= 33) {
                java.util.List<android.media.AudioDeviceInfo> out = audio.getAudioDevicesForAttributes(new android.media.AudioAttributes.Builder()
                        .setUsage(android.media.AudioAttributes.USAGE_MEDIA).build());
                if (out.isEmpty()) return -1;
                int route = 0;
                for (android.media.AudioDeviceInfo device : out) route = route * 31 + device.getType();
                return route;
            }
            if (audio.isBluetoothA2dpOn()) return android.media.AudioDeviceInfo.TYPE_BLUETOOTH_A2DP;
            if (audio.isWiredHeadsetOn()) return android.media.AudioDeviceInfo.TYPE_WIRED_HEADSET;
            return android.media.AudioDeviceInfo.TYPE_BUILTIN_SPEAKER;
        } catch (RuntimeException e) { return -1; }
    }

    /** Sets the media volume, with no panel and no sound (flags 0); the phone may refuse, as Android's safe volume does. */
    void set(int index) {
        if (audio == null || audio.isVolumeFixed()) return;
        int max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC);
        int min = Build.VERSION.SDK_INT >= 28 ? Math.min(max, audio.getStreamMinVolume(AudioManager.STREAM_MUSIC)) : 0;
        try { audio.setStreamVolume(AudioManager.STREAM_MUSIC, RidingVolumeKeys.clamp(index, min, max), 0); }
        catch (RuntimeException refused) { /* Do Not Disturb or a device policy: the volume stays as it is */ }
        track.invalidate();
    }

    /**
     * Volume changes made elsewhere (a headset's buttons, the notification shade) redraw the track, only while the row is
     * on screen: Android saves each stream's volume in its system settings, so watching them catches the media volume's.
     */
    private void listen(boolean on) {
        if (on == listening || on && !shown) return;
        try {
            if (on) activity.getContentResolver().registerContentObserver(Settings.System.CONTENT_URI, true, changes);
            else activity.getContentResolver().unregisterContentObserver(changes);
            listening = on;
        } catch (RuntimeException alreadyGone) { listening = false; }
        track.invalidate();
    }

    private void changed(int delta) {
        int now = level();
        if (now < 0) return;
        int next = RidingVolumeKeys.step(now, delta, min, max);
        if (next != now) set(next);
        Haptics.tick(track);
        track.invalidate();
    }

    private View button(boolean plus) {
        FrameLayout button = new FrameLayout(activity);
        button.setBackground(ui.shape(ui.dark ? ui.surface : ui.raised, 28, 0));
        button.setClickable(true);
        button.setFocusable(true);
        button.setContentDescription(plus ? T.ridingVolumeUp() : T.ridingVolumeDown());
        button.setOnClickListener(v -> changed(plus ? 1 : -1));
        button.setTag(plus ? "riding_volume_up" : "riding_volume_down");
        button.addView(new RidingSlider.Sign(activity, ui, plus), new FrameLayout.LayoutParams(ui.dp(24), ui.dp(24), Gravity.CENTER));
        return button;
    }

    /** The row, choosing its label's rung from its own width each time it is measured (its slot's width too). */
    private final class Row extends RidingSlider.Row {
        final TextView label;
        final View icon;
        private int rung = Integer.MIN_VALUE;

        Row(Context context, float labelSp) {
            super(context);
            label = label(labelSp);
            label.setTag("riding_volume_label");
            // The track says "Media volume"; the label would only say it again.
            label.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            icon = ui.icon("sound", RidingVolumeKeys.ICON_DP, ui.muted);
            icon.setTag("riding_volume_icon");
            icon.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            icon.setVisibility(View.GONE);
        }

        @Override protected void onMeasure(int widthSpec, int heightSpec) {
            int width = MeasureSpec.getSize(widthSpec) - getPaddingLeft() - getPaddingRight();
            if (MeasureSpec.getMode(widthSpec) != MeasureSpec.UNSPECIFIED) {
                String full = T.ridingVolume(), brief = T.ridingVolumeShort();
                widths();
                int next = RidingVolumeKeys.rung(width, fullPx, shortPx,
                        ui.dp(RidingVolumeKeys.BUTTONS_DP), ui.dp(RidingVolumeKeys.MIN_TRACK_DP), ui.dp(RidingVolumeKeys.LABEL_GAP_DP));
                if (next != rung || next >= 0 && !label.getText().toString().equals(next == 0 ? full : brief)) {
                    rung = next;
                    if (next >= 0) label.setText(next == 0 ? full : brief);
                    label.setVisibility(next >= 0 ? View.VISIBLE : View.GONE);
                    icon.setVisibility(next >= 0 ? View.GONE : View.VISIBLE);
                }
            }
            super.onMeasure(widthSpec, heightSpec);
        }
    }
}
