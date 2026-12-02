package com.jjricks.volt;

import android.app.AlertDialog;
import android.content.Context;
import android.content.SharedPreferences;
import android.view.Gravity;
import android.view.View;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.File;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Map settings' Map storage rows (MapStore; owner Dec 1 2026, a rolling store of viewed tiles, no area download): what the
 * stored tiles take now with a Clear button (after a confirmation), a line on what is kept, and the limit, 100 MB, 250 MB
 * or 1 GB (MapStore.LIMITS_MB; 250 MB until picked). A lower limit trims the store at once. Counting, trimming and
 * clearing run off the UI thread; a change made elsewhere (a restore) shows here at once.
 */
final class MapStorageControl extends LinearLayout {
    /** View tag of the rows, for validations. */
    static final String TAG = "map_settings_storage";
    /** Counting, trimming and clearing, one at a time, in order. */
    private static final ExecutorService WORK = Executors.newSingleThreadExecutor();

    private final ScreenHost host;
    private final Ui ui;
    private final SharedPreferences settings;
    private final TextView used;
    private final SegmentedSelector selector;
    private AlertDialog prompt;
    private boolean listening, attached;
    /** Counts started; a count shows only while it is the latest, so a slow one never overwrites a newer one. */
    private int counts;
    private final SharedPreferences.OnSharedPreferenceChangeListener preferenceChanged = (p, key) -> {
        if (key == null || key.equals(MapStore.LIMIT_KEY)) { refresh(); trimAndCount(); }
    };

    MapStorageControl(ScreenHost host) {
        super(host.activity());
        this.host = host; ui = host.ui(); settings = host.appSettings();
        setOrientation(VERTICAL);
        setPadding(0, ui.dp(20), 0, 0);
        setTag(TAG);
        LinearLayout row = new LinearLayout(host.activity());
        row.setOrientation(HORIZONTAL); row.setGravity(Gravity.CENTER_VERTICAL);
        used = ui.text(T.mapsStorageCounting(), 15, true);
        row.addView(used, new LinearLayout.LayoutParams(0, -2, 1));
        TextView clear = ui.dangerButton(T.mapsStorageClear(), this::confirmClear);
        LinearLayout.LayoutParams clearParams = new LinearLayout.LayoutParams(-2, -2);
        clearParams.setMarginStart(ui.dp(12));
        row.addView(clear, clearParams);
        addView(row);
        TextView note = ui.caption(T.mapsStorageNote());
        note.setPadding(0, ui.dp(6), 0, 0);
        addView(note);
        String[] labels = new String[MapStore.LIMITS_MB.length];
        for (int i = 0; i < labels.length; i++) labels[i] = limitLabel(MapStore.LIMITS_MB[i]);
        selector = new SegmentedSelector(ui, T.mapsStorageLimit(), labels, this::chose);
        LinearLayout.LayoutParams selectorParams = new LinearLayout.LayoutParams(-1, -2);
        selectorParams.topMargin = ui.dp(12);
        addView(selector, selectorParams);
        refresh();
    }

    /** The rows' name for search (MoreScreen.searchTitle; HubSearchTables.SETTING_MAP_STORAGE): the limit's, as its selector shows it. */
    static String name() { return T.mapsStorageLimit(); }

    /** A limit as the selector shows it: "100 MB", "250 MB", "1 GB". */
    static String limitLabel(int mb) {
        return mb >= 1000 ? T.fmtQuantity(Fmt.integer(mb / 1000), T.mapsUnitGigabyte()) : T.fmtQuantity(Fmt.integer(mb), T.ridesUnitMegabyte());
    }

    /** What the store takes, as the storage line shows it: "0 MB", "4.2 MB", "84 MB", "1.0 GB". */
    static String size(long bytes) {
        if (bytes >= 1000 * MapStore.MB) return T.fmtQuantity(Fmt.decimal(Locale.US, bytes / 1e9, 1), T.mapsUnitGigabyte());
        double mb = Math.max(0, bytes) / (double) MapStore.MB;
        return T.fmtQuantity(Fmt.decimal(Locale.US, mb, mb > 0 && mb < 10 ? 1 : 0), T.ridesUnitMegabyte());
    }

