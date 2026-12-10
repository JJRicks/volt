package com.jjricks.volt;

import android.animation.Animator;
import android.app.Activity;
import android.os.Build;
import android.os.SystemClock;
import android.text.Layout;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.accessibility.AccessibilityManager;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

/**
 * The on-screen short-ride message with Undo (owner, Nov 24 2026): "Ride not saved, too short" and an Undo button for
 * about {@link #SHOW_MS} (longer where Android's accessibility timeout asks). It sits in the window's decor, so a page
 * rebuild underneath doesn't remove it: at the window's foot over the page and the dock, or at its top in riding mode,
 * where the stopped Lock and Record buttons are at the foot (#651 F09). It spans the window less its side margins, up to
 * {@link #MAX_WIDTH_DP}, so a fold or a rotation while it shows never pushes Undo off screen (#651 F08). The words wrap
 * at spaces only, never inside a word, and the button never shrinks or wraps: the words give way first (narrow label
 * ladder). It rises a little and fades in, and sinks and fades out on its timeout, Undo or a dismissal (owner, #651);
 * with Android's animations off it simply appears and goes (Motion). Its Undo ignores taps for ShortRideUndoGuard.GUARD_MS
 * after each appearance (owner, Dec 10 2026: it slides in under a finger that may already be tapping), except TalkBack's
 * and Switch Access's activations (#1080 F01); a bar shown again late in its time stays until a moment after that guard
 * (#1080 F02); and a bar on its way out takes none.
 */
final class ShortRideUndoBar {
    /** How long the bar shows. */
    static final long SHOW_MS = 8_000;
    static final int MAX_WIDTH_DP = 560;
    /** How far the bar travels as it comes and goes. */
    static final int TRAVEL_DP = 16;
    static final String TAG = "short_ride_undo", BUTTON_TAG = "short_ride_undo_button";
    private final Activity activity;
    private final Ui ui;
    private View bar;
    private String rideId;
    private boolean top;
    private Animator motion;
    /** When the bar appeared (SystemClock.elapsedRealtime): the tap guard counts from here. */
    private long shownAt;
    /** Set while an accessibility service (TalkBack, Switch Access) activates the Undo: that click skips the guard. */
    private boolean assistive;
    private final Runnable hide = this::dismiss;

    /**
     * The bar's Undo was tapped sinceShownMs after it appeared, assistive when an accessibility service activated it; it
     * counts when ShortRideUndoGuard.accepts(sinceShownMs, assistive).
     */
    interface Undo { void tapped(long sinceShownMs, boolean assistive); }

    ShortRideUndoBar(Activity activity, Ui ui) { this.activity = activity; this.ui = ui; }

    /** The ride the bar shows now, or null (also while it is leaving). */
    String showing() { return bar == null ? null : rideId; }

    /** How long a bar offered at offeredAt (SystemClock.elapsedRealtime) still shows: SHOW_MS, or Android's longer accessibility timeout. */
    static long showFor(Activity activity, long offeredAt) {
        long length = SHOW_MS;
        if (Build.VERSION.SDK_INT >= 29) {
            AccessibilityManager a11y = activity.getSystemService(AccessibilityManager.class);
            if (a11y != null) length = Math.max(length, a11y.getRecommendedTimeoutMillis((int) SHOW_MS,
                    AccessibilityManager.FLAG_CONTENT_TEXT | AccessibilityManager.FLAG_CONTENT_CONTROLS));
        }
        return length - (SystemClock.elapsedRealtime() - offeredAt);
    }

