package com.jjricks.volt;

import android.content.SharedPreferences;
import android.graphics.Paint;
import android.text.SpannableStringBuilder;
import android.text.Spanned;
import android.text.style.AbsoluteSizeSpan;
import android.text.style.ForegroundColorSpan;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.List;
import java.util.Locale;
import java.util.TimeZone;

/**
 * PROTOTYPE (2.0.7 N1, phase 1: renders for the owner to pick a layout). Riding totals on the Ride page in one of three
 * layouts, chosen by the hidden "ride_totals_layout" preference: "a" four tiles in a row, "b" one card with a period
 * switcher, "c" a compact text line under Recent rides. The words are English literals until the owner picks one;
 * phase 2 moves the chosen layout's words into the catalog and drops the other two layouts and the preference.
 */
final class RideTotalsView {
    static final String LAYOUT_KEY = "ride_totals_layout", PERIOD_KEY = "ride_totals_period";
    private static final String[] FULL = {"Today", "3 days", "This week", "This month"};
    private static final String[] SHORT = {"Today", "3 days", "Week", "Month"};

    private final Ui ui;
    private final SharedPreferences preferences;
    final String layout;
    /** What the screen adds to the page: for "a" and "b" a section label and the totals; for "c" the line alone. */
    final LinearLayout view;
    private final Tiles tiles;
    private final TextView bigValue, bigSub;
    private final LineFlow line;
    private RideTotals.Period[] periods;
    private int period;

