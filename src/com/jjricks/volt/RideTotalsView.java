package com.jjricks.volt;

import android.os.LocaleList;
import android.text.Layout;
import android.text.SpannableString;
import android.text.Spanned;
import android.text.TextPaint;
import android.text.style.AbsoluteSizeSpan;
import android.text.style.ForegroundColorSpan;
import android.util.TypedValue;
import android.view.View;
import android.view.ViewGroup;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.TimeZone;

/**
 * The Ride page's riding totals (2.0.7, the owner's pick of three layouts): a TOTALS label and four tiles above Recent
 * rides, Today · 3 days · This week · This month, each with the distance large, the period small above it, and the ride
 * count and riding time under it ("6 rides · 2h 39m"). RideTotals does the sums; this draws them.
 *
 * <p>Narrow widths and large text step down, never to a broken word or smaller text (the narrow-label ladder):
 * <ol>
 *   <li>four in a row, full labels, count and time on one line;</li>
 *   <li>four in a row, the short labels (Week, Month), count and time on two lines;</li>
 *   <li>two rows of two, full labels, count and time on one line, then on two lines;</li>
 *   <li>two rows of two where "both" units do not fit on one line: miles above kilometres; then the short labels;</li>
 *   <li>one tile per row (RideTotalsLadder), and where even that doesn't fit, lines wrap between words.</li>
 * </ol>
 * Hidden while there are no saved rides. The totals follow the clock on their own: at the next local midnight, and
 * whenever the page shows again (back from the background), so Today never shows yesterday's rides.
 */
final class RideTotalsView {
    private final Ui ui;
    private final android.content.SharedPreferences preferences;
    /** The TOTALS label and the tiles; the Ride page puts it above Recent rides. */
    final LinearLayout view;
    private final Tiles tiles;
    private List<RideTotals.Ride> rides = Collections.emptyList();
    private RideTotals.Period[] periods;
    /**
     * The phone's first day of the week. Read once: a change to the phone's languages or regional preferences recreates
     * the activity, and the page with it.
     */
    private final int firstDay;

    RideTotalsView(Ui ui, android.content.SharedPreferences preferences) {
        this.ui = ui; this.preferences = preferences;
        view = new LinearLayout(ui.context); view.setOrientation(LinearLayout.VERTICAL);
        view.setVisibility(View.GONE);
        firstDay = RideTotals.firstDayOfWeek(phoneLocale());
        view.addView(ui.sectionLabel(T.ridesTotalsTitle()));
        tiles = new Tiles(); view.addView(tiles, new LinearLayout.LayoutParams(-1, -2));
    }

    /** The Ride page's summaries, as it read them for Recent rides; only the saved rides count. */
    void update(List<RideStore.Summary> summaries) {
        List<RideTotals.Ride> next = RideTotals.saved(summaries);
        // The Ride page refreshes often (each reading); the tiles change only when the rides, the day, the week's first
        // day or the units do.
        if (next.equals(rides) && periods != null && countedFor == key()) return;
        rides = next;
        recount();
    }
    /** What the tiles were last counted for besides the rides: the day (its midnight), the week's first day and the units. */
    private long countedFor;
    private long key() {
        long now = RideTotals.clock.getAsLong();
        long midnight = RideTotals.bounds(now, TimeZone.getDefault(), firstDay)[RideTotals.TODAY];
        return midnight * 31 * 31 + firstDay * 31L + units().hashCode();
    }
    /** Stops the midnight refresh, with the screen. */
    void close() { tiles.removeCallbacks(tiles.tick); }

