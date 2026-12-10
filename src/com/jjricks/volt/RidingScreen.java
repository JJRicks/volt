package com.jjricks.volt;

import android.animation.ValueAnimator;
import android.app.AlertDialog;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.SystemClock;
import android.text.TextUtils;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.text.DecimalFormatSymbols;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/**
 * Riding mode (riding-mode plan PRs 2 and 3, with the owner's answers): a full-screen view for a
 * phone on the handlebars, in one of three designed frames. Focus (the default, Q10) shows speed huge
 * at the top, then Range at this pace, battery with its segments, and a bottom row of trip, ride time
 * and battery temperature. Halo puts the speed inside a speedometer ring, with range, two tiles, a
 * strip and a row of chips. Trace puts a live chart of the last minute of speed and power under the
 * speed. Every frame has the tall power bar on the left, and sideways or on a wide screen each puts
 * its parts side by side.
 *
 * Riding it only reads. The owner reversed Q12 A and Q16 on Nov 8: while the scooter is stopped riding
 * mode also shows two 56 dp controls, Lock and Record, which are Home's own: MainActivity's LockControl
 * through its LockTapQueue, and RideRecordingControl. They share the tune button's gate
 * (RidingFrames.StoppedGate, kept in the session): shown while the live speed is under 1 mph,
 * stationary flag or not (with no live speed, only while the scooter says it's stationary), or
 * with no scooter connected (owner, Nov 9), and hidden once a
 * connected scooter's speed has stayed at 1 mph or more for 2 s (owner, Nov 19), so a wheel turning
 * slightly never pulls Lock from under a finger. A lock tap made while the scooter isn't completely
 * stopped waits for the stop (RidingFrames.still) for up to 5 s, then goes back with a notice; it
 * goes back at once when the controls hide or the connection drops. Record acts at once.
 * Disconnected, Lock shows the last known state and takes no tap, and Record only stops a recording.
 * Nothing else here sends a scooter
 * command, changes a setting or starts a recording, and there is still no lock state in the readings
 * or the layout spots. Moving, the only control that acts on the scooter or the app is back, top
 * bar, 56 dp; the moon and the brightness slider stay live but change only this screen's look. The
 * gauge area always ignores taps, so a bump or a glove changes nothing.
 */
final class RidingScreen implements AppScreen {
    /** Label size before the cap; labels grow with the text size up to RidingFocus.labelCap, numbers stay fixed. */
    private static final float LABEL_SP = 15, TOUCH_DP = 56;
    /** The most of Trace's top row its chip column may take beside the big number. */
    private static final float CHIP_COLUMN_SHARE = .45f;
    /** The space between two chips, dp. */
    private static final int CHIP_GAP_DP = 8;
    /** Between Focus's big number (with the line under it) and its chips' rows. */
    private static final int ROWS_GAP_DP = 4;
    /** Focus's chips on the unit line: the space after the unit, and the least space between the number and the chips. */
    private static final int UNIT_LINE_GAP_DP = 16, UNIT_LINE_CLEAR_DP = 6;
    private final float labelCap;
    private final ScreenHost host;
    private final Ui ui;
    private final ScooterService service;
    private final SharedPreferences preferences;
    private final RidingSession session;
    private final RidingConfig config;
    private final RidingLayout layout;
    private final String frameId;
    private final boolean side, large;
    private final Runnable leave;
    private final FrameLayout view;
    private final LinearLayout frame;
    private final View dot;
    private final LinearLayout statusPill;
    /** What the status pill shows now: the connection, or a ride recording (owner, Nov 6); null before the first refresh. */
    private RecordingPill.Look pillLook;
    /** The recording dot's gentle pulse, running only while the pill says RECORDING and animations are on. */
    private ValueAnimator pulse;
    /** A phone-width window: the warning chip shows its short rung so the status pill keeps room. */
    private final boolean narrow;
    /** A wide screen (the Fold's inner screen, a tablet): Focus's chips may sit on its unit line (RidingChipPlace). */
    private final boolean wideChips;
    private final TextView status, warning, speedLast, wattsCaption;
    /** The layout picker's disc: shown only while stopped (owner Q17 A). */
    private final FrameLayout picker;
    /** Lock and Record over the power readout while stopped (owner, Nov 8); the lock is null on a host without one. */
    private final View stoppedLock;
    private final FrameLayout recordDisc;
    private final LinearLayout stoppedControls;
    private RidingStoppedMotion stoppedMotion;
    /** Home's record and stop marks on the disc. */
    private final RecordGlyph recordGlyph;
    /** Whether the record disc is live now; null before the first refresh. */
    private Boolean recordLive;
    /** The frame's big number; every frame has one. Focus's range, battery and bottom cells are made with it. */
    private Cell big, highlight, battery;
    private final List<Cell> bottom = new ArrayList<>();
    private final List<Cell> cells = new ArrayList<>();
    private final List<Chip> chips = new ArrayList<>();
    /** Halo's ring and Trace's chart; null in the frames without them. */
    private Ring ring;
    private TraceView trace;
    private final PowerBar bar;
    private final NumberView watts;
    private final LinearLayout power;
    /** Labels, units and dividers: the static chrome RidingBurnIn dims on a long ride. */
    private final List<View> chrome = new ArrayList<>();
    /** The fastest speed this screen has seen, km/h: the ring and chart scales only grow while it's open. */
    private double fastestKmh;
    private long powerSampleMs = -1;
    private boolean closed;
    /** The tune menu, owned here so a rebuild or real speed can close it. */
    private final RidingFrames.PickerSheet sheetState = new RidingFrames.PickerSheet();
    /** Volt is in sight (started, not stopped), for the "?" rings: cueLifecycle keeps it. */
    private boolean cuesInSight;
    /** Range at this pace's still-learning sheet (RangeLearning), apart from the tune menu: a rebuild never reopens it. */
    private AlertDialog learningSheet;
    /** The rings behind every "?" on Range at this pace (RangeLearning.rings), one animator for them all. */
    private ValueAnimator learningPulse;
    /** The "?"s on screen, for the rings' frames. */
    private final List<LearningCue> cues = new ArrayList<>();
    private AlertDialog sheet;
    /** The menu changed the layout or a display setting: the screen is rebuilt with it once the menu closes. */
    private boolean applyAfterMenu;
    /** The tune disc's motion as it appears and goes (owner, Nov 6). */
    private RidingDiscMotion disc;
    /** Brightness and the rotation lock while riding mode is open (its slider sits below). */
    private final RidingDisplay display;
    /** Night vision: the red layer on this screen and the moon at the top bar's end. */
    private final RidingNight night;
    /** The media volume slider, shown while the volume buttons are Ignored (RidingVolumeKeys). */
    private final RidingVolumeSlider volume;
    /** The one-time "Is your phone mount pressing a volume button?" question, while it shows. */
    private AlertDialog volumeSheet;
    /** The look RidingVolumeKeys.HOLD_MS after a volume button went down, for a press that sends no repeats. */
    private final Runnable volumeHoldCheck = this::volumeHoldDue;
    /** A battery alert that fires while riding: a banner over the top bar or just under it, never a dialog (RidingAlertBanner). */
    private final RidingAlertBanner alertBanner;
    /** The tune menu's clock seconds switch, as it was when this screen was built (a change rebuilds it). */
    private final boolean clockSeconds;
    /** Redraws the Clock readings each second while seconds show (RidingClockSeconds); idle otherwise. */
    private final RidingClockSeconds.Tick clockTick;
    private final android.os.Handler clockHandler = new android.os.Handler(android.os.Looper.getMainLooper());
    /**
     * Faster live readings: the page refreshes about once a second (MainActivity's body pulse), slower than the extra reads,
     * so while they run this looks every FAST_LOOK_MS and refreshes as soon as a newer faster speed is there. It looks only
     * with Volt in front and while the latest faster speed is fresh (RidingValues.watchFastSpeed); a pause stops it.
     */
    private static final long FAST_LOOK_MS = 100;
    private long fastShownMs = -1, fastPowerShownMs = -1;
    private boolean fastLooking;
    private final Runnable fastLook = this::lookAtFastSpeed;
    private void lookAtFastSpeed() {
        fastLooking = false;
        if (closed || service == null) return;
        // The faster power (FastPowerReads) lands between the faster speeds: a newer one of either refreshes.
        long at = service.ble.fastSpeedMs(), powerAt = service.ble.fastPowerMs();
        if (at < 0 && powerAt < 0) return;
        if (at != fastShownMs || powerAt != fastPowerShownMs) refresh();
        else if (RidingValues.watchFastSpeed(host.resumed(), Math.max(at, powerAt), SystemClock.elapsedRealtime())) lookForFastSpeed();
    }
    private void stopFastLook() { clockHandler.removeCallbacks(fastLook); fastLooking = false; }
    private void lookForFastSpeed() {
        if (fastLooking || closed) return;
        fastLooking = true;
        clockHandler.postDelayed(fastLook, FAST_LOOK_MS);
    }
    /** The stopped controls' pending hide, due (lookAgainAt): the host's redraw refreshes this screen and the lock queue. */
    private final Runnable hideCheck = this::hideDue;
    private final Runnable clockRun = this::tickClock;
    /** Pauses and resumes the tick with the activity; registered only while seconds show. */
    private final android.app.Application.ActivityLifecycleCallbacks clockLifecycle;
    /** Stops the "?" rings when Volt leaves the screen and starts them again on return if still owed (round 1, F09). */
    private final android.app.Application.ActivityLifecycleCallbacks cueLifecycle;

