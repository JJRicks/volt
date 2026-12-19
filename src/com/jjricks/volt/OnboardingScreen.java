package com.jjricks.volt;

import android.Manifest;
import android.animation.ValueAnimator;
import android.app.AlertDialog;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.content.res.ColorStateList;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RadialGradient;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;
import android.text.Editable;
import android.text.InputFilter;
import android.text.InputType;
import android.text.SpannableStringBuilder;
import android.text.Spanned;
import android.text.TextPaint;
import android.text.TextWatcher;
import android.text.style.BackgroundColorSpan;
import android.text.style.MetricAffectingSpan;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.inputmethod.EditorInfo;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * First-run setup: one step per screen, no tab bar. Walks a new owner from "no profile" to a
 * verified local connection using the same owner-file import, identity parser, profile store
 * and connection path as the rest of the app. Progress lives in its own preferences file so a
 * rebuild, rotation or process restart resumes on the same step. The owner identity is never
 * logged or stored here; it only passes through {@link OwnerIdentityParser} into
 * {@link ScooterProfiles}.
 */
public final class OnboardingScreen implements AppScreen {
    /** MainActivity implements this to leave the flow. */
    public interface Listener {
        /** "Go to Home" on the final screen. Onboarding is already marked complete. */
        void onFinished();
        /** "Skip" on the path screen. Onboarding is already marked complete. */
        default void onSkipped() { onFinished(); }
    }

    /** Set by {@link #restart}: the owner chose to run setup again from More. */
    private static final String KEY_RERUN = "rerun";
    /** Preference file holding only setup progress; never identities. */
    public static final String PREFS = "onboarding";
    /** True once the flow was finished or skipped; {@link #needed} then stays false. */
    public static final String KEY_DONE = "onboarding_done";
    private static final String KEY_STEP = "step", KEY_PATH = "path", KEY_PROFILE = "profile_id",
            KEY_CREATED = "created_profile_id", KEY_PENDING_NAME = "pending_name",
            KEY_IMPORT_FAILED = "import_failed", KEY_ASKED_NEARBY = "nearby_asked",
            KEY_CONNECT = "connect_requested", KEY_TRIED = "connect_tried", KEY_TICK = "tick_";
    /** The Home style picked on the last step, held until setup ends (then HomeStylePrefs.markChosen stores it). */
    static final String KEY_HOME_STYLE = "home_style_pick";
    /** View tag of the last step's Home style choice. */
    static final String TAG_HOME_STYLE = "onboarding-home-style";
    /**
     * The scooter profile holding the owner key this setup made ("Make a new owner key"), so Back and Continue reuse it.
     * A profile ID only; the key itself lives in {@link ScooterProfiles} like any other, and whether it was offered, and
     * to which scooter, is its record outside these preferences ({@link #keyOffered}), which outlives this setup.
     */
    private static final String KEY_GENERATED = "generated_profile_id";
    /** MainActivity's private staging file for a picked owner file awaiting the service. */
    private static final String PENDING_OWNER_FILE = "pending-owner-import.json";

    static final int WELCOME = 0, PATH = 1, PREPARE = 2, USB = 3, COMPUTER = 4, HELPER = 5,
            IMPORT = 6, IDENTITY = 7, NEARBY = 8, CONNECT = 9, DONE = 10;
    /**
     * Setup's questions (2.0.8, variant A, one question a page): PATH (1), still where Get started and Run setup again open,
     * asks "Already have a key or a backup?"; KEEP asks "Keep using the NAVEE app with this scooter?"; KIT is the checklist
     * "What do you have?"; WAYS ranks the routes (SetupWays). ACCOUNT is the account number route's page, in the identity
     * step's place. New numbers after DONE, so a setup saved by an older Volt resumes where it was.
     */
    static final int KEEP = 11, KIT = 12, WAYS = 13, ACCOUNT = 14;
    /**
     * The questions' answers and the refusal line Connect showed, kept with setup's progress as tick flags (KEY_TICK + one
     * of these), so backups classify them as setup's own, as every tick is, and finishing setup clears them. One answer
     * per question is set at a time (answer()).
     */
    private static final String KIT_COMPUTER = "kit_computer", KIT_CABLE = "kit_cable", KIT_PHONE = "kit_phone",
            HAVE_YES = "have_yes", HAVE_NO = "have_no", NAVEE_KEEP = "navee_keep", NAVEE_VOLT_ONLY = "navee_volt_only",
            NAVEE_NOT_SURE = "navee_not_sure", SHOWN_NEW_KEY = "shown_new_key_refused", SHOWN_ACCOUNT = "shown_account_refused",
            SHOWN_REJECTED = "shown_owner_rejected";
    /**
     * A scooter refused a key this setup made (it has an owner): set with the refusal line, kept until setup finishes (a
     * tick, as the answers are), so the ways page stops recommending a new key (SetupWays.rank).
     */
    private static final String NEW_KEY_REFUSED = "new_key_refused";
    /** The account number route (AccountNumber.key): the key the NAVEE app sends, made from its account's number. */
    private static final String ACCOUNT_ROUTE = SetupWays.ACCOUNT;
    private static final String CAPTURE = "capture", WEBADB = "webadb", BACKUP = "backup", RESTORE = "restore", TYPED = "identity", SHIZUKU = "shizuku";
    /** Setup's own owner key for a scooter with no owner yet (NewOwnerKey). */
    private static final String NEW_KEY = "new_key";
    private static final String WEBADB_URL = "https://pairscooter.jjricks.com/";
    private static final String PLATFORM_TOOLS_URL = "https://developer.android.com/tools/releases/platform-tools";
    /** Play's "get the source" opens the repository, not the APK downloads (compile-time constants: StoreBuild.PLAY). */
    private static final String SOURCE_URL = StoreBuild.PLAY ? "https://github.com/JJRicks/volt"
            : "https://github.com/JJRicks/volt/releases/latest";
    /** Play has no Shizuku route, so its dex doesn't carry the package name (tools/play/play_build.py checks). */
    private static final String SHIZUKU_PACKAGE = StoreBuild.PLAY ? "" : "moe.shizuku.privileged.api";
    private static final String[] STEP_NAMES = {"Prepare", "USB debugging", "Connect computer",
            "Run helper", "Import", "Nearby devices", "Connect scooter"};
    private static final String COMMAND = "python3 setup/capture-owner.py --push";
    private static final int MAX_WIDTH_DP = 560;
    /**
     * The seven step names from the catalog, deferred (rendered where shown: the step list and its
     * spoken rows), by index. STEP_NAMES above is their English and no longer shown; G1 cannot yet
     * delete an array table (its removed rows leave the declaration's ; unaccounted for).
     */
    private static final Msg[] STEP_LABELS = {M.onboardingStepPrepare(), M.onboardingStepUsbDebugging(),
            M.onboardingStepConnectComputer(), M.onboardingStepRunHelper(), M.onboardingStepImport(),
            M.onboardingStepNearby(), M.onboardingStepConnectScooter()};
    /** The welcome tiles' short rungs, by tile (fitTileLabel shows one when the full word does not fit). */
    private static final Msg[] TILE_SHORT = {M.onboardingWelcomeTileLockShort(), M.onboardingWelcomeTileSettingsShort(),
            M.onboardingWelcomeTileBatteryShort(), M.onboardingWelcomeTileRidesShort()};
    private static Bitmap photo;

    private final ScreenHost host;
    private final Ui ui;
    private final Listener listener;
    private final SharedPreferences prefs;
    private final FrameLayout root;
    private final List<Runnable> updaters = new ArrayList<>();
    /** Runs after each tap on the shown page's ticks, for a page whose button waits for a tick (the new-key page); null elsewhere. */
    private Runnable tickChanged;
    private final List<AlertDialog> dialogs = new ArrayList<>();
    private LinearLayout page, content, footer;
    /** What scaffold() put in root: the page alone, or the step list and page side by side. */
    private View body;
    private TextView title;
    private View sheet;
    private EditText identityField, nameField;
    private ScooterProfiles standalone;
    private int step;
    private String renderedKey = "";
    private boolean closed;

    public OnboardingScreen(ScreenHost host, Listener listener) {
        this.host = host;
        this.ui = host.ui();
        this.listener = listener;
        this.prefs = prefs(host.activity());
        int saved = prefs.getInt(KEY_STEP, WELCOME);
        step = saved < WELCOME || saved > ACCOUNT ? WELCOME : saved;
        // Older versions could advance with the default ADB path without saving its key.
        // Preserve that unfinished route; new attempts save their selected default on Continue.
        if(step>PATH&&step<=DONE&&!prefs.contains(KEY_PATH))prefs.edit().putString(KEY_PATH,CAPTURE).apply();
        root = new FrameLayout(host.activity());
        root.setBackgroundColor(ui.bg);
        render();
    }

    // ---------------------------------------------------------------- integration surface

    /**
     * True while the first-run flow should replace the tabs: not finished or skipped, and either
     * already started or there is no configured owner profile. Safe before the service binds.
     */
    public static boolean needed(Context context, ScooterService service) {
        SharedPreferences p = prefs(context);
        if (p.getBoolean(KEY_DONE, false)) return false;
        // "Run setup again" keeps the flow open on every step, including Welcome, until it is left.
        if (p.getBoolean(KEY_RERUN, false)) return true;
        if (p.getInt(KEY_STEP, WELCOME) > WELCOME) return true;
        return !hasConfiguredProfile(context, service);
    }

    /**
     * Setup was finished or skipped on this installation, or is being run again after that (More's "Run setup
     * again" clears the finished flag but sets {@link #KEY_RERUN}). Read-only; safe at app start (HomeStylePrefs).
     */
    static boolean finishedOnce(Context context) {
        SharedPreferences p = prefs(context);
        return p.getBoolean(KEY_DONE, false) || p.getBoolean(KEY_RERUN, false);
    }

    /**
     * First-run setup is still under way: never finished, skipped or re-run, and {@link #needed} would show it (past
     * Welcome, or no configured scooter yet). Setup itself stores a scooter profile, the last page and a dashboard
     * before it ends, so those are not signs of an earlier owner yet (HomeStyle). Read-only, without the service.
     */
    static boolean firstRunPending(Context context) {
        if (finishedOnce(context)) return false;
        return prefs(context).getInt(KEY_STEP, WELCOME) > WELCOME || !hasConfiguredProfile(context, null);
    }

    /** Re-opens the flow at "Choose a path" (for a "Run setup again" entry). Call rebuild() after. */
    public static void restart(Context context) {
        prefs(context).edit().clear().putInt(KEY_STEP, PATH).putBoolean(KEY_RERUN, true).commit();
    }

    /** Marks setup complete without showing it, e.g. for test fixtures. */
    public static void markDone(Context context) {
        prefs(context).edit().clear().putBoolean(KEY_DONE, true).commit();
    }

    /**
     * BleController calls this just before it queues an owner check (0x30) for {@code profileId} to the scooter at
     * {@code address}, on every round and reconnect, whatever started the connection (setup, ScooterService's own
     * reconnect, My scooters, a scan). For a key Volt made ({@link NewOwnerKey}'s record) whose profile has no saved
     * scooter address ({@code savedMac}), the first offer ties the key to that scooter and marks it offered in one
     * commit(), on disk before the frame can leave: an unowned scooter may take it, so setup must never delete it after
     * this (NewOwnerKey.removable), and no other scooter is offered it while the tie stands. Returns SEND, ELSEWHERE
     * (tied to another scooter) or UNSAVED (the write failed, with the old record back in memory, or anything threw):
     * the controller sends the owner check only on SEND. A key setup saved from its identity step (typed, or an owner
     * file's text pasted there) has the same record in its own store ({@link SetupKeyOffers}), tied and refused by the
     * same rules, so setup never deletes it while a scooter may hold it (saveIdentity, mayRemoveCreated). One in-memory
     * read per store for any other key.
     */
    static NewOwnerKey.Offer keyOffered(Context context, String profileId, String savedMac, String address) {
        // Both records are read before either is written (NewOwnerKey.offerToAll): a restore can leave a made key's record
        // and a typed key's tie on one profile, and a tie in either one decides (#989 round 1, F03).
        try { return NewOwnerKey.offerToAll(Arrays.asList(madeKeyRecords(context), setupKeyRecords(context)), profileId, savedMac, address); }
        catch (RuntimeException failed) { return NewOwnerKey.Offer.UNSAVED; }
    }

    /**
     * BleController calls this when the scooter at {@code address} refuses {@code profileId}'s owner check: a made key
     * tied to that scooter is untied (it doesn't hold the key) and stays offered (NewOwnerKey.afterRefusal). A failed
     * write puts the tie back in memory too, which only ever keeps the key away from other scooters. Never throws into
     * the BLE path.
     */
    static void keyRefused(Context context, String profileId, String address) {
        try { NewOwnerKey.refusedBy(madeKeyRecords(context), profileId, address); } catch (RuntimeException ignored) { }
        try { NewOwnerKey.refusedBy(setupKeyRecords(context), profileId, address); } catch (RuntimeException ignored) { }
    }

    /**
     * Setup keys' records (SetupKeyOffers): app_settings under their own prefix, never the made keys' records, and in
     * backups with their profiles. A development build's no-backup file is folded in first (SetupKeyOffers.fold), and
     * any record it couldn't store is honoured from the file, so its tie still refuses another scooter (F08).
     */
    static NewOwnerKey.Records setupKeyRecords(Context context) {
        Map<String, String> unfolded = foldSetupKeys(context);
        return SetupKeyOffers.records(madeKeyRecords(context), unfolded);
    }

    /**
     * Moves a 2.0.8 development build's no-backup file of setup keys' records into app_settings (SetupKeyOffers.fold),
     * returning any it couldn't store. Back up runs it first too (AppDataBackup.write), so a backup carries those ties (F06).
     */
    static Map<String, String> foldSetupKeys(Context context) {
        try { return SetupKeyOffers.fold(new File(context.getNoBackupFilesDir(), SetupKeyOffers.LEGACY_FILE), madeKeyRecords(context)); }
        catch (RuntimeException failed) { return Collections.emptyMap(); }
    }

    /** A setup key's record for this profile (SetupKeyOffers), or null for none; unreadable counts as none (kept). */
    static String setupKeyRecord(Context context, String profileId) {
        if (profileId == null || profileId.isEmpty()) return null;
        try { return setupKeyRecords(context).get(NewOwnerKey.key(profileId)); }
        catch (RuntimeException unreadable) { return null; }
    }

    /**
     * Made keys' records as NewOwnerKey writes them: SharedPreferences changes its in-memory map before the disk
     * write, so a failed commit() still shows the new value until NewOwnerKey.save puts the old one back.
     */
    private static NewOwnerKey.Records madeKeyRecords(Context context) {
        SharedPreferences p = madeKeys(context);
        return new NewOwnerKey.Records() {
            @Override public String get(String key) { return p.getString(key, null); }
            @Override public boolean write(String key, String value) {
                SharedPreferences.Editor edit = p.edit();
                return (value == null ? edit.remove(key) : edit.putString(key, value)).commit();
            }
        };
    }

    /** The made key's record for this profile (NewOwnerKey), or null for any other key; unreadable counts as offered. */
    static String madeKeyRecord(Context context, String profileId) {
        if (profileId == null || profileId.isEmpty()) return null;
        try { return madeKeys(context).getString(NewOwnerKey.key(profileId), null); }
        catch (RuntimeException unreadable) { return NewOwnerKey.OFFERED; }
    }

    /** Made keys' records live in app_settings, outside setup's own preferences, which finishing setup clears. */
    private static SharedPreferences madeKeys(Context context) {
        return context.getSharedPreferences("app_settings", Context.MODE_PRIVATE);
    }

    /**
     * The helper route a picked owner file came by (KeyRoute.ofFile): the Chrome and USB route's or the computer route's
     * helper while setup is on that route, else null.
     */
    String fileRouteHelper() {
        if (closed) return null;
        return WEBADB.equals(path()) ? KeyRoute.CHROME_USB : CAPTURE.equals(path()) ? KeyRoute.DESKTOP_HELPER : null;
    }

    /** Only this setup attempt may reuse an unidentified profile; Add a scooter clears these IDs. */
    ScooterProfiles.Profile ownerImportProfile() {
        if (closed) return null;
        ScooterProfiles store = profiles();
        ScooterProfiles.Profile profile = find(store, prefs.getString(KEY_PROFILE, ""));
        return profile != null ? profile : find(store, prefs.getString(KEY_CREATED, ""));
    }

    /**
     * MainActivity reports the owner-file picker outcome here: true after the picked file was
     * applied as the active profile, false when it was unreadable or rejected.
     */
    public void onOwnerImported(boolean ok) {
        if (closed) return;
        if (!ok) {
            prefs.edit().putBoolean(KEY_IMPORT_FAILED, true).apply();
            if (step != IMPORT) go(IMPORT); else render();
            return;
        }
        ScooterProfiles store = profiles();
        ScooterProfiles.Profile active = store == null ? null : store.active();
        if (active == null) throw new IllegalStateException("Imported scooter is unavailable");
        SharedPreferences.Editor edit = prefs.edit().putBoolean(KEY_IMPORT_FAILED, false);
        edit.putString(KEY_PROFILE, active.id);
        boolean moveToImport = step < IMPORT || step == IDENTITY || step == ACCOUNT || asking(step);
        if (moveToImport) {
            // A Shizuku capture returns here before its Import page is shown; it keeps its own path.
            if ((step == IDENTITY || step == ACCOUNT || step <= PATH || asking(step)) && !SHIZUKU.equals(path())) edit.putString(KEY_PATH, BACKUP);
            edit.putInt(KEY_STEP, IMPORT);
        }
        // MainActivity keeps the recovery file until this profile/step binding is durable.
        if (!edit.commit()) throw new IllegalStateException("Could not save setup progress");
        applyPendingName();
        if (moveToImport) go(IMPORT); else refresh();
    }

    /**
     * Phone-only setup sent the owner to a backup import instead (e.g. from a work profile, where
     * capture isn't supported). MainActivity calls this for {@link ShizukuSetupActivity#RESULT_IMPORT_BACKUP}.
     */
    public void showImport() {
        if (closed) return;
        prefs.edit().putString(KEY_PATH, BACKUP).apply();
        go(IMPORT);
    }

    /** A separately consented capture has been staged privately, before Nearby permission. */
    public void onOwnerImportStaged() {
        if (!closed) go(IMPORT);
    }

    /** System Back: closes the sheet or returns to the previous step. False on the first screen. */
    public boolean back() {
        if (closed) return false;
        if (sheet != null) { closeSheet(); return true; }
        switch (step) {
            case WELCOME:
                // A re-run from More returns to the tabs instead of closing the app.
                if (prefs.getBoolean(KEY_RERUN, false)) { finish(true); return true; }
                return false;
            case PATH:
                if (prefs.getBoolean(KEY_RERUN, false)) { finish(true); return true; }
                go(WELCOME); return true;
            case PREPARE: go(WAYS); return true;
            case IMPORT: go(isComputerCapture() ? HELPER : WAYS); return true;
            case IDENTITY: go(WAYS); return true;
            case ACCOUNT: go(WAYS); return true;
            case KEEP: go(PATH); return true;
            case KIT: go(KEEP); return true;
            case WAYS: go(waysBack()); return true;
            case NEARBY: go(importStep()); return true;
            case CONNECT:
                stopConnecting();
                go(hasPermission() ? importStep() : NEARBY); return true;
            case DONE: home(); return true;
            default: go(step - 1); return true;
        }
    }

    @Override public View view() { return root; }

    @Override public void refresh() {
        if (closed) return;
        if (step == IMPORT) leaveMadeKey();
        applyPendingName();
        ScooterService service = host.service();
        if (step == NEARBY && prefs.getBoolean(KEY_ASKED_NEARBY, false) && hasPermission()) { toConnect(); return; }
        if (step == CONNECT && service != null && service.ble.ready()) {
            prefs.edit().remove(KEY_CONNECT).apply(); go(DONE); return;
        }
        if (step == CONNECT) maybeAutoConnect();
        if (!structureKey().equals(renderedKey)) { render(); return; }
        for (Runnable updater : updaters) updater.run();
    }

    @Override public void close() {
        closed = true;
        if (accountField != null) accountField.getText().clear();
        if (identityField != null) identityField.setText("");
        for (AlertDialog dialog : new ArrayList<>(dialogs)) dialog.dismiss();
        dialogs.clear();
    }

    // ---------------------------------------------------------------- state

    private static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    /** A configured scooter is saved: the service's list while it is bound, else a read-only look at the stored one. */
    static boolean hasConfiguredProfile(Context context, ScooterService service) {
        if (service != null) {
            for (ScooterProfiles.Profile p : service.profiles.all()) if (p.configured()) return true;
            return false;
        }
        // Read-only look at the stored list so an unbound service never triggers a write here.
        SharedPreferences stored = context.getSharedPreferences("profiles", Context.MODE_PRIVATE);
        // As ScooterProfiles reads it: every entry it can read counts, past any it can't (design A). Then the older read.
        try {
            for (ScooterProfiles.Profile p : ScooterProfiles.stored(stored)) if (p.configured()) return true;
        } catch (Exception ignored) { }
        try {
            JSONArray items = new JSONArray(stored.getString("items", "[]"));
            for (int i = 0; i < items.length(); i++) {
                JSONObject o = items.getJSONObject(i);
                int role = o.optInt("role", 0);
                if (o.optString("identity", "").matches("(?i)[0-9a-f]{12}") && (role == 0 || role == 1)) return true;
            }
        } catch (Exception ignored) { }
        if (!stored.getBoolean("legacy_migrated", false)) {
            String legacy = context.getSharedPreferences("scooter", Context.MODE_PRIVATE).getString("identity", "");
            if (legacy != null && legacy.matches("(?i)[0-9a-f]{12}")) return true;
        }
        return false;
    }

    /** The chosen route; the Play build never takes one it doesn't offer (SetupWays.offeredRoute). */
    private String path() {
        return StoreBuild.PLAY ? SetupWays.offeredRoute(SetupWays.Build.PLAY, prefs.getString(KEY_PATH, WEBADB)) : prefs.getString(KEY_PATH, WEBADB);
    }
    private boolean isComputerCapture() { return CAPTURE.equals(path()) || WEBADB.equals(path()); }
    /** Typed keys and new keys share the identity step's place (step 5); everything else imports a file. */
    private int importStep() { return ACCOUNT_ROUTE.equals(path()) ? ACCOUNT : TYPED.equals(path()) || NEW_KEY.equals(path()) ? IDENTITY : IMPORT; }

    private boolean hasPermission() {
        Context c = host.activity();
        if (Build.VERSION.SDK_INT >= 31)
            return c.checkSelfPermission(Manifest.permission.BLUETOOTH_SCAN) == PackageManager.PERMISSION_GRANTED
                    && c.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED;
        return c.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED;
    }

    /**
     * The service's profile store when bound. Without Nearby devices permission the service
     * cannot be running, so a private instance over the same preferences is safe and the
     * service picks the profile up when it starts. While permission exists but the service is
     * still binding this returns null so two stores never write side by side.
     */
    private ScooterProfiles profiles() {
        ScooterService service = host.service();
        if (service != null) return service.profiles;
        if (hasPermission()) return null;
        if (standalone == null) standalone = new ScooterProfiles(host.activity());
        return standalone;
    }

    private static ScooterProfiles.Profile find(ScooterProfiles store, String id) {
        if (store == null || id == null || id.isEmpty()) return null;
        for (ScooterProfiles.Profile p : store.all()) if (p.id.equals(id)) return p;
        return null;
    }

    private ScooterProfiles.Profile onboardingProfile() {
        ScooterProfiles store = profiles();
        ScooterProfiles.Profile p = find(store, prefs.getString(KEY_PROFILE, ""));
        return p != null ? p : store == null ? null : store.active();
    }

    /** Same rules as More › My scooters: never while recording or mid-command; disconnect first. */
    private boolean prepareProfileChange() {
        ScooterService service = host.service();
        if (service == null) return true;
        String unavailable = service.scooterChangeUnavailable();
        if (unavailable != null) { host.toast(unavailable); return false; }
        if (service.ble.state() != BleController.State.DISCONNECTED) service.ble.disconnect();
        return true;
    }

