package com.jjricks.volt;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.os.Bundle;
import android.view.MotionEvent;
import android.view.View;
import android.view.accessibility.AccessibilityNodeInfo;
import android.widget.LinearLayout;
import java.util.function.IntUnaryOperator;

/**
 * The parts riding mode's sliders share: the row with its label slot, the notched track and the bold − and + signs.
 * The brightness slider (RidingDisplay) and the volume slider (RidingVolumeSlider) are built from them, so the two look
 * and feel the same and their tracks line up.
 */
final class RidingSlider {
    private RidingSlider() {}

    /** What a track shows and changes: notches 0..count(), the one now (or -1 for none), and a pick. */
    interface Notches {
        int count();
        int notch();
        void choose(int notch);
    }

    /**
     * A slider's row: its label slot (the first child: the volume's words or speaker, brightness's sun), then −, the track
     * and +. Each time it is measured the slot takes the width {@link #slot} gives for the row's width, the same rule
     * for both rows (RidingVolumeKeys.slot), so stacked or side by side their − buttons and tracks line up.
     */
    static class Row extends LinearLayout {
        private IntUnaryOperator slot;
        Row(Context context) {
            super(context);
            setOrientation(LinearLayout.HORIZONTAL);
            setGravity(android.view.Gravity.CENTER_VERTICAL);
        }
        /** The label slot's width (px) for a row of the given width (px, padding taken off). */
        void slot(IntUnaryOperator slot) { this.slot = slot; requestLayout(); }
        @Override protected void onMeasure(int widthSpec, int heightSpec) {
            if (slot != null && getChildCount() > 0 && MeasureSpec.getMode(widthSpec) != MeasureSpec.UNSPECIFIED)
                getChildAt(0).getLayoutParams().width = slot.applyAsInt(MeasureSpec.getSize(widthSpec) - getPaddingLeft() - getPaddingRight());
            super.onMeasure(widthSpec, heightSpec);
        }
    }

    /**
     * The volume row and the brightness row (either may be gone): beside each other when the width riding mode's frame
     * really gives them has room for both tracks (RidingVolumeKeys.beside), else stacked, the volume row above. It
     * decides each time it's measured, so the root's display-cutout and system-bar insets count, whenever they arrive
     * (council round 2, F01), and so does brightness's row coming or going.
     */
    static final class Pair extends LinearLayout {
        private final Ui ui;
        private final View volume, brightness;
        Pair(Context context, Ui ui, View volume, View brightness) {
            super(context);
            this.ui = ui;
            this.volume = volume;
            this.brightness = brightness;
            setOrientation(LinearLayout.VERTICAL);
            addView(volume, RidingDisplay.slot(ui));
            addView(brightness, RidingDisplay.slot(ui));
        }
        @Override protected void onMeasure(int widthSpec, int heightSpec) {
            if (MeasureSpec.getMode(widthSpec) != MeasureSpec.UNSPECIFIED) {
                int contentDp = (int) ((MeasureSpec.getSize(widthSpec) - getPaddingLeft() - getPaddingRight()) / getResources().getDisplayMetrics().density);
                boolean beside = RidingVolumeKeys.beside(contentDp, volume.getVisibility() != View.GONE, brightness.getVisibility() != View.GONE);
                setOrientation(beside ? LinearLayout.HORIZONTAL : LinearLayout.VERTICAL);
                // Beside: two equal halves, BESIDE_GAP_DP apart; stacked: each the full width. Always 56 dp tall, 8 dp below
                // what's above (RidingDisplay.slot).
                boolean rtl = getLayoutDirection() == View.LAYOUT_DIRECTION_RTL;
                for (View row : new View[]{volume, brightness}) {
                    LinearLayout.LayoutParams size = (LinearLayout.LayoutParams) row.getLayoutParams();
                    size.width = beside ? 0 : -1;
                    size.weight = beside ? 1 : 0;
                    // The gap goes on the brightness row's start side. LinearLayout lays out with leftMargin/rightMargin;
                    // setMarginStart alone only stores the start margin for a later resolution that a measure pass never
                    // triggers, so the rows touched (council round 3, F03). Set the start margin and its resolved side,
                    // only when they change.
                    int gap = beside && row == brightness ? ui.dp(RidingVolumeKeys.BESIDE_GAP_DP) : 0;
                    int left = rtl ? 0 : gap, right = rtl ? gap : 0;
                    if (size.getMarginStart() != gap || size.leftMargin != left || size.rightMargin != right) {
                        size.setMarginStart(gap);
                        size.leftMargin = left;
                        size.rightMargin = right;
                    }
                }
            }
            super.onMeasure(widthSpec, heightSpec);
        }
    }