    RideTotalsView(Ui ui, SharedPreferences preferences) {
        this.ui = ui; this.preferences = preferences;
        String chosen = preferences.getString(LAYOUT_KEY, "a");
        layout = "b".equals(chosen) || "c".equals(chosen) ? chosen : "a";
        view = new LinearLayout(ui.context); view.setOrientation(LinearLayout.VERTICAL);
        view.setVisibility(View.GONE);
        period = Math.max(0, Math.min(RideTotals.PERIODS - 1, preferences.getInt(PERIOD_KEY, RideTotals.WEEK)));
        if (layout.equals("a")) {
            view.addView(ui.sectionLabel("Totals"));
            tiles = new Tiles(); view.addView(tiles, new LinearLayout.LayoutParams(-1, -2));
            bigValue = null; bigSub = null; line = null;
        } else if (layout.equals("b")) {
            view.addView(ui.sectionLabel("Totals"));
            LinearLayout card = ui.card(); card.setPadding(ui.dp(14), ui.dp(12), ui.dp(14), ui.dp(14));
            SegmentedSelector switcher = new SegmentedSelector(ui, "Totals period", FULL, choice -> {
                period = choice; preferences.edit().putInt(PERIOD_KEY, choice).apply(); showBig();
            });
            switcher.setWrapChoices(true); switcher.setBalancedRows(true);
            switcher.select(period, false);
            card.addView(switcher, new LinearLayout.LayoutParams(-1, -2));
            bigValue = ui.text("", 34, true); bigValue.setPadding(ui.dp(2), ui.dp(14), ui.dp(2), 0);
            card.addView(bigValue);
            bigSub = ui.caption(""); bigSub.setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, 13 * ui.textScale);
            bigSub.setPadding(ui.dp(2), ui.dp(6), ui.dp(2), 0);
            card.addView(bigSub);
            view.addView(card);
            tiles = null; line = null;
        } else {
            line = new LineFlow(); line.setPadding(ui.dp(4), 0, ui.dp(4), ui.dp(8));
            view.addView(line, new LinearLayout.LayoutParams(-1, -2));
            tiles = null; bigValue = null; bigSub = null;
        }
    }

    /** The stopped (saved) rides from the list the Ride page already read; hidden while there are none. */
    void update(List<RideStore.Summary> stopped) {
        if (stopped == null || stopped.isEmpty()) { view.setVisibility(View.GONE); return; }
        periods = RideTotals.of(stopped, RideTotals.clock.getAsLong(), TimeZone.getDefault(), Locale.getDefault());
        view.setVisibility(View.VISIBLE);
        if (tiles != null) tiles.show();
        else if (bigValue != null) showBig();
        else line.show();
    }

    private String units() { return preferences.getString("units", "mi"); }
    private Formatted distance(double km) { return RideText.distance(km, units(), 1); }
    private static String rides(int n) { return n == 1 ? "1 ride" : n + " rides"; }
    private static String time(long ms) { long minutes = Math.max(0, ms) / 60_000L; return String.format(Locale.US, "%d:%02d", minutes / 60, minutes % 60); }
    private String sub(RideTotals.Period p) { return p.rides == 0 ? "No rides" : rides(p.rides) + " · " + time(p.elapsedMs); }
    private String spoken(int i, RideTotals.Period p) { return FULL[i] + ", " + distance(p.km) + ", " + (p.rides == 0 ? "no rides" : rides(p.rides) + ", " + time(p.elapsedMs)); }
    /** The number in the text's size and colour, its unit smaller and muted. */
    private CharSequence styled(Formatted value, float unitSp) {
        String[] parts = units().equals("dual") ? null : RideText.numberAndRest(value);
        if (parts == null) return value.toString();
        SpannableStringBuilder text = new SpannableStringBuilder(parts[0]);
        if (!parts[1].isEmpty()) {
            int start = text.length(); text.append(' ').append(parts[1]);
            text.setSpan(new AbsoluteSizeSpan(Math.round(ui.sp(unitSp))), start, text.length(), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
            text.setSpan(new ForegroundColorSpan(ui.muted), start, text.length(), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        }
        return text;
    }

    // ---- (b) one card with a switcher --------------------------------------------------------------------------------
    private void showBig() {
        if (periods == null) return;
        RideTotals.Period p = periods[period];
        bigValue.setText(styled(distance(p.km), 15));
        bigSub.setText(sub(p));
        bigValue.setContentDescription(spoken(period, p)); bigSub.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
    }

    // ---- (a) four tiles ---------------------------------------------------------------------------------------------
    /**
     * Four tiles in a row. The narrow-label ladder: full labels with "n rides · h:mm" on one line; else the short labels
     * ("Week", "Month") with the rides and the time on two lines; else two rows of two tiles with the full labels.
     */
    private final class Tiles extends ViewGroup {
        private final LinearLayout[] tile = new LinearLayout[RideTotals.PERIODS];
        private final TextView[] label = new TextView[RideTotals.PERIODS], value = new TextView[RideTotals.PERIODS], sub = new TextView[RideTotals.PERIODS];
        private int columns = 4;
        Tiles() {
            super(ui.context);
            for (int i = 0; i < RideTotals.PERIODS; i++) {
                LinearLayout t = new LinearLayout(ui.context); t.setOrientation(LinearLayout.VERTICAL);
                t.setBackground(ui.shape(ui.surface, 16, 0)); t.setPadding(ui.dp(10), ui.dp(10), ui.dp(10), ui.dp(11));
                label[i] = ui.caption(FULL[i]); label[i].setMaxLines(1);
                value[i] = ui.text("", 19, true); value[i].setMaxLines(1); value[i].setPadding(0, ui.dp(6), 0, 0);
                sub[i] = ui.caption(""); sub[i].setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, 11.5f * ui.textScale); sub[i].setPadding(0, ui.dp(5), 0, 0);
                t.addView(label[i]); t.addView(value[i]); t.addView(sub[i]);
                t.setFocusable(true);
                tile[i] = t; addView(t);
            }
        }
        void show() {
            for (int i = 0; i < RideTotals.PERIODS; i++) {
                RideTotals.Period p = periods[i];
                value[i].setText(styled(distance(p.km), 11.5f));
                tile[i].setContentDescription(spoken(i, p));
            }
            requestLayout();
        }
        private float width(TextView view, CharSequence text) {
            Paint paint = view.getPaint();
            float widest = 0;
            for (String part : text.toString().split("\n")) widest = Math.max(widest, paint.measureText(part));
            return widest;
        }
        /** The widest content of tile i at this rung, padding included. */
        private float need(int i, boolean shortLabel, boolean twoLines) {
            RideTotals.Period p = periods[i];
            float content = Math.max(width(label[i], shortLabel ? SHORT[i] : FULL[i]), Math.max(value[i].getPaint().measureText(value[i].getText().toString()) , width(sub[i], subText(p, twoLines))));
            return content + tile[i].getPaddingLeft() + tile[i].getPaddingRight();
        }
        private String subText(RideTotals.Period p, boolean twoLines) {
            if (p.rides == 0) return "No rides";
            return twoLines ? rides(p.rides) + "\n" + time(p.elapsedMs) : rides(p.rides) + " · " + time(p.elapsedMs);
        }
        private void rung(boolean shortLabel, boolean twoLines) {
            for (int i = 0; i < RideTotals.PERIODS; i++) {
                String l = shortLabel ? SHORT[i] : FULL[i];
                if (!l.contentEquals(label[i].getText())) label[i].setText(l);
                String s = subText(periods[i], twoLines);
                if (!s.contentEquals(sub[i].getText())) sub[i].setText(s);
            }
        }
        @Override protected void onMeasure(int widthSpec, int heightSpec) {
            int width = MeasureSpec.getSize(widthSpec), gap = ui.dp(8);
            if (periods != null) {
                float four = (width - 3f * gap) / 4f;
                boolean[][] rungs = {{false, false}, {true, false}, {true, true}};
                columns = 2; boolean[] chosen = {false, false};
                for (boolean[] r : rungs) {
                    boolean fits = true;
                    for (int i = 0; i < RideTotals.PERIODS && fits; i++) fits = need(i, r[0], r[1]) <= four;
                    if (fits) { columns = 4; chosen = r; break; }
                }
                rung(chosen[0], chosen[1]);
            }
            int columnWidth = (width - (columns - 1) * gap) / columns, rows = RideTotals.PERIODS / columns, height = 0;
            for (int row = 0; row < rows; row++) {
                int rowHeight = 0;
                for (int c = 0; c < columns; c++) {
                    View child = getChildAt(row * columns + c);
                    child.measure(MeasureSpec.makeMeasureSpec(columnWidth, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED));
                    rowHeight = Math.max(rowHeight, child.getMeasuredHeight());
                }
                // Equal heights across a row.
                for (int c = 0; c < columns; c++) getChildAt(row * columns + c).measure(MeasureSpec.makeMeasureSpec(columnWidth, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(rowHeight, MeasureSpec.EXACTLY));
                height += rowHeight + (row > 0 ? gap : 0);
            }
            setMeasuredDimension(width, height + ui.dp(10));
        }
        @Override protected void onLayout(boolean changed, int l, int t, int r, int b) {
            int gap = ui.dp(8), columnWidth = (getWidth() - (columns - 1) * gap) / columns, y = 0;
            boolean rtl = getLayoutDirection() == LAYOUT_DIRECTION_RTL;
            for (int row = 0; row < RideTotals.PERIODS / columns; row++) {
                int rowHeight = 0;
                for (int c = 0; c < columns; c++) {
                    View child = getChildAt(row * columns + c);
                    int x = c * (columnWidth + gap); int left = rtl ? getWidth() - x - columnWidth : x;
                    child.layout(left, y, left + columnWidth, y + child.getMeasuredHeight());
                    rowHeight = Math.max(rowHeight, child.getMeasuredHeight());
                }
                y += rowHeight + gap;
            }
        }
    }

    // ---- (c) a compact line -----------------------------------------------------------------------------------------
    /**
     * "Today 4.2 mi · 3 days 11.8 · Week 23.5 · Month 61.0": wraps only between periods, never inside one, and a dot
     * never starts or ends a line.
     */
    private final class LineFlow extends ViewGroup {
        private boolean[] skipped = new boolean[0];
        LineFlow() { super(ui.context); }
        void show() {
            removeAllViews();
            for (int i = 0; i < RideTotals.PERIODS; i++) {
                RideTotals.Period p = periods[i];
                if (i > 0) { TextView dot = ui.text("·", 13, false); dot.setTextColor(ui.dim); dot.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO); addView(dot); }
                SpannableStringBuilder text = new SpannableStringBuilder(SHORT[i]);
                text.setSpan(new ForegroundColorSpan(ui.muted), 0, text.length(), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
                text.append('\u00a0');
                Formatted d = distance(p.km);
                String[] parts = RideText.numberAndRest(d);
                // The unit once, on the first period, as a sentence would; dual units keep both on each.
                text.append(i == 0 || parts == null || units().equals("dual") ? d.toString().replace(' ', '\u00a0') : parts[0]);
                TextView item = ui.text("", 13, false); item.setText(text); item.setSingleLine(true);
                item.setContentDescription(spoken(i, p)); item.setFocusable(true);
                addView(item);
            }
        }
        @Override protected void onMeasure(int widthSpec, int heightSpec) {
            int width = MeasureSpec.getSize(widthSpec), available = Math.max(1, width - getPaddingLeft() - getPaddingRight());
            int x = 0, y = getPaddingTop(), rowHeight = 0, gap = ui.dp(7), lineGap = ui.dp(4);
            skipped = new boolean[getChildCount()];
            for (int i = 0; i < getChildCount(); i++) getChildAt(i).measure(MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED), MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED));
            for (int i = 0; i < getChildCount(); i++) {
                View child = getChildAt(i);
                boolean dot = i % 2 == 1;
                if (dot) {
                    // A dot goes only where the period after it fits on the same line.
                    int after = x + child.getMeasuredWidth() + gap + getChildAt(i + 1).getMeasuredWidth();
                    if (after > available) { skipped[i] = true; y += rowHeight + lineGap; x = 0; rowHeight = 0; continue; }
                }
                x += child.getMeasuredWidth() + gap; rowHeight = Math.max(rowHeight, child.getMeasuredHeight());
            }
            setMeasuredDimension(width, y + rowHeight + getPaddingBottom());
        }
        @Override protected void onLayout(boolean changed, int l, int t, int r, int b) {
            int x = 0, y = getPaddingTop(), rowHeight = 0, gap = ui.dp(7), lineGap = ui.dp(4);
            boolean rtl = getLayoutDirection() == LAYOUT_DIRECTION_RTL;
            for (int i = 0; i < getChildCount(); i++) {
                View child = getChildAt(i); int w = child.getMeasuredWidth(), h = child.getMeasuredHeight();
                if (i < skipped.length && skipped[i]) { child.layout(0, 0, 0, 0); y += rowHeight + lineGap; x = 0; rowHeight = 0; continue; }
                int left = rtl ? getWidth() - getPaddingRight() - x - w : getPaddingLeft() + x;
                child.layout(left, y, left + w, y + h);
                x += w + gap; rowHeight = Math.max(rowHeight, h);
            }
        }
    }
}