    /**
     * A name typed while the picked file was still waiting is applied once its profile exists. Never to a key Volt
     * made: that name belongs to the imported file, and setup points away from a made key on Import (leaveMadeKey).
     */
    private void applyPendingName() {
        String name = prefs.getString(KEY_PENDING_NAME, null);
        if (name == null) return;
        ScooterProfiles store = profiles();
        ScooterProfiles.Profile p = find(store, prefs.getString(KEY_PROFILE, ""));
        if (p == null || madeKey(p)) return;
        if (!name.trim().isEmpty() && !name.trim().equals(p.name)) { p.name = name.trim(); p.nameDefault = false; store.update(p); }
        prefs.edit().remove(KEY_PENDING_NAME).apply();
    }

    private File pendingOwnerFile() { return new File(host.activity().getFilesDir(), PENDING_OWNER_FILE); }

    /** Reads only the display name and role of the staged file; the identity is not kept. */
    private String[] pendingSummary() {
        String name = MainActivity.IMPORTED_NAME; int role = 0;
        try (InputStream in = new FileInputStream(pendingOwnerFile())) {
            byte[] buffer = new byte[8192]; int total = 0, count;
            while (total < buffer.length && (count = in.read(buffer, total, buffer.length - total)) > 0) total += count;
            JSONObject json = new JSONObject(new String(buffer, 0, total, StandardCharsets.UTF_8));
            name = json.optString("name", name).trim(); role = json.optInt("role", 0);
            if (name.isEmpty()) name = MainActivity.IMPORTED_NAME;
        } catch (Exception ignored) { }
        return new String[] {name, role == 1 ? T.onboardingRoleShared() : T.onboardingRoleOwner()};
    }

    private String importMode() {
        String id = prefs.getString(KEY_PROFILE, "");
        ScooterProfiles store = profiles();
        if (!id.isEmpty()) {
            if (store == null) return "loading";
            ScooterProfiles.Profile p = importedProfile(store, id);
            if (p != null && p.configured()) return "applied";
        }
        if (pendingOwnerFile().isFile()) return "pending";
        return "choose";
    }

    /** Setup's current profile as Import sees it: a key Volt made is not an imported file, so Import offers the picker. */
    private ScooterProfiles.Profile importedProfile(ScooterProfiles store, String id) {
        ScooterProfiles.Profile p = find(store, id);
        return madeKey(p) ? null : p;
    }

    /**
     * Setup is on Import: the key this setup made is no longer its current profile. One never offered to a scooter
     * goes, by the same rule as when a typed key replaces it (mayRemoveCreated), once no connection is using it; one
     * that may be on a scooter stays in My scooters, and setup's pointers to it go, so a name typed for the picked file
     * (applyPendingName) and Import's reuse of setup's profile (ownerImportProfile) never reach it. Waits for the store.
     */
    private void leaveMadeKey() {
        ScooterProfiles store = profiles();
        ScooterProfiles.Profile made = store == null ? null : generatedProfile();
        if (made == null) return;
        boolean current = made.id.equals(prefs.getString(KEY_PROFILE, "")), created = made.id.equals(prefs.getString(KEY_CREATED, ""));
        if (current || created) {
            SharedPreferences.Editor away = prefs.edit();
            if (current) away.remove(KEY_PROFILE);
            if (created) away.remove(KEY_CREATED);
            away.apply();
        }
        if (!removableMade(made)) return;
        // A connection still using it ends first, so no owner check can carry a key whose profile is gone.
        ScooterService service = host.service();
        if (service != null && service.ble.state() != BleController.State.DISCONNECTED) {
            ScooterProfiles.Profile using = service.ble.profile();
            if (using == null || using.id.equals(made.id)) {
                if (service.scooterChangeUnavailable() != null) return;
                service.ble.disconnect();
            }
        }
        if (mayRemoveCreated(made)) { store.remove(made.id); scooterSwitched(); }
    }

    /**
     * Setup changed which scooter is active (a typed or made key's profile, or one it removed): the controller's
     * Find it nearby tally starts again for it, as after My scooters' Use (BleController.scooterSwitched; #487 review).
     */
    private void scooterSwitched() {
        ScooterService service = host.service();
        if (service != null) service.ble.scooterSwitched();
    }

    private String structureKey() {
        return step + "|" + path() + "|" + (step == IMPORT ? importMode() : "");
    }

    private void go(int next) {
        // Steps move like pages: forward arrives from the right, Back returns from the left.
        Motion.page(root, Integer.signum(Integer.compare(place(next), place(step))), () -> {
            step = next;
            prefs.edit().putInt(KEY_STEP, next).apply();
            if (next == IMPORT) leaveMadeKey();
            render();
        });
        if (title != null) title.post(() -> {
            if (!closed && title != null) title.performAccessibilityAction(AccessibilityNodeInfo.ACTION_ACCESSIBILITY_FOCUS, null);
        });
    }

    /**
     * Where a step sits in the flow, for which way a page slides: the questions (KEEP, KIT, WAYS) come between the first
     * question (PATH) and Before you start, and the account number page takes the identity step's place.
     */
    private static int place(int step) {
        switch (step) {
            case KEEP: return 11; case KIT: return 12; case WAYS: return 13; case ACCOUNT: return 80;
            default: return step <= PATH ? step * 10 : step * 10 + 10;
        }
    }

    private void finish(boolean skipped) {
        homeFor = null;
        String style = homeStyle();
        boolean rerun = prefs.getBoolean(KEY_RERUN, false);
        prefs.edit().clear().putBoolean(KEY_DONE, true).commit();
        // Finishing is an explicit Home style choice (the one shown on the last step, Clean preselected on a new
        // install), which also records a new install's origin. Skipping first-run setup chooses nothing and only
        // records the new install (HomeStylePrefs.recordNewInstall, with Clean when no style is stored): the seed
        // waits while first-run setup is under way, so setup's end must record it (no What's new for it). Skipping
        // a rerun changes nothing: that installation's history is the seed's. A style a restore stored during setup
        // (with no origin) is an earlier owner's: both record origin update for it, not install (HomeStyle.pickedOrigin).
        SharedPreferences app = host.activity().getSharedPreferences("app_settings", Context.MODE_PRIVATE);
        if (!skipped) HomeStylePrefs.markChosen(app, style);
        else if (!rerun) HomeStylePrefs.setupSkipped(app);
        closed = true;
        if (identityField != null) identityField.setText("");
        if (listener != null) { if (skipped) listener.onSkipped(); else listener.onFinished(); }
    }

    private void toConnect() {
        // A made key is recorded as offered at the transport (keyOffered), not here: a connection can start without
        // this page (the service's own reconnect, a permission result while the service binds).
        prefs.edit().putBoolean(KEY_CONNECT, true).remove(KEY_ASKED_NEARBY).apply();
        go(CONNECT);
        maybeAutoConnect();
    }

    private void afterProfile() {
        if (hasPermission()) toConnect(); else go(NEARBY);
    }

    private void maybeAutoConnect() {
        if (!prefs.getBoolean(KEY_CONNECT, false)) return;
        ScooterService service = host.service();
        if (service == null || service.isRecording()) return;
        ScooterProfiles.Profile active = service.profiles.active();
        if (active == null || !active.configured() || pendingOwnerFile().isFile()) return;
        BleController.State state = service.ble.state();
        if (state != BleController.State.DISCONNECTED) {
            // Startup may already be scanning for a profile with no saved scooter. Only
            // host.connect() opens the chooser, so restart that scan through it; any other
            // in-progress connection is left alone.
            boolean scanningWithoutChooser = active.mac.isEmpty()
                    && (state == BleController.State.SCANNING || state == BleController.State.WAITING);
            if (!scanningWithoutChooser) { prefs.edit().remove(KEY_CONNECT).apply(); return; }
            service.ble.disconnect();
        }
        prefs.edit().remove(KEY_CONNECT).putBoolean(KEY_TRIED, true).apply();
        host.connect();
    }

    private void stopConnecting() {
        prefs.edit().remove(KEY_CONNECT).apply();
        ScooterService service = host.service();
        if (service == null || service.isRecording() || service.ble.ready()) return;
        if (service.ble.state() != BleController.State.DISCONNECTED) service.ble.disconnect();
    }

    // ---------------------------------------------------------------- rendering

    private void render() {
        if (closed) return;
        String keepName = nameField != null ? nameField.getText().toString() : null;
        int keepStep = renderedKey.isEmpty() ? -1 : Integer.parseInt(renderedKey.substring(0, renderedKey.indexOf('|')));
        if (identityField != null) identityField.setText("");
        if (accountField != null) accountField.getText().clear();
        accountField = null;
        updaters.clear(); identityField = null; nameField = null; title = null; sheet = null;
        tickChanged = null;
        root.removeAllViews();
        switch (step) {
            case WELCOME: welcome(); break;
            case PATH: haveQuestion(); break;
            case KEEP: naveeQuestion(); break;
            case KIT: kitQuestion(); break;
            case WAYS: bestWays(); break;
            case ACCOUNT: enterAccountNumber(); break;
            case PREPARE: prepare(); break;
            case USB: usbDebugging(); break;
            case COMPUTER: connectComputer(); break;
            case HELPER: runHelper(); break;
            case IMPORT: importFile(); break;
            case IDENTITY: if (NEW_KEY.equals(path())) newKey(); else enterIdentity(); break;
            case NEARBY: nearby(); break;
            case CONNECT: connectScooter(); break;
            default: done(); break;
        }
        if (keepName != null && nameField != null && keepStep == step) nameField.setText(keepName);
        renderedKey = structureKey();
        if (Build.VERSION.SDK_INT >= 28) root.setAccessibilityPaneTitle(number(step) > 0
                ? T.onboardingPaneStep(number(step)) : T.onboardingPaneSetup());
        for (Runnable updater : updaters) updater.run();
    }

    private static int number(int step) {
        switch (step) {
            case PREPARE: return 1; case USB: return 2; case COMPUTER: return 3; case HELPER: return 4;
            case IMPORT: case IDENTITY: case ACCOUNT: return 5; case NEARBY: return 6; case CONNECT: return 7;
            default: return 0;
        }
    }