    RidingScreen(ScreenHost host, RidingSession session, Runnable leave) {
        this.host = host;
        this.session = session;
        this.leave = leave;
        ui = RidingNight.palette(host, session);
        service = host.service();
        Context context = host.activity();
        preferences = context.getSharedPreferences("app_settings", Context.MODE_PRIVATE);
        config = new RidingConfig(preferences, session.profileId);
        layout = config.layout();
        frameId = layout.frame();
        clockSeconds = RidingClockSeconds.on(preferences.getAll().get(RidingClockSeconds.KEY));
        large = RidingFocus.largeText(ui.textScale * context.getResources().getConfiguration().fontScale);
        android.content.res.Configuration configuration = context.getResources().getConfiguration();
        side = RidingFocus.sideBySide(configuration.screenWidthDp, configuration.screenHeightDp, large);
        labelCap = RidingFocus.labelCap(side, configuration.screenHeightDp);
        boolean shortWindow = side && configuration.screenHeightDp < RidingFocus.SHORT_HEIGHT_DP;

        view = new FrameLayout(context);
        view.setBackgroundColor(ui.bg);
        view.setContentDescription(T.ridingScreenDescription());
        int drift = ui.dp(RidingBurnIn.AMPLITUDE_DP);
        frame = new LinearLayout(context);
        frame.setOrientation(LinearLayout.VERTICAL);
        frame.setPadding(ui.dp(side ? 20 : 16) + drift, ui.dp(8) + drift, ui.dp(side ? 20 : 16) + drift, ui.dp(12) + drift);
        view.addView(frame, new FrameLayout.LayoutParams(-1, -1));

        if (service != null && service.simulating()) {
            // The data is synthetic: say so here too, as Home's banner does.
            TextView banner = ui.text(T.mainSimulationBanner(), 12, true);
            banner.setTextColor(ui.onAccent);
            banner.setGravity(Gravity.CENTER);
            banner.setPadding(ui.dp(12), ui.dp(4), ui.dp(12), ui.dp(4));
            banner.setBackground(ui.shape(ui.accent, 10, 0));
            LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(-1, -2);
            p.bottomMargin = ui.dp(6);
            frame.addView(banner, p);
        }

        // Top bar: the back disc, the status pill and, while stopped, the layout picker: the only things that take taps.
        LinearLayout top = new LinearLayout(context);
        top.setOrientation(LinearLayout.HORIZONTAL);
        top.setGravity(Gravity.CENTER_VERTICAL);
        FrameLayout back = new FrameLayout(context);
        back.setBackground(disc());
        back.setClickable(true);
        back.setFocusable(true);
        back.setContentDescription(T.ridingBack());
        back.setOnClickListener(v -> { if (!closed) leave.run(); });
        back.addView(ui.icon("back", 26, ui.text), new FrameLayout.LayoutParams(ui.dp(26), ui.dp(26), Gravity.CENTER));
        top.addView(back, new LinearLayout.LayoutParams(ui.dp(TOUCH_DP), ui.dp(TOUCH_DP)));
        narrow = configuration.screenWidthDp < 600;
        wideChips = RidingChipPlace.wide(configuration.smallestScreenWidthDp);
        LinearLayout pill = statusPill = new LinearLayout(context);
        pill.setOrientation(LinearLayout.HORIZONTAL);
        pill.setGravity(Gravity.CENTER);
        pill.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        pill.setPadding(ui.dp(18), 0, ui.dp(18), 0);
        pill.setBackground(ui.shape(cardColor(), TOUCH_DP / 2, 0));
        dot = new View(context);
        LinearLayout.LayoutParams dotSize = new LinearLayout.LayoutParams(ui.dp(10), ui.dp(10));
        dotSize.setMarginEnd(ui.dp(10));
        pill.addView(dot, dotSize);
        status = ui.text("", labelSp(17), true);
        status.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        ui.fitStatusLine(status);
        pill.addView(status, new LinearLayout.LayoutParams(0, -2, 1));
        status.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams pillSize = new LinearLayout.LayoutParams(0, ui.dp(TOUCH_DP), 1);
        pillSize.setMarginStart(ui.dp(12));
        top.addView(topControl(layout.content(RidingLayout.FOCUS, "top"), pill), pillSize);
        warning = ui.text("", labelSp(15), true);
        warning.setTextColor(ui.onAccent);
        warning.setGravity(Gravity.CENTER);
        warning.setPadding(ui.dp(16), 0, ui.dp(16), 0);
        warning.setBackground(ui.shape(ui.accent, TOUCH_DP / 2, 0));
        ui.fitStatusLine(warning);
        warning.setVisibility(View.GONE);
        LinearLayout.LayoutParams warningSize = new LinearLayout.LayoutParams(-2, ui.dp(TOUCH_DP));
        warningSize.setMarginStart(ui.dp(10));
        top.addView(warning, warningSize);
        picker = new FrameLayout(context);
        picker.setBackground(disc());
        picker.setClickable(true);
        picker.setFocusable(true);
        picker.setContentDescription(T.ridingLayoutChoose());
        picker.setOnClickListener(v -> { if (disc != null && disc.takesTaps()) edit(); });
        picker.addView(ui.icon("tune", 24, ui.text), new FrameLayout.LayoutParams(ui.dp(24), ui.dp(24), Gravity.CENTER));
        picker.setVisibility(View.GONE);
        LinearLayout.LayoutParams pickerSize = new LinearLayout.LayoutParams(ui.dp(TOUCH_DP), ui.dp(TOUCH_DP));
        pickerSize.setMarginStart(ui.dp(10));
        top.addView(picker, pickerSize);
        disc = new RidingDiscMotion(picker);
        LinearLayout.LayoutParams topSize = new LinearLayout.LayoutParams(-1, -2);
        topSize.bottomMargin = ui.dp(side ? 10 : 14);
        alertBanner = new RidingAlertBanner(context, ui, service, labelSp(15), this::covered);
        frame.addView(alertBanner.over(top, back, warning), topSize);

        // The cells.
        // The unit sits under the speed, except in a short side-by-side window, where it goes beside so the number keeps its height.
        big = new Cell(layout.content(RidingLayout.FOCUS, "big"), 200, !(side && configuration.screenHeightDp < RidingFocus.SHORT_HEIGHT_DP));
        speedLast = ui.text("", labelSp(LABEL_SP), false);
        speedLast.setTextColor(ui.dim);
        speedLast.setMaxLines(1);
        speedLast.setVisibility(View.INVISIBLE);
        big.addView(speedLast, new LinearLayout.LayoutParams(-1, -2));
        highlight = new Cell(layout.content(RidingLayout.FOCUS, "highlight"), 84, false);
        highlight.grows(big);
        // Focus's cells; Halo and Trace build their own in place of these.
        battery = new Cell(layout.content(RidingLayout.FOCUS, RidingFocus.BATTERY_ROW), 84, false);
        for (String spot : RidingFocus.bottomRow(large)) {
            Cell tile = new Cell(layout.content(RidingLayout.FOCUS, spot), 60, false);
            tile.fitGauge(RidingFocus.gaugeFor(spot));
            bottom.add(tile);
        }
        big.fitGauge(RidingFocus.gaugeFor("big"));
        highlight.fitGauge(RidingFocus.gaugeFor("highlight"));
        battery.fitGauge(RidingFocus.gaugeFor(RidingFocus.BATTERY_ROW));
        watts = new NumberView(64, false);
        wattsCaption = ui.text("", labelSp(LABEL_SP), false);
        wattsCaption.setTextColor(ui.muted);
        wattsCaption.setMaxLines(1);
        wattsCaption.setEllipsize(TextUtils.TruncateAt.END);
        // The number draws itself and the caption may be cut to a rung, so neither speaks: the column holds one
        // description with the watts and the caption's whole meaning (showPower).
        wattsCaption.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        chrome.add(wattsCaption);
        power = column();
        power.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        power.setFocusable(true);
        power.addView(watts, new LinearLayout.LayoutParams(-1, 0, 1));
        power.addView(wattsCaption, new LinearLayout.LayoutParams(-1, -2));
        bar = new PowerBar();
        stoppedLock = host.ridingLock(() -> controlsShown(SystemClock.elapsedRealtime()), this::still);
        recordDisc = new FrameLayout(context);
        recordDisc.setFocusable(true);
        recordDisc.setOnClickListener(v -> { if (stoppedMotion.takesTaps()) recordTap(); });
        recordGlyph = new RecordGlyph();
        recordDisc.addView(recordGlyph, new FrameLayout.LayoutParams(ui.dp(24), ui.dp(24), Gravity.CENTER));
        stoppedControls = new StoppedControls();
        stoppedMotion = new RidingStoppedMotion(stoppedControls, power, stoppedLock, recordDisc);

        LinearLayout body = row();
        if (layout.on(RidingLayout.POWER_BAR)) body.addView(bar, new LinearLayout.LayoutParams(ui.dp(side ? 40 : 44), -1));
        View content;
        if (RidingLayout.HALO.equals(frameId)) content = halo(shortWindow);
        else if (RidingLayout.TRACE.equals(frameId)) content = trace(shortWindow);
        else content = focus(shortWindow);
        LinearLayout.LayoutParams contentSize = new LinearLayout.LayoutParams(0, -1, 1);
        if (layout.on(RidingLayout.POWER_BAR)) contentSize.setMarginStart(ui.dp(16));
        body.addView(content, contentSize);
        frame.addView(body, new LinearLayout.LayoutParams(-1, 0, 1));
        display = new RidingDisplay(host.activity(), ui, preferences, host.resumed());
        volume = new RidingVolumeSlider(host.activity(), ui, labelSp(LABEL_SP), volumeIgnored());
        // Brightness's sun takes a label slot as wide as the volume row's, so the two tracks line up.
        display.labelSlot(volume::labelSlot);
        // Ignored volume buttons bring the volume slider: beside brightness's on a window wide enough for both tracks,
        // else in its own row above.
        int paddingDp = 2 * ((side ? 20 : 16) + Math.round(RidingBurnIn.AMPLITUDE_DP));
        if (RidingVolumeKeys.beside(configuration.screenWidthDp, paddingDp, volume.shown(), display.controls().getVisibility() == View.VISIBLE)) {
            LinearLayout sliders = row();
            sliders.addView(volume.view(), new LinearLayout.LayoutParams(0, -1, 1));
            LinearLayout.LayoutParams brightnessSize = new LinearLayout.LayoutParams(0, -1, 1);
            brightnessSize.setMarginStart(ui.dp(24));
            sliders.addView(display.controls(), brightnessSize);
            frame.addView(sliders, RidingDisplay.slot(ui));
        } else {
            frame.addView(volume.view(), RidingDisplay.slot(ui));
            frame.addView(display.controls(), RidingDisplay.slot(ui));
        }
        night = new RidingNight(host, ui, session, view, display);
        top.addView(night.button(), RidingNight.slot(ui));
        // The big watt number sits on the bar's zero line, so the eye always finds it in the same place.
        body.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> bar.post(this::alignZero));
        clockTick = new RidingClockSeconds.Tick(clockSeconds, clockShown(), host.resumed(), new RidingClockSeconds.Timer() {
            @Override public void post(long delayMs) { clockHandler.postDelayed(clockRun, delayMs); }
            @Override public void cancel() { clockHandler.removeCallbacks(clockRun); }
        });
        clockLifecycle = clockSeconds && clockShown() ? clockLifecycle() : null;
        if (clockLifecycle != null) host.activity().getApplication().registerActivityLifecycleCallbacks(clockLifecycle);
        // Always registered: a "?" can appear on any refresh (the learned answer lands after the screen is built).
        cueLifecycle = cueLifecycle();
        host.activity().getApplication().registerActivityLifecycleCallbacks(cueLifecycle);
        // A press still held through a fold or rotation: the look the closed screen cancelled is due here now (F04).
        armVolumeHold();
        refresh();
    }

    /**
     * The "?" rings follow Volt in and out of sight (RangeLearning.rings reads cuesInSight): a stop stops the animator at
     * once; a start looks again once onStart has finished, so rings still owed start again without waiting for the next
     * refresh. A pause alone keeps them: Volt beside another app in split screen is paused on Android 9 and earlier while
     * still in sight (council 2.0.8 P3); Android 10 and later keep both apps resumed.
     */
    private android.app.Application.ActivityLifecycleCallbacks cueLifecycle() {
        android.app.Activity activity = host.activity();
        // Built while Volt shows (the usual case) or while it's paused in sight (a fold or theme change in split screen);
        // built during onCreate, before the window is shown, the start that follows turns it on.
        View decor = activity.getWindow().getDecorView();
        cuesInSight = host.resumed() || decor.isAttachedToWindow() && decor.getWindowVisibility() == View.VISIBLE;
        Runnable look = () -> { if (!closed) showCues(controlsShown(SystemClock.elapsedRealtime())); };
        return new android.app.Application.ActivityLifecycleCallbacks() {
            @Override public void onActivityStarted(android.app.Activity a) { if (a == activity) { cuesInSight = true; clockHandler.post(look); } }
            @Override public void onActivityStopped(android.app.Activity a) { if (a == activity) { cuesInSight = false; clockHandler.removeCallbacks(look); look.run(); } }
            @Override public void onActivityResumed(android.app.Activity a) { }
            @Override public void onActivityPaused(android.app.Activity a) { }
            @Override public void onActivityCreated(android.app.Activity a, android.os.Bundle saved) { }
            @Override public void onActivitySaveInstanceState(android.app.Activity a, android.os.Bundle out) { }
            @Override public void onActivityDestroyed(android.app.Activity a) { }
        };
    }

    /** Whether the frame as built shows a Clock reading: a cell, or a chip (chips are built only while they're on). */
    private boolean clockShown() {
        for (Cell cell : cells) if (RidingLayout.CLOCK.equals(cell.content)) return true;
        for (Chip chip : chips) if (RidingLayout.CLOCK.equals(chip.content)) return true;
        return false;
    }

    /** The activity's pause stops the tick at once; its resume starts it again (a refresh would too, within a second). */
    private android.app.Application.ActivityLifecycleCallbacks clockLifecycle() {
        android.app.Activity activity = host.activity();
        return new android.app.Application.ActivityLifecycleCallbacks() {
            @Override public void onActivityResumed(android.app.Activity a) { if (a == activity) clockTick.resumed(true, System.currentTimeMillis()); }
            @Override public void onActivityPaused(android.app.Activity a) { if (a == activity) { clockTick.resumed(false, 0); stopFastLook(); } }
            @Override public void onActivityCreated(android.app.Activity a, android.os.Bundle saved) { }
            @Override public void onActivityStarted(android.app.Activity a) { }
            @Override public void onActivityStopped(android.app.Activity a) { }
            @Override public void onActivitySaveInstanceState(android.app.Activity a, android.os.Bundle out) { }
            @Override public void onActivityDestroyed(android.app.Activity a) { }
        };
    }

    /**
     * Just after each second turns: only the Clock readings redraw, from the wall clock read now. The rest of
     * the screen (burn-in drift, chrome dimming, gauges) keeps to its own refresh.
     */
    private void tickClock() {
        if (!clockTick.fired(System.currentTimeMillis())) return;
        long now = SystemClock.elapsedRealtime();
        String units = units();
        for (Cell cell : cells) if (RidingLayout.CLOCK.equals(cell.content)) cell.show(now, units);
        for (Chip chip : chips) if (RidingLayout.CLOCK.equals(chip.content)) chip.show(now, units);
    }

    // The frames. Each returns the area right of the power bar.

    /** Focus: speed huge at the top, then range, battery with its segments, the bottom row and the power readout. */
    private View focus(boolean shortWindow) {
        cells.add(big);
        cells.add(highlight);
        cells.add(battery);
        cells.addAll(bottom);
        LinearLayout bottomRow = row();
        for (int i = 0; i < bottom.size(); i++) {
            LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(0, -1, 1);
            if (i > 0) p.setMarginStart(ui.dp(14));
            bottomRow.addView(bottom.get(i), p);
        }
        if (side) {
            // Speed and the power readout share the left column, so each reading on the right keeps a large number.
            LinearLayout out = row();
            LinearLayout speed = column();
            speed.addView(focusHead(), new LinearLayout.LayoutParams(-1, 0, 2.3f));
            divider(speed);
            speed.addView(stoppedOver(power, false), new LinearLayout.LayoutParams(-1, 0, 1f));
            out.addView(speed, new LinearLayout.LayoutParams(0, -1, 1.1f));
            LinearLayout readings = column();
            readings.addView(highlight, new LinearLayout.LayoutParams(-1, 0, 1.1f));
            divider(readings);
            readings.addView(battery, new LinearLayout.LayoutParams(-1, 0, 1f));
            divider(readings);
            readings.addView(bottomRow, new LinearLayout.LayoutParams(-1, 0, 1f));
            LinearLayout.LayoutParams readingsSize = new LinearLayout.LayoutParams(0, -1, 1);
            readingsSize.setMarginStart(ui.dp(24));
            out.addView(readings, readingsSize);
            return out;
        }
        LinearLayout readings = column();
        readings.addView(focusHead(), new LinearLayout.LayoutParams(-1, 0, 3.4f));
        divider(readings);
        readings.addView(highlight, new LinearLayout.LayoutParams(-1, 0, 1.5f));
        divider(readings);
        readings.addView(battery, new LinearLayout.LayoutParams(-1, 0, 1.35f));
        divider(readings);
        readings.addView(bottomRow, new LinearLayout.LayoutParams(-1, 0, 1.25f));
        divider(readings);
        readings.addView(stoppedOver(power, false), new LinearLayout.LayoutParams(-1, 0, 1.3f));
        return readings;
    }

    /**
     * Focus's big number, with the chips the rider picked under it (ChipsHead; the owner, Nov 14). With every one None, as
     * by default, it's the big number alone, as it always was.
     */
    private View focusHead() {
        List<String> spots = filled(RidingFrames.FOCUS_CHIPS);
        if (spots.isEmpty()) return big;
        ChipRows rows = new ChipRows();
        for (String spot : spots) rows.addView(chip(spot), new ViewGroup.LayoutParams(-2, -2));
        return new ChipsHead(rows);
    }

    /**
     * Focus's big number with its chips (RidingChipPlace).
     *
     * In rows (a phone; a wide screen whose unit line can't take every chip): the number keeps its full width over the
     * chips' rows, which sit at the bottom of the speed row, just above the row under it. The rows take their height from
     * the speed row, at most half of it, so the number draws only as much smaller as that height forces.
     *
     * On the unit line (a wide screen, when every chip picked fits there): the number keeps its full size and the whole
     * spot, and the chips sit in one row at the right edge of the line its unit draws on ("mph" under the speed), in the
     * room the unit leaves there (RidingUnitLine). Where that row goes and how much room it has come from the number's
     * largest size in its spot and the widest unit its reading shows, never the value on show.
     *
     * Which of the two is chosen once per layout (RidingChipPlace.Latch), so the chips never jump between them while riding.
     *
     * A row of weights can measure this head at other widths first (the Fold sideways measures it at four widths before
     * its own), and a measure at a size seen before is answered from the view's cache without running onMeasure, leaving
     * the children as the last pass measured them. So the head fits its children again at the size it's laid out at
     * whenever that isn't the size it last fitted, and measures the number and the rows afresh every time: what's drawn
     * and what's chosen are always worked out for the room they're drawn in.
     */
    private final class ChipsHead extends ViewGroup {
        private final ChipRows rows;
        private final RidingChipPlace.Latch latch = new RidingChipPlace.Latch();
        private int numberHeight;
        /** The unit-line row's top, px, or -1 with the chips in rows. */
        private int lineTop = -1;
        /** The size the children were last fitted to. */
        private int fitWidth = -1, fitHeight = -1;
        ChipsHead(ChipRows rows) {
            super(host.activity());
            this.rows = rows;
            addView(big, new LayoutParams(-1, -1));
            addView(rows, new LayoutParams(-1, -2));
        }
        @Override protected void onMeasure(int widthSpec, int heightSpec) {
            int width = MeasureSpec.getSize(widthSpec), height = MeasureSpec.getSize(heightSpec);
            fit(width, height);
            setMeasuredDimension(width, height);
        }
        /** Chooses the unit line or rows for this size and measures the number and the chips for it. */
        private void fit(int width, int height) {
            fitWidth = width;
            fitHeight = height;
            // The rows keep the split of their last onMeasure for their layout, and the number's measure is read below (its
            // width sets the unit line's room): never let the cache answer either with what a pass at another size left.
            rows.forceLayout();
            RidingUnitLine.Place place = null;
            boolean onLine = false;
            if (wideChips) {
                // The number at its full size, as it would draw with the chips on its unit line.
                big.forceLayout();
                big.measure(MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(height, MeasureSpec.EXACTLY));
                place = unitLinePlace();
                final RidingUnitLine.Place at = place;
                onLine = place != null && latch.choose(width, height, units(), () -> RidingChipPlace.onUnitLine(true,
                        big.number.unitBelow, true, at.room, rows.oneRow(at.room)));
            }
            if (onLine) {
                numberHeight = height;
                rows.hug = true;
                rows.measure(MeasureSpec.makeMeasureSpec(place.room, MeasureSpec.EXACTLY),
                        MeasureSpec.makeMeasureSpec(rows.chipHeight(), MeasureSpec.AT_MOST));
                lineTop = big.numberTop() + place.top;
            } else {
                rows.hug = false;
                lineTop = -1;
                rows.measure(MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(height / 2, MeasureSpec.AT_MOST));
                int taken = rows.getMeasuredHeight() == 0 ? 0 : rows.getMeasuredHeight() + ui.dp(ROWS_GAP_DP);
                numberHeight = Math.max(0, height - taken);
                big.forceLayout();
                big.measure(MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(numberHeight, MeasureSpec.EXACTLY));
            }
        }
        /**
         * Where the unit-line row would go with the number measured at its full size, or null where there's no unit line:
         * the unit beside the number (a short sideways window), a reading without a unit, or no room right of the unit.
         */
        private RidingUnitLine.Place unitLinePlace() {
            if (!big.number.unitBelow) return null;
            float[] m = big.number.unitLine(widest(big.content, units()));
            if (m[4] == 0) return null;
            RidingUnitLine.Place place = RidingUnitLine.place(m[0], m[1], m[2], m[3], big.number.maxPx,
                    big.number.getMeasuredWidth(), big.number.getMeasuredHeight(), ui.dp(2), ui.dp(4), rows.chipHeight(),
                    ui.dp(UNIT_LINE_GAP_DP), ui.dp(UNIT_LINE_CLEAR_DP));
            return place.room > 0 ? place : null;
        }
        @Override protected void onLayout(boolean changed, int l, int t, int r, int b) {
            int width = r - l, height = b - t;
            if (width != fitWidth || height != fitHeight) fit(width, height);
            big.layout(0, 0, width, numberHeight);
            if (lineTop >= 0) rows.layout(width - rows.getMeasuredWidth(), lineTop, width, lineTop + rows.getMeasuredHeight());
            else rows.layout(0, height - rows.getMeasuredHeight(), width, height);
        }
    }

    /**
     * Halo: speed inside a 270° ring with this ride's max, Range at this pace under it, trip and
     * battery tiles, a strip of two small readings, the power readout and a row of chips (drive mode,
     * battery temperature, clock). Sideways the ring takes the middle and the readings the right.
     */
    private View halo(boolean shortWindow) {
        detach(speedLast);
        big = cell(layout.content("big"), 150, true);
        big.hideLabel();
        big.number.centered = true;
        ring = new Ring(layout.content("ring"), big, speedLast);
        Cell range = cell(layout.content("highlight"), !side ? 76 : shortWindow ? 64 : 96, false);
        range.grows(big);
        if (side) range.card();
        range.fitGauge(RidingFocus.Gauge.BAR_BELOW);
        LinearLayout tiles = tiles(!side ? 56 : shortWindow ? 52 : 84, false);
        // The two tiles under the ring show their names one way: both names, or both icons. The range above them is
        // full width and decides alone (RidingNameGroup): its name, which says which range it is, stays while it fits.
        NameGroup under = new NameGroup();
        for (int i = 0; i < tiles.getChildCount(); i++) if (tiles.getChildAt(i) instanceof Cell) under.add((Cell) tiles.getChildAt(i));
        View strip = strip(RidingFrames.haloStrip(large && !side));
        View chipRow = layout.on(RidingLayout.CHIPS) ? chipRow(RidingFrames.HALO_CHIPS) : null;
        if (side) {
            LinearLayout out = row();
            // The power readout sits low beside the bar, under the ring's open side.
            LinearLayout left = column();
            left.addView(new View(host.activity()), new LinearLayout.LayoutParams(-1, 0, 1.4f));
            left.addView(power, new LinearLayout.LayoutParams(-1, 0, 1f));
            // This column is too narrow for a row: the two controls stack, up over its empty top.
            out.addView(stoppedOver(left, true), new LinearLayout.LayoutParams(0, -1, .62f));
            LinearLayout middle = column();
            middle.addView(ring, new LinearLayout.LayoutParams(-1, 0, 1));
            if (strip != null) middle.addView(strip, new LinearLayout.LayoutParams(-1, ui.dp(shortWindow ? 40 : 48)));
            LinearLayout.LayoutParams middleSize = new LinearLayout.LayoutParams(0, -1, 1.25f);
            middleSize.setMarginStart(ui.dp(12));
            out.addView(middle, middleSize);
            LinearLayout right = column();
            right.addView(range, new LinearLayout.LayoutParams(-1, 0, 1));
            LinearLayout.LayoutParams tilesSize = new LinearLayout.LayoutParams(-1, 0, 1);
            tilesSize.topMargin = ui.dp(10);
            right.addView(tiles, tilesSize);
            if (chipRow != null) {
                LinearLayout.LayoutParams chipsSize = new LinearLayout.LayoutParams(-1, -2);
                chipsSize.topMargin = ui.dp(10);
                right.addView(chipRow, chipsSize);
            }
            LinearLayout.LayoutParams rightSize = new LinearLayout.LayoutParams(0, -1, 1.15f);
            rightSize.setMarginStart(ui.dp(16));
            out.addView(right, rightSize);
            return out;
        }
        LinearLayout readings = column();
        readings.addView(ring, new LinearLayout.LayoutParams(-1, 0, 3.3f));
        readings.addView(range, new LinearLayout.LayoutParams(-1, 0, 1.25f));
        LinearLayout.LayoutParams tilesSize = new LinearLayout.LayoutParams(-1, 0, 1.25f);
        tilesSize.topMargin = ui.dp(8);
        readings.addView(tiles, tilesSize);
        if (strip != null) {
            LinearLayout.LayoutParams stripSize = new LinearLayout.LayoutParams(-1, 0, .62f);
            stripSize.topMargin = ui.dp(10);
            readings.addView(strip, stripSize);
        }
        LinearLayout.LayoutParams powerSize = new LinearLayout.LayoutParams(-1, 0, 1.05f);
        powerSize.topMargin = ui.dp(10);
        readings.addView(stoppedOver(power, false), powerSize);
        if (chipRow != null) {
            LinearLayout.LayoutParams chipsSize = new LinearLayout.LayoutParams(-1, -2);
            chipsSize.topMargin = ui.dp(8);
            readings.addView(chipRow, chipsSize);
        }
        return readings;
    }

    /**
     * Trace: the speed at the top with drive mode and battery temperature beside it, the last minute
     * of speed over power as a chart, Range at this pace, trip and battery tiles, and the power
     * readout. Sideways the speed and chart take the left and the readings the right.
     */
    private View trace(boolean shortWindow) {
        detach(speedLast);
        big = cell(layout.content("big"), side ? 120 : 150, !shortWindow);
        big.hideLabel();
        big.addView(speedLast, new LinearLayout.LayoutParams(-1, -2));
        LinearLayout head = row();
        head.addView(big, new LinearLayout.LayoutParams(0, -1, 1));
        List<String> besideSpots = filled(RidingFrames.TRACE_COLUMN);
        if (layout.on(RidingLayout.CHIPS) && !besideSpots.isEmpty()) {
            LinearLayout beside = new ChipColumn(filled(RidingFrames.TRACE_CHIPS).size());
            beside.setGravity(Gravity.END | Gravity.TOP);
            // The column sets each chip's top gap by what's shown (fitColumn).
            for (int i = 0; i < besideSpots.size(); i++)
                beside.addView(chip(besideSpots.get(i)), new LinearLayout.LayoutParams(-2, -2));
            LinearLayout.LayoutParams besideSize = new LinearLayout.LayoutParams(-2, -1);
            besideSize.setMarginStart(ui.dp(10));
            head.addView(beside, besideSize);
        }
        trace = new TraceView(layout.content("trace"));
        Cell range = cell(layout.content("highlight"), !side ? 72 : shortWindow ? 60 : 96, false);
        range.grows(big);
        range.card();
        range.fitGauge(RidingFocus.Gauge.BAR_BELOW);
        // A short window held sideways leaves the tiles too little height for a name above the number.
        LinearLayout tiles = tiles(!side ? 56 : shortWindow ? 48 : 84, side && shortWindow);
        if (side) {
            LinearLayout out = row();
            LinearLayout left = column();
            left.addView(head, new LinearLayout.LayoutParams(-1, 0, 1));
            LinearLayout.LayoutParams traceSize = new LinearLayout.LayoutParams(-1, 0, 1.35f);
            traceSize.topMargin = ui.dp(8);
            left.addView(trace, traceSize);
            out.addView(left, new LinearLayout.LayoutParams(0, -1, 1.35f));
            LinearLayout right = column();
            right.addView(range, new LinearLayout.LayoutParams(-1, 0, 1));
            LinearLayout.LayoutParams tilesSize = new LinearLayout.LayoutParams(-1, 0, 1);
            tilesSize.topMargin = ui.dp(10);
            right.addView(tiles, tilesSize);
            LinearLayout.LayoutParams powerSize = new LinearLayout.LayoutParams(-1, 0, .9f);
            powerSize.topMargin = ui.dp(10);
            right.addView(stoppedOver(power, false), powerSize);
            LinearLayout.LayoutParams rightSize = new LinearLayout.LayoutParams(0, -1, 1);
            rightSize.setMarginStart(ui.dp(18));
            out.addView(right, rightSize);
            return out;
        }
        LinearLayout readings = column();
        readings.addView(head, new LinearLayout.LayoutParams(-1, 0, 2f));
        LinearLayout.LayoutParams traceSize = new LinearLayout.LayoutParams(-1, 0, 2.5f);
        traceSize.topMargin = ui.dp(6);
        readings.addView(trace, traceSize);
        LinearLayout.LayoutParams highlightSize = new LinearLayout.LayoutParams(-1, 0, 1.25f);
        highlightSize.topMargin = ui.dp(10);
        readings.addView(range, highlightSize);
        LinearLayout.LayoutParams tilesSize = new LinearLayout.LayoutParams(-1, 0, 1.25f);
        tilesSize.topMargin = ui.dp(10);
        readings.addView(tiles, tilesSize);
        LinearLayout.LayoutParams powerSize = new LinearLayout.LayoutParams(-1, 0, 1.05f);
        powerSize.topMargin = ui.dp(10);
        readings.addView(stoppedOver(power, false), powerSize);
        return readings;
    }

    /**
     * Puts the stopped controls over a part of the frame, in a slot the frame sizes as before, so showing
     * and hiding them moves nothing. They sit over the power readout, the reading a stopped rider needs
     * least, and it only goes invisible, keeping the bar's zero line. Stacked is for a slot too narrow
     * for a row.
     */
    private View stoppedOver(View part, boolean stacked) {
        FrameLayout slot = new FrameLayout(host.activity());
        slot.addView(part, new FrameLayout.LayoutParams(-1, -1));
        boolean row = !stacked;
        stoppedControls.setOrientation(row ? LinearLayout.HORIZONTAL : LinearLayout.VERTICAL);
        int size = ui.dp(TOUCH_DP);
        if (stoppedLock != null) stoppedControls.addView(stoppedLock, row
                ? new LinearLayout.LayoutParams(0, size, 1) : new LinearLayout.LayoutParams(-1, size));
        LinearLayout.LayoutParams disc = new LinearLayout.LayoutParams(size, size);
        if (stoppedLock != null) {
            if (row) disc.setMarginStart(ui.dp(12));
            else disc.topMargin = ui.dp(8);
        }
        stoppedControls.addView(recordDisc, disc);
        slot.addView(stoppedControls, new FrameLayout.LayoutParams(-1, -2, stacked ? Gravity.BOTTOM : Gravity.CENTER_VERTICAL));
        return slot;
    }

    /**
     * The row of stopped controls. Side by side they span their slot, so Lock starts at the tiles' start edge and Record
     * ends at their end edge whatever the slot's width (a tester, Nov 14: with the power bar hidden the row used to stop
     * short); on a slot wider than the cap (a tablet) the lock's slide stays a sensible length and Record keeps the far end.
     * Stacked, the column keeps the cap as before.
     */
    private final class StoppedControls extends LinearLayout {
        StoppedControls() { super(host.activity()); }
        /** A touch that lands as they hide goes nowhere (one already down was cancelled when the hide began); Lock's queue never hears of it. */
        @Override public boolean onInterceptTouchEvent(MotionEvent event) { return !stoppedMotion.takesTaps() || super.onInterceptTouchEvent(event); }
        @Override protected void onMeasure(int widthSpec, int heightSpec) {
            int cap = ui.dp(RidingFrames.STOPPED_CONTROLS_MAX_DP), width = MeasureSpec.getSize(widthSpec);
            if (getOrientation() == VERTICAL) {
                int stackedCap = ui.dp(RidingFrames.STOPPED_CONTROLS_STACKED_MAX_DP);
                if (width > stackedCap) widthSpec = MeasureSpec.makeMeasureSpec(stackedCap, MeasureSpec.getMode(widthSpec));
            } else if (stoppedLock != null && stoppedLock.getParent() == this) {
                boolean wide = MeasureSpec.getMode(widthSpec) != MeasureSpec.UNSPECIFIED && width > cap;
                LayoutParams lock = (LayoutParams) stoppedLock.getLayoutParams(), disc = (LayoutParams) recordDisc.getLayoutParams();
                int gap = ui.dp(12), lockWidth = wide ? cap - disc.width - gap : 0, start = wide ? width - cap + gap : gap;
                float weight = wide ? 0 : 1;
                if (lock.width != lockWidth || lock.weight != weight) { lock.width = lockWidth; lock.weight = weight; }
                if (disc.getMarginStart() != start) {
                    disc.setMarginStart(start);
                    disc.resolveLayoutDirection(getLayoutDirection());
                }
            }
            super.onMeasure(widthSpec, heightSpec);
        }
    }

    /** Takes a view out of the Focus cell it was made in, for another frame to place. */
    private static void detach(View v) {
        if (v.getParent() instanceof ViewGroup) ((ViewGroup) v.getParent()).removeView(v);
    }

    /** A cell for a spot's content, refreshed with the others. */
    private Cell cell(String content, float maxSp, boolean unitBelow) {
        Cell c = new Cell(content, maxSp, unitBelow);
        cells.add(c);
        return c;
    }

    /**
     * The two tiles as cards. A battery tile gets a bar under its number; an inline tile puts the
     * name beside the number instead and leaves the bar out, so the number keeps its size.
     */
    private LinearLayout tiles(float maxSp, boolean inline) {
        LinearLayout out = row();
        for (int i = 0; i < RidingFrames.TILES.size(); i++) {
            Cell tile = cell(layout.content(RidingFrames.TILES.get(i)), maxSp, false);
            tile.card();
            if (inline) tile.inline();
            else tile.addBelow(new Meter());
            LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(0, -1, 1);
            if (i > 0) p.setMarginStart(ui.dp(12));
            out.addView(tile, p);
        }
        return out;
    }

    /** Halo's strip: small readings side by side in one card, or null when none show. */
    private View strip(List<String> spots) {
        if (spots.isEmpty()) return null;
        LinearLayout out = row();
        out.setGravity(Gravity.CENTER_VERTICAL);
        out.setBackground(ui.shape(cardColor(), 18, 0));
        out.setPadding(ui.dp(14), ui.dp(4), ui.dp(14), ui.dp(4));
        // Small readings side by side show their names one way: both names, or both icons (RidingNameGroup).
        NameGroup names = new NameGroup();
        for (int i = 0; i < spots.size(); i++) {
            if (i > 0) {
                View line = new View(host.activity());
                line.setBackgroundColor(ui.outline);
                LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(Math.max(1, ui.dp(1)), -1);
                p.topMargin = ui.dp(8);
                p.bottomMargin = ui.dp(8);
                p.setMarginStart(ui.dp(10));
                p.setMarginEnd(ui.dp(10));
                out.addView(line, p);
                chrome.add(line);
            }
            Cell c = cell(layout.content(spots.get(i)), 30, false);
            c.inline();
            names.add(c);
            out.addView(c, new LinearLayout.LayoutParams(0, -1, 1));
        }
        return out;
    }

    /** A row of chips for the spots the rider filled, or null when every one is None (RidingLayout.NONE). */
    private LinearLayout chipRow(List<String> spots) {
        ChipRow out = new ChipRow();
        out.setGravity(Gravity.CENTER_VERTICAL);
        for (int i = 0; i < spots.size(); i++) {
            if (!RidingLayout.shows(layout.content(spots.get(i)))) continue;
            out.addView(chip(spots.get(i)), new LinearLayout.LayoutParams(-2, -2));
            out.slots++;
        }
        return out.slots == 0 ? null : out;
    }

    /** The spots of a group the rider filled: a None spot takes no room. */
    private List<String> filled(List<String> spots) {
        List<String> out = new ArrayList<>();
        for (String spot : spots) if (RidingLayout.shows(layout.content(spot))) out.add(spot);
        return out;
    }

    private Chip chip(String spotId) {
        Chip c = new Chip(layout.content(spotId));
        chips.add(c);
        return c;
    }

    private int cardColor() { return ui.dark ? ui.surface : ui.raised; }

    /**
     * Volt's own sheet or dialog is over riding mode: the tune sheet (with whatever opened from it) or one of the
     * activity's dialogs. From isShowing, so every way a sheet or dialog closes counts at once.
     */
    private boolean covered() {
        AlertDialog d = sheet;
        return d != null && d.isShowing() || host.dialogShowing();
    }

    /** Closes the picker sheet if it's showing; safe while the activity is going away. */
    private void dismissSheet() {
        AlertDialog d = sheet;
        sheet = null;
        sheetState.dismissed();
        if (d != null && d.isShowing()) {
            try { d.dismiss(); } catch (IllegalArgumentException ignored) {}
        }
    }

    /**
     * The tune button, Lock and Record show (RidingFrames.StoppedGate): one look at this connection's live speed, and the
     * stationary flag when there's none. A connected scooter whose settings reply has gone stale (ready() false) still
     * counts as connected.
     */
    private boolean controlsShown(long now) {
        BleController ble = service == null ? null : service.ble;
        return session.stoppedGate.update(now, ble != null && ble.connected(), ble != null && ble.stationary(), ble == null ? null : gateKmh(ble, now));
    }

    /**
     * Completely stopped, for a waiting lock tap: the scooter says stationary and its newest fresh speed is 0, the faster
     * one (Faster live readings) included.
     */
    private boolean still() {
        BleController ble = service == null ? null : service.ble;
        long now = SystemClock.elapsedRealtime();
        return ble != null && RidingFrames.still(ble.stationary(), gateKmh(ble, now));
    }
    /**
     * The live speed, as the tune menu's reopening reads it (restorePlace): the newest fresh push, or a fresh faster speed
     * above it; null disconnected or with no fresh reading. Unlike liveKmh it takes no peak.
     */
    private Double liveGateKmh(long now) {
        BleController ble = service == null ? null : service.ble;
        return ble == null || !ble.connected() ? null : RidingValues.gateKmh(ble.telemetry.liveSpeedKmh(now), ble.fastSpeedKmh(), ble.fastSpeedMs(), null, -1, now);
    }
    /** The speed the stillness gates judge: the push's, or a fresh faster speed above it (RidingValues.gateKmh). */
    private static Double gateKmh(BleController ble, long now) {
        return RidingValues.gateKmh(ble.telemetry.liveSpeedKmh(now), ble.fastSpeedKmh(), ble.fastSpeedMs(), ble.fastMovingKmh(), ble.fastMovingMs(), now);
    }

    @Override public View view() { return view; }
    /**
     * The tune menu open: the screen built again after a fold, an unfold or a rotation opens it again (KeptPlace) under a
     * tap's rule fed the current speed, below the menu's close speed (KeptPlace.reopensTuneMenu). A change made in it is
     * already saved, and the rebuild shows it.
     */
    @Override public Object keepPlace() { AlertDialog d = sheet; return d != null && d.isShowing() ? Boolean.TRUE : null; }
    @Override public void restorePlace(Object place) {
        // The tap's own gate, and under the menu's close speed, both read from the current live speed (council round 1,
        // F12; round 2): the refresh before this already took the speed peak edit() and menuChangeAllowed() look at, so a
        // rider moving off during the fold would otherwise get the menu back inside the controls' 2 s hold.
        if (closed) return;
        long now = SystemClock.elapsedRealtime();
        BleController ble = service == null ? null : service.ble;
        Double kmh = ble == null || !ble.connected() ? null : RidingValues.gateKmh(ble.telemetry.liveSpeedKmh(now), ble.fastSpeedKmh(), ble.fastSpeedMs(), null, -1, now);
        boolean below = kmh == null || kmh < RidingFrames.MENU_CLOSE_KMH;
        if (KeptPlace.reopensTuneMenu(Boolean.TRUE.equals(place), controlsShown(now), below)) edit();
    }
    @Override public void close() {
        closed = true;
        stopFastLook();
        // Rotation, folding and every rebuild close this screen: its sheet goes with it (and opens again on the new
        // screen: keepPlace).
        sheetState.close();
        dismissSheet();
        dismissLearning();
        stopCuePulse();
        for (LearningCue cue : cues) cue.dispose();
        cues.clear();
        if (disc != null) disc.stop();
        stoppedMotion.stop();
        stopPulse();
        clockTick.close();
        clockHandler.removeCallbacks(hideCheck);
        if (clockLifecycle != null) host.activity().getApplication().unregisterActivityLifecycleCallbacks(clockLifecycle);
        host.activity().getApplication().unregisterActivityLifecycleCallbacks(cueLifecycle);
        display.detach();
        night.detach();
        alertBanner.close();
        clockHandler.removeCallbacks(volumeHoldCheck);
        // Still owed: the screen built next (a fold, a rotation) asks it again once the rider is stopped.
        dismissVolumeOffer();
    }

    /**
     * The speed the menu's close rule and change gate look at: the fastest reading from this connection since the last look,
     * or the faster speed when higher: the newest one shown while it is fresh, at every look, or the highest shown since the
     * last look while fresh (FastSpeedReads.takePeak; RidingFrames.menuKmh), or null. The pushes' peak starts over at each
     * look, so a push from before the menu opened never counts (review of #1022, F01); a fresh faster speed always does,
     * so the gate is never looser than reading the newest faster speed each time (review of #1027, F01).
     */
    private Double liveKmh() {
        BleController ble = service == null ? null : service.ble;
        if (ble == null) return null;
        long now = SystemClock.elapsedRealtime();
        return RidingFrames.menuKmh(ble.connected(), ble.telemetry.takeSpeedPeak(now), ble.takeFastSpeedPeak(now), now, now);
    }

    /**
     * The one check before any change in the tune menu saves, a late permission answer included: reads the
     * newest speed rather than the last screen refresh's, and at 4 mph or more closes the menu instead.
     */
    private boolean menuChangeAllowed() {
        if (closed) return false;
        Double kmh = liveKmh();
        if (sheetState.update(kmh)) { dismissSheet(); return false; }
        return sheetState.accept(kmh);
    }

    /**
     * The tune menu: the layout editor (RidingLayoutSheet), then riding mode's own settings
     * (MoreScreen.RidingSettingsMenu). Everything saves as it changes; the screen is rebuilt with a change once
     * the menu closes, so a save never closes it mid-edit. The ride's readings carry over, since they
     * live in the session.
     */
    private void edit() {
        if (closed || host.activity() == null || sheet != null) return;
        if (!sheetState.open(controlsShown(SystemClock.elapsedRealtime()))) return;
        liveKmh(); // Speeds from before the menu opened don't count against it (a fresh faster speed still does: liveKmh).
        LinearLayout body = host.sheetContent(T.ridingLayoutTitle(), null, this::dismissSheet);
        body.setTag("riding_layout_editor");
        new RidingLayoutSheet(host.activity(), ui, config.layout(), this::saveLayout).fill(body);
        // Its own dialogs (night vision's consent, a schedule time's picker) keep the volume buttons as the menu does (F05).
        MoreScreen.RidingSettingsMenu settings = new MoreScreen.RidingSettingsMenu(host, ui, preferences, () -> applyAfterMenu = true, this::menuChangeAllowed)
                .keys(volumeKeyListener());
        settings.fill(body);
        AlertDialog shown = host.showSheet(body);
        if (shown == null) { sheetState.dismissed(); settings.close(); return; }
        sheet = shown;
        volumeKeys(shown);
        shown.setOnDismissListener(d -> {
            settings.close();
            if (sheet == shown) { sheet = null; sheetState.dismissed(); }
            applyAfterMenu();
        });
    }

    /** A change in the editor, saved at once for this scooter; a stale change, or one at riding speed, saves nothing. */
    private void saveLayout(RidingLayout edited) {
        if (!menuChangeAllowed()) return;
        if (edited.toJson().equals(config.layout().toJson())) return;
        config.save(edited);
        applyAfterMenu = true;
    }

    /** The menu closed: rebuild once if it changed anything this screen shows. */
    private void applyAfterMenu() {
        boolean apply = applyAfterMenu && !closed;
        applyAfterMenu = false;
        if (!apply) return;
        // On the activity's window: the menu's own views are detached by now.
        host.activity().getWindow().getDecorView().post(() -> { if (!closed) host.rebuild(); });
    }

    /**
     * The top spot. Record and Status both show the status pill: drive mode and connection, never the
     * lock. While a ride records it becomes the red recording pill with the recording's own timer (owner,
     * Nov 6). The pill takes no taps; a stopped rider starts and ends a recording with the Record disc.
     */
    private View topControl(String content, View statusPill) {
        return statusPill;
    }

    private void alignZero() {
        if (closed || !watts.isLaidOut() || !bar.isLaidOut()) return;
        int[] a = new int[2], b = new int[2];
        watts.getLocationInWindow(a);
        bar.getLocationInWindow(b);
        bar.setZeroY(a[1] - b[1] + watts.baselineY());
    }

    @Override
    public void refresh() {
        if (closed) return;
        long now = SystemClock.elapsedRealtime();
        String units = units();
        BleController ble = service == null ? null : service.ble;
        RideStore.Summary ride = service != null && service.isRecording() ? service.rides.activeSummary() : null;
        long wallNow = System.currentTimeMillis();
        // Reboot-safe: a recovered recording's start belongs to the previous boot's monotonic clock (Codex #304).
        Long recordingMs = ride == null ? null : RecordingPill.elapsedMs(ride.elapsedMs, ride.startWallMs, wallNow);
        if (ble != null) {
            session.values.setRecordingStart(recordingMs == null ? null : now - recordingMs);
            session.setRecordingKm(ride == null ? null : ride.distanceKm);
            session.values.setLinkGeneration(ble.connectionGeneration(), ble.connectionStartMs());
            Double charging = ble.telemetry.number("charging_state");
            ble.telemetry.followSpeed(session.speed());
            // Faster live readings (Lab, FastSpeedReads): the live speed is on screen, so the extra ride reads may run while
            // it is; their speed is only ever shown (shownSpeed), never recorded or estimated from.
            if (!service.simulating()) ble.liveSpeedShown();
            fastShownMs = ble.fastSpeedMs();
            Double fastKmh = ble.fastSpeedKmh();
            session.values.fastSpeed(fastKmh, fastShownMs);
            // Max keeps only the faster speeds a later push agreed with, since this session opened (review of b7251ffe, F14,
            // F13); the one on screen counts while it shows (shownMaxKmh).
            Double fastTop = ble.fastSpeedTop(session.openedMs);
            if (fastTop != null) session.speed().top(fastTop);
            // And the power the extra battery reads bring: only riding mode's power readout and bar show it (shownPower).
            fastPowerShownMs = ble.fastPowerMs();
            session.values.fastPower(ble.fastPowerW(), fastPowerShownMs);
            if (RidingValues.watchFastSpeed(host.resumed(), Math.max(fastShownMs, fastPowerShownMs), now)) lookForFastSpeed();
            // Simulated readings never change the real scooter's saved scale (RidingValues.followSimulation).
            session.values.followSimulation(service.simulating(), config::powerScale);
            session.feed(ble.telemetry.metrics(), now, charging != null && charging > 0, units, layout.on(RidingLayout.TENTHS));
            if (session.values.takeScaleChanged()) config.save(session.values.scale());
        }
        if (session.takeBandDrop()) Haptics.tick(view);
        // The recording's own time, apart from ride time: a rider may record only part of a ride (owner).
        long stoppedAt = service == null || service.rides == null ? -1 : service.rides.lastStopWallMs();
        showStatus(ble, now, recordingMs, stoppedAt < 0 ? null : wallNow - stoppedAt,
                stoppedAt >= 0 && service.rides.lastStopAutomatic());
        for (Cell cell : cells) cell.show(now, units);
        for (Chip chip : chips) chip.show(now, units);
        noteFastest(now);
        showSpeedLast(now, units);
        showPower(now);
        if (ring != null) ring.show(now, units);
        if (trace != null) trace.show(now, units);
        // The tune disc, Lock and Record show under 1 mph (Q17 A; owner, Nov 8 and 19) or disconnected (owner, Nov 9), from one
        // reading of the gate, so they change on the same frame: a rider who has kept 1 mph or more for 2 s sees none.
        boolean shownNow = controlsShown(now);
        disc.show(shownNow);
        showCues(shownNow);
        lookAgainAt(session.stoppedGate.hideAtMs(), now);
        showStopped(shownNow, RidingBurnIn.chromeAlpha(now - session.openedMs));
        offerVolume(shownNow);
        // Riding off closes the still-learning sheet at the tune menu's close speed, on the tune menu's peak since the last
        // refresh, so a burst past it between refreshes closes it too (council 2.0.8 P3). takeSpeedPeak empties the peak,
        // so only the sheet that's open takes it (the two never show together: each opens only without the other).
        if (learningSheet != null && sheet == null) {
            Double peakKmh = liveKmh();
            if (peakKmh != null && peakKmh >= RidingFrames.MENU_CLOSE_KMH) dismissLearning();
        }
        // The volume question closes at the same speed (the peak, or the live speed when no push came since), still
        // owed: it comes back at the next real stop (RidingVolumeKeys.Offer.shows).
        else if (volumeSheet != null && sheet == null) {
            if (RidingVolumeKeys.closes(liveKmh(), liveGateKmh(now))) { session.volumeOffer.closedBySpeed(); dismissVolumeOffer(); }
        }
        // Only real speed closes the tune menu, at 4 mph or more; losing the readings doesn't.
        else if (sheetState.update(liveKmh())) dismissSheet();
        // The ride history changed (a recording stopped, from here or anywhere): ask again, so the "?" counts it.
        if (service != null && !service.simulating() && session.relearnDue(service.learnedRangeRevision()))
            service.requestLearnedRangeEstimate(session::relearned);
        // OLED care: the whole layout drifts slowly and the static chrome dims on a long ride.
        float[] offset = RidingBurnIn.offsetDp(now - session.openedMs);
        frame.setTranslationX(ui.dp(offset[0]));
        frame.setTranslationY(ui.dp(offset[1]));
        float alpha = RidingBurnIn.chromeAlpha(now - session.openedMs);
        for (View v : chrome) v.setAlpha(alpha);
        clockTick.sync(wallNow);
        alertBanner.refresh();
    }

    private void hideDue() { if (!closed) host.redraw(); }

    /** A refresh when a pending hide is due, so it lands on time without waiting for the next reading. */
    private void lookAgainAt(long atMs, long now) {
        clockHandler.removeCallbacks(hideCheck);
        if (atMs >= 0 && !closed) clockHandler.postDelayed(hideCheck, Math.max(0, atMs - now) + 20);
    }

    /**
     * Lock and Record follow the gate with the tune disc's motion (RidingStoppedMotion), and stop taking
     * taps the moment they start to hide, so a moving rider never finds them live. They dim with the
     * chrome on a long ride, and drift with the frame they sit in.
     */
    private void showStopped(boolean shown, float alpha) {
        stoppedMotion.dim(alpha);
        if (stoppedMotion.show(shown) && !shown) {
            recordDisc.setEnabled(false);
            recordDisc.setClickable(false);
        }
        if (!shown) return;
        BleController ble = service == null ? null : service.ble;
        boolean recording = service != null && service.isRecording(), ready = ble != null && ble.ready();
        boolean saving = service != null && service.phoneSaving(), enabled = RidingFrames.recordEnabled(recording, ready, saving);
        recordDisc.setEnabled(enabled);
        recordDisc.setClickable(enabled);
        // Home's words for a disc that can't start here: saving, connecting, or needing a connection (which this disc never makes).
        recordDisc.setContentDescription(recording ? endRideSpoken() : DashboardScreen.recordIdleSpoken(saving, ready, reconnecting(ble, ready)));
        recordGlyph.set(recording, enabled ? ui.onAccent : ui.dim);
        if (recordLive != null && recordLive == enabled) return;
        recordLive = enabled;
        recordDisc.setBackground(oval(enabled ? ui.accent : ui.raised));
    }

    /** What a record control says while a ride records: activating it ends and saves the ride (also Clean's Record). */
    static String endRideSpoken() { return T.ridesEndDescription(); }

    /** The record mark (a ring and dot) or stop mark (a rounded square), drawn as Home's recorder disc draws them. */
    private final class RecordGlyph extends View {
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final RectF square = new RectF(6, 6, 18, 18);
        private boolean stop;
        private int color;

        RecordGlyph() {
            super(host.activity());
            setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        }

        void set(boolean stop, int color) {
            if (this.stop == stop && this.color == color) return;
            this.stop = stop;
            this.color = color;
            invalidate();
        }

        @Override protected void onDraw(Canvas canvas) {
            float unit = Math.min(getWidth(), getHeight()) / 24f;
            canvas.save();
            canvas.scale(unit, unit);
            paint.setColor(color);
            if (stop) {
                paint.setStyle(Paint.Style.FILL);
                canvas.drawRoundRect(square, 2.5f, 2.5f, paint);
            } else {
                paint.setStyle(Paint.Style.STROKE);
                paint.setStrokeWidth(1.8f);
                canvas.drawCircle(12, 12, 8, paint);
                paint.setStyle(Paint.Style.FILL);
                canvas.drawCircle(12, 12, 3.6f, paint);
            }
            canvas.restore();
        }
    }

    /** The Record disc: Home's start and stop, asked once more whether the disc still shows; no stop is needed. */
    private void recordTap() {
        if (closed || service == null) return;
        int action = RidingFrames.recordAction(service.ble.connected(), controlsShown(SystemClock.elapsedRealtime()), service.isRecording(),
                service.ble.ready(), recordGlyph.stop);
        RideRecordingControl recorder = RideRecordingApp.of(host);
        if (action == RecorderTap.STOP) recorder.stop();
        else if (action == RecorderTap.START) { Haptics.tick(view); recorder.start(); }
        host.redraw();
    }

    private void showStatus(BleController ble, long now, Long recordingMs, Long savedAgoMs, boolean savedAutomatic) {
        boolean ready = ble != null && ble.ready();
        RidingFocus.Link link = RidingFocus.link(ready, reconnecting(ble, ready));
        // Switched off but answering: Scooter off, orange, as Home says it (RidingFocus.showsOff), never a green Connected.
        boolean off = RidingFocus.showsOff(link, ble != null && ble.scooterOffShown());
        int color = link == RidingFocus.Link.CONNECTED && !off ? ui.ok : ui.orange;
        dot.setBackground(oval(color));
        status.setTextColor(link == RidingFocus.Link.CONNECTED && !off ? ui.text : ui.orange);
        if (off) {
            // Abbreviated to Off where the words don't fit (the narrow-label ladder: never a cut word).
            ui.statusRungs(status, ScooterOffWords.state(), T.commonOff());
            statusPill.setContentDescription(ScooterOffWords.state());
        } else if (link == RidingFocus.Link.CONNECTED) {
            String mode = mode(ble);
            // The green dot alone is the last rung: the pill's icon (the narrow-label ladder).
            if (mode != null) ui.statusRungs(status, T.ridingStatusConnectedMode(mode), T.ridingStatusConnectedModeShort(), "");
            else ui.statusRungs(status, T.ridingStatusConnectedModeShort(), "");
            statusPill.setContentDescription(mode != null ? T.ridingStatusConnectedMode(mode) : T.ridingStatusConnectedModeShort());
        } else if (link == RidingFocus.Link.RECONNECTING) {
            ui.statusRungs(status, T.ridingStatusReconnecting());
            statusPill.setContentDescription(T.ridingStatusReconnecting());
        } else {
            long last = session.lastReadingMs(now);
            if (last >= 0) {
                String ago = clock(now - last);
                ui.statusRungs(status, T.ridingStatusNotConnectedSeen(ago), T.ridingStatusNotConnectedSeenShort(ago),
                        T.ridingStatusNotConnectedSeenCompact());
                statusPill.setContentDescription(T.ridingStatusNotConnectedSeen(ago));
            } else {
                ui.statusRungs(status, T.ridingStatusNotConnectedSeenCompact());
                statusPill.setContentDescription(T.ridingStatusNotConnectedSeenCompact());
            }
        }
        // While a ride records, the red recording pill replaces the connection text set above (owner, Nov 6).
        RecordingPill.Look look = RecordingPill.look(recordingMs, link, savedAgoMs, savedAutomatic, off);
        showLook(look);
        if (look == RecordingPill.Look.SAVED) {
            // The brief "Ride saved" confirmation keeps the connection's dot colour, and TalkBack hears both.
            CharSequence connection = statusPill.getContentDescription();
            status.setTextColor(ui.text);
            ui.statusRungs(status, RecordingPill.savedRungs(savedAutomatic));
            statusPill.setContentDescription(RecordingPill.savedSpoken(savedAutomatic, connection == null ? null : connection.toString()));
        } else if (look != RecordingPill.Look.STATUS) {
            dot.setBackground(recordingDot(look));
            status.setTextColor(ui.onAccent);
            // Switched off while recording: the red pill names it, as Home does (RecordingPill.offRungs).
            if (off) {
                ui.statusRungs(status, RecordingPill.offRungs(recordingMs, now, Ui.motionEnabled()));
                statusPill.setContentDescription(RecordingPill.offSpoken(recordingMs));
            } else {
                ui.statusRungs(status, RecordingPill.rungs(recordingMs, link, roomForBoth(recordingMs, link), now, Ui.motionEnabled()));
                long seen = link == RidingFocus.Link.NOT_CONNECTED ? session.lastReadingMs(now) : -1;
                statusPill.setContentDescription(RecordingPill.spoken(recordingMs, link, seen >= 0 ? clock(now - seen) : null));
            }
        }
        RidingValues.Reading code = session.values.reading("warning_code", now);
        long warningCode = code == null ? 0 : Math.round(code.value);
        if (warningCode > 0) {
            String number = Fmt.integer(warningCode);
            warning.setVisibility(View.VISIBLE);
            // On a phone the chip yields room to a Reconnecting or Not connected pill: the red chip and its number stay.
            if (narrow && link != RidingFocus.Link.CONNECTED) ui.statusRungs(warning, number);
            else if (narrow) ui.statusRungs(warning, T.ridingWarningCodeShort(number));
            else ui.statusRungs(warning, T.ridingWarningCode(number), T.ridingWarningCodeShort(number));
            warning.setContentDescription(T.ridingWarningSpoken(number));
            warning.setAlpha(code.stale ? .6f : 1);
        } else warning.setVisibility(View.GONE);
    }

    /** Not ready, and on the way back: the pill's Reconnecting, and the Record disc's "Connecting". */
    static boolean reconnecting(BleController ble, boolean ready) {
        BleController.State state = ble == null ? null : ble.state();
        return ble != null && !ready && (ble.connected() || ble.recoverableConnectionLoss()
                || state == BleController.State.CONNECTING || state == BleController.State.AUTHENTICATING
                || state == BleController.State.SCANNING || state == BleController.State.WAITING);
    }

    /**
     * The pill's background for its look: the card-coloured connection pill, the solid red recording pill,
     * or, with a link problem, the red pill with an amber edge. Only a change of look touches it, and starts
     * or stops the dot's pulse.
     */
    private void showLook(RecordingPill.Look look) {
        if (look == pillLook) return;
        pillLook = look;
        stopPulse();
        if (look == RecordingPill.Look.STATUS || look == RecordingPill.Look.SAVED) {
            statusPill.setBackground(ui.shape(cardColor(), TOUCH_DP / 2, 0));
            return;
        }
        GradientDrawable fill = ui.shape(ui.accent, TOUCH_DP / 2, 0);
        if (look == RecordingPill.Look.RECORDING_PROBLEM) fill.setStroke(ui.dp(3), ui.orange);
        statusPill.setBackground(fill);
        if (RecordingPill.pulses(look, Ui.endlessMotionEnabled())) {
            pulse = ValueAnimator.ofFloat(1f, .35f);
            pulse.setDuration(900);
            pulse.setRepeatMode(ValueAnimator.REVERSE);
            pulse.setRepeatCount(ValueAnimator.INFINITE);
            pulse.addUpdateListener(a -> dot.setAlpha((Float) a.getAnimatedValue()));
            pulse.start();
        }
    }

    /** Whether the recording pill's short line with a link problem ("12:48 · Not connected") fits, at the line's smallest size. */
    private boolean roomForBoth(long recordingMs, RidingFocus.Link link) {
        if (link == RidingFocus.Link.CONNECTED || status.getWidth() <= 0) return true;
        String line = RecordingPill.both(clock(recordingMs), link)[1];
        android.text.TextPaint paint = new android.text.TextPaint(status.getPaint());
        if (status.getAutoSizeTextType() == TextView.AUTO_SIZE_TEXT_TYPE_UNIFORM) paint.setTextSize(status.getAutoSizeMinTextSize());
        return paint.measureText(line) <= status.getWidth() - status.getCompoundPaddingLeft() - status.getCompoundPaddingRight();
    }

    /** The recording dot: solid white, or a hollow white ring while the link has a problem. */
    private GradientDrawable recordingDot(RecordingPill.Look look) {
        GradientDrawable mark = oval(ui.onAccent);
        if (look == RecordingPill.Look.RECORDING_PROBLEM) {
            mark.setColor(android.graphics.Color.TRANSPARENT);
            mark.setStroke(ui.dp(2), ui.onAccent);
        }
        return mark;
    }

    private void stopPulse() {
        if (pulse != null) pulse.cancel();
        pulse = null;
        dot.setAlpha(1f);
    }

    /** The drive mode word as the scooter shows it ("ECO", "SPORT"), or null when unknown or raw. */
    private String mode(BleController ble) {
        RidingValues.Reading r = session.values.reading("driving_mode", SystemClock.elapsedRealtime());
        if (r == null || r.stale || ble == null) return null;
        String label = Telemetry.drivingModeLabel(ModelRegistry.driveModeLabelProduct(ble.descriptor()), r.value);
        return label == null || Telemetry.rawReading(null, label) || label.equals(Telemetry.drivingModeLabel(0, null)) ? null : label;
    }

    /**
     * Keeps the fastest speed seen, for the ring's and chart's scales: the scooter's trip max, else this screen's own readings,
     * the faster speed shown and the session's Max included (review of #1019, F02; #1027, F03).
     */
    private void noteFastest(long now) {
        RidingValues.Reading max = session.values.reading("maximum_speed_kmh", now);
        Double seen = RidingFrames.fastest(session.values.speedTrace(now, RidingValues.TRACE_KEEP_MS), max == null ? null : max.value,
                session.values.shownSpeed(now).kmh);
        // The session's Max with its held faster peak too, so the ring's top never falls under the Max tick after a rebuild
        // (review of #1027, F03).
        seen = RidingFrames.higher(seen, session.values.shownMaxKmh(session.maxKmh(), now));
        if (seen != null && seen > fastestKmh) fastestKmh = seen;
    }

    private void showSpeedLast(long now, String units) {
        // Halo's ring shows "last 18.4" in its own caption.
        if (ring != null) return;
        if (!RidingLayout.SPEED.equals(big.content)) { speedLast.setVisibility(View.GONE); return; }
        RidingValues.Speed speed = session.values.shownSpeed(now);
        if (speed.kmh == null && speed.lastKmh != null) {
            speedLast.setText(T.ridingSpeedLast(T.fmtQuantity(Fmt.decimal(Locale.US, speedIn(speed.lastKmh, units), 1), speedUnit(units).symbol())));
            speedLast.setVisibility(View.VISIBLE);
        } else speedLast.setVisibility(View.INVISIBLE);
    }

    private void showPower(long now) {
        RidingValues.Power p = session.values.shownPower(now);
        RidingValues.Reading sample = session.values.shownPowerReading(now);
        RidingValues.PowerScale scale = session.values.scale();
        if (p.watts == null) {
            watts.set("", T.ridingNoValue(), "", "", ui.dim, ui.dim);
            wattsCaption.setText(T.ridingPowerDrawPeakShort());
            power.setContentDescription(spokenReading(powerName(), null));
            bar.set(null, p.direction, scale, p.peakDrawW, 0, false, now);
            return;
        }
        // Confirmed regen only: inferred regen keeps its side of the bar, but its number and caption claim no direction.
        boolean regen = p.direction == RidingValues.Direction.REGEN && p.watts < 0;
        boolean inferred = RidingPowerCue.applies(p.direction);
        boolean unknown = p.direction == RidingValues.Direction.UNKNOWN || inferred;
        int color = regen ? ui.ok : unknown ? ui.muted : ui.text;
        int rung = inferred ? captionRung() : RidingPowerCue.FULL;
        Formatted shown = Fmt.quantity(Fmt.integerNumber(Math.round(RidingPowerCue.shownWatts(p.watts, p.direction, rung))), Fmt.unit(UnitCode.WATT));
        watts.set(shown, color, regen ? ui.ok : ui.muted);
        // A confirmed caption names only a confirmed peak; an inferred one never becomes it (RidingPowerCue).
        String caption = RidingPowerCue.readoutCaption(p, readoutCaptions);
        String brief = regen ? T.ridingPowerRegenPeakShort() : T.ridingPowerDrawPeakShort();
        if (inferred) showInferredCaption(rung, brief);
        else fit(wattsCaption, caption == null ? brief : caption, brief);
        // Heard as one: the watts as shown and the caption in full, at every rung (an unknown direction always says so).
        power.setContentDescription(spokenReading(powerName(), RidingPowerCue.spokenValue(shown.toString(),
                RidingPowerCue.readoutNote(p.direction, powerDirectionUnknown(), caption == null ? brief : caption))));
        // A same-time sign correction (after 0x79) moves the bar too, not only the number.
        boolean fresh = sample != null && sample.updatedMs != powerSampleMs;
        if (sample != null) powerSampleMs = sample.updatedMs;
        bar.set(p.watts, p.direction, scale, p.peakDrawW, sample == null ? 1000 : sample.intervalMs, fresh, now);
    }

    /** The caption for a power reading whose direction isn't confirmed (no catalog wording for an estimate yet). */
    private static String powerDirectionUnknown() { return T.ridingPowerUnknown(); }

    /** The readout caption's wording, for RidingPowerCue.readoutCaption. */
    private static final RidingPowerCue.Captions readoutCaptions = new RidingPowerCue.Captions() {
        @Override public String unknown() { return powerDirectionUnknown(); }
        @Override public String peak(boolean regen, long watts) {
            String peakText = T.fmtQuantity(Fmt.integer(watts), UnitCode.WATT.symbol());
            return regen ? T.ridingPowerRegenPeak(peakText) : T.ridingPowerDrawPeak(peakText);
        }
    };

    /** How much of the inferred-direction caption the readout can show now; its room is settled once it's laid out. */
    private int captionRung() {
        int room = wattsCaption.getWidth() - wattsCaption.getPaddingLeft() - wattsCaption.getPaddingRight();
        if (room <= 0) wattsCaption.post(() -> { if (!closed && wattsCaption.getWidth() > 0) showPower(SystemClock.elapsedRealtime()); });
        return RidingPowerCue.rung(wattsCaption.getPaint().measureText(powerDirectionUnknown()),
                wattsCaption.getPaint().measureText(RidesScreen.directionUnconfirmedChip()), room);
    }

    /** The caption at its rung; the power column's description says the direction is unknown at every one of them. */
    private void showInferredCaption(int rung, String plain) {
        String pick = rung == RidingPowerCue.FULL ? powerDirectionUnknown() : rung == RidingPowerCue.CUE ? RidesScreen.directionUnconfirmedChip() : plain;
        if (TileRung.needsSet(pick, wattsCaption.getText())) wattsCaption.setText(pick);
    }

    /** A power reading's name, as a tile's label and the trace's key show it. */
    private static String powerName() { return T.ridingLabelPower(); }

    /** A range content's names, full and short (RidingFocus.namedAs says whose a reading carries). */
    private static String[] rangeNames(String content) {
        if (RidingLayout.RANGE_SCOOTER.equals(content)) return new String[]{T.ridingLabelRangeScooter(), T.ridingLabelRangeScooterShort()};
        if (RidingLayout.RANGE_VOLT.equals(content)) return new String[]{T.ridingLabelRangeVolt(), T.ridingLabelRangeVoltShort()};
        return new String[]{T.ridingLabelRangeAtPace(), T.ridingLabelRangeAtPaceShort()};
    }

    /** What a reading says to a screen reader: its name and value, or its name and that there's no reading. */
    private static String spokenReading(String name, String spoken) {
        return spoken == null ? T.ridingReadingSpokenNone(name) : T.ridingReadingSpoken(name, spoken);
    }

    /** A caption's ladder: the full text while it fits, else the brief one; never a broken word. */
    private void fit(TextView view, String full, String brief) {
        int room = view.getWidth() - view.getPaddingLeft() - view.getPaddingRight();
        String pick = room <= 0 || view.getPaint().measureText(full) <= room ? full : brief;
        if (TileRung.needsSet(pick, view.getText())) view.setText(pick);
        if (room <= 0) view.post(() -> { if (!closed && view.getWidth() > 0) fit(view, full, brief); });
    }

    // What each content shows.

    /** A reading as a cell shows it: its label's ladder (and icon), its number in parts, and its colours. */
    private static final class Shown {
        String[] rungs = new String[0];
        String icon;
        CharSequence prefix = "", main = "", fraction = "", suffix = "";
        int color, unitColor;
        String spoken;
        /** Heard after the reading only (a strip chip shows spoken as its text). */
        String spokenNote;
        String spokenFull() { return RidingPowerCue.spokenValue(spoken, spokenNote); }
        /** The name heard for this reading, when it isn't the first rung shown. */
        String spokenName;
        String name() { return spokenName != null ? spokenName : rungs.length == 0 ? "" : rungs[0]; }
        /** An inferred regen reading: a cell loses its minus sign when its label ends up with no cue (RidingPowerCue). */
        Double inferredWatts;
        /** Why Range at this pace carries its "?" (RangeLearning); NONE for everything else. */
        RangeLearning.Why learning = RangeLearning.Why.NONE;
        RidingValues.Band band;
        double percent = Double.NaN;
        /**
         * A clock showing seconds: main is the time to the second, in figures of one width so it never changes
         * size as it ticks, and spoken stays the minute, so a screen reader isn't told of every second (it hears
         * the seconds when it reaches the reading: spokenNow).
         */
        boolean seconds;
        /**
         * A shorter form of main for a spot too tight for the whole: the clock with seconds without its AM/PM (null on a
         * 24-hour clock), or a GPS accuracy state's no-reading dash. Null for every other reading.
         */
        CharSequence mainShort;
        /**
         * In a tile, main gives way to mainShort when it would draw smaller than this (px) and than the tile's own largest
         * size: the clock's 32 dp (RidingClockSeconds), or for a GPS state the size the same state has in a chip. 0: the clock's.
         */
        float shortMinPx;
    }

    /** The clock with seconds, when the tune menu's switch is on. */
    private void showSeconds(Shown s) {
        if (!clockSeconds) return;
        String[] time = DisplayTime.clockSeconds(host.activity(), preferences, System.currentTimeMillis());
        s.seconds = true;
        s.main = time[0];
        s.mainShort = time[1];
    }

    /**
     * What a screen reader hears for a Clock reading with seconds when it reaches it: the time to the second
     * then, whatever rung the reading shows. Null for every other reading, which keeps its description.
     */
    private String spokenNow(String content) {
        if (!clockSeconds || !RidingLayout.CLOCK.equals(content)) return null;
        return spokenReading(T.ridingLabelClock(), DisplayTime.clockSeconds(host.activity(), preferences, System.currentTimeMillis())[0]);
    }

    private Shown shown(String content, long now, String units) {
        Shown s = new Shown();
        s.color = ui.text;
        s.unitColor = ui.muted;
        RidingValues v = session.values;
        s.icon = RidingLayout.icon(content);
        switch (content) {
            case RidingLayout.SPEED: {
                s.rungs = new String[]{T.ridingLabelSpeed()};
                RidingValues.Speed speed = v.shownSpeed(now);
                UnitCode unit = speedUnit(units);
                s.suffix = unit.symbol();
                if (speed.kmh == null) { none(s); break; }
                double value = speedIn(speed.kmh, units);
                // Tenths only where the scooter sends them (0x92) or the simulator does; never invented.
                boolean tenths = layout.on(RidingLayout.TENTHS) && (speed.tenths || (service != null && service.simulating()));
                if (tenths) {
                    long[] parts = RidingFocus.tenths(value);
                    s.main = Fmt.integer(parts[0]);
                    s.fraction = decimalSeparator() + Fmt.integer(parts[1]);
                } else s.main = Fmt.integer(Math.round(value));
                s.spoken = T.fmtQuantity(Fmt.decimal(Locale.US, value, tenths ? 1 : 0), unit.symbol());
                if (speed.stale) dim(s);
                break;
            }
            case RidingLayout.RANGE_AT_PACE: case RidingLayout.RANGE_SCOOTER: case RidingLayout.RANGE_VOLT: {
                RidingValues.Reading scooter = v.reading(RidingValues.SCOOTER_RANGE_KEY, now);
                RidingValues.Reading battery = v.reading(RidingValues.BATTERY_KEY, now);
                Double percent = battery == null ? null : battery.value;
                // Range at this pace never stands in the scooter's range (owner, Dec 7 2026): while Volt is still learning
                // this scooter it keeps its name over a greyed dash, with a "?" that says what's missing.
                RidingFocus.Range range = RidingFocus.shown(content, session.range(), scooter == null ? null : scooter.value,
                        scooter == null || scooter.stale, session.learnedKm(percent), percent, battery == null || battery.stale, units);
                s.learning = RangeLearning.why(content, session.paceModel(), session.learning(), session.powerSeen(), session.powerMissing(now));
                // The label names whose estimate it is; a chosen source keeps its name with no reading.
                // The same rule as RidingFocus.namedAs, which the chip's sizing uses (RidingChipSteadyTest holds the two together).
                if (range.kind == RidingFocus.RangeKind.SCOOTER || content.equals(RidingLayout.RANGE_SCOOTER))
                    s.rungs = rangeNames(RidingLayout.RANGE_SCOOTER);
                else if (range.kind == RidingFocus.RangeKind.VOLT || content.equals(RidingLayout.RANGE_VOLT))
                    s.rungs = rangeNames(RidingLayout.RANGE_VOLT);
                else s.rungs = rangeNames(RidingLayout.RANGE_AT_PACE);
                if (range.kind == RidingFocus.RangeKind.ALMOST_EMPTY) {
                    s.main = T.ridingRangeAlmostEmpty();
                    s.color = ui.orange;
                    s.spoken = s.main.toString();
                    break;
                }
                if (range.value == null) { none(s); break; }
                Formatted number = Fmt.decimalNumber(Locale.US, range.value, range.decimals);
                Formatted quantity = Fmt.quantity(range.approx ? Fmt.compose(T.RIDING_APPROX, number) : number, Fmt.unit(distanceUnit(units)));
                split(s, quantity);
                if (range.amber) s.color = ui.orange;
                if (range.dim) dim(s);
                break;
            }
            case RidingLayout.BATTERY: {
                s.rungs = new String[]{T.ridingLabelBattery()};
                RidingValues.Reading r = v.reading(RidingValues.BATTERY_KEY, now);
                if (r == null) { none(s); break; }
                split(s, Fmt.percent(Fmt.integerNumber(Math.round(r.value))));
                s.percent = r.value;
                s.band = RidingValues.band(r.value);
                // Amber below 30 %, red below 15 % (owner): the UT5 MAX limits power below 30 %.
                if (s.band == RidingValues.Band.AMBER) s.color = ui.orange;
                else if (s.band == RidingValues.Band.RED) s.color = ui.danger;
                if (r.stale) dim(s);
                break;
            }
            case RidingLayout.TRIP: {
                RidingSession.Trip trip = session.trip();
                s.rungs = new String[]{trip.fromRecording ? T.ridingLabelRideDistance() : T.ridingLabelTrip()};
                if (trip.km == null) { none(s); break; }
                split(s, Fmt.quantity(Fmt.decimalNumber(Locale.US, RidingFocus.distance(trip.km, units), 1), Fmt.unit(distanceUnit(units))));
                RidingValues.Reading r = v.reading("trip_km", now);
                if (!trip.fromRecording && (r == null || r.stale)) dim(s);
                break;
            }
            case RidingLayout.RIDE_TIME: case RidingLayout.RECORDING_TIME: {
                boolean ride = content.equals(RidingLayout.RIDE_TIME);
                s.rungs = ride ? new String[]{T.ridingLabelRideTime(), T.ridingLabelRideTimeShort()}
                        : recordingRungs();
                Long ms = ride ? session.rideTimeMs(now) : v.recordingTimeMs(now);
                if (ms == null) { none(s); break; }
                s.main = clock(ms);
                s.spoken = s.main.toString();
                break;
            }
            case RidingLayout.AVERAGE_SPEED: case RidingLayout.MAX_SPEED: {
                boolean average = content.equals(RidingLayout.AVERAGE_SPEED);
                s.rungs = average ? new String[]{T.ridingLabelAverageSpeed(), T.ridingLabelAverageSpeedShort()}
                        : new String[]{T.ridingLabelMaxSpeed(), T.ridingLabelMaxSpeedShort()};
                Double kmh = average ? session.averageKmh() : v.shownMaxKmh(session.maxKmh(), now);
                if (kmh == null) { none(s); break; }
                split(s, Fmt.quantity(Fmt.decimalNumber(Locale.US, speedIn(kmh, units), 1), Fmt.unit(speedUnit(units))));
                break;
            }
            case RidingLayout.EFFICIENCY: {
                String per = T.ridingUnitWhPer(distanceUnit(units).symbol());
                s.rungs = new String[]{T.ridingLabelEfficiency(), per};
                RidingValues.Efficiency e = v.efficiency(now);
                if (e.whPerKm == null) { none(s); break; }
                double value = "km".equals(units) ? e.whPerKm : e.whPerKm * RidingFocus.KM_PER_MI;
                split(s, Fmt.quantity(Fmt.integerNumber(Math.round(value)), Fmt.unitText(per)));
                break;
            }
            case RidingLayout.RIDE_ENERGY: {
                s.rungs = new String[]{T.ridingLabelRideEnergy(), T.ridingLabelRideEnergyShort()};
                split(s, Fmt.quantity(Fmt.integerNumber(Math.round(v.rideEnergyWh())), Fmt.unit(UnitCode.WATT_HOUR)));
                break;
            }
            case RidingLayout.VOLTAGE: case RidingLayout.CURRENT: case RidingLayout.ODOMETER: {
                boolean volts = content.equals(RidingLayout.VOLTAGE), odometer = content.equals(RidingLayout.ODOMETER);
                s.rungs = volts ? new String[]{T.ridingLabelVoltage()} : odometer
                        ? new String[]{T.ridingLabelOdometer(), T.ridingLabelOdometerShort()} : new String[]{T.ridingLabelCurrent()};
                RidingValues.Reading r = v.reading(volts ? "voltage_v" : odometer ? "odometer_km" : "current_a", now);
                if (r == null) { none(s); break; }
                // The odometer as Home shows it: the raw reading plus anything carried over from before a reset (OdometerCarry).
                double value = odometer ? RidingFocus.distance(service == null ? r.value : service.shownOdometerKm(r.value), units) : r.value;
                split(s, Fmt.quantity(Fmt.decimalNumber(Locale.US, value, 1),
                        Fmt.unit(volts ? UnitCode.VOLT : odometer ? distanceUnit(units) : UnitCode.AMP)));
                if (r.stale) dim(s);
                break;
            }
            case RidingLayout.BATTERY_TEMPERATURE: {
                s.rungs = new String[]{T.ridingLabelBatteryTemperature(), T.ridingLabelBatteryTemperatureShort()};
                RidingValues.Reading r = v.reading("temperature_c", now);
                if (r == null) { none(s); break; }
                // No preference reads as Celsius, as everywhere else.
                Formatted temperature = DisplayTemperature.quantity(r.value, preferences.getString("temperature_unit", null), 0);
                if (temperature == null) { none(s); break; }
                split(s, temperature);
                if (r.stale) dim(s);
                break;
            }
            case RidingLayout.DRIVE_MODE: {
                s.rungs = new String[]{T.ridingLabelDriveMode(), T.ridingLabelDriveModeShort()};
                String mode = mode(service == null ? null : service.ble);
                if (mode == null) { none(s); break; }
                s.main = mode;
                s.spoken = mode;
                break;
            }
            case RidingLayout.CLOCK: {
                s.rungs = new String[]{T.ridingLabelClock()};
                s.main = DisplayTime.clock(host.activity(), preferences, System.currentTimeMillis());
                s.spoken = s.main.toString();
                showSeconds(s);
                break;
            }
            case RidingLayout.POWER: {
                String name = powerName();
                s.rungs = new String[]{name};
                RidingValues.Power p = v.shownPower(now);
                if (p.watts == null) { none(s); break; }
                split(s, Fmt.quantity(Fmt.integerNumber(Math.round(p.watts)), Fmt.unit(UnitCode.WATT)));
                if (p.direction == RidingValues.Direction.REGEN && p.watts < 0) s.color = ui.ok;
                if (RidingPowerCue.applies(p.direction)) {
                    // Its label climbs the same ladder as the readout's caption; Cell.show applies the rung it lands on.
                    s.rungs = new String[]{powerDirectionUnknown(), RidesScreen.directionUnconfirmedChip(), name};
                    s.spokenName = name;
                    s.spokenNote = powerDirectionUnknown();
                    s.inferredWatts = p.watts;
                    s.color = ui.muted;
                }
                break;
            }
            case RidingLayout.GPS_ACCURACY: {
                s.rungs = new String[]{T.ridingLabelGpsAccuracy(), T.ridingLabelGpsAccuracyShort()};
                // Read only: asking never starts GPS or keeps it awake. A fix older than 10 s reads as no fix.
                GpsAccuracy.Reading r = service == null ? GpsAccuracy.reading(false, null, null, now) : service.gpsAccuracy(now);
                if (r.state == GpsAccuracy.State.FIX) {
                    boolean feet = GpsAccuracy.feet(units);
                    split(s, GpsAccuracyText.value(GpsAccuracy.shown(r.metres, feet), GpsAccuracy.unit(feet)));
                } else {
                    // A state steps down to the no-reading dash where its words won't fit: a chip that would step aside
                    // shows the dash (fitChips), and a tile shows it before the words would draw smaller than in a chip.
                    // Spoken, it's always the whole state.
                    s.main = GpsAccuracyText.state(r.state);
                    s.mainShort = GpsAccuracyText.compact(r.state);
                    s.shortMinPx = ui.dp(GpsAccuracyText.STATE_MIN_SP * Math.min(ui.textScale, labelCap));
                    s.spoken = s.main.toString();
                    dim(s);
                }
                break;
            }
            default: none(s); break;
        }
        return s;
    }

    /**
     * The widest values a reading can show, as shown() would show them, with 8 for every figure (callers set the
     * figures to the font's widest: RidingChipFit.widened). The fit and sizes are worked out from these, never from the
     * value on show, so they don't change while riding (a tester, Nov 14). The names around the values are the rider's
     * units, clock format, temperature unit and language, so a change of any of them gives other samples.
     *
     * chip: for a chip, which adds the states a reading shows in words ("Almost empty", a GPS state) and reserves the
     * widest value a supported scooter can show, each bound below with where it comes from; a wider value is kept when
     * it comes (RidingChipFit.Reserve), so the chip widens for it once. Without chip (the highlight, which has no such net and
     * where a state may simply draw smaller) the states are left out and the speeds keep RidingHighlightSize's samples.
     */
    private List<Shown> samples(String content, String units, boolean chip) {
        return samples(content, units, chip, false);
    }

    /**
     * samples, or with usual a chip's usual values (the owner, Nov 14) for the readings that have them
     * (RidingLayout.chipHasUsualRoom): two figures for efficiency, Volt's range and GPS accuracy, and battery
     * temperature's usual range in the rider's unit, with no "Almost empty". A value past them widens the chip once
     * (RidingChipFit.Reserve). Any other reading's samples are the same either way.
     */
    private List<Shown> samples(String content, String units, boolean chip, boolean usual) {
        usual = usual && chip && RidingLayout.chipHasUsualRoom(content);
        List<Shown> out = new ArrayList<>();
        switch (content) {
            case RidingLayout.SPEED: {
                Shown s = new Shown();
                UnitCode unit = speedUnit(units);
                s.main = Fmt.integer(888);
                if (layout.on(RidingLayout.TENTHS)) s.fraction = decimalSeparator() + Fmt.integer(8);
                s.suffix = unit.symbol();
                s.spoken = T.fmtQuantity(Fmt.decimal(Locale.US, RidingHighlightSize.SPEED_SAMPLE, 1), unit.symbol());
                out.add(s);
                break;
            }
            case RidingLayout.RANGE_AT_PACE: case RidingLayout.RANGE_SCOOTER: case RidingLayout.RANGE_VOLT: {
                // Only what RidingFocus.range can give this content (RidingFocus.kinds): Scooter's range never reads "Almost
                // empty", and reserving it dropped another chip for the whole ride (the council on #493). Three whole
                // figures, as before: the scooter sends its range in one byte (Telemetry remaining_range_km, 0 to 255 km).
                // Volt's range alone has a usual room (the owner, Nov 14): "≈ 88", no "Almost empty"; past it the chip widens
                // once to these.
                List<RidingFocus.RangeKind> kinds = RidingFocus.kinds(content);
                Formatted unit = Fmt.unit(distanceUnit(units)), whole = Fmt.decimalNumber(Locale.US, usual ? RidingChipFit.USUAL_TWO_FIGURES : 888, 0);
                // The scooter's figure: a whole number, unmarked (RidingFocus.scooter).
                if (kinds.contains(RidingFocus.RangeKind.SCOOTER)) out.add(sample(Fmt.quantity(whole, unit)));
                // Volt's figure: an approximate whole number (RidingFocus.volt, and Range at this pace's NO_HISTORY).
                if (kinds.contains(RidingFocus.RangeKind.VOLT)) out.add(sample(Fmt.quantity(Fmt.compose(T.RIDING_APPROX, whole), unit)));
                // Range at this pace: whole or to a tenth, approximate or not (RangeReadout); the approximate ones are the wider.
                if (kinds.contains(RidingFocus.RangeKind.AT_PACE))
                    for (int decimals = 0; decimals <= 1; decimals++) {
                        Formatted number = Fmt.decimalNumber(Locale.US, decimals == 0 ? 888 : 88.8, decimals);
                        out.add(sample(Fmt.quantity(Fmt.compose(T.RIDING_APPROX, number), unit)));
                    }
                if (chip && !usual && kinds.contains(RidingFocus.RangeKind.ALMOST_EMPTY)) out.add(word(T.ridingRangeAlmostEmpty()));
                break;
            }
            case RidingLayout.BATTERY:
                out.add(sample(Fmt.percent(Fmt.integerNumber(RidingHighlightSize.BATTERY_SAMPLE))));
                break;
            case RidingLayout.TRIP:
                // Bound: 999.9 km or mi since riding mode opened. A full charge takes a supported scooter at most 255 km (its
                // own range estimate is one byte, Telemetry remaining_range_km), so a longer trip needs four charges in one go.
                out.add(sample(Fmt.quantity(Fmt.decimalNumber(Locale.US, 888.8, 1), Fmt.unit(distanceUnit(units)))));
                break;
            case RidingLayout.RIDE_TIME: case RidingLayout.RECORDING_TIME:
                out.add(word(clock(RidingHighlightSize.STOPWATCH_SAMPLE_MS)));
                break;
            case RidingLayout.AVERAGE_SPEED: case RidingLayout.MAX_SPEED:
                // Bound (chips): 99.9 km/h or mph. The fastest Top speed any supported scooter offers is 70 km/h (43.5 mph;
                // ModelRegistry SPEED_25_70), so a speed needs a third whole figure only past 100 km/h. The highlight keeps 888.8.
                out.add(sample(Fmt.quantity(Fmt.decimalNumber(Locale.US, chip ? 88.8 : RidingHighlightSize.SPEED_SAMPLE, 1), Fmt.unit(speedUnit(units)))));
                break;
            case RidingLayout.EFFICIENCY:
                // Bound kept: a sign and three figures. Volt's own gates allow more (RidingValues.efficiency: 30 s over at least
                // EFFICIENCY_MIN_KM, 0.02 km, at up to PowerScale's 6000 W draw or 3000 W regen), so nothing justifies fewer.
                // Its usual room (the owner, Nov 14) is a sign and two figures; past that the chip widens once to this bound.
                out.add(sample(Fmt.quantity(Fmt.integerNumber(usual ? -RidingChipFit.USUAL_TWO_FIGURES : -888),
                        Fmt.unitText(T.ridingUnitWhPer(distanceUnit(units).symbol())))));
                break;
            case RidingLayout.RIDE_ENERGY:
                // Bound kept: four figures. It counts every Wh since riding mode opened, and nothing in the code bounds a
                // supported pack's size (only the UT5 MAX's is known), so nothing justifies three.
                out.add(sample(Fmt.quantity(Fmt.integerNumber(8888), Fmt.unit(UnitCode.WATT_HOUR))));
                break;
            case RidingLayout.VOLTAGE:
                out.add(sample(Fmt.quantity(Fmt.decimalNumber(Locale.US, 88.8, 1), Fmt.unit(UnitCode.VOLT))));
                break;
            case RidingLayout.CURRENT:
                out.add(sample(Fmt.quantity(Fmt.decimalNumber(Locale.US, -88.8, 1), Fmt.unit(UnitCode.AMP))));
                break;
            case RidingLayout.ODOMETER:
                // Bound kept: five whole figures. The ride report's 32-bit field (Telemetry odometer_km) and OdometerCarry
                // reach past 10,000 km, which a commuter's scooter can.
                out.add(sample(Fmt.quantity(Fmt.decimalNumber(Locale.US, 88888.8, 1), Fmt.unit(distanceUnit(units)))));
                break;
            case RidingLayout.BATTERY_TEMPERATURE:
                // Usual: the pack's usual range, converted to the rider's unit (three figures in °F).
                for (double celsius : usual ? new double[]{RidingChipFit.USUAL_PACK_LOW_C, RidingChipFit.USUAL_PACK_HIGH_C} : new double[]{-88, 88}) {
                    Formatted t = DisplayTemperature.quantity(celsius, preferences.getString("temperature_unit", null), 0);
                    if (t != null) out.add(sample(t));
                }
                break;
            case RidingLayout.DRIVE_MODE: {
                // The words this scooter's modes can show (raw codes never show: mode()).
                BleController ble = service == null ? null : service.ble;
                int product = ble == null ? 0 : ModelRegistry.driveModeLabelProduct(ble.descriptor());
                for (double code : new double[]{2, 3, 5, 11}) {
                    String label = Telemetry.drivingModeLabel(product, code);
                    if (label != null && !Telemetry.rawReading(null, label)) out.add(word(label));
                }
                String now = mode(ble);
                if (now != null) out.add(word(now));
                break;
            }
            case RidingLayout.CLOCK: {
                java.util.Calendar day = java.util.Calendar.getInstance();
                for (int[] t : RidingHighlightSize.CLOCK_SAMPLES) {
                    day.set(java.util.Calendar.HOUR_OF_DAY, t[0]);
                    day.set(java.util.Calendar.MINUTE, t[1]);
                    day.set(java.util.Calendar.SECOND, t[2]);
                    long wall = day.getTimeInMillis();
                    Shown s = word(DisplayTime.clock(host.activity(), preferences, wall));
                    if (clockSeconds) {
                        String[] time = DisplayTime.clockSeconds(host.activity(), preferences, wall);
                        s = word(time[0]);
                        s.seconds = true;
                        s.mainShort = time[1];
                    }
                    out.add(s);
                }
                break;
            }
            case RidingLayout.POWER:
                // Bound kept: a sign and four figures, as Volt's own limits allow (RidingValues.PowerScale: 6000 W draw, 3000 W regen).
                out.add(sample(Fmt.quantity(Fmt.integerNumber(-8888), Fmt.unit(UnitCode.WATT))));
                break;
            case RidingLayout.GPS_ACCURACY: {
                boolean feet = GpsAccuracy.feet(units);
                out.add(sample(GpsAccuracyText.value(usual ? RidingChipFit.USUAL_TWO_FIGURES : 888, GpsAccuracy.unit(feet))));
                if (chip)
                    for (GpsAccuracy.State state : GpsAccuracy.State.values())
                        if (state != GpsAccuracy.State.FIX) {
                            Shown s = word(GpsAccuracyText.state(state));
                            s.mainShort = GpsAccuracyText.compact(state);
                            out.add(s);
                        }
                break;
            }
            default: break;
        }
        // Every reading can show the no-reading dash.
        out.add(word(T.ridingNoValue()));
        return out;
    }

    /** A reading's widest values in figures (samples without the dash, which draws at half size and never grows). */
    private List<Shown> widest(String content, String units) {
        List<Shown> out = new ArrayList<>();
        for (Shown s : samples(content, units, false)) if (!TextUtils.equals(s.main, T.ridingNoValue())) out.add(s);
        return out;
    }

    private static Shown sample(Formatted f) {
        Shown s = new Shown();
        split(s, f);
        return s;
    }

    private static Shown word(CharSequence text) {
        Shown s = new Shown();
        s.main = text;
        s.spoken = text.toString();
        return s;
    }

    private void none(Shown s) {
        s.prefix = "";
        s.main = T.ridingNoValue();
        s.fraction = "";
        s.color = ui.dim;
        s.unitColor = ui.dim;
        s.spoken = null;
    }

    private void dim(Shown s) { s.color = ui.dim; s.unitColor = ui.dim; }

    /** A formatted quantity in its parts: the number large, the text before and after it small. */
    private static void split(Shown s, Formatted f) {
        String text = f.toString();
        if (f.numbers() == 0) { s.main = text; s.spoken = text; return; }
        int start = f.numberStart(f.numbers() - 1), end = f.numberEnd(f.numbers() - 1);
        s.prefix = text.substring(0, start);
        s.main = text.substring(start, end);
        s.suffix = text.substring(end);
        s.spoken = text;
    }

    private String units() { return preferences.getString("units", "mi"); }
    private static double speedIn(double kmh, String units) { return RidingFocus.distance(kmh, units); }
    private static UnitCode speedUnit(String units) { return "km".equals(units) ? UnitCode.KMH : UnitCode.MPH; }
    private static UnitCode distanceUnit(String units) { return "km".equals(units) ? UnitCode.KM : UnitCode.MI; }
    private static String decimalSeparator() {
        return String.valueOf(DecimalFormatSymbols.getInstance(Fmt.locale(Locale.US)).getDecimalSeparator());
    }

    private static String clock(long ms) { return RidingFocus.clockText(ms); }

    private float labelSp(float sp) { return sp * Math.min(ui.textScale, labelCap) / ui.textScale; }

    private LinearLayout column() {
        LinearLayout l = new LinearLayout(host.activity());
        l.setOrientation(LinearLayout.VERTICAL);
        return l;
    }
    private LinearLayout row() {
        LinearLayout l = new LinearLayout(host.activity());
        l.setOrientation(LinearLayout.HORIZONTAL);
        return l;
    }
    private void divider(LinearLayout parent) {
        View line = new View(host.activity());
        line.setBackgroundColor(ui.outline);
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(-1, Math.max(1, ui.dp(1)));
        p.topMargin = ui.dp(6);
        p.bottomMargin = ui.dp(8);
        parent.addView(line, p);
        chrome.add(line);
    }
    private GradientDrawable disc() {
        GradientDrawable d = new GradientDrawable();
        d.setShape(GradientDrawable.OVAL);
        d.setColor(ui.dark ? ui.surface : ui.raised);
        return d;
    }
    private static GradientDrawable oval(int color) {
        GradientDrawable d = new GradientDrawable();
        d.setShape(GradientDrawable.OVAL);
        d.setColor(color);
        return d;
    }

    // Views.

    /** One reading: its laddered label over its big number; the battery row adds its segments beside the number. */
    private final class Cell extends LinearLayout {
        final String content;
        final Label label;
        final NumberView number;
        private LinearLayout line;
        /** A battery gauge beside or under the number, shown while the cell shows the battery. */
        private BatteryGauge gauge;
        /** How a moved battery's gauge sits here, when it comes and goes with the room; null for Halo's and Trace's tiles. */
        private RidingFocus.Gauge fit;
        private float[] referenceEms;
        /** The big number's largest size, px, for the highlight, which may grow up to it (RidingHighlightSize); 0 for the rest. */
        private float growCapPx;
        Cell(String content, float maxSp, boolean unitBelow) {
            super(host.activity());
            this.content = content;
            setOrientation(VERTICAL);
            setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);
            setFocusable(true);
            label = new Label();
            label.rungChanged = () -> { if (!closed) show(SystemClock.elapsedRealtime(), units()); };
            addView(label, new LayoutParams(-1, -2));
            number = new NumberView(maxSp, unitBelow);
            LayoutParams p = new LayoutParams(-1, 0, 1);
            p.topMargin = ui.dp(2);
            addView(number, p);
        }
        /**
         * The battery's gauge for this spot, only while this cell shows the battery, so another reading
         * keeps the cell's full size. It starts gone and onMeasure shows it where the number can spare the room.
         */
        void fitGauge(RidingFocus.Gauge kind) {
            if (!RidingLayout.BATTERY.equals(content)) return;
            fit = kind;
            if (kind == RidingFocus.Gauge.BESIDE)
                addBeside(new Segments(), new LayoutParams(0, ui.dp(RidingFocus.SEGMENTS_HEIGHT_DP), RidingFocus.SEGMENTS_WEIGHT));
            else if (kind == RidingFocus.Gauge.STRIP_BELOW) addBelow(new Segments(), RidingFocus.STRIP_HEIGHT_DP);
            else addBelow(new Meter(), RidingFocus.BAR_HEIGHT_DP);
            ((View) gauge).setVisibility(GONE);
        }
        @Override protected void onMeasure(int widthSpec, int heightSpec) {
            super.onMeasure(widthSpec, heightSpec);
            // Only the exact pass decides: a provisional pass mustn't flip the gauge and ask for another layout.
            if (fit == null || MeasureSpec.getMode(widthSpec) != MeasureSpec.EXACTLY || MeasureSpec.getMode(heightSpec) != MeasureSpec.EXACTLY) return;
            View view = (View) gauge;
            boolean shown = view.getVisibility() == VISIBLE;
            float density = getResources().getDisplayMetrics().density;
            // Beside, read the row's own size: a row answered from its measure cache leaves the number's size from an earlier, shorter pass.
            int boxWidth = line != null ? line.getMeasuredWidth() : number.getMeasuredWidth();
            int boxHeight = line != null ? line.getMeasuredHeight() : number.getMeasuredHeight();
            if (shown && fit != RidingFocus.Gauge.BESIDE) boxHeight += view.getMeasuredHeight() + ui.dp(RidingFocus.BELOW_GAP_DP);
            if (referenceEms == null) referenceEms = number.referenceEms();
            boolean wanted = RidingFocus.gaugeFits(fit, boxWidth / density, boxHeight / density, number.maxPx / density, referenceEms[0], referenceEms[1]);
            if (wanted == shown) return;
            view.setVisibility(wanted ? VISIBLE : GONE);
            super.onMeasure(widthSpec, heightSpec);
        }
        /** A battery gauge beside the number (Focus's segments). */
        void addBeside(BatteryGauge extra, LayoutParams size) {
            removeView(number);
            line = new LinearLayout(host.activity());
            line.setOrientation(HORIZONTAL);
            line.setGravity(Gravity.CENTER_VERTICAL);
            line.addView(number, new LayoutParams(0, -1, 1));
            size.setMarginStart(ui.dp(14));
            line.addView((View) extra, size);
            LayoutParams p = new LayoutParams(-1, 0, 1);
            p.topMargin = ui.dp(2);
            addView(line, p);
            gauge = extra;
        }
        /** The number's top in this cell once measured, px: what's above it laid out as this column lays it out. */
        int numberTop() {
            View holder = line != null ? line : number;
            int y = getPaddingTop();
            for (int i = 0; i < getChildCount(); i++) {
                View child = getChildAt(i);
                LayoutParams p = (LayoutParams) child.getLayoutParams();
                if (child == holder) return y + p.topMargin;
                if (child.getVisibility() != GONE) y += p.topMargin + child.getMeasuredHeight() + p.bottomMargin;
            }
            return y;
        }
        /** A battery gauge under the number (Halo's bar). */
        void addBelow(BatteryGauge extra) { addBelow(extra, RidingFocus.BAR_HEIGHT_DP); }
        /** A gauge straight under the number, above whatever else the cell holds. */
        void addBelow(BatteryGauge extra, int heightDp) {
            LayoutParams p = new LayoutParams(-1, ui.dp(heightDp));
            p.topMargin = ui.dp(RidingFocus.BELOW_GAP_DP);
            addView((View) extra, indexOfChild(number) + 1, p);
            gauge = extra;
        }
        /** A rounded card behind the cell (Halo's and Trace's tiles). */
        void card() {
            setBackground(ui.shape(cardColor(), 20, 0));
            setPadding(ui.dp(14), ui.dp(10), ui.dp(14), ui.dp(10));
            // A tall card keeps its number at its middle, not stranded under the name.
            number.middle = true;
        }
        /** No name above the number: the ring and the big speed speak for themselves (spoken names stay). */
        void hideLabel() { label.setVisibility(GONE); }
        /**
         * The frame's highlight: its number may grow into room its spot has spare, never past the big number's largest
         * size (RidingHighlightSize), for the readings whose widest value is known.
         */
        void grows(Cell bigCell) { growCapPx = bigCell.number.maxPx; }
        /** The name beside the number on one line, as in Halo's strip. */
        void inline() {
            setOrientation(HORIZONTAL);
            setGravity(Gravity.CENTER_VERTICAL);
            label.setLayoutParams(new LayoutParams(0, -2, .9f));
            LayoutParams p = new LayoutParams(0, -1, 1.1f);
            p.setMarginStart(ui.dp(8));
            number.setLayoutParams(p);
            number.middle = true;
        }
        /** Range at this pace's "?" while Volt is still learning, or null. */
        private LearningCue cue;
        private RangeLearning.Why learning = RangeLearning.Why.NONE;
        private String learningTitle;
        /** Shows or drops the "?" at the name's upper right; while it shows, a tap on the reading explains it. */
        private void learning(Shown s) {
            learning = s.learning;
            learningTitle = s.rungs.length > 0 ? s.rungs[0] : null;
            boolean wanted = learning != RangeLearning.Why.NONE;
            if (cue != null) cue.why = learning;
            if (wanted == (cue != null)) return;
            if (wanted) {
                cue = new LearningCue(this, null);
                cue.why = learning;
                cues.add(cue);
                label.setPaddingRelative(0, 0, cue.room(), 0);
                label.fit();
                setOnClickListener(v -> learningTap(learning, learningTitle));
            } else {
                cue.dispose();
                cues.remove(cue);
                cue = null;
                label.setPaddingRelative(0, 0, 0, 0);
                label.fit();
                setOnClickListener(null);
                setClickable(false);
            }
        }
        void show(long now, String units) {
            Shown s = shown(content, now, units);
            learning(s);
            label.set(s.icon, s.inferredWatts != null, s.rungs);
            if (s.inferredWatts != null) {
                int rung = RidingPowerCue.rungOfLabel(label.picked);
                split(s, Fmt.quantity(Fmt.integerNumber(Math.round(RidingPowerCue.shownWatts(s.inferredWatts, RidingValues.Direction.REGEN_INFERRED, rung))), Fmt.unit(UnitCode.WATT)));
            }
            number.clock(s.seconds, s.mainShort, s.shortMinPx > 0 ? s.shortMinPx : ui.dp(RidingClockSeconds.MARKER_MIN_DP));
            if (growCapPx > 0) number.growWith(RidingHighlightSize.grows(content) ? widest(content, units) : null, growCapPx);
            number.set(s.prefix, s.main, s.fraction, s.suffix, s.color, s.unitColor);
            String name = s.name();
            setContentDescription(spokenReading(name, s.spoken == null ? null : s.spokenFull()));
            if (gauge != null) {
                boolean battery = RidingLayout.BATTERY.equals(content);
                if (fit == null) ((View) gauge).setVisibility(battery ? VISIBLE : INVISIBLE);
                if (battery) gauge.set(s.percent, s.band, s.color == ui.dim);
            }
        }
        @Override public void onInitializeAccessibilityNodeInfo(android.view.accessibility.AccessibilityNodeInfo info) {
            super.onInitializeAccessibilityNodeInfo(info);
            String now = spokenNow(content);
            if (now != null) info.setContentDescription(now);
            if (cue == null) return;
            String explain = T.ridingRangeLearningOpen();
            info.addAction(new android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_CLICK, explain));
        }
    }

    /**
     * Range at this pace's "?" while Volt is still learning (RangeLearning; owner, Dec 7 2026): a hollow blue circle with a
     * blue "?" at the name's upper right and, while it rings, two concentric rings that grow out of it and fade, with the
     * odometer carry-over cue's timing and easing (OdometerAttention). Drawn in the frame's overlay, so the name and number
     * keep their places and the rings may reach past the cell's top; the name gives up room() at its end for it. It drifts
     * and dims with the frame and the name.
     *
     * Where the name is hidden (Halo's and Trace's big reading) it sits at the upper right of the value instead, and on a
     * chip just after the chip's dash, sized from the chip's name (council 2.0.8 P3).
     */
    private final class LearningCue extends Drawable implements android.view.ViewTreeObserver.OnGlobalLayoutListener {
        /** The cell or the chip it belongs to (the other is null). */
        final Cell cell;
        final Chip chip;
        /** Why it shows: its owner's RangeLearning.Why, kept current on every refresh. */
        RangeLearning.Why why = RangeLearning.Why.NONE;
        boolean ringing;
        private float progress, cx, cy, radius, reach;
        /** Placed: where it was drawn last, for the validation (and draw's own check). */
        boolean placed;
        /** Which anchor it was last placed against (the validation reads it): BY_NAME, BY_VALUE or BY_CHIP, 0 when not placed. */
        int placedBy;
        static final int BY_NAME = 1, BY_VALUE = 2, BY_CHIP = 3;
        /** The view whose fade it follows: the name (the chrome dims it), the value, or the chip. */
        private View alphaFrom;
        private final Paint circle = new Paint(Paint.ANTI_ALIAS_FLAG), mark = new Paint(Paint.ANTI_ALIAS_FLAG), ring = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Rect at = new Rect(), letters = new Rect();
        private final Path question = new Path();
        LearningCue(Cell cell, Chip chip) {
            this.cell = cell;
            this.chip = chip;
            radius = cell != null ? cell.label.getTextSize() * .5f : chip.name.getTextSize() * .5f;
            float stroke = Math.max(1, ui.dp(1.5f));
            circle.setColor(ui.blue);
            circle.setStyle(Paint.Style.STROKE);
            circle.setStrokeWidth(stroke);
            ring.setColor(ui.blue);
            ring.setStyle(Paint.Style.STROKE);
            ring.setStrokeWidth(stroke);
            mark.setColor(ui.blue);
            mark.setStyle(Paint.Style.STROKE);
            mark.setStrokeCap(Paint.Cap.ROUND);
            mark.setStrokeJoin(Paint.Join.ROUND);
            // The question mark, drawn in a 24-unit square (no text, so no font or language decides its shape): a hook,
            // its stem, and the dot below.
            question.addArc(new RectF(8.2f, 4.6f, 15.8f, 12.2f), 180, 225);
            question.quadTo(12, 12.4f, 12, 14.6f);
            frame.getOverlay().add(this);
            frame.getViewTreeObserver().addOnGlobalLayoutListener(this);
        }
        /** The rings reach this many radii: a little short of the odometer cue's, so they stay off most of the name. */
        static final float RING_REACH = 2.4f;
        /** The room the name leaves at its end: the circle and a gap either side. */
        int room() { return Math.round(2 * radius + ui.dp(12)); }
        /** The room a chip's value leaves after it at a name size, px: a gap and the circle (the chip's own padding follows). */
        static final int CHIP_GAP_DP = 6;
        void dispose() {
            frame.getViewTreeObserver().removeOnGlobalLayoutListener(this);
            frame.getOverlay().remove(this);
        }
        @Override public void onGlobalLayout() { place(); }
        /**
         * Just past the end of the name's line, its centre a little above the middle of the name's capitals; with the name
         * hidden, at the upper right of the value as drawn; on a chip, just after its dash, at the dash's height.
         */
        void place() {
            boolean inside = cell != null && cell.label.isShown() ? placeByName() : cell != null ? placeByValue() : placeOnChip();
            if (!inside) { placed = false; placedBy = 0; setBounds(0, 0, 0, 0); return; }
            float room = Math.min(Math.min(cx, frame.getWidth() - cx), Math.min(cy, frame.getHeight() - cy)) - ring.getStrokeWidth();
            reach = Math.max(radius, Math.min(radius * RING_REACH, room));
            int r = (int) Math.ceil(reach + ring.getStrokeWidth() + 1);
            placed = true;
            placedBy = cell == null ? BY_CHIP : cell.label.isShown() ? BY_NAME : BY_VALUE;
            setBounds((int) Math.floor(cx) - r, (int) Math.floor(cy) - r, (int) Math.ceil(cx) + r, (int) Math.ceil(cy) + r);
            invalidateSelf();
        }
        /** Where a view is in the frame, into at; false when it's not shown or not in the frame. */
        private boolean located(View view) {
            at.set(0, 0, 0, 0);
            if (!view.isShown()) return false;
            try { frame.offsetDescendantRectToMyCoords(view, at); return true; } catch (IllegalArgumentException gone) { return false; }
        }
        private boolean placeByName() {
            TextView label = cell.label;
            android.text.Layout layout = label.getLayout();
            if (layout == null || layout.getLineCount() == 0 || !located(label)) return false;
            radius = label.getTextSize() * .5f;
            alphaFrom = label;
            boolean rtl = label.getLayoutDirection() == View.LAYOUT_DIRECTION_RTL;
            float gap = ui.dp(6);
            float left = label.getTotalPaddingLeft() + layout.getLineLeft(0), right = label.getTotalPaddingLeft() + layout.getLineRight(0);
            // The top of the name's first letter (an icon alone: most of the way up its line).
            CharSequence name = label.getText();
            float top = label.getPaint().ascent() * .72f;
            if (name.length() > 0) { label.getPaint().getTextBounds(name.toString(), 0, 1, letters); top = letters.top; }
            cx = at.left + (rtl ? left - gap - radius : right + gap + radius);
            cy = at.top + label.getTotalPaddingTop() + layout.getLineBaseline(0) + top + radius * .15f;
            return true;
        }
        /** Halo's and Trace's big reading hide their name: the "?" sits at the upper right of the value as last drawn. */
        private boolean placeByValue() {
            NumberView number = cell.number;
            if (!number.drawn || !located(number)) return false;
            radius = cell.label.getTextSize() * .5f;
            alphaFrom = number;
            cx = at.left + number.drawnRight + ui.dp(6) + radius;
            cy = at.top + number.drawnTop - radius * .35f;
            return true;
        }
        /** A chip: just after its value (the dash), centred on the dash, in the room its value leaves (Chip.learning). */
        private boolean placeOnChip() {
            TextView text = chip.text;
            android.text.Layout layout = text.getLayout();
            if (layout == null || layout.getLineCount() == 0 || text.length() == 0 || !located(text)) return false;
            radius = chip.name.getTextSize() * .5f;
            alphaFrom = chip;
            boolean rtl = text.getLayoutDirection() == View.LAYOUT_DIRECTION_RTL;
            float gap = ui.dp(CHIP_GAP_DP);
            float left = text.getTotalPaddingLeft() + layout.getLineLeft(0), right = text.getTotalPaddingLeft() + layout.getLineRight(0);
            text.getPaint().getTextBounds(text.getText().toString(), 0, text.length(), letters);
            cx = at.left + (rtl ? left - gap - radius : right + gap + radius);
            cy = at.top + text.getTotalPaddingTop() + layout.getLineBaseline(0) + letters.exactCenterY();
            return true;
        }
        void frame(float progress) {
            this.progress = progress;
            if (placed) invalidateSelf();
        }
        @Override public void draw(Canvas canvas) {
            if (!placed) return;
            float alpha = alphaFrom == null ? 1 : alphaFrom.getAlpha();
            if (ringing) for (float p : new float[]{progress, (progress + .5f) % 1}) {
                ring.setAlpha(Math.round(255 * alpha * .8f * OdometerAttention.ringAlpha(p)));
                canvas.drawCircle(cx, cy, OdometerAttention.ringRadius(radius, reach, p), ring);
            }
            circle.setAlpha(Math.round(255 * alpha));
            mark.setAlpha(Math.round(255 * alpha));
            canvas.drawCircle(cx, cy, radius, circle);
            float unit = radius * 1.75f / 24;
            canvas.save();
            canvas.translate(cx - 12 * unit, cy - 12 * unit);
            canvas.scale(unit, unit);
            mark.setStrokeWidth(2.6f);
            mark.setStyle(Paint.Style.STROKE);
            canvas.drawPath(question, mark);
            mark.setStyle(Paint.Style.FILL);
            canvas.drawCircle(12, 18.6f, 1.6f, mark);
            canvas.restore();
        }
        @Override public void setAlpha(int alpha) { }
        @Override public void setColorFilter(ColorFilter filter) { circle.setColorFilter(filter); mark.setColorFilter(filter); ring.setColorFilter(filter); }
        @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
    }

    /**
     * The "?"s' rings: they pulse until the rider first opens the sheet, only while stopped (the tune disc's gate), never
     * with animations off (Reduce motion, Remove animations), and only while Volt is on screen. One animator drives every
     * ringing cue.
     */
    private void showCues(boolean stopped) {
        boolean seen = preferences.getBoolean(RangeLearning.SEEN_KEY, false), motion = Ui.endlessMotionEnabled(), any = false;
        for (LearningCue cue : cues) {
            boolean ringing = RangeLearning.rings(cue.why, seen, stopped, motion, cuesInSight);
            if (ringing != cue.ringing) { cue.ringing = ringing; cue.invalidateSelf(); }
            any |= ringing;
        }
        if (!any) { stopCuePulse(); return; }
        if (learningPulse != null) return;
        ValueAnimator pulse = ValueAnimator.ofFloat(0, 1);
        pulse.setDuration(OdometerAttention.RING_MS);
        pulse.setRepeatCount(ValueAnimator.INFINITE);
        pulse.setInterpolator(new android.view.animation.LinearInterpolator());
        pulse.addUpdateListener(a -> {
            if (closed) { a.cancel(); return; }
            float progress = a.getAnimatedFraction();
            for (LearningCue cue : cues) cue.frame(progress);
        });
        learningPulse = pulse;
        pulse.start();
    }

    private void stopCuePulse() {
        if (learningPulse != null) learningPulse.cancel();
        learningPulse = null;
    }

    /**
     * A tap on Range at this pace while it carries its "?": only while stopped (the tune disc's gate) and below the
     * sheet's close speed, read live (RangeLearning.opens), it opens the sheet that says what's missing. The first time
     * stops the rings for good. The speed is the sheet's close rule's (liveKmh, the faster speed included; it starts over
     * here, a fresh faster speed included at every look) and the live one (the newest fresh push, or the
     * faster speed shown while fresh when higher), so a tap while pulling away neither flashes the sheet nor retires the
     * cue (review of #1022, F03).
     */
    private void learningTap(RangeLearning.Why why, String title) {
        if (closed || host.activity() == null || learningSheet != null || sheet != null) return;
        long now = SystemClock.elapsedRealtime();
        boolean stopped = controlsShown(now);
        BleController ble = service == null ? null : service.ble;
        Double kmh = ble == null || !ble.connected() ? null : RidingFrames.tapKmh(liveKmh(),
                RidingValues.gateKmh(ble.telemetry.liveSpeedKmh(now), ble.fastSpeedKmh(), ble.fastSpeedMs(), null, -1, now));
        if (!RangeLearning.opens(why, stopped, kmh)) return;
        if (!preferences.getBoolean(RangeLearning.SEEN_KEY, false)) preferences.edit().putBoolean(RangeLearning.SEEN_KEY, true).apply();
        showCues(stopped);
        LinearLayout body = host.sheetContent(title != null ? title : T.ridingLabelRangeAtPace(), null, this::dismissLearning);
        body.setTag("riding_range_learning");
        List<String> lines = learningLines(why, units());
        for (int i = 0; i < lines.size(); i++) {
            TextView line = ui.text(lines.get(i), 15, false);
            line.setTextColor(i == 1 && why == RangeLearning.Why.LEARNING ? ui.text : ui.muted);
            line.setLineSpacing(ui.dp(3), 1);
            LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(-1, -2);
            p.bottomMargin = ui.dp(12);
            body.addView(line, p);
        }
        AlertDialog shown = host.showSheet(body);
        if (shown == null) return;
        learningSheet = shown;
        volumeKeys(shown);
        shown.setOnDismissListener(d -> { if (learningSheet == shown) learningSheet = null; });
    }

    /** The sheet's lines: why there's no Range at this pace yet, what's missing, and the 90-day window when rides aged out. */
    private List<String> learningLines(RangeLearning.Why why, String units) {
        List<String> out = new ArrayList<>();
        if (why == RangeLearning.Why.NO_POWER) { out.add(T.ridingRangeLearningNoPower()); return out; }
        out.add(T.ridingRangeLearningBody());
        RangeLearning.Gap gap = RangeLearning.gap(session.learning());
        int rides = gap.rides;
        CharSequence battery = Fmt.percent(Fmt.integerNumber(gap.batteryPoints));
        switch (gap.line) {
            case RIDES_AND_BATTERY: out.add(T.ridingRangeLearningRidesBattery(rides, rides, battery)); break;
            case RIDES: out.add(T.ridingRangeLearningRides(rides, rides)); break;
            case BATTERY: out.add(T.ridingRangeLearningBattery(battery)); break;
            case DISTANCE:
                out.add(T.ridingRangeLearningDistance(Fmt.quantity(Fmt.decimalNumber(Locale.US, RangeLearning.tenthsUp(gap.km, units), 1), Fmt.unit(distanceUnit(units)))));
                break;
            default: break;
        }
        int days = LearnedRangeEstimate.WINDOW_DAYS;
        if (gap.olderRides) out.add(T.ridingRangeLearningWindow(days, days));
        return out;
    }

    /** The volume buttons' setting now (the tune menu may change it while this screen shows). */
    private boolean volumeIgnored() {
        return RidingVolumeKeys.ignored(preferences.getString(RidingVolumeKeys.KEY, RidingVolumeKeys.NORMAL));
    }

    /**
     * A key event riding mode's window got (MainActivity.dispatchKeyEvent, or one of this screen's own sheets): true
     * keeps it from Android, so the volume doesn't change and Android's volume panel doesn't show (RidingVolumeKeys).
     * Only the two volume buttons are ever kept, and only while Ignored; in Normal riding mode just watches for a hold.
     */
    boolean volumeKey(android.view.KeyEvent event) {
        if (closed || !RidingVolumeKeys.volumeKey(event.getKeyCode())) return false;
        boolean ignored = volumeIgnored();
        boolean before = session.volumeOffer.pending();
        boolean keep = session.volumeOffer.key(ignored, event.getAction(), event.getKeyCode(), event.getRepeatCount(),
                event.getDownTime(), event.getEventTime(), volume.level());
        armVolumeHold();
        if (!before && session.volumeOffer.pending()) offerVolume(controlsShown(SystemClock.elapsedRealtime()));
        return keep;
    }

    /** The no-repeats look, due HOLD_MS after the earliest press still down (none: nothing posted). */
    private void armVolumeHold() {
        long at = session.volumeOffer.checkAt();
        clockHandler.removeCallbacks(volumeHoldCheck);
        if (at >= 0) clockHandler.postAtTime(volumeHoldCheck, at + 1);
    }

    /** A press still down HOLD_MS after it went down, with no repeats seen: a hold all the same. */
    private void volumeHoldDue() {
        if (!closed && session.volumeOffer.check(SystemClock.uptimeMillis())) offerVolume(controlsShown(SystemClock.elapsedRealtime()));
    }

    /**
     * This screen's own sheets, and the dialogs the tune menu opens from them (MoreScreen.RidingSettingsMenu.keys), keep
     * the volume buttons as the screen does, so the setting holds while one is open.
     */
    private void volumeKeys(android.app.Dialog dialog) {
        dialog.setOnKeyListener(volumeKeyListener());
    }
    private android.content.DialogInterface.OnKeyListener volumeKeyListener() { return (d, code, event) -> volumeKey(event); }

    /**
     * The one-time question, once a held volume button made it owed: only while stopped (the tune disc's gate) and under
     * the tune menu's close speed by the live speed, after a close at speed only once the rider has really stopped
     * (RidingVolumeKeys.Offer.shows; council round 1, F06), with nothing else of Volt's open over riding mode and the
     * buttons not Ignored already (the tune menu may have set it), so it never needs a tap while riding. Every way in
     * (a refresh, a press, the hold's look) comes through here. The buttons keep working until it's answered (owner, Dec 9).
     */
    private void offerVolume(boolean stopped) {
        if (closed || !session.volumeOffer.shows(stopped, liveGateKmh(SystemClock.elapsedRealtime()), still())) return;
        if (volumeSheet != null || sheet != null || learningSheet != null
                || host.dialogShowing() || host.activity() == null || volumeIgnored()) return;
        LinearLayout body = host.sheetContent(T.ridingVolumeOfferTitle(), null, this::volumeOfferNotNow);
        body.setTag("riding_volume_offer");
        for (String text : new String[]{T.ridingVolumeOfferBody(), T.ridingVolumeOfferIgnoreBody()}) {
            TextView line = ui.text(text, 15, false);
            line.setTextColor(ui.muted);
            line.setLineSpacing(ui.dp(3), 1);
            LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(-1, -2);
            p.bottomMargin = ui.dp(12);
            body.addView(line, p);
        }
        TextView ignore = ui.button(T.ridingVolumeOfferIgnore(), this::volumeOfferIgnore);
        ignore.setTag("riding_volume_offer_ignore");
        body.addView(ignore);
        TextView notNow = ui.secondaryButton(T.ridingVolumeOfferNotNow(), this::volumeOfferNotNow);
        notNow.setTag("riding_volume_offer_not_now");
        body.addView(notNow);
        AlertDialog shown = host.showSheet(body);
        if (shown == null) return;
        volumeSheet = shown;
        volumeKeys(shown);
        // Back, a tap outside or the ×: the same as Not now, but only for this question (a rebuild's close keeps it owed).
        shown.setOnCancelListener(d -> { if (volumeSheet == shown) volumeOfferNotNow(); });
        shown.setOnDismissListener(d -> { if (volumeSheet == shown) volumeSheet = null; });
    }

    /** Ignore volume buttons: saved for every ride, the volume put back as it was before the held press, the slider shown. */
    private void volumeOfferIgnore() {
        if (closed || !session.volumeOffer.pending()) return;
        int before = session.volumeOffer.accepted();
        preferences.edit().putString(RidingVolumeKeys.KEY, RidingVolumeKeys.IGNORED).apply();
        if (before >= 0) volume.set(before);
        dismissVolumeOffer();
        // The slider shows on the screen built with the new setting.
        host.activity().getWindow().getDecorView().post(() -> { if (!closed) host.rebuild(); });
    }

    /** Not now (or the question closed by the rider): the buttons keep working, and this session doesn't ask again. */
    private void volumeOfferNotNow() {
        session.volumeOffer.declined();
        dismissVolumeOffer();
    }

    /** Closes the volume question if it's showing; what's owed stays as it is. */
    private void dismissVolumeOffer() {
        AlertDialog d = volumeSheet;
        volumeSheet = null;
        if (d != null && d.isShowing()) {
            try { d.dismiss(); } catch (IllegalArgumentException ignored) {}
        }
    }

    /** Closes the still-learning sheet if it's showing; safe while the activity is going away. */
    private void dismissLearning() {
        AlertDialog d = learningSheet;
        learningSheet = null;
        if (d != null && d.isShowing()) {
            try { d.dismiss(); } catch (IllegalArgumentException ignored) {}
        }
    }

    /**
     * Readings whose names share one presentation (RidingNameGroup): Halo's strip of small readings, and the
     * two tiles under its ring (not the full-width range above them, which decides alone). When one of them must fall back to its icon, every one that has an icon shows it,
     * so a word and an icon never sit side by side because one language's word is longer.
     */
    private static final class NameGroup {
        private final List<Label> members = new ArrayList<>();
        private final List<String> contents = new ArrayList<>();
        void add(Cell cell) {
            members.add(cell.label);
            contents.add(cell.content);
            cell.label.group = this;
        }
        /** Works out the group's choice from each member's own ladder and shows it on every member. */
        void settle() {
            int n = members.size();
            int[] fits = new int[n];
            String[] icons = new String[n];
            for (int i = 0; i < n; i++) {
                Label label = members.get(i);
                fits[i] = label.getVisibility() == View.VISIBLE ? label.fit : RidingNameGroup.UNMEASURED;
                icons[i] = label.groupIcon();
            }
            boolean shared = RidingNameGroup.icons(fits, icons, contents.toArray(new String[0]));
            for (Label label : members) label.apply(shared);
        }
    }

    /**
     * A reading's name on the narrow-label ladder: the first rung that fits at full size, then its icon
     * alone when one is named, never a smaller or broken word. In a NameGroup, icon or name is the group's choice.
     */
    private final class Label extends TextView {
        private String[] rungs = new String[0];
        private String icon;
        /** The rung on show, or -1 for its icon alone, no room or a hidden label. */
        int picked = -1;
        /** This label's own ladder choice (RidingNameGroup's fit), before its group has its say. */
        private int fit = RidingNameGroup.UNMEASURED;
        /** The readings it shares a presentation with, or null for a label on its own. */
        NameGroup group;
        /**
         * Its first rungs carry a cue beyond the name (inferred power's "direction unknown" caption and short cue),
         * which the number's sign depends on: while one of those fits it keeps it, whatever its group shows; at its
         * plain name, or with no rung that fits, it follows its group like any other reading.
         */
        private boolean cue;
        /** Runs when a change of width moves the label to another rung, so what depends on the rung follows at once. */
        Runnable rungChanged;
        Label() {
            super(host.activity());
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, labelSp(LABEL_SP) * ui.textScale);
            setTypeface(ui.medium());
            setTextColor(ui.muted);
            setIncludeFontPadding(false);
            setMaxLines(1);
            setEllipsize(TextUtils.TruncateAt.END);
            setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
            chrome.add(this);
        }
        void set(String icon, boolean cue, String... rungs) {
            if (java.util.Arrays.equals(this.rungs, rungs) && TextUtils.equals(this.icon, icon) && this.cue == cue) return;
            this.rungs = rungs;
            this.icon = icon;
            this.cue = cue;
            fit();
        }
        /** The icon it offers its group's choice: none while a rung carrying its cue fits (RidingNameGroup.offered). */
        String groupIcon() { return RidingNameGroup.offered(icon, cue ? RidingPowerCue.NONE : 0, fit); }
        @Override protected void onSizeChanged(int w, int h, int ow, int oh) {
            super.onSizeChanged(w, h, ow, oh);
            if (w != ow) post(this::fit);
        }
        /** Measures this label's own ladder, then shows it as its group decides (or on its own). */
        private void fit() {
            fit = RidingNameGroup.UNMEASURED;
            int room = getWidth() - getPaddingLeft() - getPaddingRight();
            if (rungs.length > 0 && room > 0) {
                float[] widths = new float[rungs.length];
                for (int i = 0; i < rungs.length; i++) widths[i] = getPaint().measureText(rungs[i]);
                fit = TileRung.first(widths, room);
            }
            if (group != null) group.settle();
            else apply(RidingNameGroup.alone(fit, groupIcon()));
        }
        /** Shows the rung or icon this label takes when its group shows icons (or not); the rung's dependants follow. */
        void apply(boolean icons) {
            int before = picked;
            picked = -1;
            if (rungs.length == 0) setText("");
            else {
                int shown = RidingNameGroup.shown(fit, rungs.length, groupIcon() != null, icons);
                if (shown == RidingNameGroup.ICON) show("", true);
                else {
                    show(rungs[shown], false);
                    if (fit >= 0) picked = shown;
                }
            }
            // A caller that set new names reads picked at once; the others (a width change, or a neighbour's
            // change of mind) hear of it here, after this pass, so nothing re-enters a refresh.
            if (picked != before && rungChanged != null) post(() -> { if (rungChanged != null) rungChanged.run(); });
        }
        private void show(String text, boolean iconOnly) {
            if (TileRung.needsSet(text, getText())) setText(text);
            Drawable glyph = iconOnly ? glyph(icon, ui.muted, Math.round(getTextSize() * 1.2f)) : null;
            setCompoundDrawables(glyph, null, null, null);
        }
    }

    private Drawable glyph(String key, int color, int size) {
        Drawable d = new Drawable() {
            @Override public void draw(Canvas canvas) {
                Rect b = getBounds();
                ui.drawIcon(canvas, key, color, b.exactCenterX(), b.exactCenterY(), Math.min(b.width(), b.height()));
            }
            @Override public void setAlpha(int alpha) { }
            @Override public void setColorFilter(ColorFilter filter) { }
            @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
        };
        d.setBounds(0, 0, size, size);
        return d;
    }

    /**
     * A big number drawn to fit its box at a fixed largest size: the number in Saira bold, an optional
     * tenths part and the text around it (a unit, "≈", "%") smaller, on one baseline; or, for speed,
     * the unit under the number. Labels are separate views; nothing here is a tap target.
     */
    private final class NumberView extends View {
        final float maxPx;
        private final boolean unitBelow;
        private final Paint big = new Paint(Paint.ANTI_ALIAS_FLAG), small = new Paint(Paint.ANTI_ALIAS_FLAG);
        private CharSequence prefix = "", main = "", fraction = "", suffix = "";
        private int color, unitColor;
        private float baseline;
        /** Centred across its box (inside Halo's ring), or set at its vertical middle (a strip's one line). */
        boolean centered, middle;
        /**
         * The value's line as last drawn, px in this view: its right end and the top of its glyphs, for a "?" set beside a
         * value whose name is hidden (LearningCue.placeByValue). drawn is false before the first draw.
         */
        boolean drawn;
        float drawnRight, drawnTop;
        NumberView(float maxSp, boolean unitBelow) {
            super(host.activity());
            maxPx = ui.dp(maxSp);
            this.unitBelow = unitBelow;
            big.setTypeface(ui.bold());
            small.setTypeface(ui.semibold());
            setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        }
        void set(Formatted f, int color, int unitColor) {
            Shown s = new Shown();
            split(s, f);
            set(s.prefix, s.main, "", s.suffix, color, unitColor);
        }
        void set(CharSequence prefix, CharSequence main, CharSequence fraction, CharSequence suffix, int color, int unitColor) {
            if (TextUtils.equals(this.prefix, prefix) && TextUtils.equals(this.main, main) && TextUtils.equals(this.fraction, fraction)
                    && TextUtils.equals(this.suffix, suffix) && this.color == color && this.unitColor == unitColor) return;
            this.prefix = prefix; this.main = main; this.fraction = fraction; this.suffix = suffix;
            this.color = color; this.unitColor = unitColor;
            invalidate();
        }
        /** A clock with seconds is drawn with the font's tabular figures and its AM/PM can step aside. */
        private boolean tabular;
        private CharSequence mainShort;
        private float shortMinPx;
        /**
         * Draws the clock with seconds (true) in figures of one width, so the reading never changes width as it
         * ticks. shortMain is a shorter form of the reading (the time without its AM/PM, a GPS state's dash), drawn
         * when the whole of it would draw smaller than minPx and than this spot's largest size.
         */
        void clock(boolean seconds, CharSequence shortMain, float minPx) {
            if (tabular == seconds && TextUtils.equals(mainShort, shortMain) && shortMinPx == minPx) return;
            tabular = seconds;
            mainShort = shortMain;
            shortMinPx = minPx;
            big.setFontFeatureSettings(seconds ? "tnum" : null);
            invalidate();
        }
        /** The widest values the highlight's reading can show, or null for a number that keeps maxPx. */
        private List<Shown> growSamples;
        private List<String> growKey = new ArrayList<>();
        private float growCapPx, topPx = -1, topW, topH;
        /**
         * Lets the number grow past maxPx into room its view has spare, to the size at which the widest of samples fits
         * (RidingHighlightSize.px), never past capPx. The size depends on the samples and the view's size alone, never on
         * the value on show; null samples keep maxPx.
         */
        void growWith(List<Shown> samples, float capPx) {
            List<String> fresh = new ArrayList<>();
            if (samples != null)
                for (Shown s : samples)
                    for (CharSequence part : new CharSequence[]{s.prefix, s.main, s.fraction, s.suffix}) fresh.add(String.valueOf(part));
            if ((samples == null) == (growSamples == null) && fresh.equals(growKey) && capPx == growCapPx) return;
            growSamples = samples;
            growKey = fresh;
            growCapPx = capPx;
            topPx = -1;
            invalidate();
        }
        /** The largest size the number draws at in a view this size: maxPx, or more where the highlight grows. */
        private float top(float w, float h) {
            if (growSamples == null || growSamples.isEmpty()) return maxPx;
            if (topPx > 0 && topW == w && topH == h) return topPx;
            float[] per = perPx(growSamples);
            topPx = RidingHighlightSize.px(per[0], per[1], w - ui.dp(2), h - ui.dp(4), maxPx, growCapPx);
            topW = w;
            topH = h;
            return topPx;
        }
        /** The widest sample's width and the tallest's height per px of number size. */
        private float[] perPx(List<Shown> samples) {
            float unitShare = unitBelow ? .30f : .42f, fractionShare = .46f;
            // Measured in figures of one width, as a grown number draws, so no time of day or reading is wider than these.
            Paint b = new Paint(big), u = new Paint(small), f = new Paint(big);
            b.setFontFeatureSettings("tnum");
            f.setFontFeatureSettings("tnum");
            b.setTextSize(100);
            u.setTextSize(100 * unitShare);
            f.setTextSize(100 * fractionShare);
            float widest = 0, tallest = 0;
            for (Shown s : samples) {
                float suffixWidth = u.measureText(s.suffix, 0, s.suffix.length());
                boolean spaced = s.suffix.length() > 0 && Character.isLetter(s.suffix.charAt(0));
                float width = u.measureText(s.prefix, 0, s.prefix.length()) + b.measureText(s.main, 0, s.main.length())
                        + f.measureText(s.fraction, 0, s.fraction.length()) + (unitBelow ? 0 : (spaced ? u.getTextSize() * .3f : 0) + suffixWidth);
                if (unitBelow) width = Math.max(width, suffixWidth);
                float height = capHeight(b) + (unitBelow && s.suffix.length() > 0 ? capHeight(u) * 1.9f : 0);
                widest = Math.max(widest, width / 100);
                tallest = Math.max(tallest, height / 100);
            }
            return new float[]{widest, tallest};
        }
        /**
         * What the unit line needs per px of number size, measured as onDraw draws a number with its unit under it and in
         * figures of one width, from samples (the reading's widest values): {figure height, unit height, widest unit's
         * width, an everyday value's width (RidingUnitLine.everyday), 1 when any sample has a unit (0: no unit line)}.
         */
        float[] unitLine(List<Shown> samples) {
            Paint b = new Paint(big), u = new Paint(small), f = new Paint(big);
            b.setFontFeatureSettings("tnum");
            f.setFontFeatureSettings("tnum");
            b.setTextSize(100);
            u.setTextSize(100 * (unitBelow ? .30f : .42f));
            f.setTextSize(100 * .46f);
            float unit = 0, everyday = 0;
            boolean any = false;
            for (Shown s : samples) {
                float suffix = u.measureText(s.suffix, 0, s.suffix.length());
                any |= s.suffix.length() > 0;
                unit = Math.max(unit, suffix);
                String main = RidingUnitLine.everyday(String.valueOf(s.main));
                everyday = Math.max(everyday, Math.max(suffix, u.measureText(s.prefix, 0, s.prefix.length()) + b.measureText(main)
                        + f.measureText(s.fraction, 0, s.fraction.length())));
            }
            return new float[]{capHeight(b) / 100, capHeight(u) / 100, unit / 100, everyday / 100, any ? 1 : 0};
        }
        /** Figures of one width for the clock with seconds, and for any number drawn larger than its designed size. */
        private void figures(float w, float h) {
            String want = tabular || top(w, h) > maxPx ? "tnum" : null;
            if (!TextUtils.equals(big.getFontFeatureSettings(), want)) big.setFontFeatureSettings(want);
        }
        /** The size main draws at: its largest (top), or less until it fits this view. */
        private float fitSize(CharSequence main, float w, float h) {
            // The no-reading dash is a mark, not a number: half size, so it never reads as a bar.
            float size = TextUtils.equals(main, T.ridingNoValue()) ? maxPx * .5f : top(w, h);
            float fractionShare = .46f, unitShare = unitBelow ? .30f : .42f;
            for (int pass = 0; pass < 2; pass++) {
                big.setTextSize(size);
                small.setTextSize(size * unitShare);
                float width = small.measureText(prefix, 0, prefix.length()) + big.measureText(main, 0, main.length())
                        + measureFraction(size * fractionShare) + (unitBelow ? 0 : gap() + small.measureText(suffix, 0, suffix.length()));
                if (unitBelow) width = Math.max(width, small.measureText(suffix, 0, suffix.length()));
                float cap = capHeight(big), unitCap = capHeight(small);
                float height = cap + (unitBelow && suffix.length() > 0 ? unitCap * 1.9f : 0) + ui.dp(4);
                float scale = Math.min(1, Math.min((w - ui.dp(2)) / Math.max(1, width), h / Math.max(1, height)));
                if (scale >= .999f) break;
                size *= scale;
            }
            return size;
        }
        /** The number's baseline in this view, once drawn: where the power bar puts its zero line. */
        float baselineY() { return baseline > 0 ? baseline - capHeight(big) / 2 : getHeight() / 2f; }
        private float capHeight(Paint p) {
            Rect r = new Rect();
            String eight = Fmt.integer(8);
            p.getTextBounds(eight, 0, eight.length(), r);
            return r.height();
        }
        @Override protected void onDraw(Canvas canvas) {
            float w = getWidth(), h = getHeight();
            if (w <= 0 || h <= 0 || main.length() == 0) return;
            CharSequence main = this.main;
            figures(w, h);
            float size = fitSize(main, w, h);
            // A clock with seconds too tight for its AM/PM drops the marker, never the seconds, before it gets small; a GPS
            // state too long for its tile shows the dash before its words get smaller than in a chip.
            if (mainShort != null && !RidingClockSeconds.keepsMarker(size, maxPx, shortMinPx)) {
                main = mainShort;
                size = fitSize(main, w, h);
            }
            float fractionShare = .46f, unitShare = unitBelow ? .30f : .42f;
            big.setTextSize(size);
            small.setTextSize(size * unitShare);
            float cap = capHeight(big);
            baseline = cap + ui.dp(2);
            if (middle) baseline = (h + cap) / 2;
            float x = 0;
            float lineWidth = small.measureText(prefix, 0, prefix.length()) + big.measureText(main, 0, main.length())
                    + measureFraction(size * fractionShare) + (unitBelow ? 0 : gap() + small.measureText(suffix, 0, suffix.length()));
            float unitX = 0;
            if (centered) {
                x = Math.max(0, (w - lineWidth) / 2);
                unitX = Math.max(0, (w - small.measureText(suffix, 0, suffix.length())) / 2);
            }
            small.setColor(unitColor);
            if (prefix.length() > 0) { canvas.drawText(prefix, 0, prefix.length(), x, baseline, small); x += small.measureText(prefix, 0, prefix.length()); }
            big.setColor(color);
            canvas.drawText(main, 0, main.length(), x, baseline, big);
            x += big.measureText(main, 0, main.length());
            if (fraction.length() > 0) {
                Paint f = new Paint(big);
                f.setTextSize(size * fractionShare);
                canvas.drawText(fraction, 0, fraction.length(), x, baseline, f);
                x += f.measureText(fraction, 0, fraction.length());
            }
            if (suffix.length() > 0) {
                if (unitBelow) canvas.drawText(suffix, 0, suffix.length(), unitX, baseline + capHeight(small) * 1.9f, small);
                else canvas.drawText(suffix, 0, suffix.length(), x + gap(), baseline, small);
            }
            noteDrawn(x + (unitBelow || suffix.length() == 0 ? 0 : gap() + small.measureText(suffix, 0, suffix.length())), main);
        }
        /** Keeps where the line ended and its glyphs' top; a move places any "?" set against it again. */
        private void noteDrawn(float right, CharSequence main) {
            Rect glyphs = new Rect();
            big.getTextBounds(main.toString(), 0, main.length(), glyphs);
            float top = baseline + glyphs.top;
            if (drawn && right == drawnRight && top == drawnTop) return;
            drawn = true;
            drawnRight = right;
            drawnTop = top;
            if (!cues.isEmpty()) post(() -> { for (LearningCue cue : cues) if (cue.cell != null && cue.cell.number == this) cue.place(); });
        }
        /**
         * A fixed two-digit reading's width and height per pixel of number size, measured as onDraw does.
         * Fit decisions use this rather than the current digits, so a gauge never comes and goes as the battery drains.
         */
        float[] referenceEms() {
            Shown s = new Shown();
            split(s, Fmt.percent(Fmt.integerNumber(88)));
            float unitShare = unitBelow ? .30f : .42f;
            Paint b = new Paint(big), u = new Paint(small);
            b.setTextSize(100);
            u.setTextSize(100 * unitShare);
            float unit = u.measureText(s.suffix, 0, s.suffix.length());
            float width = u.measureText(s.prefix, 0, s.prefix.length()) + b.measureText(s.main, 0, s.main.length()) + (unitBelow ? 0 : unit);
            float height = capHeight(b);
            if (unitBelow) { width = Math.max(width, unit); height += capHeight(u) * 1.9f; }
            return new float[]{width / 100, height / 100};
        }
        /** A unit symbol set straight after the number (speed's "mph") gets a thin space; formatted text brings its own. */
        private float gap() {
            return suffix.length() > 0 && !Character.isWhitespace(suffix.charAt(0)) && Character.isLetter(suffix.charAt(0))
                    ? small.getTextSize() * .3f : 0;
        }
        private float measureFraction(float size) {
            if (fraction.length() == 0) return 0;
            Paint f = new Paint(big);
            f.setTextSize(size);
            return f.measureText(fraction, 0, fraction.length());
        }
    }

    /** The battery row's ten segments, green, amber or red by band; dim when the reading is stale. */
    /** A battery gauge drawn beside or under a battery reading, in its band's colour. */
    private interface BatteryGauge { void set(double percent, RidingValues.Band band, boolean stale); }

    private int bandColor(RidingValues.Band band, boolean stale) {
        if (stale) return ui.dim;
        return band == RidingValues.Band.RED ? ui.danger : band == RidingValues.Band.AMBER ? ui.orange : ui.ok;
    }

    private final class Segments extends View implements BatteryGauge {
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private int filled;
        private int color;
        Segments() {
            super(host.activity());
            setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        }
        @Override public void set(double percent, RidingValues.Band band, boolean stale) {
            int next = RidingFocus.segments(percent);
            int tint = band == RidingValues.Band.RED ? ui.danger : band == RidingValues.Band.AMBER ? ui.orange : ui.ok;
            if (stale) tint = ui.dim;
            if (next == filled && tint == color) return;
            filled = next;
            color = tint;
            invalidate();
        }
        @Override protected void onDraw(Canvas canvas) {
            float gap = ui.dp(5), w = getWidth(), h = getHeight();
            float each = (w - gap * (RidingFocus.SEGMENTS - 1)) / RidingFocus.SEGMENTS;
            if (each <= 0) return;
            float r = Math.min(ui.dp(6), each / 2);
            for (int i = 0; i < RidingFocus.SEGMENTS; i++) {
                paint.setColor(i < filled ? color : ui.dark ? ui.raised : ui.outline);
                float left = i * (each + gap);
                canvas.drawRoundRect(new RectF(left, 0, left + each, h), r, r, paint);
            }
        }
    }

    /**
     * The tall power bar on the left edge. Its zero line sits on the big watt number. Draw fills up in
     * red, regen down in green only when the scooter confirmed the direction (0x79), and a reading
     * with an unknown direction grows up from zero in grey. A stale reading leaves an outline at zero.
     * A white tick marks this ride's highest draw. Each new reading glides in (GaugeSmoother), tuned
     * to the reading's interval, and the bar never runs ahead of the latest real reading. A sign
     * correction moves the bar as well, and a change of sign starts from the zero line, so the bar
     * never shows draw while the number shows regen.
     */
    private final class PowerBar extends View {
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final GaugeSmoother smoother = new GaugeSmoother();
        private float zeroY = -1;
        private boolean present;
        private RidingValues.Direction direction = RidingValues.Direction.UNKNOWN;
        private double drawScale = RidingValues.PowerScale.DRAW_START_W, regenScale = RidingValues.PowerScale.REGEN_START_W, peak;
        PowerBar() {
            super(host.activity());
            setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        }
        void setZeroY(float y) {
            if (Math.abs(y - zeroY) < .5f) return;
            zeroY = y;
            invalidate();
        }
        /** intervalMs is the reading's interval; fresh is true for a new reading, false for the latest one again (or corrected). */
        void set(Double watts, RidingValues.Direction direction, RidingValues.PowerScale scale, double peakDraw, long intervalMs, boolean fresh, long now) {
            present = watts != null;
            this.direction = direction;
            drawScale = scale.drawW;
            regenScale = scale.regenW;
            peak = peakDraw;
            if (watts == null) smoother.snap(0, now);
            else smoother.follow(watts, Math.max(1, intervalMs), fresh, now);
            invalidate();
        }
        @Override protected void onDraw(Canvas canvas) {
            float w = getWidth(), h = getHeight();
            if (w <= 0 || h <= 0) return;
            float zero = zeroY > 0 && zeroY < h ? zeroY : h * .89f;
            float radius = w / 2;
            paint.setStyle(Paint.Style.FILL);
            paint.setShader(null);
            paint.setColor(ui.dark ? ui.surface : ui.raised);
            canvas.drawRoundRect(new RectF(0, 0, w, h), radius, radius, paint);
            // Scale ticks above the zero line, one below it.
            paint.setColor(ui.outline);
            float tick = Math.max(1, ui.dp(1.5f));
            for (int i = 1; i < 8; i++) {
                float y = zero - i * (zero - radius) / 8;
                canvas.drawRect(w * .22f, y - tick / 2, w * .78f, y + tick / 2, paint);
            }
            canvas.drawRect(w * .22f, zero + (h - zero) / 2 - tick / 2, w * .78f, zero + (h - zero) / 2 + tick / 2, paint);
            long now = SystemClock.elapsedRealtime();
            double value = smoother.started() ? smoother.value(now) : 0;
            float inset = ui.dp(3);
            if (!present) {
                paint.setStyle(Paint.Style.STROKE);
                paint.setStrokeWidth(ui.dp(1.5f));
                paint.setColor(ui.dim);
                canvas.drawRoundRect(new RectF(inset, zero - ui.dp(6), w - inset, zero + ui.dp(6)), ui.dp(6), ui.dp(6), paint);
                paint.setStyle(Paint.Style.FILL);
            } else if (value >= 0 || !direction.regen()) {
                double magnitude = Math.abs(value);
                float top = (float) (zero - (zero - inset) * Math.min(1, magnitude / Math.max(1, drawScale)));
                if (direction == RidingValues.Direction.UNKNOWN) paint.setColor(ui.muted);
                else paint.setShader(new LinearGradient(0, zero, 0, inset, ui.accentDeep, lighter(ui.accent), Shader.TileMode.CLAMP));
                if (zero - top > 1) canvas.drawRoundRect(new RectF(inset, top, w - inset, zero), radius - inset, radius - inset, paint);
                paint.setShader(null);
            } else {
                float bottom = (float) (zero + (h - inset - zero) * Math.min(1, -value / Math.max(1, regenScale)));
                // Green is for regen the scooter confirmed; an inferred reading keeps the side, not the colour.
                paint.setColor(direction == RidingValues.Direction.REGEN ? ui.ok : ui.muted);
                if (bottom - zero > 1) canvas.drawRoundRect(new RectF(inset, zero, w - inset, bottom), radius - inset, radius - inset, paint);
            }
            // The zero line, and the peak-draw tick.
            paint.setColor(ui.muted);
            canvas.drawRect(0, zero - tick / 2, w, zero + tick / 2, paint);
            if (peak > 0) {
                float y = (float) (zero - (zero - inset) * Math.min(1, peak / Math.max(1, drawScale)));
                paint.setColor(ui.text);
                canvas.drawRoundRect(new RectF(-ui.dp(1), y - ui.dp(1.5f), w + ui.dp(1), y + ui.dp(1.5f)), ui.dp(1.5f), ui.dp(1.5f), paint);
            }
            if (present && !smoother.settled(now, 1)) postInvalidateOnAnimation();
        }
        private int lighter(int color) {
            int r = (color >> 16) & 255, g = (color >> 8) & 255, b = color & 255;
            return 0xff000000 | (Math.min(255, r + 40) << 16) | (Math.min(255, g + 70) << 8) | Math.min(255, b + 70);
        }
    }

    /** Halo's battery bar under the tile's number. */
    private final class Meter extends View implements BatteryGauge {
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private float share;
        private int color;
        Meter() {
            super(host.activity());
            setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        }
        @Override public void set(double percent, RidingValues.Band band, boolean stale) {
            float next = RidingFrames.share(Double.isFinite(percent) ? percent : null, 100);
            int tint = bandColor(band, stale);
            if (next == share && tint == color) return;
            share = next;
            color = tint;
            invalidate();
        }
        @Override protected void onDraw(Canvas canvas) {
            float w = getWidth(), h = getHeight();
            if (w <= 0 || h <= 0) return;
            paint.setColor(ui.dark ? ui.raised : ui.outline);
            canvas.drawRoundRect(new RectF(0, 0, w, h), h / 2, h / 2, paint);
            if (share <= 0) return;
            paint.setColor(color);
            canvas.drawRoundRect(new RectF(0, 0, Math.max(h, w * share), h), h / 2, h / 2, paint);
        }
    }

    /**
     * Fits a group's chips to room (RidingChipFit): side by side with gaps (Halo's row), or stacked (Trace's column beside the
     * big number). The drive mode's letter spacing goes first, then the reading names shorten to their short form and then
     * to an icon, then the decorative icons go, then some padding, and only then a chip. The whole group uses one rung, and
     * a chip never shows cut. A name or icon another chip in the group also carries is skipped for a longer one, so two
     * readings never look alike.
     *
     * Every width is a chip's widest: its reading's widest value in the rider's units, clock and language (samples), never
     * the value on show. So the rung, the names, the size and which chips show stay put while riding, and change only when
     * the room, the units, the clock format, the language or the text size does (a tester, Nov 14).
     */
    private List<Chip> wanted(ViewGroup group) { return wanted(group, Integer.MAX_VALUE); }

    /** {@link #wanted(ViewGroup)} among the group's first upTo children. */
    private List<Chip> wanted(ViewGroup group, int upTo) {
        List<Chip> wanted = new ArrayList<>();
        for (int i = 0; i < group.getChildCount() && i < upTo; i++) {
            View child = group.getChildAt(i);
            if (child instanceof Chip && ((Chip) child).wanted) wanted.add((Chip) child);
        }
        return wanted;
    }

    /**
     * Halo's row: the largest size its chips may take that costs no chip and no name (RidingChipFit.sized), then each shown
     * chip widened by an equal share of what's left, so the row's ends meet the tiles' edges.
     */
    private void fitRow(ChipRow group, int room) {
        List<Chip> wanted = wanted(group);
        int n = wanted.size();
        String[][] marks = new String[n][];
        String[] contents = new String[n];
        boolean[] canStep = new boolean[n];
        for (int i = 0; i < n; i++) { marks[i] = wanted.get(i).marks(); contents[i] = wanted.get(i).content; canStep[i] = wanted.get(i).canStep; }
        int gap = ui.dp(CHIP_GAP_DP);
        // A GPS state that would step aside in full, or push a later chip out, shows its dash instead (RidingChipFit.steadyStepping).
        RidingChipFit.Sized sized = RidingChipFit.sized(marks, contents,
                (size, chip, rung, step) -> wanted.get(chip).widthAt(size, rung, step, false),
                (size, chip, rung, step) -> wanted.get(chip).widthAt(size, rung, step, true),
                canStep, RidingChipFit.largestSize(group.slots), gap, room);
        RidingChipFit fit = sized.fit;
        int[] widths = new int[fit.count];
        for (int i = 0, k = 0; i < n; i++)
            if (fit.shown[i]) widths[k++] = wanted.get(i).widthAt(sized.size, fit.rung, fit.steps[i], fit.compact[i]);
        int[] filled = RidingChipFit.spread(widths, gap, room);
        int shown = 0;
        for (int i = 0; i < group.getChildCount(); i++) {
            View child = group.getChildAt(i);
            if (!(child instanceof Chip)) continue;
            Chip chip = (Chip) child;
            int at = wanted.indexOf(chip), want = View.GONE;
            if (at >= 0 && fit.shown[at]) {
                want = View.VISIBLE;
                int width = room == Integer.MAX_VALUE ? -2 : filled[shown];
                chip.useRung(sized.size, fit.rung, fit.steps[at], fit.compact[at], width);
                LinearLayout.LayoutParams p = (LinearLayout.LayoutParams) chip.getLayoutParams();
                if (p.width != width) p.width = width;
                // The gaps go by what's shown, not by slot: if an earlier chip stepped aside, the first one left starts at the edge.
                setLeadingMargin(group, chip, shown == 0 ? 0 : gap, false);
                shown++;
            }
            if (chip.getVisibility() != want) chip.setVisibility(want);
        }
    }

    /**
     * Trace's column: the chips keep the size they always had, each as wide as its widest value. Only its first upTo chips
     * may show (ChipColumn: its third only where the column has room for every chip picked).
     *
     * With followValues (Trace), a chip whose widest value can't fit the column's room even alone at the tightest rung
     * (Max speed's 888.8 mph beside the speed on a 344 dp cover screen) is fitted to the value on show, as every chip was
     * before, rather than never showing: it can still step aside when its value grows. The others stay steady.
     *
     * The column fits from each chip's widest values without any value kept past them (Chip.strictWidthAt), in base, as
     * before usual room: a usual-room reading (battery temperature, GPS accuracy...) draws at its usual width inside that,
     * and its widening once past its usual values grows its own pill and never the column, never the speed beside it, and
     * never makes it a follower (the council on #500). Which chips follow their value is decided in base too, so a column
     * widened for a kept value never stops a neighbour (Power) following its own. A steady chip that keeps a value past
     * its widest (a ±1000 ft fix) widens the column once, up to size, to hold it at the rung and name it was fitted at
     * (RidingChipFit.columnRoom): the rungs, names and which chips show stay as they were.
     */
    private void fitColumn(ChipColumn group, int base, int size, int upTo, boolean followValues) {
        List<Chip> wanted = wanted(group, upTo);
        int n = wanted.size();
        String[][] marks = new String[n][];
        String[] contents = new String[n];
        boolean[] canStep = new boolean[n];
        for (int i = 0; i < n; i++) { marks[i] = wanted.get(i).marks(); contents[i] = wanted.get(i).content; canStep[i] = wanted.get(i).canStep; }
        int normal = RidingChipFit.SIZE_NORMAL;
        boolean[] follows = new boolean[n];
        for (int i = 0; i < n; i++) {
            Chip chip = wanted.get(i);
            follows[i] = followValues && base != Integer.MAX_VALUE
                    && chip.strictWidthAt(normal, RidingChipFit.TIGHT, RidingChipFit.NAME_ICON, canStep[i]) > base;
            chip.followsValue = follows[i];
        }
        RidingChipFit fit = RidingChipFit.steppingColumn(marks, contents,
                (chip, rung, step) -> follows[chip] ? wanted.get(chip).nowWidthAt(normal, rung, step, false)
                        : wanted.get(chip).strictWidthAt(normal, rung, step, false),
                (chip, rung, step) -> follows[chip] ? wanted.get(chip).nowWidthAt(normal, rung, step, true)
                        : wanted.get(chip).strictWidthAt(normal, rung, step, true), canStep, base, Integer.MAX_VALUE);
        int[] keptWidths = new int[n], heldRung = new int[n], heldStep = new int[n];
        for (int i = 0; i < n; i++) {
            heldRung[i] = fit.rung;
            heldStep[i] = fit.steps[i];
            if (follows[i] || !fit.shown[i]) continue;
            Chip chip = wanted.get(i);
            keptWidths[i] = chip.widestWidthAt(normal, fit.rung, fit.steps[i], fit.compact[i]);
            // A widened chip keeps the width it widened at when a follower moves the column to a tighter rung.
            int held = chip.hold.rung(base, size, fit.rung, keptWidths[i] > base);
            if (held < fit.rung) {
                heldRung[i] = held;
                heldStep[i] = RidingChipFit.nameStep(marks, contents, fit.shown, i, held);
                keptWidths[i] = Math.max(keptWidths[i], chip.widestWidthAt(normal, held, heldStep[i], fit.compact[i]));
            }
        }
        int room = RidingChipFit.columnRoom(base, size, keptWidths);
        int gap = ui.dp(CHIP_GAP_DP), shown = 0, columnWidth = 0;
        for (int i = 0; i < group.getChildCount(); i++) {
            View child = group.getChildAt(i);
            if (!(child instanceof Chip)) continue;
            Chip chip = (Chip) child;
            int at = wanted.indexOf(chip), want = View.GONE;
            if (at >= 0 && fit.shown[at]) {
                want = View.VISIBLE;
                // Each chip as wide as its widest value in the form it shows, so its edge never moves with the value. A GPS
                // chip in its compact form too: as wide as its widest compact value, with a state's words shown only where
                // they fit that width, else its dash. It used to take its text's width, so the dash and "Off" moved it and
                // the column beside the speed (the council on #493). Only a chip following its value takes its text's width.
                // A widened chip as wide as at the rung it holds (RidingChipFit.Hold), its words at the column's.
                int width = follows[at] || room == Integer.MAX_VALUE ? -2
                        : Math.min(room, Math.max(chip.widthAt(normal, fit.rung, fit.steps[at], fit.compact[at]),
                                chip.widthAt(normal, heldRung[at], heldStep[at], fit.compact[at])));
                // The column keeps the chip's widest width, which its own (usual) width never passes.
                if (width >= 0) columnWidth = Math.max(columnWidth, Math.min(room, Math.max(chip.widestWidthAt(normal, fit.rung, fit.steps[at], fit.compact[at]),
                        chip.widestWidthAt(normal, heldRung[at], heldStep[at], fit.compact[at]))));
                chip.useRung(normal, fit.rung, fit.steps[at], fit.compact[at], width >= 0 ? width : room == Integer.MAX_VALUE ? -1 : room);
                LinearLayout.LayoutParams p = (LinearLayout.LayoutParams) chip.getLayoutParams();
                if (p.width != width) p.width = width;
                setLeadingMargin(group, chip, shown == 0 ? 0 : gap, true);
                shown++;
            }
            if (chip.getVisibility() != want) chip.setVisibility(want);
        }
        // LinearLayout measures at least its minimum width; a chip narrower than its widest sits at the column's end.
        if (group.getMinimumWidth() != columnWidth) group.setMinimumWidth(columnWidth);
    }

    private static void setLeadingMargin(ViewGroup group, View chip, int margin, boolean stacked) {
        LinearLayout.LayoutParams p = (LinearLayout.LayoutParams) chip.getLayoutParams();
        if (stacked) {
            if (p.topMargin != margin) p.topMargin = margin;
            return;
        }
        if (p.getMarginStart() == margin) return;
        p.setMarginStart(margin);
        // LinearLayout measures with the left and right margins, and only the child's first measure would resolve them.
        p.resolveLayoutDirection(group.getLayoutDirection());
    }

    /** Halo's row of chips, side by side and filling the row (fitRow). */
    private final class ChipRow extends LinearLayout {
        /** How many chip slots the rider filled (None left out): it sets how large the chips may draw. */
        int slots;
        ChipRow() {
            super(host.activity());
            setOrientation(HORIZONTAL);
        }
        @Override protected void onMeasure(int widthSpec, int heightSpec) {
            int room = MeasureSpec.getMode(widthSpec) == MeasureSpec.UNSPECIFIED ? Integer.MAX_VALUE
                    : MeasureSpec.getSize(widthSpec) - getPaddingLeft() - getPaddingRight();
            fitRow(this, room);
            super.onMeasure(widthSpec, heightSpec);
        }
    }

    /**
     * Trace's chips, stacked beside the big number (fitColumn). They take at most CHIP_COLUMN_SHARE of the row, so a long
     * name shortens, or its chip steps aside, before it can squeeze the speed. The chips that name themselves (drive mode,
     * temperature, clock) always keep the room they had before the share existed, so the default column looks as it did.
     *
     * Its two original chips (chip_1, chip_2) stay whatever the height, as they always have (RidingChipChoicesValidation's
     * split-screen half). Its third shows only where the column is tall enough for every chip picked, a drive-mode chip
     * waiting for its mode included, so it never takes a waiting chip's place and then hides when the mode arrives, and a
     * column whose chip 1 is None never forces it into a short column (the council on #496). The room counts every chip
     * picked too, so a mode coming or going never changes how the others fit.
     */
    private final class ChipColumn extends LinearLayout {
        /** How many of the chips are Trace's original two (the rest, at most one, is its third). */
        private final int kept;
        ChipColumn(int kept) {
            super(host.activity());
            this.kept = kept;
            setOrientation(VERTICAL);
        }
        @Override protected void onMeasure(int widthSpec, int heightSpec) {
            int room = Integer.MAX_VALUE, size = Integer.MAX_VALUE;
            if (MeasureSpec.getMode(widthSpec) != MeasureSpec.UNSPECIFIED) {
                size = MeasureSpec.getSize(widthSpec);
                room = (int) (size * CHIP_COLUMN_SHARE);
                for (int i = 0; i < getChildCount(); i++) {
                    View child = getChildAt(i);
                    if (!(child instanceof Chip)) continue;
                    Chip chip = (Chip) child;
                    // Its widest, not its usual width, so the column's room never depends on whether a reading widened; a
                    // value kept past even that widens the column in fitColumn (RidingChipFit.columnRoom).
                    if (chip.namesItself)
                        room = Math.max(room, Math.min(size, chip.strictWidthAt(RidingChipFit.SIZE_NORMAL, RidingChipFit.FULL, -1, false)));
                }
            }
            int upTo = Integer.MAX_VALUE;
            if (MeasureSpec.getMode(heightSpec) != MeasureSpec.UNSPECIFIED) {
                int height = MeasureSpec.getSize(heightSpec) - getPaddingTop() - getPaddingBottom(), tallest = 0, picked = 0;
                for (int i = 0; i < getChildCount(); i++)
                    if (getChildAt(i) instanceof Chip) {
                        tallest = Math.max(tallest, ((Chip) getChildAt(i)).heightAt(RidingChipFit.SIZE_NORMAL));
                        picked++;
                    }
                if (RidingChipFit.stackable(tallest, ui.dp(CHIP_GAP_DP), height) < picked) upTo = kept;
            }
            fitColumn(this, room, size, upTo, true);
            super.onMeasure(widthSpec, heightSpec);
        }
    }

    /**
     * Focus's chips in rows under the big number, just above the row under it (the owner, Nov 14). Today's chip size, in
     * slot order from the content's left edge; a chip that doesn't fit beside the ones before it starts the next row
     * (RidingChipRows), worked out from each chip's widest value so the split never changes while riding. The rows take at
     * most half the speed row's height; a row past that, like a chip too wide for a row of its own, is hidden, always the
     * same one for the same layout. On a wide screen's unit line (ChipsHead) they're one row, as wide as its chips.
     */
    private final class ChipRows extends ViewGroup {
        private RidingChipRows split;
        private List<Chip> placed = new ArrayList<>();
        /** Each placed chip's width, and whether it shows now (in a row, with something to say). */
        private int[] widths = new int[0];
        private boolean[] showing = new boolean[0];
        private int rowHeight;
        /** True on the unit line: as wide as the chips shown, so the head can set the row at the right edge. */
        boolean hug;
        ChipRows() { super(host.activity()); }
        /**
         * The split of these chips into at most most rows of room across, at today's chip size: from each chip's widest
         * values without any value kept past them (strictWidthAt), so a usual-room reading going past its usual values, or
         * a value past even its widest, never moves a chip to another row, adds a row or shrinks the number above.
         */
        private RidingChipRows split(List<Chip> chips, int room, int most) {
            int n = chips.size();
            String[][] marks = new String[n][];
            String[] contents = new String[n];
            boolean[] canStep = new boolean[n];
            for (int i = 0; i < n; i++) { marks[i] = chips.get(i).marks(); contents[i] = chips.get(i).content; canStep[i] = chips.get(i).canStep; }
            int normal = RidingChipFit.SIZE_NORMAL;
            return RidingChipRows.split(marks, contents,
                    (chip, rung, step) -> chips.get(chip).strictWidthAt(normal, rung, step, false),
                    (chip, rung, step) -> chips.get(chip).strictWidthAt(normal, rung, step, true), canStep, ui.dp(CHIP_GAP_DP), room, most);
        }
        private String[][] marks(List<Chip> chips) {
            String[][] out = new String[chips.size()][];
            for (int i = 0; i < out.length; i++) out[i] = chips.get(i).marks();
            return out;
        }
        private String[] contents(List<Chip> chips) {
            String[] out = new String[chips.size()];
            for (int i = 0; i < out.length; i++) out[i] = chips.get(i).content;
            return out;
        }
        /** The chips the split put in a row: they hold the marks a narrowed chip's name is worked out against. */
        private boolean[] inRows() {
            boolean[] out = new boolean[split.row.length];
            for (int i = 0; i < out.length; i++) out[i] = split.row[i] >= 0;
            return out;
        }
        /** Every chip picked, shown or not (a drive mode not in yet): what the unit line must take (RidingChipPlace). */
        private List<Chip> all() {
            List<Chip> all = new ArrayList<>();
            for (int i = 0; i < getChildCount(); i++) if (getChildAt(i) instanceof Chip) all.add((Chip) getChildAt(i));
            return all;
        }
        /** Every chip picked in one row of room across, each at its widest value. */
        RidingChipRows oneRow(int room) { return split(all(), room, 1); }
        /** The tallest chip picked at today's size: a row's height. */
        int chipHeight() {
            int tallest = 0;
            for (Chip chip : all()) tallest = Math.max(tallest, chip.heightAt(RidingChipFit.SIZE_NORMAL));
            return tallest;
        }
        /**
         * The chips' rows for a width and the most height they may take: lays them out and returns their height. Split and
         * sized from every chip picked, a drive-mode chip waiting for its mode included, so the rows, their height and the
         * number above depend only on the room, the text size, the units and the chips picked, never on a reading: a mode
         * that arrives or goes stale only shows or hides its chip, and the chips after it on its row close up (the council
         * on #496). It used to split only the chips with something to show, so a waiting mode chip could take its row
         * away and the number grew, then shrank when the mode came back.
         */
        @Override protected void onMeasure(int widthSpec, int heightSpec) {
            int room = MeasureSpec.getSize(widthSpec);
            int most = MeasureSpec.getMode(heightSpec) == MeasureSpec.UNSPECIFIED ? Integer.MAX_VALUE : MeasureSpec.getSize(heightSpec);
            List<Chip> picked = all();
            int gap = ui.dp(CHIP_GAP_DP), normal = RidingChipFit.SIZE_NORMAL;
            rowHeight = chipHeight();
            int rows = Math.max(0, RidingChipFit.stackable(rowHeight, gap, most));
            split = split(picked, room, rows);
            placed = picked;
            int n = picked.size();
            widths = new int[n];
            showing = new boolean[n];
            String[][] marks = null;
            for (int i = 0; i < n; i++) {
                Chip chip = picked.get(i);
                boolean inRow = split.row[i] >= 0, tooWide = false;
                chip.overRow = false;
                if (inRow) {
                    // Its own width: a usual-room reading's usual one until a value goes past it. Wider than the row (a value
                    // kept past its widest in a very narrow window), it takes a tighter rung or its compact form where that
                    // fits, so its value isn't cut at the pill's edge (RidingChipRows.narrowed); never past the row.
                    int rung = split.rung, step = split.step[i];
                    boolean small = split.compact[i];
                    if (chip.widthAt(normal, rung, step, small) > room) {
                        if (marks == null) marks = marks(picked);
                        int[] form = RidingChipRows.narrowed(marks, contents(picked), inRows(), i, rung, step, small, chip.canStep,
                                (r, st, c) -> chip.widthAt(normal, r, st, c), room);
                        rung = form[0]; step = form[1]; small = form[2] == 1;
                    }
                    // Too wide for its row in every form: it steps aside, whole or not at all, and keeps its row; only while
                    // the value on show doesn't fit either. Held that wide by a value it kept (one ±1000 ft fix), it shows
                    // at the row's width once its value fits again (RidingChipRows.stepsAside), and a new value fits it
                    // again (overRow).
                    chip.overRow = chip.widthAt(normal, rung, step, small) > room;
                    tooWide = RidingChipRows.stepsAside(chip.widthAt(normal, rung, step, small), chip.nowWidthAt(normal, rung, step, small), room);
                    widths[i] = Math.min(room, chip.widthAt(normal, rung, step, small));
                    chip.useRung(normal, rung, step, small, widths[i]);
                    chip.measure(MeasureSpec.makeMeasureSpec(widths[i], MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(rowHeight, MeasureSpec.EXACTLY));
                }
                showing[i] = inRow && chip.wanted && !tooWide;
            }
            // A chip widened past its widest values (a ±1000 ft fix) can make its row too wide: the row's last chip steps
            // aside, and nothing changes row (RidingChipRows.fitting).
            showing = split.fitting(widths, showing, gap, room);
            for (int i = 0; i < n; i++) {
                Chip chip = picked.get(i);
                if (chip.getVisibility() != (showing[i] ? VISIBLE : GONE)) chip.setVisibility(showing[i] ? VISIBLE : GONE);
            }
            // On the unit line, as wide as the chips showing, so the row's right end stays at the line's right edge.
            setMeasuredDimension(hug ? split.across(widths, showing, gap) : room, split.height(rowHeight, gap));
        }
        @Override protected void onLayout(boolean changed, int l, int t, int r, int b) {
            if (split == null) return;
            int gap = ui.dp(CHIP_GAP_DP);
            int[] left = split.lefts(widths, showing, gap);
            for (int i = 0; i < placed.size(); i++) {
                if (left[i] < 0) continue;
                Chip chip = placed.get(i);
                int top = split.row[i] * (rowHeight + gap);
                chip.layout(left[i], top, left[i] + chip.getMeasuredWidth(), top + chip.getMeasuredHeight());
            }
        }
    }

    /**
     * A small reading in a pill. Drive mode, battery temperature and the clock name themselves ("SPORT" in red like the
     * scooter's own badge, the thermometer or clock face with "31 °C" or "12:48") and look as they always have. Every other
     * reading carries its name ahead of its value, the tile's own names: the full one ("Average speed"), the short one
     * ("Avg"), then the tile's icon when that's narrower and no other chip in the group has it. It shows a value only; it
     * takes no taps, except Range at this pace while Volt is still learning, which carries its "?" after the dash and opens
     * the same sheet as the cell's (council 2.0.8 P3). Spoken, it's always the reading's full name and its value, whatever
     * the rung.
     *
     * Its widths are its widest: the widest value its reading can show (samples, every figure the font's widest) beside the
     * widest name it can carry at that step, so its fit never follows the value on show.
     */
    private final class Chip extends LinearLayout {
        private static final float MODE_SPACING = .06f;
        private static final int START_PADDING_DP = 14, END_PADDING_DP = 16, TIGHT_PADDING_DP = 6, ICON_DP = 18, ICON_GAP_DP = 6;
        private static final int HEIGHT_DP = 40;
        final String content;
        private final TextView name, text;
        /** Measure a name and the value at each rung; off screen, so trying a rung never disturbs the layout. */
        private final TextView nameProbe, probe;
        /** The thermometer or clock face of a chip that names itself; the reading's icon, a rung of its name, on the others. */
        private final View icon;
        private final String iconKey;
        private final boolean mode, namesItself;
        /** True for a reading with a compact form (GPS accuracy: a state's dash), whatever it shows now. */
        final boolean canStep;
        /** The text sizes, px, at the three-chip size. */
        private final float valuePx, namePx;
        /** The reading's names, full and short (the same when it has one name), from the same catalog its tile uses. */
        private String[] names = new String[0];
        /** Every pair of names the reading can carry (Range at this pace can take the scooter's or Volt's), its own first. */
        private String[][] nameSets = new String[0][];
        /** False for a chip with nothing to say (no drive mode yet): it steps aside. */
        boolean wanted = true;
        /** The reading, and the clock with seconds without its AM/PM for the tightest rung (null for any other). */
        private String full, tight;
        /** A GPS state's dash, shown in place of its words when in full the chip would step aside (fitChips); null otherwise. */
        String compact;
        private boolean compactShown;
        /**
         * True when the fit planned this chip's compact form (its widest state's words don't fit), with the width it has:
         * a state whose own words fit that width shows them, a longer one its dash (GpsAccuracyValidation). The chip's
         * place in the row never changes with the state; only its text does.
         */
        private boolean compactPlanned;
        /** True while a column fits this chip to the value on show, its widest being too wide for it (fitColumn). */
        boolean followsValue;
        /**
         * True while Focus's rows hold this chip at its row's width, the values it kept being wider than the row in every
         * form: it shows only while the value on show fits there, so each new value fits it again (ChipRows).
         */
        boolean overRow;
        /** Trace's column: the rung this chip keeps its width at once it widened (fitColumn, RidingChipFit.Hold). */
        final RidingChipFit.Hold hold = new RidingChipFit.Hold();
        private int rung = RidingChipFit.FULL, size = RidingChipFit.SIZE_NORMAL;
        /** The widest values, every figure the widest: in full, on the tightest rung, and in compact form. */
        private String[] fullSamples = new String[0], tightSamples = new String[0], compactSamples = new String[0];
        /** The language's figures 0 to 9, and the index of the font's widest (-1 until measured). */
        private String digits;
        private int widestDigit = -1;
        /** Widths worked out, [size][rung][step + 1][compact], plus one (0: not yet). */
        private int[][][][] widths = newWidths();
        /**
         * The samples this chip is sized from now, and the values shown that were wider (a drive mode the samples lack, an
         * odometer past 99,999.9, a usual-room reading going past its usual values): kept, so the chip widens once and stays.
         */
        private final RidingChipFit.Reserve reserve = new RidingChipFit.Reserve();
        /** The reading's samples by form ([RidingChipFit.FORM_FULL...][]): its widest, and its usual ones (null without). */
        private String[][] strictForms, usualForms;
        /** Measures a value at the three-chip size, without letter spacing. */
        private Paint ruler;
        /**
         * The samples #493 sized every chip from, [form][]: the widest values with any value kept past them, whatever the
         * usual room. Trace's column fits and takes its width from these (fitColumn), so a usual-room reading going past its
         * usual values never changes the column, and the column is as wide as it was before usual room.
         */
        private String[][] widestForms;
        /** Widths from widestForms, as widths. */
        private int[][][][] widestWidths = newWidths();
        /** The same from strictForms alone (strictWidthAt). */
        private int[][][][] strictWidths = newWidths();
        Chip(String content) {
            super(host.activity());
            this.content = content;
            mode = RidingLayout.DRIVE_MODE.equals(content);
            namesItself = RidingLayout.chipNamesItself(content);
            canStep = RidingLayout.GPS_ACCURACY.equals(content);
            setOrientation(HORIZONTAL);
            setGravity(Gravity.CENTER);
            setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);
            setFocusable(true);
            setMinimumHeight(ui.dp(HEIGHT_DP));
            setPaddingRelative(ui.dp(START_PADDING_DP), ui.dp(4), ui.dp(END_PADDING_DP), ui.dp(4));
            setBackground(ui.shape(mode ? ui.accent : cardColor(), 20, 0));
            // The same icon its tile shows: the thermometer, the clock face, the speedometer and so on. Drive mode's chip is
            // the scooter's red badge, as it always was, so its tile's gear-shift icon stays off it.
            iconKey = mode ? null : shown(content, SystemClock.elapsedRealtime(), units()).icon;
            icon = iconKey == null ? null : ui.icon(iconKey, ICON_DP, ui.muted);
            if (icon != null) {
                LayoutParams p = new LayoutParams(ui.dp(ICON_DP), ui.dp(ICON_DP));
                p.setMarginEnd(ui.dp(ICON_GAP_DP));
                addView(icon, p);
                if (!namesItself) icon.setVisibility(GONE);
            }
            name = nameLabel();
            name.setVisibility(namesItself ? GONE : VISIBLE);
            LayoutParams nameSize = new LayoutParams(-2, -2);
            nameSize.setMarginEnd(ui.dp(ICON_GAP_DP));
            addView(name, nameSize);
            chrome.add(name);
            nameProbe = nameLabel();
            nameProbe.setLayoutParams(new LayoutParams(-2, -2));
            text = label();
            text.setTextColor(mode ? ui.onAccent : ui.text);
            text.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
            if (mode) text.setLetterSpacing(MODE_SPACING);
            addView(text, new LayoutParams(-2, -2));
            probe = label();
            // TextView needs layout params to re-measure after a text change, even off screen.
            probe.setLayoutParams(new LayoutParams(-2, -2));
            if (clockSeconds && RidingLayout.CLOCK.equals(content)) {
                // Figures of one width, so the chip never changes width as the seconds tick.
                text.setFontFeatureSettings("tnum");
                probe.setFontFeatureSettings("tnum");
            }
            valuePx = text.getTextSize();
            namePx = name.getTextSize();
            useSamples(units());
        }
        private int[][][][] newWidths() { return new int[RidingChipFit.SIZES][RidingChipFit.RUNGS][RidingChipFit.NAME_ICON + 2][2]; }
        private TextView label() {
            TextView label = ui.text(T.ridingNoValue(), labelSp(17), true);
            label.setTypeface(ui.bold());
            label.setMaxLines(1);
            return label;
        }
        /** The reading's name, as a tile's label: muted, never smaller than the label size and never broken. */
        private TextView nameLabel() {
            TextView label = ui.text("", labelSp(LABEL_SP), false);
            label.setTypeface(ui.medium());
            label.setTextColor(ui.muted);
            label.setMaxLines(1);
            label.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
            return label;
        }
        /**
         * This chip's marks for RidingChipFit.nameStep: its own full name, short name and icon; a chip that names itself, its
         * icon. Its own names, not the ones on show, so the marks never change while riding.
         */
        String[] marks() {
            String iconMark = RidingChipFit.iconMark(iconKey);
            if (namesItself || nameSets.length == 0 || nameSets[0].length == 0) return new String[]{null, null, iconMark};
            String[] own = nameSets[0];
            return new String[]{own[0], own[own.length - 1], iconMark};
        }
        private int measured(TextView probe, CharSequence value) {
            if (!TextUtils.equals(probe.getText(), value)) probe.setText(value);
            probe.measure(MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED), MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED));
            return probe.getMeasuredWidth();
        }
        private void sized(TextView view, float px) {
            if (view.getTextSize() != px) view.setTextSize(TypedValue.COMPLEX_UNIT_PX, px);
        }
        private float scale(int size) { return RidingChipFit.SIZE_SCALE[size]; }
        private int iconPx(int size) { return ui.dp(ICON_DP * scale(size)); }
        /** The name text a step shows from a pair of names, or null at no name. */
        private String nameAt(String[] from, int step) { return step < 0 || from.length == 0 ? null : from[Math.min(step, from.length - 1)]; }
        /** The widest name a step can show at a size, over every pair of names the reading can carry. */
        private int nameWidth(int size, int step) {
            sized(nameProbe, namePx * scale(size));
            int widest = 0;
            for (String[] set : nameSets) {
                String at = nameAt(set, step);
                if (at != null) widest = Math.max(widest, measured(nameProbe, at));
            }
            return widest;
        }
        /** True when a step shows the icon in place of a name: it has one, and it's narrower than every short name. */
        private boolean iconAt(int size, int step) {
            if (step != RidingChipFit.NAME_ICON || icon == null || nameSets.length == 0) return false;
            sized(nameProbe, namePx * scale(size));
            for (String[] set : nameSets) {
                String at = nameAt(set, step);
                if (at != null && iconPx(size) >= measured(nameProbe, at)) return false;
            }
            return true;
        }
        /** This chip's whole width at a RidingChipFit rung and name step, at the three-chip size. */
        int widthAt(int rung, int step) { return widthAt(RidingChipFit.SIZE_NORMAL, rung, step, false); }
        /** The same at a size, with its compact value (a GPS state's dash) when compactForm. */
        int widthAt(int size, int rung, int step, boolean compactForm) {
            int[] cell = widths[size][rung][step + 1];
            int form = compactForm ? 1 : 0;
            if (cell[form] == 0) cell[form] = measureWidth(size, rung, step, compactForm) + 1;
            return cell[form] - 1;
        }
        private int measureWidth(int size, int rung, int step, boolean compactForm) {
            return measureWidth(size, rung, step, compactForm && canStep ? compactSamples : rung == RidingChipFit.TIGHT ? tightSamples : fullSamples);
        }
        /**
         * The same from the widest values (widestForms), as #493 sized it: the room Trace's column fits and keeps for this
         * chip, which draws at its own width inside it. A reading without usual room is sized from these anyway.
         */
        int widestWidthAt(int size, int rung, int step, boolean compactForm) {
            if (usualForms == null) return widthAt(size, rung, step, compactForm);
            int[] cell = widestWidths[size][rung][step + 1];
            int form = compactForm ? 1 : 0;
            if (cell[form] == 0) {
                int samples = compactForm && canStep ? RidingChipFit.FORM_COMPACT : rung == RidingChipFit.TIGHT ? RidingChipFit.FORM_TIGHT
                        : RidingChipFit.FORM_FULL;
                cell[form] = measureWidth(size, rung, step, widestForms[samples]) + 1;
            }
            return cell[form] - 1;
        }
        /**
         * The same from the reading's widest values alone, without the values kept past them: what Trace's column fits
         * and Focus's rows split from, so neither changes while riding (fitColumn, ChipRows).
         */
        int strictWidthAt(int size, int rung, int step, boolean compactForm) {
            int[] cell = strictWidths[size][rung][step + 1];
            int form = compactForm ? 1 : 0;
            if (cell[form] == 0) {
                int samples = compactForm && canStep ? RidingChipFit.FORM_COMPACT : rung == RidingChipFit.TIGHT ? RidingChipFit.FORM_TIGHT
                        : RidingChipFit.FORM_FULL;
                cell[form] = measureWidth(size, rung, step, strictForms[samples]) + 1;
            }
            return cell[form] - 1;
        }
        /** The chip's width at a size, rung and name step with the value on show (fitColumn's followValues). */
        int nowWidthAt(int size, int rung, int step, boolean compactForm) {
            String value = compactForm && canStep && compact != null ? compact : rung == RidingChipFit.TIGHT && tight != null ? tight : full;
            return value == null ? widthAt(size, rung, step, compactForm) : measureWidth(size, rung, step, new String[]{value});
        }
        /** The chip's width at a size, rung and name step with the widest of these values. */
        private int measureWidth(int size, int rung, int step, String[] values) {
            sized(probe, valuePx * scale(size));
            probe.setLetterSpacing(mode && rung == RidingChipFit.FULL ? MODE_SPACING : 0);
            int value = 0;
            for (String v : values) value = Math.max(value, measured(probe, v));
            // Still learning: the dash and its "?" must fit too (a chip sized from its widest values almost always has it).
            if (cue != null) value = Math.max(value, measured(probe, T.ridingNoValue()) + cueRoom(size));
            int padding = rung == RidingChipFit.TIGHT ? ui.dp(TIGHT_PADDING_DP) * 2 : ui.dp(START_PADDING_DP) + ui.dp(END_PADDING_DP);
            int mark = 0;
            if (namesItself) mark = icon != null && rung < RidingChipFit.NO_ICONS ? iconPx(size) + ui.dp(ICON_GAP_DP) : 0;
            else if (iconAt(size, step)) mark = iconPx(size) + ui.dp(ICON_GAP_DP);
            else if (step >= 0 && nameSets.length > 0) mark = nameWidth(size, step) + ui.dp(ICON_GAP_DP);
            return padding + mark + value;
        }
        /** This chip's height at a size: its tallest line with its padding, and never under its least height. */
        int heightAt(int size) {
            sized(probe, valuePx * scale(size));
            sized(nameProbe, namePx * scale(size));
            measured(probe, T.ridingNoValue());
            measured(nameProbe, T.ridingNoValue());
            int line = Math.max(probe.getMeasuredHeight(), nameProbe.getMeasuredHeight());
            return Math.max(ui.dp(HEIGHT_DP * scale(size)), line + ui.dp(4) * 2);
        }
        /** The name step this chip last took, beside its rung (-1 before its first fit, or with no name). */
        int shownStep = -1;
        /** Shows this chip at a size, RidingChipFit rung and name step. Setting the same again changes nothing, so measuring settles. */
        void useRung(int size, int rung, int step, boolean compactForm, int room) {
            this.rung = rung;
            shownStep = step;
            compactPlanned = compactForm;
            useSize(size);
            compactShown = compactForm && (room < 0 || full == null || measureWidth(size, rung, step, new String[]{full}) > room);
            CharSequence shown = textAt(rung, compactShown);
            if (!TextUtils.equals(text.getText(), shown)) text.setText(shown);
            if (mode) text.setLetterSpacing(rung == RidingChipFit.FULL ? MODE_SPACING : 0);
            boolean iconShown, nameShown;
            if (namesItself) { iconShown = rung < RidingChipFit.NO_ICONS; nameShown = false; }
            else {
                iconShown = iconAt(size, step);
                String shownName = iconShown ? null : nameAt(names, step);
                nameShown = shownName != null;
                if (nameShown && !TextUtils.equals(name.getText(), shownName)) name.setText(shownName);
            }
            if (icon != null && icon.getVisibility() != (iconShown ? VISIBLE : GONE)) icon.setVisibility(iconShown ? VISIBLE : GONE);
            if (name.getVisibility() != (nameShown ? VISIBLE : GONE)) name.setVisibility(nameShown ? VISIBLE : GONE);
            boolean tight = rung == RidingChipFit.TIGHT;
            int start = ui.dp(tight ? TIGHT_PADDING_DP : START_PADDING_DP), end = ui.dp(tight ? TIGHT_PADDING_DP : END_PADDING_DP);
            if (getPaddingStart() != start || getPaddingEnd() != end) setPaddingRelative(start, ui.dp(4), end, ui.dp(4));
        }
        /** Draws this chip's text, icon and height at a size (RidingChipFit.SIZE_SCALE). */
        private void useSize(int size) {
            if (this.size == size) return;
            this.size = size;
            sized(text, valuePx * scale(size));
            sized(name, namePx * scale(size));
            if (cue != null) text.setPaddingRelative(0, 0, cueRoom(size), 0);
            if (icon != null) {
                LayoutParams p = (LayoutParams) icon.getLayoutParams();
                p.width = iconPx(size);
                p.height = iconPx(size);
                icon.setLayoutParams(p);
            }
            setMinimumHeight(ui.dp(HEIGHT_DP * scale(size)));
        }
        /**
         * The text this chip shows at a rung: the clock's AM/PM goes on the tightest one, before the chip would; a GPS
         * state shows its dash when the fit asks for its compact form.
         */
        private CharSequence textAt(int rung, boolean compactForm) {
            if (compactForm && compact != null) return compact;
            return rung == RidingChipFit.TIGHT && tight != null ? tight : full != null ? full : text.getText();
        }
        /**
         * The reading's names, full then short, from its tile's ladder. Power keeps its own name (its tile's ladder starts
         * with the direction cue, which a chip says aloud instead), and Efficiency its name alone: its tile's short rung is
         * its unit, which the value already shows.
         */
        private String[] names(Shown s) {
            if (RidingLayout.POWER.equals(content)) return new String[]{powerName()};
            if (s.rungs.length == 0) return new String[0];
            if (RidingLayout.EFFICIENCY.equals(content)) return new String[]{s.rungs[0]};
            return new String[]{s.rungs[0], s.rungs[s.rungs.length - 1]};
        }
        /**
         * Every pair of names this reading can carry, its own first: a range names whose estimate it shows, which can be
         * another's when its own has no reading, and Trip names a recorded ride's distance.
         */
        private String[][] nameSets(String[] now) {
            switch (content) {
                case RidingLayout.RANGE_AT_PACE: case RidingLayout.RANGE_SCOOTER: case RidingLayout.RANGE_VOLT: {
                    // Only the names its kinds can carry (RidingFocus.kinds, namedAs), its own first: Volt's range never
                    // shows the scooter's figure, so reserving "Scooter's range" shortened its own name (the council on #493).
                    List<String> named = new ArrayList<>();
                    named.add(content);
                    for (RidingFocus.RangeKind kind : RidingFocus.kinds(content)) {
                        String as = RidingFocus.namedAs(content, kind);
                        if (!named.contains(as)) named.add(as);
                    }
                    String[][] out = new String[named.size()][];
                    for (int i = 0; i < out.length; i++) out[i] = rangeNames(named.get(i));
                    return out;
                }
                case RidingLayout.TRIP: {
                    String trip = T.ridingLabelTrip(), ride = T.ridingLabelRideDistance();
                    return new String[][]{{trip, trip}, {ride, ride}};
                }
                default: return now.length == 0 ? new String[0][] : new String[][]{now};
            }
        }
        /**
         * Takes the reading's widest values in these units (samples), with every figure the font's widest, and its usual
         * ones where it has them. A change (other units, clock format or language) fits the group again; the same values
         * change nothing. What the chip sizes from is the reserve's choice among them, with the values it kept (useForms).
         */
        private void useSamples(String units) {
            if (ruler == null) {
                ruler = new Paint(probe.getPaint());
                ruler.setTextSize(valuePx);
                ruler.setLetterSpacing(0);
            }
            if (digits == null) {
                StringBuilder all = new StringBuilder();
                for (int d = 0; d <= 9; d++) all.append(Fmt.integer(d));
                digits = all.toString();
                // By the measure Reserve.see takes, in fractional pixels: whole-pixel widths tie (RidingChipFit.widestDigit).
                float[] figures = null;
                if (digits.length() == 10) {
                    figures = new float[10];
                    for (int d = 0; d <= 9; d++) figures[d] = ruler.measureText(digits, d, d + 1);
                }
                widestDigit = RidingChipFit.widestDigit(figures);
            }
            String[][] strict = forms(samples(content, units, true, false));
            if (!java.util.Arrays.deepEquals(strict, strictForms)) {
                strictForms = strict;
                strictWidths = newWidths();
            }
            usualForms = RidingLayout.chipHasUsualRoom(content) ? forms(samples(content, units, true, true)) : null;
            useForms();
        }
        /** Sample values by form, [RidingChipFit.FORM_FULL...][], every figure the font's widest. */
        private String[][] forms(List<Shown> samples) {
            List<String> fulls = new ArrayList<>(), tights = new ArrayList<>(), compacts = new ArrayList<>();
            for (Shown s : samples) {
                String value = s.seconds || s.spoken == null ? s.main.toString() : s.spoken;
                String tightValue = s.seconds && s.mainShort != null ? s.mainShort.toString() : value;
                String compactValue = !s.seconds && s.mainShort != null ? s.mainShort.toString() : value;
                fulls.add(RidingChipFit.widened(value, digits, widestDigit));
                tights.add(RidingChipFit.widened(tightValue, digits, widestDigit));
                compacts.add(RidingChipFit.widened(compactValue, digits, widestDigit));
            }
            String[][] forms = new String[RidingChipFit.FORMS][];
            forms[RidingChipFit.FORM_FULL] = fulls.toArray(new String[0]);
            forms[RidingChipFit.FORM_TIGHT] = tights.toArray(new String[0]);
            forms[RidingChipFit.FORM_COMPACT] = compacts.toArray(new String[0]);
            return forms;
        }
        /** Sizes the chip from the reserve's samples; a change fits the group again, the same samples change nothing. */
        private void useForms() {
            boolean changed = false;
            String[][] widest = reserve.samples(null, strictForms);
            if (!java.util.Arrays.deepEquals(widest, widestForms)) {
                widestForms = widest;
                widestWidths = newWidths();
                changed = true;
            }
            String[][] forms = reserve.samples(usualForms, strictForms);
            String[] f = forms[RidingChipFit.FORM_FULL], t = forms[RidingChipFit.FORM_TIGHT], c = forms[RidingChipFit.FORM_COMPACT];
            if (!java.util.Arrays.equals(f, fullSamples) || !java.util.Arrays.equals(t, tightSamples) || !java.util.Arrays.equals(c, compactSamples)) {
                fullSamples = f;
                tightSamples = t;
                compactSamples = c;
                widths = newWidths();
                changed = true;
            }
            if (changed) requestLayout();
        }
        /** Range at this pace's "?" while Volt is still learning, or null. */
        private LearningCue cue;
        private RangeLearning.Why learning = RangeLearning.Why.NONE;
        private String learningTitle;
        /**
         * Shows or drops the "?" after the value; while it shows, a tap on the chip explains it. The dash then stands alone
         * (no unit beside it), and the value leaves the circle's room after it, counted in every width (measureWidth), so a
         * chip that follows its value makes room for it and one sized from its widest values almost always has it already.
         */
        private void learning(Shown s) {
            learning = s.learning;
            learningTitle = s.rungs.length > 0 ? s.rungs[0] : null;
            boolean wanted = learning != RangeLearning.Why.NONE;
            if (cue != null) cue.why = learning;
            if (wanted == (cue != null)) return;
            if (wanted) {
                cue = new LearningCue(null, this);
                cue.why = learning;
                cues.add(cue);
                setOnClickListener(v -> learningTap(learning, learningTitle));
            } else {
                cue.dispose();
                cues.remove(cue);
                cue = null;
                setOnClickListener(null);
                setClickable(false);
            }
            text.setPaddingRelative(0, 0, cueRoom(size), 0);
            widths = newWidths();
            widestWidths = newWidths();
            strictWidths = newWidths();
            requestLayout();
        }
        /** The room the "?" takes after the value at a size, px: a gap and the circle, sized from the chip's name (0 without). */
        private int cueRoom(int size) { return cue == null ? 0 : Math.round(namePx * scale(size) + ui.dp(LearningCue.CHIP_GAP_DP)); }
        void show(long now, String units) {
            Shown s = shown(content, now, units);
            learning(s);
            if (s.inferredWatts != null) {
                // An inferred regen reading: a chip has no room for the "direction unknown" cue, so it shows the size alone
                // (RidingPowerCue's last rung), and the cue is heard with it.
                split(s, Fmt.quantity(Fmt.integerNumber(Math.round(RidingPowerCue.shownWatts(s.inferredWatts,
                        RidingValues.Direction.REGEN_INFERRED, RidingPowerCue.NONE))), Fmt.unit(UnitCode.WATT)));
            }
            if (!namesItself) {
                String[] fresh = names(s);
                if (!java.util.Arrays.equals(fresh, names)) {
                    names = fresh;
                    String[][] sets = nameSets(fresh);
                    if (!java.util.Arrays.deepEquals(sets, nameSets)) {
                        // Other names in reach (a new language): fit again. Names within reach only swap the text shown.
                        nameSets = sets;
                        widths = newWidths();
                        widestWidths = newWidths();
                        strictWidths = newWidths();
                        requestLayout();
                    }
                    String shownName = nameAt(names, shownStep < 0 ? RidingChipFit.NAME_FULL : shownStep);
                    if (shownName != null && !TextUtils.equals(name.getText(), shownName)) name.setText(shownName);
                }
            }
            // The formatted reading as it's spoken ("31 °C", "SPORT", "12:48", "14.2 mph"), or the dash.
            String value = s.spoken != null ? s.spoken : s.main.toString();
            // The clock with seconds shows its time to the second; a screen reader still hears the minute.
            if (s.seconds) value = s.main.toString();
            // No reading yet: the dash keeps the reading's unit beside it ("— Wh/mi"), dim like the dash, so a pill sized for
            // its widest value reads as a reading waiting for a value rather than an empty pill. Its size never changes: the
            // unit and dash are always narrower than the widest value.
            // With the "?" (still learning), the dash stands alone: the circle takes the unit's place.
            if (s.spoken == null && !mode && !s.seconds && cue == null) value = emptyValue(value, units);
            String was = full;
            full = value;
            // A planned compact form shows a state's words where they fit: a new state works that out again.
            if (RidingChipFit.refitsCompact(compactPlanned, was, full) || (followsValue || overRow) && !TextUtils.equals(was, full)) requestLayout();
            tight = s.seconds && s.mainShort != null ? s.mainShort.toString() : null;
            // The dash in place of a state's words, where the fit asked for it; a reading in figures shows as it is.
            compact = !s.seconds && s.mainShort != null ? s.mainShort.toString() : null;
            // This reading's samples in these units first, so a new unit is measured against its own samples.
            useSamples(units);
            // A value wider than the samples, in any form the chip could be sized in, widens it once (RidingChipFit.Reserve).
            if (reserve.see(RidingChipFit.drawnByForm(full, tight, compact), usualForms, strictForms, ruler::measureText, digits, widestDigit))
                useForms();
            CharSequence shown = textAt(rung, compactShown);
            if (!TextUtils.equals(text.getText(), shown)) text.setText(shown);
            int color = mode ? ui.onAccent : s.color;
            if (text.getCurrentTextColor() != color) text.setTextColor(color);
            // A mode chip with no mode would be an empty red badge: it steps aside until the scooter says.
            boolean want = !(mode && s.spoken == null);
            if (want != wanted) { wanted = want; requestLayout(); }
            if (!(getParent() instanceof ChipRow) && !(getParent() instanceof ChipColumn) && !(getParent() instanceof ChipRows)) {
                int visible = want ? VISIBLE : GONE;
                if (getVisibility() != visible) setVisibility(visible);
            }
            String spokenName = s.rungs.length > 0 ? s.name() : s.main.toString();
            setContentDescription(spokenReading(spokenName, s.spoken == null ? null : s.spokenFull()));
        }
        /**
         * The no-reading dash with the unit the reading's values carry, where the language puts it (RidingChipFit.emptyValue:
         * "— Wh/mi", "—%", Turkish "%—"), or the dash alone for a reading without one (a clock, a stopwatch).
         */
        private String emptyValue(String dash, String units) {
            for (Shown x : samples(content, units, false)) {
                if (x.spoken == null) continue;
                String value = RidingChipFit.emptyValue(dash, x.prefix, x.suffix);
                if (!value.equals(dash)) return value;
            }
            return dash;
        }
        @Override public void onInitializeAccessibilityNodeInfo(android.view.accessibility.AccessibilityNodeInfo info) {
            super.onInitializeAccessibilityNodeInfo(info);
            String now = spokenNow(content);
            if (now != null) info.setContentDescription(now);
            if (cue == null) return;
            info.addAction(new android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_CLICK, T.ridingRangeLearningOpen()));
        }
    }

    /**
     * Halo's ring around the big number: a 270° arc open at the bottom, as the dashboard's gauge.
     * For speed it fills to the current speed on a scale that starts at 20 mph (30 km/h) and grows
     * to the fastest speed seen, a white tick marks this ride's max and a dot its average, and the
     * caption under the number says "max 22.1". It can show battery or power instead; for battery the caption
     * says its percentage, the way the speed ring's says the max. Each new
     * reading glides in (GaugeSmoother) and never runs ahead of the latest real one.
     */
    private final class Ring extends ViewGroup {
        private final String content;
        private final Cell number;
        private final TextView caption;
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final GaugeSmoother smoother = new GaugeSmoother();
        private long sampleMs = -1;
        private boolean present;
        private int color;
        private float maxShare = -1, averageShare = -1;
        Ring(String content, Cell number, TextView caption) {
            super(host.activity());
            this.content = content;
            this.number = number;
            this.caption = caption;
            setWillNotDraw(false);
            setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
            addView(number);
            caption.setGravity(Gravity.CENTER);
            caption.setTextColor(ui.muted);
            caption.setVisibility(INVISIBLE);
            addView(caption);
            paint.setStrokeCap(Paint.Cap.ROUND);
        }
        private float size() { return Math.min(getWidth(), getHeight()); }
        @Override protected void onMeasure(int widthSpec, int heightSpec) {
            int w = MeasureSpec.getSize(widthSpec), h = MeasureSpec.getSize(heightSpec);
            setMeasuredDimension(w, h);
            int s = Math.min(w, h);
            number.measure(MeasureSpec.makeMeasureSpec(Math.round(s * .64f), MeasureSpec.EXACTLY),
                    MeasureSpec.makeMeasureSpec(Math.round(s * .46f), MeasureSpec.EXACTLY));
            caption.measure(MeasureSpec.makeMeasureSpec(Math.round(s * .62f), MeasureSpec.EXACTLY),
                    MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED));
        }
        @Override protected void onLayout(boolean changed, int l, int t, int r, int b) {
            int w = r - l, h = b - t, s = Math.min(w, h);
            float top = (h - s) / 2f, cx = w / 2f;
            int nw = number.getMeasuredWidth(), nh = number.getMeasuredHeight();
            int ny = Math.round(top + s * .49f - nh / 2f);
            number.layout(Math.round(cx - nw / 2f), ny, Math.round(cx + nw / 2f), ny + nh);
            int cw = caption.getMeasuredWidth(), ch = caption.getMeasuredHeight();
            int cy = Math.round(top + s * .86f - ch / 2f);
            caption.layout(Math.round(cx - cw / 2f), cy, Math.round(cx + cw / 2f), cy + ch);
        }
        void show(long now, String units) {
            RidingValues v = session.values;
            Double value = null;
            double top = 1;
            long interval = -1;
            boolean regenPower = false;
            RidingValues.Reading sample = null;
            int tint = ui.accent;
            String text = null, spoken = null;
            boolean dimCaption = false;
            maxShare = -1;
            averageShare = -1;
            if (RidingLayout.BATTERY.equals(content)) {
                sample = v.reading(RidingValues.BATTERY_KEY, now);
                if (sample != null) {
                    value = sample.value;
                    tint = bandColor(RidingValues.band(sample.value), sample.stale);
                    // Its percentage under the speed's unit, where the speed ring shows this ride's max (a tester asked, owner agreed).
                    // The same reading the battery tile shows, and its name for a screen reader.
                    Shown battery = shown(RidingLayout.BATTERY, now, units);
                    text = battery.spoken;
                    if (text != null) spoken = spokenReading(battery.name(), text);
                    dimCaption = sample.stale;
                }
                top = 100;
            } else if (RidingLayout.POWER.equals(content)) {
                RidingValues.Power p = v.shownPower(now);
                sample = v.shownPowerReading(now);
                if (p.watts != null) {
                    value = Math.abs(p.watts);
                    boolean regen = p.direction.regen() && p.watts < 0;
                    regenPower = regen;
                    tint = regen && p.direction == RidingValues.Direction.REGEN ? ui.ok
                            : p.direction == RidingValues.Direction.UNKNOWN || p.direction == RidingValues.Direction.REGEN_INFERRED ? ui.muted : ui.accent;
                    top = regen ? v.scale().regenW : v.scale().drawW;
                }
            } else {
                RidingValues.Speed speed = v.shownSpeed(now);
                sample = v.shownSpeedReading(now);
                top = RidingFrames.ringTop(fastestKmh > 0 ? fastestKmh : null, units);
                if (speed.kmh != null) { value = RidingFocus.distance(speed.kmh, units); if (speed.stale) tint = ui.dim; }
                Double maxKmh = v.shownMaxKmh(session.maxKmh(), now), averageKmh = session.averageKmh();
                if (maxKmh != null) maxShare = RidingFrames.share(RidingFocus.distance(maxKmh, units), top);
                if (averageKmh != null) averageShare = RidingFrames.share(RidingFocus.distance(averageKmh, units), top);
                if (speed.kmh == null && speed.lastKmh != null)
                    text = T.ridingSpeedLast(T.fmtQuantity(Fmt.decimal(Locale.US, RidingFocus.distance(speed.lastKmh, units), 1), speedUnit(units).symbol()));
                else if (maxKmh != null)
                    text = T.ridingRingMax(T.fmtQuantity(Fmt.decimal(Locale.US, RidingFocus.distance(maxKmh, units), 1), speedUnit(units).symbol()));
            }
            if (text == null) caption.setVisibility(INVISIBLE);
            else {
                if (!TextUtils.equals(caption.getText(), text)) caption.setText(text);
                // A bare percentage says what it is aloud: the battery's name, then its value.
                if (!TextUtils.equals(caption.getContentDescription(), spoken)) caption.setContentDescription(spoken);
                dimCaption |= RidingLayout.RING_SPEED.equals(content) && v.shownSpeed(now).kmh == null;
                caption.setTextColor(dimCaption ? ui.dim : ui.muted);
                caption.setVisibility(VISIBLE);
            }
            color = tint;
            present = value != null;
            float share = RidingFrames.share(value, top);
            if (!present) smoother.snap(0, now);
            else if (sample != null && RidingLayout.POWER.equals(content)) {
                // Power follows sign corrections; regen is followed as a negative share, so a change of sign restarts from empty.
                boolean fresh = sample.updatedMs != sampleMs;
                sampleMs = sample.updatedMs;
                smoother.follow(regenPower ? -share : share, Math.max(1, sample.intervalMs), fresh, now);
            } else if (sample != null && sample.updatedMs != sampleMs) {
                sampleMs = sample.updatedMs;
                smoother.setTarget(share, Math.max(1, sample.intervalMs), now);
            } else if (!smoother.started()) smoother.snap(share, now);
            invalidate();
        }
        @Override protected void onDraw(Canvas canvas) {
            float s = size();
            if (s <= 0) return;
            float stroke = s * .065f;
            float cx = getWidth() / 2f, cy = (getHeight() - s) / 2f + s / 2f;
            RectF box = new RectF(cx - s / 2 + stroke, cy - s / 2 + stroke, cx + s / 2 - stroke, cy + s / 2 - stroke);
            paint.setShader(null);
            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeWidth(stroke);
            paint.setColor(cardColor());
            canvas.drawArc(box, RidingFrames.RING_START_DEG, RidingFrames.RING_SWEEP_DEG, false, paint);
            // Scale ticks inside the arc, at each sixth of the sweep.
            paint.setColor(ui.outline);
            paint.setStrokeWidth(Math.max(1, ui.dp(2)));
            float radius = box.width() / 2;
            for (int i = 0; i <= 6; i++) {
                double a = Math.toRadians(RidingFrames.RING_START_DEG + RidingFrames.RING_SWEEP_DEG * i / 6f);
                float r1 = radius - stroke * 1.25f, r2 = r1 - stroke * .55f;
                canvas.drawLine(cx + (float) Math.cos(a) * r1, cy + (float) Math.sin(a) * r1, cx + (float) Math.cos(a) * r2, cy + (float) Math.sin(a) * r2, paint);
            }
            long now = SystemClock.elapsedRealtime();
            // Regen power is followed as a negative share (Ring.show); the arc is its size.
            double share = present && smoother.started() ? Math.min(1, Math.abs(smoother.value(now))) : 0;
            paint.setStrokeWidth(stroke);
            if (present && share > .002) {
                if (color == ui.accent) paint.setShader(new LinearGradient(0, box.bottom, 0, box.top, ui.accentDeep, ui.accent, Shader.TileMode.CLAMP));
                else paint.setColor(color);
                canvas.drawArc(box, RidingFrames.RING_START_DEG, (float) (RidingFrames.RING_SWEEP_DEG * share), false, paint);
                paint.setShader(null);
            }
            // This ride's max as a white tick across the track, its average as a dot on it.
            if (maxShare >= 0) {
                double a = Math.toRadians(RidingFrames.ringAngle(maxShare));
                float r1 = radius + stroke * .85f, r2 = radius - stroke * .85f;
                paint.setColor(ui.text);
                paint.setStrokeWidth(Math.max(2, ui.dp(3)));
                canvas.drawLine(cx + (float) Math.cos(a) * r1, cy + (float) Math.sin(a) * r1, cx + (float) Math.cos(a) * r2, cy + (float) Math.sin(a) * r2, paint);
            }
            if (averageShare >= 0) {
                double a = Math.toRadians(RidingFrames.ringAngle(averageShare));
                paint.setStyle(Paint.Style.FILL);
                paint.setColor(ui.text);
                canvas.drawCircle(cx + (float) Math.cos(a) * radius, cy + (float) Math.sin(a) * radius, stroke * .2f, paint);
            }
            paint.setStyle(Paint.Style.STROKE);
            if (present && !smoother.settled(now, .002)) postInvalidateOnAnimation();
        }
    }

    /**
     * Trace's live chart: the last minute of speed (a line) over power (an area, red above the zero
     * line for draw, green below it for regen, grey where the direction isn't known). Only real
     * readings are drawn: a gap in the data is a gap, never a zero, and nothing runs past the
     * latest reading. Speed shares the ring's scale and power the bar's.
     */
    private final class TraceView extends View {
        private final String content;
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG), label = new Paint(Paint.ANTI_ALIAS_FLAG);
        private List<RidingValues.TracePoint> speeds = new ArrayList<>(), powers = new ArrayList<>();
        private long now;
        private double speedTop = 1;
        private String units;
        TraceView(String content) {
            super(host.activity());
            this.content = content;
            setContentDescription(T.ridingTraceDescription());
            label.setTypeface(ui.medium());
            label.setTextSize(ui.dp(labelSp(14) * ui.textScale));
        }
        private boolean showsSpeed() { return !RidingLayout.TRACE_POWER.equals(content); }
        private boolean showsPower() { return !RidingLayout.TRACE_SPEED.equals(content); }
        void show(long nowMs, String units) {
            now = nowMs;
            this.units = units;
            speeds = showsSpeed() ? session.values.speedTrace(nowMs, RidingFrames.TRACE_WINDOW_MS) : new ArrayList<>();
            powers = showsPower() ? session.values.powerTrace(nowMs, RidingFrames.TRACE_WINDOW_MS) : new ArrayList<>();
            speedTop = RidingFrames.ringTop(fastestKmh > 0 ? fastestKmh : null, units);
            invalidate();
        }
        @Override protected void onDraw(Canvas canvas) {
            float w = getWidth(), h = getHeight();
            if (w <= 0 || h <= 0 || units == null) return;
            paint.setShader(null);
            paint.setStyle(Paint.Style.FILL);
            paint.setColor(cardColor());
            canvas.drawRoundRect(new RectF(0, 0, w, h), ui.dp(20), ui.dp(20), paint);
            float pad = ui.dp(14);
            Paint.FontMetrics fm = label.getFontMetrics();
            float lineH = fm.descent - fm.ascent;
            // The key across the top: each entry only while it fits whole.
            float x = pad, keyY = pad - fm.ascent;
            List<Object[]> key = new ArrayList<>();
            if (showsSpeed()) key.add(new Object[]{T.ridingLabelSpeed(), ui.text});
            if (showsPower()) { key.add(new Object[]{powerName(), ui.accent}); key.add(new Object[]{T.ridingTraceRegen(), ui.ok}); }
            for (Object[] k : key) {
                String name = (String) k[0];
                float need = ui.dp(22) + label.measureText(name);
                if (x + need > w - pad) break;
                paint.setColor((Integer) k[1]);
                float sy = keyY - lineH * .3f;
                canvas.drawRoundRect(new RectF(x, sy - ui.dp(2), x + ui.dp(16), sy + ui.dp(2)), ui.dp(2), ui.dp(2), paint);
                label.setColor(ui.muted);
                canvas.drawText(name, x + ui.dp(22), keyY, label);
                x += need + ui.dp(16);
            }
            // The time axis along the bottom.
            float axisY = h - pad - fm.descent;
            label.setColor(ui.dim);
            String start = T.ridingTraceStart(), end = T.ridingTraceNow();
            canvas.drawText(start, pad, axisY, label);
            canvas.drawText(end, w - pad - label.measureText(end), axisY, label);
            float plotTop = pad + lineH + ui.dp(10), plotBottom = axisY + fm.ascent - ui.dp(8);
            float plotH = plotBottom - plotTop, plotW = w - pad * 2;
            if (plotH <= ui.dp(12) || plotW <= 0) return;
            RidingValues.PowerScale scale = session.values.scale();
            if (showsPower()) {
                float zero = plotTop + plotH * RidingFrames.TRACE_ZERO;
                for (List<RidingValues.TracePoint> run : RidingFrames.runs(powers)) {
                    // A run splits again where the direction becomes confirmed or not, so each part takes its own colour.
                    int from = 0;
                    for (int i = 1; i <= run.size(); i++) {
                        if (i < run.size() && run.get(i).directionUnconfirmed == run.get(from).directionUnconfirmed) continue;
                        area(canvas, run.subList(from > 0 ? from - 1 : 0, i), run.get(from).directionUnconfirmed, scale, pad, plotTop, plotH, plotW, zero);
                        from = i;
                    }
                }
                paint.setStyle(Paint.Style.FILL);
                paint.setColor(ui.outline);
                canvas.drawRect(pad, zero - Math.max(1, ui.dp(1)) / 2f, pad + plotW, zero + Math.max(1, ui.dp(1)) / 2f, paint);
            }
            if (showsSpeed()) {
                paint.setStyle(Paint.Style.STROKE);
                paint.setStrokeWidth(ui.dp(3));
                paint.setStrokeCap(Paint.Cap.ROUND);
                paint.setStrokeJoin(Paint.Join.ROUND);
                paint.setColor(ui.text);
                for (List<RidingValues.TracePoint> run : RidingFrames.runs(speeds)) {
                    Path line = new Path();
                    for (int i = 0; i < run.size(); i++) {
                        RidingValues.TracePoint p = run.get(i);
                        float px = pad + plotW * RidingFrames.x(p.t, now), py = plotTop + plotH * RidingFrames.speedY(p.value, speedTop, units);
                        if (i == 0) line.moveTo(px, py); else line.lineTo(px, py);
                    }
                    if (run.size() == 1) {
                        RidingValues.TracePoint p = run.get(0);
                        paint.setStyle(Paint.Style.FILL);
                        canvas.drawCircle(pad + plotW * RidingFrames.x(p.t, now), plotTop + plotH * RidingFrames.speedY(p.value, speedTop, units), ui.dp(2.5f), paint);
                        paint.setStyle(Paint.Style.STROKE);
                    } else canvas.drawPath(line, paint);
                }
                if (!speeds.isEmpty()) {
                    RidingValues.TracePoint last = speeds.get(speeds.size() - 1);
                    paint.setStyle(Paint.Style.FILL);
                    canvas.drawCircle(pad + plotW * RidingFrames.x(last.t, now), plotTop + plotH * RidingFrames.speedY(last.value, speedTop, units), ui.dp(5), paint);
                }
            }
        }
        /** One part of a run as a filled area to the zero line: draw above it, regen below, grey without a known direction. */
        private void area(Canvas canvas, List<RidingValues.TracePoint> part, boolean unknown, RidingValues.PowerScale scale,
                float pad, float plotTop, float plotH, float plotW, float zero) {
            if (part.isEmpty()) return;
            Path path = new Path();
            float firstX = pad + plotW * RidingFrames.x(part.get(0).t, now), lastX = firstX;
            path.moveTo(firstX, zero);
            for (RidingValues.TracePoint p : part) {
                lastX = pad + plotW * RidingFrames.x(p.t, now);
                path.lineTo(lastX, plotTop + plotH * RidingFrames.powerY(p.value, scale));
            }
            path.lineTo(lastX, zero);
            path.close();
            paint.setStyle(Paint.Style.FILL);
            if (unknown) {
                paint.setColor(Ui.withAlpha(ui.muted, 150));
                canvas.drawPath(path, paint);
                return;
            }
            canvas.save();
            canvas.clipRect(pad, plotTop, pad + plotW, zero);
            paint.setShader(new LinearGradient(0, plotTop, 0, zero, Ui.withAlpha(ui.accent, 220), Ui.withAlpha(ui.accentDeep, 70), Shader.TileMode.CLAMP));
            canvas.drawPath(path, paint);
            paint.setShader(null);
            canvas.restore();
            canvas.save();
            canvas.clipRect(pad, zero, pad + plotW, plotTop + plotH);
            paint.setColor(Ui.withAlpha(ui.ok, 200));
            canvas.drawPath(path, paint);
            canvas.restore();
        }
    }

    // Home's RIDE button.

    /**
     * Home's red RIDE button, left of the edit pencil (owner Q11 B: the speedometer icon, since the tab
     * bar's centre disc already shows the scooter). On a tight header it steps down to the icon alone in
     * the same red disc; the word never shrinks.
     */
    static View entry(ScreenHost host, Runnable open) {
        Ui ui = host.ui();
        Context context = host.activity();
        LinearLayout pill = new LinearLayout(context);
        pill.setOrientation(LinearLayout.HORIZONTAL);
        pill.setGravity(Gravity.CENTER);
        pill.setBackground(ui.shape(ui.accent, 100, 0));
        View icon = ui.icon("speed", 20, ui.onAccent);
        pill.addView(icon, new LinearLayout.LayoutParams(ui.dp(20), ui.dp(20)));
        TextView word = ui.text(T.ridingRideButton(), 14, true);
        word.setTextColor(ui.onAccent);
        word.setLetterSpacing(.06f);
        word.setMaxLines(1);
        LinearLayout.LayoutParams wordSpace = new LinearLayout.LayoutParams(-2, -2);
        wordSpace.setMarginStart(ui.dp(8));
        pill.addView(word, wordSpace);
        FrameLayout button = new FrameLayout(context) {
            @Override protected void onMeasure(int widthSpec, int heightSpec) {
                // The word stays while the labelled pill takes at most a third of the header row.
                float labelled = ui.dp(20 + 8 + 32) + word.getPaint().measureText(word.getText().toString());
                // The header spans the window: the Hub has no side rail (PR 11).
                float header = getResources().getDisplayMetrics().widthPixels;
                boolean fits = RidingFocus.rideLabelFits(labelled, header - ui.dp(36));
                word.setVisibility(fits ? VISIBLE : GONE);
                pill.setPadding(fits ? ui.dp(14) : 0, 0, fits ? ui.dp(18) : 0, 0);
                FrameLayout.LayoutParams p = (FrameLayout.LayoutParams) pill.getLayoutParams();
                p.width = fits ? -2 : ui.dp(40);
                super.onMeasure(widthSpec, heightSpec);
            }
        };
        button.setMinimumWidth(ui.dp(48));
        button.setMinimumHeight(ui.dp(48));
        button.addView(pill, new FrameLayout.LayoutParams(-2, ui.dp(40), Gravity.CENTER));
        button.setClickable(true);
        button.setFocusable(true);
        button.setContentDescription(T.ridingRideDescription());
        button.setOnClickListener(v -> open.run());
        ui.pressFeedback(button);
        return button;
    }

    /** The recording time's label rungs, "Recording" then "Rec." (French "Enreg.", "REC"); the Ride page's Record ride tile reuses them. */
    static String[] recordingRungs() { return new String[]{T.ridingLabelRecordingTime(), T.ridingLabelRecordingTimeShort()}; }
}
