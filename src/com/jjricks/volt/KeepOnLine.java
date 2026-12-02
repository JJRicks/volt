package com.jjricks.volt;

import android.content.Context;
import android.view.Gravity;
import android.widget.TextView;

/**
 * Home's charging view, under its readings: one quiet line while Keep the scooter on while charging has raised this
 * charge's lock duration (KeepOnCharging), "Lock duration 24 h while charging · back to 6 h after", with the rider's own
 * value. The narrow-label ladder: the full words on one line where they fit, else the short ones ("Lock 24 h · then
 * 6 h"), which wrap between words where even they don't; never a broken word or smaller text. Clean's fixed slot may
 * have no room for it ({@link #fits}, as the estimate tip's slot): then it takes none.
 */
final class KeepOnLine extends TextView {
    /** The view tag validations find it by. */
    static final String TAG = "home_keep_on_line";
    /** Clean: false where its fixed slot has no room for the line (ChargingHero.onMeasure, ChargingFit.extraFits). */
    boolean fits = true;
    /** The hours Volt set and the hours it puts back; 0 before the first. */
    private int now, back;
    /** The two rungs, rendered when measured (in the language current then). */
    private Msg full, brief;
    /** The rung showing: 0 full, 1 short; -1 none chosen yet. */
    int rung = -1;

    KeepOnLine(Context context, Ui ui) {
        super(context);
        setTag(TAG);
        setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, 13 * ui.textScale);
        setTypeface(ui.medium());
        setTextColor(ui.muted);
        setGravity(Gravity.CENTER);
        setIncludeFontPadding(true);
        setPadding(ui.dp(8), ui.dp(8), ui.dp(8), ui.dp(2));
        setVisibility(GONE);
    }

    /** The hours Volt set (24) and the rider's, which it puts back after; the words in the current language. */
    void hours(int set, int rider) {
        if (set == now && rider == back && full != null) return;
        now = set; back = rider;
        full = M.chargingKeepOnLine(M.mainValueHoursShort(Fmt.integer(set)), M.mainValueHoursShort(Fmt.integer(rider)));
        brief = M.chargingKeepOnLineShort(M.mainValueHoursShort(Fmt.integer(set)), M.mainValueHoursShort(Fmt.integer(rider)));
        setContentDescription(full.render());
        rung = -1;
        requestLayout();
    }

    @Override protected void onMeasure(int widthSpec, int heightSpec) {
        if (!fits) { setMeasuredDimension(MeasureSpec.getSize(widthSpec), 0); return; }
        int room = MeasureSpec.getSize(widthSpec) - getPaddingLeft() - getPaddingRight();
        String fullText = full == null ? "" : full.render(), briefText = brief == null ? "" : brief.render();
        android.text.TextPaint paint = getPaint();
        int next = MeasureSpec.getMode(widthSpec) == MeasureSpec.UNSPECIFIED ? 0
                : TileRung.first(new float[] {paint.measureText(fullText), paint.measureText(briefText)}, room);
        // Neither on one line: the short words, wrapped between words.
        if (next < 0) next = 1;
        String text = next == 0 ? fullText : briefText;
        if (TileRung.needsSet(text, getText())) setText(text);
        rung = next;
        int lines = next == 0 ? 1 : 3;
        if (getMaxLines() != lines) setMaxLines(lines);
        super.onMeasure(widthSpec, heightSpec);
    }
}