    /** Page skeleton: optional progress header, scrolling body and a pinned footer. */
    private void scaffold(boolean header) {
        page = new LinearLayout(host.activity()) {
            @Override protected void onMeasure(int widthSpec, int heightSpec) {
                int width = MeasureSpec.getSize(widthSpec), max = ui.dp(MAX_WIDTH_DP);
                if (MeasureSpec.getMode(widthSpec) != MeasureSpec.UNSPECIFIED && width > max)
                    widthSpec = MeasureSpec.makeMeasureSpec(max, MeasureSpec.EXACTLY);
                super.onMeasure(widthSpec, heightSpec);
            }
        };
        page.setOrientation(LinearLayout.VERTICAL);
        page.setPadding(ui.dp(20), ui.dp(8), ui.dp(20), ui.dp(14));
        if (header) page.addView(header(), new LinearLayout.LayoutParams(-1, -2));
        ScrollView scroll = new ScrollView(host.activity());
        scroll.setFillViewport(true); scroll.setClipToPadding(false); scroll.setVerticalScrollBarEnabled(false);
        content = column();
        content.setPadding(0, ui.dp(header ? 16 : 8), 0, ui.dp(16));
        scroll.addView(content, new ScrollView.LayoutParams(-1, -2));
        page.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1));
        footer = column();
        footer.setPadding(0, ui.dp(4), 0, 0);
        page.addView(footer, new LinearLayout.LayoutParams(-1, -2));
        // Unfolded and other wide screens put the step list beside the current step (MainActivity's rule).
        boolean split = header && (number(step) > 0 || asking(step)) && ui.wideLayout();
        if (split) {
            FrameLayout detail = new FrameLayout(host.activity());
            detail.addView(page, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER_HORIZONTAL));
            body = new Panes(asking(step) ? questionPanel() : sidePanel(), detail);
            root.addView(body, new FrameLayout.LayoutParams(-1, -1));
        } else {
            body = page;
            root.addView(page, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER_HORIZONTAL));
        }
    }

    /** Wide screens: the scooter, a title and all seven steps, beside the step on screen. */
    private View sidePanel() {
        ScrollView scroll = new ScrollView(host.activity());
        scroll.setFillViewport(true); scroll.setVerticalScrollBarEnabled(false);
        LinearLayout side = column();
        side.setPadding(ui.dp(20), ui.dp(12), 0, ui.dp(16));
        Hero hero = new Hero(false);
        // The step's own content carries the page; the picture here is decoration.
        hero.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        side.addView(hero, new LinearLayout.LayoutParams(-1, ui.dp(170)));
        TextView heading = ui.text(T.onboardingSideTitle(), 24, true);
        if (Build.VERSION.SDK_INT >= 28) heading.setAccessibilityHeading(true);
        LinearLayout.LayoutParams hp = new LinearLayout.LayoutParams(-1, -2); hp.topMargin = ui.dp(14);
        side.addView(heading, hp);
        boolean capture = isComputerCapture();
        int current = number(step);
        for (int n = 1; n <= STEP_LABELS.length; n++) {
            LinearLayout.LayoutParams sp = new LinearLayout.LayoutParams(-1, -2);
            sp.topMargin = ui.dp(n == 1 ? 18 : 4);
            // Backup files and typed identities start at Import; the computer steps don't apply.
            side.addView(stepRow(n, current, capture || n > 4), sp);
        }
        scroll.addView(side, new ScrollView.LayoutParams(-1, -2));
        return scroll;
    }

    private View stepRow(int n, int current, boolean applies) {
        boolean now = n == current, done = applies && n < current;
        LinearLayout item = row(); item.setGravity(Gravity.CENTER_VERTICAL);
        item.setMinimumHeight(ui.dp(44));
        item.setPadding(ui.dp(10), ui.dp(6), ui.dp(10), ui.dp(6));
        if (now) item.setBackground(ui.shape(Ui.withAlpha(ui.accent, ui.dark ? 40 : 26), 14, 0));
        FrameLayout badge = new FrameLayout(host.activity());
        badge.setBackground(oval(done ? ui.ok : now ? ui.accent : ui.raised));
        if (done) {
            badge.addView(ui.icon("check", 14, ui.dark ? ui.bg : Color.WHITE),
                    new FrameLayout.LayoutParams(ui.dp(14), ui.dp(14), Gravity.CENTER));
        } else {
            TextView number = ui.text(applies ? Integer.toString(n) : "–", 12.5f, true);
            number.setTextColor(now ? ui.onAccent : ui.muted); number.setGravity(Gravity.CENTER);
            badge.addView(number, new FrameLayout.LayoutParams(-1, -1));
        }
        item.addView(badge, new LinearLayout.LayoutParams(ui.dp(26), ui.dp(26)));
        TextView name = ui.text(stepLabel(n), 14.5f, now);
        name.setTextColor(now ? ui.text : applies ? ui.muted : ui.dim);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, -2, 1); lp.leftMargin = ui.dp(12);
        item.addView(name, lp);
        // One spoken item per step; the row is information only, so it takes no keyboard focus.
        badge.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        name.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        item.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        item.setContentDescription(T.onboardingStepRow(n, stepLabel(n),
                now ? T.onboardingStepStateCurrent() : done ? T.onboardingStepStateDone()
                        : applies ? T.onboardingStepStateToDo() : T.onboardingStepStateNotNeeded()));
        if (Build.VERSION.SDK_INT >= 28) item.setScreenReaderFocusable(true);
        return item;
    }

    private View header() {
        int n = number(step);
        LinearLayout row = row();
        row.setGravity(Gravity.CENTER_VERTICAL);
        FrameLayout backButton = new FrameLayout(host.activity());
        backButton.setBackground(new RippleDrawable(ColorStateList.valueOf(Ui.withAlpha(ui.accent, 40)),
                oval(ui.surface), null));
        backButton.addView(ui.icon("back", 20, ui.text), new FrameLayout.LayoutParams(ui.dp(20), ui.dp(20), Gravity.CENTER));
        backButton.setContentDescription(T.onboardingBack()); backButton.setFocusable(true); backButton.setClickable(true);
        backButton.setOnClickListener(v -> back());
        row.addView(backButton, new LinearLayout.LayoutParams(ui.dp(48), ui.dp(48)));
        Progress progress = new Progress(n);
        LinearLayout.LayoutParams bar = new LinearLayout.LayoutParams(0, ui.dp(24), 1);
        bar.leftMargin = ui.dp(12); bar.rightMargin = ui.dp(12);
        row.addView(progress, bar);
        TextView end;
        if (step == PATH) {
            end = link(prefs.getBoolean(KEY_RERUN, false) ? T.commonCancel() : T.onboardingSkip(), () -> {
                if (prefs.getBoolean(KEY_RERUN, false)) finish(true); else confirmSkip();
            });
            end.setTextColor(ui.muted);
            end.setContentDescription(prefs.getBoolean(KEY_RERUN, false) ? T.onboardingCancelAdding() : T.onboardingSkipDescription());
            end.setPadding(ui.dp(8), 0, ui.dp(4), 0);
        } else {
            end = ui.text(n > 0 ? T.onboardingStepCounter(n) : "", 12.5f, false);
            end.setTextColor(ui.muted); end.setGravity(Gravity.END | Gravity.CENTER_VERTICAL);
            end.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        }
        end.setMinWidth(ui.dp(34));
        row.addView(end, new LinearLayout.LayoutParams(-2, ui.dp(48)));
        return row;
    }

    private void heading(String text, boolean big, boolean centered) {
        title = ui.text(text, big ? 32 : 26, true);
        title.setLineSpacing(0, 1.02f);
        if (centered) title.setGravity(Gravity.CENTER_HORIZONTAL);
        if (Build.VERSION.SDK_INT >= 28) title.setAccessibilityHeading(true);
        content.addView(title, new LinearLayout.LayoutParams(-1, -2));
    }

    private TextView paragraph(CharSequence text, boolean centered) {
        TextView view = ui.text("", 14.5f, false);
        view.setText(text); view.setTextColor(ui.muted); view.setLineSpacing(ui.dp(3), 1);
        if (centered) view.setGravity(Gravity.CENTER_HORIZONTAL);
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-1, -2);
        params.topMargin = ui.dp(12);
        content.addView(view, params);
        return view;
    }

    private TextView fine(String text) {
        TextView view = ui.text(text, 12, false);
        view.setTextColor(ui.muted); view.setLineSpacing(ui.dp(2), 1);
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-1, -2);
        params.topMargin = ui.dp(14);
        content.addView(view, params);
        return view;
    }

    private TextView primary(String label, Runnable action) {
        TextView button = ui.button(label, action);
        button.setTextSize(TypedValue.COMPLEX_UNIT_SP, 16 * ui.textScale);
        button.setMinHeight(ui.dp(56));
        footer.addView(button);
        return button;
    }

    /**
     * Puts a small spinner at the start of a footer button, hidden until shown. The button is
     * re-parented into a frame in the same footer slot; the returned view is the spinner.
     */
    private View spinnerOn(TextView button) {
        int index = footer.indexOfChild(button);
        ViewGroup.LayoutParams params = button.getLayoutParams();
        footer.removeView(button);
        FrameLayout frame = new FrameLayout(host.activity());
        frame.addView(button, new FrameLayout.LayoutParams(-1, -2));
        android.widget.ProgressBar spinner = new android.widget.ProgressBar(host.activity());
        spinner.setIndeterminate(true);
        spinner.setIndeterminateTintList(ColorStateList.valueOf(ui.dim));
        spinner.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        FrameLayout.LayoutParams sp = new FrameLayout.LayoutParams(ui.dp(20), ui.dp(20), Gravity.START | Gravity.CENTER_VERTICAL);
        sp.setMarginStart(ui.dp(18));
        frame.addView(spinner, sp);
        spinner.setVisibility(View.GONE);
        footer.addView(frame, index, params);
        return spinner;
    }

    private TextView footerLink(String label, Runnable action) {
        TextView view = link(label, action);
        footer.addView(view, new LinearLayout.LayoutParams(-1, -2));
        return view;
    }

    private TextView link(String label, Runnable action) {
        TextView view = ui.text(label, 14.5f, false);
        view.setTextColor(ui.accent); view.setGravity(Gravity.CENTER);
        view.setMinHeight(ui.dp(48)); view.setPadding(ui.dp(8), 0, ui.dp(8), 0);
        view.setFocusable(true); view.setClickable(true);
        view.setBackground(new RippleDrawable(ColorStateList.valueOf(Ui.withAlpha(ui.accent, 30)), null,
                ui.shape(Color.WHITE, 12, 0)));
        view.setOnClickListener(v -> { if (action != null) action.run(); });
        return view;
    }

    // ---------------------------------------------------------------- steps

    private void welcome() {
        scaffold(false);
        content.addView(new Hero(false), new LinearLayout.LayoutParams(-1, ui.dp(250)));
        View gap = new View(host.activity());
        content.addView(gap, new LinearLayout.LayoutParams(-1, ui.dp(18)));
        heading(T.onboardingWelcomeTitle(), true, false);
        content.addView(features(), featureParams());
        primary(T.onboardingWelcomeGetStarted(), () -> go(PATH));
        TextView restore = ui.secondaryButton(T.onboardingRestoreBackup(), () -> host.dataBackup(true, null));
        restore.setTag("onboarding-restore-backup");
        restore.setContentDescription(T.onboardingWelcomeRestoreDescription());
        LinearLayout.LayoutParams rp = new LinearLayout.LayoutParams(-1, -2); rp.topMargin = ui.dp(8);
        footer.addView(restore, rp);
        footerLink(T.onboardingWelcomeHaveOwnerFile(), () -> {
            prefs.edit().putString(KEY_PATH, BACKUP).apply(); go(IMPORT);
        });
    }

    /** Welcome: what the app does, as four labelled icons instead of a sentence. */
    private View features() {
        LinearLayout strip = row();
        String[][] items = {{"lock", T.onboardingWelcomeTileLock()}, {"tune", T.onboardingWelcomeTileSettings()}, {"battery", T.onboardingWelcomeTileBattery()}, {"rides", T.onboardingWelcomeTileRides()}};
        for (int i = 0; i < items.length; i++) {
            LinearLayout tile = column(); tile.setGravity(Gravity.CENTER);
            tile.setPadding(ui.dp(4), ui.dp(12), ui.dp(4), ui.dp(10));
            tile.setBackground(ui.shape(ui.surface, 16, 0));
            tile.addView(ui.icon(items[i][0], 22, ui.accent), new LinearLayout.LayoutParams(ui.dp(22), ui.dp(22)));
            TextView label = ui.text(items[i][1], 12.5f, false);
            label.setTextColor(ui.muted); label.setGravity(Gravity.CENTER); label.setMaxLines(1);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2); lp.topMargin = ui.dp(6);
            tile.addView(label, lp);
            fitTileLabel(tile, label, items[i][1], TILE_SHORT[i]);
            LinearLayout.LayoutParams tp = new LinearLayout.LayoutParams(0, -2, 1);
            if (i > 0) tp.leftMargin = ui.dp(8);
            strip.addView(tile, tp);
        }
        // One spoken summary for the strip; it keeps the "over Bluetooth" fact the old sentence carried.
        strip.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        for (int i = 0; i < strip.getChildCount(); i++)
            strip.getChildAt(i).setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        strip.setFocusable(true);
        strip.setContentDescription(T.onboardingWelcomeTilesDescription());
        return strip;
    }

    /**
     * The narrow label ladder for a welcome tile, kept off the label's class (a plain TextView, as the census
     * keys views by class name): each time the tile's bounds change (first layout, rotation, a new width),
     * the full word is measured with the label's own paint against the room the tile gives it, and the short
     * rung is shown only when the full word does not fit. The text is set only when the chosen rung differs
     * from what is shown; in English both rungs are the same word, so English never sets it. Setting it
     * re-lays out the label, not the tile (its width comes from its weight), so this does not repeat.
     */
    private static void fitTileLabel(View tile, TextView label, CharSequence full, Msg brief) {
        tile.addOnLayoutChangeListener((v, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom) -> {
            int room = right - left - v.getPaddingLeft() - v.getPaddingRight() - label.getPaddingLeft() - label.getPaddingRight();
            CharSequence pick = TileRung.pick(full, label.getPaint().measureText(full, 0, full.length()), brief, room);
            if (TileRung.needsSet(pick, label.getText())) label.setText(pick.toString());
        });
    }

    private LinearLayout.LayoutParams featureParams() {
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-1, -2);
        params.topMargin = ui.dp(16);
        return params;
    }

    private void choosePath() {
        scaffold(true);
        heading(T.onboardingPathTitle(), false, false);
        String selected = path();
        // Wireless debugging needs Android 11; below that the Shizuku card can't be chosen.
        boolean shizukuSupported = Build.VERSION.SDK_INT >= 30;
        String[][] options = {
                {WEBADB, "screen", T.onboardingPathWebadb(), T.onboardingPathWebadbDetail(), T.onboardingPathRecommended()},
                {NEW_KEY, "plus", T.onboardingPathNewKey(), T.onboardingPathNewKeyDetail(), null},
                {RESTORE, "download", T.onboardingRestoreBackup(), T.onboardingPathRestoreDetail(), null},
                {CAPTURE, "screen", T.onboardingPathCapture(), T.onboardingPathCaptureDetail(), null},
                {SHIZUKU, "screen", T.onboardingPathShizuku(), T.onboardingPathShizukuDetail(), null},
                {BACKUP, "download", T.onboardingPathOwnerFile(), T.onboardingPathOwnerFileDetail(), null},
                {TYPED, "lock", T.onboardingPathIdentity(), null, null}};
        LinearLayout group = column();
        LinearLayout.LayoutParams gp = new LinearLayout.LayoutParams(-1, -2); gp.topMargin = ui.dp(16);
        content.addView(group, gp);
        for (String[] o : options) {
            boolean disabled = SHIZUKU.equals(o[0]) && !shizukuSupported;
            boolean on = o[0].equals(selected) && !disabled;
            View card = option(o[1], o[2], o[3], o[4], on, disabled, disabled
                    ? () -> host.toast(T.onboardingNeedsAndroid11())
                    : () -> { prefs.edit().putString(KEY_PATH, o[0]).apply(); render(); });
            card.setTag("onboarding-path-" + o[0]);
            LinearLayout.LayoutParams cp = new LinearLayout.LayoutParams(-1, -2); cp.bottomMargin = ui.dp(10);
            group.addView(card, cp);
        }
        primary(T.onboardingContinue(), () -> {
            String chosen = path();
            prefs.edit().putString(KEY_PATH, chosen).apply();
            if (RESTORE.equals(chosen)) {
                host.dataBackup(true, null);
            } else if (!StoreBuild.PLAY && SHIZUKU.equals(chosen)) {
                if (!shizukuSupported) { host.toast(T.onboardingNeedsAndroid11()); return; }
                if (pendingOwnerFile().exists()) { host.toast(T.onboardingFinishImportFirst()); go(IMPORT); return; }
                if (!prepareProfileChange()) return;
                host.activity().startActivityForResult(new Intent(host.activity(), ShizukuSetupActivity.class), ShizukuSetupActivity.REQUEST);
            } else go(CAPTURE.equals(chosen) || WEBADB.equals(chosen) ? PREPARE : BACKUP.equals(chosen) ? IMPORT : IDENTITY);
        });
    }

    private void confirmSkip() {
        AlertDialog dialog = new AlertDialog.Builder(host.activity()).setTitle(T.onboardingSkipTitle())
                .setMessage(T.onboardingSkipMessage())
                .setNegativeButton(T.onboardingSkipKeepGoing(), null)
                .setPositiveButton(T.onboardingSkip(), (d, w) -> finish(true)).create();
        show(dialog);
    }

    // ---------------------------------------------------------------- setup's questions (2.0.8, variant A)

    /** A question page or the ways page: they show the question steps beside them on a wide screen, and no step number. */
    private static boolean asking(int step) { return step == PATH || step == KEEP || step == KIT || step == WAYS; }

    /** "Already have a key or a backup?" One tap answers and moves on; the answer given before is outlined. */
    private void haveQuestion() {
        scaffold(true);
        heading(T.onboardingHaveTitle(), false, false);
        paragraph(T.onboardingHaveBody(), false);
        LinearLayout group = answers();
        String have = have();
        group.addView(answer("setup_have_yes", "lock", T.onboardingHaveYes(), T.onboardingHaveYesDetail(),
                SetupWays.HAVE_YES.equals(have), () -> answerHave(SetupWays.HAVE_YES)));
        group.addView(answer("setup_have_no", "plus", T.onboardingHaveNo(), T.onboardingHaveNoDetail(),
                SetupWays.HAVE_NO.equals(have), () -> answerHave(SetupWays.HAVE_NO)));
    }

    /** An answer changes only the questions and which way starts chosen: never a key, a profile or a record. */
    private void answerHave(String have) {
        prefs.edit().putBoolean(KEY_TICK + HAVE_YES, SetupWays.HAVE_YES.equals(have)).putBoolean(KEY_TICK + HAVE_NO, SetupWays.HAVE_NO.equals(have)).apply();
        if (SetupWays.asksNavee(have)) go(KEEP); else showWays();
    }

    /**
     * "Keep using the NAVEE app with this scooter?" The Dec 7 rider's missing question: only "No, Volt only" lets a new
     * owner key rank first; "Not sure" keeps the NAVEE app for now, so the ways that copy its key come first.
     */
    private void naveeQuestion() {
        scaffold(true);
        heading(T.onboardingNaveeTitle(), false, false);
        paragraph(T.onboardingNaveeBody(), false);
        LinearLayout group = answers();
        String navee = navee();
        group.addView(answer("setup_navee_keep", "screen", T.onboardingNaveeKeep(), T.onboardingNaveeKeepDetail(),
                SetupWays.NAVEE_KEEP.equals(navee), () -> answerNavee(SetupWays.NAVEE_KEEP)));
        group.addView(answer("setup_navee_volt_only", "plus", T.onboardingNaveeVoltOnly(), T.onboardingNaveeVoltOnlyDetail(),
                SetupWays.NAVEE_VOLT_ONLY.equals(navee), () -> answerNavee(SetupWays.NAVEE_VOLT_ONLY)));
        TextView notSure = footerLink(T.onboardingNaveeNotSure(), () -> answerNavee(SetupWays.NAVEE_NOT_SURE));
        notSure.setTag("setup_navee_not_sure");
        // The answer given before is outlined, as the cards are (review F04).
        boolean unsure = SetupWays.NAVEE_NOT_SURE.equals(navee);
        if (unsure) {
            GradientDrawable fill = new GradientDrawable();
            fill.setCornerRadius(ui.dp(12)); fill.setColor(blend(ui.surface, ui.accent, ui.dark ? 0.09f : 0.06f));
            fill.setStroke(ui.dp(1.5f), ui.accent);
            notSure.setBackground(new RippleDrawable(ColorStateList.valueOf(Ui.withAlpha(ui.accent, 30)), fill, null));
        }
        givenState(notSure, unsure);
    }

    private void answerNavee(String navee) {
        prefs.edit().putBoolean(KEY_TICK + NAVEE_KEEP, SetupWays.NAVEE_KEEP.equals(navee))
                .putBoolean(KEY_TICK + NAVEE_VOLT_ONLY, SetupWays.NAVEE_VOLT_ONLY.equals(navee))
                .putBoolean(KEY_TICK + NAVEE_NOT_SURE, SetupWays.NAVEE_NOT_SURE.equals(navee)).apply();
        if (SetupWays.asksKit(have(), navee)) go(KIT); else showWays();
    }

    /** "What do you have?" A checklist: this phone, always ticked, then a computer with Chrome or Edge and a USB data cable. */
    private void kitQuestion() {
        scaffold(true);
        heading(T.onboardingKitTitle(), false, false);
        paragraph(T.onboardingKitBody(), false);
        LinearLayout group = answers();
        prefs.edit().putBoolean(KEY_TICK + KIT_PHONE, true).apply();
        View phone = tick(KIT_PHONE, T.onboardingKitPhone(), T.onboardingKitPhoneDetail());
        // Fixed: Volt is running on it. Read as a ticked box, never toggled.
        phone.setOnClickListener(null); phone.setClickable(false);
        group.addView(phone);
        group.addView(tick(KIT_COMPUTER, T.onboardingPrepareBrowserComputer(), null));
        group.addView(tick(KIT_CABLE, T.onboardingPrepareCable(), T.onboardingPrepareCableDetail()));
        primary(T.onboardingKitShow(), this::showWays).setTag("setup_show_ways");
    }

    /** "Already have a key or a backup?": SetupWays.HAVE_YES, HAVE_NO, or null before an answer. */
    private String have() {
        return prefs.getBoolean(KEY_TICK + HAVE_YES, false) ? SetupWays.HAVE_YES : prefs.getBoolean(KEY_TICK + HAVE_NO, false) ? SetupWays.HAVE_NO : null;
    }

    /** "Keep using the NAVEE app with this scooter?": SetupWays' word, or null before an answer. */
    private String navee() { return navee(prefs); }

    private static String navee(SharedPreferences p) {
        return p.getBoolean(KEY_TICK + NAVEE_KEEP, false) ? SetupWays.NAVEE_KEEP : p.getBoolean(KEY_TICK + NAVEE_VOLT_ONLY, false)
                ? SetupWays.NAVEE_VOLT_ONLY : p.getBoolean(KEY_TICK + NAVEE_NOT_SURE, false) ? SetupWays.NAVEE_NOT_SURE : null;
    }

    /** To the ways page with the best way for these answers chosen. Coming back to it (Back) keeps the way the rider picked. */
    private void showWays() {
        prefs.edit().putString(KEY_PATH, ranking().first()).apply();
        go(WAYS);
    }

    /** The ways for the answers given so far (SetupWays), for this build: GitHub's, or Play's without Shizuku and the computer helper. */
    private SetupWays.Ranking ranking() {
        return SetupWays.rank(StoreBuild.PLAY ? SetupWays.Build.PLAY : SetupWays.Build.GITHUB, have(), navee(),
                prefs.getBoolean(KEY_TICK + KIT_COMPUTER, false), prefs.getBoolean(KEY_TICK + KIT_CABLE, false), Build.VERSION.SDK_INT >= 30,
                prefs.getBoolean(KEY_TICK + NEW_KEY_REFUSED, false));
    }

    /** Back from the ways page: the last question this rider was asked; the first one if none was answered (an import from Welcome). */
    private int waysBack() {
        String have = have(), navee = navee();
        if (have == null || !SetupWays.asksNavee(have)) return PATH;
        return SetupWays.asksKit(have, navee) ? KIT : KEEP;
    }

    /**
     * "Best ways for you": the ranked routes, the first chosen when the page opens, then "Other ways" with every route
     * the build offers, each saying what it needs. Above a new key ranked first (after "No, Volt only"), the warning
     * card: remove the scooter from the NAVEE app first. Continue starts the chosen route as the old list did.
     */
    private void bestWays() {
        scaffold(true);
        heading(T.onboardingWaysTitle(), false, false);
        SetupWays.Ranking ways = ranking();
        LinearLayout said = row(); said.setGravity(Gravity.CENTER_VERTICAL);
        String summary = waysSummary();
        if (summary != null) {
            TextView answered = ui.text(summary, 13, false);
            answered.setTextColor(ui.muted);
            said.addView(answered, new LinearLayout.LayoutParams(0, -2, 1));
        }
        TextView change = link(T.onboardingWaysChange(), () -> go(PATH));
        change.setTag("setup_ways_change");
        change.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13 * ui.textScale);
        said.addView(change, new LinearLayout.LayoutParams(-2, -2));
        LinearLayout.LayoutParams sp = new LinearLayout.LayoutParams(-1, -2); sp.topMargin = ui.dp(4);
        content.addView(said, sp);
        if (ways.removeFromNaveeFirst) content.addView(warning(T.onboardingWaysRemoveFirst()));
        LinearLayout group = answers();
        String selected = path();
        for (int i = 0; i < ways.best.size(); i++) group.addView(wayCard(ways.best.get(i), i == 0, selected));
        if (!ways.other.isEmpty()) {
            TextView other = ui.sectionLabel(T.onboardingWaysOther());
            other.setTag("setup_other_ways");
            group.addView(other);
            for (SetupWays.Way way : ways.other) group.addView(wayCard(way, false, selected));
        }
        primary(T.onboardingContinue(), this::continueWay);
    }

    /** The answers in one line above the ways (null before any answer): which of today's words fits them. */
    private String waysSummary() {
        String have = have(), navee = navee();
        if (have == null) return null;
        if (!SetupWays.asksNavee(have)) return T.onboardingWaysSummaryKey();
        if (SetupWays.NAVEE_VOLT_ONLY.equals(navee)) return T.onboardingWaysSummaryVoltOnly();
        boolean computer = prefs.getBoolean(KEY_TICK + KIT_COMPUTER, false), cable = prefs.getBoolean(KEY_TICK + KIT_CABLE, false);
        return computer && cable ? T.onboardingWaysSummaryKit() : !computer && !cable ? T.onboardingWaysSummaryPhone() : T.onboardingWaysSummaryKeep();
    }

    /** One route's card on the ways page, tagged as the old list's were (onboarding-path-<route>). */
    private View wayCard(SetupWays.Way way, boolean recommended, String selected) {
        String r = way.route;
        String icon, name, usual;
        switch (r) {
            case WEBADB: icon = "screen"; name = T.onboardingPathWebadb(); usual = T.onboardingPathWebadbDetail(); break;
            case SHIZUKU: icon = "screen"; name = T.onboardingPathShizuku(); usual = T.onboardingPathShizukuDetail(); break;
            case CAPTURE: icon = "screen"; name = T.onboardingPathCapture(); usual = T.onboardingPathCaptureDetail(); break;
            case NEW_KEY: icon = "plus"; name = T.onboardingPathNewKey(); usual = T.onboardingPathNewKeyDetail(); break;
            case RESTORE: icon = "download"; name = T.onboardingRestoreBackup(); usual = T.onboardingPathRestoreDetail(); break;
            case BACKUP: icon = "download"; name = T.onboardingPathOwnerFile(); usual = T.onboardingPathOwnerFileDetail(); break;
            case ACCOUNT_ROUTE: icon = "edit"; name = T.onboardingWaysAccount(); usual = T.onboardingWaysAccountDetail(); break;
            default: icon = "lock"; name = T.onboardingPathIdentity(); usual = null; break;
        }
        String detail;
        switch (way.detail) {
            case NEEDS_COMPUTER_CABLE: detail = T.onboardingWaysNeedsKit(); break;
            case NEEDS_ANDROID_11: detail = T.onboardingNeedsAndroid11(); break;
            case ONLY_WITHOUT_NAVEE: detail = T.onboardingWaysOnlyWithoutNavee(); break;
            case KEEPS_NAVEE: detail = T.onboardingWaysKeepsNavee(); break;
            default: detail = usual; break;
        }
        boolean disabled = !way.available();
        View card = option(icon, name, detail, recommended ? T.onboardingPathRecommended() : null, r.equals(selected) && !disabled, disabled,
                disabled ? () -> host.toast(T.onboardingNeedsAndroid11()) : () -> chooseWay(r));
        card.setTag(SetupWays.tag(r));
        LinearLayout.LayoutParams cp = new LinearLayout.LayoutParams(-1, -2); cp.bottomMargin = ui.dp(10);
        card.setLayoutParams(cp);
        return card;
    }

    /** A tap on a way: it becomes the chosen one, and the page redraws where it was scrolled to. */
    private void chooseWay(String route) {
        View scroll = (View) content.getParent();
        int y = scroll == null ? 0 : scroll.getScrollY();
        prefs.edit().putString(KEY_PATH, route).apply();
        render();
        View again = (View) content.getParent();
        if (again != null) again.post(() -> again.scrollTo(0, y));
    }

    /** Continue on the ways page: the chosen route's first page, as "How would you like to set up?" started them. */
    private void continueWay() {
        String chosen = path();
        if (RESTORE.equals(chosen)) {
            host.dataBackup(true, null);
        } else if (!StoreBuild.PLAY && SHIZUKU.equals(chosen)) {
            if (Build.VERSION.SDK_INT < 30) { host.toast(T.onboardingNeedsAndroid11()); return; }
            if (pendingOwnerFile().exists()) { host.toast(T.onboardingFinishImportFirst()); go(IMPORT); return; }
            if (!prepareProfileChange()) return;
            host.activity().startActivityForResult(new Intent(host.activity(), ShizukuSetupActivity.class), ShizukuSetupActivity.REQUEST);
        } else if (ACCOUNT_ROUTE.equals(chosen)) {
            go(ACCOUNT);
        } else go(CAPTURE.equals(chosen) || WEBADB.equals(chosen) ? PREPARE : BACKUP.equals(chosen) ? IMPORT : IDENTITY);
    }

    /** The group the answer and way cards sit in, below the heading. */
    private LinearLayout answers() {
        LinearLayout group = column();
        LinearLayout.LayoutParams gp = new LinearLayout.LayoutParams(-1, -2); gp.topMargin = ui.dp(16);
        content.addView(group, gp);
        return group;
    }

    /** An answer card: the option card's look, a chevron instead of a radio ring, and one tap to answer and move on. */
    private View answer(String tag, String icon, String heading, String detail, boolean given, Runnable action) {
        LinearLayout card = row(); card.setGravity(Gravity.CENTER_VERTICAL);
        card.setPadding(ui.dp(14), ui.dp(14), ui.dp(14), ui.dp(14));
        card.setMinimumHeight(ui.dp(76));
        GradientDrawable fill = new GradientDrawable();
        fill.setCornerRadius(ui.dp(20));
        fill.setColor(given ? blend(ui.surface, ui.accent, ui.dark ? 0.09f : 0.06f) : ui.surface);
        fill.setStroke(ui.dp(1.5f), given ? ui.accent : ui.surface);
        card.setBackground(new RippleDrawable(ColorStateList.valueOf(Ui.withAlpha(ui.accent, 30)), fill, null));
        FrameLayout square = new FrameLayout(host.activity());
        square.setBackground(ui.shape(ui.dark ? ui.bg : ui.raised, 13, 0));
        square.addView(ui.icon(icon, 22, ui.accent), new FrameLayout.LayoutParams(ui.dp(22), ui.dp(22), Gravity.CENTER));
        card.addView(square, new LinearLayout.LayoutParams(ui.dp(46), ui.dp(46)));
        LinearLayout words = column();
        words.addView(ui.text(heading, 16, true));
        TextView sub = ui.caption(detail); sub.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f * ui.textScale);
        sub.setPadding(0, ui.dp(4), 0, 0); words.addView(sub);
        LinearLayout.LayoutParams wp = new LinearLayout.LayoutParams(0, -2, 1);
        wp.leftMargin = ui.dp(14); wp.rightMargin = ui.dp(10);
        card.addView(words, wp);
        card.addView(ui.icon("chevron", 20, ui.dim), new LinearLayout.LayoutParams(ui.dp(20), ui.dp(20)));
        card.setFocusable(true); card.setClickable(true);
        card.setContentDescription(T.onboardingOptionSpokenDetail(heading, detail));
        givenState(card, given);
        card.setOnClickListener(v -> action.run());
        card.setTag(tag);
        LinearLayout.LayoutParams cp = new LinearLayout.LayoutParams(-1, -2); cp.bottomMargin = ui.dp(10);
        card.setLayoutParams(cp);
        return card;
    }

    /**
     * An answer's spoken state: a button, and the answer given before reads as checked (Android 11 on) or, on older
     * Android, which has no state description, as selected (review F05).
     */
    private static void givenState(View view, boolean given) {
        view.setAccessibilityDelegate(new View.AccessibilityDelegate() {
            @Override public void onInitializeAccessibilityNodeInfo(View host, AccessibilityNodeInfo info) {
                super.onInitializeAccessibilityNodeInfo(host, info);
                info.setClassName(android.widget.Button.class.getName());
                if (Build.VERSION.SDK_INT >= 30) { if (given) info.setStateDescription(T.onboardingTickChecked()); }
                else info.setSelected(given);
            }
        });
    }

    /** The ways page's warning card: an orange triangle and the line, on a light orange fill. */
    private View warning(String text) {
        LinearLayout note = row(); note.setGravity(Gravity.TOP);
        note.setPadding(ui.dp(12), ui.dp(10), ui.dp(12), ui.dp(10));
        note.setBackground(ui.shape(Ui.withAlpha(ui.orange, ui.dark ? 31 : 26), 14, 0));
        WarnIcon icon = new WarnIcon(ui.dark ? ui.orange : Color.rgb(0x8A, 0x50, 0x00));
        LinearLayout.LayoutParams ip = new LinearLayout.LayoutParams(ui.dp(18), ui.dp(18)); ip.topMargin = ui.dp(1);
        note.addView(icon, ip);
        TextView line = ui.text(text, 13, false);
        line.setLineSpacing(ui.dp(2), 1);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, -2, 1); lp.leftMargin = ui.dp(10);
        note.addView(line, lp);
        note.setFocusable(true); note.setContentDescription(text);
        note.setTag("setup_remove_from_navee");
        LinearLayout.LayoutParams np = new LinearLayout.LayoutParams(-1, -2); np.topMargin = ui.dp(12);
        note.setLayoutParams(np);
        return note;
    }

    /** Wide screens, during the questions: the scooter, a title and the question steps, then Nearby devices and Connect. */
    private View questionPanel() {
        ScrollView scroll = new ScrollView(host.activity());
        scroll.setFillViewport(true); scroll.setVerticalScrollBarEnabled(false);
        LinearLayout side = column();
        side.setPadding(ui.dp(20), ui.dp(12), 0, ui.dp(16));
        Hero hero = new Hero(false);
        hero.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        side.addView(hero, new LinearLayout.LayoutParams(-1, ui.dp(170)));
        TextView heading = ui.text(T.onboardingSideTitle(), 24, true);
        if (Build.VERSION.SDK_INT >= 28) heading.setAccessibilityHeading(true);
        LinearLayout.LayoutParams hp = new LinearLayout.LayoutParams(-1, -2); hp.topMargin = ui.dp(14);
        side.addView(heading, hp);
        String[] labels = {T.onboardingStepYourKey(), T.onboardingStepNaveeApp(), T.onboardingStepWhatYouHave(),
                T.onboardingStepYourWay(), T.onboardingStepNearby(), T.onboardingStepConnectScooter()};
        int current = step == PATH ? 1 : step == KEEP ? 2 : step == KIT ? 3 : 4;
        String have = have(), navee = navee();
        for (int n = 1; n <= labels.length; n++) {
            // The questions this rider skips show a dash, as the computer steps do on the other routes.
            boolean applies = (n != 2 || SetupWays.asksNavee(have)) && (n != 3 || SetupWays.asksKit(have, navee));
            LinearLayout.LayoutParams sp = new LinearLayout.LayoutParams(-1, -2);
            sp.topMargin = ui.dp(n == 1 ? 18 : 4);
            side.addView(questionRow(n, current, applies, labels[n - 1]), sp);
        }
        scroll.addView(side, new ScrollView.LayoutParams(-1, -2));
        return scroll;
    }

    /** One row of the question step list: stepRow's look and spoken words, with the question steps' names. */
    private View questionRow(int n, int current, boolean applies, String label) {
        boolean now = n == current, done = applies && n < current;
        LinearLayout item = row(); item.setGravity(Gravity.CENTER_VERTICAL);
        item.setMinimumHeight(ui.dp(44));
        item.setPadding(ui.dp(10), ui.dp(6), ui.dp(10), ui.dp(6));
        if (now) item.setBackground(ui.shape(Ui.withAlpha(ui.accent, ui.dark ? 40 : 26), 14, 0));
        FrameLayout badge = new FrameLayout(host.activity());
        badge.setBackground(oval(done ? ui.ok : now ? ui.accent : ui.raised));
        if (done) {
            badge.addView(ui.icon("check", 14, ui.dark ? ui.bg : Color.WHITE),
                    new FrameLayout.LayoutParams(ui.dp(14), ui.dp(14), Gravity.CENTER));
        } else {
            // The en dash stepRow shows for a step that doesn't apply.
            TextView number = ui.text(applies ? Integer.toString(n) : String.valueOf((char) 0x2013), 12.5f, true);
            number.setTextColor(now ? ui.onAccent : ui.muted); number.setGravity(Gravity.CENTER);
            badge.addView(number, new FrameLayout.LayoutParams(-1, -1));
        }
        item.addView(badge, new LinearLayout.LayoutParams(ui.dp(26), ui.dp(26)));
        TextView name = ui.text(label, 14.5f, now);
        name.setTextColor(now ? ui.text : applies ? ui.muted : ui.dim);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, -2, 1); lp.leftMargin = ui.dp(12);
        item.addView(name, lp);
        badge.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        name.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        item.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        item.setContentDescription(T.onboardingStepRow(n, label,
                now ? T.onboardingStepStateCurrent() : done ? T.onboardingStepStateDone()
                        : applies ? T.onboardingStepStateToDo() : T.onboardingStepStateNotNeeded()));
        if (Build.VERSION.SDK_INT >= 28) item.setScreenReaderFocusable(true);
        return item;
    }

    // ---------------------------------------------------------------- account number route

    /**
     * "Use your NAVEE account number" (2.0.8; the iPhone's #773 route, its rules exactly: AccountNumber.key). Volt makes
     * the key the NAVEE app sends from its account's number, so the NAVEE app keeps working. The number is key material:
     * it is never saved, logged or reported. Only the key it makes is saved, by the typed key's own save (saveIdentity, so
     * #972's rules hold unchanged), then its route word becomes account_id. The key waits in setup's identity field, never
     * shown; both fields are cleared when the page goes.
     */
    private void enterAccountNumber() {
        scaffold(true);
        heading(T.onboardingWaysAccount(), false, false);
        paragraph(T.onboardingAccountBody(), false);
        TextView label = ui.text(T.moreScootersAccountNumber(), 12.5f, false);
        label.setTextColor(ui.muted);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2); lp.topMargin = ui.dp(20);
        content.addView(label, lp);
        EditText field = new EditText(host.activity());
        accountField = field;
        // The identity field Save reads: the key the number makes, or nothing. Never on screen.
        EditText key = new EditText(host.activity());
        identityField = key;
        // A text key listener under a number keyboard: a paste keeps what it brings, so the iPhone's refusals can say why.
        field.setKeyListener(android.text.method.TextKeyListener.getInstance());
        field.setRawInputType(InputType.TYPE_CLASS_NUMBER);
        field.setImeOptions(EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING | EditorInfo.IME_FLAG_NO_EXTRACT_UI | EditorInfo.IME_ACTION_NEXT);
        field.setFilters(new InputFilter[] {new InputFilter.LengthFilter(64)});
        field.setSingleLine(true);
        field.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
        field.setTextColor(ui.text);
        field.setTextSize(TypedValue.COMPLEX_UNIT_SP, 20 * ui.textScale); field.setTypeface(Typeface.MONOSPACE);
        field.setPadding(ui.dp(16), ui.dp(14), ui.dp(16), ui.dp(14));
        field.setMinHeight(ui.dp(58));
        field.setBackground(ui.shape(ui.dark ? ui.bg : ui.surface, 14, ui.outline));
        field.setContentDescription(T.moreScootersAccountNumber());
        field.setTag("setup_account_number");
        LinearLayout.LayoutParams fp = new LinearLayout.LayoutParams(-1, -2); fp.topMargin = ui.dp(8);
        content.addView(field, fp);
        TextView status = ui.caption("");
        status.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f * ui.textScale);
        status.setPadding(0, ui.dp(8), 0, 0);
        status.setTextColor(ui.danger);
        status.setTag("setup_account_status");
        content.addView(status);
        nameField = nameInput("");
        TextView save = primary(T.onboardingSaveContinue(), this::saveAccountNumber);
        View starting = spinnerOn(save);
        Runnable update = () -> {
            AccountNumber.Typed typed = AccountNumber.key(field.getText().toString());
            String made = typed.key() == null ? "" : typed.key();
            if (!made.contentEquals(key.getText())) key.setText(made);
            boolean storeReady = profiles() != null;
            save.setEnabled(typed.key() != null && storeReady);
            starting.setVisibility(storeReady ? View.GONE : View.VISIBLE);
            save.setContentDescription(storeReady ? T.onboardingSaveContinue() : T.onboardingSaveContinueStarting());
            String refusal = typed.refusal == null ? "" : accountRefusal(typed.refusal);
            status.setText(refusal);
            status.setVisibility(refusal.isEmpty() ? View.GONE : View.VISIBLE);
        };
        field.addTextChangedListener(new TextWatcher() {
            @Override public void beforeTextChanged(CharSequence s, int a, int b, int c) { }
            @Override public void onTextChanged(CharSequence s, int a, int b, int c) { }
            @Override public void afterTextChanged(Editable s) { update.run(); }
        });
        updaters.add(update);
        update.run();
    }

    /** The line for a refused number; nothing while the field is empty (Save waits, as the typed key's does). */
    private static String accountRefusal(AccountNumber.Refusal refusal) {
        switch (refusal) {
            case NOT_A_NUMBER: return T.onboardingAccountNotANumber();
            case ZERO: return T.onboardingAccountZero();
            case TOO_LONG: return T.onboardingAccountTooLong();
            case NAVEE_ID: return T.onboardingAccountNaveeId();
            default: return "";
        }
    }

    /** The account number page's field, while it is shown; cleared with the identity field. */
    private EditText accountField;

    /**
     * Save and continue on the account number page: the key the number made goes through the typed key's own save
     * (saveIdentity: its record first, its profile committed, #972's tie rules), then the profile it saved is marked as the
     * account number route's (KeyRoute.ACCOUNT_ID), which only says where the key came from.
     */
    private void saveAccountNumber() {
        if (identityField == null || accountField == null) return;
        String key = AccountNumber.key(accountField.getText().toString()).key();
        if (key == null || !key.contentEquals(identityField.getText())) return;
        saveIdentity();
        ScooterProfiles store = profiles();
        ScooterProfiles.Profile saved = find(store, prefs.getString(KEY_CREATED, ""));
        if (saved != null && saved.identity.equalsIgnoreCase(key) && saved.role == 0 && KeyRoute.TYPED.equals(saved.keyRoute)) {
            saved.keyRoute = KeyRoute.ACCOUNT_ID;
            store.update(saved);
        }
    }

    /**
     * The last connection attempt failed because the scooter refused the key setup saved on {@code route}'s page (the
     * account number route): the profile setup created is the active one, and the controller's problem is a refusal.
     */
    private boolean refusedSetupKey(ScooterService service, String route) {
        if (service == null || !route.equals(path()) || !prefs.getBoolean(KEY_TRIED, false)) return false;
        ScooterProfiles.Profile created = find(service.profiles, prefs.getString(KEY_CREATED, "")), active = service.profiles.active();
        if (created == null || active == null || !created.id.equals(active.id)) return false;
        BleController.State state = service.ble.state();
        if (state != BleController.State.DISCONNECTED && state != BleController.State.WAITING) return false;
        String problem = service.ble.message();
        return problem != null && problem.startsWith(BleController.OWNER_REJECTED);
    }

    // ---------------------------------------------------------------- the connection report's setup record

    /** The refusal line last recorded (its profile and word), so a refresh that shows the same line writes nothing. */
    private String refusalRecordedFor, refusalRecorded;

    /** Connect showed a refusal: which line (SetupWays.SHOWN_*) the connection report names, for setup's current profile. */
    private void refusalShown(ScooterService service, String problem) {
        if (service == null || problem == null || !problem.startsWith(BleController.OWNER_REJECTED)) return;
        ScooterProfiles.Profile active = service.profiles.active();
        if (active == null) return;
        String word = refusedNewKey(service) ? SetupWays.SHOWN_NEW_KEY_REFUSED
                : refusedSetupKey(service, ACCOUNT_ROUTE) ? SetupWays.SHOWN_ACCOUNT_REFUSED : SetupWays.SHOWN_OWNER_REJECTED;
        if (active.id.equals(refusalRecordedFor) && word.equals(refusalRecorded)) return;
        refusalRecordedFor = active.id; refusalRecorded = word;
        if (SetupWays.SHOWN_NEW_KEY_REFUSED.equals(word)) prefs.edit().putBoolean(KEY_TICK + NEW_KEY_REFUSED, true).apply();
        prefs.edit().putBoolean(KEY_TICK + SHOWN_NEW_KEY, SetupWays.SHOWN_NEW_KEY_REFUSED.equals(word))
                .putBoolean(KEY_TICK + SHOWN_ACCOUNT, SetupWays.SHOWN_ACCOUNT_REFUSED.equals(word))
                .putBoolean(KEY_TICK + SHOWN_REJECTED, SetupWays.SHOWN_OWNER_REJECTED.equals(word)).apply();
    }

    /**
     * How setup is setting up this profile, for the connection report (approved Dec 7): the way setup is on, the rider's
     * "keep using the NAVEE app" answer, and the refusal line Connect last showed (SetupWays.report: fixed words only,
     * never the key or the account number). Only while setup is under way and this is its scooter ("recorded" false
     * otherwise): a scooter that never connected is the one the report is offered for, and finishing setup needs a
     * connection. Read-only.
     */
    static java.util.Map<String, Object> setupReport(Context context, String profileId) {
        SharedPreferences p;
        try { p = prefs(context); } catch (RuntimeException unreadable) { return SetupWays.report(null, null, null); }
        String current = p.getString(KEY_PROFILE, "");
        if (profileId == null || profileId.isEmpty() || p.getBoolean(KEY_DONE, false)
                || !(profileId.equals(current) || profileId.equals(p.getString(KEY_CREATED, "")))) return SetupWays.report(null, null, null);
        boolean hasKey = p.getBoolean(KEY_TICK + HAVE_YES, false);
        String shown = p.getBoolean(KEY_TICK + SHOWN_NEW_KEY, false) ? SetupWays.SHOWN_NEW_KEY_REFUSED
                : p.getBoolean(KEY_TICK + SHOWN_ACCOUNT, false) ? SetupWays.SHOWN_ACCOUNT_REFUSED
                : p.getBoolean(KEY_TICK + SHOWN_REJECTED, false) ? SetupWays.SHOWN_OWNER_REJECTED : SetupWays.SHOWN_NONE;
        return SetupWays.report(SetupWays.way(p.getString(KEY_PATH, null)),
                SetupWays.keepsNavee(hasKey ? SetupWays.HAVE_YES : SetupWays.HAVE_NO, navee(p)), shown);
    }

    private void prepare() {
        scaffold(true);
        heading(T.onboardingPrepareTitle(), false, false);
        boolean browser = WEBADB.equals(path());
        // Keys stay with their items: the ADB command runs from the extracted source bundle, which holds the helper script.
        String[][] items = {
                {"prep0", T.onboardingPrepareNavee(), T.onboardingPrepareNaveeDetail()},
                {"prep1", browser ? T.onboardingPrepareBrowserComputer() : T.onboardingPrepareAdbComputer(), null},
                browser ? null : new String[]{"prepsource", T.onboardingPrepareSource(), T.onboardingPrepareSourceDetail()},
                {"prep2", T.onboardingPrepareCable(), T.onboardingPrepareCableDetail()},
                {"prep3", T.onboardingPrepareParked(), T.onboardingPrepareParkedDetail()}};
        LinearLayout group = column();
        LinearLayout.LayoutParams gp = new LinearLayout.LayoutParams(-1, -2); gp.topMargin = ui.dp(16);
        content.addView(group, gp);
        for (String[] item : items) if (item != null) group.addView(tick(item[0], item[1], item[2]));
        primary(T.onboardingContinue(), () -> go(USB));
        if (browser) return;
        // Both links open the download directly; the helper script ships in the source bundle.
        LinearLayout links = row(); links.setGravity(Gravity.CENTER);
        TextView adb = link(T.onboardingPrepareWhereAdb(), () -> openUrl(PLATFORM_TOOLS_URL));
        adb.setContentDescription(T.onboardingPrepareWhereAdbDescription());
        links.addView(adb, new LinearLayout.LayoutParams(0, -2, 1));
        TextView source = link(T.onboardingPrepareGetSource(), () -> openUrl(SOURCE_URL));
        source.setContentDescription(T.onboardingPrepareGetSourceDescription());
        links.addView(source, new LinearLayout.LayoutParams(0, -2, 1));
        footer.addView(links, new LinearLayout.LayoutParams(-1, -2));
    }

    private void openUrl(String url) {
        try { host.activity().startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(url))); }
        catch (RuntimeException unavailable) { host.toast(T.onboardingNoBrowser()); }
    }

    private void usbDebugging() {
        scaffold(true);
        heading(T.onboardingUsbTitle(), false, false);
        Ui system = new Ui(host.activity(), !ui.dark, ui.textScale);
        LinearLayout panel = mockPanel(system);
        LinearLayout top = row(); top.setGravity(Gravity.CENTER_VERTICAL);
        top.setPadding(ui.dp(14), ui.dp(14), ui.dp(16), ui.dp(8));
        top.addView(system.icon("back", 18, system.text), new LinearLayout.LayoutParams(ui.dp(18), ui.dp(18)));
        TextView about = mockText(system, T.onboardingMockAboutPhone(), 16, true, system.text);
        LinearLayout.LayoutParams ap = new LinearLayout.LayoutParams(-2, -2); ap.leftMargin = ui.dp(14);
        top.addView(about, ap);
        panel.addView(top);
        panel.addView(mockSetting(system, T.onboardingMockAndroidVersion(), Build.VERSION.RELEASE, false));
        panel.addView(mockSetting(system, T.onboardingMockBuildNumber(), Build.DISPLAY, true));
        panel.setContentDescription(T.onboardingUsbExampleDescription());
        LinearLayout.LayoutParams pp = new LinearLayout.LayoutParams(-1, -2); pp.topMargin = ui.dp(18);
        content.addView(panel, pp);
        content.addView(numbered(1, T.onboardingUsbPathAbout(), T.onboardingUsbTapBuild()));
        content.addView(numbered(2, T.onboardingUsbPathDeveloper(), T.onboardingUsbTurnOn()));
        primary(T.onboardingUsbDone(), () -> go(COMPUTER));
        footerLink(T.onboardingOpenSettings(), () -> openSettings(new Intent(Settings.ACTION_DEVICE_INFO_SETTINGS)));
    }

    private void connectComputer() {
        if (WEBADB.equals(path())) { connectBrowser(); return; }
        scaffold(true);
        heading(T.onboardingComputerTitle(), false, false);
        Ui system = new Ui(host.activity(), !ui.dark, ui.textScale);
        LinearLayout panel = mockPanel(system);
        panel.setPadding(ui.dp(18), ui.dp(18), ui.dp(18), ui.dp(12));
        panel.addView(mockText(system, T.onboardingMockAllowTitle(), 16.5f, true, system.text));
        TextView fingerprint = mockText(system, T.onboardingMockFingerprint(), 13, false, system.muted);
        fingerprint.setPadding(0, ui.dp(10), 0, ui.dp(10));
        panel.addView(fingerprint);
        LinearLayout always = row(); always.setGravity(Gravity.CENTER_VERTICAL);
        // Drawn unticked: the browser and computer steps both say to leave it unchecked.
        View box = new MockCheck(system.muted);
        always.addView(box, new LinearLayout.LayoutParams(ui.dp(20), ui.dp(20)));
        TextView label = mockText(system, T.onboardingMockAlwaysAllow(), 14, false, system.text);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, -2, 1); lp.leftMargin = ui.dp(10);
        always.addView(label, lp);
        panel.addView(always);
        LinearLayout buttons = row(); buttons.setGravity(Gravity.END);
        buttons.setPadding(0, ui.dp(14), 0, 0);
        buttons.addView(mockText(system, T.onboardingMockCancel(), 15, true, system.blue));
        TextView allow = mockText(system, T.onboardingMockAllow(), 15, true, system.blue);
        LinearLayout.LayoutParams alp = new LinearLayout.LayoutParams(-2, -2); alp.leftMargin = ui.dp(28);
        buttons.addView(allow, alp);
        panel.addView(buttons);
        panel.setContentDescription(T.onboardingComputerExampleDescription());
        LinearLayout.LayoutParams pp = new LinearLayout.LayoutParams(-1, -2); pp.topMargin = ui.dp(18);
        content.addView(panel, pp);
        content.addView(numbered(1, T.onboardingComputerConnectCable(), null));
        content.addView(numbered(2, T.onboardingComputerTapAllow(), null));
        content.addView(numbered(3, T.onboardingComputerAdbDevices(), null));
        primary(T.onboardingComputerShowsDevice(), () -> go(HELPER));
        footerLink(T.onboardingComputerUnauthorized(), () -> info(T.onboardingComputerUnauthorizedTitle(),
                T.onboardingComputerUnauthorizedHelp()));
    }

    private void runHelper() {
        if (WEBADB.equals(path())) { runBrowserHelper(); return; }
        scaffold(true);
        heading(T.onboardingHelperTitle(), false, false);
        paragraph(T.onboardingHelperRunInFolder(), false);
        Ui term = ui.dark ? ui : new Ui(host.activity(), true, ui.textScale);
        LinearLayout block = column();
        block.setBackground(ui.shape(term.bg, 16, term.raised));
        block.setPadding(ui.dp(16), ui.dp(14), ui.dp(12), ui.dp(12));
        SpannableStringBuilder line = new SpannableStringBuilder("$ " + COMMAND);
        line.setSpan(new android.text.style.ForegroundColorSpan(term.dim), 0, 2, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        TextView command = ui.text("", 14, false);
        command.setText(line); command.setTypeface(Typeface.MONOSPACE); command.setTextColor(term.danger);
        command.setLineSpacing(ui.dp(4), 1); command.setTextIsSelectable(true);
        command.setContentDescription(T.onboardingHelperCommandDescription(COMMAND));
        block.addView(command, new LinearLayout.LayoutParams(-1, -2));
        LinearLayout copy = row(); copy.setGravity(Gravity.CENTER);
        copy.setPadding(ui.dp(14), 0, ui.dp(16), 0);
        copy.setBackground(new RippleDrawable(ColorStateList.valueOf(Ui.withAlpha(term.accent, 50)),
                ui.shape(term.raised, 100, 0), null));
        copy.addView(term.icon("copy", 16, term.text), new LinearLayout.LayoutParams(ui.dp(16), ui.dp(16)));
        TextView copyLabel = term.text(T.onboardingHelperCopy(), 14, false); copyLabel.setTypeface(term.semibold());
        LinearLayout.LayoutParams cl = new LinearLayout.LayoutParams(-2, -2); cl.leftMargin = ui.dp(8);
        copy.addView(copyLabel, cl);
        copy.setContentDescription(T.onboardingHelperCopyDescription()); copy.setFocusable(true); copy.setClickable(true);
        copy.setOnClickListener(v -> copyCommand());
        LinearLayout.LayoutParams cp = new LinearLayout.LayoutParams(-2, ui.dp(44));
        cp.gravity = Gravity.END; cp.topMargin = ui.dp(10);
        block.addView(copy, cp);
        LinearLayout.LayoutParams bp = new LinearLayout.LayoutParams(-1, -2); bp.topMargin = ui.dp(14);
        content.addView(block, bp);
        content.addView(numbered(1, T.onboardingHelperConnectNavee(), null));
        content.addView(numbered(2, T.onboardingHelperWait(), null));
        content.addView(numbered(3, T.onboardingHelperFileSaves(), null));
        primary(T.onboardingHelperFinished(), () -> go(IMPORT));
        footerLink(T.onboardingCaptureFailed(), this::troubleshooting);
    }

    private void connectBrowser() {
        scaffold(true);
        heading(T.onboardingBrowserTitle(), false, false);
        paragraph(T.onboardingBrowserOpen(), false);
        TextView address = ui.text(WEBADB_URL, 18, true);
        address.setTextIsSelectable(true);
        address.setPadding(0, ui.dp(12), 0, ui.dp(18));
        content.addView(address);
        content.addView(numbered(1, T.onboardingBrowserConnectCable(), null));
        content.addView(numbered(2, T.onboardingBrowserPickPhone(), null));
        content.addView(numbered(3, T.onboardingBrowserApprove(), T.onboardingBrowserLeaveUnchecked()));
        primary(T.onboardingBrowserConnected(), () -> go(HELPER));
        footerLink(T.onboardingBrowserNotListed(), () -> info(T.onboardingBrowserHelpTitle(),
                T.onboardingBrowserHelp()));
    }

    private void runBrowserHelper() {
        scaffold(true);
        heading(T.onboardingBrowserCaptureTitle(), false, false);
        paragraph(T.onboardingBrowserKeepCable(), false);
        content.addView(numbered(1, T.onboardingBrowserStart(), null));
        content.addView(numbered(2, T.onboardingBrowserSelectScooter(), T.onboardingBrowserUpTo()));
        content.addView(numbered(3, T.onboardingBrowserSave(), null));
        paragraph(T.onboardingBrowserKeyPrivate(), false);
        primary(T.onboardingBrowserInDownloads(), () -> go(IMPORT));
        footerLink(T.onboardingCaptureFailed(), () -> info(T.onboardingBrowserCaptureHelpTitle(),
                T.onboardingBrowserCaptureHelp()));
    }

    private void copyCommand() {
        try {
            ClipboardManager clipboard = host.activity().getSystemService(ClipboardManager.class);
            if (clipboard == null) throw new IllegalStateException();
            clipboard.setPrimaryClip(ClipData.newPlainText(T.onboardingHelperClipLabel(), COMMAND));
            // Android 13 and newer confirm clipboard writes themselves.
            if (Build.VERSION.SDK_INT < 33) host.toast(T.onboardingHelperCopied());
        } catch (RuntimeException e) { host.toast(T.onboardingHelperCopyFailed()); }
    }

    private void importFile() {
        scaffold(true);
        heading(SHIZUKU.equals(path()) ? T.onboardingImportShizukuTitle() : T.onboardingImportTitle(), false, false);
        String mode = importMode();
        if (mode.equals("choose") || mode.equals("loading")) {
            paragraph(T.onboardingImportPick(), false);
            LinearLayout card = fileCard(mode.equals("loading") ? T.onboardingImportLoading() : T.onboardingImportNoFile(), null, false);
            LinearLayout.LayoutParams fp = new LinearLayout.LayoutParams(-1, -2); fp.topMargin = ui.dp(18);
            content.addView(card, fp);
            if (prefs.getBoolean(KEY_IMPORT_FAILED, false)) {
                TextView error = fine(T.onboardingImportNotOwnerFile());
                error.setTextColor(ui.danger);
            }
            fine(T.onboardingImportKeepPrivate());
            TextView choose = primary(T.onboardingImportChoose(), this::pickFile);
            choose.setEnabled(!mode.equals("loading"));
            footerLink(T.onboardingImportEnterIdentity(), () -> { prefs.edit().putString(KEY_PATH, TYPED).apply(); go(IDENTITY); });
            footerLink(T.onboardingImportRestoreInstead(), () -> host.dataBackup(true, null));
            return;
        }
        boolean applied = mode.equals("applied");
        ScooterProfiles.Profile p = applied ? find(profiles(), prefs.getString(KEY_PROFILE, "")) : null;
        String[] summary = applied && p != null ? new String[] {p.name, p.role == 1 ? T.onboardingRoleShared() : T.onboardingRoleOwner()} : pendingSummary();
        // One success card: the lock glyph says it is held privately on this phone.
        LinearLayout found = row(); found.setGravity(Gravity.CENTER_VERTICAL);
        found.setPadding(ui.dp(14), ui.dp(14), ui.dp(14), ui.dp(14));
        found.setBackground(ui.shape(blend(ui.surface, ui.ok, ui.dark ? 0.10f : 0.08f), 18, Ui.withAlpha(ui.ok, ui.dark ? 90 : 110)));
        FrameLayout lock = new FrameLayout(host.activity());
        lock.setBackground(oval(ui.ok));
        lock.addView(ui.icon("lock", 18, ui.dark ? ui.bg : ui.onAccent), new FrameLayout.LayoutParams(ui.dp(18), ui.dp(18), Gravity.CENTER));
        lock.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        found.addView(lock, new LinearLayout.LayoutParams(ui.dp(34), ui.dp(34)));
        LinearLayout words = column();
        words.addView(ui.text(T.onboardingImportFound(), 15.5f, true));
        TextView detail = ui.caption(T.onboardingImportSummary(applied && p != null ? p.displayName() : summary[0], summary[1]));
        detail.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f * ui.textScale); detail.setPadding(0, ui.dp(3), 0, 0);
        words.addView(detail);
        LinearLayout.LayoutParams wp = new LinearLayout.LayoutParams(0, -2, 1); wp.leftMargin = ui.dp(12);
        found.addView(words, wp);
        found.setFocusable(true);
        found.setContentDescription(T.onboardingImportFoundDescription(detail.getText()));
        LinearLayout.LayoutParams gp = new LinearLayout.LayoutParams(-1, -2); gp.topMargin = ui.dp(18);
        content.addView(found, gp);
        // A re-picked file that failed keeps this identity; say so here too (no toast during setup).
        if (prefs.getBoolean(KEY_IMPORT_FAILED, false)) fine(T.onboardingImportNotOwnerFile()).setTextColor(ui.danger);
        nameField = nameInput(prefs.getString(KEY_PENDING_NAME, summary[0]));
        fine(SHIZUKU.equals(path()) ? T.onboardingImportRevokeShizuku() : T.onboardingImportKeepPrivate());
        // The picked file is still in Downloads after import; offer to remove that copy right here.
        if (!SHIZUKU.equals(path()) && host.activity() instanceof MainActivity
                && ((MainActivity) host.activity()).hasPickedOwnerFile()) {
            TextView delete = link(T.onboardingImportDeleteCopy(), () -> {
                boolean deleted = ((MainActivity) host.activity()).deletePickedOwnerFile();
                host.toast(deleted ? T.onboardingImportCopyDeleted() : T.onboardingImportCopyNotDeleted());
                if (deleted) render();
            });
            delete.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
            content.addView(delete, new LinearLayout.LayoutParams(-2, -2));
        }
        primary(T.onboardingSaveContinue(), () -> {
            String name = nameField.getText().toString().trim();
            if (applied) {
                ScooterProfiles store = profiles();
                ScooterProfiles.Profile target = find(store, prefs.getString(KEY_PROFILE, ""));
                if (store == null || target == null) { render(); return; }
                if (!name.isEmpty() && !name.equals(target.name)) {
                    if (!prepareProfileChange()) return;
                    target.name = name; target.nameDefault = false; store.update(target);
                }
                store.select(target.id);
            } else prefs.edit().putString(KEY_PENDING_NAME, name).apply();
            hideKeyboard();
            afterProfile();
        });
        if (SHIZUKU.equals(path())) footerLink(T.onboardingOpenShizuku(), this::openShizuku);
        else if (applied) footerLink(T.onboardingImportChooseDifferent(), this::pickFile);
    }

    /** Volt's access is revoked inside Shizuku (Authorized applications); open it there. */
    private void openShizuku() {
        Intent launch = host.activity().getPackageManager().getLaunchIntentForPackage(SHIZUKU_PACKAGE);
        try {
            if (launch == null) throw new IllegalStateException();
            host.activity().startActivity(launch);
        } catch (RuntimeException unavailable) { host.toast(T.onboardingShizukuMissing()); }
    }

    private void pickFile() {
        ScooterService service = host.service();
        if (service != null && service.isRecording()) { host.toast(T.onboardingStopRecording()); return; }
        prefs.edit().putBoolean(KEY_IMPORT_FAILED, false).apply();
        host.importOwner();
    }

    private void enterIdentity() {
        scaffold(true);
        heading(T.onboardingIdentityTitle(), false, false);
        paragraph(T.onboardingIdentityNotPassword(), false);
        FrameLayout boxes = new FrameLayout(host.activity());
        HexBoxes display = new HexBoxes();
        boxes.addView(display, new FrameLayout.LayoutParams(-1, -1));
        EditText field = new EditText(host.activity());
        identityField = field;
        field.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
                | InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD | InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS);
        field.setImeOptions(EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING | EditorInfo.IME_FLAG_NO_EXTRACT_UI
                | EditorInfo.IME_ACTION_NEXT);
        field.setFilters(new InputFilter[] {new InputFilter.LengthFilter(1048576)});
        field.setSingleLine(true);
        field.setBackground(null); field.setTextColor(Color.TRANSPARENT); field.setHintTextColor(Color.TRANSPARENT);
        field.setHighlightColor(Color.TRANSPARENT); field.setCursorVisible(false);
        field.setHint(T.onboardingIdentityHint());
        field.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
        field.setOnFocusChangeListener((v, focus) -> display.invalidate());
        boxes.addView(field, new FrameLayout.LayoutParams(-1, -1));
        LinearLayout.LayoutParams bp = new LinearLayout.LayoutParams(-1, ui.dp(60)); bp.topMargin = ui.dp(18);
        content.addView(boxes, bp);
        TextView status = ui.caption("");
        status.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f * ui.textScale);
        status.setPadding(0, ui.dp(8), 0, 0);
        content.addView(status);
        nameField = nameInput("");
        TextView save = primary(T.onboardingSaveContinue(), this::saveIdentity);
        // While the local service starts, Save waits with a spinner instead of answering a tap with a toast.
        View starting = spinnerOn(save);
        Runnable update = () -> {
            String raw = field.getText().toString();
            String compact = raw.replaceAll("[\\s:\\-]", "").toUpperCase(Locale.ROOT);
            OwnerIdentityParser.Result parsed = parseIdentity(raw);
            boolean typing = compact.matches("[0-9A-F]{0,12}");
            display.set(typing ? compact : parsed != null ? parsed.identity : "", !typing && parsed == null && !raw.trim().isEmpty());
            boolean storeReady = profiles() != null;
            save.setEnabled(parsed != null && storeReady);
            starting.setVisibility(storeReady ? View.GONE : View.VISIBLE);
            save.setContentDescription(storeReady ? T.onboardingSaveContinue() : T.onboardingSaveContinueStarting());
            if (parsed != null && !typing) {
                status.setText(parsed.role == 1 ? T.onboardingIdentityBackupShared() : T.onboardingIdentityBackupOwner());
                status.setTextColor(ui.ok);
            } else if (!typing && !raw.trim().isEmpty()) {
                status.setText(T.onboardingIdentityHexOnly());
                status.setTextColor(ui.danger);
            } else status.setText("");
            status.setVisibility(status.getText().length() == 0 ? View.GONE : View.VISIBLE);
        };
        field.addTextChangedListener(new TextWatcher() {
            @Override public void beforeTextChanged(CharSequence s, int a, int b, int c) { }
            @Override public void onTextChanged(CharSequence s, int a, int b, int c) { }
            @Override public void afterTextChanged(Editable s) { update.run(); }
        });
        updaters.add(update);
        update.run();
    }

    /** Same parser as More › Add with owner identity; separators in a typed code are ignored. */
    private static OwnerIdentityParser.Result parseIdentity(String raw) {
        if (raw == null || raw.trim().isEmpty()) return null;
        String compact = raw.replaceAll("[\\s:\\-]", "");
        try {
            if (compact.matches("(?i)[0-9a-f]{12}")) return OwnerIdentityParser.parse(compact);
            if (compact.matches("(?i)[0-9a-f]*")) return null;
            return OwnerIdentityParser.parse(raw);
        } catch (IllegalArgumentException invalid) { return null; }
    }

    private void saveIdentity() {
        if (identityField == null) return;
        String entered = identityField.getText().toString();
        OwnerIdentityParser.Result parsed = parseIdentity(entered);
        if (parsed == null) return;
        ScooterProfiles store = profiles();
        if (store == null) return;
        // Nothing is added to a held list (ScooterProfiles.held), and nothing is touched first: the owner file waiting
        // below may hold the only copy of a key, so it stays. No record, no profile, nothing sent.
        if (store.held()) { host.toast(T.moreScootersUnreadableFirst()); return; }
        if (!prepareProfileChange()) return;
        // A typed identity supersedes an owner file picked earlier in this flow but not yet
        // applied; otherwise granting Nearby devices later would import and select that file.
        File abandoned = pendingOwnerFile();
        if (abandoned.isFile() && !abandoned.delete()) {
            host.toast(T.onboardingIdentityClearFailed());
            return;
        }
        // Its pending display name goes too, so the typed identity keeps the name entered here.
        prefs.edit().remove(KEY_PENDING_NAME).apply();
        String name = nameField == null ? "" : nameField.getText().toString();
        try {
            // Replace only a profile this flow created earlier, never one the owner already had.
            ScooterProfiles.Profile earlier = find(store, prefs.getString(KEY_CREATED, ""));
            ScooterProfiles.Profile profile;
            if (earlier != null && earlier.identity.equalsIgnoreCase(parsed.identity) && earlier.role == parsed.role) {
                if (!name.trim().isEmpty()) { earlier.name = name.trim(); earlier.nameDefault = false; }
                store.update(earlier); store.select(earlier.id); profile = earlier;
            } else {
                // Its record first, under the new profile's ID, as a made key's: the connection ties it to the first
                // scooter offered it. Then the profile, on disk (commit), before anything can send it. If either can't
                // be saved, nothing changes and nothing is sent: an unowned scooter may keep a key Volt has no record of.
                String id = UUID.randomUUID().toString();
                if (!recordSetupKey(id)) { keyNotSaved(); return; }
                ScooterProfiles.Profile active = store.active();
                profile = store.createWithRecord(id, name, parsed.identity, parsed.role, KeyRoute.ofIdentityInput(entered));
                if (!store.saveNow()) {
                    // Never offered, so it goes with its record; the scooter chosen before comes back.
                    store.remove(profile.id);
                    forgetSetupKey(id);
                    if (active != null && find(store, active.id) != null) store.select(active.id);
                    keyNotSaved();
                    return;
                }
                // The key it corrects goes only while no scooter may hold it (mayRemoveCreated): a mistyped key an
                // unowned scooter took, its reply lost, is one the rider doesn't know.
                if (earlier != null && mayRemoveCreated(earlier)) store.remove(earlier.id);
            }
            prefs.edit().putString(KEY_PROFILE, profile.id).putString(KEY_CREATED, profile.id).apply();
            scooterSwitched();
        } catch (ScooterProfiles.Held held) { host.toast(T.moreScootersUnreadableFirst()); return; // held since the check above: nothing was saved
        } catch (IllegalArgumentException invalid) { host.toast(String.valueOf(SetupException.shown(invalid))); return; }
        identityField.setText("");
        hideKeyboard();
        afterProfile();
    }

    // ---------------------------------------------------------------- new owner key

    /**
     * "Make a new owner key": for a scooter that isn't in the NAVEE app (never added there, or removed from it), so it
     * has no owner. Volt makes the key ({@link NewOwnerKey}) when the owner continues, saves it as an ordinary owner
     * profile (role 0) and connects; the scooter takes it at the owner check. Nothing is sent from this page.
     * Continue waits for the "isn't in the NAVEE app" tick ({@link NewKeyGate}); a scooter still in the NAVEE app
     * refuses a made key, so the link under the note takes it to the recommended route, which copies its key.
     */
    private void newKey() {
        scaffold(true);
        heading(T.onboardingNewTitle(), false, false);
        paragraph(T.onboardingNewBody(), false);
        LinearLayout group = column();
        LinearLayout.LayoutParams gp = new LinearLayout.LayoutParams(-1, -2); gp.topMargin = ui.dp(16);
        content.addView(group, gp);
        // Each tap on a tick re-runs the page's updaters, so Continue follows the NAVEE tick at once.
        tickChanged = this::runUpdaters;
        group.addView(tick("new0", T.onboardingNewUnowned(), T.onboardingNewUnownedDetail()));
        group.addView(tick("new1", T.onboardingPrepareParked(), T.onboardingPrepareParkedDetail()));
        TextView note = fine(T.onboardingNewNaveeNote());
        ((LinearLayout.LayoutParams) note.getLayoutParams()).topMargin = ui.dp(6);
        copyKeyInstead();
        ScooterProfiles.Profile generated = generatedProfile();
        nameField = nameInput(generated == null || generated.nameDefault ? "" : generated.name);
        TextView next = primary(T.onboardingContinue(), this::makeNewKey);
        // While the local service starts, Continue waits with a spinner instead of answering a tap with a toast.
        View starting = spinnerOn(next);
        updaters.add(() -> {
            boolean storeReady = profiles() != null;
            // The normal disabled button until the "isn't in the NAVEE app" tick, as the typed-key page's Save waits for
            // a whole key; the parked tick is a reminder and doesn't gate.
            next.setEnabled(NewKeyGate.continueEnabled(storeReady, notInNaveeTicked()));
            starting.setVisibility(storeReady ? View.GONE : View.VISIBLE);
        });
    }

    /** The new-key page's "Scooter isn't in the NAVEE app" tick, kept with setup's progress like every tick. */
    private boolean notInNaveeTicked() { return prefs.getBoolean(KEY_TICK + "new0", false); }

    private void runUpdaters() { for (Runnable updater : updaters) updater.run(); }

    /**
     * The new-key page's way out, under the NAVEE note, for a scooter that's in the NAVEE app: like the import page's
     * links that switch routes, it chooses the recommended Chrome/USB route and opens its first page, Before you start,
     * whose Back returns to the choices with that route selected. It works ticked or not. The narrow-label ladder: the
     * full line while it fits on one line, else its short rung (which may still wrap, only at spaces, at large text).
     */
    private void copyKeyInstead() {
        String full = T.onboardingNewCopyInstead(), brief = T.onboardingNewCopyInsteadShort();
        TextView instead = link(full, () -> {
            prefs.edit().putString(KEY_PATH, WEBADB).apply();
            go(PREPARE);
        });
        instead.setTag("onboarding_new_copy_instead");
        instead.setContentDescription(full);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2); lp.topMargin = ui.dp(6);
        content.addView(instead, lp);
        instead.addOnLayoutChangeListener((v, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom) -> {
            int room = right - left - v.getPaddingLeft() - v.getPaddingRight();
            CharSequence pick = TileRung.pick(full, instead.getPaint().measureText(full, 0, full.length()), brief, room);
            if (TileRung.needsSet(pick, instead.getText())) instead.setText(pick.toString());
        });
    }

    /** The profile holding the key this setup made, while it still exists. */
    private ScooterProfiles.Profile generatedProfile() {
        return find(profiles(), prefs.getString(KEY_GENERATED, ""));
    }

    /** Step 5 is Import, except on the new-key route, where nothing is imported: Volt makes the owner key. */
    private Msg stepLabel(int n) { return n == 5 && NEW_KEY.equals(path()) ? M.onboardingStepNewKey() : STEP_LABELS[n - 1]; }

    /** True for the profile holding the key this setup made. */
    private boolean madeHere(ScooterProfiles.Profile p) { return p != null && p.id.equals(prefs.getString(KEY_GENERATED, "")); }

    /** True for a profile holding a key Volt made, in this setup or an earlier one (it has a made key's record). */
    private boolean madeKey(ScooterProfiles.Profile p) {
        return p != null && (madeHere(p) || madeKeyRecord(host.activity(), p.id) != null);
    }

    /** A made key setup may still delete: no scooter address saved, and its record says no scooter was offered it. */
    private boolean removableMade(ScooterProfiles.Profile made) {
        String record = madeKeyRecord(host.activity(), made.id);
        // A made key with no record is one this phone can't vouch for, so it counts as offered.
        return NewOwnerKey.removable(record == null || NewOwnerKey.offered(record), !made.mac.isEmpty());
    }

    /**
     * Makes the key on the first Continue and keeps it after that: Back from Connect and Continue again, or a second
     * try after resetting the scooter, reuses the same key, because a scooter may already have taken it. A new key, its
     * record and setup's pointer to it are on disk (commit()) before Connect can offer it, since it exists nowhere else.
     * The record comes first, under the new profile's ID, so no made key is ever saved without one (keyOffered).
     */
    private void makeNewKey() {
        ScooterProfiles store = profiles();
        if (!NewKeyGate.continueEnabled(store != null, notInNaveeTicked())) return;
        // Nothing is added to a held list (ScooterProfiles.held), and nothing is touched first: the owner file waiting
        // below may hold the only copy of a key, so it stays. No key made, no record, nothing sent.
        if (store.held()) { host.toast(T.moreScootersUnreadableFirst()); return; }
        if (!prepareProfileChange()) return;
        // As with a typed key: an owner file picked earlier in this flow but not yet applied is dropped, with its name.
        File abandoned = pendingOwnerFile();
        if (abandoned.isFile() && !abandoned.delete()) {
            host.toast(T.onboardingIdentityClearFailed());
            return;
        }
        prefs.edit().remove(KEY_PENDING_NAME).apply();
        String name = nameField == null ? "" : nameField.getText().toString().trim();
        String earlierProfile = prefs.getString(KEY_PROFILE, null), earlierCreated = prefs.getString(KEY_CREATED, null);
        ScooterProfiles.Profile earlier = find(store, earlierCreated);
        try {
            ScooterProfiles.Profile profile = generatedProfile();
            if (profile != null) {
                if (!name.isEmpty()) { profile.name = name; profile.nameDefault = false; }
                store.update(profile); store.select(profile.id);
                if (!prefs.edit().putString(KEY_PROFILE, profile.id).putString(KEY_CREATED, profile.id).commit()) {
                    keyNotSaved();
                    return;
                }
            } else {
                ScooterProfiles.Profile active = store.active();
                String id = UUID.randomUUID().toString();
                if (!recordMade(id)) { keyNotSaved(); return; }
                profile = store.createMade(id, name, NewOwnerKey.generate());
                boolean saved = store.saveNow() && prefs.edit().putString(KEY_GENERATED, profile.id)
                        .putString(KEY_PROFILE, profile.id).putString(KEY_CREATED, profile.id).commit();
                if (!saved) {
                    // Never offered, so it may go, with its record; setup's earlier choices come back as they were.
                    store.remove(profile.id);
                    try { madeKeys(host.activity()).edit().remove(NewOwnerKey.key(id)).apply(); } catch (RuntimeException ignored) { }
                    if (active != null && find(store, active.id) != null) store.select(active.id);
                    SharedPreferences.Editor undo = prefs.edit().remove(KEY_GENERATED);
                    if (earlierProfile == null) undo.remove(KEY_PROFILE); else undo.putString(KEY_PROFILE, earlierProfile);
                    if (earlierCreated == null) undo.remove(KEY_CREATED); else undo.putString(KEY_CREATED, earlierCreated);
                    undo.apply();
                    keyNotSaved();
                    return;
                }
            }
            // A profile this flow made from a typed key goes, as saveIdentity replaces it, unless a scooter accepted it;
            // never an owner's own, and never the made key itself (a typed key saved after a made key was kept leaves both).
            if (earlier != null && !earlier.id.equals(profile.id) && mayRemoveCreated(earlier)) store.remove(earlier.id);
            scooterSwitched();
        } catch (ScooterProfiles.Held held) { host.toast(T.moreScootersUnreadableFirst()); return; // held since the check above: nothing was saved
        } catch (IllegalArgumentException invalid) { host.toast(String.valueOf(SetupException.shown(invalid))); return; }
        hideKeyboard();
        afterProfile();
    }

    /** Setup couldn't save a key's record or profile, so nothing is sent ("Free up some storage and try again"). */
    private void keyNotSaved() { host.toast(T.onboardingNewSaveFailed()); }

    /** The record of a setup key whose profile couldn't be saved: never offered, so it goes too. */
    private void forgetSetupKey(String id) {
        try { setupKeyRecords(host.activity()).write(NewOwnerKey.key(id), null); } catch (RuntimeException ignored) { }
    }

    /** A setup key's record under the new profile ID it is about to be saved with: never offered yet. False if not saved. */
    private boolean recordSetupKey(String id) {
        try { return NewOwnerKey.recordNew(setupKeyRecords(host.activity()), id); }
        catch (RuntimeException failed) { return false; }
    }

    /** The record of a key about to be made under this new profile ID: never offered (NewOwnerKey.MADE), on disk. */
    private boolean recordMade(String id) {
        // A failed write leaves no record in memory either (NewOwnerKey.save): the key is never made.
        try { return NewOwnerKey.recordNew(madeKeyRecords(host.activity()), id); }
        catch (RuntimeException failed) { return false; }
    }

    /**
     * Whether setup may replace a profile it created earlier in this flow (saveIdentity, makeNewKey). Never one a
     * scooter accepted (it has a saved scooter address), typed or made; a key setup made only while it was never
     * offered to any scooter (NewOwnerKey.removable), because an unowned scooter may have taken it; and a typed key only
     * while no scooter may hold it (SetupKeyOffers.releasable: never offered, or refused by the scooter it was tied to).
     * A typed key tied to a scooter whose reply was lost stays, whole: that scooter may now hold it, and the rider, who
     * is correcting it, may not know it. One with no record (saved by an older Volt, or its record couldn't be saved or
     * read) stays too.
     */
    private boolean mayRemoveCreated(ScooterProfiles.Profile created) {
        if (!created.mac.isEmpty()) return false;
        if (!madeKey(created)) {
            if (!SetupKeyOffers.releasable(setupKeyRecord(host.activity(), created.id))) return false;
            try { setupKeyRecords(host.activity()).write(NewOwnerKey.key(created.id), null); } catch (RuntimeException ignored) { }
            return true;
        }
        // A typed key's record merged onto a made key by a restore (F03): offered to any scooter, it may be there, so it stays.
        if (!removableMade(created) || NewOwnerKey.offered(setupKeyRecord(host.activity(), created.id))) return false;
        if (madeHere(created)) prefs.edit().remove(KEY_GENERATED).apply();
        try { madeKeys(host.activity()).edit().remove(NewOwnerKey.key(created.id)).apply(); } catch (RuntimeException ignored) { }
        try { setupKeyRecords(host.activity()).write(NewOwnerKey.key(created.id), null); } catch (RuntimeException ignored) { }
        return true;
    }

    /** The last connection attempt failed because the scooter refused the key this setup made: it has an owner. */
    private boolean refusedNewKey(ScooterService service) {
        if (service == null || !NEW_KEY.equals(path()) || !prefs.getBoolean(KEY_TRIED, false)) return false;
        ScooterProfiles.Profile generated = generatedProfile(), active = service.profiles.active();
        if (generated == null || active == null || !generated.id.equals(active.id)) return false;
        BleController.State state = service.ble.state();
        if (state != BleController.State.DISCONNECTED && state != BleController.State.WAITING) return false;
        String problem = service.ble.message();
        return problem != null && problem.startsWith(BleController.OWNER_REJECTED);
    }

    /**
     * The last connection attempt stopped while setup's typed key (SetupKeyOffers) is tied to a scooter, with no scooter
     * address saved: the owner check went to that scooter and its reply was lost, so it may hold the key, and no other
     * scooter is sent it (the "went to another scooter first" stop, or a timeout there). Typing the same key again on
     * the typed-key page reuses that profile and its tie (saveIdentity), so "Set up another way" is the way on (#972's
     * F06): it keeps that profile, tie and all, and a key typed after it gets a profile and a record of its own, tied to
     * whichever scooter it goes to. Nothing is released or deleted, so no key a scooter may hold is ever dropped.
     */
    private boolean tiedTypedKey(ScooterService service) {
        if (service == null || !prefs.getBoolean(KEY_TRIED, false)) return false;
        ScooterProfiles.Profile active = service.profiles.active();
        if (active == null || !active.mac.isEmpty() || !active.id.equals(prefs.getString(KEY_CREATED, ""))) return false;
        BleController.State state = service.ble.state();
        if (state != BleController.State.DISCONNECTED && state != BleController.State.WAITING) return false;
        return !NewOwnerKey.tie(setupKeyRecord(host.activity(), active.id)).isEmpty();
    }

    /**
     * "Set up another way" after a refusal: back to the routes, keeping the made key. The refusal came from the scooter
     * just tried; an earlier one may have taken the key before its address was saved, so it stays in My scooters (Forget
     * removes it there), and coming back to this route reuses it. Only setup's pointers to it as the current profile go,
     * so the next route starts clean. The same for a typed key tied to a scooter that may hold it (tiedTypedKey): its
     * profile stays, tied, and the key typed next is a new profile.
     */
    private void setUpAnotherWay() {
        prefs.edit().remove(KEY_PROFILE).remove(KEY_CREATED).remove(KEY_TRIED).remove(KEY_CONNECT).apply();
        // Re-ranked after the refusal: the copy routes lead and start chosen, the new key under Other ways (review F06).
        showWays();
    }

    /**
     * "Set up another way" after a refused account number: back to the ways, the account number route still chosen, so
     * Continue opens the number page again (review F07). Setup keeps pointing at the refused key, as Back does, so a
     * corrected number replaces it (saveIdentity) instead of leaving it in My scooters.
     */
    private void accountAnotherWay() {
        stopConnecting();
        go(WAYS);
    }

    private void nearby() {
        scaffold(true);
        heading(T.onboardingNearbyTitle(), false, false);
        FrameLayout tile = new FrameLayout(host.activity());
        tile.setBackground(ui.shape(Ui.withAlpha(ui.accent, ui.dark ? 38 : 30), 28, 0));
        tile.addView(ui.icon("bluetooth", 40, ui.accent), new FrameLayout.LayoutParams(ui.dp(40), ui.dp(40), Gravity.CENTER));
        tile.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        LinearLayout.LayoutParams tp = new LinearLayout.LayoutParams(ui.dp(84), ui.dp(84));
        tp.gravity = Gravity.CENTER_HORIZONTAL; tp.topMargin = ui.dp(26);
        content.addView(tile, tp);
        TextView body = paragraph(T.onboardingNearbyBody(), true);
        ((LinearLayout.LayoutParams) body.getLayoutParams()).topMargin = ui.dp(18);
        primary(T.onboardingNearbyAllow(), () -> {
            if (hasPermission()) { toConnect(); return; }
            prefs.edit().putBoolean(KEY_ASKED_NEARBY, true).apply();
            host.requestBluetooth();
            refresh();
        });
        TextView settings = footerLink(T.onboardingNearbyAppSettings(), () -> openSettings(new Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", host.activity().getPackageName(), null))));
        updaters.add(() -> settings.setVisibility(prefs.getBoolean(KEY_ASKED_NEARBY, false) && !hasPermission()
                ? View.VISIBLE : View.GONE));
    }

    private void connectScooter() {
        scaffold(true);
        LinearLayout page = this.page;
        heading(T.onboardingConnectTitle(), false, false);
        LinearLayout list = column();
        list.setBackground(ui.shape(ui.surface, 20, 0));
        list.setPadding(ui.dp(16), ui.dp(4), ui.dp(16), ui.dp(4));
        String[] labels = {T.onboardingConnectFound(), T.onboardingConnectBluetooth(), T.onboardingConnectChecking(),
                T.onboardingConnectSaving()};
        StateDot[] dots = new StateDot[labels.length];
        TextView[] texts = new TextView[labels.length];
        LinearLayout[] rows = new LinearLayout[labels.length];
        for (int i = 0; i < labels.length; i++) {
            if (i > 0) ui.divider(list);
            LinearLayout r = row(); r.setGravity(Gravity.CENTER_VERTICAL); r.setMinimumHeight(ui.dp(56));
            r.setPadding(0, ui.dp(10), 0, ui.dp(10));
            dots[i] = new StateDot();
            r.addView(dots[i], new LinearLayout.LayoutParams(ui.dp(22), ui.dp(22)));
            texts[i] = ui.text(labels[i], 15, false);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, -2, 1); lp.leftMargin = ui.dp(14);
            r.addView(texts[i], lp);
            r.setFocusable(true);
            rows[i] = r; list.addView(r);
        }
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2); lp.topMargin = ui.dp(18);
        content.addView(list, lp);
        // Status line: a spinner while the service starts, otherwise only problems are shown;
        // the checklist above already shows progress.
        LinearLayout statusRow = row(); statusRow.setGravity(Gravity.CENTER_VERTICAL);
        android.widget.ProgressBar starting = new android.widget.ProgressBar(host.activity());
        starting.setIndeterminate(true);
        starting.setIndeterminateTintList(ColorStateList.valueOf(ui.accent));
        starting.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        statusRow.addView(starting, new LinearLayout.LayoutParams(ui.dp(16), ui.dp(16)));
        TextView status = ui.text("", 12, false);
        status.setTextColor(ui.muted); status.setLineSpacing(ui.dp(2), 1);
        status.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        LinearLayout.LayoutParams stp = new LinearLayout.LayoutParams(0, -2, 1); stp.leftMargin = ui.dp(8);
        statusRow.addView(status, stp);
        LinearLayout.LayoutParams srp = new LinearLayout.LayoutParams(-1, -2); srp.topMargin = ui.dp(14);
        content.addView(statusRow, srp);
        TextView connect = primary(T.onboardingConnectButton(), () -> {
            // Without Nearby devices the service can't start, so the main button asks for it.
            if (host.service() == null && !hasPermission()) { host.requestBluetooth(); return; }
            connectNow();
        });
        TextView cancel = footerLink(T.commonCancel(), this::stopConnecting);
        // Only after a scooter refused a key Volt made (it already has an owner), or an attempt stopped while setup's
        // typed key is tied to a scooter that may hold it (tiedTypedKey).
        TextView otherWay = footerLink(T.onboardingNewOtherWay(), this::setUpAnotherWay);
        // After a refused account number (not tied, so a corrected number replaces it): back to the ways with the account
        // route chosen, where Continue opens the number page (review F07). Never beside the link above.
        TextView numberWay = ACCOUNT_ROUTE.equals(path()) ? footerLink(T.onboardingNewOtherWay(), this::accountAnotherWay) : null;
        if (numberWay != null) numberWay.setTag("setup_account_other_way");
        // The problem last brought into view: a new one scrolls the page to it once (a short window or large text
        // would otherwise leave it under the footer), without pinning the page there on every refresh.
        String[] problemShown = new String[1];
        updaters.add(() -> {
            ScooterService service = host.service();
            ScooterProfiles.Profile active = service == null ? null : service.profiles.active();
            boolean configured = active != null && active.configured();
            BleController.State state = service == null ? BleController.State.DISCONNECTED : service.ble.state();
            boolean ready = service != null && service.ble.ready(), linked = service != null && service.ble.connected();
            int progress = ready ? 4 : linked ? 3 : state == BleController.State.AUTHENTICATING ? 2
                    : state == BleController.State.CONNECTING ? 1 : 0;
            boolean busy = !ready && (linked || state != BleController.State.DISCONNECTED);
            boolean waitingToStart = prefs.getBoolean(KEY_CONNECT, false);
            title.setText(progress >= 1 && active != null ? T.onboardingConnectConnecting(active.displayName()) : T.onboardingConnectTitle());
            for (int i = 0; i < rows.length; i++) {
                int mode = i < progress ? StateDot.DONE : i == progress && (busy || waitingToStart) ? StateDot.ACTIVE : StateDot.WAITING;
                dots[i].setMode(mode);
                String label = i == 0 && progress == 0 && (busy || waitingToStart) ? T.onboardingConnectLooking() : labels[i];
                texts[i].setText(label);
                texts[i].setTextColor(mode == StateDot.WAITING ? ui.dim : ui.text);
                texts[i].setTypeface(mode == StateDot.ACTIVE ? ui.semibold() : ui.regular());
                rows[i].setContentDescription(mode == StateDot.DONE ? T.onboardingConnectRowDone(label)
                        : mode == StateDot.ACTIVE ? T.onboardingConnectRowInProgress(label) : T.onboardingConnectRowNotYet(label));
            }
            boolean needsNearby = service == null && !hasPermission();
            boolean startingService = service == null && !needsNearby;
            String message;
            if (service == null) message = needsNearby ? "" : T.onboardingConnectStarting();
            else if (!configured || pendingOwnerFile().isFile()) message = T.onboardingConnectWaitingProfile();
            else if (state == BleController.State.SCANNING)
                message = ""; // The active checklist row already shows that discovery is in progress.
            else if ((state == BleController.State.DISCONNECTED || state == BleController.State.WAITING)
                    && prefs.getBoolean(KEY_TRIED, false)) {
                // After an attempt, the controller's message is the problem to show (scan timeout, failure).
                String problem = service.ble.message();
                boolean nothingFound = problem != null && problem.startsWith(BleController.NOTHING_FOUND);
                message = refusedNewKey(service) ? T.onboardingNewRefused()
                        : nothingFound ? T.onboardingConnectIsItOn() : problem == null ? null : String.valueOf(service.ble.displayMessage());
                // A key made from an account number that the scooter refused: a wrong number, and nothing changed on it.
                if (refusedSetupKey(service, ACCOUNT_ROUTE)) message = T.onboardingAccountRefused();
                // The connection report says which refusal line the rider saw (never the key).
                refusalShown(service, problem);
                if (message != null && !message.isEmpty() && !message.equals(problemShown[0])) {
                    problemShown[0] = message;
                    // To where the line will be once it is in (read from the coming layout), gliding with its arrival.
                    Motion.bringIntoView(statusRow);
                }
            } else message = "";
            if (message == null || message.isEmpty()) problemShown[0] = null;
            status.setText(message == null ? "" : message);
            starting.setVisibility(startingService ? View.VISIBLE : View.GONE);
            // The problem line, Connect and Cancel fade in and out while the rest of the page glides (Motion.reveal);
            // a refresh that keeps them as they are moves nothing.
            Motion.reveal(page, statusRow, status.getText().length() != 0);
            connect.setText(needsNearby ? T.onboardingConnectAllowNearby() : prefs.getBoolean(KEY_TRIED, false) ? T.commonTryAgain() : T.onboardingConnectButton());
            connect.setContentDescription(connect.getText());
            connect.setEnabled(needsNearby || (service != null && configured && !pendingOwnerFile().isFile()));
            Motion.reveal(page, connect, !(busy || waitingToStart));
            Motion.reveal(page, cancel, busy || waitingToStart);
            Motion.reveal(page, otherWay, !busy && !waitingToStart && (refusedNewKey(service) || tiedTypedKey(service)));
            if (numberWay != null) Motion.reveal(page, numberWay, !busy && !waitingToStart
                    && refusedSetupKey(service, ACCOUNT_ROUTE) && !tiedTypedKey(service));
        });
    }

    private void connectNow() {
        ScooterService service = host.service();
        ScooterProfiles.Profile active = service == null ? null : service.profiles.active();
        if (active == null || !active.configured()) return;
        prefs.edit().putBoolean(KEY_TRIED, true).remove(KEY_CONNECT).apply();
        host.connect();
        refresh();
    }

    private void done() {
        scaffold(false);
        // Over this page, once: the key Volt made, to write down (MadeKeyPrompt). Checked on every refresh, since the
        // service (and with it the profile) may bind after this page is drawn.
        updaters.add(this::keyPrompt);
        ScooterProfiles.Profile p = onboardingProfile();
        boolean madeKey = NEW_KEY.equals(path()) && p != null && p.configured() && madeHere(p);
        // A made key pins its note and Back up Volt above Go to Home, so in a short window the hero gives up height
        // (at most a third of the window) to keep the heading above them. Taller windows keep the full hero.
        int hero = madeKey ? Math.min(250, host.activity().getResources().getConfiguration().screenHeightDp / 3) : 250;
        content.addView(new Hero(true), new LinearLayout.LayoutParams(-1, ui.dp(hero)));
        View gap = new View(host.activity());
        content.addView(gap, new LinearLayout.LayoutParams(-1, ui.dp(18)));
        heading(T.onboardingDoneTitle(), true, true);
        paragraph(p == null ? T.onboardingDoneReadyDefault() : T.onboardingDoneReady(p.displayName()), true);
        LinearLayout group = column();
        LinearLayout.LayoutParams gp = new LinearLayout.LayoutParams(-1, -2); gp.topMargin = ui.dp(18);
        content.addView(group, gp);
        TextView backup = ui.secondaryButton(T.onboardingDoneBackup(), () -> host.dataBackup(false, null));
        backup.setTag("onboarding-create-backup");
        ui.decorate(backup, "shield");
        backup.setMinHeight(ui.dp(54));
        backup.setContentDescription(T.onboardingDoneBackupDescription());
        LinearLayout.LayoutParams bp = new LinearLayout.LayoutParams(-1, -2); bp.bottomMargin = ui.dp(10);
        // A key Volt made exists only on this phone, so the backup matters more than usual: say why, above the button,
        // and pin both above Go to Home so neither scrolls out of sight in a short window or at large text.
        if (madeKey) {
            TextView note = ui.text(T.onboardingDoneNewKeyNote(), 13, false);
            note.setTextColor(ui.muted); note.setLineSpacing(ui.dp(2), 1); note.setGravity(Gravity.CENTER_HORIZONTAL);
            LinearLayout.LayoutParams np = new LinearLayout.LayoutParams(-1, -2); np.topMargin = ui.dp(6); np.bottomMargin = ui.dp(12);
            footer.addView(note, np);
            footer.addView(backup, bp);
        } else if (p != null && p.configured()) group.addView(backup, bp);
        // The closing reminder depends on what this setup turned on.
        if (isComputerCapture()) group.addView(tick("done1", T.onboardingDoneUsbOff(), T.onboardingDoneUsbOffDetail()));
        else if (SHIZUKU.equals(path())) {
            TextView revoke = ui.secondaryButton(T.onboardingDoneRevoke(), this::openShizuku);
            ui.decorate(revoke, "lock");
            revoke.setMinHeight(ui.dp(54));
            revoke.setContentDescription(T.onboardingDoneRevokeDescription());
            LinearLayout.LayoutParams rp = new LinearLayout.LayoutParams(-1, -2); rp.bottomMargin = ui.dp(10);
            group.addView(revoke, rp);
        }
        content.addView(homeStyleChoice(), new LinearLayout.LayoutParams(-1, -2));
        homeButton = primary(T.onboardingDoneHome(), this::home);
        homeSpinner = null;
        updaters.add(this::homeCheck);
    }

    /** The last step's Home style choice: its title, one line and the two styles. Stored when setup finishes. */
    private View homeStyleChoice() {
        LinearLayout section = column();
        section.setTag(TAG_HOME_STYLE);
        section.setPadding(0, ui.dp(24), 0, ui.dp(8));
        TextView heading = ui.text(HubText.setupStyleTitle(), 20, true);
        if (Build.VERSION.SDK_INT >= 28) heading.setAccessibilityHeading(true);
        section.addView(heading, new LinearLayout.LayoutParams(-1, -2));
        TextView body = ui.caption(HubText.setupStyleBody().render());
        body.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f * ui.textScale);
        body.setPadding(0, ui.dp(6), 0, ui.dp(12));
        section.addView(body, new LinearLayout.LayoutParams(-1, -2));
        section.addView(HomeStylePicker.build(host, homeStyle(), picked -> prefs.edit().putString(KEY_HOME_STYLE, picked).apply()),
                new LinearLayout.LayoutParams(-1, -2));
        return section;
    }

    /** The style the last step shows: the one picked there, else the current one on a rerun or an earlier owner, else Clean. */
    private String homeStyle() {
        Object stored;
        try { stored = host.activity().getSharedPreferences("app_settings", Context.MODE_PRIVATE).getAll().get(HomeStyle.KEY); }
        catch (RuntimeException e) { stored = null; }
        return HomeStyle.setupChoice(prefs.getString(KEY_HOME_STYLE, null), prefs.getBoolean(KEY_RERUN, false), stored);
    }

    /**
     * Go to Home, and Back on this page. Finishing clears setup's preferences, and with them what a made key's popup
     * needs, so a popup that may still be owed comes first (MadeKeyPrompt.home): before the service binds (Volt
     * reopened with the popup due, or back from a cancelled save) Go to Home waits for the profile with a spinner,
     * then shows the popup if it is due and finishes once it's dismissed, or finishes at once if it isn't. If the
     * profile doesn't load in a few seconds it finishes as it does with no profile. Only setup's preferences go then:
     * the made key's records (madeKeys) and its profile stay.
     */
    private void home() {
        if (closed) return;
        homeFor = prefs.getString(KEY_GENERATED, "");
        homeCheck();
    }

    /** Writes Home's record of a popup still owed (MadeKeyPrompt.OWED), on disk (commit()); false if it didn't persist. */
    private boolean owedSaved(String profileId) {
        try { return madeKeys(host.activity()).edit().putString(MadeKeyPrompt.OWED, profileId).commit(); }
        catch (RuntimeException failed) { return false; }
    }

    /** Carries out a Go to Home that is waiting (home()): on every refresh, and again when its wait runs out. */
    private void homeCheck() {
        if (closed || step != DONE || homeFor == null) return;
        String generated = prefs.getString(KEY_GENERATED, "");
        if (!homeFor.equals(generated)) { homeFor = null; return; }
        // The popup is up: its dismissal finishes setup (dismissKeyPrompt).
        if (keyPrompt != null && keyPrompt.isShowing()) return;
        ScooterProfiles store = profiles();
        boolean due = store != null && !keyPromptDismissed && keyPromptDue(onboardingProfile());
        boolean owed = MadeKeyPrompt.mayBeOwed(NEW_KEY.equals(path()), generated,
                prefs.getString(MadeKeyPrompt.SHOWN, null), keyPromptDismissed);
        long now = android.os.SystemClock.elapsedRealtime();
        if (homeWaitStart == 0) homeWaitStart = now;
        root.removeCallbacks(homeRecheck);
        switch (MadeKeyPrompt.home(store != null, due, owed, now - homeWaitStart)) {
            case MadeKeyPrompt.HOME_WAIT:
                if (homeSpinner == null && homeButton != null) homeSpinner = spinnerOn(homeButton);
                if (homeSpinner != null) homeSpinner.setVisibility(View.VISIBLE);
                if (homeButton != null) homeButton.setEnabled(false);
                // TalkBack hears that it waits, as Save and continue's "starting" (#491 review).
                if (homeButton != null) homeButton.setContentDescription(T.onboardingDoneHomeStarting());
                root.postDelayed(homeRecheck, Math.max(50, MadeKeyPrompt.HOME_WAIT_MS - (now - homeWaitStart)));
                return;
            case MadeKeyPrompt.HOME_AFTER_PROMPT:
                if (homeSpinner != null) homeSpinner.setVisibility(View.GONE);
                if (homeButton != null) homeButton.setEnabled(true);
                if (homeButton != null) homeButton.setContentDescription(T.onboardingDoneHome());
                keyPrompt();
                // Never stranded: a popup that didn't come up leaves Go to Home to finish.
                if (keyPrompt != null && keyPrompt.isShowing()) return;
                finish(false);
                return;
            case MadeKeyPrompt.HOME_OWED:
                // The profile is still loading: finishing clears setup's preferences, so Home gets the popup's record
                // (MadeKeyPrompt.OWED) and shows it once the profile loads (owedKeyPrompt). Only once it is on disk: if it
                // isn't, setup and its preferences stay, Go to Home works again, and the popup still comes over this page
                // when the profile loads (keyPrompt, on every refresh).
                if (owedSaved(generated)) { finish(false); return; }
                homeFor = null; homeWaitStart = 0;
                if (homeSpinner != null) homeSpinner.setVisibility(View.GONE);
                if (homeButton != null) homeButton.setEnabled(true);
                if (homeButton != null) homeButton.setContentDescription(T.onboardingDoneHome());
                return;
            default:
                finish(false);
        }
    }

    /**
     * The made key (KEY_GENERATED) whose setup Go to Home is finishing (home()), or null. Static: when the service
     * binds, the activity draws a new setup screen, which carries the tap on; finish() clears it.
     */
    private static String homeFor;
    /** When this screen's Go to Home began waiting for the profile (elapsedRealtime), or 0. */
    private long homeWaitStart;
    private TextView homeButton;
    private View homeSpinner;
    private final Runnable homeRecheck = () -> { if (!closed) homeCheck(); };

    // ---------------------------------------------------------------- write down your owner key

    /**
     * Shows "Write down your owner key" when it is due (MadeKeyPrompt.due: a key this setup made, which the scooter
     * accepted, not yet dismissed), and keeps the one already up current. The key appears here and nowhere else.
     */
    private void keyPrompt() {
        if (closed || step != DONE || keyPromptDismissed) return;
        if (keyPrompt != null) { if (keyPromptUpdate != null) keyPromptUpdate.run(); return; }
        ScooterProfiles.Profile p = onboardingProfile();
        if (!keyPromptDue(p)) return;
        showKeyPrompt(p.id, p.identity);
    }

    /** MadeKeyPrompt.due for setup's profile (null before the service binds: not due yet). */
    private boolean keyPromptDue(ScooterProfiles.Profile p) {
        boolean made = NEW_KEY.equals(path()) && p != null && p.configured() && madeHere(p);
        return p != null && MadeKeyPrompt.due(made, p.id, p.identity, p.mac, prefs.getString(MadeKeyPrompt.SHOWN, null));
    }

    private void showKeyPrompt(String profileId, String identity) {
        KeyPrompt prompt = new KeyPrompt(host, profileId, identity, () -> keyPrompt, dialog -> dismissKeyPrompt(dialog, profileId));
        keyPrompt = prompt.dialog;
        keyPromptUpdate = prompt.update;
        show(prompt.dialog);
        prompt.started(() -> {
            dialogs.remove(prompt.dialog);
            if (keyPrompt == prompt.dialog) { keyPrompt = null; keyPromptUpdate = null; }
        });
    }

    /**
     * "Write down your owner key" for one made key: built here, shown by its caller (setup's last page, or Home for a
     * popup setup left it, {@link #owedKeyPrompt}), then {@link #started}. {@code live} gives the popup its caller still
     * holds (the update and the countdown stop once it is another); {@code done} runs on Done, or Back once it works.
     */
    static final class KeyPrompt {
        final AlertDialog dialog;
        /** Brings Save and Done up to date: a backup holding the key saved, Done's countdown. */
        final Runnable update;
        private final Runnable tick;
        private final View timer;

        KeyPrompt(ScreenHost host, String profileId, String identity, java.util.function.Supplier<AlertDialog> live,
                java.util.function.Consumer<AlertDialog> done) {
            Context c = host.activity();
            Ui ui = host.ui();
            LinearLayout box = new LinearLayout(c); box.setOrientation(LinearLayout.VERTICAL);
            box.setPadding(ui.dp(22), ui.dp(22), ui.dp(22), ui.dp(16));
            LinearLayout words = new LinearLayout(c); words.setOrientation(LinearLayout.VERTICAL);
            TextView heading = ui.text(T.onboardingKeyTitle(), 21, true);
            if (Build.VERSION.SDK_INT >= 28) heading.setAccessibilityHeading(true);
            words.addView(heading);
            TextView body = ui.text(T.onboardingKeyBody(), 14.5f, false);
            body.setLineSpacing(ui.dp(3), 1);
            LinearLayout.LayoutParams wp = new LinearLayout.LayoutParams(-1, -2); wp.topMargin = ui.dp(10);
            words.addView(body, wp);
            LinearLayout card = new LinearLayout(c); card.setOrientation(LinearLayout.VERTICAL);
            card.setBackground(ui.shape(ui.raised, 18, ui.outline));
            card.setPadding(ui.dp(12), ui.dp(16), ui.dp(12), ui.dp(14));
            TextView digits = keyDigits(ui, identity);
            digits.setTag("made_key_digits");
            card.addView(digits, new LinearLayout.LayoutParams(-1, -2));
            TextView write = ui.text(T.onboardingKeyWrite(), 15, true);
            write.setTextColor(ui.orange); write.setGravity(Gravity.CENTER_HORIZONTAL);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2); lp.topMargin = ui.dp(10);
            card.addView(write, lp);
            LinearLayout.LayoutParams cp = new LinearLayout.LayoutParams(-1, -2); cp.topMargin = ui.dp(16);
            words.addView(card, cp);
            box.addView(words);
            // The save Forget's "Save backup first" uses: Back up with Scooters & setup keys, which KeyBackups records
            // once its file is saved, and which setup's Restore a backup reads back.
            TextView save = ui.button(T.onboardingKeySave(), () -> host.dataBackup(false, BackupRegistry.SCOOTERS));
            save.setTag("made_key_save");
            ui.decorate(save, "download");
            LinearLayout.LayoutParams sp = new LinearLayout.LayoutParams(-1, -2); sp.topMargin = ui.dp(14);
            box.addView(save, sp);
            // One scroll for the whole popup, buttons below the key: when it fits, nothing moves; in a short window or at
            // large text the buttons scroll with the words, so they can never squeeze the key out of sight, and the key
            // is always on screen or a scroll away before Done (or Back) can close the popup.
            ScrollView scroll = new ScrollView(c);
            scroll.addView(box);
            AlertDialog dialog = new AlertDialog.Builder(c).setView(scroll).create();
            long shownAt = android.os.SystemClock.elapsedRealtime();
            boolean[] saved = {false};
            // A disabled button takes no tap, but a click can still reach it another way (performClick): it waits too.
            TextView doneButton = ui.secondaryButton(T.commonDone(), () -> {
                if (MadeKeyPrompt.doneEnabled(android.os.SystemClock.elapsedRealtime() - shownAt, saved[0])) done.accept(dialog);
            });
            doneButton.setTag("made_key_done");
            box.addView(doneButton);
            // Back and taps outside do nothing until Done works; after that Back is Done, and a tap outside still does
            // nothing, so a stray tap never hides the key for good.
            dialog.setCancelable(false);
            dialog.setCanceledOnTouchOutside(false);
            dialog.setOnCancelListener(d -> done.accept(dialog));
            update = () -> {
                if (live.get() != dialog) return;
                if (!saved[0] && keyBackupSaved(c, profileId, identity)) {
                    saved[0] = true;
                    save.setText(T.onboardingKeySaved()); save.setContentDescription(T.onboardingKeySaved());
                    ui.decorate(save, "check");
                    save.setEnabled(false); save.setTextColor(ui.ok);
                }
                long elapsed = android.os.SystemClock.elapsedRealtime() - shownAt;
                boolean enabled = MadeKeyPrompt.doneEnabled(elapsed, saved[0]);
                int left = MadeKeyPrompt.secondsLeft(elapsed);
                doneButton.setEnabled(enabled);
                doneButton.setText(enabled ? T.commonDone() : T.onboardingKeyDoneWait(left));
                doneButton.setContentDescription(enabled ? T.commonDone() : T.onboardingKeyDoneWaitDescription(left, left));
                dialog.setCancelable(enabled);
            };
            tick = new Runnable() {
                @Override public void run() {
                    if (live.get() != dialog) return;
                    update.run();
                    if (!doneButton.isEnabled()) scroll.postDelayed(this, 250);
                }
            };
            this.dialog = dialog;
            this.timer = scroll;
        }

        /** After the caller showed the dialog: the countdown starts, and {@code dismissed} runs when it closes. */
        void started(Runnable dismissed) {
            dialog.setOnDismissListener(d -> {
                timer.removeCallbacks(tick);
                if (dismissed != null) dismissed.run();
            });
            tick.run();
        }
    }

    /**
     * Done (or Back once it works): the rider has seen the key. Only now is it recorded as shown, on disk (commit()):
     * a process death or a new activity before this shows the key again. A failed write leaves it to show again
     * next time this page is drawn, never sooner.
     */
    private void dismissKeyPrompt(AlertDialog dialog, String profileId) {
        keyPromptDismissed = true;
        prefs.edit().putString(MadeKeyPrompt.SHOWN, profileId).commit();
        dialog.dismiss();
        // A Go to Home that waited for this popup finishes now (home()).
        if (!closed && homeFor != null && homeFor.equals(prefs.getString(KEY_GENERATED, ""))) finish(false);
    }

    /**
     * Home's half of a slow bind (MadeKeyPrompt.HOME_OWED): the popup setup left it ({@link MadeKeyPrompt#OWED}), once
     * the service is bound and the popup is due (MadeKeyPrompt.dueOnHome); a record that can never come due goes. Done
     * (or Back once it works) removes the record on disk (commit()) before it closes, so a new activity or a process
     * death before that shows it again, and a failed write leaves it for next time. Null when there's nothing to show;
     * otherwise the caller shows {@code prompt.dialog}, then calls {@code prompt.started}.
     */
    static KeyPrompt owedKeyPrompt(ScreenHost host) {
        ScooterService service = host.service();
        if (service == null) return null;
        Context c = host.activity();
        SharedPreferences app;
        String owed;
        try { app = madeKeys(c); owed = app.getString(MadeKeyPrompt.OWED, null); } catch (RuntimeException unreadable) { return null; }
        if (owed == null) return null;
        ScooterProfiles.Profile p = find(service.profiles, owed);
        boolean made = p != null && madeKeyRecord(c, p.id) != null;
        if (MadeKeyPrompt.owedStale(p != null, made)) {
            try { app.edit().remove(MadeKeyPrompt.OWED).commit(); } catch (RuntimeException ignored) { }
            return null;
        }
        if (!MadeKeyPrompt.dueOnHome(owed, p.id, made, p.identity, p.mac)) return null;
        AlertDialog[] live = {null};
        KeyPrompt prompt = new KeyPrompt(host, p.id, p.identity, () -> live[0], dialog -> {
            try { app.edit().remove(MadeKeyPrompt.OWED).commit(); } catch (RuntimeException ignored) { }
            dialog.dismiss();
        });
        live[0] = prompt.dialog;
        return prompt;
    }

    /** A backup holding this key reached its file on this phone (KeyBackups), the record Forget's guard reads. */
    private static boolean keyBackupSaved(Context context, String profileId, String identity) {
        try { return KeyBackups.savedAt(madeKeys(context).getAll(), profileId, identity) > 0; }
        catch (RuntimeException unreadable) { return false; }
    }

    /**
     * The made key in big monospace digits, a space between bytes: on one row when it fits at a large size, else on
     * two rows of three bytes, shrinking only as far as a size still easy to copy from. Never broken inside a byte, and
     * always left to right. TalkBack reads it a character at a time, byte by byte. A plain TextView (the census keys
     * views by class), fitted from its own width whenever that changes; text is set only when the choice differs.
     */
    private static TextView keyDigits(Ui ui, String identity) {
        String oneRow = MadeKeyPrompt.oneRow(identity), twoRows = MadeKeyPrompt.twoRows(identity), row = MadeKeyPrompt.firstRow(identity);
        TextView digits = ui.text(oneRow, 34, true);
        digits.setTypeface(Typeface.create(Typeface.MONOSPACE, Typeface.BOLD));
        digits.setGravity(Gravity.CENTER); digits.setLineSpacing(ui.dp(6), 1);
        digits.setLayoutDirection(View.LAYOUT_DIRECTION_LTR); digits.setTextDirection(View.TEXT_DIRECTION_LTR);
        digits.setContentDescription(T.onboardingKeySpoken(MadeKeyPrompt.spoken(identity)));
        digits.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> {
            float room = r - l - v.getPaddingLeft() - v.getPaddingRight();
            if (room <= 0) return;
            float largest = ui.sp(34), oneRowFloor = ui.sp(24), floor = ui.sp(20);
            Paint measure = new Paint(digits.getPaint());
            measure.setTextSize(largest);
            float one = measure.measureText(oneRow), two = measure.measureText(row);
            String text; float size;
            if (one <= room) { text = oneRow; size = largest; }
            else if (largest * room / one >= oneRowFloor) { text = oneRow; size = largest * room / one; }
            else { text = twoRows; size = Math.max(floor, Math.min(largest, largest * room / two)); }
            // Text width doesn't scale exactly with size: step down until the widest row really fits.
            measure.setTextSize((float) Math.floor(size));
            String widest = text.equals(oneRow) ? oneRow : row;
            while (measure.getTextSize() > floor && measure.measureText(widest) > room)
                measure.setTextSize(measure.getTextSize() - 1);
            float fitted = measure.getTextSize();
            if (text.contentEquals(digits.getText()) && digits.getTextSize() == fitted) return;
            // After this layout pass, so the new size is measured again rather than dropped mid-layout.
            digits.post(() -> {
                if (!text.contentEquals(digits.getText())) digits.setText(text);
                if (digits.getTextSize() != fitted) digits.setTextSize(TypedValue.COMPLEX_UNIT_PX, fitted);
            });
        });
        return digits;
    }

    /** "Write down your owner key" while it is up (keyPrompt()), and what keeps its buttons current; null otherwise. */
    private AlertDialog keyPrompt;
    private Runnable keyPromptUpdate;
    /** The rider dismissed it on this screen: it never comes back here, even if its record failed to save. */
    private boolean keyPromptDismissed;

    // ---------------------------------------------------------------- troubleshooting sheet

    private void troubleshooting() {
        if (sheet != null) return;
        FrameLayout overlay = new FrameLayout(host.activity());
        View scrim = new View(host.activity());
        scrim.setBackgroundColor(Ui.withAlpha(Color.BLACK, ui.dark ? 150 : 110));
        scrim.setOnClickListener(v -> closeSheet());
        scrim.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        overlay.addView(scrim, new FrameLayout.LayoutParams(-1, -1));
        LinearLayout panel = new LinearLayout(host.activity()) {
            @Override protected void onMeasure(int widthSpec, int heightSpec) {
                int width = MeasureSpec.getSize(widthSpec), max = ui.dp(MAX_WIDTH_DP);
                if (MeasureSpec.getMode(widthSpec) != MeasureSpec.UNSPECIFIED && width > max)
                    widthSpec = MeasureSpec.makeMeasureSpec(max, MeasureSpec.EXACTLY);
                super.onMeasure(widthSpec, heightSpec);
            }
        };
        panel.setOrientation(LinearLayout.VERTICAL);
        panel.setClickable(true);
        GradientDrawable fill = new GradientDrawable(); fill.setColor(ui.surface);
        float r = ui.dp(26); fill.setCornerRadii(new float[] {r, r, r, r, 0, 0, 0, 0});
        fill.setStroke(ui.dp(1), ui.raised);
        panel.setBackground(fill);
        panel.setPadding(ui.dp(16), ui.dp(10), ui.dp(16), ui.dp(16));
        View grab = new View(host.activity()); grab.setBackground(ui.shape(ui.outline, 2, 0));
        LinearLayout.LayoutParams grp = new LinearLayout.LayoutParams(ui.dp(36), ui.dp(4)); grp.gravity = Gravity.CENTER_HORIZONTAL;
        panel.addView(grab, grp);
        LinearLayout top = row(); top.setGravity(Gravity.CENTER_VERTICAL); top.setPadding(0, ui.dp(8), 0, ui.dp(8));
        TextView heading = ui.text(T.onboardingCaptureFailed(), 21, true);
        if (Build.VERSION.SDK_INT >= 28) heading.setAccessibilityHeading(true);
        top.addView(heading, new LinearLayout.LayoutParams(0, -2, 1));
        FrameLayout close = new FrameLayout(host.activity());
        close.setBackground(new RippleDrawable(ColorStateList.valueOf(Ui.withAlpha(ui.accent, 40)), oval(ui.raised), null));
        close.addView(ui.icon("close", 18, ui.text), new FrameLayout.LayoutParams(ui.dp(18), ui.dp(18), Gravity.CENTER));
        close.setContentDescription(T.commonClose()); close.setFocusable(true); close.setClickable(true);
        close.setOnClickListener(v -> closeSheet());
        top.addView(close, new LinearLayout.LayoutParams(ui.dp(48), ui.dp(48)));
        panel.addView(top);
        LinearLayout group = column();
        group.setBackground(ui.shape(ui.raised, 18, 0));
        group.setPadding(ui.dp(14), ui.dp(2), ui.dp(14), ui.dp(2));
        String[][] fixes = {
                {"screen", T.onboardingFixNotListed(), T.onboardingFixNotListedDetail()},
                {"scooter", T.onboardingFixNavee(), T.onboardingFixNaveeDetail()},
                {"clock", T.onboardingFixTimeout(), T.onboardingFixTimeoutDetail()},
                {"file", T.onboardingFixExists(), T.onboardingFixExistsDetail()}};
        for (int i = 0; i < fixes.length; i++) {
            if (i > 0) { View line = new View(host.activity()); line.setBackgroundColor(ui.outline); group.addView(line, new LinearLayout.LayoutParams(-1, ui.dp(1))); }
            LinearLayout item = row(); item.setGravity(Gravity.CENTER_VERTICAL); item.setPadding(0, ui.dp(12), 0, ui.dp(12));
            FrameLayout square = new FrameLayout(host.activity());
            square.setBackground(ui.shape(ui.surface, 11, 0));
            View glyph = fixes[i][0].equals("file") ? new DocIcon(ui.accent) : ui.icon(fixes[i][0], 20, ui.accent);
            square.addView(glyph, new FrameLayout.LayoutParams(ui.dp(20), ui.dp(20), Gravity.CENTER));
            item.addView(square, new LinearLayout.LayoutParams(ui.dp(40), ui.dp(40)));
            LinearLayout words = column();
            words.addView(ui.text(fixes[i][1], 15, false));
            TextView detail = ui.caption(fixes[i][2]); detail.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f * ui.textScale);
            detail.setPadding(0, ui.dp(3), 0, 0); words.addView(detail);
            LinearLayout.LayoutParams wp = new LinearLayout.LayoutParams(0, -2, 1); wp.leftMargin = ui.dp(14);
            item.addView(words, wp);
            item.setFocusable(true); item.setContentDescription(T.onboardingHeadingDetail(fixes[i][1], fixes[i][2]));
            group.addView(item);
        }
        ScrollView scroll = new ScrollView(host.activity());
        scroll.addView(group, new ScrollView.LayoutParams(-1, -2));
        LinearLayout.LayoutParams sp = new LinearLayout.LayoutParams(-1, -2, 1);
        panel.addView(scroll, sp);
        TextView again = ui.secondaryButton(T.commonTryAgain(), this::closeSheet);
        again.setMinHeight(ui.dp(54));
        LinearLayout.LayoutParams ap = new LinearLayout.LayoutParams(-1, -2); ap.topMargin = ui.dp(12);
        panel.addView(again, ap);
        FrameLayout.LayoutParams pp = new FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
        pp.topMargin = ui.dp(64);
        overlay.addView(panel, pp);
        if (body != null) body.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        if (Build.VERSION.SDK_INT >= 28) overlay.setAccessibilityPaneTitle(T.onboardingCaptureFailed());
        root.addView(overlay, new FrameLayout.LayoutParams(-1, -1));
        sheet = overlay;
        heading.post(() -> heading.performAccessibilityAction(AccessibilityNodeInfo.ACTION_ACCESSIBILITY_FOCUS, null));
    }

    private void closeSheet() {
        if (sheet == null) return;
        root.removeView(sheet); sheet = null;
        if (body != null) body.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_AUTO);
        if (title != null) title.performAccessibilityAction(AccessibilityNodeInfo.ACTION_ACCESSIBILITY_FOCUS, null);
    }

    // ---------------------------------------------------------------- pieces

    private LinearLayout column() {
        LinearLayout layout = new LinearLayout(host.activity());
        layout.setOrientation(LinearLayout.VERTICAL);
        return layout;
    }

    private LinearLayout row() {
        LinearLayout layout = new LinearLayout(host.activity());
        layout.setOrientation(LinearLayout.HORIZONTAL);
        return layout;
    }

    private GradientDrawable oval(int color) {
        GradientDrawable d = new GradientDrawable(); d.setShape(GradientDrawable.OVAL); d.setColor(color); return d;
    }

    private static int blend(int base, int over, float amount) {
        float a = Math.max(0, Math.min(1, amount));
        int r = Math.round(Color.red(base) * (1 - a) + Color.red(over) * a);
        int g = Math.round(Color.green(base) * (1 - a) + Color.green(over) * a);
        int b = Math.round(Color.blue(base) * (1 - a) + Color.blue(over) * a);
        return Color.rgb(r, g, b);
    }

    /**
     * Selectable path card: red outline and a filled radio ring when chosen. An optional status chip
     * (e.g. Recommended) sits above the title; a disabled card is dimmed and explains itself on tap.
     */
    private View option(String icon, String heading, String detail, String chip, boolean on, boolean disabled, Runnable action) {
        LinearLayout card = row(); card.setGravity(Gravity.CENTER_VERTICAL);
        card.setPadding(ui.dp(14), ui.dp(14), ui.dp(14), ui.dp(14));
        card.setMinimumHeight(ui.dp(76));
        GradientDrawable fill = new GradientDrawable();
        fill.setCornerRadius(ui.dp(20));
        fill.setColor(on ? blend(ui.surface, ui.accent, ui.dark ? 0.09f : 0.06f) : ui.surface);
        fill.setStroke(ui.dp(1.5f), on ? ui.accent : ui.surface);
        card.setBackground(new RippleDrawable(ColorStateList.valueOf(Ui.withAlpha(ui.accent, 30)), fill, null));
        FrameLayout square = new FrameLayout(host.activity());
        square.setBackground(ui.shape(ui.dark ? ui.bg : ui.raised, 13, 0));
        square.addView(ui.icon(icon, 22, ui.accent), new FrameLayout.LayoutParams(ui.dp(22), ui.dp(22), Gravity.CENTER));
        card.addView(square, new LinearLayout.LayoutParams(ui.dp(46), ui.dp(46)));
        LinearLayout words = column();
        TextView name = ui.text(heading, 16, true);
        if (chip == null) words.addView(name);
        else {
            TextView tag = ui.text(chip, 11.5f, false);
            tag.setTypeface(ui.semibold()); tag.setTextColor(ui.accent);
            tag.setBackground(ui.shape(Ui.withAlpha(ui.accent, ui.dark ? 40 : 30), 100, 0));
            tag.setPadding(ui.dp(9), ui.dp(3), ui.dp(9), ui.dp(3));
            // Keep the full title readable beside the icon at narrow widths and larger text.
            LinearLayout.LayoutParams tp = new LinearLayout.LayoutParams(-2, -2); tp.bottomMargin = ui.dp(6);
            words.addView(tag, tp);words.addView(name);
        }
        if (detail != null) {
            TextView sub = ui.caption(detail); sub.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f * ui.textScale);
            sub.setPadding(0, ui.dp(4), 0, 0); words.addView(sub);
        }
        LinearLayout.LayoutParams wp = new LinearLayout.LayoutParams(0, -2, 1);
        wp.leftMargin = ui.dp(14); wp.rightMargin = ui.dp(10);
        card.addView(words, wp);
        card.addView(new Radio(on), new LinearLayout.LayoutParams(ui.dp(22), ui.dp(22)));
        if (disabled) {
            // Still focusable and tappable so it can say why; dimmed so it reads as unavailable.
            square.setAlpha(.45f); words.setAlpha(.45f);
            card.getChildAt(card.getChildCount() - 1).setAlpha(.45f);
        }
        card.setFocusable(true); card.setClickable(true);
        card.setContentDescription(chip == null
                ? detail == null ? disabled ? T.onboardingOptionSpokenUnavailable(heading) : T.onboardingOptionSpoken(heading)
                        : disabled ? T.onboardingOptionSpokenDetailUnavailable(heading, detail) : T.onboardingOptionSpokenDetail(heading, detail)
                : detail == null ? disabled ? T.onboardingOptionSpokenChipUnavailable(heading, chip) : T.onboardingOptionSpokenChip(heading, chip)
                        : disabled ? T.onboardingOptionSpokenChipDetailUnavailable(heading, chip, detail) : T.onboardingOptionSpokenChipDetail(heading, chip, detail));
        card.setAccessibilityDelegate(new View.AccessibilityDelegate() {
            @Override public void onInitializeAccessibilityNodeInfo(View host, AccessibilityNodeInfo info) {
                super.onInitializeAccessibilityNodeInfo(host, info);
                info.setClassName("android.widget.RadioButton"); info.setCheckable(true); info.setChecked(on);
            }
        });
        card.setOnClickListener(v -> action.run());
        return card;
    }

    /** Tickable reminder row; its state is kept with the setup progress. */
    private View tick(String key, String heading, String detail) {
        LinearLayout card = row(); card.setGravity(Gravity.CENTER_VERTICAL);
        card.setPadding(ui.dp(14), ui.dp(14), ui.dp(14), ui.dp(14));
        card.setMinimumHeight(ui.dp(64));
        card.setBackground(new RippleDrawable(ColorStateList.valueOf(Ui.withAlpha(ui.accent, 30)),
                ui.shape(ui.surface, 18, 0), null));
        Box box = new Box();
        LinearLayout.LayoutParams bp = new LinearLayout.LayoutParams(ui.dp(24), ui.dp(24));
        card.addView(box, bp);
        LinearLayout words = column();
        TextView name = ui.text(heading, 15.5f, false);
        words.addView(name);
        if (detail != null) {
            TextView sub = ui.caption(detail); sub.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f * ui.textScale);
            sub.setPadding(0, ui.dp(3), 0, 0); words.addView(sub);
        }
        LinearLayout.LayoutParams wp = new LinearLayout.LayoutParams(0, -2, 1); wp.leftMargin = ui.dp(14);
        card.addView(words, wp);
        Runnable style = () -> {
            boolean on = prefs.getBoolean(KEY_TICK + key, false);
            box.on = on; box.invalidate();
            name.setTextColor(on ? ui.muted : ui.text);
            if (Build.VERSION.SDK_INT >= 30) card.setStateDescription(on ? T.onboardingTickChecked() : T.onboardingTickNotChecked());
        };
        card.setFocusable(true); card.setClickable(true);
        card.setContentDescription(detail == null ? heading : T.onboardingHeadingDetail(heading, detail));
        card.setAccessibilityDelegate(new View.AccessibilityDelegate() {
            @Override public void onInitializeAccessibilityNodeInfo(View host, AccessibilityNodeInfo info) {
                super.onInitializeAccessibilityNodeInfo(host, info);
                info.setClassName("android.widget.CheckBox"); info.setCheckable(true);
                info.setChecked(prefs.getBoolean(KEY_TICK + key, false));
            }
        });
        card.setOnClickListener(v -> {
            prefs.edit().putBoolean(KEY_TICK + key, !prefs.getBoolean(KEY_TICK + key, false)).apply();
            style.run();
            if (tickChanged != null) tickChanged.run();
        });
        style.run();
        LinearLayout.LayoutParams cp = new LinearLayout.LayoutParams(-1, -2); cp.bottomMargin = ui.dp(10);
        card.setLayoutParams(cp);
        return card;
    }

    private View numbered(int n, String heading, String detail) {
        LinearLayout item = row(); item.setGravity(Gravity.TOP);
        TextView number = ui.text(Integer.toString(n), 13.5f, true);
        number.setGravity(Gravity.CENTER); number.setBackground(oval(ui.raised));
        number.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        item.addView(number, new LinearLayout.LayoutParams(ui.dp(30), ui.dp(30)));
        LinearLayout words = column();
        words.setPadding(0, ui.dp(4), 0, 0);
        TextView name = ui.text("", 15.5f, false); name.setText(rich(heading));
        words.addView(name);
        // Breadcrumbs (Settings › About phone) in a right-to-left catalog language read right to left even
        // when they start with a Latin word. Only the text's own language decides: English (and any
        // left-to-right language) keeps the default first-strong direction on every phone, including a
        // Hebrew or Arabic system language and Force RTL.
        boolean rtlText = catalogRtl();
        if (rtlText) name.setTextDirection(View.TEXT_DIRECTION_RTL);
        if (detail != null) {
            TextView sub = ui.text("", 13, false); sub.setText(rich(detail)); sub.setTextColor(ui.muted);
            sub.setPadding(0, ui.dp(3), 0, 0); words.addView(sub);
            if (rtlText) sub.setTextDirection(View.TEXT_DIRECTION_RTL);
        }
        LinearLayout.LayoutParams wp = new LinearLayout.LayoutParams(0, -2, 1); wp.leftMargin = ui.dp(14);
        item.addView(words, wp);
        item.setFocusable(true);
        item.setContentDescription(T.onboardingNumberedSpoken(n, heading.replace("**", "").replace("`", ""),
                (detail == null ? "" : T.onboardingNumberedDetail(detail.replace("**", "")))));
        LinearLayout.LayoutParams ip = new LinearLayout.LayoutParams(-1, -2); ip.topMargin = ui.dp(16);
        item.setLayoutParams(ip);
        return item;
    }

    /** True when the resolved catalog language is a right-to-left one (l10n/lang rtl column). */
    private static boolean catalogRtl() {
        int i = AppLanguages.indexOf(AppLanguages.resolve(T.language()));
        return i >= 0 && AppLanguages.rtl(i);
    }

    private LinearLayout fileCard(String heading, String detail, boolean ok) {
        LinearLayout card = row(); card.setGravity(Gravity.CENTER_VERTICAL);
        card.setPadding(ui.dp(14), ui.dp(14), ui.dp(16), ui.dp(14));
        card.setBackground(ui.shape(ui.surface, 18, 0));
        FrameLayout icon = new FrameLayout(host.activity());
        icon.setBackground(ui.shape(ui.raised, 10, 0));
        icon.addView(new DocIcon(ui.text), new FrameLayout.LayoutParams(ui.dp(22), ui.dp(22), Gravity.CENTER));
        card.addView(icon, new LinearLayout.LayoutParams(ui.dp(44), ui.dp(50)));
        LinearLayout words = column();
        words.addView(ui.text(heading, 15.5f, true));
        if (detail != null) {
            TextView sub = ui.caption(detail); sub.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f * ui.textScale);
            sub.setPadding(0, ui.dp(3), 0, 0); words.addView(sub);
        }
        LinearLayout.LayoutParams wp = new LinearLayout.LayoutParams(0, -2, 1); wp.leftMargin = ui.dp(14);
        card.addView(words, wp);
        if (ok) card.addView(ui.icon("check", 22, ui.ok), new LinearLayout.LayoutParams(ui.dp(22), ui.dp(22)));
        card.setFocusable(true);
        card.setContentDescription(detail == null ? heading : T.onboardingHeadingDetail(heading, detail));
        return card;
    }

    private EditText nameInput(String value) {
        TextView label = ui.text(T.onboardingNameLabel(), 12.5f, false);
        label.setTextColor(ui.muted);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2); lp.topMargin = ui.dp(20);
        content.addView(label, lp);
        EditText edit = new EditText(host.activity());
        edit.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_WORDS);
        edit.setImeOptions(EditorInfo.IME_ACTION_DONE);
        edit.setFilters(new InputFilter[] {new InputFilter.LengthFilter(60)});
        edit.setSingleLine(true);
        edit.setText(value == null ? "" : value);
        edit.setTextColor(ui.text); edit.setHintTextColor(ui.muted); edit.setHint(T.onboardingNameHint());
        edit.setTextSize(TypedValue.COMPLEX_UNIT_SP, 16 * ui.textScale); edit.setTypeface(ui.regular());
        edit.setPadding(ui.dp(16), ui.dp(14), ui.dp(16), ui.dp(14));
        edit.setMinHeight(ui.dp(54));
        edit.setBackground(ui.shape(ui.dark ? ui.bg : ui.surface, 14, ui.outline));
        edit.setContentDescription(T.onboardingNameLabel());
        LinearLayout.LayoutParams ep = new LinearLayout.LayoutParams(-1, -2); ep.topMargin = ui.dp(8);
        content.addView(edit, ep);
        return edit;
    }

    private LinearLayout mockPanel(Ui system) {
        LinearLayout panel = column();
        panel.setBackground(ui.shape(system.bg, 20, ui.dark ? 0 : ui.outline));
        panel.setClipToOutline(true);
        panel.setFocusable(true);
        panel.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        return panel;
    }

    private TextView mockText(Ui system, String text, float sp, boolean bold, int color) {
        TextView view = new TextView(host.activity());
        view.setText(text); view.setTextColor(color);
        view.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp * ui.textScale);
        view.setTypeface(Typeface.create("sans-serif" + (bold ? "-medium" : ""), Typeface.NORMAL));
        view.setLineSpacing(ui.dp(2), 1);
        view.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        return view;
    }

    private View mockSetting(Ui system, String name, String value, boolean highlighted) {
        FrameLayout item = new FrameLayout(host.activity());
        item.setPadding(ui.dp(18), ui.dp(12), ui.dp(16), ui.dp(12));
        if (highlighted) item.setBackgroundColor(system.raised);
        LinearLayout words = column();
        words.addView(mockText(system, name, 15.5f, false, system.text));
        TextView sub = mockText(system, value == null || value.isEmpty() ? "—" : value, 13, false, system.muted);
        sub.setMaxLines(1); sub.setEllipsize(android.text.TextUtils.TruncateAt.END);
        sub.setPadding(0, ui.dp(3), highlighted ? ui.dp(80) : 0, 0);
        words.addView(sub);
        item.addView(words, new FrameLayout.LayoutParams(-1, -2));
        if (highlighted) {
            TextView tap = new TextView(host.activity());
            tap.setText("×7"); tap.setTextColor(ui.onAccent); tap.setTypeface(ui.bold());
            tap.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14 * ui.textScale); tap.setGravity(Gravity.CENTER);
            GradientDrawable pill = new GradientDrawable(); pill.setColor(ui.accent); pill.setCornerRadius(ui.dp(100));
            pill.setStroke(ui.dp(5), Ui.withAlpha(ui.accent, 70));
            tap.setBackground(pill);
            tap.setPadding(ui.dp(14), ui.dp(5), ui.dp(14), ui.dp(5));
            tap.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            item.addView(tap, new FrameLayout.LayoutParams(-2, -2, Gravity.END | Gravity.CENTER_VERTICAL));
        }
        item.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        return item;
    }

    private CharSequence rich(String source) {
        SpannableStringBuilder out = new SpannableStringBuilder();
        int i = 0;
        while (i < source.length()) {
            if (source.startsWith("**", i)) {
                int end = source.indexOf("**", i + 2);
                if (end > 0) {
                    int start = out.length(); out.append(source, i + 2, end);
                    out.setSpan(new FontSpan(ui.semibold(), 0), start, out.length(), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
                    i = end + 2; continue;
                }
            }
            if (source.charAt(i) == '`') {
                int end = source.indexOf('`', i + 1);
                if (end > 0) {
                    int start = out.length(); out.append('\u00A0').append(source, i + 1, end).append('\u00A0');
                    out.setSpan(new FontSpan(Typeface.MONOSPACE, 0.9f), start, out.length(), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
                    out.setSpan(new BackgroundColorSpan(ui.raised), start, out.length(), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
                    i = end + 1; continue;
                }
            }
            out.append(source.charAt(i)); i++;
        }
        return out;
    }

    private void info(String heading, String message) {
        show(new AlertDialog.Builder(host.activity()).setTitle(heading).setMessage(message)
                .setPositiveButton(T.commonOk(), null).create());
    }

    private void show(AlertDialog dialog) {
        if (closed) return;
        dialogs.add(dialog);
        dialog.setOnDismissListener(d -> dialogs.remove(dialog));
        if (dialog.getWindow() != null) dialog.getWindow().setBackgroundDrawable(ui.shape(ui.surface, 22, ui.outline));
        Motion.present(dialog, Motion.DIALOG);
        dialog.show();
        if (dialog.getButton(AlertDialog.BUTTON_POSITIVE) != null) dialog.getButton(AlertDialog.BUTTON_POSITIVE).setTextColor(ui.accent);
        if (dialog.getButton(AlertDialog.BUTTON_NEGATIVE) != null) dialog.getButton(AlertDialog.BUTTON_NEGATIVE).setTextColor(ui.muted);
    }

    private void openSettings(Intent intent) {
        try { host.activity().startActivity(intent); }
        catch (RuntimeException unavailable) {
            try { host.activity().startActivity(new Intent(Settings.ACTION_SETTINGS)); }
            catch (RuntimeException none) { host.toast(T.onboardingOpenSettingsApp()); }
        }
    }

    private void hideKeyboard() {
        View focus = host.activity().getCurrentFocus();
        android.view.inputmethod.InputMethodManager input =
                host.activity().getSystemService(android.view.inputmethod.InputMethodManager.class);
        if (focus != null && input != null) input.hideSoftInputFromWindow(focus.getWindowToken(), 0);
    }

    private static boolean motionEnabled() {
        return Build.VERSION.SDK_INT < 26 || ValueAnimator.areAnimatorsEnabled();
    }

    private static final class FontSpan extends MetricAffectingSpan {
        private final Typeface face; private final float scale;
        FontSpan(Typeface face, float scale) { this.face = face; this.scale = scale; }
        @Override public void updateDrawState(TextPaint paint) { apply(paint); }
        @Override public void updateMeasureState(TextPaint paint) { apply(paint); }
        private void apply(TextPaint paint) { paint.setTypeface(face); if (scale > 0) paint.setTextSize(paint.getTextSize() * scale); }
    }

    // ---------------------------------------------------------------- custom views

    /** Seven segments; the current one is half filled. */
    private final class Progress extends View {
        private final int current; private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        Progress(int current) {
            super(host.activity()); this.current = current;
            setContentDescription(current > 0 ? T.onboardingProgressStep(current) : T.onboardingProgressChoose());
        }
        @Override protected void onDraw(Canvas canvas) {
            float gap = ui.dp(4), h = ui.dp(5), w = (getWidth() - gap * 6) / 7f, top = (getHeight() - h) / 2f;
            boolean rtl = getLayoutDirection() == View.LAYOUT_DIRECTION_RTL;
            for (int k = 1; k <= 7; k++) {
                float left = rtl ? getWidth() - k * w - (k - 1) * gap : (k - 1) * (w + gap);
                RectF bar = new RectF(left, top, left + w, top + h);
                paint.setColor(k < current ? ui.accent : ui.raised);
                canvas.drawRoundRect(bar, h / 2, h / 2, paint);
                if (k == current) {
                    canvas.save();
                    float half = w / 2;
                    canvas.clipRect(rtl ? bar.right - half : bar.left, bar.top, rtl ? bar.right : bar.left + half, bar.bottom);
                    paint.setColor(ui.accent); canvas.drawRoundRect(bar, h / 2, h / 2, paint);
                    canvas.restore();
                }
            }
        }
    }

    /**
     * Step list (about 40%) and the step side by side, 20dp apart; on a vertical hinge the gap covers
     * the hinge instead, so nothing sits under the fold.
     */
    private final class Panes extends LinearLayout {
        private final View side, gutter, detail;
        Panes(View side, View detail) {
            super(host.activity()); setOrientation(HORIZONTAL); setBaselineAligned(false);
            this.side = side; this.detail = detail; gutter = new View(host.activity());
            addView(side, new LinearLayout.LayoutParams(0, -1)); addView(gutter, new LinearLayout.LayoutParams(ui.dp(20), -1)); addView(detail, new LinearLayout.LayoutParams(0, -1));
        }
        // The hinge test needs this view's position in the window, which is known only once attached.
        @Override protected void onAttachedToWindow() { super.onAttachedToWindow(); post(this::requestLayout); }
        @Override protected void onMeasure(int widthSpec, int heightSpec) {
            int size = Math.max(0, MeasureSpec.getSize(widthSpec) - getPaddingLeft() - getPaddingRight());
            int gap = ui.dp(20), first = Math.round((size - gap) * .4f);
            android.graphics.Rect hinge = verticalHinge();
            if (hinge != null && isAttachedToWindow()) {
                int relative = hinge.left - Ui.layoutLeftInWindow(this) - getPaddingLeft(), hingeGap = Math.max(ui.dp(20), hinge.width() + ui.dp(16));
                int proposed = relative - ui.dp(8);
                if (proposed >= ui.dp(200) && size - proposed - hingeGap >= ui.dp(260)) { first = proposed; gap = hingeGap; }
            }
            ((LinearLayout.LayoutParams) side.getLayoutParams()).width = Math.max(0, first);
            ((LinearLayout.LayoutParams) gutter.getLayoutParams()).width = gap;
            ((LinearLayout.LayoutParams) detail.getLayoutParams()).width = Math.max(0, size - first - gap);
            super.onMeasure(widthSpec, heightSpec);
        }
    }
    /**
     * The activity's fold bounds (window coordinates) when a vertical hinge splits the screen, else null.
     * Read the same way RidesScreen reads them; there is no public accessor.
     */
    private android.graphics.Rect verticalHinge() {
        try {
            java.lang.reflect.Field field = host.activity().getClass().getDeclaredField("fold"); field.setAccessible(true);
            Object fold = field.get(host.activity());
            android.graphics.Rect hinge = fold instanceof FoldMonitor && ((FoldMonitor) fold).isSeparating() ? ((FoldMonitor) fold).hinge : null;
            return hinge != null && hinge.height() > hinge.width() && hinge.left > 0 && hinge.height() > 0 ? hinge : null;
        } catch (ReflectiveOperationException | RuntimeException unavailable) { return null; }
    }

    /** Scooter photo over a soft red floor glow; the done screen adds a green check badge. */
    private final class Hero extends View {
        private final boolean badge; private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        private Bitmap shown;
        Hero(boolean badge) {
            super(host.activity()); this.badge = badge;
            if (photo == null) {
                try {
                    BitmapFactory.Options options = new BitmapFactory.Options(); options.inSampleSize = 2;
                    photo = BitmapFactory.decodeResource(host.activity().getResources(), R.drawable.ut5max, options);
                } catch (RuntimeException | OutOfMemoryError ignored) { photo = null; }
            }
            // The welcome screens use the UT5 MAX as a generic picture; "connected" shows the scooter that connected.
            ScooterService service = badge ? host.service() : null;
            ScooterProfiles.Profile active = service == null ? null : service.profiles.active();
            DeviceDescriptor model = active == null ? null : service.modelDescriptor(active);
            Bitmap own = model == null || ModelRegistry.ut5Max(model) ? null : ScooterPhotos.get(host.activity().getResources(), model, 2);
            shown = own != null ? own : photo;
            setContentDescription(own != null ? T.onboardingHeroModelConnected(ModelRegistry.modelName(model))
                    : badge ? T.onboardingHeroConnected() : T.onboardingHero());
            setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        }
        @Override protected void onDraw(Canvas canvas) {
            float w = getWidth(), h = getHeight(), cx = w / 2f;
            float glowW = Math.min(w * 0.36f, ui.dp(150)), glowY = h - ui.dp(30);
            canvas.save();
            canvas.scale(1f, 0.28f, cx, glowY);
            paint.setShader(new RadialGradient(cx, glowY, glowW,
                    new int[] {Ui.withAlpha(ui.accent, ui.dark ? 150 : 95), Ui.withAlpha(ui.accent, 0)}, null, Shader.TileMode.CLAMP));
            canvas.drawCircle(cx, glowY, glowW, paint);
            paint.setShader(null);
            canvas.restore();
            float imageRight = cx + ui.dp(60), imageTop = ui.dp(8);
            if (shown != null && shown.getHeight() > 0) {
                float height = h - ui.dp(12), width = height * shown.getWidth() / shown.getHeight();
                if (width > w) { width = w; height = width * shown.getHeight() / shown.getWidth(); }
                RectF target = new RectF(cx - width / 2, h - ui.dp(4) - height, cx + width / 2, h - ui.dp(4));
                canvas.drawBitmap(shown, null, target, paint);
                imageRight = target.right; imageTop = target.top;
            }
            if (badge) {
                float r = ui.dp(24), bx = Math.min(w - r - ui.dp(8), imageRight - r * 0.6f), by = imageTop + r + ui.dp(18);
                paint.setStyle(Paint.Style.FILL);
                paint.setColor(ui.bg); canvas.drawCircle(bx, by, r + ui.dp(6), paint);
                paint.setColor(ui.ok); canvas.drawCircle(bx, by, r, paint);
                paint.setStyle(Paint.Style.STROKE); paint.setStrokeWidth(ui.dp(3.2f));
                paint.setStrokeCap(Paint.Cap.ROUND); paint.setStrokeJoin(Paint.Join.ROUND);
                paint.setColor(ui.dark ? ui.bg : ui.onAccent);
                Path check = new Path();
                check.moveTo(bx - r * 0.38f, by + r * 0.02f); check.lineTo(bx - r * 0.1f, by + r * 0.3f); check.lineTo(bx + r * 0.4f, by - r * 0.26f);
                canvas.drawPath(check, paint);
                paint.setStyle(Paint.Style.FILL);
            }
        }
    }

    private final class Radio extends View {
        private final boolean on; private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        Radio(boolean on) { super(host.activity()); this.on = on; setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO); }
        @Override protected void onDraw(Canvas canvas) {
            float r = Math.min(getWidth(), getHeight()) / 2f, stroke = on ? ui.dp(6) : ui.dp(2);
            paint.setStyle(Paint.Style.STROKE); paint.setStrokeWidth(stroke);
            paint.setColor(on ? ui.accent : ui.outline);
            canvas.drawCircle(getWidth() / 2f, getHeight() / 2f, r - stroke / 2, paint);
        }
    }

    private final class Box extends View {
        boolean on; private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        Box() { super(host.activity()); setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO); }
        @Override protected void onDraw(Canvas canvas) {
            float s = Math.min(getWidth(), getHeight()), stroke = ui.dp(2);
            RectF rect = new RectF(stroke / 2, stroke / 2, s - stroke / 2, s - stroke / 2);
            if (on) {
                paint.setStyle(Paint.Style.FILL); paint.setColor(ui.accent);
                canvas.drawRoundRect(rect, ui.dp(7), ui.dp(7), paint);
                paint.setStyle(Paint.Style.STROKE); paint.setStrokeWidth(ui.dp(2.6f)); paint.setColor(ui.onAccent);
                paint.setStrokeCap(Paint.Cap.ROUND); paint.setStrokeJoin(Paint.Join.ROUND);
                Path check = new Path();
                check.moveTo(s * 0.27f, s * 0.52f); check.lineTo(s * 0.43f, s * 0.68f); check.lineTo(s * 0.74f, s * 0.35f);
                canvas.drawPath(check, paint);
            } else {
                paint.setStyle(Paint.Style.STROKE); paint.setStrokeWidth(stroke); paint.setColor(ui.outline);
                canvas.drawRoundRect(rect, ui.dp(7), ui.dp(7), paint);
            }
        }
    }

    /** Empty checkbox inside the mock system prompt: Always allow stays unticked. */
    private final class MockCheck extends View {
        private final int color; private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        MockCheck(int color) { super(host.activity()); this.color = color; setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO); }
        @Override protected void onDraw(Canvas canvas) {
            float s = Math.min(getWidth(), getHeight()), stroke = ui.dp(2);
            paint.setStyle(Paint.Style.STROKE); paint.setStrokeWidth(stroke); paint.setColor(color);
            canvas.drawRoundRect(new RectF(stroke / 2, stroke / 2, s - stroke / 2, s - stroke / 2), ui.dp(4), ui.dp(4), paint);
        }
    }

    /** Document glyph for the owner file card. */
    /** The ways page's warning: a rounded triangle with an exclamation mark, in the note's ink. */
    private final class WarnIcon extends View {
        private final int color; private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        WarnIcon(int color) { super(host.activity()); this.color = color; setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO); }
        @Override protected void onDraw(Canvas canvas) {
            float s = Math.min(getWidth(), getHeight()) / 24f;
            paint.setColor(color); paint.setStyle(Paint.Style.STROKE); paint.setStrokeWidth(2 * s);
            paint.setStrokeCap(Paint.Cap.ROUND); paint.setStrokeJoin(Paint.Join.ROUND);
            Path p = new Path();
            p.moveTo(12 * s, 4 * s); p.lineTo(2.8f * s, 19.5f * s); p.lineTo(21.2f * s, 19.5f * s); p.close();
            p.moveTo(12 * s, 10 * s); p.lineTo(12 * s, 14.5f * s);
            canvas.drawPath(p, paint);
            paint.setStyle(Paint.Style.FILL); canvas.drawCircle(12 * s, 17.3f * s, 1.1f * s, paint);
        }
    }

    private final class DocIcon extends View {
        private final int color; private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        DocIcon(int color) { super(host.activity()); this.color = color; setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO); }
        @Override protected void onDraw(Canvas canvas) {
            float s = Math.min(getWidth(), getHeight()) / 24f;
            canvas.save(); canvas.scale(s, s);
            paint.setStyle(Paint.Style.STROKE); paint.setStrokeWidth(1.8f); paint.setColor(color);
            paint.setStrokeCap(Paint.Cap.ROUND); paint.setStrokeJoin(Paint.Join.ROUND);
            Path p = new Path();
            p.moveTo(6, 3); p.lineTo(14, 3); p.lineTo(19, 8); p.lineTo(19, 21); p.lineTo(6, 21); p.close();
            p.moveTo(14, 3); p.lineTo(14, 8); p.lineTo(19, 8);
            p.moveTo(9, 13); p.lineTo(16, 13); p.moveTo(9, 17); p.lineTo(14, 17);
            canvas.drawPath(p, paint);
            canvas.restore();
        }
    }

    /** Checklist indicator: grey ring, red spinner, or green check. */
    private final class StateDot extends View {
        static final int WAITING = 0, ACTIVE = 1, DONE = 2;
        private int mode = WAITING; private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        StateDot() { super(host.activity()); setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO); }
        void setMode(int value) { if (value != mode) { mode = value; invalidate(); } }
        @Override protected void onDraw(Canvas canvas) {
            float s = Math.min(getWidth(), getHeight()), c = s / 2f, stroke = ui.dp(2.2f);
            paint.setStyle(Paint.Style.STROKE); paint.setStrokeCap(Paint.Cap.ROUND); paint.setStrokeJoin(Paint.Join.ROUND);
            if (mode == DONE) {
                paint.setStrokeWidth(ui.dp(2.8f)); paint.setColor(ui.ok);
                Path check = new Path();
                check.moveTo(s * 0.16f, s * 0.52f); check.lineTo(s * 0.4f, s * 0.75f); check.lineTo(s * 0.86f, s * 0.27f);
                canvas.drawPath(check, paint);
                return;
            }
            RectF ring = new RectF(stroke + ui.dp(1), stroke + ui.dp(1), s - stroke - ui.dp(1), s - stroke - ui.dp(1));
            paint.setStrokeWidth(stroke); paint.setColor(mode == ACTIVE ? ui.raised : ui.outline);
            canvas.drawOval(ring, paint);
            if (mode == ACTIVE) {
                boolean moving = EndlessMotion.allowed(motionEnabled());
                float angle = moving ? (android.os.SystemClock.uptimeMillis() % 1000L) * 0.36f : 0f;
                paint.setColor(ui.accent);
                canvas.drawArc(ring, angle - 90, 100, false, paint);
                if (moving) postInvalidateOnAnimation();
            }
        }
    }

    /** Six two-character boxes mirroring the identity field laid invisibly over them. */
    private final class HexBoxes extends View {
        private String value = ""; private boolean error;
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG), letters = new Paint(Paint.ANTI_ALIAS_FLAG);
        HexBoxes() {
            super(host.activity()); setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            letters.setTypeface(Typeface.MONOSPACE); letters.setTextAlign(Paint.Align.CENTER);
        }
        void set(String text, boolean invalid) { value = text == null ? "" : text; error = invalid; invalidate(); }
        @Override protected void onDraw(Canvas canvas) {
            float gap = ui.dp(7), inset = ui.dp(3), w = (getWidth() - gap * 5 - inset * 2) / 6f, h = getHeight() - inset * 2;
            boolean focused = identityField != null && identityField.hasFocus();
            int cursor = focused && value.length() < 12 && !error ? value.length() / 2 : -1;
            boolean rtl = getLayoutDirection() == View.LAYOUT_DIRECTION_RTL;
            letters.setTextSize(ui.sp(17)); letters.setColor(ui.text);
            Paint.FontMetrics m = letters.getFontMetrics();
            for (int i = 0; i < 6; i++) {
                int slot = rtl ? 5 - i : i;
                float left = inset + slot * (w + gap);
                RectF box = new RectF(left, inset, left + w, inset + h);
                paint.setStyle(Paint.Style.FILL); paint.setColor(ui.surface);
                canvas.drawRoundRect(box, ui.dp(13), ui.dp(13), paint);
                paint.setStyle(Paint.Style.STROKE);
                if (i == cursor) {
                    paint.setStrokeWidth(ui.dp(3)); paint.setColor(Ui.withAlpha(ui.accent, 70));
                    RectF glow = new RectF(box); glow.inset(-ui.dp(1.5f), -ui.dp(1.5f));
                    canvas.drawRoundRect(glow, ui.dp(14), ui.dp(14), paint);
                    paint.setStrokeWidth(ui.dp(2)); paint.setColor(ui.accent);
                } else {
                    paint.setStrokeWidth(ui.dp(1)); paint.setColor(error ? ui.danger : ui.outline);
                }
                canvas.drawRoundRect(box, ui.dp(13), ui.dp(13), paint);
                int start = i * 2;
                if (start < value.length()) {
                    String pair = value.substring(start, Math.min(value.length(), start + 2));
                    canvas.drawText(pair, box.centerX(), box.centerY() - (m.ascent + m.descent) / 2, letters);
                }
            }
        }
    }
}