    /**
     * Shows the bar for rideId for showMs, replacing any bar already up. bottomPx keeps it clear of the dock (its height, the
     * navigation bar's included); atTop puts it under the status bar instead (riding mode).
     */
    void show(String rideId, String words, String undoLabel, long showMs, int bottomPx, boolean atTop, Undo undo) {
        dismiss();
        if (showMs <= 0 || activity.isFinishing()) return;
        this.rideId = rideId; this.top = atTop;
        final int maxWidth = ui.dp(MAX_WIDTH_DP);
        LinearLayout row = new LinearLayout(activity) {
            @Override protected void onMeasure(int widthSpec, int heightSpec) {
                int width = View.MeasureSpec.getSize(widthSpec);
                if (width > maxWidth) widthSpec = View.MeasureSpec.makeMeasureSpec(maxWidth, View.MeasureSpec.EXACTLY);
                super.onMeasure(widthSpec, heightSpec);
            }
        };
        row.setTag(TAG);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(ui.dp(16), ui.dp(6), ui.dp(6), ui.dp(6));
        row.setMinimumHeight(ui.dp(56));
        row.setBackground(ui.shape(ui.raised, 16, ui.outline));
        row.setElevation(ui.dp(6));
        row.setClickable(true);
        row.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        TextView text = ui.text(words, 14, false);
        text.setBreakStrategy(Layout.BREAK_STRATEGY_SIMPLE);
        text.setHyphenationFrequency(Layout.HYPHENATION_FREQUENCY_NONE);
        text.setPadding(0, ui.dp(8), ui.dp(8), ui.dp(8));
        row.addView(text, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
        TextView button = ui.secondaryButton(undoLabel, () -> tapped(row, undo));
        button.setTag(BUTTON_TAG);
        // TalkBack's double-tap and Switch Access arrive as this action, touch and keys as a plain click (#1080 F01).
        button.setAccessibilityDelegate(new View.AccessibilityDelegate() {
            @Override public boolean performAccessibilityAction(View host, int action, android.os.Bundle args) {
                if (action != android.view.accessibility.AccessibilityNodeInfo.ACTION_CLICK) return super.performAccessibilityAction(host, action, args);
                assistive = true;
                try { return super.performAccessibilityAction(host, action, args); } finally { assistive = false; }
            }
        });
        button.setSingleLine(true);
        button.setPadding(ui.dp(16), ui.dp(10), ui.dp(16), ui.dp(10));
        row.addView(button, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        int side = ui.dp(12);
        FrameLayout.LayoutParams params = new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT,
                (atTop ? Gravity.TOP : Gravity.BOTTOM) | Gravity.CENTER_HORIZONTAL);
        params.leftMargin = params.rightMargin = side;
        if (atTop) params.topMargin = inset(true) + ui.dp(12);
        else params.bottomMargin = Math.max(bottomPx, inset(false)) + ui.dp(12);
        ((ViewGroup) activity.getWindow().getDecorView()).addView(row, params);
        bar = row;
        shownAt = SystemClock.elapsedRealtime();
        motion = Motion.floatIn(row, travel());
        // Shown again late in its time (a recreation), it still leaves a moment to tap after its fresh guard (#1080 F02).
        row.postDelayed(hide, ShortRideUndoGuard.expiry(shownAt + showMs, shownAt) - shownAt);
    }

    /**
     * A tap on row's Undo (touch, keys, and accessibility services' activations all arrive as this click): none while the
     * row is leaving or replaced; inside the guard a touch or key is ignored and the bar stays; after it, or from an
     * accessibility service at any time, the bar goes and the Undo runs.
     */
    private void tapped(View row, Undo undo) {
        if (bar != row) return;
        long since = SystemClock.elapsedRealtime() - shownAt;
        boolean assisted = assistive;
        if (ShortRideUndoGuard.accepts(since, assisted)) dismiss();
        if (undo != null) undo.tapped(since, assisted);
    }

    /** Takes the bar away: it sinks and fades out (at once with animations off). */
    void dismiss() {
        View shown = bar;
        bar = null; rideId = null;
        if (shown == null) return;
        shown.removeCallbacks(hide);
        // Leaving, it is no longer the bar: no tag, no taps.
        shown.setTag(null); shown.setClickable(false);
        motion = Motion.floatOut(shown, travel(), motion, () -> { if (shown.getParent() instanceof ViewGroup) ((ViewGroup) shown.getParent()).removeView(shown); });
    }

    /** The way in and out: up from below at the foot, down from above at the top. */
    private float travel() { return (top ? -1 : 1) * ui.dp(TRAVEL_DP); }

    private int inset(boolean atTop) {
        WindowInsets insets = activity.getWindow().getDecorView().getRootWindowInsets();
        if (insets == null) return 0;
        if (Build.VERSION.SDK_INT >= 30) {
            android.graphics.Insets bars = insets.getInsets(atTop ? WindowInsets.Type.statusBars() | WindowInsets.Type.displayCutout()
                    : WindowInsets.Type.navigationBars() | WindowInsets.Type.ime());
            return atTop ? bars.top : bars.bottom;
        }
        return atTop ? insets.getSystemWindowInsetTop() : insets.getSystemWindowInsetBottom();
    }
}