    private void recount() {
        tiles.removeCallbacks(tiles.tick);
        if (rides.isEmpty()) { view.setVisibility(View.GONE); periods = null; return; }
        long now = RideTotals.clock.getAsLong();
        TimeZone zone = TimeZone.getDefault();
        periods = RideTotals.of(rides, now, zone, firstDay);
        countedFor = key();
        view.setVisibility(View.VISIBLE);
        tiles.show();
        long midnight = RideTotals.bounds(now, zone, firstDay)[RideTotals.PERIODS];
        tiles.postDelayed(tiles.tick, Math.max(1_000L, midnight - now + 1_000L));
    }
    /** The phone's own locale, not Volt's language choice: the week starts as the phone's calendar does. */
    private Locale phoneLocale() {
        try {
            LocaleList system = AppLanguage.systemLocales(ui.context);
            if (system != null && !system.isEmpty()) return system.get(0);
        } catch (RuntimeException unavailable) { }
        return Locale.getDefault();
    }

    private String units() { return preferences.getString("units", "mi"); }
    private static String label(int period, boolean shortLabel) {
        switch (period) {
            case RideTotals.TODAY: return T.ridesTotalsToday();
            case RideTotals.THREE_DAYS: return T.ridesTotalsThreeDays();
            case RideTotals.WEEK: return shortLabel ? T.ridesTotalsWeekShort() : T.ridesTotalsWeek();
            default: return shortLabel ? T.ridesTotalsMonthShort() : T.ridesTotalsMonth();
        }
    }
    private static String count(RideTotals.Period p) { int rides = p.rides; return T.ridesTotalsRides(rides, rides); }
    private static String time(RideTotals.Period p) { return HubText.justBackRideTimeValue(p.elapsedMs).render(); }
    private String spoken(int period, RideTotals.Period p) {
        if (p.rides == 0) return T.ridesTotalsDescriptionNone(label(period, false));
        RideTotals.Distance kind = RideTotals.distance(p);
        if (kind == RideTotals.Distance.UNMEASURED)
            return T.ridesTotalsDescriptionUnmeasured(label(period, false), count(p), HubText.justBackRideTimeSpoken(p.elapsedMs).render());
        if (kind == RideTotals.Distance.PARTIAL)
            return T.ridesTotalsDescriptionPartial(label(period, false), RideText.distance(p.km, units(), 1), count(p),
                    HubText.justBackRideTimeSpoken(p.elapsedMs).render());
        return T.ridesTotalsDescription(label(period, false), RideText.distance(p.km, units(), 1), count(p),
                HubText.justBackRideTimeSpoken(p.elapsedMs).render());
    }
    /** A distance with its numbers in the value's size and colour, and its units smaller and muted. */
    private CharSequence styled(Formatted value) {
        SpannableString text = new SpannableString(value);
        int from = 0;
        for (int i = 0; i <= value.numbers(); i++) {
            int to = i < value.numbers() ? value.numberStart(i) : text.length();
            if (to > from) {
                text.setSpan(new AbsoluteSizeSpan(Math.round(ui.sp(11.5f))), from, to, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
                text.setSpan(new ForegroundColorSpan(ui.muted), from, to, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
            }
            if (i < value.numbers()) from = value.numberEnd(i);
        }
        return text;
    }

    /** The four tiles, laid out by the first rung of the ladder that fits. */
    private final class Tiles extends ViewGroup {
        final Runnable tick = RideTotalsView.this::recount;
        private final LinearLayout[] tile = new LinearLayout[RideTotals.PERIODS];
        private final TextView[] label = new TextView[RideTotals.PERIODS], value = new TextView[RideTotals.PERIODS],
                metric = new TextView[RideTotals.PERIODS], detail = new TextView[RideTotals.PERIODS], time = new TextView[RideTotals.PERIODS];
        private final CharSequence[] whole = new CharSequence[RideTotals.PERIODS], miles = new CharSequence[RideTotals.PERIODS],
                kilometres = new CharSequence[RideTotals.PERIODS];
        private int columns = 4;
        /** The rung on the tiles now, and the totals it was applied to (a new count applies it again). */
        private int applied = -1, shown, appliedShown = -1;

        Tiles() {
            super(ui.context);
            for (int i = 0; i < RideTotals.PERIODS; i++) {
                LinearLayout t = new LinearLayout(ui.context); t.setOrientation(LinearLayout.VERTICAL);
                t.setBackground(ui.shape(ui.surface, 16, 0)); t.setPadding(ui.dp(10), ui.dp(10), ui.dp(10), ui.dp(11));
                label[i] = ui.caption(""); label[i].setMaxLines(1);
                value[i] = ui.text("", 19, true); value[i].setMaxLines(1); value[i].setPadding(0, ui.dp(6), 0, 0);
                metric[i] = ui.text("", 19, true); metric[i].setMaxLines(1); metric[i].setPadding(0, ui.dp(2), 0, 0); metric[i].setVisibility(View.GONE);
                detail[i] = ui.caption(""); detail[i].setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f * ui.textScale); detail[i].setMaxLines(1); detail[i].setPadding(0, ui.dp(5), 0, 0);
                time[i] = ui.caption(""); time[i].setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f * ui.textScale); time[i].setMaxLines(1); time[i].setPadding(0, ui.dp(2), 0, 0);
                for (TextView part : new TextView[]{label[i], value[i], metric[i], detail[i], time[i]}) {
                    part.setHyphenationFrequency(Layout.HYPHENATION_FREQUENCY_NONE);
                    part.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
                    t.addView(part);
                }
                t.setFocusable(true); t.setTag(i == RideTotals.TODAY ? "ride_totals_today" : i == RideTotals.THREE_DAYS ? "ride_totals_three_days"
                        : i == RideTotals.WEEK ? "ride_totals_week" : "ride_totals_month");
                tile[i] = t; addView(t);
            }
        }
        @Override protected void onWindowVisibilityChanged(int visibility) {
            super.onWindowVisibilityChanged(visibility);
            // Back on screen (the app resumed, or the page came back): the day may have changed while it was away.
            if (visibility == VISIBLE && !rides.isEmpty()) recount();
        }
        void show() {
            String units = units();
            for (int i = 0; i < RideTotals.PERIODS; i++) {
                RideTotals.Period p = periods[i];
                whole[i] = styled(RideText.distance(p.km, units, 1));
                miles[i] = styled(RideText.distance(p.km, "mi", 1));
                kilometres[i] = styled(RideText.distance(p.km, "km", 1));
                // No measured distance reads one dash (not 0.0, and never one per unit); a partial sum is marked (#662 review F03).
                RideTotals.Distance kind = RideTotals.distance(p);
                if (kind == RideTotals.Distance.UNMEASURED) { whole[i] = T.ridesTotalsDistanceNone(); miles[i] = whole[i]; kilometres[i] = null; }
                if (kind == RideTotals.Distance.PARTIAL) { whole[i] = partial(p, units); miles[i] = partial(p, "mi"); kilometres[i] = partial(p, "km"); }
                tile[i].setContentDescription(spoken(i, p));
            }
            shown++;
            requestLayout();
        }
        /** A partly measured period's distance in these units, marked as at least the sum ("≥26.7 mi"). */
        private CharSequence partial(RideTotals.Period p, String units) {
            return styled(Fmt.compose(T.RIDES_TOTALS_DISTANCE_PARTIAL, RideText.distance(p.km, units, 1)));
        }
        private float width(TextView view, CharSequence text) { return text == null ? 0 : Layout.getDesiredWidth(text, (TextPaint) view.getPaint()); }
        private String detailText(RideTotals.Period p, boolean twoLines) {
            if (p.rides == 0) return T.ridesTotalsNone();
            return twoLines ? count(p) : T.ridesTotalsDetail(count(p), time(p));
        }
        /** Whether every tile's content fits a column of this width at this rung. */
        private boolean fits(float column, boolean shortLabel, boolean twoLines, boolean stacked) {
            for (int i = 0; i < RideTotals.PERIODS; i++) {
                RideTotals.Period p = periods[i];
                float content = width(label[i], label(i, shortLabel));
                content = Math.max(content, stacked ? Math.max(width(value[i], miles[i]), width(metric[i], kilometres[i])) : width(value[i], whole[i]));
                content = Math.max(content, width(detail[i], detailText(p, twoLines)));
                if (twoLines && p.rides > 0) content = Math.max(content, width(time[i], time(p)));
                if (content + tile[i].getPaddingLeft() + tile[i].getPaddingRight() > column) return false;
            }
            return true;
        }
        private void apply(boolean shortLabel, boolean twoLines, boolean stacked, boolean wrap) {
            for (int i = 0; i < RideTotals.PERIODS; i++) {
                RideTotals.Period p = periods[i];
                // Where no rung fits, every line may wrap, between words, rather than being cut (#662 review F05).
                for (TextView part : new TextView[]{label[i], value[i], metric[i], detail[i], time[i]}) part.setMaxLines(wrap ? Integer.MAX_VALUE : 1);
                label[i].setText(label(i, shortLabel));
                value[i].setText(stacked ? miles[i] : whole[i]);
                metric[i].setText(stacked ? kilometres[i] : "");
                metric[i].setVisibility(stacked ? VISIBLE : GONE);
                // An unmeasured period's one dash stands alone.
                if (kilometres[i] == null) metric[i].setVisibility(GONE);
                detail[i].setText(detailText(p, twoLines));
                boolean timeLine = twoLines && p.rides > 0;
                time[i].setText(timeLine ? time(p) : "");
                time[i].setVisibility(timeLine ? VISIBLE : GONE);
            }
        }

        @Override protected void onMeasure(int widthSpec, int heightSpec) {
            int width = MeasureSpec.getSize(widthSpec), gap = ui.dp(8);
            if (periods != null) {
                boolean dual = units().equals("dual");
                RideTotalsLadder.Choice choice = RideTotalsLadder.choose(dual, rung -> fits((width - (rung[RideTotalsLadder.COLUMNS] - 1f) * gap)
                        / rung[RideTotalsLadder.COLUMNS], rung[RideTotalsLadder.SHORT_LABELS] == 1, rung[RideTotalsLadder.TWO_LINES] == 1, rung[RideTotalsLadder.STACKED] == 1));
                int[] rung = choice.rung();
                columns = rung[RideTotalsLadder.COLUMNS];
                // Text set only when the rung or the totals change, so measuring never asks for another layout.
                int key = choice.rung * 2 + (choice.wrap ? 1 : 0);
                if (key != applied || shown != appliedShown) {
                    applied = key; appliedShown = shown;
                    apply(rung[RideTotalsLadder.SHORT_LABELS] == 1, rung[RideTotalsLadder.TWO_LINES] == 1, rung[RideTotalsLadder.STACKED] == 1, choice.wrap);
                }
            }
            int columnWidth = (width - (columns - 1) * gap) / columns, height = 0;
            for (int row = 0; row < RideTotals.PERIODS / columns; row++) {
                int rowHeight = 0;
                for (int c = 0; c < columns; c++) {
                    getChildAt(row * columns + c).measure(MeasureSpec.makeMeasureSpec(columnWidth, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED));
                    rowHeight = Math.max(rowHeight, getChildAt(row * columns + c).getMeasuredHeight());
                }
                // A row's tiles share its height.
                for (int c = 0; c < columns; c++)
                    getChildAt(row * columns + c).measure(MeasureSpec.makeMeasureSpec(columnWidth, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(rowHeight, MeasureSpec.EXACTLY));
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
                    int x = c * (columnWidth + gap), left = rtl ? getWidth() - x - columnWidth : x;
                    child.layout(left, y, left + columnWidth, y + child.getMeasuredHeight());
                    rowHeight = Math.max(rowHeight, child.getMeasuredHeight());
                }
                y += rowHeight + gap;
            }
        }
    }
}