    private void refresh() {
        selector.select(MapStore.choice(MapStore.limitMb(MapTiles.storedLimit(host.activity()))), isAttachedToWindow());
    }

    private void chose(int choice) {
        int mb = MapStore.LIMITS_MB[Math.max(0, Math.min(MapStore.LIMITS_MB.length - 1, choice))];
        // The listener (preferenceChanged) trims and counts once the pick is saved.
        settings.edit().putInt(MapStore.LIMIT_KEY, mb).apply();
    }

    /** Applies the saved limit (trimming a store over it at once), then shows what the store takes. */
    private void trimAndCount() {
        Context app = host.activity().getApplicationContext();
        int count = ++counts;
        WORK.execute(() -> {
            // Off the UI thread: the old cache's one-time move (MapTiles.store) and the count.
            MapStore store = MapTiles.store(app);
            store.trim();
            long bytes = store.size();
            post(() -> shown(count, bytes));
        });
    }

    private void shown(int count, long bytes) {
        if (attached && count == counts) used.setText(T.mapsStorageUsed(size(bytes)));
    }

    private void confirmClear() {
        if (prompt != null && prompt.isShowing()) return;
        LinearLayout body = new LinearLayout(host.activity()); body.setOrientation(VERTICAL);
        body.setPadding(ui.dp(24), ui.dp(20), ui.dp(24), ui.dp(12));
        body.addView(ui.text(T.mapsStorageClearTitle(), 21, true));
        TextView message = ui.text(T.mapsStorageClearBody(), 15, false);
        message.setPadding(0, ui.dp(12), 0, 0); body.addView(message);
        ScrollView scroll = new ScrollView(host.activity()); scroll.addView(body);
        AlertDialog dialog = new AlertDialog.Builder(host.activity()).setView(scroll)
                .setNegativeButton(T.commonCancel(), null)
                .setPositiveButton(T.mapsStorageClear(), (d, which) -> clear()).create();
        dialog.setOnDismissListener(d -> { if (prompt == dialog) prompt = null; });
        prompt = dialog;
        dialog.getWindow().setBackgroundDrawable(ui.shape(ui.surface, 22, ui.outline));
        Motion.present(dialog, Motion.DIALOG); dialog.show();
        dialog.getButton(AlertDialog.BUTTON_NEGATIVE).setTextColor(ui.accent);
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setTextColor(ui.danger);
        for (int which : new int[]{AlertDialog.BUTTON_POSITIVE, AlertDialog.BUTTON_NEGATIVE})
            dialog.getButton(which).setTypeface(ui.semibold());
    }

    /** Removes every stored tile (MapStore.clear: a map drawing meanwhile downloads what it shows next, as viewed). */
    private void clear() {
        Context app = host.activity().getApplicationContext();
        int count = ++counts;
        used.setText(T.mapsStorageCounting());
        WORK.execute(() -> {
            // The old cache moves in first (MapTiles.store), so Clear removes it too, with any tiles that couldn't move.
            MapStore store = MapTiles.store(app);
            store.clear();
            MapStore.clearLegacy(new File(app.getCacheDir(), MapStore.LEGACY_DIRECTORY));
            long bytes = store.size();
            post(() -> shown(count, bytes));
        });
    }

    @Override protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        attached = true;
        settings.registerOnSharedPreferenceChangeListener(preferenceChanged); listening = true;
        refresh();
        trimAndCount();
    }

    @Override protected void onDetachedFromWindow() {
        attached = false;
        if (listening) { settings.unregisterOnSharedPreferenceChangeListener(preferenceChanged); listening = false; }
        if (prompt != null) prompt.dismiss();
        super.onDetachedFromWindow();
    }
}