    /** A bold − or +. */
    static final class Sign extends View {
        private final boolean plus;
        private final Ui ui;
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        Sign(Context context, Ui ui, boolean plus) {
            super(context);
            this.ui = ui;
            this.plus = plus;
            paint.setColor(ui.text);
            paint.setStrokeCap(Paint.Cap.ROUND);
            paint.setStrokeWidth(ui.dp(3.5f));
        }
        @Override protected void onDraw(Canvas canvas) {
            float w = getWidth(), h = getHeight(), inset = ui.dp(3);
            canvas.drawLine(inset, h / 2, w - inset, h / 2, paint);
            if (plus) canvas.drawLine(w / 2, inset, w / 2, h - inset, paint);
        }
    }

    /**
     * The notched level: a tick per notch (taller every fifth), filled up to the current one; a tap or drag picks a
     * notch, with a haptic tick for each new one. Silent for screen readers unless {@link #speaks} names it.
     */
    static final class Track extends View {
        private final Ui ui;
        private final Notches notches;
        private final Paint tickPaint = new Paint(Paint.ANTI_ALIAS_FLAG), fill = new Paint(Paint.ANTI_ALIAS_FLAG),
                rail = new Paint(Paint.ANTI_ALIAS_FLAG), thumb = new Paint(Paint.ANTI_ALIAS_FLAG);
        private int dragged = -1;
        private boolean speaks;
        Track(Context context, Ui ui, Notches notches) {
            super(context);
            this.ui = ui;
            this.notches = notches;
            tickPaint.setColor(ui.muted);
            rail.setColor(ui.dark ? ui.surface : ui.raised);
            fill.setColor(ui.accent);
            thumb.setColor(ui.text);
            setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        }

        /**
         * Screen readers hear it as a slider with this name and its level as a percent, and can step it (swipe up or
         * down in TalkBack); each step ticks like a tap.
         */
        void speaks(CharSequence name) {
            speaks = true;
            setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
            setFocusable(true);
            setContentDescription(name);
        }

        private float left() { return ui.dp(14); }
        private float right() { return getWidth() - ui.dp(14); }
        private float x(int notch) { return left() + (right() - left()) * notch / Math.max(1, notches.count()); }
        @Override protected void onDraw(Canvas canvas) {
            int notch = notches.notch(), count = notches.count();
            float cy = getHeight() / 2f, half = ui.dp(4);
            canvas.drawRoundRect(left() - half, cy - half, right() + half, cy + half, half, half, rail);
            for (int n = 0; n <= count; n++) {
                float x = x(n), tall = n % 5 == 0 ? ui.dp(11) : ui.dp(7);
                tickPaint.setStrokeWidth(ui.dp(2));
                canvas.drawLine(x, cy - tall - half, x, cy - half - ui.dp(2), tickPaint);
            }
            if (notch < 0) return;
            canvas.drawRoundRect(left() - half, cy - half, x(notch) + half, cy + half, half, half, fill);
            canvas.drawCircle(x(notch), cy, ui.dp(11), thumb);
            canvas.drawCircle(x(notch), cy, ui.dp(6), fill);
        }
        @Override public boolean onTouchEvent(MotionEvent event) {
            int action = event.getActionMasked();
            if (action == MotionEvent.ACTION_DOWN || action == MotionEvent.ACTION_MOVE) {
                getParent().requestDisallowInterceptTouchEvent(true);
                float t = (event.getX() - left()) / Math.max(1, right() - left());
                int notch = RidingVolumeKeys.notch(t, notches.count());
                if (notch != dragged && notch != notches.notch()) {
                    notches.choose(notch);
                    Haptics.tick(this);
                }
                dragged = notch;
                invalidate();
                return true;
            }
            if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) { dragged = -1; return true; }
            return super.onTouchEvent(event);
        }

        @Override public void onInitializeAccessibilityNodeInfo(AccessibilityNodeInfo info) {
            super.onInitializeAccessibilityNodeInfo(info);
            if (!speaks) return;
            int count = Math.max(1, notches.count()), notch = Math.max(0, notches.notch());
            info.setClassName(android.widget.SeekBar.class.getName());
            info.setRangeInfo(AccessibilityNodeInfo.RangeInfo.obtain(AccessibilityNodeInfo.RangeInfo.RANGE_TYPE_PERCENT,
                    0, 100, Math.round(100f * notch / count)));
            if (notch < count) info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_FORWARD);
            if (notch > 0) info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_BACKWARD);
        }
        @Override public boolean performAccessibilityAction(int action, Bundle arguments) {
            if (speaks && (action == AccessibilityNodeInfo.ACTION_SCROLL_FORWARD || action == AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD)) {
                int now = Math.max(0, notches.notch());
                int next = RidingVolumeKeys.step(now, action == AccessibilityNodeInfo.ACTION_SCROLL_FORWARD ? 1 : -1, 0, notches.count());
                if (next == now) return false;
                notches.choose(next);
                Haptics.tick(this);
                invalidate();
                return true;
            }
            return super.performAccessibilityAction(action, arguments);
        }
    }
}
