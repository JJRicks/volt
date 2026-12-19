package com.jjricks.volt;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.app.Dialog;
import android.app.TimePickerDialog;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.le.ScanResult;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.RectF;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.SystemClock;
import android.text.Editable;
import android.text.TextWatcher;
import android.view.Choreographer;
import android.view.ContextThemeWrapper;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.view.WindowManager;
import android.view.MotionEvent;
import android.view.ViewConfiguration;
import android.view.accessibility.AccessibilityNodeInfo;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.SeekBar;
import android.widget.Switch;
import android.widget.TextView;
import android.widget.Toast;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Calendar;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.TimeZone;
import java.util.UUID;
import org.json.JSONObject;

/** Native adaptive shell. The foreground service owns Bluetooth and recordings. */
public final class MainActivity extends Activity implements ScreenHost {
    /** "Lock state unknown": the Home lock row's state while no lock state is known (also spoken by Clean's round Lock action). */
    static String lockUnknownText(){return T.mainLockStateUnknown();}
    private static final int BLUETOOTH_PERMISSION=101, NOTIFICATION_PERMISSION=102, ENABLE_BLUETOOTH=103,
            RIDE_LOCATION_PERMISSION=104, IMPORT_OWNER=201, SAVE_DOCUMENT=202, IMPORT_LAYOUTS=203;
    private static final long BODY_REFRESH_MS=1000;
    /** When Volt last left the screen (elapsed realtime) and the boot it was in; read once on return (HubNav.awayExpired). */
    private static final String HUB_AWAY_AT="hub_away_elapsed", HUB_AWAY_BOOT="hub_away_boot";
    private static final java.util.Set<String> preparingExports=java.util.Collections.synchronizedSet(new java.util.HashSet<String>());
    private final Handler handler=new Handler(Looper.getMainLooper());
    private final ConnectionFeedbackState connectionFeedback=new ConnectionFeedbackState(SystemClock::elapsedRealtime);
    private final ConnectionHapticPlayer connectionHaptics=new ConnectionHapticPlayer();
    private LiveStatsTitle liveStatsTitle;
    private static final String STATS_AWAY_AT="stats_away_elapsed", STATS_AWAY_BOOT="stats_away_boot";
    private static final long STATS_RETENTION_MS=10000L;
    /** Home's Lock bar as last built; null before any. Validations scroll it clear of Widgets' pinned dock. */
    private View dashboardLock;
    /** The Widgets Home dock (HubDock), where the tab bar was; null on every other page. */
    private HubDock dock;
    /** The navigation bar's height the dock's sheet runs on under (HubPages.dockInset: never the keyboard's), px. */
    private int dockInset;
    /**
     * The wide Clean Home (hub layout plan 1.11, PR 13): the scooter pane (homeScreen, built once per rebuild and kept while
     * pages change beside it) and the page pane's column (rightPage: the shown page's header and screen); both null on every
     * other layout. paneLocks counts the lock views the scooter pane registered; a page's own (Security's) come after them.
     */
    private CleanHomeScreen homeScreen;
    private LinearLayout rightPage;
    private int paneLocks;
    /** True while createScreen builds a page for the page pane: a page that splits into panes of its own keeps one. */
    private boolean paneHosted;
    /** The wide Home's panes: the scooter pane's and the page pane's minimum widths (dp). */
    private static final int PANE_LEFT_DP=320,PANE_RIGHT_DP=260;
    /** The window size, text size and language at which a subject's name could not fit the page pane: Home takes one pane there. */
    private static String onePaneHomeAt="";
    private final LinkedHashMap<String,Integer> scrollPositions=new LinkedHashMap<>();
    private ScooterService scooterService;
    private SharedPreferences preferences,documents;
    /** Saved scooters whose EU models note was dismissed while simulating: this session only, never stored (EuModelsNote.stored). */
    private final java.util.HashSet<String> euNotesHiddenInSimulation=new java.util.HashSet<>();
    private Ui design;
    private FoldMonitor fold;
    private FrameLayout root,pageFrame;
    /**
     * The column under the window's top: the page header, then pageFrame (the page's scroll and the dock). On the wide
     * Home's two panes, the page pane's column (rightPage): its header, then pageFrame with the page's scroll.
     */
    private LinearLayout pageContent;
    private ScrollView scroll;
    private AppScreen screen;
    /** Returns to the app (onResume): Battery & charging's HISTORY card loads again after each (ControlsScreen.refreshHistory). */
    private int resumes;
    /** First-run setup; while it is showing there is no header or tab bar. */
    private OnboardingScreen onboarding;
    /** Open riding mode (Home's RIDE button): kept across rotations and rebuilds; null when closed. */
    private RidingSession riding;
    /** Riding mode was open when the activity was recreated; it reopens once the service is bound. */
    private boolean ridingRestore;
    /** The open riding mode's ride time and distance when the activity was recreated; a reopen after Back starts from zero. */
    private RidingSession.Resume ridingResume;
    private TextView simulationNotice;
    private boolean displayedSimulation;
    private TextView connectionTitle,connectionAction,lockTitle,profileTitle,offlineTitle,offlineDetail;
    private View lockReady,lockOffline;
    private LockControl lockControl;
    /** One rider lock tap shared by every lock switch: shown at once, sent when the scooter takes writes. */
    private final LockTapQueue lockQueue=new LockTapQueue();
    /** The stopped gate (controls showing) and complete stop of the riding-mode switch that made the waiting tap. */
    private java.util.function.BooleanSupplier lockStoppedGate,lockStillGate;
    private boolean showDashboardDisconnect=true,compactLock;
    /**
     * Every lock card on the current dashboard (normally one; the All widgets example and older
     * saved dashboards can hold the full lock and the lock bar together). The activity's lock
     * fields always point at the first card; updates load each card's views in turn.
     */
    private final java.util.ArrayList<DashboardLockViews> dashboardLocks=new java.util.ArrayList<>();
    private static final class DashboardLockViews{
        TextView connectionAction,lockTitle,offlineTitle,offlineDetail;View lockReady,lockOffline;LockControl lockControl;boolean showDisconnect,compact;
        /** The card has shown the connection as the service reports it: only a change after that animates (a card built connected, or rebuilt as the service binds, is at rest). */
        boolean known;
    }
    private DashboardLockViews currentLockViews(){
        DashboardLockViews v=new DashboardLockViews();
        v.connectionAction=connectionAction;v.lockTitle=lockTitle;v.offlineTitle=offlineTitle;v.offlineDetail=offlineDetail;
        v.lockReady=lockReady;v.lockOffline=lockOffline;v.lockControl=lockControl;v.showDisconnect=showDashboardDisconnect;v.compact=compactLock;return v;
    }
    private void loadLockViews(DashboardLockViews v){
        connectionAction=v.connectionAction;lockTitle=v.lockTitle;offlineTitle=v.offlineTitle;offlineDetail=v.offlineDetail;
        lockReady=v.lockReady;lockOffline=v.lockOffline;lockControl=v.lockControl;showDashboardDisconnect=v.showDisconnect;compactLock=v.compact;
    }
    /** Adds the card just built, points the fields back at the first card, then refreshes all of them. */
    private View registerDashboardLock(View content){
        dashboardLocks.add(currentLockViews());
        loadLockViews(dashboardLocks.get(0));
        updateHeader();return content;
    }
    /** The page stack (Hub). selectedPage is always nav.current(): android-tests read it by reflection. */
    private HubNav nav=new HubNav();
    private String selectedPage=HubPages.HOME,scrollPage=HubPages.HOME;
    /** One-shot arguments for the next page built (ScreenHost.open); taken by rebuild, never saved. */
    private HubNav.Args pageArgs;
    /** Review's recovery-only Compatibility page: pageArgs is one-shot, so this keeps it through rebuilds while the page is in the stack. */
    private boolean compatibilityRecovery;
    /** The search page's query: kept across recreation and while a result's page is open above it; a fresh search starts empty. */
    private String searchQuery="";
    /** The reading a search result opened Data's Readings on, kept through rebuilds while Data is in the stack (HubNav.keptReading). */
    private String searchReading;
    private boolean bound,binding,resumed,destroyed,pendingConnect,pendingScan,expanded,rebuilding,applyingOwnerImport,importWaitNotified,bodyRefreshScheduled;
    /**
     * The waiting scan (pendingScan) is a find (FindNearby): every resume reopens it in the mode it was asked in
     * (resumePendingScan), so a find never comes back as the ordinary scanner. Set, cleared, saved and restored with it.
     */
    private boolean pendingFind;
    /**
     * The waiting find is Home's (entry A): its resume asks homeFindOffered again before the sheet disconnects anything,
     * since the state may have changed meanwhile (#487 review). homeFind marks Home's call while it runs.
     */
    private boolean pendingHomeFind,homeFind;
    /** The profile Home's find was tapped for (its offer's decision travels with the wait), or null. */
    private String pendingHomeFindId,homeFindId;
    private long lastBodyRefreshMs;
    /** Whether the link was ready at the last body refresh (null before the first). */
    private Boolean bodyReady;
    /** The write in flight (BleController.pending()) when the page last refreshed: its end refreshes the page at once. */
    private String bodyPending;
    private boolean startupRedirect, enteringMaintenance;
    private int topInset,bottomInset,leftInset,rightInset;
    private AlertDialog scanDialog, controlDialog, missedStartDialog, scheduleTestDialog, chargeAlertDialog;
    /** The missed start already offered during this visit; a later visit offers it again until answered. */
    private long missedStartOffered;
    /** A quick-control sheet over Home (HubRoutes.sheetFor): its control rows and charge-schedule rows refresh with the body. */
    private AlertDialog quickMenuDialog;
    private final ArrayList<ControlRow> quickMenuRows = new ArrayList<>();
    private final ArrayList<ChargeDoneRow> quickChargeRows = new ArrayList<>();
    private Runnable pendingRideLocation;
    private boolean rideLocationResolved,rideLocationCancelled,autoRecordLocationCancelled;
    private android.window.OnBackInvokedCallback systemBack;
    private LinearLayout scanList;
    private TextView scanStatus,scanConnect;
    private View scanSpinner;
    private String scanSignature="",scanSelected;
    /** The scan sheet is in find mode (Find it nearby, FindNearby): the active scooter at a new address. */
    private boolean scanFind;private TextView scanHidden;
    private final ArrayList<ScanResult> scanResults=new ArrayList<>();
    private final Runnable serviceChanged=this::automaticRefresh;
    private final Runnable deferredBodyRefresh=()->{
        bodyRefreshScheduled=false;
        if(resumed&&!destroyed&&design!=null)refreshBodyNow();
    };
    private final Runnable settingsRebuild = () -> transitionRebuild(0);
    /** The rebuild for the service once Settings' Nearby devices card has left (onServiceConnected). */
    private final Runnable serviceRebuild = () -> { if(!destroyed&&scooterService!=null)rebuildForService(); };
    /**
     * The service's rebuild (bound, or its rebuild owed after the Nearby devices card's motion). A manual update check under
     * way on Settings would be closed with the page and its result dropped: it is carried across the way the update notice's
     * check is (updateCheckPending, showUpdateCheck runs it on the rebuilt Settings; #536 council review, finding 1).
     */
    private void rebuildForService(){
        if(screen instanceof MoreScreen&&((MoreScreen)screen).updateCheckRunning())updateCheckPending=true;
        rebuild();
    }
    /** ensureService once Settings' Nearby devices card has left (ensureService). */
    private final Runnable serviceStart = () -> { serviceStartOwed=false; if(!destroyed)ensureService(); };
    /** ensureService left the service's start for after the card's motion (serviceStart): a bind is still coming. */
    private boolean serviceStartOwed;
    /** Tab order of the page being left, so the next rebuild can slide its nav dot from there. */
    private View pageHeader;
    /**
     * The header's own rows (back link, connection line, title): pageHeader itself, except in tabletop posture, where
     * pageHeader is the pane above the hinge that holds them (and, on Search, its field under them). On two panes, the page
     * pane's header (null on Home there).
     */
    private View pageHeaderRows;
    /** On Search in tabletop posture, the pane above the hinge and the spacer over the hinge (fitTabletopSearch); else null. */
    private View tabletopUpper,tabletopSpacer;
    /** Whether the keyboard is up, as the window's insets last said (Android 11 and later). */
    private boolean keyboardShown;
    private final SharedPreferences.OnSharedPreferenceChangeListener settingsChanged=(p,key)->{
        // SettingsChange: a restore's clear() arrives with a null key on Android 11+ and rebuilds.
        int change=SettingsChange.of(key);
        if(change==SettingsChange.REBUILD) {
            handler.removeCallbacks(settingsRebuild);
            handler.postDelayed(settingsRebuild, Ui.motionEnabled() ? 210 : 0);
        } else if(change==SettingsChange.REBUILD_NOW) { handler.removeCallbacks(settingsRebuild); handler.post(settingsRebuild); }
        else redraw();
    };
    private final ServiceConnection serviceConnection=new ServiceConnection(){
        @Override public void onServiceConnected(ComponentName name,IBinder binder){
            if(destroyed || enteringMaintenance || startupRedirect)return;
            // Anything here may rebuild the page (visible() can run the service's listeners at once, and on two panes Home's
            // refresh rebuilds): the update notice's check waits for the callback's own rebuild (showUpdateCheck).
            checkHeld++;
            try{connected(binder);}finally{checkHeld--;}
            showUpdateCheck();
        }
        private void connected(IBinder binder){
            scooterService=((ScooterService.LocalBinder)binder).service();bound=true;binding=false;
            // Home's stay before anything here can start an attempt (visible() below), not only once rebuildForService gets
            // there (#558 review, F02).
            watchHome();
            releaseRecreationHold(getApplicationContext());
            observeConnectionFeedback(true);
            scooterService.listen(serviceChanged);scooterService.visible(resumed);maybeShowUndoBar();
            // Email to Volt's finished exports come here, whichever page or earlier activity asked (#387 review).
            ChargeSend.MAILBOX.register(chargeMail,System.currentTimeMillis());
            if(resumed){maybeApplyOwnerImport();if(pendingScan){resumePendingScan();}else if(pendingConnect){pendingConnect=false;connect();}}
            // Settings' Nearby devices card still leaving (granted from it a moment ago): the rebuild waits for its motion to
            // end, so the rows finish gliding into its room instead of jumping there.
            if(screen instanceof MoreScreen&&((MoreScreen)screen).nearbyCardLeaving()){serviceRebuildOwed=true;handler.postDelayed(serviceRebuild,Motion.CHANGE_MS+40);return;}
            rebuildForService();
        }
        @Override public void onServiceDisconnected(ComponentName name){
            scooterService=null;bound=false;binding=false;observeConnectionFeedback(true);rebuild();
        }
    };
    /** System default wraps nothing; an in-app language on API 26-32 reaches this activity's resources here (plan 5.3). */
    @Override protected void attachBaseContext(Context base){super.attachBaseContext(AppLanguage.wrap(base));}
    @Override public void onCreate(Bundle saved){
        if (DataMaintenance.active()) {
            startupRedirect = true; super.onCreate(saved);
            TextView preparing = new TextView(this); preparing.setText(T.mainPreparingData());
            preparing.setGravity(Gravity.CENTER); setContentView(preparing);
            handler.post(new Runnable(){public void run(){
                if(isDestroyed()||isFinishing())return;
                Intent transfer=DataMaintenance.preparedTransfer();
                if(transfer==null){handler.postDelayed(this,100);return;}
                startActivity(transfer.addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT));finish();
            }});
            return;
        }
        if (!DataMaintenance.readyForStartup(this)) {
            startupRedirect = true; super.onCreate(saved);
            TextView opening = new TextView(this); opening.setText(T.mainOpeningData());
            opening.setGravity(Gravity.CENTER); setContentView(opening);
            new Thread(() -> {
                try { DataMaintenance.ensureRecovered(this); runOnUiThread(() -> {if(!isDestroyed())recreate();}); }
                catch (java.io.IOException failure) { runOnUiThread(() -> {
                    if(isDestroyed())return;
                    startActivity(new Intent(this,BackupActivity.class).putExtra("recovery",true));finish();
                }); }
            },"Volt-data-recovery").start();
            return;
        }
        preferences=getSharedPreferences("app_settings",MODE_PRIVATE);
        setTheme(darkTheme()?R.style.VoltDark_Main:R.style.VoltLight_Main);
        super.onCreate(saved);
        if(Build.VERSION.SDK_INT>=33){systemBack=()->navigateBack(false);getOnBackInvokedDispatcher().registerOnBackInvokedCallback(android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT,systemBack);}
        documents=getSharedPreferences("pending_documents",MODE_PRIVATE);
        String stagedExport=documents.getString("path",null);
        if(stagedExport!=null&&!documents.getBoolean("ready",false)&&!preparingExports.contains(stagedExport)){
            File orphan=new File(stagedExport);
            if(getFilesDir().equals(orphan.getParentFile())&&orphan.getName().startsWith("pending-export-"))orphan.delete();
            documents.edit().clear().commit();
            toast(T.mainExportCleared());
        }
        if(saved==null&&documents.getBoolean("ready",false)&&documents.getBoolean("picker",false))documents.edit().putBoolean("picker",false).apply();
        if(saved!=null){nav=HubNav.restore(saved.getStringArray("page_stack"),saved.getString("page",HubPages.HOME));for(String page:HubPages.ALL)scrollPositions.put(page,saved.getInt("scroll_"+page,0));pendingConnect=saved.getBoolean("pending_connect",false);pendingScan=saved.getBoolean("pending_scan",false);maintenancePending=saved.getBoolean("maintenance_pending",false);compatibilityRecovery=saved.getBoolean("compat_recovery",false);searchQuery=saved.getString("search_query","");searchReading=saved.getString("search_reading");pageArgs=HubNav.Args.restore(saved.getStringArray("page_args"));settingsNearbyHeight=saved.getInt("settings_nearby_height",0);}
        if(saved!=null)pendingFind=pendingScan&&saved.getBoolean("pending_find",false);
        if(saved!=null)pendingHomeFind=pendingFind&&saved.getBoolean("pending_home_find",false);
        if(saved!=null)pendingHomeFindId=pendingHomeFind?saved.getString("pending_home_find_id"):null;
        if(saved!=null)ridingRestore=saved.getBoolean("riding",false);
        else nav=new HubNav();
        // A notice tap still waiting for riding mode or setup to close survives a cold start (into unfinished setup, say), as on main.
        maintenancePending|=MaintenanceScreen.pending(preferences);
        selectedPage=nav.current();
        if(saved!=null&&saved.containsKey("riding_opened_ms"))ridingResume=RidingSession.Resume.of(saved.getString("riding_profile"),saved.getLong("riding_opened_ms"),saved.getDoubleArray("riding_distance"),saved.getDoubleArray("riding_speed"),saved.getLong("riding_auto_ends",-1),saved.getBoolean("riding_link_seen",false),saved.getLongArray("riding_leave"),saved.getDoubleArray("riding_held_max"));
        // A fresh start has no stack to keep, so a clock left by the last run never cuts a notice's route short.
        if(saved!=null)expireAway();else clearAway();
        // A maintenance notice's tap opens Service › Maintenance reminders, for the active scooter only.
        MaintenanceNotices.Tap tap=saved==null?MaintenanceNotices.tapped(getIntent(),preferences,new ScooterProfiles(this)):null;
        // Also kept as pending until a page is built outside setup: setup shown first replaces the stack when it finishes.
        if(tap!=null&&tap.route==MaintenanceNotify.Route.OPEN_PAGE){showMaintenanceFromNotice();pendMaintenance(true);}
        expireStatsSection(saved!=null);
        fold=new FoldMonitor(this,()->{if(!destroyed)rebuild();});
        preferences.registerOnSharedPreferenceChangeListener(settingsChanged);
        if(saved==null&&UpdateCheckJob.opened(getIntent()))openUpdateCheck(false);
        rebuild();
        maintenanceTapOther(tap);
    }
    /** A notice for a saved scooter that isn't the active one: say which, and never switch scooters. */
    private void maintenanceTapOther(MaintenanceNotices.Tap tap){
        if(tap!=null&&tap.route==MaintenanceNotify.Route.OTHER)toast(T.maintenanceNoticeOther(tap.name));
    }
    /** A notice was tapped while Volt was open: the automatic update check's, or a maintenance notice. */
    @Override protected void onNewIntent(Intent intent){
        super.onNewIntent(intent);setIntent(intent);
        if(startupRedirect||preferences==null)return;
        if(UpdateCheckJob.opened(intent)){openUpdateCheck(true);return;}
        MaintenanceNotices.Tap tap=MaintenanceNotices.tapped(intent,preferences,scooterService!=null&&scooterService.profiles!=null?scooterService.profiles:new ScooterProfiles(this));
        if(tap==null)return;
        if(tap.route!=MaintenanceNotify.Route.OPEN_PAGE){maintenanceTapOther(tap);return;}
        // Focus mode stays up; the page opens as soon as riding mode or setup closes (riding mode still waiting to be
        // restored counts: the page would open under it and be lost).
        if(riding!=null||onboarding!=null||ridingRestore){pendMaintenance(true);return;}
        captureScroll();showMaintenanceFromNotice();preferences.edit().putString(MaintenanceScreen.LAST_PAGE,selectedPage).apply();rebuild();
    }
    /** Settings, then the manual update check's dialog once Settings is on screen and the service bound or not coming (showUpdateCheck). */
    private void openUpdateCheck(boolean now){
        updateCheckPending=true;clearAway();
        if(!now){showPage(HubPages.SETTINGS);return;}
        if(selectedPage.equals(HubPages.SETTINGS))showUpdateCheck();else open(HubPages.SETTINGS);
    }
    private void showUpdateCheck(){
        if(!updateCheckPending||!(screen instanceof MoreScreen))return;
        // Settings is built before the service binds now (the contributor's decision, 15 Nov, #383), and the bind builds it
        // again, which would close the check's dialog and drop its result: with Nearby devices granted the check waits for
        // the bind (onResume starts it), as it did on the loading page. Without it no bind is coming and it runs at once.
        // Nor while onResume or the bind callback runs (checkHeld), or while the service's rebuild is still to come
        // (serviceRebuildOwed): a rebuild nested in them would start it, and theirs would close it (#523 council review,
        // second round).
        if(!resumed||checkHeld>0||serviceRebuildOwed||scooterService==null&&(binding||serviceStartOwed))return;
        updateCheckPending=false;((MoreScreen)screen).checkForUpdates();
    }
    private boolean updateCheckPending;
    /** onResume or onServiceConnected is running (showUpdateCheck waits for its end). */
    private int checkHeld;
    /** onServiceConnected left the service's rebuild for after the Nearby devices card's motion (serviceRebuild). */
    private boolean serviceRebuildOwed;
    /**
     * A maintenance notice was tapped while riding mode or setup was up (onNewIntent), or at a cold start: its page opens
     * as soon as they close. Kept across recreation and, in MaintenanceScreen.PENDING_PREF, across a restart.
     */
    private boolean maintenancePending;
    private void pendMaintenance(boolean on){maintenancePending=on;MaintenanceScreen.pending(preferences,on);}
    /** A maintenance notice's place: Service › Maintenance reminders, so Back steps through Service to Home. */
    private void showMaintenanceFromNotice(){clearAway();pageArgs=null;compatibilityRecovery=false;nav.reset(MaintenanceScreen.PAGE);selectedPage=nav.current();watchHome();}
    @Override public void onResume(){
        super.onResume();
        // Back without having stopped: a chooser closed over Volt, no app took the recordings' email (ChargeInvite.HandOver).
        chargeHandOver.resumed();
        if(startupRedirect || enteringMaintenance)return;
        // A rebuild before ensureService below (a long time away) would find no bind under way yet: the check waits for the end.
        checkHeld++;
        try{resume();}finally{checkHeld--;}
        // A short ride's Undo still live (offered out of sight, or named by the tapped notice): the bar shows it now.
        maybeShowUndoBar();
        // Settings' Nearby devices card, granted from Android's dialog: it leaves once Volt's window is back (watchWindowBack).
        watchWindowBack();
        // The update notice's check, held while Volt was not resumed: now, or once the service binds (showUpdateCheck).
        showUpdateCheck();
    }
    /**
     * Volt's window is back (windowBack): resumed, focused again since, and WINDOW_BACK_FRAMES frames in a row on time.
     * As Android's permission dialog leaves, Volt's window regains focus and is laid out again, and the main thread misses
     * frames here and there: a glide started then loses them at its steepest, where one held-back frame steps the rows
     * by more than half the Nearby devices card (#523 council review, third round: 230 px; then 320 px on a loaded
     * emulator). Never later than WINDOW_BACK_MS after onResume, so a dialog of Volt's own or a busy phone can't keep it.
     */
    private boolean windowBack;
    /** The watch under way (watchWindowBack); a newer one, or onPause, ends it. */
    private int windowBackWatch;
    private static final int WINDOW_BACK_FRAMES=4;
    private static final long WINDOW_BACK_MS=600;
    @Override public boolean windowBack(){return windowBack;}
    /**
     * Settings saw Nearby devices granted with no pause around it (Android's settings beside Volt in split screen, where
     * both stay resumed, so onResume never runs): the service starts from there too. ensureService waits for the card's
     * glide as ever (#536 council review, finding 3).
     */
    @Override public void nearbyGranted(){if(!destroyed&&hasBluetoothPermission())ensureService();}
    private void watchWindowBack(){
        windowBack=false;int watch=++windowBackWatch;long until=SystemClock.uptimeMillis()+WINDOW_BACK_MS;
        float hz=getWindowManager().getDefaultDisplay().getRefreshRate();
        // On time: within one and a half frames of the frame before.
        long late=(long)(1.5e9/(hz>=1?hz:60));
        Choreographer.getInstance().postFrameCallback(new Choreographer.FrameCallback(){
            long last=-1;int onTime;
            @Override public void doFrame(long time){
                if(watch!=windowBackWatch||destroyed||!resumed)return;
                onTime=hasWindowFocus()&&last>=0&&time-last<=late?onTime+1:0;last=time;
                if(onTime<WINDOW_BACK_FRAMES&&SystemClock.uptimeMillis()<until){Choreographer.getInstance().postFrameCallback(this);return;}
                windowBack=true;
                // Settings' Nearby devices card, granted from Android's dialog, leaves now (MoreScreen.refreshWithoutService).
                if(screen instanceof MoreScreen)handler.post(()->{if(windowBack&&!destroyed&&screen instanceof MoreScreen)redraw();});
            }
        });
    }
    private void resume(){
        resumed=true;resumes++;missedStartOffered=0;watchHome();ScooterService.setUiVisible(true);fold.start();
        observeConnectionFeedback(true);
        // A long time away closes sub-pages back to their subject; Data keeps Live Stats' own shorter section reset.
        boolean expired=expireAway();
        if(inData()){expired|=expireStatsSection(true);markStatsActive();}
        if(expired)rebuild();
        if(hasBluetoothPermission()){ensureService();if(bound&&scooterService!=null)startService(new Intent(this,ScooterService.class));}
        if(scooterService!=null){maybeApplyOwnerImport();scooterService.visible(true);if(pendingScan){resumePendingScan();}else if(pendingConnect){pendingConnect=false;connect();}if(scooterService.ble.connected())scooterService.ble.refresh(false);}
        handler.removeCallbacks(pulse);handler.post(pulse);
        finishRidePermission();
    }
    /** Off screen is onStop to onStart: a permission dialog only pauses. A close happens before anything is drawn, so no transition. */
    @Override protected void onStart(){
        super.onStart();
        if(startupRedirect||enteringMaintenance)return;
        if(riding!=null&&scooterService!=null&&riding.lostOnReturn(scooterService.rideLink(),scooterService.isRecording(),SystemClock.elapsedRealtime())){dropRiding();rebuild();}
    }
    @Override protected void onStop(){
        // An app took the recordings' email (its screen covers Volt): the invite has done its job (ChargeInvite.HandOver).
        android.os.PowerManager power=getSystemService(android.os.PowerManager.class);
        if(chargeHandOver.stopped(power==null||power.isInteractive(),isChangingConfigurations()))
            preferences.edit().putString(ChargeInvite.KEY,ChargeInvite.SENT).apply();
        if(!startupRedirect&&!enteringMaintenance)noteRidingLeft();
        super.onStop();
    }
    /** A configuration change recreates the activity on screen: not a leave. */
    private void noteRidingLeft(){
        if(riding!=null&&scooterService!=null&&!isChangingConfigurations())riding.left(scooterService.rideLink(),SystemClock.elapsedRealtime());
    }
    @Override public void onPause(){
        connectionHaptics.cancel();
        chargeHandOver.paused();
        if(startupRedirect || enteringMaintenance){super.onPause();return;}
        // A dialog on top (an editor's unsaved text) or an app a page opened keeps the stack (#392 early review). The clock
        // starts only over a sub-page it could close, never on Home, a subject's own page or in setup: nothing is written there.
        long now=SystemClock.elapsedRealtime();
        if(HubNav.awayClockStarts(nav.subPagesOpen(),onboarding!=null,OwnDialogs.showing(),launchedAt,now))markAway();
        launchedAt=-1;searchKeyboard=null;
        if(inData())markStatsAway();
        // Volt leaving the screen ends a stay on Home for Find it nearby's count; a recreation on screen (a theme or text
        // size change) is not a leave (noteRidingLeft's rule).
        if(!isChangingConfigurations())ScooterService.homeHint(false);
        if(scooterService!=null&&!isChangingConfigurations())scooterService.ble.homeShown(false);
        resumed=false;windowBack=false;windowBackWatch++;for(DashboardLockViews lock:dashboardLocks)if(lock.lockControl!=null)lock.lockControl.stopMotion();if(lockControl!=null)lockControl.stopMotion();ScooterService.setUiVisible(false);captureScroll();fold.stop();handler.removeCallbacks(pulse);cancelDeferredBodyRefresh();
        if(scooterService!=null)scooterService.visible(false);
        super.onPause();
    }
    @Override public void onDestroy(){
        connectionHaptics.cancel();if(undoBar!=null)undoBar.dismiss();
        if(startupRedirect){destroyed=true;super.onDestroy();return;}
        if(Build.VERSION.SDK_INT>=33&&systemBack!=null)getOnBackInvokedDispatcher().unregisterOnBackInvokedCallback(systemBack);
        destroyed=true;closeQuickMenu();pendingRideLocation=null;if(dock!=null){dock.close();dock=null;}if(controlDialog!=null)controlDialog.dismiss();closeChargeDoneSheet();if(missedStartDialog!=null)missedStartDialog.dismiss();if(scheduleTestDialog!=null)scheduleTestDialog.dismiss();if(chargeAlertDialog!=null)chargeAlertDialog.dismiss();if(reportChecking&&scooterService!=null)scooterService.ble.stopDiscovery();reportChecking=false;if(reportDialog!=null)reportDialog.dismiss();if(whatsNewSheet!=null)whatsNewSheet.dismiss();bodyRefreshScheduled=false;handler.removeCallbacksAndMessages(null);fold.stop();preferences.unregisterOnSharedPreferenceChangeListener(settingsChanged);
        if(owedKeyPrompt!=null){owedKeyPrompt.dialog.dismiss();owedKeyPrompt=null;}
        // Riding mode ends with a finished activity (a recreation restores it): its banner's alarm keeps a way to stop.
        if(scooterService!=null&&riding!=null&&!isChangingConfigurations())scooterService.ridingModeClosed();
        if(screen!=null)screen.close();closeHomePane();if(scanDialog!=null)scanDialog.dismiss();KeptPlace.drop(heldPlace);heldPlace=null;
        if(scooterService!=null&&isFinishing())scooterService.ble.telemetry.followSpeed(null);
        if(scooterService!=null)scooterService.unlisten(serviceChanged);
        ChargeSend.MAILBOX.unregister(chargeMail,isChangingConfigurations());
        if(isChangingConfigurations()&&bound&&scooterService!=null&&scooterService.simulating())holdServiceAcrossRecreation();
        else if(!isChangingConfigurations())releaseRecreationHold(getApplicationContext());
        if(bound||binding)try{unbindService(serviceConnection);}catch(IllegalArgumentException ignored){}
        scooterService=null;bound=binding=false;super.onDestroy();
    }
    /**
     * The developer simulator lives only in ScooterService, which ten seconds after Volt leaves the screen stops being a
     * started service (its usual idle stop): from then on this activity's binding alone keeps it. A recreation (dark
     * mode, text size, also one Android defers until Volt is shown again) unbinds the old activity before the new one
     * binds, so across that gap the application holds a binding of its own, released once the new activity connects.
     */
    private static ServiceConnection recreationHold;
    private void holdServiceAcrossRecreation(){
        if(recreationHold!=null)return;
        Context app=getApplicationContext();
        ServiceConnection hold=new ServiceConnection(){
            @Override public void onServiceConnected(ComponentName name,IBinder binder){}
            @Override public void onServiceDisconnected(ComponentName name){}
        };
        recreationHold=hold;
        boolean held;
        try{held=app.bindService(new Intent(app,ScooterService.class),hold,Context.BIND_AUTO_CREATE);}catch(RuntimeException unavailable){held=false;}
        if(!held)releaseRecreationHold(app);
    }
    private static void releaseRecreationHold(Context app){
        ServiceConnection hold=recreationHold;if(hold==null)return;
        recreationHold=null;
        try{app.unbindService(hold);}catch(IllegalArgumentException notBound){}
    }
    @Override public void onSaveInstanceState(Bundle saved){
        if(startupRedirect || enteringMaintenance){super.onSaveInstanceState(saved);return;}
        captureScroll();saved.putString("page",selectedPage);saved.putStringArray("page_stack",nav.toArray());saved.putBoolean("pending_connect",pendingConnect);saved.putBoolean("pending_scan",pendingScan);saved.putBoolean("maintenance_pending",maintenancePending);saved.putBoolean("compat_recovery",compatibilityRecovery);saved.putString("search_query",searchQuery);
        // The reading Readings shows by itself now, not as of the last rebuild: once the owner typed their own search there, a
        // recreation (text size, dark mode on Follow system, process death) restores their search (#393 council review, third
        // round, finding 3).
        saved.putString("search_reading",HubNav.keptReading(null,searchReading,nav.pages(),readingLetGo()));
        // A search result's target still owed (the loading page waits for the service: no Nearby devices permission, or the
        // bind still coming) goes with the page: a recreation then (a theme change, a fold, process death) would otherwise
        // drop it, and the page the service builds would not reveal it (#393 council review, fourth round, finding 3).
        saved.putStringArray("page_args",HubNav.Args.save(pageArgs));
        saved.putBoolean("pending_find",pendingFind);
        saved.putBoolean("pending_home_find",pendingHomeFind);
        saved.putString("pending_home_find_id",pendingHomeFindId);
        noteRidingLeft();saved.putBoolean("riding",riding!=null||ridingRestore);
        RidingSession.Resume ridingState=riding!=null?riding.resume():ridingResume;
        if(ridingState!=null){saved.putLong("riding_opened_ms",ridingState.openedMs());saved.putString("riding_profile",ridingState.profileId());saved.putDoubleArray("riding_distance",ridingState.distance());saved.putDoubleArray("riding_speed",ridingState.speed());saved.putLong("riding_auto_ends",ridingState.autoEnds());saved.putBoolean("riding_link_seen",ridingState.linkSeen());saved.putLongArray("riding_leave",ridingState.leave());saved.putDoubleArray("riding_held_max",ridingState.heldMax());}
        for(String page:HubPages.ALL)saved.putInt("scroll_"+page,scrollPositions.containsKey(page)?scrollPositions.get(page):0);
        // Settings' kept scroll counts the Nearby devices card while it shows: so does its restored copy (#536 council review, finding 2).
        saved.putInt("settings_nearby_height",settingsNearbyHeight);
        super.onSaveInstanceState(saved);
    }
    /**
     * Riding mode in front: it may keep the volume buttons from Android (RidingVolumeKeys), before any view or the
     * window's own volume handling sees them, so the volume doesn't change and no volume panel shows.
     */
    @Override public boolean dispatchKeyEvent(android.view.KeyEvent event) {
        if (riding != null && screen instanceof RidingScreen && ((RidingScreen) screen).volumeKey(event)) return true;
        return super.dispatchKeyEvent(event);
    }
    @Override public boolean dispatchTouchEvent(MotionEvent event) {
        if (event.getActionMasked() == MotionEvent.ACTION_DOWN && screen instanceof DashboardScreen)
            ((DashboardScreen) screen).onUserTouch();
        return super.dispatchTouchEvent(event);
    }
    @Override public void onBackPressed(){navigateBack(false);}
    /** The system Back. Validations call it by name (AutoStart, Dashboard, Locale, UiOrganization), so it keeps its signature. */
    private void navigateBack(){navigateBack(false);}
    /** link: the page header's link, which goes to the page it names (HubNav.linkSkipsPageBack); else the system Back. */
    private void navigateBack(boolean link){
        // A sheet drawn in this window (the dock's All sheet) takes Back first, as a dialog's window would.
        for(DragSheet sheet:new java.util.ArrayList<>(dragSheets))if(sheet.back())return;
        if(startupRedirect || enteringMaintenance)return;
        if(screen instanceof OnboardingScreen){if(!((OnboardingScreen)screen).back())finish();return;}
        if(riding!=null){riderClosedRiding();return;}
        if(screen!=null&&!(link&&nav.size()>1&&HubNav.linkSkipsPageBack(selectedPage))&&screen.back())return;
        if(nav.size()>1){goBack();return;}
        finish();
    }
    @Override public void onConfigurationChanged(Configuration next){super.onConfigurationChanged(next);rebuild();fitTallSheet();}
    /** When Volt last started an activity (elapsed realtime; -1 for none): HubNav.awayClockStarts. */
    private long launchedAt=-1;
    @Override public void startActivityForResult(Intent intent,int requestCode,Bundle options){
        launchedAt=SystemClock.elapsedRealtime();
        super.startActivityForResult(intent,requestCode,options);
    }
    @Override public void onWindowFocusChanged(boolean focused){
        super.onWindowFocusChanged(focused);
        if(focused&&searchKeyboard!=null){EditText field=searchKeyboard;searchKeyboard=null;showSearchKeyboard(field);}
        // Returning to the app (or dismissing a dialog) is not a new scooter connection.
        observeConnectionFeedback(true);
    }
    private void observeConnectionFeedback(boolean baseline){
        if(Looper.myLooper()!=Looper.getMainLooper()){
            handler.post(()->observeConnectionFeedback(baseline));return;
        }
        BleController ble=scooterService==null||scooterService.simulating()?null:scooterService.ble;
        // READY means authentication, serial and first status succeeded. Unlike ready(),
        // it does not flicker when a telemetry reading becomes stale.
        boolean connected=ble!=null&&ble.state()==BleController.State.READY&&ble.connected();
        boolean focused=resumed&&!destroyed&&!startupRedirect&&!enteringMaintenance&&hasWindowFocus();
        if(baseline){connectionFeedback.baseline(ble,connected);connectionHaptics.cancel();return;}
        ConnectionFeedbackState.Event event=connectionFeedback.observe(ble,connected,focused);
        if(!focused||ble==null)connectionHaptics.cancel();
        else if(event!=ConnectionFeedbackState.Event.NONE)
            connectionHaptics.play(getWindow().getDecorView(),event==ConnectionFeedbackState.Event.CONNECTED);
    }
    private final Runnable pulse=new Runnable(){@Override public void run(){
        if(!resumed||destroyed||enteringMaintenance)return;maybeApplyOwnerImport();automaticRefresh();maybeLaunchSave();refreshConnectionDetails();handler.postDelayed(this,1000);
    }};
    private boolean darkTheme(){String theme=preferences.getString("theme","dark");return theme.equals("dark")||(theme.equals("system")&&(getResources().getConfiguration().uiMode&Configuration.UI_MODE_NIGHT_MASK)==Configuration.UI_MODE_NIGHT_YES);}
    /** Whether the shown page is Data or one of its pages (Live Stats' section memory covers them all). */
    private boolean inData(){return inData(selectedPage);}
    private static boolean inData(String page){return HubPages.DATA.equals(HubPages.subjectOf(HubPages.canonical(page)));}
    /** Shows a page with only its parents below it, with no transition (startup, notifications, leaving riding mode or setup). */
    private void showPage(String page){pageArgs=null;compatibilityRecovery=false;searchReading=null;nav.reset(page);selectedPage=nav.current();watchHome();}
    /**
     * Find it nearby counts only while Home stays the page shown with Volt in front (the owner's rule, Nov 2026; the
     * count is FindNearby.Timeouts.home's): any other page, riding mode or setup ends a stay (and onPause, Volt leaving
     * the screen); Home shown while resumed starts one. Called wherever the shown page changes and on every body refresh,
     * so a quick visit elsewhere between refreshes still ends the stay. Home not yet resumed waits for onResume.
     */
    private void watchHome(){
        boolean home=HubPages.HOME.equals(selectedPage)&&riding==null&&onboarding==null&&!enteringMaintenance&&!startupRedirect&&!destroyed;
        // A service not bound yet hears it too: a fresh start's first attempt begins in its onCreate, before the bind (#558
        // review, F02), and counts for Home only if it begins in a stay.
        if(!home)ScooterService.homeHint(false);else if(resumed)ScooterService.homeHint(true);
        if(scooterService==null)return;
        if(!home)scooterService.ble.homeShown(false);
        else if(resumed)scooterService.ble.homeShown(true);
    }
    private Context dialogContext(){return new ContextThemeWrapper(this,design.dark?R.style.VoltDialog:R.style.VoltDialogLight);}
    private void ensureService(){
        if(bound||binding||!hasBluetoothPermission()||destroyed||DataMaintenance.active()||enteringMaintenance)return;
        // Granted from Settings' Nearby devices card a moment ago: the card is still leaving while the rows glide up. The
        // service is created on this (main) thread, which stalls frames, so it starts once that motion has ended.
        if(screen instanceof MoreScreen&&((MoreScreen)screen).nearbyCardLeaving()){
            serviceStartOwed=true;handler.removeCallbacks(serviceStart);handler.postDelayed(serviceStart,Motion.CHANGE_MS+40);return;
        }
        serviceStartOwed=false;handler.removeCallbacks(serviceStart);
        try{
            Intent intent=new Intent(this,ScooterService.class);
            if(Build.VERSION.SDK_INT>=26)startForegroundService(intent);else startService(intent);
            binding=bindService(intent,serviceConnection,Context.BIND_AUTO_CREATE);
            if(!binding)toast(T.mainServiceFailed());
        }catch(Exception e){binding=false;toast(T.mainServiceFailed());}
    }
    @Override public Activity activity(){return this;}
    @Override public boolean resumed(){return resumed;}
    @Override public Ui ui(){return design;}
    /**
     * A page's width: the window's, or in the wide Home's page pane that pane's (as HubPanes will split it, gutter on the
     * window's centre line), plus the 18 dp a side a phone page pads itself by, which the window's width includes too.
     */
    @Override public int contentWidthDp(){
        int width=getResources().getConfiguration().screenWidthDp;
        if(!paneHosted&&rightPage==null)return width-2*pageSideDp();
        int row=width-2*24;
        return HubSplit.split(row,20,PANE_LEFT_DP,PANE_RIGHT_DP,0.5f,HubSplit.centreLeft(width,20,24),0,0,8).right(row)+2*18;
    }
    /** The space (dp) each side of the shown page's column on one pane (PageColumn): 0 on a phone, on Home and in the page pane. */
    private int pageSideDp(){
        if(!PageColumn.capped(selectedPage))return 0;
        return PageColumn.sideDp(getResources().getConfiguration().screenWidthDp,design.textScale*getResources().getConfiguration().fontScale);
    }
    @Override public ScooterService service(){return scooterService;}
    @Override public void toast(String text){if(text!=null&&!text.isEmpty())Toast.makeText(this,ChargeScheduleText.shown(text),Toast.LENGTH_LONG).show();}
    /** A display form that may be a Msg or plain text; null shows nothing. */
    private void toast(CharSequence text){if(text!=null)toast(text.toString());}
    /** The redraw a control's pending spinner asked for (redrawIn), and when it runs (uptime ms; 0 for none). */
    private final Runnable pendingRedraw=()->{pendingRedrawAt=0;redraw();};private long pendingRedrawAt;
    /** One redraw at the earliest time asked for: a spinner due at 1 s, or its backstop (PendingControl). */
    @Override public void redrawIn(long delayMs){
        long now=SystemClock.uptimeMillis(),at=now+Math.max(0,delayMs)+16;
        if(pendingRedrawAt>=now&&pendingRedrawAt<=at)return;
        handler.removeCallbacks(pendingRedraw);pendingRedrawAt=at;handler.postAtTime(pendingRedraw,at);
    }
    /**
     * What TalkBack hears once when a control's pending spinner appears (PendingControl): the Maximum speed buttons'
     * spoken "Confirming", which they already said while waiting; one string for every control.
     */
    private static String waitingWords(){return T.mainSpeedConfirming();}
    @Override public CharSequence pendingWords(){return waitingWords();}
    @Override public void redraw(){
        if(destroyed||design==null||enteringMaintenance||startupRedirect)return;
        if(Looper.myLooper()!=Looper.getMainLooper()){handler.post(this::redraw);return;}
        cancelDeferredBodyRefresh();updateHeader();refreshBodyNow();
        refreshMaintenanceDot();
    }
    /**
     * The dock's Service dot while a maintenance check is due (owner answer Q39 B; orange, as Clean Home's Service row).
     * Home's subject list and Service's own rows draw theirs on every refresh.
     */
    private void refreshMaintenanceDot(){
        if(dock!=null)dock.refresh();
    }
    /** BLE packets update lock/pending state immediately; heavy screen refreshes share the 1 Hz pulse. */
    /** The short-ride message with Undo while Volt is on screen (ShortRideUndoBar), and the discard it last showed. */
    private ShortRideUndoBar undoBar;private String undoBarShown;
    /**
     * Shows the service's Undo offer once per discard while Volt is on screen: one made here (a recreation shows what is left
     * of it), one made out of sight while its notice is live, or the one a tapped notice names (#651 F04, F05); the bar then
     * retires the notice. Takes down a bar undone or replaced.
     */
    private void maybeShowUndoBar(){
        if(scooterService==null||design==null)return;
        Intent opened=getIntent();
        String tapped=opened==null?null:opened.getStringExtra(ScooterService.UNDO_RIDE_ID);
        if(tapped!=null&&resumed){opened.removeExtra(ScooterService.UNDO_RIDE_ID);if(scooterService.undoOfferOnScreen(tapped)&&tapped.equals(undoBarShown))undoBarShown=null;}
        String id=scooterService.undoOffer();
        if(undoBar!=null&&undoBar.showing()!=null&&!undoBar.showing().equals(id))undoBar.dismiss();
        if(id==null||id.equals(undoBarShown)||!resumed||!scooterService.undoOfferOnScreen(id))return;
        undoBarShown=id;
        if(undoBar==null)undoBar=new ShortRideUndoBar(this,design);
        View dockView=dock==null?null:dock.view();
        undoBar.show(id,T.serviceRideNotSavedShort(),T.dashboardUndo(),ShortRideUndoBar.showFor(this,scooterService.undoOfferedAt()),
                dockView!=null&&dockView.isShown()?dockView.getHeight():0,riding!=null,(since,assistive)->undoFromBar(id,since,assistive));
    }
    /**
     * The bar's Undo, tapped sinceShownMs after the bar appeared (assistive: by an accessibility service): the service
     * ignores a touch or key inside the guard, or brings the ride back, and notes it in the hold trace. A ride back says so
     * with the ride messages' toast (owner, Dec 10 2026).
     */
    private void undoFromBar(String id,long sinceShownMs,boolean assistive){
        if(scooterService!=null&&scooterService.undoFromBar(id,sinceShownMs,assistive))toast(T.serviceRideKept());
    }
    private void automaticRefresh(){
        if(destroyed||design==null)return;
        if(Looper.myLooper()!=Looper.getMainLooper()){handler.post(this::automaticRefresh);return;}
        if(!rebuilding&&dropAutoEndedRiding()){transitionRebuild(0);return;}
        if(riding!=null&&scooterService!=null)riding.observeLink(scooterService.ble.connected());
        observeConnectionFeedback(false);maybeAutoOpenRiding();maybeShowScheduleTestResult();maybeShowMissedStart();maybeShowChargeAlert();maybeShowReleaseHold();maybeInviteReport();maybeOfferConnectionReport();
        maybeShowOwedKeyPrompt();maybeShowUndoBar();
        if (displayedSimulation != (scooterService != null && scooterService.simulating())) {
            handler.removeCallbacks(settingsRebuild); handler.post(settingsRebuild); return;
        }
        updateHeader();if(!resumed)return;
        long delay=Math.max(0,BODY_REFRESH_MS-(SystemClock.elapsedRealtime()-lastBodyRefreshMs));
        // The link becoming ready (or not) refreshes the page at once: its banner changes in the same frame as the header,
        // as one motion, instead of up to a pulse later.
        if(bodyReady!=null&&bodyReady!=(scooterService!=null&&scooterService.ble.ready()))delay=0;
        // So does a write settling: a row's pending spinner stops with the scooter's answer, not up to a pulse later.
        if(bodyPending!=null&&!bodyPending.equals(scooterService==null?null:scooterService.ble.pending()))delay=0;
        if(delay==0){cancelDeferredBodyRefresh();refreshBodyNow();}
        else if(!bodyRefreshScheduled){bodyRefreshScheduled=true;handler.postDelayed(deferredBodyRefresh,delay);}
    }
    private void cancelDeferredBodyRefresh(){handler.removeCallbacks(deferredBodyRefresh);bodyRefreshScheduled=false;}
    private void refreshBodyNow(){
        watchHome();
        lastBodyRefreshMs=SystemClock.elapsedRealtime();bodyReady=scooterService!=null&&scooterService.ble.ready();bodyPending=scooterService==null?null:scooterService.ble.pending();if(homeScreen!=null)homeScreen.refresh();if(screen!=null)screen.refresh();if(dock!=null)dock.refresh();updateScan();
        for (ControlRow row : quickMenuRows) row.refresh();
        for (ChargeDoneRow row : quickChargeRows) row.refresh();
        for (ChargeDoneRow row : doneSheetRows) row.refresh();
        if (choiceSheet != null) choiceSheet.refresh();
        if (rangeSourceSheet != null) rangeSourceSheet.refresh();
        if (chargeAlertSheet != null) chargeAlertSheet.refresh();
        if (chargeLiveSheet != null) chargeLiveSheet.refresh();
        if(resumed&&scooterService!=null&&scooterService.isRecording()&&Build.VERSION.SDK_INT>=33&&checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED&&!preferences.getBoolean("notification_prompted",false)){preferences.edit().putBoolean("notification_prompted",true).apply();requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS},NOTIFICATION_PERMISSION);}
        // Riding mode always keeps the screen on: it's a handlebar display (riding-mode plan).
        boolean awake=KeepScreenOn.wanted(resumed,preferences.getBoolean("keep_screen_awake",true),scooterService!=null&&scooterService.isRecording(),riding!=null&&screen instanceof RidingScreen);
        // Only a change: every flags call makes Android lay the window out again, even when the flag is already as asked.
        int change=KeepScreenOn.change(awake,getWindow().getAttributes().flags);
        if(change>0)getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);else if(change<0)getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
    }
    /** Rebuild under a crossfade from the current window; a direction (+1 deeper, -1 back) brings the new page in from that side. */
    private void transitionRebuild(int direction){
        FrameLayout before=root;
        android.graphics.Bitmap previous=!destroyed&&!rebuilding&&before!=null&&before.isAttachedToWindow()?Motion.capture(before):null;
        rebuild();
        if(previous!=null){if(root!=before)Motion.crossfade(root,previous,direction,pageHeader,scroll);else previous.recycle();}
    }
    /** Readings is shown and has let a search result's reading go: the owner typed their own search there (StatsScreen.pinnedReading). */
    private boolean readingLetGo(){return screen instanceof StatsScreen&&((StatsScreen)screen).pinnedReading()==null;}
    @Override public void rebuild(){
        if(enteringMaintenance||startupRedirect||DataMaintenance.active())return;
        if(destroyed||rebuilding)return;handler.removeCallbacks(settingsRebuild);handler.removeCallbacks(serviceRebuild);serviceRebuildOwed=false;rebuilding=true;
        // What the page holds open (a ride's details, its expanded map or chart, a charge recording, a sheet) before the
        // rebuild closes it: the page built again takes it back (KeptPlace), so a fold, an unfold or a rotation keeps the
        // owner where they were. Taken first: the dialogs below close with the old screen.
        KeptPlace kept=keepPlace();
        displayedSimulation = scooterService != null && scooterService.simulating();
        closeQuickMenu();
        if(controlDialog!=null){controlDialog.dismiss();controlDialog=null;}
        // Readings let a search result's reading go (the owner typed their own search): a rebuild doesn't bring it back.
        boolean readingDropped=readingLetGo();
        captureScroll();if(screen!=null)screen.close();closeHomePane();if(dock!=null){dock.close();dock=null;}
        design=new Ui(this,darkTheme(),preferences.getFloat("text_scale",1f));
        setTheme(design.dark?R.style.VoltDark_Main:R.style.VoltLight_Main);
        expanded=design.wideLayout();
        root=new FrameLayout(this);root.setBackgroundColor(design.bg);tabletopUpper=null;tabletopSpacer=null;
        if(Build.VERSION.SDK_INT>=30)getWindow().setDecorFitsSystemWindows(false);
        else getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_LAYOUT_STABLE|View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN|View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION|(design.dark?0:View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR|View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR));
        getWindow().setStatusBarColor(design.bg);HubDock.navigationBar(getWindow(),design.bg,false);
        root.setPadding(leftInset,topInset,rightInset,bottomInset);
        root.setOnApplyWindowInsetsListener((v,insets)->{
            int l,t,r,b,bars;if(Build.VERSION.SDK_INT>=30){android.graphics.Insets i=insets.getInsets(WindowInsets.Type.systemBars()|WindowInsets.Type.displayCutout()|WindowInsets.Type.ime());l=i.left;t=i.top;r=i.right;b=i.bottom;bars=insets.getInsets(WindowInsets.Type.systemBars()|WindowInsets.Type.displayCutout()).bottom;}
            else{l=insets.getSystemWindowInsetLeft();t=insets.getSystemWindowInsetTop();r=insets.getSystemWindowInsetRight();b=insets.getSystemWindowInsetBottom();bars=insets.getStableInsetBottom();}
            // The dock runs on under the navigation bar only, never the keyboard (HubPages.dockInset): with the keyboard up it sits on it, as the page frame does.
            dockInset=HubPages.dockInset(bars,b>bars?b:0);
            // The keyboard by SearchFocus's rule, which reads the resize inset before Android 11 (#393 council review, fourth round, finding 2).
            boolean keyboard=SearchFocus.keyboardShown(insets,getResources().getDisplayMetrics().density);
            // Only the keyboard came, went or changed height on Search in tabletop posture: its upper pane follows in place
            // (fitTabletopSearch), with no rebuild, which would replace the field being typed in.
            boolean keyboardOnly=tabletopUpper!=null&&l==leftInset&&t==topInset&&r==rightInset&&(keyboard||keyboardShown);
            boolean changed=l!=leftInset||t!=topInset||r!=rightInset||b!=bottomInset;leftInset=l;topInset=t;rightInset=r;bottomInset=b;v.setPadding(l,t,r,b);keyboardShown=keyboard;if(dock!=null)dock.setInset(dockInset);
            if(keyboardOnly)fitTabletopSearch();
            else if(changed&&horizontalHinge())handler.post(this::rebuild);return insets;
        });
        if(OnboardingScreen.needed(this,scooterService)){
            clearDashboardLock();profileTitle=null;scroll=null;pageFrame=null;pageContent=null;pageHeader=null;pageHeaderRows=null;
            onboarding=new OnboardingScreen(this,new OnboardingScreen.Listener(){public void onFinished(){onboarding=null;showPage(HubPages.HOME);rebuild();}});
            screen=onboarding;screenPage=null;root.addView(onboarding.view(),new FrameLayout.LayoutParams(-1,-1));
            Motion.quietScrollbars(root);setContentView(root);root.requestApplyInsets();styleSystemBars();
            rebuilding=false;redraw();return;
        }
        onboarding=null;
        if(ridingRestore&&riding==null&&scooterService!=null){ridingRestore=false;if(RidingSession.Resume.restoresHome(ridingResume,scooterService.rideAutoEnds(),scooterService.rideLink(),scooterService.isRecording(),SystemClock.elapsedRealtime())){ridingResume=null;scooterService.ridingModeClosed();showPage(HubPages.HOME);scooterService.ble.telemetry.followSpeed(null);}else openRidingSession();}
        dropAutoEndedRiding();
        if(riding!=null&&scooterService!=null){
            // Riding mode fills the window: no header, tab bar or scroller (like onboarding).
            clearDashboardLock();profileTitle=null;scroll=null;pageFrame=null;pageContent=null;pageHeader=null;pageHeaderRows=null;
            screen=new RidingScreen(this,riding,this::riderClosedRiding);screenPage=KeptPlace.RIDING;root.addView(screen.view(),new FrameLayout.LayoutParams(-1,-1));
            setContentView(root);root.requestApplyInsets();styleSystemBars();
            rebuilding=false;redraw();restorePlace(kept);return;
        }
        // A maintenance tap deferred while riding mode or setup was up opens as soon as they close: before the header, so the
        // header is built for Maintenance reminders (back row and title), not for the Home they closed onto.
        if(maintenancePending&&!ridingRestore){pendMaintenance(false);showMaintenanceFromNotice();preferences.edit().putString("last_page",selectedPage).apply();}
        LinearLayout shell=column();root.addView(shell,new FrameLayout.LayoutParams(-1,-1));
        simulationNotice = design.text(T.mainSimulationBanner(), 12, true);
        simulationNotice.setTag("simulation-banner");
        simulationNotice.setTextColor(design.onAccent);
        simulationNotice.setBackgroundColor(design.accent);
        simulationNotice.setGravity(Gravity.CENTER);
        simulationNotice.setMinHeight(design.dp(48));
        simulationNotice.setPadding(design.dp(12), design.dp(6), design.dp(12), design.dp(6));
        simulationNotice.setContentDescription(T.mainSimulationDescription());
        simulationNotice.setOnClickListener(v -> {
            if (scooterService != null) { scooterService.setSimulation(false); transitionRebuild(0); }
        });
        simulationNotice.setVisibility(displayedSimulation ? View.VISIBLE : View.GONE);
        shell.addView(simulationNotice, new LinearLayout.LayoutParams(-1, -2));
        // The Hub has no tab bar or side rail (PR 11): the page has the window's full width; Home is the root of every stack.
        LinearLayout content=column();shell.addView(content,new LinearLayout.LayoutParams(-1,0,1));pageContent=content;
        HubNav.Args args=pageArgs;pageArgs=null;
        // A search result's reading stays Readings' filter through rebuilds (rotation, unfolding) while Data is in the stack.
        searchReading=HubNav.keptReading(args,searchReading,nav.pages(),readingDropped);
        // Wide Clean Home: the scooter pane beside the page pane, which shows every page (hub layout plan 1.11, PR 13).
        if(twoPaneHome())buildPanes(content,args);
        else{
        // A one-column page keeps to a readable width on a wide window, centred with its header (PageColumn).
        int side=design.dp(pageSideDp());content.setPadding(side,0,side,0);
        LinearLayout header=makeHeader();pageHeaderRows=header;
        LinearLayout tabletopPane=null;
        if(horizontalHinge()){
            ScrollView upper=new ScrollView(this);upper.setFillViewport(false);upper.setClipToPadding(false);pageHeader=upper;
            // The pane above the hinge scrolls as part of the page: Home shows no page scroll bar there either (HubPages.pageScrollBar; #551 review).
            upper.setVerticalScrollBarEnabled(HubPages.pageScrollBar(selectedPage));
            // Search's field joins the header in this pane (below), so the field stays above the hinge and its results start below it.
            if(HubPages.SEARCH.equals(selectedPage)){tabletopPane=column();tabletopPane.addView(header,new LinearLayout.LayoutParams(-1,-2));upper.addView(tabletopPane);}
            else upper.addView(header);
            int upperHeight=Math.max(1,fold.hinge.top-topInset);
            content.addView(upper,new LinearLayout.LayoutParams(-1,upperHeight));
            View spacer=new View(this);spacer.setBackgroundColor(design.bg);content.addView(spacer,new LinearLayout.LayoutParams(-1,Math.max(design.dp(12),fold.hinge.height())));
            if(tabletopPane!=null){tabletopUpper=upper;tabletopSpacer=spacer;fitTabletopSearch();}
        }else{content.addView(header);pageHeader=header;}
        pageFrame=new FrameLayout(this);content.addView(pageFrame,new LinearLayout.LayoutParams(-1,0,1));
        screen=createScreen(selectedPage,args);
        // The loading page (no scooter service yet: opening, or no Nearby devices permission) can't use a result's target; the
        // rebuild that builds the real page does (#393 council review, third round, finding 4). A page built while the
        // service binds (Settings opens without it now, the contributor's decision, 15 Nov, #383) is built again once it
        // binds, which would close a sheet the target opened: that rebuild reveals it. Without Nearby devices permission
        // no bind is coming, and Settings reveals it at once.
        pageArgs=HubNav.owed(args,builtBeforeService());
        if(horizontalHinge()&&(screen instanceof DashboardScreen||screen instanceof CleanHomeScreen)){
            // Tabletop posture: Home's header sits in the upper pane, the widgets (or Clean's lock, actions and subjects) below the hinge.
            header.setPadding(design.dp(expanded?24:18),design.dp(8),design.dp(expanded?24:18),design.dp(8));
            header.addView(screen instanceof CleanHomeScreen?((CleanHomeScreen)screen).takeHeader():((DashboardScreen)screen).takeHeader(),new LinearLayout.LayoutParams(-1,-2));
        }
        if(tabletopPane!=null&&screen instanceof HubSearchScreen){
            // Tabletop posture: Search's field and Cancel in the pane above the hinge (its header rows stay hidden there:
            // HubSearch.hidesWholeHeader), the results below, as Clean Home keeps its header and top area above it.
            tabletopPane.setPadding(design.dp(expanded?24:18),design.dp(6),design.dp(expanded?24:18),0);
            tabletopPane.addView(((HubSearchScreen)screen).takeTop());
        }
        View screenView=screen.view();if(screenView.getParent() instanceof ViewGroup)((ViewGroup)screenView.getParent()).removeView(screenView);
        if(screenView instanceof ScrollView){scroll=(ScrollView)screenView;}
        // Home's header starts right under the status bar with its own small top room (HubPages.pageTopDp, owner 17 Nov).
        else{scroll=new ScrollView(this);scroll.setFillViewport(true);scroll.setClipToPadding(false);scroll.setPadding(design.dp(expanded?24:18),design.dp(HubPages.pageTopDp(selectedPage,horizontalHinge())),design.dp(expanded?24:18),design.dp(16));scroll.addView(screenView,new ScrollView.LayoutParams(-1,-2));}
        // The page's bar at the window's edge (left in RTL), in the side padding, never over the content (owner, 16 Nov);
        // Home shows none, in either style (owner, 17 Nov: HubPages.pageScrollBar). Set before quietScrollbars and
        // scrollBeforeDraw below, which put back the value they find.
        scroll.setScrollBarStyle(View.SCROLLBARS_OUTSIDE_OVERLAY);
        scroll.setVerticalScrollBarEnabled(HubPages.pageScrollBar(selectedPage));
        scrollPage=selectedPage;pageFrame.addView(scroll,new FrameLayout.LayoutParams(-1,-1));
        if(screen instanceof DashboardScreen){
            // Widgets Home: the dock sits over the page's bottom where the tab bar was; pad the scroller so every card scrolls clear of it.
            DashboardScreen dashboard=(DashboardScreen)screen;
            // Its All sheet also holds Search and Settings: Widgets' header keeps main's layout (#392 early review).
            dock=new HubDock(this,expanded,dashboard::editing,()->{open(HubPages.SEARCH);focusPageSearch();},()->open(HubPages.SETTINGS));
            // Its sheet runs down to the screen's bottom edge, under the navigation bar (the contributor's decision, 15 Nov):
            // it goes in the root, over the page frame, reaching past the root's bottom padding (the navigation inset), which
            // the root draws through. While it shows, the bar is clear over it (HubDock.navigationBar, the one rule).
            root.setClipToPadding(false);
            root.addView(dock.view(),dock.layoutParams(dockInset));
            // Pinned to the bottom (the contributor's decision, 14 Nov): it never moves for the Lock bar, one of the rider's own
            // widgets; the scroller's bottom padding lets every widget scroll fully clear of it.
            dock.padScroller(scroll,scroll.getPaddingBottom());
        }
        }
        Motion.quietScrollbars(root);setContentView(root);root.requestApplyInsets();
        styleSystemBars();
        int restore=scrollPositions.containsKey(selectedPage)?scrollPositions.get(selectedPage):0;Motion.scrollBeforeDraw(scroll,restore);
        // A search result names the row its page brings on screen (after the restored scroll) and flashes once.
        if(args!=null&&args.anchor!=null&&pageArgs==null)revealAnchor(screen,scroll,args.anchor);
        rebuilding=false;redraw();
        restorePlace(kept);
        showUpdateCheck();
        // The one-time What's new sheet about Home styles: checked once per rebuild, never on a telemetry refresh.
        handler.post(this::maybeShowWhatsNew);
    }
    /** The page the shown screen was built for (KeptPlace's key): a HubPages id, KeptPlace.RIDING, or null (setup). */
    private String screenPage;
    /**
     * A kept place not taken back yet: held while the page could only show its loading screen (the rebuild that builds
     * the real page takes it), or while its restore waits to run. A rebuild meanwhile (an unfold's size change, then its
     * posture) carries it on rather than losing it.
     */
    private KeptPlace heldPlace;
    /** The newest posted restore (KeptPlace.Turns): two rebuilds in one turn leave the place to the second's. */
    private final KeptPlace.Turns restoreTurns=new KeptPlace.Turns();
    /** True while a kept place opens its windows again: sheets are simply there, without their entrance motion (showSheet). */
    private boolean openingInPlace;
    /** The shown screen's place and open sheet, for the rebuild about to replace it (KeptPlace); else the one still held. */
    private KeptPlace keepPlace(){
        KeptPlace held=heldPlace;heldPlace=null;
        boolean page=screen!=null&&!(screen instanceof LoadingScreen);
        KeptPlace now=page?KeptPlace.of(screenPage,screen.keepPlace(),openSheet()):null;
        // The held one is replaced: a window it still holds open closes (KeptPlace.drop).
        if(now!=null&&held!=null&&held!=now)KeptPlace.drop(held);
        return now!=null?now:held;
    }
    /**
     * The rebuilt screen takes back the place its page's old screen kept, then the sheet that was open over it, once it is
     * on screen (posted, so the windows opened again have this layout's size). Another page drops them; the loading page
     * holds them for the real page.
     */
    private void restorePlace(KeptPlace kept){
        KeptPlace same=KeptPlace.forPage(kept,screenPage);
        // Another page (a notification's tap, Back): what the old page held open over it closes (Map settings, #677 F01).
        if(same==null||screen==null){KeptPlace.drop(kept);return;}
        heldPlace=same;
        if(screen instanceof LoadingScreen||builtBeforeService())return;
        AppScreen target=screen;
        int turn=restoreTurns.next();
        handler.post(()->{
            // A newer rebuild posted its own restore of this place (council round 1, F03): leave the place held for it.
            if(!restoreTurns.newest(turn)||heldPlace!=same)return;
            heldPlace=null;
            if(destroyed||rebuilding||screen!=target){KeptPlace.drop(same);return;}
            openingInPlace=true;
            try{
                if(same.place!=null)target.restorePlace(same.place);
                if(same.sheet!=null)same.sheet.run();
            }finally{openingInPlace=false;}
        });
    }
    /**
     * The activity's own sheet open over the page, as the call that opens it again (KeptPlace.sheet): Charge done by, Live
     * charging, Charge alerts, the range source and a control's choices (Battery & charging's, and the other scooter
     * pages'). A choice already sent to the scooter isn't reopened: its answer is on the page.
     */
    private Runnable openSheet(){
        if(chargeDoneSheet!=null&&chargeDoneSheet.isShowing())return this::showChargeDoneSheet;
        if(chargeLiveSheet!=null&&chargeLiveSheet.dialog.isShowing())return this::showChargeLive;
        if(chargeAlertSheet!=null&&chargeAlertSheet.dialog.isShowing())return this::showChargeAlerts;
        if(rangeSourceSheet!=null&&rangeSourceSheet.dialog.isShowing())return this::showRangeSource;
        if(choiceSheet!=null&&choiceSheet.dialog.isShowing()){
            boolean caution=choiceCaution!=null&&choiceCaution.isShowing();
            // Its caution closes with the rebuild, sending nothing (council round 1, F05): nothing reopens; the owner chooses again.
            if(caution)choiceCaution.dismiss();
            if(!KeptPlace.reopensChoice(true,choiceSheet.sent,caution))return null;
            ScooterCommands.Feature feature=choiceSheet.feature;return()->showChoice(feature);
        }
        return null;
    }
    /** The model's caution shown over a control's choice sheet (confirmChange), while it shows; null otherwise. */
    private AlertDialog choiceCaution;
    /** The What's new sheet while it shows; closed with the activity. */
    private AlertDialog whatsNewSheet;
    /**
     * Shows the one-time What's new sheet (Joel 6, 10) when HomeStyle.showWhatsNew says so: an updated installation
     * that never answered it, or one where a restore made the background-recording notice due (HomeStyle.RESTORED_NOTICE_KEY),
     * on Home (Clean or the widget dashboard), resumed, with neither setup nor riding mode open, whether or not the owner
     * already chose a style (that only hides the offer to switch: HomeStyle.offerSwitch). It counts as shown only once
     * the person answers it (HomeStyle.whatsNewAnswered): onDestroy's dismissal records nothing, so a sheet lost to a
     * recreation, a relaunch or the process ending shows again on the next clear Home; never two at once (the one showing
     * is kept here).
     */
    private void maybeShowWhatsNew(){
        if(destroyed||rebuilding||design==null||whatsNewSheet!=null&&whatsNewSheet.isShowing())return;
        java.util.Map<String,?> all;
        try{all=preferences.getAll();}catch(RuntimeException e){return;}
        Object origin=all.get(HomeStyle.ORIGIN_KEY);
        // On Home, either style, and not while it is being edited.
        // The wide Clean Home counts too: its page pane shows Home (HubHomePane) beside the scooter pane (#394 early review, 4).
        boolean homeShown=screen instanceof DashboardScreen||screen instanceof CleanHomeScreen?!screen.busy():screen instanceof HubHomePane&&homeScreen!=null&&!homeScreen.busy();
        boolean onHome=HubPages.HOME.equals(selectedPage)&&homeShown;
        if(!HomeStyle.showWhatsNew(origin instanceof String?(String)origin:null,Boolean.TRUE.equals(all.get(HomeStyle.WHATS_NEW_SHOWN_KEY)),Boolean.TRUE.equals(all.get(HomeStyle.RESTORED_NOTICE_KEY)),onboarding!=null,riding!=null,onHome,resumed))return;
        whatsNewSheet=WhatsNewSheet.show(this,preferences);
    }
    /**
     * The wide Clean Home (hub layout plan 1.11, PR 13) on this window: the Clean style on a wide window (Ui.wideLayout, so
     * large text that keeps the phone layout keeps it) with room for both panes, not in tabletop posture (Home's header
     * then sits above the hinge, as on one pane), and not where a subject's name once failed to fit the page pane.
     */
    private boolean twoPaneHome(){
        if(!expanded||horizontalHinge()||!HomeStyle.CLEAN.equals(HomeStylePrefs.of(preferences)))return false;
        Configuration c=getResources().getConfiguration();
        return HubSplit.fits(c.screenWidthDp-2*24,20,PANE_LEFT_DP,PANE_RIGHT_DP)&&!paneKey().equals(onePaneHomeAt);
    }
    /** This window's size, text size and language: where a subject's name once failed to fit, Home keeps one pane (onePaneHomeAt). */
    private String paneKey(){
        Configuration c=getResources().getConfiguration();
        return c.screenWidthDp+"x"+c.screenHeightDp+"@"+design.textScale*c.fontScale+"/"+Fmt.displayLocale().toLanguageTag();
    }
    /**
     * The wide Clean Home's two panes: the scooter pane at the left (Clean Home in pane mode: header, top area, Lock bar,
     * quick actions and the Service card), which page changes never rebuild, and the page pane at the right (Home's search
     * field and subjects, or the open page with a back link). The gutter sits on the window's centre line or the hinge.
     */
    private void buildPanes(LinearLayout content,HubNav.Args args){
        clearDashboardLock();profileTitle=null;connectionTitle=null;liveStatsTitle=null;
        // The Simulation banner above the panes takes window height the top area must leave for the quick actions.
        int aboveDp=simulationNotice!=null&&simulationNotice.getVisibility()==View.VISIBLE?bannerHeightDp(simulationNotice):0;
        homeScreen=new CleanHomeScreen(this,homeActions(),true,aboveDp);
        paneLocks=dashboardLocks.size();
        ScrollView left=new ScrollView(this);left.setTag(TAG_SCOOTER_PANE);left.setFillViewport(true);left.setClipToPadding(false);
        // No scroll bar over the cards' edges: the pane scrolls only with large text, and the mock-up draws none.
        left.setVerticalScrollBarEnabled(false);
        // Home's header right under the status bar, as on one pane (HubPages.pageTopDp).
        left.setPadding(0,design.dp(HubPages.pageTopDp(HubPages.HOME,false)),0,design.dp(16));
        View home=homeScreen.view();if(home.getParent() instanceof ViewGroup)((ViewGroup)home.getParent()).removeView(home);
        left.addView(home,new ScrollView.LayoutParams(-1,-2));
        FrameLayout right=new FrameLayout(this);right.setTag(TAG_PAGE_PANE);
        rightPage=column();right.addView(rightPage,new FrameLayout.LayoutParams(-1,-1));
        // The page pane starts level with the scooter pane's status line ("Connected · Sport"), as the wide mock-ups
        // line up the search field with it. It reaches the window's edge: the window's 24 dp at its end is the page's end
        // room (PANE_END_DP), so the page's scroll bar sits at the window's edge, as on one pane (#522).
        rightPage.setPaddingRelative(0,homeScreen.statusTextTop(),0,0);
        // The last rung of the subjects' narrow-label ladder: one pane at this size, text size and language from now on.
        // The key is this layout's, taken now; the posted callback is dropped once these panes are gone or the window
        // changed (a fold, a resize, a text-size change), so it never marks a size that did not fail.
        final String key=paneKey();
        final HubPanes[] built=new HubPanes[1];
        HubPanes panes=new HubPanes(this,design,left,right,PANE_LEFT_DP,PANE_RIGHT_DP-PANE_BAR_DP+PANE_END_DP,0.5f,verticalHinge()?fold.hinge:null,
                ()->screen instanceof HubHomePane&&((HubHomePane)screen).wordsBreak(),
                ()->{
                    if(destroyed||rebuilding||built[0]==null||!built[0].isAttachedToWindow()||!key.equals(paneKey()))return;
                    onePaneHomeAt=key;rebuild();
                });
        built[0]=panes;
        panes.setPaddingRelative(design.dp(24),0,0,0);
        content.addView(panes,new LinearLayout.LayoutParams(-1,0,1));
        fillPagePane(args);
    }
    /**
     * The page pane's scroll bar room (dp) as #394 sized the pane: PANE_RIGHT_DP is the pane's minimum with this much end
     * room, so the pane's content keeps the same minimum now that the pane holds the window's whole end margin.
     */
    private static final int PANE_BAR_DP=8;
    /**
     * The page pane's end room (dp): the window's 24 dp side margin, inside the pane. The pane's scroller pads its end by it
     * and draws its bar there (SCROLLBARS_OUTSIDE_OVERLAY), so the bar sits at the window's edge, never over the cards and
     * never over the scooter pane; the pane's header keeps the same room, so it ends where the cards end.
     */
    private static final int PANE_END_DP=24;
    /** A banner's height (dp) at this window's width, before layout. */
    private int bannerHeightDp(View banner){
        int width=getResources().getDisplayMetrics().widthPixels;
        banner.measure(View.MeasureSpec.makeMeasureSpec(width,View.MeasureSpec.EXACTLY),View.MeasureSpec.makeMeasureSpec(0,View.MeasureSpec.UNSPECIFIED));
        return (int)Math.ceil(banner.getMeasuredHeight()/getResources().getDisplayMetrics().density);
    }
    /**
     * The page just built can't use a result's target yet (HubNav.owed): the loading page, or a page built while the
     * service binds, which the bind builds again. On one pane and in the wide Home's page pane alike.
     */
    private boolean builtBeforeService(){return screen instanceof LoadingScreen||scooterService==null&&binding;}
    /** View tags of the wide Home's panes. */
    static final String TAG_SCOOTER_PANE="hub-scooter-pane",TAG_PAGE_PANE="hub-page-pane";
    /**
     * Builds the shown page into the page pane: its header (not on Home), then its screen in the pane's scroller, in a
     * frame of its own under the header, as on one pane (pageContent, pageHeaderRows, pageFrame), so Search steps the
     * pane's header rows aside and a page's connection line glides with the page under it. The loading page, or a page
     * built while the service binds, keeps a result's target for the rebuild that builds the real page (HubNav.owed), as
     * on one pane.
     */
    private void fillPagePane(HubNav.Args args){
        rightPage.removeAllViews();
        // The old page's connection line goes with its header; Home in the page pane has none (the scooter pane shows the state).
        pageHeader=null;pageHeaderRows=null;liveStatsTitle=null;connectionTitle=null;pageContent=rightPage;
        if(HubPages.HOME.equals(selectedPage))connectionLinePage=null;
        LinearLayout header=HubPages.HOME.equals(selectedPage)?null:makePaneHeader();
        if(header!=null){rightPage.addView(header,new LinearLayout.LayoutParams(-1,-2));pageHeader=header;pageHeaderRows=header;}
        paneHosted=true;
        try{screen=createScreen(selectedPage,args);}finally{paneHosted=false;}
        pageArgs=HubNav.owed(args,builtBeforeService());
        View screenView=screen.view();if(screenView.getParent() instanceof ViewGroup)((ViewGroup)screenView.getParent()).removeView(screenView);
        if(screenView instanceof ScrollView){
            scroll=(ScrollView)screenView;
            // Every page sits flush with the pane's edges, as the Layout Plan's page pane (the pane already keeps the
            // window's 24 dp and the gutter): a page with its own scroller (Settings, Data) drops the side padding it
            // gives its column on a phone, so it lines up with the header and with every other page (#394 early review, 5).
            View column=scroll.getChildCount()>0?scroll.getChildAt(0):null;
            if(column!=null)column.setPaddingRelative(0,column.getPaddingTop(),0,column.getPaddingBottom());
            scroll.setPaddingRelative(0,scroll.getPaddingTop(),design.dp(PANE_END_DP),scroll.getPaddingBottom());
        }else{scroll=new ScrollView(this);scroll.setFillViewport(true);scroll.setClipToPadding(false);scroll.setPaddingRelative(0,design.dp(6),design.dp(PANE_END_DP),design.dp(16));scroll.addView(screenView,new ScrollView.LayoutParams(-1,-2));}
        // The bar draws in the scroller's end padding, at the window's edge (as on one pane, #522); Home in the page pane
        // (the search field and the subjects) shows none (HubPages.pageScrollBar), and every other page there keeps it.
        scroll.setScrollBarStyle(View.SCROLLBARS_OUTSIDE_OVERLAY);
        scroll.setVerticalScrollBarEnabled(HubPages.pageScrollBar(selectedPage));
        scrollPage=selectedPage;
        pageFrame=new FrameLayout(this);pageFrame.addView(scroll,new FrameLayout.LayoutParams(-1,-1));
        rightPage.addView(pageFrame,new LinearLayout.LayoutParams(-1,0,1));
    }
    /**
     * Another page in the wide Home's page pane, sliding in by depth; the scooter pane stays as it is. The page's own lock
     * (Security's) goes with the page; the scooter pane's stays registered.
     */
    private void swapPagePane(int direction){
        // Another page: a place still held for the old one is dropped, as a rebuild onto another page drops it.
        KeptPlace.drop(heldPlace);heldPlace=null;
        if(controlDialog!=null){controlDialog.dismiss();controlDialog=null;}
        // As rebuild: Readings let a search result's reading go once the owner typed a search of their own there.
        boolean readingDropped=readingLetGo();
        if(screen!=null)screen.close();
        while(dashboardLocks.size()>paneLocks){DashboardLockViews lock=dashboardLocks.remove(dashboardLocks.size()-1);if(lock.lockControl!=null)lock.lockControl.stopMotion();}
        if(dashboardLocks.isEmpty())clearDashboardLock();else loadLockViews(dashboardLocks.get(0));
        HubNav.Args args=pageArgs;pageArgs=null;
        // Data in the page pane keeps a search result's reading by the same rule as a full page (HubNav.keptReading).
        searchReading=HubNav.keptReading(args,searchReading,nav.pages(),readingDropped);
        LinearLayout pane=rightPage;
        Motion.page(pane,direction,()->fillPagePane(args));
        Motion.quietScrollbars(pane);
        int restore=scrollPositions.containsKey(selectedPage)?scrollPositions.get(selectedPage):0;Motion.scrollBeforeDraw(scroll,restore);
        if(args!=null&&args.anchor!=null&&pageArgs==null)revealAnchor(screen,scroll,args.anchor);
        redraw();
        showUpdateCheck();
        // Back on Home in the page pane: the one-time What's new sheet may show now, as after a rebuild onto Home.
        if(HubPages.HOME.equals(selectedPage))handler.post(this::maybeShowWhatsNew);
    }
    /** Closes the wide Home's scooter pane, if this layout has one. */
    private void closeHomePane(){
        if(homeScreen!=null){homeScreen.close();homeScreen=null;}
        rightPage=null;
    }
    /**
     * The screen for a page. Home shows Clean Home or the widget dashboard (home_style); the scooter subjects (Battery &
     * charging, Controls, Lights & sound, Security, Service) and their pages, the search page, the Ride pages, Data and its
     * storage page, Settings and its sub-pages each have a screen. args are the page's one-shot arguments (ScreenHost.open), or null.
     */
    private AppScreen createScreen(String page,HubNav.Args args){
        screenPage=page;
        // Pages that need the service show the card that grants Nearby devices (or a spinner while it binds) until it binds.
        if(scooterService==null&&!HubPages.withoutService(page))return new LoadingScreen();
        if(HubPages.SETTINGS_HOME.equals(page))return new HomeStyleScreen(this,homeActions());
        // Clean Home or the widget dashboard: the owner's saved style; absent or unknown is Widgets.
        // The wide Home's page pane at Home: the search field and the subjects (the scooter pane is beside it).
        if(HubPages.HOME.equals(page)&&paneHosted)return new HubHomePane(this,()->{open(HubPages.SEARCH);focusPageSearch();},()->homeScreen==null?null:homeScreen.foundRide());
        if(HubPages.HOME.equals(page))return HomeStyle.CLEAN.equals(HomeStylePrefs.of(preferences))?new CleanHomeScreen(this,homeActions()):new DashboardScreen(this,homeActions());
        if(HubPages.SEARCH.equals(page))return searchPage();
        switch(HubPages.subjectOf(page)){
            case HubPages.BATTERY:case HubPages.CONTROLS:case HubPages.LIGHTS:case HubPages.SECURITY:case HubPages.SERVICE:return scooterPage(page,args);
            default:break;
        }
        switch(page){
            // In the wide Home's page pane, Live Stats and All rides take one pane (paneHosted).
            case HubPages.DATA:return new StatsScreen(this,paneHosted,searchReading);
            case HubPages.RIDE:return new RidesScreen(this,RidesScreen.SUMMARY,paneHosted);
            case HubPages.RIDE_RIDES:{
                RidesScreen rides=new RidesScreen(this,RidesScreen.ALL,paneHosted);
                // A page argument names a ride to show (Home's last ride); it opens once the page is on screen.
                String ride=args==null?null:args.ride;
                // A search result's ride or Home's (Just back): closing its details goes back past All rides, to the page
                // that opened it (HubNav.Args.backAfterRide).
                // Any All rides screen: a fold builds the page again and its details page with it (KeptPlace.RidePlace.onClose).
                Runnable closed=args!=null&&args.backAfterRide?()->handler.post(()->{if(screen instanceof RidesScreen&&HubPages.RIDE_RIDES.equals(screenPage))navigateBack(false);}):null;
                if(ride!=null)handler.post(()->{if(screen==rides)rides.openRide(ride,closed);});
                return rides;
            }
            case HubPages.RIDE_RECORDING:return new HubPageScreen(this,new MoreScreen(this,MoreScreen.RECORDING_SECTION,true),new RidesScreen(this,RidesScreen.SENSORS));
            case HubPages.RIDE_RIDING:return new HubRidingSettings(this);
            case HubPages.SETTINGS:return settingsPage();
            default:break;
        }
        // Settings' sub-pages and Data & history: More's section as the page's body.
        String section=HubRoutes.moreSectionOf(page);
        return section!=null?new MoreScreen(this,section,true):new MoreScreen(this);
    }
    /** A scooter subject's page (hub layout plan, PRs 3 and 4): Battery & charging, Controls, Lights & sound, Security, Service. */
    private AppScreen scooterPage(String page,HubNav.Args args){
        ControlsPages.Spec spec=ControlsPages.spec(page);
        // Pages with More's scooter sections (Security, Charge history, Service's pages but Maintenance reminders) need the
        // service: createScreen showed them the permission card without it (HubPages.withoutService).
        switch(page){
            case HubPages.BATTERY:return new HubPageScreen(this,new HubBatterySummary(this),new ControlsScreen(spec));
            // Usable ride energy (Experimental) below the page's rows: Clean Home has no widgets to hold it (part 8).
            case HubPages.BATTERY_ESTIMATES:return new HubPageScreen(this,new ControlsScreen(spec),new UsableEnergyPanel(this,homeActions()));
            case HubPages.SECURITY:return new HubPageScreen(this,securityLock(),new ControlsScreen(spec),new MoreScreen(this,"Security",true));
            case HubPages.BATTERY_HISTORY:return new MoreScreen(this,MoreScreen.CHARGING_SECTION,true);
            case HubPages.SERVICE_REPORTS:return new MoreScreen(this,MoreScreen.REPORTS_SECTION,true);
            case HubPages.SERVICE_COMPATIBILITY:{
                // The one-shot args choose the route; a rebuild (rotation, theme, text size) keeps it.
                if(args!=null)compatibilityRecovery=args.recovery;
                return new HubCompatibilityPage(this,compatibilityRecovery);
            }
            case HubPages.SERVICE_EXPERIMENTAL:{
                MoreScreen lab=new MoreScreen(this,"Lab",true);
                // A shortcut or an Experimental entry names its control: its try opens once the page is on screen.
                ScooterCommands.Feature inspect=args==null||args.inspect==null?null:ScooterCommands.find(args.inspect);
                if(inspect!=null)handler.post(()->{if(screen==lab)lab.inspectQuickFeature(inspect);});
                return lab;
            }
            default:break;
        }
        if(page.equals(HubPages.SERVICE))return new HubListScreen(this,HubSubjects.service(this,this::openDiagnostics));
        if(page.equals(HubPages.SERVICE_MAINTENANCE)){
            // The page header shows its title and back link, so the screen leaves out its own.
            MaintenanceScreen maintenance=new MaintenanceScreen(this,null,expanded&&!paneHosted,expanded);
            return new AppScreen(){
                @Override public View view(){return maintenance.view();}
                @Override public void refresh(){maintenance.refresh();}
                @Override public void close(){maintenance.close();}
            };
        }
        // Every other scooter page has its rows in ControlsPages; a page without would show the search over every row.
        return new ControlsScreen(spec!=null?spec:ControlsPages.spec(HubPages.SEARCH));
    }
    /**
     * The search page (Home's search button; hub layout plan 1.12, PR 12): pages, settings and controls, live readings
     * and rides, each labelled with its subject; Home's seven subjects while the field is empty. Controls follow the same
     * rules as their pages (searchGates), so search never lists one the model doesn't offer.
     */
    private AppScreen searchPage(){
        return new HubSearchScreen(this,searchGates(),searchQuery,query->searchQuery=query,this::openSearchResult,new HubSearchScreen.Frame(){
            @Override public CharSequence cancel(){return cancelLabel();}
            // As the header's back link: leaves at once (HubNav.linkSkipsPageBack), the query with it.
            @Override public void leave(){navigateBack(true);}
            // The field at the very top with Cancel: the header (back link, status line, title) stays hidden (HubSearch.headerHidden).
            // In tabletop posture only the header's own rows go: the pane above the hinge stays, holding the field (#393 council
            // review, second round, finding 7).
            @Override public void headerHidden(boolean hidden){
                View aside=HubSearch.hidesWholeHeader(horizontalHinge())?pageHeader:pageHeaderRows;
                if(aside!=null)aside.setVisibility(hidden?View.GONE:View.VISIBLE);
            }
        });
    }
    /**
     * Settings. Without Nearby devices permission (the contributor's decision, 15 Nov, #383) its rows show and the app's
     * own choices work; the card that grants the permission (LoadingScreen's) leads them, and the rows that need the
     * scooter wait for it (MoreScreen). Granted with Settings open, the card leaves in place (MoreScreen.nearbyCard: it
     * fades while the rows glide up) and the service's rebuild, which waits for that motion, builds the same page without
     * it at the same scroll. Granted from a page above Settings (About & permissions), Settings' kept scroll loses the
     * card's height when it is built again, so the rows stay where they were.
     */
    private AppScreen settingsPage(){
        MoreScreen settings=new MoreScreen(this);
        settingsNearbyCard=null;
        if(scooterService==null&&!hasBluetoothPermission()){
            View card=new LoadingScreen().view();
            settings.lead(card);settingsNearbyCard=card;
        }else if(settingsNearbyHeight>0){
            Integer kept=scrollPositions.get(HubPages.SETTINGS);
            if(kept!=null)scrollPositions.put(HubPages.SETTINGS,Math.max(0,kept-settingsNearbyHeight));
            settingsNearbyHeight=0;
        }
        return settings;
    }
    /** Settings' Nearby devices card while Settings shows one; its height (with its margin) as Settings' scroll was last kept. */
    private View settingsNearbyCard;private int settingsNearbyHeight;
    /**
     * Search in tabletop posture: while the keyboard is up, the pane above the hinge shrinks to the field and the results
     * rise under it; else it reaches the hinge, the results below it (HubSearch.tabletopPaneHeight; #393 council review,
     * third round, finding 5). Over a hinge that hides part of the window it keeps reaching the hinge, with the spacer over
     * it, so no result sits under the hinge (HubSearch.tabletopShrinks; fourth round, finding 4), unless that leaves the
     * results less than one result's room above the keyboard: then it shrinks after all (#540 council review).
     */
    private void fitTabletopSearch(){
        if(tabletopUpper==null||tabletopSpacer==null||fold==null)return;
        boolean shrinks=HubSearch.tabletopShrinks(keyboardShown,fold.hinge.height(),tabletopResultsRoom(),HubSearch.tabletopRowRoom(getResources().getDisplayMetrics().density,design.textScale*getResources().getConfiguration().fontScale));
        tabletopUpper.getLayoutParams().height=HubSearch.tabletopPaneHeight(fold.hinge.top-topInset,shrinks);
        tabletopSpacer.setVisibility(shrinks?View.GONE:View.VISIBLE);
        tabletopUpper.requestLayout();
    }
    /** The results' height in tabletop Search with the pane kept to the hinge (HubSearch.tabletopResultsRoom), in pixels. */
    private int tabletopResultsRoom(){
        // The window's height as laid out; before the first layout (a recreation with the keyboard up), its bounds.
        int window=getWindow().getDecorView().getHeight();
        if(window<=0)window=Build.VERSION.SDK_INT>=30?getWindowManager().getCurrentWindowMetrics().getBounds().height():getResources().getDisplayMetrics().heightPixels;
        int banner=simulationNotice!=null&&simulationNotice.getVisibility()==View.VISIBLE?Math.max(simulationNotice.getHeight(),simulationNotice.getMinHeight()):0;
        return HubSearch.tabletopResultsRoom(window,bottomInset,fold.hinge.top,tabletopSpacer.getLayoutParams().height,banner);
    }
    /** The common Cancel: the rename dialog's button and the search page's Cancel beside its field. */
    private static String cancelLabel(){return T.commonCancel();}
    /** The scooter pages' rules for search: a row shows where its page would show it, a Lab try as Experimental. */
    private HubSearch.Gates searchGates(){
        return new HubSearch.Gates(){
            @Override public boolean row(String id){return searchRowOffered(id);}
            @Override public boolean lab(String key){return labOffered(key);}
            @Override public boolean page(String page){return pageShown(page);}
            // As the scooter pages' search: a hand-built row's main_search_* words, a control's short label.
            @Override public CharSequence[] words(String id){
                String row=rowSearchWords(id);if(row!=null)return new CharSequence[]{row};
                if(HubSearchTables.rowWords(id)!=null)return null;
                return new CharSequence[]{shortLabel(ScooterCommands.find(id))};
            }
            // Recording settings' rows whose names only MoreScreen reads (#393 council review, second round).
            @Override public CharSequence settingTitle(String tag){return MoreScreen.searchTitle(tag);}
            // Recording settings' other rows by the names they show: MoreScreen's and the phone sensors' (RidesScreen), the
            // files that read them (#393 council review, third round, finding 2).
            @Override public CharSequence[] pageRowTitles(String page){
                String[] more=MoreScreen.searchRowTitles(page),rides=RidesScreen.searchRowTitles(page);
                // Every other page's rows by the catalog's names for them (HubText.pageRowTitles; #533 review, F04/F05).
                Msg[] named=HubText.pageRowTitles(page);
                if(more.length+rides.length+named.length==0)return null;
                CharSequence[] all=new CharSequence[more.length+rides.length+named.length];
                System.arraycopy(more,0,all,0,more.length);System.arraycopy(rides,0,all,more.length,rides.length);
                System.arraycopy(named,0,all,more.length+rides.length,named.length);
                return all;
            }
        };
    }
    /** A feature row or a hand-built row (HubSearchTables.ROWS) shows on its page now (ControlsScreen.applyFilter's rules). */
    private boolean searchRowOffered(String id){
        if(id.equals(ScooterMenuLayout.CLOCK_SYNC))return offered(KEY_CLOCK_SYNC);
        if(id.equals(ScooterMenuLayout.SCHEDULE_TEST))return scheduleTestOffered();
        if(id.equals(ScooterMenuLayout.TOP_SPEED))return topSpeedCard();
        if(id.equals(ScooterMenuLayout.CHARGE_ALERT)||id.equals(ScooterMenuLayout.LOW_ALERT))return chargeAlertsOffered();
        if(id.equals(HubSearchTables.ROW_CHARGE_DONE_BY))return chargeDoneOffered();
        if(id.equals(HubSearchTables.ROW_KEEP_ON))return keepOnOffered();
        if(HubSearchTables.rowWords(id)!=null)return true;
        // The lock bar always shows; the handlebar PIN and proximity unlock where the model has them.
        if(ControlsPages.NEVER.contains(id))return id.equals("lock")||offered(id);
        return rowOffered(id);
    }
    /**
     * A scooter sub-page has a row or an Experimental entry to show on this model: its link on the subject page shows
     * (ControlsPages.linkShown, as ControlsScreen.rowShown decides it). Pages the scooter rows don't build always show.
     */
    private boolean pageShown(String page){
        java.util.List<String> lab=modelLab();
        return ControlsPages.linkShown(page,id->!isFeature(id)||rowOffered(id)||id.equals("maximum_speed")&&topSpeedCard()||labOffered(id,lab));
    }
    private static boolean isFeature(String key){
        for(ScooterCommands.Feature f:ScooterCommands.catalog())if(f.key.equals(key))return true;
        return ScooterCommands.oemOnly(key);
    }
    /**
     * A search result's tap: a reading opens Data's Readings filtered to it, a ride opens it in All rides, a control the
     * Lab tries where no page lists it opens its try, and everything else opens its page with the row brought on screen.
     */
    private void openSearchResult(HubSearch.Entry entry){
        switch(entry.target){
            case READING:{
                // As Service's Diagnostics row: a deliberate route wins over Live Stats' expired return state.
                expireStatsSection(true);markStatsActive();
                // The reading by its key as a one-shot page argument: Readings shows that row alone on this visit, and the
                // owner's own saved Readings search (stats_query) stays as it was (#393 review, finding 4).
                preferences.edit().putString("stats_section","Readings").apply();
                scrollPositions.put(HubPages.DATA,0);StatsScreen.clearSavedScroll();
                open(HubPages.DATA,HubNav.Args.reading(entry.anchor));return;
            }
            // Back from the ride's details returns to the search, as from any other result (#393 emulator check).
            case RIDE:open(entry.page,HubNav.Args.rideAndBack(entry.anchor));return;
            case INSPECT:open(entry.page,HubNav.Args.inspect(entry.anchor));return;
            default:open(entry.page,entry.anchor==null?null:HubNav.Args.anchor(entry.anchor));
        }
    }
    /**
     * Brings a search result's row on screen once the page is laid out: the page names it (AppScreen.anchor), or its view
     * tag finds it; then it flashes once (not with reduced motion), or, where a sheet over the page holds what the result
     * names (AppScreen.openHeld: Settings' Updates sheet), that sheet opens over the row with it brought on screen and
     * flashed there (#393 council review, second round, finding 1). Nothing happens when the row isn't shown.
     */
    private void revealAnchor(AppScreen page,ScrollView pageScroll,String anchor){
        Motion.beforeNextDraw(pageScroll,()->{
            if(destroyed||screen!=page||scroll!=pageScroll)return;
            View target=page.anchor(anchor);
            // A page can hold the tag twice, once hidden (Service › Reports: More's index ends with the same Report an issue
            // link, hidden on a section page): the shown one is the row.
            if(target==null)target=shownWithTag(page.view(),anchor);
            if(target==null||!target.isShown())return;
            int y=0;
            for(View at=target;at!=null&&at!=pageScroll;at=at.getParent() instanceof View?(View)at.getParent():null)y+=at.getTop();
            int visible=pageScroll.getHeight()-pageScroll.getPaddingTop()-pageScroll.getPaddingBottom();
            int top=Math.max(0,y-pageScroll.getPaddingTop()-Math.max(design.dp(24),(visible-target.getHeight())/3));
            pageScroll.scrollTo(0,top);
            if(!page.openHeld(anchor))HubSearchScreen.flash(target,design);
        },null);
    }
    /** The first shown view under root with this tag, else the first with it (findViewWithTag), else null. */
    private static View shownWithTag(View root,Object tag){
        View first=root.findViewWithTag(tag);
        if(first==null||first.isShown())return first;
        java.util.ArrayDeque<View> queue=new java.util.ArrayDeque<>();queue.add(root);
        while(!queue.isEmpty()){
            View at=queue.poll();
            if(tag.equals(at.getTag())&&at.isShown())return at;
            if(at instanceof ViewGroup)for(int i=0;i<((ViewGroup)at).getChildCount();i++)queue.add(((ViewGroup)at).getChildAt(i));
        }
        return first;
    }
    /** Security's lock bar: Home's compact lock (Connect while offline), registered so updateHeader drives it. */
    private AppScreen securityLock(){
        // makeCompactHeader dropped any earlier lock before this page was built.
        View lock=makeDashboardLock(false,true);lock.setTag("hub-security-lock");
        LinearLayout part=column();
        float scale=Math.max(1f,design.textScale*getResources().getConfiguration().fontScale);
        LinearLayout.LayoutParams params=new LinearLayout.LayoutParams(-1,Math.round(design.dp(64)*scale)-design.dp(10));params.bottomMargin=design.dp(12);
        part.addView(lock,params);
        return new AppScreen(){
            @Override public View view(){return part;}
            @Override public void refresh(){}
        };
    }
    /** Service's Diagnostics & connection activity row: Data is their one home, so it opens Live Stats on Diagnostics. */
    private void openDiagnostics(){
        // A deliberate shortcut wins over Live Stats' expired return state:
        // with the away timer cleared, leaving() keeps Diagnostics instead of resetting to Overview.
        expireStatsSection(true);markStatsActive();
        preferences.edit().putString("stats_section","Diagnostics").apply();
        scrollPositions.put(HubPages.DATA,0);StatsScreen.clearSavedScroll();
        open(HubPages.DATA);
    }
    /** What either Home asks of the activity: the lock, navigation, quick actions and the header's buttons. */
    private DashboardScreen.Actions homeActions(){
        return new DashboardScreen.Actions(){public View lock(boolean showDisconnect){return dashboardLock=makeDashboardLock(showDisconnect,false);}public View lock(boolean showDisconnect,boolean compact){return dashboardLock=makeDashboardLock(showDisconnect,compact);}public void clearLock(){clearDashboardLock();}public void navigate(String page){open(page);}public void quickAction(String id){MainActivity.this.quickAction(id);}public void rename(){renameScooter();}public void connectionDetails(){showConnectionDetails();}public void findNearby(){MainActivity.this.findNearby(true);}public boolean findNearbyOffered(){return homeFindOffered();}public void startRide(){RideRecordingApp.of(MainActivity.this).start();}
            public void chargeLimitDrag(int value,java.util.function.Consumer<Boolean> accepted){chargeLimitFromBar(value,accepted);}
            public ChargeBar.Words chargeBarWords(){return chargeBarWords;}
            // The search page (HubSearchScreen) with its field focused; Clean's search button and the Widgets dock's All sheet
            // (the wide Home's page-pane field opens it the same way, from HubHomePane).
            public void openSearch(){open(HubPages.SEARCH);focusPageSearch();}
            public void openSettings(){open(HubPages.SETTINGS);}
            // A What's new notice that came due while Widgets was being edited (a restore meanwhile) shows as editing ends, not
            // at the next rebuild (council review 5907254138 on #390, P3-2); maybeShowWhatsNew never opens a second sheet.
            public void editingEnded(){handler.post(MainActivity.this::maybeShowWhatsNew);}
            // Switch scooter: the My scooters page (its list has Use and Connect), as Home's other routes there do.
            public void switchScooter(){open(HubPages.SETTINGS_SCOOTERS);}};
    }
    /**
     * Puts the cursor in the page's search field and shows the keyboard (Home's search button). Search's own field may sit
     * outside its page's view: in tabletop posture it is in the pane above the hinge (HubSearchScreen.takeTop), so it is
     * asked for by name, not looked for in the page (#393 council review, third round, finding 1).
     */
    private void focusPageSearch(){
        View page=screen==null?null:screen.view();
        EditText field=screen instanceof HubSearchScreen?((HubSearchScreen)screen).field():page==null?null:firstEditText(page);
        if(field==null)return;
        field.requestFocus();
        // Volt's window may not have its focus yet (a dialog going away over it); the keyboard waits for it. The dock's All
        // sheet is drawn in this window, so from it the keyboard comes at once.
        if(hasWindowFocus())showSearchKeyboard(field);else searchKeyboard=field;
    }
    /** A search field waiting for Volt's window to regain focus before its keyboard shows (focusPageSearch). */
    private EditText searchKeyboard;
    private void showSearchKeyboard(EditText field){
        field.post(()->{android.view.inputmethod.InputMethodManager input=(android.view.inputmethod.InputMethodManager)getSystemService(INPUT_METHOD_SERVICE);if(input!=null&&field.isAttachedToWindow()&&field.hasFocus())input.showSoftInput(field,android.view.inputmethod.InputMethodManager.SHOW_IMPLICIT);});
    }
    private static EditText firstEditText(View view){
        if(view instanceof EditText)return (EditText)view;
        if(view instanceof ViewGroup){ViewGroup group=(ViewGroup)view;for(int i=0;i<group.getChildCount();i++){EditText found=firstEditText(group.getChildAt(i));if(found!=null)return found;}}
        return null;
    }
    private void styleSystemBars(){
        // Samsung's Window getter can dereference a missing decor during onCreate.
        // Post through this root so styling runs only after it has been attached.
        if(Build.VERSION.SDK_INT>=30){
            FrameLayout currentRoot=root;boolean dark=design.dark;
            currentRoot.post(()->{
                if(destroyed||root!=currentRoot)return;
                WindowInsetsController controller=currentRoot.getWindowInsetsController();
                if(controller!=null){int mask=WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS|WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS;controller.setSystemBarsAppearance(dark?0:mask,mask);}
                // Riding mode hides the navigation bar (a swipe shows it for a moment); the status bar stays for the clock.
                if(controller!=null&&riding!=null){controller.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);controller.hide(WindowInsets.Type.navigationBars());}
                else if(controller!=null)controller.show(WindowInsets.Type.navigationBars());
            });
        }else if(riding!=null){
            View decor=getWindow().getDecorView();
            decor.setSystemUiVisibility(decor.getSystemUiVisibility()|View.SYSTEM_UI_FLAG_HIDE_NAVIGATION|View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY);
        }
    }
    /** Opens riding mode. Stopped, it can lock and record through the same paths as Home (owner, Nov 8); opening it does neither. */
    @Override public void openRiding(){
        if(scooterService==null||riding!=null||onboarding!=null)return;
        captureScroll();openRidingSession();transitionRebuild(0);
    }
    /** Creates the session, makes it the open one, then asks for its prior: a cached answer arrives at once. */
    private void openRidingSession(){
        String id=ridingProfileId();
        RidingSession session=new RidingSession(id,new RidingConfig(preferences,id).powerScale(),SystemClock.elapsedRealtime(),ridingResume,scooterService.rideAutoEnds(),scooterService.ble.telemetry.followedSpeed());
        ridingResume=null;
        riding=session;watchHome();
        session.observeLink(scooterService.ble.connected());
        if(scooterService.simulating()){
            // Sample data has no ride history: a synthetic battery model, so Range at this pace shows (never persisted).
            session.setPrior(LiveRangeEstimator.Prior.synthetic(18,1000,null));
        }else{
            java.util.function.Supplier<String> active=()->destroyed||scooterService==null||riding!=session?null:ridingProfileId();
            // The learned counts land with the prior, under the same rule, for Range at this pace's "?" (RangeLearning).
            session.requestPrior(answer->scooterService.requestLearnedRangeEstimate(result->{session.noteLearned(result,active);answer.accept(LiveRangeEstimator.Prior.of(result));}),active);
        }
    }
    private String ridingProfileId(){
        ScooterProfiles.Profile profile=scooterService.profiles==null?null:scooterService.profiles.active();
        return profile==null?"unconfigured":profile.id;
    }
    /** Auto ride mode: opens at most once per connection, only on what's safe to cover. */
    private void maybeAutoOpenRiding(){
        if(scooterService==null||startupRedirect||enteringMaintenance||rebuilding)return;
        boolean clear=AutoStartPolicy.screenClear(resumed,hasWindowFocus()&&!sheetShowing(),riding!=null||ridingRestore,onboarding!=null,inSetupOrEditor(),getCurrentFocus() instanceof EditText);
        if(scooterService.takeAutoRideMode(clear))openRiding();
        else if(!autoRecordLocationCancelled&&scooterService.offersAutoRecordLocation(clear))requestAutoRecordLocation(null);
    }
    /** Pages with setup flows, tests and text fields (More), and screens with an editor or sub-page open (AppScreen.busy). */
    private boolean inSetupOrEditor(){
        return !HubPages.clearForRiding(nav.current())||(screen!=null&&screen.busy());
    }
    /** The rider's own exit (the back gesture or riding mode's back button) holds auto ride mode. */
    private void riderClosedRiding(){if(riding!=null&&scooterService!=null)scooterService.autoStart.riderLeftRidingMode();closeRiding();}
    private void closeRiding(){
        if(riding==null)return;
        riding.close();riding=null;ridingRestore=false;showPage(HubPages.HOME);if(scooterService!=null)scooterService.ble.telemetry.followSpeed(null);
        // Its battery alert banner goes with it, counted as shown (ScooterService.ridingModeClosed).
        if(scooterService!=null)scooterService.ridingModeClosed();
        transitionRebuild(0);
    }
    /** A recording that ended by itself closes the riding mode that was open for it, with no auto-open hold. True when it did. */
    private boolean dropAutoEndedRiding(){
        if(riding==null||scooterService==null||!riding.autoEnded(scooterService.rideAutoEnds()))return false;
        dropRiding();return true;
    }
    /** Closes to Home with no auto-open hold: Volt's decision, not the rider's. */
    private void dropRiding(){riding.close();riding=null;ridingRestore=false;ridingResume=null;showPage(HubPages.HOME);scooterService.ble.telemetry.followSpeed(null);
        scooterService.ridingModeClosed();
    }
    private void clearDashboardLock(){for(DashboardLockViews lock:dashboardLocks)if(lock.lockControl!=null)lock.lockControl.stopMotion();dashboardLocks.clear();if(lockControl!=null)lockControl.stopMotion();lockTitle=null;lockControl=null;connectionTitle=null;connectionAction=null;offlineTitle=null;offlineDetail=null;lockReady=null;lockOffline=null;compactLock=false;}
    private LinearLayout makeHeader(){
        if(!selectedPage.equals(HubPages.HOME))return makeCompactHeader();
        // Home's header (status line, scooter name and edit pencil) belongs to the dashboard toolbar.
        clearDashboardLock();profileTitle=null;connectionLinePage=null;return column();
    }
    /** Volt lock card: a full-width bar you tap anywhere on, or slide, to lock and unlock. */
    private View makeDashboardLock(boolean showDisconnect,boolean compact){
        if(compact)return makeCompactLock(showDisconnect);
        showDashboardDisconnect=showDisconnect;compactLock=false;
        LinearLayout content=column();
        lockReady=column();
        lockTitle=design.text(T.mainLockTitle(),15,true);
        // Keep the state on one line; the slider and lock glyph already identify the control.
        lockTitle.setMaxLines(1);lockTitle.setEllipsize(android.text.TextUtils.TruncateAt.END);
        lockTitle.setAutoSizeTextTypeUniformWithConfiguration(Math.round(design.sp(12)),Math.round(design.sp(15)),1,android.util.TypedValue.COMPLEX_UNIT_PX);
        LinearLayout head=new LockHeading(lockTitle);
        ((LinearLayout)lockReady).addView(head);
        lockControl=new LockControl();
        LinearLayout.LayoutParams bar=new LinearLayout.LayoutParams(-1,design.dp(58));bar.topMargin=design.dp(10);
        ((LinearLayout)lockReady).addView(lockControl,bar);
        content.addView(lockReady,new LinearLayout.LayoutParams(-1,-2));
        LinearLayout offline=column();lockOffline=offline;
        View square=design.iconSquare("lock",design.dim);
        LinearLayout words=column();
        offlineTitle=design.text(T.mainLockStateUnverified(),14,true);words.addView(offlineTitle);
        offlineDetail=design.caption("");offlineDetail.setPadding(0,design.dp(2),0,0);offlineDetail.setVisibility(View.GONE);words.addView(offlineDetail);
        LinearLayout line=new LockOfflineStatus(square,words,offlineTitle,design.icon("chevron",15,design.muted));
        line.setMinimumHeight(design.dp(48));
        line.setOnClickListener(v->showConnectionDetails());Motion.ignoreTouchesWhileChanging(line);
        offline.addView(line);
        content.addView(offline,new LinearLayout.LayoutParams(-1,-2));
        // Connect/Cancel are always available; Disconnect is a per-widget choice.
        connectionAction=design.button(T.mainActionConnect(),this::connect);
        connectionAction.setMaxLines(1);connectionAction.setEllipsize(android.text.TextUtils.TruncateAt.END);
        connectionAction.setPadding(design.dp(6),connectionAction.getPaddingTop(),design.dp(6),connectionAction.getPaddingBottom());
        connectionAction.setAutoSizeTextTypeUniformWithConfiguration(Math.round(design.sp(12)),Math.round(design.sp(14)),1,android.util.TypedValue.COMPLEX_UNIT_PX);
        // As the slider goes, a touch meant for it never lands on Connect or Cancel, arriving or gliding up into its place.
        Motion.ignoreTouchesWhileChanging(connectionAction);
        content.addView(connectionAction);
        return registerDashboardLock(content);
    }
    /**
     * Lock bar: one 48 dp row. Offline it shows the last known state with Connect (or Cancel);
     * connected, the same tap-or-slide switch fills the row with its state drawn inside.
     */
    private View makeCompactLock(boolean showDisconnect){
        showDashboardDisconnect=showDisconnect;compactLock=true;
        // The switch draws Locked/Unlocked itself; this detached label only keeps updateHeader uniform.
        lockTitle=design.text(T.mainLockTitle(),15,true);
        lockControl=new LockControl();lockControl.compact=true;lockReady=lockControl;
        View square=design.iconSquare("lock",design.dim);
        LinearLayout words=column();
        offlineTitle=design.text(lockUnknownText(),16,true);offlineTitle.setTypeface(design.semibold());
        offlineDetail=design.text("",13,false);offlineDetail.setTextColor(design.muted);offlineDetail.setVisibility(View.GONE);
        for(TextView line:new TextView[]{offlineTitle,offlineDetail}){
            // Saira's tall metrics need no extra spacing. The detail stays one line under a one-word state.
            line.setLineSpacing(0,1);line.setMaxLines(1);line.setEllipsize(android.text.TextUtils.TruncateAt.END);
            words.addView(line,new LinearLayout.LayoutParams(-1,-2));
        }
        // The state alone (Lock state unknown) is never cut: it wraps between whole words onto a second line,
        // at the same size, which the 54 dp lock bar cell still holds (volt:max="220dp@16sp*2"). The ellipsis stays a last resort.
        offlineTitle.setMaxLines(2);offlineTitle.setBreakStrategy(android.text.Layout.BREAK_STRATEGY_SIMPLE);
        offlineTitle.setHyphenationFrequency(android.text.Layout.HYPHENATION_FREQUENCY_NONE);
        LinearLayout offline=new CompactLockStatus(square,words,offlineTitle);lockOffline=offline;
        offline.setOnClickListener(v->showConnectionDetails());Motion.ignoreTouchesWhileChanging(offline);
        connectionAction=design.button(T.mainActionConnect(),this::connect);
        // The row's Connect or Cancel arrives where the slider was: a touch meant for the slider never lands on it.
        Motion.ignoreTouchesWhileChanging(connectionAction);
        connectionAction.setMaxLines(1);
        connectionAction.setPadding(design.dp(16),0,design.dp(16),0);
        connectionAction.setMinWidth(design.dp(48));
        setConnectionActionBackground(connectionAction.getBackground());
        LinearLayout content=new CompactLockRow(offline,offlineTitle,connectionAction);
        // The row fills its frameless cell: connected, the slider is the whole card; offline,
        // the row draws its own card. Every control keeps the full cell height as its touch target.
        content.addView(offline,new LinearLayout.LayoutParams(0,-2,1));
        content.addView(lockControl,new LinearLayout.LayoutParams(0,-1,1));
        LinearLayout.LayoutParams action=new LinearLayout.LayoutParams(-2,-1);action.setMarginStart(design.dp(10));
        content.addView(connectionAction,action);
        return registerDashboardLock(content);
    }
    /**
     * Lock bar row. When the status (its state or its detail line) and the worded action do not both
     * fit, the action becomes a 48 dp icon button (its text and description stay for accessibility);
     * after that the state wraps onto a second line. The status drops its own icon square first, so
     * that one goes before the words.
     */
    private final class CompactLockRow extends LinearLayout {
        private final View status;private final TextView title,action;
        private final android.text.method.TransformationMethod words;
        private final android.graphics.drawable.Drawable glyph;
        private boolean iconOnly;
        private final Paint card=new Paint(Paint.ANTI_ALIAS_FLAG);
        private final RectF bounds=new RectF();
        CompactLockRow(View status,TextView title,TextView action){
            super(MainActivity.this);this.status=status;this.title=title;this.action=action;
            setOrientation(HORIZONTAL);setGravity(Gravity.CENTER_VERTICAL);setMinimumHeight(design.dp(48));
            words=action.getTransformationMethod();
            glyph=new android.graphics.drawable.Drawable(){
                @Override public void draw(Canvas canvas){
                    android.graphics.Rect b=getBounds();
                    // Cancel and Disconnect close the link; Connect and Allow Nearby devices start it.
                    String key=LINK_CANCEL.equals(linkActions.get(action))||LINK_DISCONNECT.equals(linkActions.get(action))?"close":"bluetooth";
                    design.drawIcon(canvas,key,action.getCurrentTextColor(),b.exactCenterX(),b.exactCenterY(),b.width());
                }
                @Override public void setAlpha(int alpha){}
                @Override public void setColorFilter(android.graphics.ColorFilter filter){}
                @Override public int getOpacity(){return android.graphics.PixelFormat.TRANSLUCENT;}
            };
            glyph.setBounds(0,0,design.dp(20),design.dp(20));
        }
        /** How much of the row's own surface card is drawn (1 offline, 0 connected), and its fade while the status crossfades. */
        private float surface=-1;private android.animation.ValueAnimator surfaceFade;
        /**
         * The row's surface follows its status: with glide (the status crossfading on Home, updateHeader) it fades with it,
         * out at the status's exit and in at its arrival; otherwise, or with animations off, it is there or not at once.
         */
        void surface(boolean glide){
            float target=status.getVisibility()!=GONE?1:0;
            // A reversal mid-fade turns back from the surface drawn.
            if(surfaceFade!=null){android.animation.ValueAnimator running=surfaceFade;surfaceFade=null;running.cancel();}
            if(!glide||!Motion.enabled()||surface<0||surface==target){surface=target;invalidate();return;}
            android.animation.ValueAnimator fade=android.animation.ValueAnimator.ofFloat(surface,target);surfaceFade=fade;
            fade.setDuration(target>0?Motion.CHANGE_MS:Motion.EXIT_MS);fade.setInterpolator(Motion.STANDARD);
            fade.addUpdateListener(a->{surface=(Float)a.getAnimatedValue();invalidate();});
            fade.addListener(new android.animation.AnimatorListenerAdapter(){@Override public void onAnimationEnd(android.animation.Animator a){if(surfaceFade==fade)surfaceFade=null;}});
            fade.start();
        }
        @Override protected void onDetachedFromWindow(){if(surfaceFade!=null){surfaceFade.cancel();surfaceFade=null;}super.onDetachedFromWindow();}
        /** Offline or connecting, the row is its own surface card; connected, the slider is. */
        @Override protected void dispatchDraw(Canvas canvas){
            // A change that came without surface() (a rebuild, an instant path) is drawn as it is.
            float target=status.getVisibility()!=GONE?1:0;
            if(surfaceFade==null&&surface!=target)surface=target;
            if(surface>0){
                card.setColor(design.surface);card.setAlpha(Math.round(255*surface*android.graphics.Color.alpha(design.surface)/255f));bounds.set(0,0,getWidth(),getHeight());
                float r=Math.min(design.dp(20),getHeight()/2f);canvas.drawRoundRect(bounds,r,r,card);
            }
            super.dispatchDraw(canvas);
        }
        @Override protected void onMeasure(int widthSpec,int heightSpec){
            // Offline content sits the same inset from the sides as the 40 dp square and pill from top and bottom.
            int side=status.getVisibility()!=GONE?design.dp(COMPACT_LOCK_INSET):0;
            if(getPaddingLeft()!=side||getPaddingRight()!=side)setPadding(side,0,side,0);
            int width=MeasureSpec.getSize(widthSpec)-getPaddingLeft()-getPaddingRight();
            boolean icon=false;
            if(MeasureSpec.getMode(widthSpec)!=MeasureSpec.UNSPECIFIED&&action.getVisibility()!=GONE){
                // Natural worded width from the text itself: toggling and re-measuring would request layout every pass.
                float worded=Math.max(design.dp(48),action.getPaint().measureText(action.getText().toString())+design.dp(32));
                TextView detail=(TextView)((ViewGroup)title.getParent()).getChildAt(1);
                float need=status.getVisibility()!=GONE?Math.max(title.getPaint().measureText(title.getText().toString()),
                        detail.getVisibility()!=GONE?detail.getPaint().measureText(detail.getText().toString()):0):design.dp(96);
                icon=width-worded-design.dp(10)<need;
            }
            if(icon!=iconOnly){
                iconOnly=icon;
                action.setTransformationMethod(icon?new android.text.method.TransformationMethod(){
                    @Override public CharSequence getTransformation(CharSequence source,View view){return "";}
                    @Override public void onFocusChanged(View view,CharSequence source,boolean focused,int direction,android.graphics.Rect previous){}
                }:words);
                action.setPadding(design.dp(icon?14:16),action.getPaddingTop(),design.dp(icon?14:16),action.getPaddingBottom());
                action.setCompoundDrawablesRelative(icon?glyph:null,null,null,null);
                action.setCompoundDrawablePadding(0);
                LinearLayout.LayoutParams p=(LinearLayout.LayoutParams)action.getLayoutParams();
                p.setMarginStart(design.dp(icon?4:10));p.resolveLayoutDirection(getLayoutDirection());
                if(!icon)action.setTooltipText(null);
            }
            // The icon names its action on long press; the description follows Connect/Cancel/Disconnect.
            if(icon&&!android.text.TextUtils.equals(action.getTooltipText(),action.getContentDescription()))
                action.setTooltipText(action.getContentDescription());
            super.onMeasure(widthSpec,heightSpec);
        }
    }
    /** Lock bar inset (dp) between its cell edge and the visible offline content or button pill. */
    private static final int COMPACT_LOCK_INSET=7;
    /** A Lock bar button's pill, inset top and bottom inside its full-height touch target. */
    private android.graphics.drawable.Drawable compactPill(android.graphics.drawable.Drawable fill){
        return new android.graphics.drawable.InsetDrawable(fill,0,design.dp(COMPACT_LOCK_INSET),0,design.dp(COMPACT_LOCK_INSET));
    }
    private void setConnectionActionBackground(android.graphics.drawable.Drawable fill){
        int left=connectionAction.getPaddingLeft(),right=connectionAction.getPaddingRight();
        connectionAction.setBackground(compactLock?compactPill(fill):fill);
        // InsetDrawable supplies vertical padding but also resets both horizontal sides to zero.
        if(compactLock)connectionAction.setPadding(left,connectionAction.getPaddingTop(),right,connectionAction.getPaddingBottom());
    }
    /** Offline lock bar status: drops its icon square before it would cut the state short. */
    private final class CompactLockStatus extends LinearLayout {
        private final View symbol;private final TextView title,detail;
        CompactLockStatus(View symbol,LinearLayout words,TextView title){
            super(MainActivity.this);this.symbol=symbol;this.title=title;this.detail=(TextView)words.getChildAt(1);
            setOrientation(HORIZONTAL);setGravity(Gravity.CENTER_VERTICAL);setMinimumHeight(design.dp(48));
            setClickable(true);setFocusable(true);
            setBackground(new android.graphics.drawable.RippleDrawable(ColorStateList.valueOf(Ui.withAlpha(design.accent,30)),null,design.shape(android.graphics.Color.WHITE,12,0)));
            addView(symbol,new LinearLayout.LayoutParams(design.dp(40),design.dp(40)));
            LinearLayout.LayoutParams space=new LinearLayout.LayoutParams(0,-2,1);space.setMarginStart(design.dp(12));
            addView(words,space);
        }
        @Override protected void onMeasure(int widthSpec,int heightSpec){
            int width=MeasureSpec.getSize(widthSpec);
            // Both lines decide: the square goes before either the state or its time is cut short.
            float needed=Math.max(title.getPaint().measureText(title.getText().toString()),
                    detail.getPaint().measureText(detail.getText().toString()));
            boolean room=MeasureSpec.getMode(widthSpec)==MeasureSpec.UNSPECIFIED||width-design.dp(52)>=needed;
            symbol.setVisibility(room?VISIBLE:GONE);
            LinearLayout.LayoutParams p=(LinearLayout.LayoutParams)getChildAt(1).getLayoutParams();
            int start=room?design.dp(12):design.dp(2);
            if(p.getMarginStart()!=start){p.setMarginStart(start);p.resolveLayoutDirection(getLayoutDirection());}
            super.onMeasure(widthSpec,heightSpec);
        }
    }
    /** The lock state heading; its glyph gives way before the state word on a very narrow card. */
    private final class LockHeading extends LinearLayout {
        private final TextView state;
        LockHeading(TextView state){
            super(MainActivity.this);this.state=state;
            setGravity(Gravity.CENTER_VERTICAL);
            addView(state,new LinearLayout.LayoutParams(-1,-2));
        }
        @Override protected void onMeasure(int widthSpec,int heightSpec){
            int width=MeasureSpec.getSize(widthSpec)-getPaddingLeft()-getPaddingRight();
            // On a narrow five-column card the slider already identifies the lock.
            // Keep the state readable before spending width on a second lock glyph.
            android.graphics.drawable.Drawable glyph=state.getCompoundDrawablesRelative()[0];
            if(glyph!=null){
                int size=width<design.dp(112)?0:design.dp(20);
                if(glyph.getBounds().width()!=size){glyph.setBounds(0,0,size,size);state.setCompoundDrawablesRelative(glyph,null,null,null);}
                state.setCompoundDrawablePadding(size==0?0:design.dp(8));
            }
            super.onMeasure(widthSpec,heightSpec);
        }
    }
    /** Let narrow offline cards use their full width for status instead of a thin text column. */
    private final class LockOfflineStatus extends LinearLayout {
        private final View symbol,chevron;
        private final LinearLayout words;
        private final TextView title;
        LockOfflineStatus(View symbol,LinearLayout words,TextView title,View chevron){
            super(MainActivity.this);this.symbol=symbol;this.words=words;this.title=title;this.chevron=chevron;
            setGravity(Gravity.CENTER_VERTICAL);
            addView(symbol,new LinearLayout.LayoutParams(design.dp(34),design.dp(34)));
            addView(words,new LinearLayout.LayoutParams(0,-2,1));
            // The row opens the connection details; a chevron says so without a caption.
            LinearLayout.LayoutParams more=new LinearLayout.LayoutParams(design.dp(15),design.dp(15));more.setMarginStart(design.dp(6));
            chevron.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);addView(chevron,more);
        }
        @Override protected void onMeasure(int widthSpec,int heightSpec){
            int width=MeasureSpec.getSize(widthSpec)-getPaddingLeft()-getPaddingRight();
            // Allow the title two lines beside the icon. Below that, give the text a
            // full-width row so timestamps and the unverified state remain readable.
            float titleWidth=title.getPaint().measureText(title.getText().toString());
            boolean stack=MeasureSpec.getMode(widthSpec)!=MeasureSpec.UNSPECIFIED&&width-design.dp(44)<Math.max(design.dp(90),titleWidth/2);
            setOrientation(stack?VERTICAL:HORIZONTAL);
            // The status already names the lock. A separate decorative icon row would
            // consume the room needed by the timestamp and Connect in a short card.
            symbol.setVisibility(stack?GONE:VISIBLE);chevron.setVisibility(stack?GONE:VISIBLE);
            LinearLayout.LayoutParams wordsSize=(LinearLayout.LayoutParams)words.getLayoutParams();
            int wordsWidth=stack?-1:0,wordsTop=0,wordsStart=stack?0:design.dp(10);float wordsWeight=stack?0:1;
            wordsSize.width=wordsWidth;wordsSize.weight=wordsWeight;wordsSize.topMargin=wordsTop;wordsSize.setMarginStart(wordsStart);
            wordsSize.resolveLayoutDirection(words.getLayoutDirection());
            super.onMeasure(widthSpec,heightSpec);
        }
    }
    private TextView connectionLabel(){
        TextView label=design.text(T.bleStatusDisconnected(),13,true);
        design.fitStatusLine(label);
        label.setOnClickListener(v->showConnectionDetails());
        // A page's line arrives where its title was (Motion.revealAbove): a touch that starts as it arrives does nothing.
        Motion.ignoreTouchesWhileChanging(label);
        label.setTooltipText(T.mainConnectionDetails());
        return label;
    }
    /**
     * The connection line's narrow-label ladder when not connecting, full line first (Ui.statusRungs shows the first that
     * fits): the scooter's name drops before the state word does, and the words last seen before the time does.
     */
    private String[] connectionRungs(boolean named,boolean seen,boolean ready,String state,String shown,long last){
        if(named)return new String[]{shown,state};
        if(ready)return new String[]{shown};
        if(!seen)return new String[]{shown,T.bleStatusDisconnectedShort()};
        return new String[]{shown,T.mainStatusLastSeenShort(state,DisplayTime.recent(this,preferences,last,System.currentTimeMillis())),state,T.bleStatusDisconnectedShort()};
    }
    /** States that need no extra line in the connection dialog: the state row already says them. */
    private static final java.util.Set<String> PLAIN_CONNECTION_STATES=new java.util.HashSet<>(java.util.Arrays.asList(
            "","Not connected","Disconnected","Connected","Connecting…","Checking owner…","Searching…","Paused in background",
            "Simulation on","Simulation off","Simulated connection","Simulation disconnected","Choose your scooter.",
            BleController.NEARBY_NEEDED,BleController.BLUETOOTH_OFF,BleController.NO_PROFILE));
    /**
     * Connection dialog: a state row (icon and one word) and the last connection time. A line appears only for an
     * error; missing permission, Bluetooth or owner setup turn the main button into the action that fixes it.
     */
    private void showConnectionDetails(){
        BleController ble=scooterService==null?null:scooterService.ble;
        ScooterProfiles.Profile profile=scooterService==null?null:scooterService.profiles.active();
        boolean permission=hasBluetoothPermission();
        android.bluetooth.BluetoothManager manager=getSystemService(android.bluetooth.BluetoothManager.class);
        BluetoothAdapter adapter=manager==null?null:manager.getAdapter();
        boolean bluetoothOff=permission&&adapter!=null&&!adapter.isEnabled();
        boolean simulated=ble!=null&&ble.simulating();
        BleController.State state=ble==null?BleController.State.DISCONNECTED:ble.state();
        boolean ready=ble!=null&&ble.ready();
        boolean active=ble!=null&&(ble.connected()||ready||state==BleController.State.CONNECTING||state==BleController.State.AUTHENTICATING||state==BleController.State.SCANNING||state==BleController.State.WAITING);
        String word;int tone;
        if(!permission){word=T.mainConnectionNoPermission();tone=design.dim;}
        else if(ble==null){word=T.mainConnectionStarting();tone=design.muted;}
        else if(ready&&ble.scooterOffShown()&&ScooterOffWords.state()!=null){word=ScooterOffWords.state();tone=design.orange;}
        else if(ready){word=simulated?T.mainConnectionSimulated():T.bleStatusConnected();tone=design.ok;}
        else if(state==BleController.State.WAITING){word=T.mainConnectionRetrying();tone=design.orange;}
        else if(state==BleController.State.SCANNING){word=T.bleStatusSearching();tone=design.orange;}
        else if(state==BleController.State.AUTHENTICATING){word=T.bleStatusCheckingOwner();tone=design.orange;}
        else if(active){word=T.bleStatusConnecting();tone=design.orange;}
        else if(bluetoothOff){word=T.bleBluetoothOff();tone=design.dim;}
        else{word=T.bleStatusNotConnected();tone=design.dim;}
        String message=ble==null?"":ble.message();
        // Errors only, in their short form (a dropped change keeps its "change cancelled").
        String error=!active&&ble!=null&&!PLAIN_CONNECTION_STATES.contains(message)?message:null;
        if(state==BleController.State.WAITING&&ble!=null&&!PLAIN_CONNECTION_STATES.contains(message))error=message;
        LinearLayout body=column();body.setPadding(design.dp(24),design.dp(4),design.dp(24),design.dp(4));
        TextView stateValue=connectionRow(body,T.mainConnectionState(),word);
        // Switched off (its words shown above): no check mark, as for a scooter that isn't connected.
        View dot=design.icon(ready&&!(ble.scooterOff()&&ScooterOffWords.state()!=null)?"check":"bluetooth",16,tone);
        stateValue.setTextColor(ready?design.text:design.muted);
        ((LinearLayout)stateValue.getParent()).addView(dot,((LinearLayout)stateValue.getParent()).indexOfChild(stateValue),connectionIcon());
        // Switched off but answering: what to do (ScooterPowerState).
        String offDetail=ready&&ble.scooterOffShown()?ScooterOffWords.detail():null;
        if(offDetail!=null){TextView off=design.caption(offDetail);off.setPadding(0,design.dp(4),0,design.dp(6));body.addView(off);}
        if(profile!=null&&profile.lastConnected>0)connectionRow(body,T.mainConnectionLastConnected(),DisplayTime.dateTime(this,preferences,profile.lastConnected));
        if(error!=null){
            TextView line=design.text(ble.displayMessage(),14,false);line.setTextColor(design.danger);line.setPadding(0,design.dp(10),0,design.dp(2));body.addView(line);
            if(BleController.NOTHING_FOUND.equals(error)){
                // "Why?" opens the two likely causes instead of a sentence on every search.
                TextView why=connectionLink(T.mainConnectionWhy());TextView reasons=design.caption(T.mainConnectionWhyDetail());
                reasons.setVisibility(View.GONE);why.setOnClickListener(v->{reasons.setVisibility(View.VISIBLE);why.setVisibility(View.GONE);});
                body.addView(why);body.addView(reasons);
            }else if(BleController.OWNER_REJECTED.equals(error)){
                TextView check=connectionLink(T.mainConnectionCheckOwner());
                check.setOnClickListener(v->{if(controlDialog!=null)controlDialog.dismiss();openRoute(HubPages.SETTINGS_SCOOTERS,null);});body.addView(check);
            }
        }
        boolean noProfile=profile==null||!profile.configured();
        String primary=active?T.mainActionDisconnect():!permission?T.mainActionAllowNearby():bluetoothOff?T.mainConnectionTurnOnBluetooth():noProfile&&!simulated?T.mainConnectionAddScooter():T.mainActionConnect();
        controlDialog=new AlertDialog.Builder(dialogContext()).setCustomTitle(dialogTitle(T.mainConnectionTitle())).setView(body).setPositiveButton(T.commonClose(),null)
                .setNegativeButton(primary,(d,which)->{
                    String primaryAction=permission&&!bluetoothOff&&noProfile&&!simulated?ADD_SCOOTER:null;
                    if(active){if(ble!=null)ble.disconnect();redraw();}
                    else if(ADD_SCOOTER.equals(primaryAction))openRoute(HubPages.SETTINGS_SCOOTERS,null);
                    // Connect asks for Nearby devices or turns on Bluetooth first, then connects.
                    else connect();
                }).create();
        controlDialog.show();styleDialog(controlDialog,active?0:AlertDialog.BUTTON_NEGATIVE);
        connectionDetails=controlDialog;connectionDetailsOff=ready&&ble.scooterOffShown();
    }
    /** The open connection details and whether they showed the scooter off: they are built once, so the pulse rebuilds them when that changes. */
    private AlertDialog connectionDetails;private boolean connectionDetailsOff;
    private void refreshConnectionDetails(){
        if(connectionDetails==null)return;
        if(!connectionDetails.isShowing()||connectionDetails!=controlDialog){connectionDetails=null;return;}
        BleController ble=scooterService==null?null:scooterService.ble;
        boolean off=ble!=null&&ble.ready()&&ble.scooterOffShown();
        if(off==connectionDetailsOff)return;
        connectionDetails.dismiss();connectionDetails=null;showConnectionDetails();
    }
    /** A label/value row in the connection dialog; returns the value view. */
    private TextView connectionRow(LinearLayout parent,String label,String value){
        LinearLayout line=row();line.setGravity(Gravity.CENTER_VERTICAL);line.setMinimumHeight(design.dp(40));
        TextView name=design.text(label,14,false);name.setTextColor(design.muted);line.addView(name,new LinearLayout.LayoutParams(0,-2,1));
        TextView shown=design.text(value,14,true);shown.setGravity(Gravity.END);line.addView(shown,new LinearLayout.LayoutParams(-2,-2));
        line.setFocusable(true);line.setContentDescription(labelValue(label,value));
        parent.addView(line,new LinearLayout.LayoutParams(-1,-2));return shown;
    }
    private LinearLayout.LayoutParams connectionIcon(){LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(design.dp(16),design.dp(16));p.setMarginEnd(design.dp(8));return p;}
    private TextView connectionLink(String label){
        TextView link=design.text(label,14,true);link.setTextColor(design.accent);link.setMinHeight(design.dp(48));link.setGravity(Gravity.CENTER_VERTICAL);
        link.setClickable(true);link.setFocusable(true);link.setContentDescription(label);return link;
    }
    /** An animated span keeps the spinner next to its word, without adding a separate row. */
    private CharSequence connectingLabel(TextView owner){
        android.text.SpannableString text=new android.text.SpannableString("Connecting  \uFFFC");
        // English keeps the line above; U+FFFC, the spinner's place, cannot be catalog text (GlyphCoverageTest).
        if(!Fmt.legacy())text=new android.text.SpannableString(T.mainLockConnecting()+new String(new char[]{32,32,0xFFFC}));
        android.graphics.drawable.Drawable spinner=new android.graphics.drawable.Drawable(){
            private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
            @Override public void draw(Canvas canvas){
                paint.setColor(design.muted);paint.setStyle(Paint.Style.STROKE);paint.setStrokeWidth(design.dp(2));paint.setStrokeCap(Paint.Cap.ROUND);
                RectF arc=new RectF(getBounds());arc.inset(design.dp(2),design.dp(2));
                boolean motion=Ui.endlessMotionEnabled();
                canvas.drawArc(arc,motion?(SystemClock.uptimeMillis()%900)*.4f:0,250,false,paint);
                if(resumed&&owner.isShown()&&motion)owner.postInvalidateDelayed(32);
            }
            @Override public void setAlpha(int alpha){paint.setAlpha(alpha);}
            @Override public void setColorFilter(android.graphics.ColorFilter filter){paint.setColorFilter(filter);}
            @Override public int getOpacity(){return android.graphics.PixelFormat.TRANSLUCENT;}
        };
        int size=Math.round(owner.getTextSize());spinner.setBounds(0,0,size,size);
        text.setSpan(new android.text.style.ImageSpan(spinner,android.text.style.DynamicDrawableSpan.ALIGN_BASELINE),text.length()-1,text.length(),android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        return text;
    }
    private void renameScooter(){
        if(scooterService==null||scooterService.profiles.active()==null){toast(T.mainRenameFirst());return;}ScooterProfiles.Profile profile=scooterService.profiles.active();EditText input=new EditText(this);input.setSingleLine(true);input.setText(profile.name);input.setSelectAllOnFocus(true);input.setFilters(new android.text.InputFilter[]{new android.text.InputFilter.LengthFilter(48)});
        design.styleSearch(input);input.setCompoundDrawablesRelative(null,null,null,null);input.setBackground(design.shape(design.raised,14,design.outline));input.setContentDescription(T.mainRenameTitle());
        FrameLayout field=new FrameLayout(this);field.setPadding(design.dp(24),design.dp(8),design.dp(24),design.dp(4));field.addView(input,new FrameLayout.LayoutParams(-1,-2));
        AlertDialog dialog=new AlertDialog.Builder(dialogContext()).setCustomTitle(dialogTitle(T.mainRenameTitle())).setView(field).setNegativeButton(cancelLabel(),null).setPositiveButton(T.mainRenameSave(),null).create();controlDialog=dialog;dialog.show();styleDialog(dialog,AlertDialog.BUTTON_POSITIVE);dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v->{String name=input.getText().toString().trim();if(name.isEmpty()){input.setError(T.mainRenameEmpty());return;}profile.name=name;profile.nameDefault=false;scooterService.profiles.update(profile);dialog.dismiss();rebuild();});
    }
    /** Every page but Home: its back link, a tappable connection line and the page's title. The lock lives on Home. */
    private LinearLayout makeCompactHeader(){
        // A page other than Home starts with no lock registered; Security's page part registers its own after this.
        clearDashboardLock();
        LinearLayout header=column();header.setPadding(design.dp(expanded?24:18),design.dp(10),design.dp(expanded?24:18),design.dp(6));
        // Home is the root of every stack, so every other page has a back link to the page under it (Home for a subject).
        if(nav.size()>1)header.addView(backLink(nav.pages().get(nav.size()-2)),new LinearLayout.LayoutParams(-2,-2));
        connectionTitle=connectionLabel();connectionTitle.setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP,12.5f*design.textScale);
        addConnectionLine(header);
        addPageTitle(header);
        profileTitle=null;
        return header;
    }
    /**
     * The page header's connection line under its back link, by HubPages.headerConnectionLine: on one pane and in the wide
     * Home's page pane alike, shown only while the scooter is not connected and never on Settings (the contributor's
     * decision, 14 Nov, #383). connectionTitle must be the new line's label, sized and set in the header's style.
     */
    private void addConnectionLine(LinearLayout header){
        connectionTitle.setTypeface(design.regular());connectionTitle.setTag(TAG_PAGE_CONNECTION);
        // Shown only while the scooter is not connected, never on Settings (HubPages.headerConnectionLine). A rebuild of the
        // same page keeps what the line had (whether it showed, and the state it last showed); another page starts afresh.
        if(!selectedPage.equals(connectionLinePage)){connectionLinePage=selectedPage;connectionLineShown=false;connectionLineReady=null;}
        BleController headerBle=scooterService==null?null:scooterService.ble;
        // Until the service binds (a page rebuilt by an activity recreation, as a rotation makes) the line waits for the
        // rebuild the binding makes; without Nearby devices permission no bind comes and the line shows (pageConnectionLine).
        applyPageConnectionLine(headerBle!=null&&headerBle.ready(),false);
        header.addView(connectionTitle);
    }
    /** The page's title under its back link and connection line: Data keeps Live Stats' title with its live dot. */
    private void addPageTitle(LinearLayout header){
        liveStatsTitle=null;
        // Data's own page keeps Live Stats' title with its live dot; every other page shows its own title (HubText).
        if(HubPages.DATA.equals(selectedPage)){
            liveStatsTitle=new LiveStatsTitle(design);header.addView(liveStatsTitle);
        }else{
            TextView title=design.text(HubText.title(selectedPage),24,true);title.setPadding(0,design.dp(2),0,0);
            if(Build.VERSION.SDK_INT>=28)title.setAccessibilityHeading(true);header.addView(title);
        }
    }
    /**
     * A page's header in the wide Home's page pane: its back link, the connection line by one pane's rule (only while not
     * connected, never on Settings; connected, the scooter pane beside it already shows the state) and its title. A
     * subject's page goes back to the pane's list of subjects, so its link says "All" (TalkBack: "Back to All subjects");
     * a deeper page names its parent, as on one pane. The scooter pane's lock stays registered.
     */
    private LinearLayout makePaneHeader(){
        // In the page pane, the header keeps the pane's end room too, so it ends where the cards end.
        LinearLayout header=column();header.setPaddingRelative(0,design.dp(2),design.dp(PANE_END_DP),design.dp(6));
        String parent=nav.size()>1?nav.pages().get(nav.size()-2):HubPages.HOME;
        header.addView(HubPages.HOME.equals(parent)?backLink(HubText.all(),HubText.backTo(HubText.dockAll())):backLink(parent),new LinearLayout.LayoutParams(-2,-2));
        connectionTitle=connectionLabel();connectionTitle.setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP,12.5f*design.textScale);
        addConnectionLine(header);
        addPageTitle(header);
        profileTitle=null;
        return header;
    }
    /** The page header's connection line (validations find it by this tag). */
    static final String TAG_PAGE_CONNECTION="hub-page-connection";
    /** The page whose header the connection line belongs to; whether it has shown there; the connection it last showed. */
    private String connectionLinePage;private boolean connectionLineShown;private Boolean connectionLineReady;
    /**
     * The page header's connection line by HubPages.headerConnectionLine: shown while not connected, gone on a connected
     * page and on Settings. A connection made or lost while the page is in view fades the line out or in as the page under
     * the header glides up or down with it (Motion.revealAbove; the page's own banner, changed in the same refresh, moves
     * in step); a page built (opened, or rebuilt by a recreation) shows its line at once, and the "last seen" words
     * updating never move anything. A connection lost is announced by TalkBack.
     */
    private void applyPageConnectionLine(boolean ready,boolean announce){
        if(connectionTitle==null)return;
        // Unbound with Nearby devices granted, a bind is coming (ensureService); without it none ever does.
        int state=HubPages.pageConnectionLine(selectedPage,scooterService!=null,hasBluetoothPermission(),ready,connectionLineShown);
        boolean shown=state==HubPages.LINE_SHOWN;
        // Only an update of the page in view moves it: the build's own call (announce false) is at rest. A header Search keeps
        // hidden (HubSearch.headerHidden) moves nothing: the line changes there unseen, with no fade behind it and no glide.
        boolean glides=announce&&resumed&&!rebuilding&&riding==null&&pageContent!=null&&connectionTitle.isAttachedToWindow()&&!sheetShowing()&&headerRowsShown();
        Motion.revealAbove(glides?pageContent:null,connectionTitle,shown,pageFrame,scroll);
        if(shown)connectionLineShown=true;
        if(announce&&state==HubPages.LINE_SHOWN&&Boolean.TRUE.equals(connectionLineReady)&&!ready){
            CharSequence spoken=connectionTitle.getContentDescription();
            connectionTitle.announceForAccessibility(spoken!=null?spoken:connectionTitle.getText());
        }
        connectionLineReady=ready;
    }
    /** Whether the page header's own rows are on screen: not while Search keeps them hidden (HubSearch.headerHidden). */
    private boolean headerRowsShown(){return connectionTitle!=null&&connectionTitle.getParent() instanceof View&&((View)connectionTitle.getParent()).isShown();}
    /** A Hub page's back link: the page it returns to, with Back's arrow; TalkBack reads "Back to <page>". */
    private View backLink(String to){
        CharSequence name=HubText.title(to);
        return backLink(name,HubText.backTo(name));
    }
    /** A back link showing name, read as spoken. */
    private View backLink(CharSequence name,CharSequence spoken){
        LinearLayout backRow=row();backRow.setGravity(Gravity.CENTER_VERTICAL);backRow.setMinimumHeight(design.dp(48));
        backRow.addView(design.icon("back",16,design.accent),new LinearLayout.LayoutParams(design.dp(16),design.dp(16)));
        TextView backText=design.text(name,13.5f,false);backText.setTypeface(design.medium());backText.setTextColor(design.accent);backText.setPadding(design.dp(4),0,design.dp(10),0);backRow.addView(backText);
        backRow.setClickable(true);backRow.setFocusable(true);backRow.setContentDescription(spoken);backRow.setBackground(rowRipple());
        backRow.setTag("hub-back");backRow.setOnClickListener(v->navigateBack(true));
        return backRow;
    }
    /**
     * A page by id, legacy tab ids accepted (validations call it by reflection): since the tabs went (PR 11) it is open(page),
     * so every route uses Home's page stack. Home closes every page above it.
     */
    private void select(String page){open(page,null);}
    /** ScreenHost: opens a page above the current one; the same page scrolls to its top. */
    @Override public void open(String page){open(page,null);}
    @Override public String shownPage(){return selectedPage;}
    @Override public void open(String page,HubNav.Args args){
        String target=HubPages.canonical(page);
        if(target.equals(selectedPage)){
            // Already shown. With arguments (a ride to open, a row to bring on screen, a control to try) it shows again
            // with them: the wide Home's scooter pane stays beside its own open page, so Just back can be tapped again
            // over All rides (#394 early review, 7). Without, it scrolls to its top.
            if(args!=null){captureScroll();pageArgs=args;arrived(selectedPage);return;}
            pageArgs=null;if(scroll!=null)scroll.smoothScrollTo(0,0);return;
        }
        String from=selectedPage;
        captureScroll();leaving(from,target);
        // Search opened afresh (Home's button) starts empty; Back to it from a result keeps the query.
        if(HubPages.SEARCH.equals(target)){searchQuery="";scrollPositions.put(HubPages.SEARCH,0);}
        nav.open(target);pageArgs=args;
        arrived(from);
    }
    /** System Back past the screen's own Back: the page below in the stack. */
    private void goBack(){
        String from=selectedPage,target=nav.pages().get(nav.size()-2);
        captureScroll();leaving(from,target);
        nav.back();pageArgs=null;
        arrived(from);
    }
    /** Live Stats' return timer when a page change leaves or enters Data's pages. */
    private void leaving(String from,String to){
        boolean fromData=inData(from),toData=inData(to);
        if(fromData==toData)return;
        if(fromData)markStatsAway();
        if(toData){expireStatsSection(true);if(resumed)markStatsActive();}
    }
    /** The stack changed from page from: show its top, sliding in by depth (deeper from the end side, back from the start). */
    private void arrived(String from){
        String page=nav.current();selectedPage=page;preferences.edit().putString("last_page",page).apply();watchHome();
        if(!nav.pages().contains(HubPages.SERVICE_COMPATIBILITY))compatibilityRecovery=false;
        // The wide Clean Home changes only its page pane; the scooter pane never changes while browsing.
        if(rightPage!=null&&homeScreen!=null&&!rebuilding&&twoPaneHome())swapPagePane(HubNav.direction(from,page));
        else transitionRebuild(HubNav.direction(from,page));
    }
    /** Brief returns preserve the Live Stats section; a longer absence starts at Overview. */
    private void markStatsAway(){
        if(preferences.contains(STATS_AWAY_AT))return;
        preferences.edit().putLong(STATS_AWAY_AT,SystemClock.elapsedRealtime()).putInt(STATS_AWAY_BOOT,bootCount()).apply();
    }
    private void markStatsActive(){
        preferences.edit().remove(STATS_AWAY_AT).remove(STATS_AWAY_BOOT).apply();
    }
    private boolean expireStatsSection(boolean retainActive){return expireStatsSection(retainActive,SystemClock.elapsedRealtime());}
    private boolean expireStatsSection(boolean retainActive,long now){
        long away=preferences.getLong(STATS_AWAY_AT,-1);
        boolean expired=away<0?!retainActive:now<away||now-away>=STATS_RETENTION_MS
                ||preferences.getInt(STATS_AWAY_BOOT,-1)!=bootCount();
        if(!expired)return false;
        boolean changed=!"Overview".equals(preferences.getString("stats_section","Overview"));
        preferences.edit().putString("stats_section","Overview").remove(STATS_AWAY_AT).remove(STATS_AWAY_BOOT).apply();
        scrollPositions.put(HubPages.DATA,0);StatsScreen.clearSavedScroll();
        if(screen instanceof StatsScreen)((StatsScreen)screen).resetScroll();
        if(scroll!=null&&HubPages.DATA.equals(scrollPage))scroll.scrollTo(0,0);
        return changed;
    }
    /** Volt left the screen over a sub-page: the first time since it was last on screen starts the away clock (HubNav.awayExpired). */
    private void markAway(){
        if(preferences.contains(HUB_AWAY_AT))return;
        preferences.edit().putLong(HUB_AWAY_AT,SystemClock.elapsedRealtime()).putInt(HUB_AWAY_BOOT,bootCount()).apply();
    }
    /**
     * Back on screen: after a minute or more away, or a reboot, the open sub-pages close back to their subject (Home is
     * never forced; generalizes More's old one-minute submenu rule). The away clock stops either way. True when the stack changed.
     */
    /** A deliberate route (a fresh start, a notice's tap, the update check) beats an expired return: stop the away clock. */
    private void clearAway(){
        if(preferences.contains(HUB_AWAY_AT)||preferences.contains(HUB_AWAY_BOOT))preferences.edit().remove(HUB_AWAY_AT).remove(HUB_AWAY_BOOT).apply();
    }
    private boolean expireAway(){
        long away=preferences.getLong(HUB_AWAY_AT,-1);
        if(away<0)return false;
        boolean expired=HubNav.awayExpired(away,preferences.getInt(HUB_AWAY_BOOT,-1),SystemClock.elapsedRealtime(),bootCount());
        preferences.edit().remove(HUB_AWAY_AT).remove(HUB_AWAY_BOOT).apply();
        if(!expired||!nav.closeSubPages())return false;
        pageArgs=null;if(!nav.pages().contains(HubPages.SERVICE_COMPATIBILITY))compatibilityRecovery=false;
        selectedPage=nav.current();preferences.edit().putString("last_page",selectedPage).apply();watchHome();
        return true;
    }
    private int bootCount(){
        return android.provider.Settings.Global.getInt(getContentResolver(),android.provider.Settings.Global.BOOT_COUNT,-1);
    }
    /**
     * The lock bar's switch alone for riding mode (RidingScreen), registered like any Home lock so updates and the queue
     * reach it. There is no offline card to swap to, so no lockReady: a dropped link greys the switch and it keeps its place.
     * shown is the screen's own gate (its stopped controls showing) and still its complete stop: its taps are stopped-only,
     * unlock included, unlike Home's unlock recovery. A tap while the wheel still turns waits for still (pumpLockQueue).
     */
    @Override public View ridingLock(java.util.function.BooleanSupplier shown,java.util.function.BooleanSupplier still){
        compactLock=true;lockTitle=design.text(T.mainLockTitle(),15,true);
        lockControl=new LockControl();lockControl.compact=true;lockControl.stoppedGate=shown;lockControl.stillGate=still;
        return registerDashboardLock(lockControl);
    }
    /**
     * A Quick access shortcut's page (HubRoutes), and the scanner's and Review's routes: opened on Home's page stack like
     * every other route (PR 11), so Back returns to where the shortcut was used.
     */
    private void openRoute(String page,HubNav.Args args){open(page,args);}
    private void captureScroll(){
        if(scroll==null)return;scrollPositions.put(scrollPage,scroll.getScrollY());
        // Settings' scroll kept with its Nearby devices card on screen counts the card (settingsPage).
        // A card that already left in place (MoreScreen.nearbyCard) took its room with it: nothing to take off.
        if(HubPages.SETTINGS.equals(scrollPage))settingsNearbyHeight=settingsNearbyCard!=null&&settingsNearbyCard.isAttachedToWindow()&&settingsNearbyCard.getVisibility()==View.VISIBLE?settingsNearbyCard.getHeight():0;
    }
    private boolean horizontalHinge(){return fold!=null&&fold.isSeparating()&&fold.hinge.width()>fold.hinge.height()&&fold.hinge.top>0&&fold.hinge.width()>0;}
    private boolean verticalHinge(){return fold!=null&&fold.isSeparating()&&fold.hinge.height()>fold.hinge.width()&&fold.hinge.left>0&&fold.hinge.height()>0;}
    private LinearLayout column(){LinearLayout v=new LinearLayout(this);v.setOrientation(LinearLayout.VERTICAL);return v;}
    private LinearLayout row(){LinearLayout v=new LinearLayout(this);v.setOrientation(LinearLayout.HORIZONTAL);return v;}
    private void heading(LinearLayout parent,String title,String detail){TextView h=design.text(title,22,true);h.setPadding(0,design.dp(12),0,design.dp(6));parent.addView(h);if(detail!=null){TextView d=design.caption(detail);d.setPadding(0,0,0,design.dp(16));parent.addView(d);}}
    private void updateHeader(){
        // A find's outcome (FindNearby): found at a new address, or not this scooter. Shown once, while Volt is in front.
        if(resumed&&scooterService!=null){Msg found=scooterService.ble.takeFindNotice();if(found!=null)toast(found);}
        if(liveStatsTitle!=null)liveStatsTitle.setLive(scooterService!=null&&scooterService.ble.connected());
        BleController ble=scooterService==null?null:scooterService.ble;Boolean locked=ble==null?null:ble.locked();String pending=ble==null?null:ble.pending();boolean ready=ble!=null&&ble.ready(),home=selectedPage.equals(HubPages.HOME);Boolean shownLock=locked;if(shownLock==null&&scooterService!=null){Integer saved=scooterService.displayFeatures().get("lock");if(saved!=null)shownLock=saved!=0;}
        boolean connecting=ble!=null&&(ble.state()==BleController.State.CONNECTING||ble.state()==BleController.State.AUTHENTICATING
                ||ble.state()==BleController.State.SCANNING||ble.state()==BleController.State.WAITING||ble.connected())&&!ready;
        ScooterProfiles.Profile active=scooterService==null?null:scooterService.profiles.active();
        long last=active==null?0:active.lastConnected;
        // On two panes the page header's connection line shows beside Clean's status line: it takes Clean's "last seen",
        // the newer of the last connection and the newest reading (DashboardScreen.refreshHeader), so the two agree (#394
        // council review, second round). One pane keeps the last connection, as before.
        if(homeScreen!=null&&scooterService!=null&&!ready&&!connecting)for(TelemetryHistory.Reading r:scooterService.displayReadings().values())if(r!=null&&r.value!=null)last=Math.max(last,r.capturedWallMs);
        String scooterName=active==null?T.mainLockYourScooter():active.name;
        pumpLockQueue(ble,ready,shownLock,pending);
        if(active!=null)scooterName=active.shownName();
        // While simulating, the headers name the simulated model (display only; the profile's stored name is untouched).
        String simulatedName=ble==null?null:ble.simulationName();if(simulatedName!=null)scooterName=simulatedName;
        for(int lockIndex=dashboardLocks.isEmpty()?-1:0;lockIndex<dashboardLocks.size();lockIndex++){
        if(lockIndex>=0)loadLockViews(dashboardLocks.get(lockIndex));
        DashboardLockViews card=lockIndex>=0?dashboardLocks.get(lockIndex):null;
        // Connected, the lock heading and slider take the offline line's place: a change while Home is in front crossfades
        // them as the card's other parts glide (lockMotionRoot); a card built or rebuilt shows its state at rest.
        ViewGroup lockRoot=card!=null&&card.known?lockMotionRoot():null;
        if(card!=null&&scooterService!=null)card.known=true;
        if(lockTitle!=null){
            boolean editing=screen instanceof DashboardScreen&&((DashboardScreen)screen).isEditing();
            boolean showBar=ready;
            if(lockReady!=null)Motion.reveal(lockRoot,lockReady,showBar);
            if(lockOffline!=null&&Motion.reveal(lockRoot,lockOffline,!showBar)&&lockOffline.getParent() instanceof CompactLockRow)((CompactLockRow)lockOffline.getParent()).surface(lockRoot!=null);
            lockTitle.setText("lock".equals(pending)||lockQueue.waiting()?lockUpdatingWord():shownLock==null?T.mainLockTitle():shownLock?T.mainLockLocked():T.mainLockUnlocked());
            lockTitle.setTextColor(Boolean.FALSE.equals(shownLock)&&ready?design.danger:design.text);
            design.decorate(lockTitle,Boolean.FALSE.equals(shownLock)?"unlock":"lock");
            android.graphics.drawable.Drawable lockGlyph=lockTitle.getCompoundDrawablesRelative()[0];
            if(lockGlyph!=null){lockGlyph.setBounds(0,0,design.dp(20),design.dp(20));lockTitle.setCompoundDrawablesRelative(lockGlyph,null,null,null);lockTitle.setCompoundDrawablePadding(design.dp(8));}
            String unknown=compactLock?T.mainLockStateUnknown():T.mainLockStateUnverified();
            String known=shownLock==null?null:shownLock?"Locked":"Unlocked";
            String description=known==null?unknown:"Locked".equals(known)?T.mainLockLastKnownFullLocked():"Unlocked".equals(known)?T.mainLockLastKnownFullUnlocked():T.mainLockLastKnownFull(known.toLowerCase(java.util.Locale.ROOT));
            // Another write in flight (an automatic one right after connecting) no longer disables the switch: the tap waits for it.
            // Not ready, a state shown is the saved one: riding mode's switch, which stays on screen, says it's the last known.
            // A lock change waiting (LockWaitLook): the switch says Updating… in the confirmed state's colours until the readback.
            boolean lockWaiting=LockWaitLook.waiting(ready,lockQueue.waiting(),"lock".equals(pending));
            lockControl.setWaiting(lockWaiting);
            lockControl.update(shownLock,ready&&!editing&&lockOffered(ble,shownLock),ready?null:description);
            // The scooter hasn't confirmed the lock change: from the tap (a waiting or sent tap), else the write's own start
            // (an automatic one, or a tap from before a theme change rebuilt the activity). A spinner on the thumb after 1 s.
            lockControl.pending(lockWaiting,lockQueue.waiting()?lockQueue.requestedAt():ble==null?0:ble.pendingSinceMs());
            if(offlineTitle!=null){
                // The scooter name is already in the Home header; repeating it can fill
                // a narrow card and push Cancel out of view at larger system font sizes.
                offlineTitle.setText(connecting?(compactLock?T.bleStatusConnecting():T.mainLockConnecting()):known==null?unknown:known);
                offlineTitle.setTextColor(design.muted);
                // known is the state id; the title shows it as a word, in the same pass, so the id is never drawn.
                if(!connecting&&known!=null)offlineTitle.setText(shownLock?T.mainLockLocked():T.mainLockUnlocked());
                offlineTitle.setContentDescription(connecting?T.mainLockConnectingTo(scooterName,description):description);
                // The feature cache contains scooter readbacks, never a requested lock change.
                // Keep its stale label visible even during reconnect; it does not enable the switch.
                // A past connection alone cannot verify the lock; its age is already in the header.
                String detail=known==null?"":connecting?"Locked".equals(known)?T.mainLockLastKnownWordLocked():"Unlocked".equals(known)?T.mainLockLastKnownWordUnlocked():T.mainLockLastKnownWord(known.toLowerCase(java.util.Locale.ROOT)):T.mainLockLastKnown();
                offlineDetail.setText(detail);offlineDetail.setVisibility(detail.isEmpty()?View.GONE:View.VISIBLE);
            }
        }
        }
        if(!dashboardLocks.isEmpty())loadLockViews(dashboardLocks.get(0));
        if(connectionTitle!=null){
            // Switched off but answering (ScooterPowerState): Scooter off, not Connected.
            String offWord=ready&&ble.scooterOffShown()?ScooterOffWords.state():null;
            String state=ready?(offWord!=null?offWord:T.bleStatusConnected()):connecting?T.mainLockConnecting():T.bleStatusDisconnected();
            String shown=ready&&active!=null?T.mainStatusConnectedNamed(state,simulatedName!=null?simulatedName:active.shownName()):!ready&&!connecting&&last>0?T.mainStatusLastSeen(state,DisplayTime.recent(this,preferences,last,System.currentTimeMillis())):state;
            if(connecting)design.statusRungs(connectionTitle,connectingLabel(connectionTitle));else design.statusRungs(connectionTitle,connectionRungs(ready&&active!=null,!ready&&last>0,ready,state,shown,last));
            connectionTitle.setContentDescription(!ready&&!connecting&&last>0?T.mainStatusDescriptionLast(state,DisplayTime.dateTime(this,preferences,last)):T.mainStatusDescription(state));
            connectionTitle.setTextColor(design.muted);
            // A held release (BleController.releaseHeld): say why Volt isn't reconnecting, down to Disconnected when narrow.
            if(!ready&&!connecting&&active!=null&&ble!=null&&ble.releaseHeld(active.id)){
                design.statusRungs(connectionTitle,new String[]{T.bleReleaseHeld(),T.bleReleaseHeldShort(),T.bleStatusDisconnectedShort()});
                connectionTitle.setContentDescription(T.bleReleaseHeld());}
            applyPageConnectionLine(ready,true);
        }
        updateConnectionAction(ready,connecting);
        ScooterProfiles.Profile p=scooterService==null?null:scooterService.profiles.active();if(profileTitle!=null){profileTitle.setText(simulatedName!=null?simulatedName:p==null?T.mainYourScooter():p.name);profileTitle.setVisibility(home?View.VISIBLE:View.GONE);}
    }
    /**
     * The lock card (the one loaded in the lock fields) whose connection change may animate: Home's Widgets or Clean card,
     * laid out, with Volt in front and Home the page in view, not being edited, rebuilt or covered by one of the window's
     * own sheets (the dock's All sheet: the change under it is instant, as before). The card itself is the root: on
     * Widgets its tile is a grid cell the rider sized, and on Clean a fixed slot, so neither moves anything around it.
     * Null otherwise: the change is instant. On two panes (the wide Clean Home) the card is the scooter pane's, in view
     * beside whatever page the page pane shows, so it animates there too.
     */
    private ViewGroup lockMotionRoot(){
        boolean pane=homeScreen!=null;
        if(!resumed||rebuilding||destroyed||riding!=null||!pane&&!HubPages.HOME.equals(selectedPage)||lockReady==null||lockOffline==null||sheetShowing())return null;
        if(!pane&&!(screen instanceof DashboardScreen||screen instanceof CleanHomeScreen))return null;
        if(screen instanceof DashboardScreen&&((DashboardScreen)screen).isEditing())return null;
        android.view.ViewParent parent=lockReady.getParent();
        if(!(parent instanceof ViewGroup)||lockOffline.getParent()!=parent)return null;
        ViewGroup card=(ViewGroup)parent;
        return card.isAttachedToWindow()&&card.isLaidOut()&&card.isShown()?card:null;
    }
    /**
     * Sends a waiting lock tap once the scooter takes writes, or puts the switch back with the reason. The gate is the
     * same one every write passes; WAIT covers only the short post-connect holds, so riding is still refused, never queued.
     */
    private void pumpLockQueue(BleController ble,boolean ready,Boolean shownLock,String pending){
        if(!lockQueue.waiting())return;
        // Before the gate below: it lets an unlock through while moving, for Home's recovery, which riding mode doesn't offer.
        if(ready&&ble!=null&&lockQueue.stoppedGateClosed(lockStoppedGate!=null&&lockStoppedGate.getAsBoolean(),movingReason())==LockTapQueue.Action.REVERT){Haptics.reject(lockControl);toast(lockQueue.takeFailureMessage());return;}
        // A riding-mode tap waits for a complete stop, up to LockTapQueue.HOLD_MS from the tap; the gates below still judge it then.
        if(ready&&ble!=null){LockTapQueue.Action still=lockQueue.untilStill(SystemClock.elapsedRealtime(),lockStillGate!=null&&lockStillGate.getAsBoolean(),movingReason());
            if(still==LockTapQueue.Action.HOLD)return;
            if(still==LockTapQueue.Action.REVERT){Haptics.reject(lockControl);toast(lockQueue.takeFailureMessage());return;}}
        LockTapQueue.Gate gate=LockTapQueue.Gate.WAIT;
        if(ble!=null){CapabilityResolver.Decision d=ble.decisionOnceIdle("lock",Boolean.TRUE.equals(lockQueue.target())?1:0);
            boolean otherWrite=pending!=null&&!"lock".equals(pending);gate=LockTapQueue.gate(d.available(),d.reason,d.switchedOff,otherWrite);
            // Behind another write the BLE gate would only say "busy"; give the real refusal now instead of holding the tap.
            if(gate==LockTapQueue.Gate.REFUSE&&otherWrite&&lockQueue.reject(d.reasonMessage())==LockTapQueue.Action.REVERT){Haptics.reject(lockControl);toast(lockQueue.takeFailureMessage());return;}}
        LockTapQueue.Action action=lockQueue.step(SystemClock.elapsedRealtime(),ready&&ble!=null,shownLock,"lock".equals(pending),gate);
        if(action==LockTapQueue.Action.SEND){
            boolean target=Boolean.TRUE.equals(lockQueue.target());
            // Marked first: a refused send redraws the header from inside set(), which must neither send again nor call it unconfirmed.
            lockQueue.sending(true);
            long tapped=lockQueue.requestedAt();
            lockQueue.sent();if(!ble.set("lock",target?1:0)){lockQueue.refused();Haptics.reject(lockControl);}
            // The tap's time rides on the write, so a switch rebuilt mid-wait (a recreated activity) keeps its second.
            else ble.pendingSince("lock",tapped);
            // A riding-mode tap stays held to the complete stop until its frame goes out: a read in flight can leave it queued past this point.
            if(lockQueue.stoppedOnly())ble.holdUnsent("lock",lockStillGate,this::stoppedLockCancelled);
            lockQueue.sending(false);
            if(!lockQueue.waiting())toast(ble.displayMessage());
        }else if(action==LockTapQueue.Action.REVERT){Haptics.reject(lockControl);toast(lockQueue.takeFailureMessage());}
    }
    /** A stopped-only tap whose frame hadn't left the phone when the scooter started moving: nothing went out. */
    private void stoppedLockCancelled(){lockQueue.refused();Haptics.reject(lockControl);toast(movingReason());}
    /** Why a stopped-only tap went back: locking's own refusal, the one unlocking is excused from. */
    private static CharSequence movingReason(){return CapabilityResolver.message(CapabilityResolver.Reason.MOVING);}
    /**
     * Whether the lock switch can be used in the shown direction on this model. Riding, a missing
     * motion report or a warning keep it tappable so the tap says why; the gate still refuses.
     */
    private static boolean lockOffered(BleController ble,Boolean shownLock){
        if(ble==null)return false;CapabilityResolver.Decision d=ble.decision("lock",shownLock==null||!shownLock?1:0);
        return d.available()||d.blockedByRide()||d.reason==CapabilityResolver.Reason.BUSY||d.reason==CapabilityResolver.Reason.STATUS_STALE;
    }
    /** Ids the text below sits beside: keys and tags, never shown. */
    private static final String KEY_CLOCK_SYNC="clock_sync",KEY_DISPLAY_UNITS="display_units",KEY_LOCK_EXPIRY="lock_expiry",PREF_UNITS="units",UNIT_KM="km",
            GROUP_LIGHTS="Lights",SECTION_SETTINGS="Settings",SECTION_COMPATIBILITY="Compatibility",TAG_IDENTIFY="scooter-identify-model",PAGE_HOME="home",NO_TEXT="",TAG_DIAGNOSTICS_NOTE="diagnostics-note";
    /** What a connection action does, never its shown text: its icon follows this. */
    private static final String LINK_CANCEL="Cancel",LINK_DISCONNECT="Disconnect",ADD_SCOOTER="Add scooter",WATCHING="Watching";
    private final java.util.WeakHashMap<TextView,String> linkActions=new java.util.WeakHashMap<>();
    /** The one name a charge schedule operation's wait goes by on every control that shows it (PendingControl.announce). */
    static final String SCHEDULE_WAIT="charge_schedule";
    /** Updates the action presentation without changing the Bluetooth transport. */
    private void updateConnectionAction(boolean ready,boolean connecting){
        BleController ble=scooterService==null?null:scooterService.ble;
        for(int lockIndex=dashboardLocks.isEmpty()?-1:0;lockIndex<dashboardLocks.size();lockIndex++){
        if(lockIndex>=0)loadLockViews(dashboardLocks.get(lockIndex));
        if(connectionAction!=null){
            boolean busy=ble!=null&&(ble.connected()||connecting||ready);
            // In the same motion as the card's own change (updateHeader, just before): Connect goes with the offline line.
            DashboardLockViews card=lockIndex>=0?dashboardLocks.get(lockIndex):null;
            Motion.reveal(card!=null&&card.known?lockMotionRoot():null,connectionAction,!ready||showDashboardDisconnect);
            boolean allow=!ready&&!busy&&!hasBluetoothPermission();
            String action=ready?T.mainActionDisconnect():busy?T.commonCancel():allow?T.mainActionAllowNearby():T.mainActionConnect();
            connectionAction.setContentDescription(ready?T.mainActionDisconnectDescription():busy?T.mainActionCancelDescription():allow?T.mainActionAllowNearby():T.mainActionConnectDescription());
            // Only restyle on a real state change, not on every incoming BLE packet.
            if(!action.contentEquals(connectionAction.getText())){
                linkActions.put(connectionAction,ready?LINK_DISCONNECT:busy?LINK_CANCEL:null);
                connectionAction.setText(action);
                connectionAction.setTextColor(busy?design.text:design.onAccent);
                android.graphics.drawable.Drawable fill=new android.graphics.drawable.RippleDrawable(
                        ColorStateList.valueOf(Ui.withAlpha(busy?design.accent:android.graphics.Color.WHITE,35)),
                        design.shape(busy?design.raised:design.accent,14,busy?design.outline:0),null);
                setConnectionActionBackground(fill);
            }
            final BleController bleRef=ble;
            connectionAction.setOnClickListener(v->{if(busy){if(bleRef!=null)bleRef.disconnect();redraw();}else connect();});
            connectionAction.setEnabled(!(screen instanceof DashboardScreen&&((DashboardScreen)screen).isEditing()));
        }
        }
        if(!dashboardLocks.isEmpty())loadLockViews(dashboardLocks.get(0));
    }
    /** Updating…: Home's lock title, and every lock switch's word and TalkBack state while a lock change waits (LockWaitLook). */
    private static String lockUpdatingWord(){return T.mainLockUpdating();}
    private final class LockControl extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
        private final android.text.TextPaint words=new android.text.TextPaint(Paint.ANTI_ALIAS_FLAG);
        private final Paint.FontMetrics wordMetrics=new Paint.FontMetrics();
        private final RectF track=new RectF();
        private Boolean value;
        private boolean available,dragging,dragSide;
        /** A touch that began while the switch was still arriving on Home's card (Motion.arriving): aimed at what it replaced, it does nothing. */
        private boolean ignoring;
        /** Lock bar: draw only the state word, vertically centred inside the switch. */
        boolean compact;
        /** Riding mode's stopped gate (its controls showing) and complete stop; null on Home, where unlock stays available as recovery. */
        java.util.function.BooleanSupplier stoppedGate,stillGate;
        /** When the rider last asked for a lock change; the scooter's confirmation then gets a haptic. */
        private long requestedAt;
        private float downX,downY,previewX,position;
        private android.animation.ValueAnimator motion;
        /** Recent thumb positions for a short speed trail; visual only, never the lock value. */
        private final LockSliderTrail trail=new LockSliderTrail();
        /** A lock change the scooter hasn't confirmed: a spinner on the thumb after 1 s, until it settles (PendingControl). */
        private final PendingControl waitLook=new PendingControl();private boolean spinning;
        /** One look at the lock change in flight (updateHeader, after update): waiting, and since when (elapsed ms). */
        void pending(boolean waiting,long since){
            boolean spin=pendingLook(waitLook,"lock",waiting,since,this);
            if(spin!=spinning){spinning=spin;invalidate();}
        }
        LockControl(){super(MainActivity.this);setMinimumWidth(design.dp(48));setMinimumHeight(design.dp(48));setClickable(true);setFocusable(true);setContentDescription(T.mainLockSwitch());setOnClickListener(v->apply(!Boolean.TRUE.equals(shown())));}
        /** The side drawn: a waiting tap's side until the scooter's readback settles it. Accessibility keeps the confirmed state. */
        private Boolean shown(){return lockQueue.shown(value);}
        private Boolean drawn;
        private void apply(boolean target){
            if(!available||value==null||scooterService==null)return;
            if(stoppedGate!=null&&!stoppedGate.getAsBoolean()){Haptics.reject(this);toast(movingReason());return;} // A tap that lands as the controls hide.
            if(lockQueue.request(value,target,SystemClock.elapsedRealtime(),stoppedGate!=null)){lockStoppedGate=stoppedGate;lockStillGate=stillGate;requestedAt=SystemClock.elapsedRealtime();redraw();
                // A riding-mode tap still waiting for a stop when its hold ends goes back then, readings or not.
                if(stoppedGate!=null)MainActivity.this.handler.postDelayed(()->{if(!destroyed)redraw();},LockTapQueue.HOLD_MS+100);}
        }
        /** A lock change waiting (LockWaitLook.waiting): Updating… in the confirmed state's colours, the knob on the asked side. */
        private boolean waiting;
        /** Whether a lock change waits for the scooter (LockWaitLook.waiting); set just before update, which draws and says it. */
        void setWaiting(boolean waiting){this.waiting=waiting;}
        /** @param lastKnown the words for a saved, unconfirmed state (no live link), or null while the state is live */
        void update(Boolean locked,boolean enabled,String lastKnown){
            boolean changed=value==null?locked!=null:!value.equals(locked);
            boolean hadState=value!=null;
            if(changed&&hadState&&locked!=null&&requestedAt>0&&SystemClock.elapsedRealtime()-requestedAt<15000){requestedAt=0;Haptics.confirm(this);}
            value=locked;available=enabled;setEnabled(enabled);if(!enabled)trail.clear();
            if(!enabled&&dragging){dragging=false;setPressed(false);releaseParent();settle(hadState&&locked!=null);}
            else if((changed||!java.util.Objects.equals(drawn,shown()))&&!dragging)settle(hadState&&locked!=null);
            drawn=shown();
            // A saved state isn't offered as a double-tap: the switch says it's the last known one, and unavailable.
            boolean saved=locked!=null&&lastKnown!=null;
            // While a tap waits, the hint says what a double-tap does then (LockWaitLook.hint): it takes an unsent tap back,
            // and does nothing once the tap has gone out. A disabled switch (Widgets edit mode) never offers the cancel.
            LockWaitLook.Hint hint=LockWaitLook.hint(locked,enabled,waiting,lockQueue.target(),lockQueue.isSent());
            setContentDescription(locked==null?T.mainLockSwitchUnavailable():saved?lastKnown:hint==LockWaitLook.Hint.CANCEL
                    ?(locked?T.mainLockSwitchLockedCancel():T.mainLockSwitchUnlockedCancel())
                    :hint==LockWaitLook.Hint.SENT?(locked?T.mainLockSwitchLockedSent():T.mainLockSwitchUnlockedSent())
                    :locked?T.mainLockSwitchLocked():T.mainLockSwitchUnlocked());
            // While a change waits TalkBack keeps the confirmed state above and hears Updating… as the state (LockWaitLook.spoken).
            if(Build.VERSION.SDK_INT>=30){LockWaitLook.Spoken spoken=LockWaitLook.spoken(locked,saved,waiting);
                setStateDescription(spoken==LockWaitLook.Spoken.UNAVAILABLE?T.mainLockUnavailable():spoken==LockWaitLook.Spoken.UPDATING?lockUpdatingWord():spoken==LockWaitLook.Spoken.LOCKED?T.mainLockLocked():T.mainLockUnlocked());}
            invalidate();
        }
        private void cancelMotion(){if(motion!=null){motion.cancel();motion=null;}}
        private void releaseParent(){if(getParent()!=null)getParent().requestDisallowInterceptTouchEvent(false);}
        /** Position is visual only. Value/accessibility always reflect the last confirmed report. */
        private void settle(boolean animate){
            cancelMotion();
            final float target=Boolean.TRUE.equals(shown())?1:0;
            if(!animate||!resumed||!isAttachedToWindow()||!isShown()||!Ui.motionEnabled()||Math.abs(target-position)<.001f){position=target;trail.clear();invalidate();return;}
            motion=android.animation.ValueAnimator.ofFloat(position,target);
            motion.setDuration(180);motion.setInterpolator(new android.view.animation.PathInterpolator(.2f,0,0,1));
            motion.addUpdateListener(animation->move((Float)animation.getAnimatedValue()));
            motion.start();
        }
        /** Moves the drawn thumb only; the trail samples it while motion is allowed. */
        private void move(float next){position=next;if(available&&Ui.motionEnabled())trail.record(next,SystemClock.uptimeMillis());else trail.clear();invalidate();}
        void stopMotion(){cancelMotion();dragging=false;setPressed(false);releaseParent();position=Boolean.TRUE.equals(shown())?1:0;trail.clear();invalidate();}
        @Override protected void onDetachedFromWindow(){stopMotion();super.onDetachedFromWindow();}
        @Override protected void onWindowVisibilityChanged(int visibility){super.onWindowVisibilityChanged(visibility);if(visibility!=VISIBLE)stopMotion();}
        @Override public CharSequence getAccessibilityClassName(){return Switch.class.getName();}
        @Override public void onInitializeAccessibilityNodeInfo(AccessibilityNodeInfo info){super.onInitializeAccessibilityNodeInfo(info);info.setCheckable(value!=null);info.setChecked(Boolean.TRUE.equals(value));info.setEnabled(available);}
        @Override public boolean onTouchEvent(MotionEvent event){
            if(!available)return false;
            // Arriving, or moved by a motion it sits in (Security's page gliding as its line goes): a touch that starts then does nothing until it lifts.
            if(event.getAction()==MotionEvent.ACTION_DOWN)ignoring=Motion.changing(this);
            if(ignoring){if(event.getAction()==MotionEvent.ACTION_UP||event.getAction()==MotionEvent.ACTION_CANCEL)ignoring=false;return true;}
            if(event.getAction()==MotionEvent.ACTION_DOWN){cancelMotion();downX=event.getX();downY=event.getY();previewX=downX;dragging=false;dragSide=downX>getWidth()/2f;setPressed(true);return true;}
            if(event.getAction()==MotionEvent.ACTION_MOVE){float delta=event.getX()-downX;if(Math.abs(delta)>ViewConfiguration.get(MainActivity.this).getScaledTouchSlop()&&Math.abs(delta)>Math.abs(event.getY()-downY)){dragging=true;if(getParent()!=null)getParent().requestDisallowInterceptTouchEvent(true);}if(dragging){boolean side=event.getX()>getWidth()/2f;if(side!=dragSide)Haptics.tick(this);dragSide=side;previewX=event.getX();move(sliderGeometry().positionFor(previewX));}return true;}
            if(event.getAction()==MotionEvent.ACTION_UP){boolean dragged=dragging;boolean target=previewX>getWidth()/2f;dragging=false;setPressed(false);releaseParent();if(dragged)apply(target);else performClick();settle(true);return true;}
            if(event.getAction()==MotionEvent.ACTION_CANCEL){dragging=false;setPressed(false);releaseParent();settle(true);return true;}return true;
        }
        private LockSliderGeometry sliderGeometry(){
            return new LockSliderGeometry(getWidth(),getHeight(),design.dp(58),design.dp(5));
        }
        /** The icons a switch too narrow for any word shows: the action's, or a cross while the lock is unavailable. */
        private static final String LOCK_ICON="lock",UNLOCK_ICON="unlock",UNAVAILABLE_ICON="close";
        /** The words the switch can draw, full first: the lock bar's state, else what sliding does (or Unavailable). */
        private String[] lockRungs(Boolean value,boolean locked){
            if(compact&&value!=null)return locked?new String[]{T.mainLockLocked(),T.mainLockLockedShort()}:new String[]{T.mainLockUnlocked(),T.mainLockUnlockedShort()};
            if(value==null)return new String[]{T.mainLockUnavailable(),T.mainLockUnavailableShort()};
            return locked?new String[]{T.mainLockActionUnlock(),T.mainLockActionUnlockShort()}:new String[]{T.mainLockActionLock(),T.mainLockActionLockShort()};
        }
        /** The word lane onDraw gives the text: the width less the far padding, the thumb and the arrow's lane (or a gap). */
        private float lockRoom(boolean arrow,float w,LockSliderGeometry geometry){return Math.max(0,w-design.dp(18)-geometry.diameter-(arrow?design.dp(18):design.dp(4)));}
        /** The first rung that fits room at the switch's word size, or -1 (TileRung.first). */
        private int lockRung(String[] rungs,float room){
            float[] widths=new float[rungs.length];
            for(int i=0;i<rungs.length;i++)widths[i]=words.measureText(rungs[i]);
            return TileRung.first(widths,room);
        }
        /** The shorter rung that fits the lane, else the icon alone. */
        private void drawLockWord(Canvas canvas,String[] rungs,String icon,float left,float right,float h){
            int rung=lockRung(rungs,right-left);
            if(rung>=0){canvas.drawText(rungs[rung],(left+right)/2,h/2-(wordMetrics.ascent+wordMetrics.descent)/2,words);return;}
            drawLockIcon(canvas,icon,words.getColor(),left,right,h);
        }
        /** The worst case: the icon alone, centred in the lane, at the arrow's alpha. */
        private void drawLockIcon(Canvas canvas,String icon,int color,float left,float right,float h){
            float size=Math.min(design.dp(16),h*.6f);
            design.drawIcon(canvas,icon,Ui.withAlpha(color,words.getAlpha()),(left+right)/2,h/2,size);
        }
        /** The state word alone, centred on the bar's height; false when it cannot fit the lane. */
        private boolean drawState(Canvas canvas,String state,int color,float left,float right,float h){
            int alpha=words.getAlpha();
            android.text.TextPaint head=new android.text.TextPaint(words);
            head.setTypeface(design.semibold());head.setTextSize(design.sp(15));
            if(head.measureText(state)>right-left)head.setTextSize(design.sp(13));
            Paint.FontMetrics metrics=head.getFontMetrics();
            if(metrics.descent-metrics.ascent>h||head.measureText(state)>right-left)return false;
            head.setColor(color);head.setAlpha(alpha);
            canvas.drawText(state,(left+right)/2,h/2-(metrics.ascent+metrics.descent)/2,head);
            return true;
        }
        /** Locked: a white knob on the right (the text colour on the light theme). Unlocked: red knob on the left. Tap anywhere or slide to change. */
        @Override protected void onDraw(Canvas canvas){
            super.onDraw(canvas);float x=0,y=0,w=getWidth(),h=getHeight();if(w<=0||h<=0)return;Boolean value=shown();
            boolean locked=Boolean.TRUE.equals(value);
            // The colours (track, stroke, thumb, padlock, words): the knob's side, or while a change waits the state the
            // scooter last confirmed (LockWaitLook), so a waiting tap never looks like the state it asked for.
            Boolean look=LockWaitLook.colours(this.value,value,waiting);
            boolean looksLocked=Boolean.TRUE.equals(look),looksUnlocked=Boolean.FALSE.equals(look);
            // Lock bar: the slider is the card, so it reaches the cell edges with the cards' 20 dp corners.
            float edge=compact?design.dp(1)/2f:design.dp(1);
            track.set(x+edge,y+edge,x+w-edge,y+h-edge);float r=compact?Math.min(design.dp(20),track.height()/2):track.height()/2;
            paint.setShader(null);paint.setStyle(Paint.Style.FILL);
            if(compact){paint.setColor(design.surface);canvas.drawRoundRect(track,r,r,paint);}
            if(looksUnlocked&&available){paint.setShader(new android.graphics.LinearGradient(track.left,0,track.right,0,Ui.withAlpha(design.accent,82),Ui.withAlpha(design.accent,20),android.graphics.Shader.TileMode.CLAMP));}
            else paint.setColor(compact?design.surface:design.dark?design.bg:design.raised);
            canvas.drawRoundRect(track,r,r,paint);paint.setShader(null);
            paint.setStyle(Paint.Style.STROKE);paint.setStrokeWidth(design.dp(1));paint.setColor(looksUnlocked&&available?Ui.withAlpha(design.accent,110):design.raised);canvas.drawRoundRect(track,r,r,paint);paint.setStyle(Paint.Style.FILL);
            // A tall card is still a horizontal switch. Keep the thumb and its travel
            // independent of card height, and share that geometry with touch tracking.
            LockSliderGeometry geometry=sliderGeometry();
            float knob=geometry.radius;
            float cx=geometry.centerFor(position);
            int thumb=LockThumbInk.thumb(available,looksLocked,design.dark,design.dim,design.accent,design.text,android.graphics.Color.WHITE);
            // Speed trail: a few faint, shrinking discs back to where the thumb was a moment ago,
            // inside the track and under the crisp thumb. It empties within ~60 ms of stopping.
            if(!trail.isEmpty()&&available&&Ui.motionEnabled()){
                float lag=cx-geometry.centerFor(trail.tail(SystemClock.uptimeMillis(),position));
                lag=Math.max(-geometry.diameter*1.5f,Math.min(geometry.diameter*1.5f,lag));
                if(Math.abs(lag)>.5f){
                    float strength=Math.min(1,Math.abs(lag)/Math.max(1,geometry.diameter));
                    int save=canvas.save();canvas.clipRect(track);
                    // Discs at most ~a third of a radius apart, so a fast thumb blurs instead of stacking visible coins.
                    int steps=Math.max(5,Math.min(12,(int)Math.ceil(Math.abs(lag)/Math.max(1,knob*.35f))));
                    for(int i=steps;i>=1;i--){float f=i/(steps+1f);paint.setColor(Ui.withAlpha(thumb,Math.round(56*strength*(1-f)*5f/steps)));canvas.drawCircle(cx-lag*f,h/2,knob*(1-.15f*f),paint);}
                    canvas.restoreToCount(save);
                    postInvalidateOnAnimation();
                }
            }else if(!trail.isEmpty()&&!Ui.motionEnabled())trail.clear();
            paint.setColor(thumb);canvas.drawCircle(cx,h/2,knob,paint);
            // Locked on the light theme: the text colour's thumb with a white padlock, as the dark theme's white one with a dark padlock.
            int glyph=LockThumbInk.glyph(available,looksLocked,design.dark,design.surface,design.bg,design.onAccent);
            // Waiting over a second for the scooter to confirm: the thumb turns a spinner where its padlock was.
            if(spinning&&waitLook.showing(SystemClock.elapsedRealtime())){
                // In the padlock's colour, which stands out from the thumb on both themes (LockThumbInk).
                int ink=glyph;
                float ring=knob*.5f;RectF spot=new RectF(cx-ring,h/2-ring,cx+ring,h/2+ring);
                if(PendingSpinner.draw(canvas,spot,paint,design.dp(2.5f),ink,Ui.withAlpha(ink,60))&&resumed&&isShown())postInvalidateOnAnimation();
                paint.setStyle(Paint.Style.FILL);
            }else design.drawIcon(canvas,looksLocked?"lock":"unlock",glyph,cx,h/2,knob*0.95f);
            // The accessibility label keeps the full tap-or-slide action; the arrow shows the slide direction.
            String label=value==null?T.mainLockUnavailable():locked?T.mainLockActionUnlock():T.mainLockActionLock();
            words.setTypeface(design.semibold());
            words.setTextSize(design.sp(13));words.setColor(!available?design.dim:looksUnlocked?LockThumbInk.unlockedWord(design.dark,design.accentText):design.muted);
            // Let the knob pass through the label's space without obscuring its words.
            words.setAlpha(Math.round(255*Math.max(0,1-4*Math.abs(position-(locked?1:0)))));
            boolean arrow=available&&value!=null&&!dragging;
            // The narrow-label ladder: the word, its short rung, then the icon alone, never a blank lane and never a
            // smaller word. The arrow is decorative, so it goes before the word does.
            // The lock bar's word: Updating… while a change waits, else the confirmed state's (LockWaitLook.compactWord).
            LockWaitLook.Word state=LockWaitLook.compactWord(this.value,waiting);
            String[] rungs=compact&&state==LockWaitLook.Word.UPDATING?new String[]{lockUpdatingWord()}:lockRungs(value,locked);
            if(arrow&&lockRung(rungs,lockRoom(true,w,geometry))<0)arrow=false;
            float lane=arrow?design.dp(18):design.dp(4);
            float textLeft=locked||value==null?x+design.dp(18):x+geometry.diameter+lane,textRight=locked||value==null?x+w-geometry.diameter-lane:x+w-design.dp(18);
            float textWidth=Math.max(0,textRight-textLeft);
            if(arrow){
                // Points the way the knob slides: left to unlock, right to lock.
                float size=design.dp(12),ax=locked?cx-knob-design.dp(10):cx+knob+design.dp(10);
                design.drawIcon(canvas,locked?"back":"chevron",Ui.withAlpha(words.getColor(),words.getAlpha()),ax,h/2,size);
            }
            // The switch remains a full-height touch target even in a very narrow card.
            // Its accessibility label always keeps the full tap/slide action text.
            String fitted=words.measureText(label)<=textWidth?label:"";
            words.setTextAlign(Paint.Align.CENTER);words.getFontMetrics(wordMetrics);
            if(compact&&state!=LockWaitLook.Word.NONE){
                int ink=!available?design.dim:looksUnlocked?LockThumbInk.unlockedWord(design.dark,design.accentText):design.text;
                // Each rung at 15 sp, then 13; none fits: the confirmed state's padlock (Updating… has no short rung).
                for(String rung:rungs)if(drawState(canvas,rung,ink,textLeft,textRight,h))return;
                drawLockIcon(canvas,looksLocked?LOCK_ICON:UNLOCK_ICON,ink,textLeft,textRight,h);return;}
            if(!fitted.isEmpty())canvas.drawText(fitted,(textLeft+textRight)/2,h/2-(wordMetrics.ascent+wordMetrics.descent)/2,words);
            else drawLockWord(canvas,rungs,value==null?UNAVAILABLE_ICON:locked?UNLOCK_ICON:LOCK_ICON,textLeft,textRight,h);
        }
    }
    @Override public void connect(){
        if (scooterService != null && scooterService.simulating()) {
            scooterService.ble.connectLast(); redraw(); return;
        }
        if(!resumed){pendingConnect=true;return;}
        if(!hasBluetoothPermission()){pendingConnect=true;requestBluetooth();return;}
        android.bluetooth.BluetoothManager manager=getSystemService(android.bluetooth.BluetoothManager.class);BluetoothAdapter adapter=manager==null?null:manager.getAdapter();
        if(adapter==null){toast(T.mainScanNoBluetooth());return;}if(!adapter.isEnabled()){pendingConnect=true;startActivityForResult(new Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE),ENABLE_BLUETOOTH);return;}
        if(scooterService==null){pendingConnect=true;ensureService();return;}
        ScooterProfiles.Profile profile=scooterService.profiles.active();
        // No scooter: My scooters has Add scooter. A scooter not yet set up: Settings, whose checklist imports the owner setup.
        if(profile==null){open(HubPages.SETTINGS_SCOOTERS);return;}
        if(!profile.configured()){open(HubPages.SETTINGS);return;}
        // A release that went out unconfirmed: ask again instead of connecting, since connecting claims the scooter back.
        if(scooterService.ble.releaseHeld(profile.id)){showReleaseHold(profile.id);return;}
        BleController.State state=scooterService.ble.state();if(state==BleController.State.CONNECTING||state==BleController.State.AUTHENTICATING||scooterService.ble.ready())return;
        scooterService.ble.connectLast();if(profile.mac.isEmpty())showScanner(false);redraw();
    }
    /** The held release's sheet, at most one: the one shown, or null. */
    private AlertDialog releaseHoldSheet;
    /** "Write down your owner key" that setup left to Home when its profile loaded late (OnboardingScreen.owedKeyPrompt). */
    private OnboardingScreen.KeyPrompt owedKeyPrompt;
    private void maybeShowOwedKeyPrompt(){
        if(owedKeyPrompt!=null&&owedKeyPrompt.dialog.isShowing()){owedKeyPrompt.update.run();return;}
        if(destroyed||scooterService==null||!resumed||onboarding!=null||riding!=null||ridingRestore)return;
        OnboardingScreen.KeyPrompt prompt=OnboardingScreen.owedKeyPrompt(this);if(prompt==null)return;
        owedKeyPrompt=prompt;shownDialogs.add(prompt.dialog);
        // As setup's own popup (OnboardingScreen.show).
        if(prompt.dialog.getWindow()!=null)prompt.dialog.getWindow().setBackgroundDrawable(design.shape(design.surface,22,design.outline));
        Motion.present(prompt.dialog,Motion.DIALOG);prompt.dialog.show();
        prompt.started(()->{if(owedKeyPrompt==prompt)owedKeyPrompt=null;});
    }
    /**
     * The question a held release owes (BleController.releaseAsk), over whatever is in front, until the owner answers it
     * (closes the sheet or picks an action): a sheet lost to a recreated screen or a restart is shown again.
     */
    private void maybeShowReleaseHold(){
        if(scooterService==null||!resumed||onboarding!=null||riding!=null)return;
        String id=scooterService.ble.releaseAsk();if(id!=null)showReleaseHold(id);
    }
    /**
     * A release went out to this scooter and wasn't confirmed (OwnerRelease.holds), so Volt doesn't reconnect to it by
     * itself. The sheet says so and asks: Remove from Volt (Forget's own dialog, owner-key backup first) or Reconnect
     * (which makes Volt its owner again if it did release). Closing it keeps the hold; an explicit Connect asks again.
     * Never two at once.
     */
    private void showReleaseHold(String id){
        if(scooterService==null||destroyed)return;
        if(releaseHoldSheet!=null&&releaseHoldSheet.isShowing())return;
        ScooterProfiles.Profile held=null;for(ScooterProfiles.Profile p:scooterService.profiles.all())if(p.id.equals(id))held=p;
        if(held==null||!scooterService.ble.releaseHeld(id)){scooterService.ble.releaseAsked(id);return;}
        // Answered only by the owner: the close button, Back or a tap outside (cancel), or either action. A dismissal
        // with the screen (recreation, finishing) leaves it owed.
        BleController ble=scooterService.ble;
        final AlertDialog[] self=new AlertDialog[1];
        LinearLayout body=sheetContent(T.moreScootersReleaseHeldTitle(held.displayName()),T.moreScootersReleaseHeldBody(),()->{ble.releaseAsked(id);if(self[0]!=null)self[0].dismiss();});
        body.setTag("release_held_sheet");
        TextView remove=design.button(T.moreScootersReleaseHeldRemove(),()->{ble.releaseAsked(id);if(self[0]!=null)self[0].dismiss();removeHeldRelease(id);});
        remove.setTag("release_held_remove");design.decorate(remove,"trash");
        LinearLayout.LayoutParams rp=new LinearLayout.LayoutParams(-1,-2);rp.topMargin=design.dp(14);body.addView(remove,rp);
        TextView again=design.secondaryButton(T.moreScootersReleaseHeldReconnect(),()->{ble.releaseAsked(id);if(self[0]!=null)self[0].dismiss();reconnectHeldRelease(id);});
        again.setTag("release_held_reconnect");design.decorate(again,"bluetooth");
        LinearLayout.LayoutParams ap=new LinearLayout.LayoutParams(-1,-2);ap.topMargin=design.dp(10);body.addView(again,ap);
        TextView note=design.caption(T.moreScootersReleaseHeldReconnectNote());note.setTag("release_held_reconnect_note");
        note.setPadding(design.dp(4),design.dp(8),design.dp(4),0);body.addView(note);
        AlertDialog dialog=showSheet(body);self[0]=dialog;releaseHoldSheet=dialog;
        dialog.setOnCancelListener(d->ble.releaseAsked(id));
        dialog.setOnDismissListener(d->{if(releaseHoldSheet==dialog)releaseHoldSheet=null;});
    }
    /** Remove from Volt: My scooters, then that scooter's Forget dialog with all its rules (MoreScreen.forgetAfterRelease). */
    private void removeHeldRelease(String id){
        if(scooterService==null||destroyed)return;
        open(HubPages.SETTINGS_SCOOTERS);
        if(screen instanceof MoreScreen)((MoreScreen)screen).forgetAfterRelease(id);
    }
    /** Reconnect: the owner's choice ends the hold, and the scooter, when it's the current one, connects as Connect does. */
    private void reconnectHeldRelease(String id){
        if(scooterService==null||destroyed)return;
        scooterService.ble.endReleaseHold(id);
        ScooterProfiles.Profile active=scooterService.profiles.active();
        if(active!=null&&active.id.equals(id))connect();else redraw();
    }
    @Override public boolean nearbyAllowed(){return hasBluetoothPermission();}
    private boolean hasBluetoothPermission(){return Build.VERSION.SDK_INT>=31?checkSelfPermission(Manifest.permission.BLUETOOTH_SCAN)==PackageManager.PERMISSION_GRANTED&&checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT)==PackageManager.PERMISSION_GRANTED:checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)==PackageManager.PERMISSION_GRANTED;}
    @Override public void requestBluetooth(){if(!resumed)return;if(hasBluetoothPermission()){ensureService();if(scooterService!=null){if(pendingScan){resumePendingScan();}else if(pendingConnect){pendingConnect=false;connect();}}return;}requestPermissions(Build.VERSION.SDK_INT>=31?new String[]{Manifest.permission.BLUETOOTH_SCAN,Manifest.permission.BLUETOOTH_CONNECT}:new String[]{Manifest.permission.ACCESS_FINE_LOCATION},BLUETOOTH_PERMISSION);}
    @Override public void requestRideLocation(Runnable ready){
        if (scooterService != null && scooterService.simulating()) { toast(T.mainScanExitSimulation()); return; }
        if(destroyed||!resumed||ready==null)return;
        if(checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)==PackageManager.PERMISSION_GRANTED
                ||checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION)==PackageManager.PERMISSION_GRANTED){ready.run();return;}
        if(pendingRideLocation!=null)return;
        pendingRideLocation=ready;rideLocationResolved=rideLocationCancelled=false;
        requestPermissions(new String[]{Manifest.permission.ACCESS_COARSE_LOCATION,Manifest.permission.ACCESS_FINE_LOCATION},RIDE_LOCATION_PERMISSION);
    }
    /** The ride location request on auto-record's behalf: notes a decline, and an Android cancellation (no answer) isn't one. This activity won't retry after a cancellation, so an empty result can't repeat on the refresh. */
    @Override public void requestAutoRecordLocation(Runnable ready){
        requestRideLocation(()->{
            if(rideLocationCancelled)autoRecordLocationCancelled=true;
            if(scooterService!=null)scooterService.autoRecordLocationResult(!rideLocationCancelled);
            if(ready!=null)ready.run();
        });
    }
    @Override public void onRequestPermissionsResult(int request,String[] permissions,int[] results){
        super.onRequestPermissionsResult(request,permissions,results);
        if(request==RIDE_LOCATION_PERMISSION){
            // A denied optional GPS permission still permits a scooter-only recording.
            // Android can deliver this before onResume. Wait until visible before
            // promoting the recorder to a location foreground service.
            rideLocationResolved=true;rideLocationCancelled=results.length==0;finishRidePermission();
            return;
        }
        if(request==BLUETOOTH_PERMISSION){if(hasBluetoothPermission())requestBluetooth();else{pendingConnect=pendingScan=pendingFind=false;toast(T.bleNearbyNeeded());}redraw();}
    }
    private void finishRidePermission(){
        if(destroyed||!resumed||!rideLocationResolved||pendingRideLocation==null)return;
        Runnable ready=pendingRideLocation;pendingRideLocation=null;rideLocationResolved=false;ready.run();rideLocationCancelled=false;
    }

    /**
     * Find it nearby (FindNearby, Home's button and My scooters' Find at a new address): the scan sheet in find mode for
     * the active scooter, which must have a saved address and serial. It ends any connection or attempt first, so a pick
     * is the only link, and refuses simulation, a recording or a change in flight as the scan sheet does.
     */
    @Override public void findNearby(){findNearby(false);}
    /**
     * home: Home's card (entry A), which can be stale: drawn before the scooter answered at its saved address, or before
     * a recording began. A tap then redraws instead of ending that link (homeFindOffered).
     */
    private void findNearby(boolean home){
        if(scooterService==null){homeFind=home;homeFindId=null;try{showScanner(true,true);}finally{homeFind=false;}return;}
        // The same refusal as entry B's canChangeScooter (recordings, phone saving, schedule tests, a change in flight).
        String unavailable=scooterService.scooterChangeUnavailable();if(unavailable!=null){toast(unavailable);return;}
        if(home&&!homeFindOffered()){redraw();return;}
        ScooterProfiles.Profile profile=scooterService.profiles.active();
        if(profile!=null&&scooterService.ble.releaseHeld(profile.id)){showReleaseHold(profile.id);return;}
        if(!scooterService.simulating()&&(profile==null||!FindNearby.offerRow(profile.mac,profile.serial))){redraw();return;}
        homeFind=home;homeFindId=home&&profile!=null?profile.id:null;try{showScanner(true,true);}finally{homeFind=false;homeFindId=null;}
    }
    /** Home offers Find it nearby (FindNearby.offerHome): nothing a scooter change must not interrupt, a charge recording included. */
    private boolean homeFindOffered(){return scooterService!=null&&scooterService.scooterChangeUnavailable()==null&&scooterService.ble.findNearbyOffered();}
    private void showScanner(boolean start){showScanner(start,false);}
    /** The scan waits (resume, permission, the service, Bluetooth on) in its own mode. */
    private void deferScan(boolean find){pendingScan=true;pendingFind=find;pendingHomeFind=find&&homeFind;pendingHomeFindId=pendingHomeFind?homeFindId:null;}
    /** A waiting scan reopens in the mode it was asked in: a find stays a find. */
    private void resumePendingScan(){boolean find=pendingFind,home=find&&pendingHomeFind;String tapped=pendingHomeFindId;pendingScan=pendingFind=pendingHomeFind=false;pendingHomeFindId=null;
        // Home's find: still wanted for the scooter it was tapped for (FindNearby.homeFindStillWanted; leaving Volt for a
        // dialog ends the Home stay its offer counted in), or, tapped before the service bound, Home's offer itself.
        if(home&&scooterService!=null&&!(tapped!=null?scooterService.ble.homeFindStillWanted(tapped):homeFindOffered())){redraw();return;}
        homeFind=home;homeFindId=tapped;try{showScanner(true,find);}finally{homeFind=false;homeFindId=null;}}
    private void showScanner(boolean start,boolean find){
        if (scooterService != null && scooterService.simulating()) { toast(T.mainScanExitSimulationFind()); return; }
        if(!resumed){deferScan(find);return;}
        if(!hasBluetoothPermission()){deferScan(find);requestBluetooth();return;}if(scooterService==null){deferScan(find);ensureService();return;}
        // Find mode refuses what entry B's scooter-change guard refuses, also when it comes back from a wait.
        if(find){String unavailable=scooterService.scooterChangeUnavailable();if(unavailable!=null){toast(unavailable);return;}}
        if(scooterService.isRecording()){toast(T.mainScanStopRecording());return;}
        if(scooterService.ble.pending()!=null){toast(T.mainScanBusy());return;}
        android.bluetooth.BluetoothManager manager=getSystemService(android.bluetooth.BluetoothManager.class);BluetoothAdapter adapter=manager==null?null:manager.getAdapter();if(adapter==null){toast(T.mainScanNoBluetooth());return;}if(!adapter.isEnabled()){deferScan(find);startActivityForResult(new Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE),ENABLE_BLUETOOTH);return;}
        if(scooterService.profiles.active()==null){open(HubPages.SETTINGS_SCOOTERS);return;}
        ScooterProfiles.Profile finding=scooterService.profiles.active();
        if(find&&!FindNearby.offerRow(finding.mac,finding.serial))return;
        // One sheet at a time: a sheet in the other mode closes (ending its scan) before this one scans.
        if(scanDialog!=null&&scanDialog.isShowing()&&scanFind!=find)scanDialog.dismiss();
        if(start){scooterService.ble.disconnect();scooterService.ble.scan();}
        if(scanDialog!=null&&scanDialog.isShowing()){updateScan();return;}
        scanFind=find;
        final AlertDialog[] sheet=new AlertDialog[1];
        LinearLayout content=sheetContent(find?T.mainFindTitle(finding.shownName()):T.mainScanTitle(),null,()->{if(sheet[0]!=null)sheet[0].dismiss();});
        LinearLayout status=row();status.setGravity(Gravity.CENTER_VERTICAL);status.setPadding(design.dp(2),0,0,design.dp(12));
        scanSpinner=new Spinner();status.addView(scanSpinner,new LinearLayout.LayoutParams(design.dp(14),design.dp(14)));
        scanStatus=design.caption("");scanStatus.setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP,13*design.textScale);
        LinearLayout.LayoutParams statusText=new LinearLayout.LayoutParams(0,-2,1);statusText.leftMargin=design.dp(10);status.addView(scanStatus,statusText);
        content.addView(status);
        scanList=column();content.addView(scanList);
        // Find mode: how many scooters of another model the list leaves out.
        scanHidden=findHiddenCaption();content.addView(scanHidden);
        LinearLayout actions=row();actions.setPadding(0,design.dp(6),0,0);
        TextView again=design.secondaryButton(T.mainScanAgain(),()->{if(scooterService!=null){scooterService.ble.scan();scanSignature="";updateScan();}});
        scanConnect=design.button(T.mainActionConnect(),this::connectSelectedScan);
        LinearLayout.LayoutParams left=new LinearLayout.LayoutParams(0,-2,1);left.rightMargin=design.dp(5);actions.addView(again,left);
        LinearLayout.LayoutParams right=new LinearLayout.LayoutParams(0,-2,1);right.leftMargin=design.dp(5);actions.addView(scanConnect,right);
        content.addView(actions);
        scanSignature="";scanSelected=null;
        scanDialog=showSheet(content);sheet[0]=scanDialog;
        scanDialog.setOnDismissListener(d->{scanDialog=null;scanList=null;scanStatus=null;scanSpinner=null;scanConnect=null;scanSelected=null;scanHidden=null;scanFind=false;if(scooterService!=null&&scooterService.ble.state()==BleController.State.SCANNING)scooterService.ble.disconnect();});
        updateScan();
    }
    private void connectSelectedScan(){
        if(scooterService==null||scanSelected==null)return;
        // Find mode, and any pick the ordinary sheet may not connect straight to (FindNearby.ordinaryConnect: another
        // address than a saved one), go through the find's steps: the confirmation, then the serial rule, or a refusal.
        ScooterProfiles.Profile active=scooterService.profiles.active();
        if(active!=null&&scooterService.ble.releaseHeld(active.id)){if(scanDialog!=null)scanDialog.dismiss();showReleaseHold(active.id);return;}
        if(scanFind||active!=null&&!FindNearby.ordinaryConnect(active.mac,scanSelected)){for(ScanResult result:scanResults)if(result.getDevice().getAddress().equals(scanSelected)){findSelected(result);return;}return;}
        for(ScanResult result:scanResults)if(result.getDevice().getAddress().equals(scanSelected)){scooterService.ble.connectDiscovered(result);if(scanDialog!=null)scanDialog.dismiss();redraw();return;}
    }
    private static int signalRank(int rssi){return FindNearby.signalRank(rssi);}
    private void updateScan(){
        if(scanList==null||scooterService==null)return;scanResults.clear();scanResults.addAll(scooterService.ble.discoveries());
        if(scanFind){updateFindScan();return;}
        boolean scanning=scooterService.ble.state()==BleController.State.SCANNING;
        ScooterProfiles.Profile profile=scooterService.profiles.active();String mine=profile==null?"":profile.mac;
        boolean present=false;for(ScanResult result:scanResults)if(result.getDevice().getAddress().equals(scanSelected))present=true;
        // The profile's own scooter starts selected; other scooters need a deliberate tap before Connect.
        if(!present){scanSelected=null;for(ScanResult result:scanResults)if(!mine.isEmpty()&&result.getDevice().getAddress().equalsIgnoreCase(mine))scanSelected=result.getDevice().getAddress();}
        scanStatus.setText(scanning?T.bleStatusSearching():scanResults.isEmpty()?T.mainScanNone():scanResults.size()==1?T.mainScanFoundOne():T.mainScanFoundMany(scanResults.size(),scanResults.size()));
        scanSpinner.setVisibility(scanning?View.VISIBLE:View.GONE);
        StringBuilder signature=new StringBuilder(String.valueOf(scanSelected)).append(':').append(profile==null?"":profile.id);
        for(ScanResult result:scanResults){String name=result.getScanRecord()==null?null:result.getScanRecord().getDeviceName();ScooterProfiles.Profile saved=scooterService.profiles.hardwareMatch(null,result.getDevice().getAddress(),null);signature.append('|').append(result.getDevice().getAddress()).append(':').append(signalRank(result.getRssi())).append(':').append(name).append(':').append(saved==null?"":saved.id+":"+saved.name);}
        // The bars follow each scooter's latest signal bucket; the rows keep their first-heard order.
        for(ScanResult result:scanResults)signature.append(signalRank(scooterService.ble.signal(result)));
        if(!signature.toString().equals(scanSignature)){
            scanSignature=signature.toString();scanList.removeAllViews();
            for(ScanResult result:scanResults){
                String address=result.getDevice().getAddress();ScooterProfiles.Profile saved=scooterService.profiles.hardwareMatch(null,address,null);
                scanList.addView(scanOption(result,saved,address.equals(scanSelected)));
            }
        }
        scanConnect.setEnabled(scanSelected!=null);
    }
    /** Nearby scooter row (ph/10): scooter icon, name, signal bars; the selected scooter has a red outline. */
    private View scanOption(ScanResult result,ScooterProfiles.Profile saved,boolean selected){
        String name=result.getScanRecord()==null?null:result.getScanRecord().getDeviceName();if(name==null||name.isEmpty())name=T.mainScanNavee();
        if(saved!=null)name=saved.name;
        ScooterProfiles.Profile active=scooterService.profiles.active();boolean match=saved!=null&&active!=null&&saved.id.equals(active.id);
        if(saved!=null)name=saved.shownName();
        String address=result.getDevice().getAddress(),suffix=address.substring(Math.max(0,address.length()-5));
        int rank=signalRank(scooterService.ble.signal(result));String strength=rank==4?T.mainScanStrong():rank==3?T.mainScanGood():rank==2?T.mainScanFair():T.mainScanWeak();
        LinearLayout option=row();option.setGravity(Gravity.CENTER_VERTICAL);option.setPadding(design.dp(12),design.dp(10),design.dp(14),design.dp(10));option.setMinimumHeight(design.dp(64));
        android.graphics.drawable.GradientDrawable face=new android.graphics.drawable.GradientDrawable();face.setCornerRadius(design.dp(16));
        face.setColor(selected?Ui.withAlpha(design.accent,design.dark?26:18):design.surface);face.setStroke(design.dp(1.5f),selected?design.accent:design.surface);
        option.setBackground(new android.graphics.drawable.RippleDrawable(ColorStateList.valueOf(Ui.withAlpha(design.accent,30)),face,null));
        option.addView(design.iconSquare("scooter",design.accent),new LinearLayout.LayoutParams(design.dp(40),design.dp(40)));
        LinearLayout words=column();
        TextView title=design.text(name,15,true);title.setMaxLines(1);title.setEllipsize(android.text.TextUtils.TruncateAt.END);words.addView(title);
        // Every known address uses its saved name and label, including another profile's scooter.
        LinearLayout detail=row();detail.setGravity(Gravity.CENTER_VERTICAL);detail.setPadding(0,design.dp(3),0,0);
        if(saved!=null){
            TextView yours=design.text(match?(scanFind?T.mainFindSavedAddress():T.mainScanYours()):T.mainScanSaved(),11,true);yours.setTextColor(design.ok);yours.setPadding(design.dp(8),design.dp(1),design.dp(8),design.dp(2));
            yours.setBackground(design.shape(Ui.withAlpha(design.ok,design.dark?40:30),100,0));
            LinearLayout.LayoutParams chip=new LinearLayout.LayoutParams(-2,-2);chip.setMarginEnd(design.dp(8));detail.addView(yours,chip);
        }
        detail.addView(design.caption(suffix));words.addView(detail);
        LinearLayout.LayoutParams wordsParams=new LinearLayout.LayoutParams(0,-2,1);wordsParams.leftMargin=design.dp(12);wordsParams.rightMargin=design.dp(10);option.addView(words,wordsParams);
        SignalBars bars=new SignalBars(rank);int color=rank>=3?design.ok:design.orange;bars.set(rank,color,design.raised);
        option.addView(bars,new LinearLayout.LayoutParams(design.dp(18),design.dp(14)));
        option.setClickable(true);option.setFocusable(true);option.setSelected(selected);
        option.setContentDescription(T.mainScanOption(name,strength,saved==null?"":match?T.mainScanStateYours():T.mainScanStateSaved(),suffix));
        // Find mode (FindNearby): the active scooter's own address reads Saved address.
        if(scanFind&&match)option.setContentDescription(T.mainScanOption(name,strength,T.mainFindStateSavedAddress(),suffix));
        if(Build.VERSION.SDK_INT>=30)option.setStateDescription(selected?T.commonSelected():"");
        option.setOnClickListener(v->{scanSelected=address;scanSignature="";updateScan();});
        // Find mode: another profile's scooter is shown greyed and can't be picked.
        if(scanFind&&saved!=null&&!match)disableOption(option);
        LinearLayout.LayoutParams params=new LinearLayout.LayoutParams(-1,-2);params.bottomMargin=design.dp(8);option.setLayoutParams(params);
        return option;
    }
    /**
     * The scan sheet in find mode (FindNearby.sheet): the scooters that can be this model, closest first; the saved
     * address, if heard, marked and preselected; another profile's scooter shown but not pickable; and how many of
     * another model were left out.
     */
    private void updateFindScan(){
        boolean scanning=scooterService.ble.state()==BleController.State.SCANNING;
        ScooterProfiles.Profile profile=scooterService.profiles.active();if(profile==null)return;
        ArrayList<FindNearby.Heard> heard=new ArrayList<>();java.util.HashMap<String,ScanResult> byMac=new java.util.HashMap<>();
        for(ScanResult result:scanResults){
            String address=result.getDevice().getAddress();AdvertisedIdentity.Result id=scooterService.ble.advertisedAt(address);
            heard.add(new FindNearby.Heard(address,scooterService.ble.signal(result),id==null?null:FindNearby.modelId(id.pid,id.marker),scooterService.profiles.hardwareMatch(profile.id,address,null)!=null));byMac.put(address,result);
        }
        FindNearby.Sheet sheet=FindNearby.sheet(heard,profile.mac,FindNearby.family(profile.savedDescriptor()));
        boolean present=false;for(FindNearby.Heard h:sheet.shown)if(h.mac.equals(scanSelected)&&!h.savedElsewhere)present=true;
        // Only the saved address starts selected; any other scooter needs a deliberate tap (and then the confirmation).
        if(!present)scanSelected=sheet.preselected;
        int count=sheet.shown.size();
        scanStatus.setText(scanning?T.bleStatusSearching():count==0?T.mainScanNone():count==1?T.mainScanFoundOne():T.mainScanFoundMany(count,count));
        scanSpinner.setVisibility(scanning?View.VISIBLE:View.GONE);
        scanHidden.setText(sheet.hidden>0?T.mainFindHidden(sheet.hidden,sheet.hidden):"");scanHidden.setVisibility(sheet.hidden>0?View.VISIBLE:View.GONE);
        ArrayList<Object> signature=new ArrayList<>(java.util.Arrays.asList("find",scanSelected,profile.id,sheet.hidden));
        for(FindNearby.Heard h:sheet.shown){ScanResult result=byMac.get(h.mac);String name=result.getScanRecord()==null?null:result.getScanRecord().getDeviceName();ScooterProfiles.Profile saved=scooterService.profiles.hardwareMatch(null,h.mac,null);signature.add(java.util.Arrays.asList(h.mac,signalRank(h.rssi),name,saved==null?null:saved.id,saved==null?null:saved.name));}
        if(!signature.toString().equals(scanSignature)){
            scanSignature=signature.toString();scanList.removeAllViews();
            for(FindNearby.Heard h:sheet.shown){
                ScooterProfiles.Profile saved=scooterService.profiles.hardwareMatch(null,h.mac,null);
                scanList.addView(scanOption(byMac.get(h.mac),saved,h.mac.equals(scanSelected)));
            }
        }
        scanConnect.setEnabled(scanSelected!=null);
    }
    /**
     * Connect in find mode (BleController.findAt): the saved address connects as usual; another address first asks
     * (Connect to this scooter as ...?), and only its Connect sends the owner key. Cancel, Back or closing sends nothing.
     */
    private void findSelected(ScanResult result){
        if(scooterService==null)return;
        if(scooterService.simulating()){toast(T.mainScanExitSimulationFind());return;}
        if(scooterService.isRecording()){toast(T.mainScanStopRecording());return;}
        if(scooterService.ble.pending()!=null){toast(T.mainScanBusy());return;}
        FindNearby.Step step=scooterService.ble.findAt(result,false);
        if(step==FindNearby.Step.ASK){confirmFind(result);return;}
        if(step!=FindNearby.Step.REFUSE&&scanDialog!=null)scanDialog.dismiss();
        redraw();
    }
    private void confirmFind(ScanResult result){
        ScooterProfiles.Profile profile=scooterService.profiles.active();if(profile==null)return;
        String name=profile.shownName();
        TextView body=design.text(T.mainFindConfirmBody(name),14,false);body.setTextColor(design.muted);body.setLineSpacing(design.dp(3),1);body.setPadding(design.dp(24),design.dp(4),design.dp(24),design.dp(4));
        ScrollView holder=new ScrollView(this);holder.addView(body);
        AlertDialog confirm=new AlertDialog.Builder(dialogContext()).setCustomTitle(dialogTitle(T.mainFindConfirmTitle(name))).setView(holder)
                .setNegativeButton(T.commonCancel(),null).setPositiveButton(T.mainActionConnect(),(d,which)->{
                    if(scooterService==null)return;
                    if(scooterService.simulating()){toast(T.mainScanExitSimulationFind());return;}
                    if(scooterService.isRecording()){toast(T.mainScanStopRecording());return;}
                    if(scooterService.ble.pending()!=null){toast(T.mainScanBusy());return;}
                    if(scooterService.ble.findAt(result,true)==FindNearby.Step.FIND&&scanDialog!=null)scanDialog.dismiss();
                    redraw();
                }).create();
        confirm.show();styleDialog(confirm,AlertDialog.BUTTON_POSITIVE);
    }
    /** Find mode's caption under the list: how many scooters of another model it leaves out. */
    private TextView findHiddenCaption(){
        TextView hidden=design.caption("");hidden.setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP,13*design.textScale);hidden.setPadding(design.dp(2),0,0,design.dp(10));hidden.setVisibility(View.GONE);
        return hidden;
    }
    /** A find-mode row for another profile's scooter: shown, greyed, and not pickable. */
    private static void disableOption(View option){option.setOnClickListener(null);option.setClickable(false);option.setEnabled(false);option.setAlpha(.5f);}
    private Map<String,Telemetry.Metric> metrics(){LinkedHashMap<String,Telemetry.Metric> values=new LinkedHashMap<>();if(scooterService!=null)for(Telemetry.Metric metric:scooterService.ble.telemetry.metrics())values.put(metric.key,metric);return values;}
    private Double fresh(Map<String,Telemetry.Metric> metrics,String key,long age){Telemetry.Metric metric=metrics.get(key);return scooterService!=null&&scooterService.ble.connected()&&metric!=null&&metric.numericValue!=null&&metric.updatedMs>=0&&SystemClock.elapsedRealtime()-metric.updatedMs<=age?metric.numericValue:null;}
    private String speed(Double kmh){return kmh==null?"—":DisplayUnits.speed(kmh,preferences.getString("units","mi"));}
    private String featureLabel(ScooterCommands.Feature feature,int value){
        if(feature.key.equals("start_speed")&&value==0)return T.mainValueStandingStart();
        // Another model's variant has its own labels; speeds keep the rider's units.
        Msg oem=scooterService==null?null:scooterService.ble.decision(feature.key).oemText(value);
        if(oem!=null)return oem.render();
        return DisplayUnits.featureValueText(feature,value,preferences.getString(PREF_UNITS,"mi"));
    }
    /** A control's name inside a sentence: English keeps its lower-cased form; another language shows the name as it is. */
    private static CharSequence inSentence(ScooterCommands.Feature f){return f.inSentence();}
    /** A short state word inside a sentence, on the same terms as inSentence. */
    private static String lowerInEnglish(String word){return Fmt.legacy()?word.toLowerCase(Locale.ROOT):word;}
    /** Quick access's refusals, the rows' "Stop to change" and the choice sheet's firmware note; the charging bar says them too. */
    private static String quickRefusal(ChargeBarDrag.Gate gate){
        switch(gate){
            case NO_SERVICE:return T.mainQuickConnectFirst();
            case NOT_CONNECTED:return T.mainQuickConnectChange();
            case BUSY:return T.mainQuickWaitChange();
            case NOT_FRESH:return T.mainQuickNoFresh();
            case PARKED:return T.mainRowStopToChange();
            case NO_CHOICES:return T.mainEditNotOnFirmware();
            default:return null;
        }
    }
    /** A change that did not hold, as its chip says it: "Rejected" when the scooter said so, else "Not confirmed". */
    private static String failureWords(String evidence){return evidence!=null&&evidence.startsWith("Rejected")?T.mainChipRejected():T.mainChipNotConfirmed();}
    private static String chargeAlertName(){return T.mainAlertCharge();}
    /** A settings row's spoken parts (also the charging bar's): name, value and state; "confirming"; a state note. */
    private static String labelValueState(String label,String value,String state){return T.mainLabelValueState(label,value,state);}
    private static String rowConfirmingPart(){return T.mainRowConfirmingPart();}
    private static String rowStateNote(String note){return T.mainRowStateNote(lowerInEnglish(note));}
    private static String rowUnconfirmed(){return T.mainRowUnconfirmed();}
    /**
     * A setting row's note (SettingRow.rowNote) and Home's charging bar's, from this one place so they cannot drift:
     * the resolver's reason when the control is unavailable for a reason the row doesn't already show, else "Unconfirmed
     * here" where an owner saw this model keep its old value. An OEM-mapped control on another model shows like any
     * supported control: no "Untested here" (owner, Nov 17 2026: owners' issue reports say what is missing).
     */
    static String controlNote(BleController ble,CapabilityResolver.Decision d,boolean parked,String key){
        if(ble==null||d==null||!ble.ready())return null;
        // The refusal's own words (Decision.rowRefusal), a switched-off scooter's included; a ride's refusal says "Stop to change" elsewhere.
        if(!parked&&d.rowRefusal()!=null)return d.reasonText();
        return ModelRegistry.unconfirmed(ble.descriptor(),key)?rowUnconfirmed():null;
    }
    /** A row's detail and note joined ("85% · Unconfirmed here"); either alone when the other is missing. */
    private static String joinNote(String text,String note){return note==null?text:text==null||text.isEmpty()?note:T.mainJoinNote(text,note);}
    /** The charging bar's words: its controls' own (Quick access, the Charge limit row, its choice sheet, the alert row). */
    private final ChargeBar.Words chargeBarWords=new ChargeBar.Words(){
        @Override public String refusal(ChargeBarDrag.Gate gate){return quickRefusal(gate);}
        @Override public String failure(String evidence){return failureWords(evidence);}
        @Override public String name(boolean alert){ScooterCommands.Feature f=ScooterCommands.find(ChargeBar.KEY);return alert?chargeAlertName():f==null?"":shortLabel(f);}
        @Override public String note(ScooterService service){
            BleController ble=service==null?null:service.ble;CapabilityResolver.Decision d=ble==null?null:ble.decision(ChargeBar.KEY);
            return controlNote(ble,d,d!=null&&d.parkedOnly(),ChargeBar.KEY);
        }
        @Override public String withNote(String value,String note){return joinNote(value,note);}
        @Override public String confirming(){return rowConfirmingPart();}
        @Override public String waiting(){return waitingWords();}
        @Override public String stateNote(String note){return rowStateNote(note);}
        @Override public String spoken(String name,String value,String note){return labelValueState(name,value,note);}
    };
    /** The decided variant when it is another model's (not the UT5 MAX catalogue), else null. */
    private FeatureVariant oemVariant(String key){
        if(scooterService==null)return null;CapabilityResolver.Decision d=scooterService.ble.decision(key);
        return d.variant!=null&&d.variant.decode!=FeatureVariant.Decode.UT5_FEATURE?d.variant:null;
    }
    /** A control that is Lab on the UT5 MAX but mapped normally (not Lab) for the connected model. */
    private boolean ordinaryOemRow(String key){
        FeatureVariant variant=oemVariant(key);
        return variant!=null&&!variant.lab&&scooterService.ble.decision(key).support==CapabilityResolver.Support.KNOWN_ENCODING;
    }
    /**
     * Sends at once, or first asks where the official app asks on that model (an OEM-mapped control off the
     * UT5 MAX). The UT5 MAX keeps today's direct controls.
     */
    private void confirmChange(ScooterCommands.Feature feature,int value,Runnable send){confirmChange(feature,value,send,()->{});}
    /** The same, telling cancelled when nothing is sent: Cancel, Back, or the caution closing (Home's charging bar puts its mark back). */
    private void confirmChange(ScooterCommands.Feature feature,int value,Runnable send,Runnable cancelled){
        boolean[] done={false};
        String caution=scooterService==null?null:ModelRegistry.caution(scooterService.ble.decision(feature.key),value);
        if(caution==null){send.run();return;}
        AlertDialog dialog=new AlertDialog.Builder(dialogContext()).setTitle(shortLabel(feature)).setMessage(caution)
                .setNegativeButton(T.commonCancel(),null).setPositiveButton(T.mainConfirmContinue(),(d,n)->{if(done[0])return;done[0]=true;if(scooterService!=null)send.run();else cancelled.run();}).create();
        dialog.setOnDismissListener(d->{if(choiceCaution==dialog)choiceCaution=null;if(!done[0]){done[0]=true;cancelled.run();}});
        // Over a choice sheet: a rebuild closes it with the sheet (openSheet).
        if(choiceSheet!=null&&choiceSheet.dialog.isShowing())choiceCaution=dialog;
        dialog.show();styleDialog(dialog,AlertDialog.BUTTON_POSITIVE);
    }
    /**
     * Home's charging bar released a charge limit (ChargeBar): the Charge limit control's gates in Quick access's order
     * and its choice sheet's (an offered value, not the current one), said in their words; then its caution and write.
     * accepted(true) once the scooter was sent the change; ChargeBar watches the readback as the choice sheet does.
     */
    private void chargeLimitFromBar(int value,java.util.function.Consumer<Boolean> accepted){
        ScooterService service=scooterService;
        ScooterCommands.Feature feature=ScooterCommands.find(ChargeBar.KEY);
        ChargeBarDrag.Gate gate=ChargeBarDrag.limitGate(ChargeBar.limitState(service),value);
        if(feature==null||gate!=ChargeBarDrag.Gate.OK){String why=ChargeBar.limitMessage(gate,service,chargeBarWords);if(why!=null)toast(why);accepted.accept(false);return;}
        confirmChange(feature,value,()->{
            boolean sent=scooterService!=null&&scooterService.ble.set(feature.key,value);
            if(!sent&&scooterService!=null)toast(scooterService.ble.displayMessage());
            accepted.accept(sent);redraw();
        },()->accepted.accept(false));
    }
    private TextView metricLine(LinearLayout parent,String label){LinearLayout line=row();line.setGravity(Gravity.CENTER_VERTICAL);TextView labelView=design.caption(label);line.addView(labelView,new LinearLayout.LayoutParams(0,-2,1));TextView value=design.text("—",16,true);value.setGravity(Gravity.RIGHT);line.addView(value);LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-1,-2);p.topMargin=design.dp(8);p.bottomMargin=design.dp(8);parent.addView(line,p);return value;}
    private final class LoadingScreen implements AppScreen {
        private final LinearLayout view=column();
        /** With permission: a spinner while the service opens. Without it: the one button that unblocks it. */
        LoadingScreen(){
            LinearLayout card=design.card();card.setGravity(Gravity.CENTER_HORIZONTAL);card.setPadding(design.dp(18),design.dp(22),design.dp(18),design.dp(18));
            if(hasBluetoothPermission()){
                Spinner spinner=new Spinner();card.addView(spinner,new LinearLayout.LayoutParams(design.dp(28),design.dp(28)));
            }else{
                TextView allow=design.button(T.mainActionAllowNearby(),MainActivity.this::requestBluetooth);allow.setTag("nearby-allow");
                android.graphics.drawable.Drawable glyph=new android.graphics.drawable.Drawable(){
                    @Override public void draw(Canvas canvas){android.graphics.Rect b=getBounds();design.drawIcon(canvas,"bluetooth",design.onAccent,b.exactCenterX(),b.exactCenterY(),b.width());}
                    @Override public void setAlpha(int alpha){}
                    @Override public void setColorFilter(android.graphics.ColorFilter filter){}
                    @Override public int getOpacity(){return android.graphics.PixelFormat.TRANSLUCENT;}
                };
                glyph.setBounds(0,0,design.dp(18),design.dp(18));allow.setCompoundDrawablesRelative(glyph,null,null,null);allow.setCompoundDrawablePadding(design.dp(8));
                // Wrapped width keeps the glyph beside its words.
                LinearLayout.LayoutParams allowSize=new LinearLayout.LayoutParams(-2,-2);allowSize.bottomMargin=design.dp(6);card.addView(allow,allowSize);
                TextView needed=design.caption(T.mainLoadingNeeded());needed.setGravity(Gravity.CENTER);card.addView(needed,new LinearLayout.LayoutParams(-1,-2));
            }
            card.setTag("nearby-card");
            LinearLayout.LayoutParams top=new LinearLayout.LayoutParams(-1,-2);top.topMargin=design.dp(12);view.addView(card,top);
        }
        @Override public View view(){return view;}
        @Override public void refresh(){}
    }
    /**
     * The scooter's settings rows on one Hub page (hub layout plan, PR 3). ControlsPages.Spec says which rows the page
     * shows and in what order. Every row is built on every page, so refresh() and search treat them alike; rows the
     * page doesn't show stay in their (detached) section bodies. The search page (spec.search; the Scooter tab's index
     * before PR 11) shows only the search field: typing finds any row on any page, grouped by section as before, and
     * the subject list hides.
     * Every page is one column, wide screens included, and so in the wide Home's page pane (HubPanes).
     */
    private final class ControlsScreen implements AppScreen {
        private final ControlsPages.Spec spec;
        private final LinearLayout view=column();
        private final ArrayList<ControlRow> rows=new ArrayList<>();
        /** Battery & charging's one Charge done by row (ControlsPages.CHARGE_DONE): the time or Off; it opens the sheet with both rows. */
        private ChargeDoneRow doneBy;
        /** Battery & charging's HISTORY card (ControlsPages.CHARGE_HISTORY); null on other pages. */
        private final ChargeHistoryCard history;
        /** What the HISTORY card last loaded for (scooter and whether a charge was recording), and whether a load is out. */
        private String historyKey;private boolean historyLoading;
        /** A load that failed (refused during data maintenance, or a read error) is tried again after this time. */
        private long historyRetryAt;
        private final LinkedHashMap<String,LinearLayout> sections=new LinkedHashMap<>(), bodies=new LinkedHashMap<>();
        private final LinkedHashMap<String,TextView> labels=new LinkedHashMap<>();
        private final LinkedHashMap<View,String[]> extras=new LinkedHashMap<>();
        private final java.util.HashMap<View,String[]> shownExtras=new java.util.HashMap<>();
        private final TextView results,bannerText,bannerAction,clockButton,nameValue;
        private final EditText search;
        private final LinearLayout banner,readOnlyBanner,testBanner;
        /** An identified model's "Limited features on EU models" note with its × (ModelRegistry.regionLimitedBanner, EuModelsNote). */
        private final LinearLayout euBanner;private TextView identifyAction,testBannerText,testReviewAction;private String offeredKeys="";
        /** Battery & charging's invite to record charges and send them to Volt (ChargeInvite); null on other pages. */
        private final LinearLayout invite;
        /** The invite's sheet while it shows (ChargeInviteSheet), closed with the page. */
        private AlertDialog inviteSheet;
        private final View headlightRow,clockSpinner;
        private final SettingLine clockLine,chargerLine;
        private final ScheduleTestRow scheduleTest;
        private final ChargeAlertRow chargeAlert,lowAlert;
        private final ChargeLiveRow chargeLive;
        private final KeepOnRow keepOnRow;
        private final TopSpeedCard topSpeed;
        /** Each row's id (a feature key, a ScooterMenuLayout hand-built id or ControlsPages.CHARGE_LIVE) and the "Done by" row glued under its parent. */
        private final java.util.HashMap<String,View> rowViews=new java.util.HashMap<>();
        private final java.util.HashMap<View,String> rowIds=new java.util.HashMap<>();
        private final java.util.HashMap<View,View> gluedBelow=new java.util.HashMap<>(),gluedTo=new java.util.HashMap<>();
        /** The page's own card, its rows in the spec's order; null on the index. */
        private final LinearLayout pageBody;
        /** The page's last card of rows when it has more than one (ControlsPages.cards: the trailing links); null when they share it. */
        private final LinearLayout linksBody;
        /** Every card of rows the page places, pageBody first (the HISTORY card is not one). */
        private final ArrayList<LinearLayout> cardBodies=new ArrayList<>();
        /** Rows that open another page (card -> page id), and the "Experimental" entries of controls Lab tries on this model. */
        private final LinkedHashMap<View,String> links=new LinkedHashMap<>();
        private final LinkedHashMap<String,View> labEntries=new LinkedHashMap<>();
        /** The index's search results that open a light family's page (card -> page id): they carry the old zones row's words. */
        private final LinkedHashMap<View,String> searchLinks=new LinkedHashMap<>();
        /** The index's Maintenance row (search finds it; it opens Service › Maintenance reminders) and its value. */
        private TextView maintenanceValue;
        /** Shown under the index's search while nothing is typed (the subject list); null elsewhere. */
        private View indexList;
        private String query="";
        ControlsScreen(ControlsPages.Spec spec){
            this.spec=spec;
            // Disconnected: a dark-red banner explains that the grey values are the last seen settings.
            banner=row();banner.setGravity(Gravity.CENTER_VERTICAL);banner.setPadding(design.dp(14),design.dp(4),design.dp(8),design.dp(4));banner.setMinimumHeight(design.dp(60));
            banner.setBackground(design.shape(Ui.withAlpha(design.accent,design.dark?36:22),16,Ui.withAlpha(design.accent,design.dark?100:80)));
            banner.addView(design.icon("bluetooth",18,design.text),new LinearLayout.LayoutParams(design.dp(18),design.dp(18)));
            bannerText=design.text(T.mainControlsLastSeen(),13,false);
            bannerAction=pill(T.mainActionConnect(),MainActivity.this::connect);bannerAction.setContentDescription(T.mainActionConnectDescription());
            banner.addView(new BannerBody(bannerText,bannerAction),bannerBodyParams());
            LinearLayout.LayoutParams bannerParams=new LinearLayout.LayoutParams(-1,-2);bannerParams.bottomMargin=design.dp(10);view.addView(banner,bannerParams);
            // Connected to a model Volt can't identify yet, or whose Model ID conflicts with its serial (ModelRegistry.limitedBanner):
            // one banner with Identify; unmapped controls are hidden. An identified
            // model has none (owner, Dec 7 2026: "we pretty much know what supports what"), so Identify keeps its only home here.
            readOnlyBanner=row();readOnlyBanner.setGravity(Gravity.CENTER_VERTICAL);readOnlyBanner.setPadding(design.dp(14),design.dp(4),design.dp(14),design.dp(4));readOnlyBanner.setMinimumHeight(design.dp(52));
            readOnlyBanner.setBackground(design.shape(Ui.withAlpha(design.accent,design.dark?36:22),16,Ui.withAlpha(design.accent,design.dark?100:80)));
            readOnlyBanner.addView(design.icon("lock",18,design.text),new LinearLayout.LayoutParams(design.dp(18),design.dp(18)));
            TextView readOnlyText=design.text(T.bleLimitedModel(),13,false);
            identifyAction=pill(T.mainControlsIdentify(),()->{if(scooterService!=null){scooterService.ble.identifyModel();toast(scooterService.ble.displayText());redraw();}});identifyAction.setContentDescription(T.mainControlsIdentifyDescription());identifyAction.setTag(TAG_IDENTIFY);readOnlyBanner.addView(new BannerBody(readOnlyText,identifyAction),bannerBodyParams());
            readOnlyBanner.setVisibility(View.GONE);view.addView(readOnlyBanner,new LinearLayout.LayoutParams(-1,-2));
            ((LinearLayout.LayoutParams)readOnlyBanner.getLayoutParams()).bottomMargin=design.dp(10);
            // An identified model whose serial region makes the official app hide a control (ModelRegistry.regionLimitedBanner;
            // owner, Dec 8 2026: riders of EU models kept asking why a feature was missing). The same banner in its own words,
            // with a × that dismisses it for good on this scooter (EuModelsNote); the old banner above wins where both apply.
            euBanner=row();euBanner.setGravity(Gravity.CENTER_VERTICAL);euBanner.setPadding(design.dp(14),design.dp(2),design.dp(2),design.dp(2));euBanner.setMinimumHeight(design.dp(52));
            euBanner.setBackground(design.shape(Ui.withAlpha(design.accent,design.dark?36:22),16,Ui.withAlpha(design.accent,design.dark?100:80)));
            euBanner.addView(design.icon("lock",18,design.text),new LinearLayout.LayoutParams(design.dp(18),design.dp(18)));
            TextView euText=design.text(T.mainControlsEuModels(),13,false);
            euBanner.addView(euText,bannerBodyParams());
            FrameLayout euDismiss=new FrameLayout(MainActivity.this);euDismiss.setTag(EuModelsNote.TAG_DISMISS);
            android.graphics.drawable.GradientDrawable euDisc=new android.graphics.drawable.GradientDrawable();euDisc.setShape(android.graphics.drawable.GradientDrawable.OVAL);euDisc.setColor(android.graphics.Color.WHITE);
            euDismiss.setBackground(new android.graphics.drawable.RippleDrawable(ColorStateList.valueOf(Ui.withAlpha(design.accent,40)),null,euDisc));
            euDismiss.addView(design.icon("close",16,design.text),new FrameLayout.LayoutParams(design.dp(16),design.dp(16),Gravity.CENTER));
            euDismiss.setContentDescription(T.mainControlsEuModelsDismiss());euDismiss.setClickable(true);euDismiss.setFocusable(true);
            euDismiss.setOnClickListener(v->dismissEuModelsNote());
            LinearLayout.LayoutParams euDismissParams=new LinearLayout.LayoutParams(design.dp(48),design.dp(48));euDismissParams.leftMargin=design.dp(4);euBanner.addView(euDismiss,euDismissParams);
            euBanner.setVisibility(View.GONE);view.addView(euBanner,new LinearLayout.LayoutParams(-1,-2));
            ((LinearLayout.LayoutParams)euBanner.getLayoutParams()).bottomMargin=design.dp(10);
            // An unfinished guided test (restoration outstanding) stays visible until the owner reviews it.
            testBanner=row();testBanner.setGravity(Gravity.CENTER_VERTICAL);testBanner.setPadding(design.dp(14),design.dp(4),design.dp(14),design.dp(4));testBanner.setMinimumHeight(design.dp(52));
            testBanner.setBackground(design.shape(Ui.withAlpha(design.accent,design.dark?36:22),16,Ui.withAlpha(design.accent,design.dark?100:80)));
            testBanner.addView(design.icon("lab",18,design.text),new LinearLayout.LayoutParams(design.dp(18),design.dp(18)));
            testBannerText=design.text(T.mainControlsUnfinishedTest(),13,false);
            testReviewAction=pill(T.mainControlsReview(),()->{GuidedTest running=scooterService==null?null:scooterService.ble.guidedTest();if(running!=null&&!running.terminal()&&running.keeps())open(HubPages.SERVICE_EXPERIMENTAL);else open(HubPages.SERVICE_COMPATIBILITY,HubNav.Args.recovery());});testReviewAction.setContentDescription(T.mainControlsReviewUnfinished());testReviewAction.setTag("scooter-review-test");testBanner.addView(new BannerBody(testBannerText,testReviewAction),bannerBodyParams());
            testBanner.setVisibility(View.GONE);view.addView(testBanner,new LinearLayout.LayoutParams(-1,-2));
            ((LinearLayout.LayoutParams)testBanner.getLayoutParams()).bottomMargin=design.dp(10);
            // Battery & charging's invite to record charges (ChargeInvite; owner, Nov 17 2026): under the status banners,
            // above the CHARGING rows. Its own state decides it from the start, so opening the page never animates it.
            invite=HubPages.BATTERY.equals(spec.page)?chargeInviteBanner():null;
            if(invite!=null){
                LinearLayout.LayoutParams inviteParams=new LinearLayout.LayoutParams(-1,-2);inviteParams.bottomMargin=design.dp(4);
                view.addView(invite,inviteParams);invite.setVisibility(chargeInviteShows()?View.VISIBLE:View.GONE);
            }
            // The index: search over every page's rows. Other pages have no field (the index's search finds their rows).
            search=new EditText(MainActivity.this);search.setSingleLine(true);search.setHint(T.mainControlsSearch());design.styleSearch(search);search.setContentDescription(T.mainControlsSearchDescription());
            results=design.caption("");results.setPadding(design.dp(3),0,0,design.dp(8));
            if(spec.search){view.addView(search,design.searchLayout());SearchFocus.bind(search, getWindow());view.addView(results);}
            topSpeed=new TopSpeedCard();if(spec.search||spec.topSpeed)view.addView(topSpeed.card);
            for(String name:new String[]{"Ride","Battery","Lights","Line lights","Star lights","Dashboard & sound","Security","Profile"}){
                LinearLayout section=column();TextView label=design.sectionLabel(sectionTitle(name));section.addView(label);
                LinearLayout body=design.groupCard();section.addView(body);
                sections.put(name,section);bodies.put(name,body);labels.put(name,label);if(spec.search)view.addView(section);
            }
            ArrayList<ScooterCommands.Feature> ordered=new ArrayList<>();
            String[] priority={"cruise_control","energy_recovery","traction_control","hill_start_assist","parking_assist","hill_descent_control","start_speed",
                    "charge_limit","low_power","timed_charging","charge_start","auto_sensor","headlight","display_units","range_algorithm","turn_sound","lock_expiry"};
            for(String key:priority)ordered.add(ScooterCommands.find(key));
            for(ScooterCommands.Feature f:ScooterCommands.catalog())if(!java.util.Arrays.asList(priority).contains(f.key))ordered.add(f);
            // Light controls only other models have; hidden unless the connected model maps them.
            ordered.addAll(ScooterCommands.oemOnly());
            for(ScooterCommands.Feature f:ordered){
                // Lock, PIN and proximity stay out of this list. Lab (experimental) controls get a row that shows only
                // where another model maps them normally; maximum_speed's row replaces the top speed card the same way.
                if(f.key.equals("lock")||f.key.equals("pin")||f.key.equals("proximity_key"))continue;
                ControlRow control=new ControlRow(f);rows.add(control);addRow(groupOf(f),control.card);rowId(f.key,control.card);
                // One Charge done by row follows the charging schedule's rows (the Layout Plan); its sheet holds the switch and the time.
                if(f.key.equals("charge_start")){
                    doneBy=new ChargeDoneRow(false,true);
                    addRow("Battery",doneBy.row.card);rowId(ControlsPages.CHARGE_DONE,doneBy.row.card);
                    extras.put(doneBy.row.card,new String[]{"Battery","charge done by finish charging deadline time"});
                    shownExtras.put(doneBy.row.card,new String[]{rowSearchWords(HubSearchTables.ROW_CHARGE_DONE_BY),doneByTitle()});
                }
            }
            // Lights page: a read-only first row says the front headlight is switched on the scooter itself.
            SettingLine headlight=new SettingLine(design.featureIcon("headlight"),T.mainRowHeadlight(),null);headlight.value.setText(T.mainRowHeadlightValue());
            headlight.line.setFocusable(true);headlight.line.setContentDescription(T.mainRowHeadlightDescription());
            headlightRow=headlight.card;LinearLayout lightsBody=bodies.get("Lights");
            if(lightsBody.getChildCount()>0){View line=new View(MainActivity.this);line.setBackgroundColor(design.raised);line.setTag(lightsBody.getChildAt(0));lightsBody.addView(line,0,new LinearLayout.LayoutParams(-1,design.dp(1)));}
            lightsBody.addView(headlightRow,0);extras.put(headlightRow,new String[]{"Lights","headlight front lamp power button"});
            clockLine=new SettingLine("history",M.mainRowClock(),null);
            clockSpinner=new Spinner();clockSpinner.setVisibility(idleAside());
            clockButton=pill(T.mainRowSync(),()->{if(scooterService!=null){scooterService.ble.syncClock();redraw();}});clockButton.setContentDescription(T.mainRowSyncDescription());
            // Sync beside the row's name while the name's longest word fits beside it, else under the name (a long
            // translation such as "Synchronisieren" at 1.4x would break "Scooter-Uhr" mid-word).
            // It also goes under when beside it the name would need more than two lines; under it the name has every line it needs.
            // The spinner's room is kept out of the decision and out of the name's width whether it shows or not
            // (INVISIBLE when idle, never GONE): a sync starting or ending never moves the pill or re-wraps the name.
            // Beside, it sits after the name, next to Sync; under the name, after Sync on Sync's line where both fit.
            LinearLayout clockWords=new Slot();clockWords.setGravity(Gravity.CENTER_VERTICAL);clockWords.setBaselineAligned(false);
            clockLine.line.removeView(clockLine.words);clockLine.name.setMaxLines(Integer.MAX_VALUE);
            clockWords.addView(clockLine.words,new LinearLayout.LayoutParams(0,-2,1));clockWords.addView(clockSpinner,rowSpinnerSize());
            clockLine.line.addView(new BannerBody(clockWords,clockLine.name,clockButton,10,true,CLOCK_SPINNER_ROOM_DP,clockSpinner,2),0,new LinearLayout.LayoutParams(0,-2,1));
            addRow("Battery",clockLine.card);extras.put(clockLine.card,new String[]{"Battery","sync scooter clock scheduled charging time timezone"});
            shownExtras.put(clockLine.card,new String[]{rowSearchWords(HubSearchTables.ROW_CLOCK_SYNC),T.mainRowClock()});
            scheduleTest=new ScheduleTestRow();addRow("Battery",scheduleTest.row.card);
            extras.put(scheduleTest.row.card,new String[]{"Battery","test scheduled charging check scooter clock schedule resume"});
            chargerLine=new SettingLine("battery",M.mainRowCharger(),null);chargerLine.chevron(MainActivity.this::showChargerEstimateChoice);
            chargerLine.line.setTag("estimate-charger-setting");chargerLine.value.setTag("estimate-charger-value");
            addRow("Battery",chargerLine.card);extras.put(chargerLine.card,new String[]{"Battery","charger for estimates automatic auto stock high speed charging time remaining"});
            shownExtras.put(chargerLine.card,new String[]{rowSearchWords(HubSearchTables.ROW_CHARGER),T.mainRowCharger()});
            chargeAlert=new ChargeAlertRow(false);lowAlert=new ChargeAlertRow(true);
            addRow("Battery",chargeAlert.row.card);extras.put(chargeAlert.row.card,new String[]{"Battery","charge alert battery alerts level reached full charged notify notification alarm sound"});
            shownExtras.put(chargeAlert.row.card,new String[]{rowSearchWords(HubSearchTables.ROW_CHARGE_ALERT),T.mainAlertCharge()});
            addRow("Battery",lowAlert.row.card);extras.put(lowAlert.row.card,new String[]{"Battery","low battery alert battery alerts notify notification alarm sound"});
            // Keep the scooter on while charging: models with a confirmed lock duration (KeepOnCharging); search finds it by its name.
            keepOnRow=new KeepOnRow();
            String keepOnGroup=groupOf(ScooterCommands.find("charge_limit"));
            addRow(keepOnGroup,keepOnRow.row.card);extras.put(keepOnRow.row.card,new String[]{keepOnGroup,M.chargingKeepOnRow().english()});
            shownExtras.put(keepOnRow.row.card,new String[]{T.chargingKeepOnRow()});
            // On Battery & charging it sits under the battery alerts, above Live charging (glued below Low battery alert).
            gluedBelow.put(lowAlert.row.card,keepOnRow.row.card);gluedTo.put(keepOnRow.row.card,lowAlert.row.card);
            // Live charging: every model, shown under the Battery section; search finds it by its shown name.
            chargeLive=new ChargeLiveRow();
            String batteryGroup=groupOf(ScooterCommands.find("charge_limit"));
            addRow(batteryGroup,chargeLive.row.card);extras.put(chargeLive.row.card,new String[]{batteryGroup,M.chargeLiveRow().english()});
            shownExtras.put(chargeLive.row.card,new String[]{T.chargeLiveRow()});
            SettingLine security=new SettingLine("shield",T.mainRowSecurity(),null);security.chevron(()->open(HubPages.SECURITY));
            addRow("Security",security.card);extras.put(security.card,new String[]{"Security","pin password proximity unlock pairing bluetooth bond security"});
            // Rename stays in More › My scooters (and Home's edit mode); the index's search still finds it here.
            SettingLine identity=new SettingLine("pencil",T.mainRenameTitle(),null);identity.chevron(MainActivity.this::renameScooter);nameValue=identity.value;
            addRow("Profile",identity.card);extras.put(identity.card,new String[]{"Profile","scooter name rename profile"});
            shownExtras.put(identity.card,new String[]{rowSearchWords(HubSearchTables.ROW_SCOOTER_NAME),T.mainRenameTitle()});
            shownExtras.put(headlightRow,new String[]{rowSearchWords(HubSearchTables.ROW_HEADLIGHT_INFO),T.mainRowHeadlight()});
            shownExtras.put(scheduleTest.row.card,new String[]{rowSearchWords(HubSearchTables.ROW_SCHEDULE_TEST),T.mainScheduleTestRow()});
            shownExtras.put(lowAlert.row.card,new String[]{rowSearchWords(HubSearchTables.ROW_LOW_ALERT),T.mainAlertLow()});
            shownExtras.put(security.card,new String[]{rowSearchWords(HubSearchTables.ROW_SECURITY_LINK),T.mainRowSecurity()});
            rowId(ScooterMenuLayout.HEADLIGHT_INFO,headlightRow);rowId(ScooterMenuLayout.CLOCK_SYNC,clockLine.card);
            rowId(ScooterMenuLayout.SCHEDULE_TEST,scheduleTest.row.card);rowId(ScooterMenuLayout.CHARGER,chargerLine.card);rowId(ScooterMenuLayout.CHARGE_ALERT,chargeAlert.row.card);
            rowId(ScooterMenuLayout.LOW_ALERT,lowAlert.row.card);rowId(ScooterMenuLayout.SECURITY_LINK,security.card);rowId(ScooterMenuLayout.SCOOTER_NAME,identity.card);
            rowId(ScooterMenuLayout.TOP_SPEED,topSpeed.card);rowId(ControlsPages.CHARGE_LIVE,chargeLive.row.card);
            // Maintenance: a page of its own (Service › Maintenance reminders); the index's search still finds its row.
            LinearLayout maintenanceSection=column();TextView maintenanceLabel=design.sectionLabel(T.maintenanceTitle());maintenanceSection.addView(maintenanceLabel);
            LinearLayout maintenanceBody=design.groupCard();maintenanceSection.addView(maintenanceBody);
            sections.put(MaintenanceScreen.SECTION,maintenanceSection);bodies.put(MaintenanceScreen.SECTION,maintenanceBody);labels.put(MaintenanceScreen.SECTION,maintenanceLabel);if(spec.search)view.addView(maintenanceSection);
            SettingLine maintenanceLine=new SettingLine("gear",T.maintenanceRow(),null);maintenanceLine.chevron(()->open(HubPages.SERVICE_MAINTENANCE));maintenanceValue=maintenanceLine.value;
            maintenanceLine.line.setTag(MaintenanceScreen.ROW);
            addRow(MaintenanceScreen.SECTION,maintenanceLine.card);extras.put(maintenanceLine.card,new String[]{MaintenanceScreen.SECTION,MaintenanceScreen.NO_WORDS});
            shownExtras.put(maintenanceLine.card,new String[]{rowSearchWords(HubSearchTables.ROW_MAINTENANCE),T.maintenanceRow()});
            rowId(MaintenanceScreen.ROW,maintenanceLine.card);
            // Line lights and Star lights replaced the zones row: the index's search finds their links by its words.
            if(spec.search)for(String target:ControlsPages.SEARCHED_LINKS){
                String section=groupOf(ScooterCommands.find(ControlsPages.spec(target).rows.get(0)));View card=linkCard(target);
                // Each family's own words, its title among them (#404 review): "star" doesn't list Line lights.
                addRow(section,card);extras.put(card,new String[]{section,HubSearchTables.pageWords(target)});
                // And the zones row's translated words (main_search_zones) in another language, as Hub search (#404 review, P3 3); shownWords drops them for a query naming only the other family.
                Msg zones=HubText.lightZonesSearchWords();String zonesShown=zones.render();
                shownExtras.put(card,zonesShown.equals(zones.english())?new String[]{HubText.rowTitle(target).render()}:new String[]{HubText.rowTitle(target).render(),zonesShown});searchLinks.put(card,target);
            }
            // The Layout Plan's cards (ControlsPages.cards): the rows, then the sub-page links in a card of their own under
            // them; Battery & charging's HISTORY card stands alone between its CHARGING rows and the rest.
            java.util.List<java.util.List<String>> cardRows=spec.search?java.util.Collections.<java.util.List<String>>emptyList():ControlsPages.cards(spec);
            ChargeHistoryCard historyCard=null;
            for(java.util.List<String> ids:cardRows){
                // The plan's CHARGING label over Battery & charging's first card (the rows above HISTORY).
                if(HubPages.BATTERY.equals(spec.page)&&ids==cardRows.get(0)&&!ids.contains(ControlsPages.CHARGE_HISTORY))
                    view.addView(design.sectionLabel(DashboardConfig.chargingLabel()));
                if(ids.size()==1&&ControlsPages.CHARGE_HISTORY.equals(ids.get(0))){
                    view.addView(design.sectionLabel(RidesScreen.historyLabel()));
                    historyCard=new ChargeHistoryCard(MainActivity.this,design,()->open(HubPages.BATTERY_HISTORY));
                    // A tag of its own: the page's Charge history & recordings link row carries "hub-link-" (owner, Nov 17 2026),
                    // and the walks that open a sub-page by its link want exactly one row to it.
                    historyCard.card.setTag(ChargeHistoryCard.TAG);
                    view.addView(historyCard.card);continue;
                }
                LinearLayout body=design.groupCard();cardBodies.add(body);
                for(String id:ids){
                    String target=ControlsPages.linkTarget(id);
                    if(target!=null){place(body,linkRow(target));continue;}
                    if(ControlsPages.USABLE_ENERGY.equals(id)){place(body,usableEnergyRow());continue;}
                    View card=rowViews.get(id);if(card==null)continue;
                    place(body,card);View done=gluedBelow.get(card);if(done!=null)place(body,done);
                    // Any control may be a Lab try on some model (ModelRegistry.experimental): each gets an entry, shown by labOffered.
                    for(ControlRow control:rows)if(control.card==card){View entry=labEntry(control.feature);labEntries.put(id,entry);place(body,entry);}
                }
                LinearLayout.LayoutParams params=new LinearLayout.LayoutParams(-1,-2);
                // Cards in a run sit 10 dp apart; after the HISTORY card its own bottom margin keeps the gap.
                if(!cardBodies.isEmpty()&&cardBodies.size()>1&&view.getChildAt(view.getChildCount()-1)==cardBodies.get(cardBodies.size()-2))params.topMargin=design.dp(10);
                view.addView(body,params);
            }
            history=historyCard;
            pageBody=cardBodies.isEmpty()?null:cardBodies.get(0);
            linksBody=cardBodies.size()>1?cardBodies.get(cardBodies.size()-1):null;
            // No icon tiles where the plan draws none (Battery & charging): the names start at the card's padding.
            if(!ControlsPages.iconTiles(spec.page))for(LinearLayout body:cardBodies)
                for(int i=0;i<body.getChildCount();i++){SettingLine line=settingLine(body.getChildAt(i));if(line!=null)line.bare();}
            // The Controls pages' tiles are the plan's raised squares with an accent-text glyph.
            if(ControlsPages.raisedTiles(spec.page))for(LinearLayout body:cardBodies)
                for(int i=0;i<body.getChildCount();i++){SettingLine line=settingLine(body.getChildAt(i));if(line!=null)line.raise();}
            emphasizeLimit();
            search.addTextChangedListener(new TextWatcher(){public void beforeTextChanged(CharSequence s,int start,int count,int after){}public void onTextChanged(CharSequence s,int start,int before,int count){query=s.toString();applyFilter();}public void afterTextChanged(Editable text){}});
            applyFilter();
        }
        /** A row's shown search words; a light link's shared zones words drop out when the query names only the other family (HubSearch.otherFamilyOnly, #404 review). */
        private String[] shownWords(View card,String query){
            String[] shown=shownExtras.get(card);String linked=searchLinks.get(card);
            return shown!=null&&shown.length>1&&linked!=null&&HubSearch.otherFamilyOnly(linked,query)?new String[]{shown[0]}:shown;
        }
        /**
         * Battery & charging's Charge limit shows its value semibold in the text colour, as the Layout Plan draws it
         * ("90 %"); a muted name (blocked or last seen) keeps the value muted. Again on each refresh.
         */
        private void emphasizeLimit(){
            if(ControlsPages.iconTiles(spec.page))return;
            for(ControlRow control:rows)if(control.feature.key.equals("charge_limit")&&control.card.getParent()!=null){
                control.value.setTextColor(control.name.getCurrentTextColor()==design.text?design.text:design.muted);
                control.value.setTypeface(design.semibold());
            }
        }
        /** Moves a row into one of the page's cards (out of its section body, whose divider stays behind), with a divider before it. */
        private void place(LinearLayout body,View card){
            if(card.getParent() instanceof ViewGroup)((ViewGroup)card.getParent()).removeView(card);
            if(body.getChildCount()>0){View line=new View(MainActivity.this);line.setBackgroundColor(design.raised);line.setTag(card);body.addView(line,new LinearLayout.LayoutParams(-1,design.dp(1)));}
            body.addView(card);
        }
        /** A row that opens one of this page's sub-pages. */
        private View linkRow(String target){View card=linkCard(target);links.put(card,target);return card;}
        /**
         * Battery & charging's Usable ride energy row (ControlsPages.USABLE_ENERGY), with the Experimental tag after its
         * name as the Layout Plan draws it; it opens Estimates & charger, where the panel is.
         */
        private View usableEnergyRow(){
            String name=DashboardScreen.usableEnergyTitle();
            SettingLine row=new SettingLine("battery",name,null);row.tag(HubText.experimentalBadge().toString());
            row.chevron(()->open(HubPages.BATTERY_ESTIMATES));
            row.line.setContentDescription(HubText.experimentalRowDescription(name));row.line.setTag("battery-usable-energy-row");
            rowId(ControlsPages.USABLE_ENERGY,row.card);return row.card;
        }
        private View linkCard(String target){
            SettingLine link=new SettingLine(linkIcon(target),HubText.rowTitle(target),null);link.chevron(()->open(target));
            link.line.setTag("hub-link-"+target);return link.card;
        }
        private String linkIcon(String page){
            switch(page){
                case HubPages.CONTROLS_ASSISTS:return design.featureIcon("hill_start_assist");
                case HubPages.CONTROLS_LIMITS:return "speed";
                case HubPages.BATTERY_MODES:case HubPages.BATTERY_ESTIMATES:return "battery";
                // The chart its Charge recordings row draws, not the light pages' star (#387 review).
                case HubPages.BATTERY_HISTORY:return "chart";
                default:return "star";
            }
        }
        /**
         * A control the Lab tries on this model, where it is not mapped as an ordinary row: an "Experimental" entry that
         * opens its test (none becomes a one-tap toggle here).
         */
        private View labEntry(ScooterCommands.Feature feature){
            SettingLine entry=new SettingLine(design.featureIcon(feature.key),feature.label(),null);
            // The badge follows the name on its line where both fit, and sits under the name otherwise (SettingLine.tag).
            entry.tag(HubText.experimentalBadge().toString());entry.chevron(()->open(HubPages.SERVICE_EXPERIMENTAL,HubNav.Args.inspect(feature.key)));
            entry.line.setContentDescription(HubText.experimentalRowDescription(feature.label()));
            entry.line.setTag("hub-experimental-"+feature.key);return entry.card;
        }
        /** A row id this page would show now (a link's page counts it): an ordinary row or its Experimental entry; hand-built rows count as shown. */
        private boolean rowShown(String id,java.util.List<String> lab){
            View card=rowViews.get(id);
            for(ControlRow row:rows)if(row.card==card)return rowOffered(id)||id.equals("maximum_speed")&&topSpeedCard()||labOffered(id,lab);
            return true;
        }
        /**
         * The HISTORY card's charges: loaded off the main thread from the saved charge recordings when the page opens,
         * and again when the scooter changes, a recording ends or the app comes back, so a finished charge shows up.
         */
        private void refreshHistory(){
            if(history==null||historyLoading)return;
            String profile=scooterService==null||scooterService.profiles==null||scooterService.profiles.active()==null?"":scooterService.profiles.active().id;
            // Each return to the app loads again (resumes): a charge recorded wholly in the background then shows up.
            String key=profile+"|"+(scooterService!=null&&scooterService.isChargeRecording())+"|"+resumes;
            if(key.equals(historyKey))return;
            if(historyKey==null&&SystemClock.uptimeMillis()<historyRetryAt)return;
            historyKey=key;
            if(scooterService==null||profile.isEmpty()){showHistory(false,null);return;}
            historyLoading=true;
            // No answer (maintenance, a read error, the scooter changed mid-load) is not "no recordings": the card says it
            // could not load them, as the Charge history dialog does, and forgets the key so a later refresh loads again.
            if(!scooterService.loadChargeRecordings(0,sessions->{historyLoading=false;if(destroyed)return;
                    // The scooter changed mid-load (the service answers null then too): load the new scooter's at once,
                    // not "Could not load recordings." and a 5 s wait.
                    String now=scooterService==null||scooterService.profiles==null||scooterService.profiles.active()==null?"":scooterService.profiles.active().id;
                    if(sessions==null&&!key.startsWith(now+"|")){if(key.equals(historyKey))historyKey=null;refreshHistory();return;}
                    if(sessions==null)historyFailed(key);showHistory(sessions==null,sessions);}))
                {historyLoading=false;historyFailed(key);showHistory(true,null);}
        }
        private void historyFailed(String key){if(key.equals(historyKey))historyKey=null;historyRetryAt=SystemClock.uptimeMillis()+5000;}
        private void showHistory(boolean failed,java.util.List<ChargeSessionStore.HistorySession> sessions){
            ArrayList<ChargeHistoryBars.Charge> charges=new ArrayList<>();
            if(sessions!=null)for(ChargeSessionStore.HistorySession session:sessions)charges.add(ChargeHistoryBars.of(session));
            String line=ChargeHistoryDialog.historyCardLine(ChargeHistoryBars.line(failed,charges),ChargeHistoryBars.last(charges));
            history.show(charges,line,labelValue(HubText.rowTitle(HubPages.BATTERY_HISTORY).render(),line));
        }
        private void refreshMaintenance(){
            MaintenanceView.Summary summary=MaintenanceScreen.summary(scooterService);
            String value=MaintenanceScreen.rowValue(summary);
            if(!value.contentEquals(maintenanceValue.getText()))maintenanceValue.setText(value);
            maintenanceValue.setTextColor(summary!=null&&summary.dot()?design.accent:design.muted);
        }
        private void rowId(String id,View card){rowViews.put(id,card);rowIds.put(card,id);}
        /** The row's id, a "Done by" row answering for its parent's. */
        private String idOf(View card){return rowIds.get(gluedTo.containsKey(card)?gluedTo.get(card):card);}
        /** The index's subject list: hidden while search shows results. */
        void indexList(View list){indexList=list;applyFilter();}
        private String groupOf(ScooterCommands.Feature f){
            if(f.key.startsWith("line_"))return "Line lights";if(f.key.startsWith("star_"))return "Star lights";
            if(f.key.equals("headlight")||f.key.equals("auto_sensor")||ScooterCommands.oemOnly(f.key))return "Lights";
            return f.group.equals("Ride")?"Ride":f.group.equals("Battery")?"Battery":f.group.equals("Security")?"Security":"Dashboard & sound";
        }
        private void addRow(String group,View child){LinearLayout body=bodies.get(group);if(body.getChildCount()>0){View line=new View(MainActivity.this);line.setBackgroundColor(design.raised);line.setTag(child);body.addView(line,new LinearLayout.LayoutParams(-1,design.dp(1)));}body.addView(child);}
        private void applyFilter(){
            String needle=normalize(query);boolean searching=spec.search&&!needle.isEmpty();int count=0;
            java.util.List<String> lab=modelLab();
            java.util.HashSet<String> visible=new java.util.HashSet<>();
            for(ControlRow row:rows){String group=groupOf(row.feature);boolean match=rowOffered(row.feature.key)&&(searching?row.haystack.contains(needle)||row.matchesShown(query):spec.includes(row.feature.key));row.card.setVisibility(match?View.VISIBLE:View.GONE);if(match){count++;visible.add(group);}}
            for(Map.Entry<View,String[]> e:extras.entrySet()){
                String[] metadata=e.getValue();
                boolean match=e.getKey()==clockLine.card&&!offered(KEY_CLOCK_SYNC)||e.getKey()==scheduleTest.row.card&&!scheduleTestOffered()?false:searching?normalize(metadata[1]).contains(needle)||StatsLabels.matchesShown(query,shownWords(e.getKey(),query)):spec.includes(idOf(e.getKey()));
                if("charge-done-by".equals(e.getKey().getTag())&&!chargeDoneOffered()||"charge-alert".equals(e.getKey().getTag())&&!chargeAlertsOffered())match=false;
                if(e.getKey()==keepOnRow.row.card&&!keepOnOffered())match=false;
                String linked=searchLinks.get(e.getKey());if(linked!=null&&!ControlsPages.linkShown(linked,id->rowShown(id,lab)))match=false;
                e.getKey().setVisibility(match?View.VISIBLE:View.GONE);if(match){count++;visible.add(metadata[0]);}
            }
            boolean speed=topSpeedCard()&&(searching?TOP_SPEED_WORDS.contains(needle)||StatsLabels.matchesShown(query,rowSearchWords(HubSearchTables.ROW_TOP_SPEED),T.mainSpeedTitle()):spec.topSpeed);
            topSpeed.card.setVisibility(speed?View.VISIBLE:View.GONE);if(speed)count++;
            for(Map.Entry<String,View> e:labEntries.entrySet())e.getValue().setVisibility(labOffered(e.getKey(),lab)?View.VISIBLE:View.GONE);
            // A sub-page's link shows only while that page has a row or an Experimental entry to show.
            for(Map.Entry<View,String> e:links.entrySet())e.getKey().setVisibility(ControlsPages.linkShown(e.getValue(),id->rowShown(id,lab))?View.VISIBLE:View.GONE);
            for(Map.Entry<String,LinearLayout> e:sections.entrySet()){
                e.getValue().setVisibility(visible.contains(e.getKey())?View.VISIBLE:View.GONE);
                hideDividers(bodies.get(e.getKey()));
            }
            // A page's card shows only while a row in it does: no empty strip on a model without any of its rows (#387 review).
            if(pageBody!=null)pageBody.setVisibility(hideDividers(pageBody)?View.VISIBLE:View.GONE);
            if(linksBody!=null)linksBody.setVisibility(hideDividers(linksBody)?View.VISIBLE:View.GONE);
            for(LinearLayout body:cardBodies)if(body!=pageBody&&body!=linksBody)body.setVisibility(hideDividers(body)?View.VISIBLE:View.GONE);
            results.setVisibility(searching?View.VISIBLE:View.GONE);results.setText(count==0?T.mainSearchNone():T.mainSearchResults(count,count));
            if(indexList!=null)indexList.setVisibility(searching?View.GONE:View.VISIBLE);
        }
        /** A divider shows only between two shown rows (each divider's tag is the row after it). True when a row shows. */
        private boolean hideDividers(LinearLayout body){
            boolean hasVisible=false;
            for(int i=0;i<body.getChildCount();i++){View child=body.getChildAt(i);if(child.getTag() instanceof View)child.setVisibility(hasVisible&&((View)child.getTag()).getVisibility()==View.VISIBLE?View.VISIBLE:View.GONE);else if(child.getVisibility()==View.VISIBLE)hasVisible=true;}
            return hasVisible;
        }
        @Override public boolean busy(){return !query.isEmpty();}
        // The controls rules are MainActivity's (Hub search shares them); these keep the names validations call on this screen.
        private boolean offered(String key){return MainActivity.this.offered(key);}
        private boolean topSpeedCard(){return MainActivity.this.topSpeedCard();}
        private boolean rowOffered(String key){return MainActivity.this.rowOffered(key);}
        private boolean labOffered(String key,java.util.List<String> lab){return MainActivity.this.labOffered(key,lab);}
        private java.util.List<String> modelLab(){return MainActivity.this.modelLab();}
        /** A row by its id for search's result (Charge done by: its one row, when shown); a Lab try's Experimental entry when that shows instead. */
        @Override public View anchor(String id){
            if(HubSearchTables.ROW_CHARGE_DONE_BY.equals(id))return doneBy!=null&&doneBy.row.card.getVisibility()==View.VISIBLE?doneBy.row.card:null;
            View card=rowViews.get(id),lab=labEntries.get(id);
            if(lab!=null&&lab.getVisibility()==View.VISIBLE&&(card==null||card.getVisibility()!=View.VISIBLE))return lab;
            return card;
        }
        @Override public boolean back(){
            if(!query.isEmpty()){search.setText("");return true;}
            return false;
        }
        @Override public View view(){return view;}
        @Override public void close(){if(controlDialog!=null){controlDialog.dismiss();controlDialog=null;}closeChargeDoneSheet();choiceSheet=null;if(inviteSheet!=null){inviteSheet.dismiss();inviteSheet=null;}}
        /**
         * The invite banner (ChargeInvite): the chart in an accent tile, "Help improve your charge time estimate" with its
         * second line, and an X. The card opens the sheet that explains it (ChargeInviteSheet); the X hides it for good.
         * A card on the page's surface, not a tinted status banner: it suggests, it doesn't warn.
         */
        private LinearLayout chargeInviteBanner(){
            // The chart tile gives way when a word of the title or its line wouldn't fit whole beside it (a narrow window at
            // large text; #538 review, F03): the words then take its room, and no word is broken.
            View[] tileView={null};TextView[] wordViews={null,null};
            LinearLayout card=new LinearLayout(MainActivity.this){
                @Override protected void onMeasure(int widthSpec,int heightSpec){
                    if(tileView[0]!=null&&wordViews[0]!=null&&MeasureSpec.getMode(widthSpec)!=MeasureSpec.UNSPECIFIED){
                        int room=MeasureSpec.getSize(widthSpec)-getPaddingLeft()-getPaddingRight()-design.dp(48)-design.dp(48);
                        int fits=widestWord(wordViews[0])<=room&&widestWord(wordViews[1])<=room?View.VISIBLE:View.GONE;
                        if(tileView[0].getVisibility()!=fits)tileView[0].setVisibility(fits);
                    }
                    super.onMeasure(widthSpec,heightSpec);
                }
            };
            card.setOrientation(LinearLayout.HORIZONTAL);card.setGravity(Gravity.CENTER_VERTICAL);card.setTag(ChargeInvite.TAG_BANNER);
            card.setPaddingRelative(design.dp(14),design.dp(10),design.dp(4),design.dp(10));card.setMinimumHeight(design.dp(64));
            card.setBackground(new android.graphics.drawable.RippleDrawable(ColorStateList.valueOf(Ui.withAlpha(design.accent,40)),design.shape(design.surface,20,0),null));
            LinearLayout.LayoutParams tile=new LinearLayout.LayoutParams(design.dp(36),design.dp(36));tile.setMarginEnd(design.dp(12));
            View chart=design.iconSquare("chart",design.accentText);
            card.addView(chart,tile);tileView[0]=chart;
            LinearLayout words=column();
            TextView title=design.text(HubText.chargeInviteTitle(),14,true);title.setTypeface(design.semibold());words.addView(title);
            TextView body=design.caption(HubText.chargeInviteBody().render());body.setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP,12.5f*design.textScale);
            body.setPadding(0,design.dp(3),0,0);words.addView(body);
            wordViews[0]=title;wordViews[1]=body;
            card.addView(words,new LinearLayout.LayoutParams(0,-2,1));
            FrameLayout hide=new FrameLayout(MainActivity.this);hide.setTag(ChargeInvite.TAG_HIDE);
            android.graphics.drawable.GradientDrawable disc=new android.graphics.drawable.GradientDrawable();disc.setShape(android.graphics.drawable.GradientDrawable.OVAL);disc.setColor(android.graphics.Color.TRANSPARENT);
            hide.setBackground(new android.graphics.drawable.RippleDrawable(ColorStateList.valueOf(Ui.withAlpha(design.accent,40)),null,disc));
            hide.addView(design.icon("close",16,design.muted),new FrameLayout.LayoutParams(design.dp(16),design.dp(16),Gravity.CENTER));
            hide.setContentDescription(HubText.chargeInviteHide().render());hide.setClickable(true);hide.setFocusable(true);
            hide.setOnClickListener(v->{
                // Committed: a process ending right after the tap can't bring it back.
                preferences.edit().putString(ChargeInvite.KEY,ChargeInvite.DISMISSED).commit();
                refreshInvite(true);
            });
            card.addView(hide,new LinearLayout.LayoutParams(design.dp(48),design.dp(48)));
            card.setClickable(true);card.setFocusable(true);
            card.setOnClickListener(v->{
                if(inviteSheet!=null&&inviteSheet.isShowing())return;
                inviteSheet=ChargeInviteSheet.show(MainActivity.this,preferences);
            });
            return card;
        }
        /** The width of a view's widest word in its own paint and size (the room the invite banner keeps for it). */
        private int widestWord(TextView view){
            CharSequence text=view.getText();float widest=0;int start=0;
            for(int i=0;i<=text.length();i++){
                if(i<text.length()&&!Character.isWhitespace(text.charAt(i)))continue;
                if(i>start)widest=Math.max(widest,view.getPaint().measureText(text,start,i));
                start=i+1;
            }
            return (int)Math.ceil(widest);
        }
        /** Whether the invite shows now: a scooter is chosen and the person hasn't closed it or sent recordings (ChargeInvite.shows). */
        private boolean chargeInviteShows(){
            boolean chosen=scooterService!=null&&scooterService.profiles!=null&&scooterService.profiles.active()!=null;
            Object stored;try{stored=preferences.getAll().get(ChargeInvite.KEY);}catch(RuntimeException unreadable){stored=null;}
            return ChargeInvite.shows(chosen,stored);
        }
        /** Shows or hides the invite as its rule says now; glides the page under it unless the caller says it moves rows itself. */
        private void refreshInvite(boolean glides){
            if(invite==null)return;
            Motion.reveal(glides?Motion.pageOf(invite):null,invite,chargeInviteShows(),steadyRows());
        }
        /** The EU models note shows for the connected scooter: it applies to its model and this saved scooter hasn't dismissed it. */
        private boolean euModelsNoteShows(BleController ble){
            ScooterProfiles.Profile p=ble==null?null:ble.profile();
            return p!=null&&EuModelsNote.shows(ble.regionLimitedBanner(),p.id,
                    EuModelsNote.dismissed(ble.simulating(),preferences.getBoolean(EuModelsNote.key(p.id),false),euNotesHiddenInSimulation.contains(p.id)));
        }
        /**
         * The note's ×: remembered for this saved scooter (committed, so a process ending right after the tap can't bring it
         * back); while simulating, only for this session (EuModelsNote.stored), never in the real scooter's preferences.
         */
        private void dismissEuModelsNote(){
            BleController ble=scooterService==null?null:scooterService.ble;ScooterProfiles.Profile p=ble==null?null:ble.profile();
            if(p!=null&&EuModelsNote.stored(ble.simulating()))preferences.edit().putBoolean(EuModelsNote.key(p.id),true).commit();
            else if(p!=null)euNotesHiddenInSimulation.add(p.id);
            refresh();
        }
        /** The page's sections other than its banners: they glide as a banner comes or goes, their insides unchanged. */
        private View[] steady=new View[0];
        private View[] steadyRows(){
            if(steady.length+(invite==null?4:5)==view.getChildCount())return steady;
            java.util.List<View> rows=new java.util.ArrayList<>();
            for(int i=0;i<view.getChildCount();i++){View child=view.getChildAt(i);if(child!=banner&&child!=readOnlyBanner&&child!=euBanner&&child!=testBanner&&child!=invite)rows.add(child);}
            return steady=rows.toArray(new View[0]);
        }
        @Override public void refresh(){
            refreshMaintenance();
            for(ControlRow row:rows)row.refresh();emphasizeLimit();
            if(doneBy!=null)doneBy.refresh();refreshHistory();
            scheduleTest.refresh();topSpeed.refresh();chargeAlert.refresh();lowAlert.refresh();chargeLive.refresh();
            keepOnRow.refresh();
            BleController ble=scooterService==null?null:scooterService.ble;boolean ready=ble!=null&&ble.ready();
            boolean connecting=ble!=null&&!ready&&(ble.connected()||ble.state()==BleController.State.CONNECTING||ble.state()==BleController.State.AUTHENTICATING
                    ||ble.state()==BleController.State.SCANNING||ble.state()==BleController.State.WAITING);
            // Rows follow the model's decisions; re-filter when the set of mapped controls changes.
            StringBuilder offered=new StringBuilder();for(ControlRow row:rows)offered.append(rowOffered(row.feature.key)?'1':'0');offered.append(offered("clock_sync")?'1':'0').append(topSpeedCard()?'1':'0').append(scheduleTestOffered()?'1':'0').append(chargeAlertsOffered()?'1':'0');
            java.util.List<String> lab=modelLab();for(String key:labEntries.keySet())offered.append(labOffered(key,lab)?'1':'0');
            offered.append(keepOnOffered());
            for(String target:searchLinks.values())offered.append(ControlsPages.linkShown(target,id->rowShown(id,lab))?'1':'0');
            for(String target:links.values())offered.append(ControlsPages.linkShown(target,id->rowShown(id,lab))?'1':'0');
            boolean refilter=!offered.toString().equals(offeredKeys);
            // The banners fade in and out while the page below glides (Motion.reveal), only when one comes or goes. A
            // re-filter in the same refresh moves rows by itself, so then they change instantly, as before.
            // On a stacked page (Battery, Security) the parts below glide with it: the root is the whole page.
            ViewGroup glide=refilter?null:Motion.pageOf(banner);View[] still=steadyRows();
            Motion.reveal(glide,banner,!ready,still);
            // Two words keep it clear the grey values are not live; the Connect pill says the rest.
            bannerText.setText(connecting?T.bleStatusConnecting():T.mainControlsLastSeen());
            bannerAction.setVisibility(connecting||ControlsPages.CONNECT_ABOVE.contains(spec.page)?View.GONE:View.VISIBLE);
            Motion.reveal(glide,readOnlyBanner,ble!=null&&ble.limitedBanner(),still);
            Motion.reveal(glide,euBanner,euModelsNoteShows(ble),still);
            java.util.List<TestJournal.Entry> unfinished=ble==null?java.util.Collections.<TestJournal.Entry>emptyList():ble.unresolvedTests();
            boolean recordsLost=ble!=null&&!ble.testRecordsHealthy();
            int elsewhere=ble==null?0:ble.unresolvedTestsElsewhere(),orphaned=ble==null?0:ble.orphanedTests().size();
            boolean testing=ble!=null&&ble.testing();
            boolean reviewNeeded=recordsLost||!unfinished.isEmpty()||elsewhere>0||orphaned>0||testing;
            Motion.reveal(glide,testBanner,reviewNeeded,still);
            if(reviewNeeded){
                String text=recordsLost?T.mainTestRecordsUnavailable()
                        :!unfinished.isEmpty()?(unfinished.get(0).isTry()
                                ?(unfinished.size()>1?T.mainTestTryMore(ScooterCommands.find(unfinished.get(0).feature).label(),Fmt.integer(unfinished.size()-1)):T.mainTestTry(ScooterCommands.find(unfinished.get(0).feature).label()))
                                :(unfinished.size()>1?T.mainTestTestMore(ScooterCommands.find(unfinished.get(0).feature).label(),Fmt.integer(unfinished.size()-1)):T.mainTestTest(ScooterCommands.find(unfinished.get(0).feature).label())))
                        :orphaned>0?T.mainTestRemoved()
                        :elsewhere>0?T.mainTestAnother()
                        :ble.guidedTest()!=null&&ble.guidedTest().keeps()?T.mainTestTrying(inSentence(ScooterCommands.find(ble.guidedTest().feature))):T.mainTestInProgress();
                if(!text.contentEquals(testBannerText.getText()))testBannerText.setText(text);
                testReviewAction.setContentDescription(recordsLost?T.mainTestReviewRecords():testing?T.mainTestReviewSetting():!unfinished.isEmpty()&&unfinished.get(0).isTry()?T.mainTestReviewTry():T.mainControlsReviewUnfinished());
            }
            // Identify comes with the banner: an unidentified model's scan reads its Model ID, a conflicting one's reads it again.
            Motion.reveal(glide,identifyAction,ble!=null&&ble.limitedBanner(),still);
            if(invite!=null)Motion.reveal(glide,invite,chargeInviteShows(),still);
            if(refilter){offeredKeys=offered.toString();applyFilter();}
            boolean clockPending=ble!=null&&"clock_sync".equals(ble.pending());
            CapabilityResolver.Decision clockDecision=ble==null?null:ble.decision("clock_sync");
            boolean clockReady=clockDecision!=null&&(clockDecision.available()||clockDecision.blockedByRide());clockButton.setEnabled(clockReady);
            clockLine.name.setTextColor(clockReady?design.text:design.muted);
            // Results are row state: a spinner while sending, then "Sent 14:02" (no clock readback exists) or a short failure.
            clockSpinner.setVisibility(clockPending?View.VISIBLE:idleAside());
            String clock=ble==null?null:ble.commandResults().get("clock_sync");String chip=clockPending?null:resultChip(ble,"clock_sync");
            long sent=ble==null?0:ble.commandResultTime("clock_sync");
            boolean accepted=!clockPending&&clock!=null&&clock.startsWith("Accepted")&&sent>0;
            clockLine.value.setText(accepted?T.mainRowClockValue(DisplayTime.clock(MainActivity.this,preferences,sent)):chip!=null?chip:"");
            clockLine.value.setTextColor(chip!=null&&!accepted?design.danger:design.muted);
            clockLine.line.setContentDescription(clockPending?T.mainRowClockSending():accepted?T.mainRowClockSent(DisplayTime.clock(MainActivity.this,preferences,sent)):chip!=null?T.mainRowClockChip(chip):T.mainRowClock());
            ScooterProfiles.Profile profile=scooterService==null?null:scooterService.profiles.active();nameValue.setText(profile==null?T.mainRowNameNotSet():profile.name);
            boolean chargerEditable=profile!=null&&scooterService.chargerChoosable();
            if(profile!=null)nameValue.setText(profile.shownName());
            chargerLine.line.setEnabled(chargerEditable);chargerLine.name.setTextColor(chargerEditable?design.text:design.muted);
            // Name the family estimates actually use, and why when it is not the saved choice.
            ScooterService.ChargerBasis basis=scooterService==null?ScooterService.ChargerBasis.UNKNOWN:scooterService.chargerBasis();
            ChargeSessionStore.Charger effective=scooterService==null?null:scooterService.effectiveChargeCharger();
            String family=effective==ChargeSessionStore.Charger.HIGH_SPEED?T.mainRowHighSpeed():T.mainRowStock();
            // Locked only for a recording label the owner chose; an automatic recording's detected label reads as detected.
            boolean chargerLocked=scooterService!=null&&!scooterService.chargerChoosable();
            boolean detectedFamily=basis==ScooterService.ChargerBasis.DETECTED||basis==ScooterService.ChargerBasis.RECORDING&&!chargerLocked;
            // "Auto ·" only under a saved Auto (HubText.chargerAutoFamily): detection can relabel an automatic recording over
            // an explicit setting, and then the row names the family in use and says it was detected, never "Auto".
            boolean autoFamily=HubText.chargerAutoFamily(detectedFamily,scooterService!=null&&scooterService.chargeCharger()==null);
            chargerLine.value.setText(effective==null?T.mainRowAutomatic():autoFamily?T.mainRowAutoFamily(family):family);
            chargerLine.setSub(basis==ScooterService.ChargerBasis.RECORDING&&chargerLocked?T.mainRowRecordingLabel()
                    :detectedFamily?T.mainRowDetected()
                    :chargerLocked?T.mainRowStopRecording():null);
            if(choiceSheet!=null)choiceSheet.refresh();
        }
    }
    /**
     * Settings rows show only controls this model has a known encoding for (UT5 MAX: all; a profile that
     * has never connected: all, unavailable). The range
     * estimate row is Volt's own source choice, so it always shows. (The scooter pages and search share these rules.)
     */
    private boolean offered(String key){
        BleController ble=scooterService==null?null:scooterService.ble;
        if(!key.equals("clock_sync")&&ScooterCommands.find(key).experimental)return ordinaryOemRow(key);
        return ble==null||key.equals("range_algorithm")||ble.controlOffered(key);
    }
    /** The UT5 MAX top speed card (four fixed choices); another model's maximum speed table is an ordinary row. */
    private boolean topSpeedCard(){return offered("maximum_speed")&&oemVariant("maximum_speed")==null;}
    private boolean rowOffered(String key){return key.equals("maximum_speed")?offered(key)&&oemVariant(key)!=null:offered(key);}
    /**
     * More's Experimental controls lists the control for this model (its Lab list and experimentalDecision, exactly as
     * MoreScreen.refreshLab builds it), and it is not an ordinary row on its page (ControlsPages.labEntryShown). The
     * scooter pages' Experimental entries and Hub search share this rule.
     */
    private boolean labOffered(String key){return labOffered(key,modelLab());}
    private boolean labOffered(String key,java.util.List<String> lab){
        if(scooterService==null)return false;
        boolean ordinary=rowOffered(key)||key.equals("maximum_speed")&&topSpeedCard();
        return ControlsPages.labEntryShown(ordinary,lab.contains(key),!ordinary&&lab.contains(key)&&scooterService.ble.experimentalDecision(key).experimental());
    }
    private String labModel="";private java.util.List<String> labKeys=java.util.Collections.emptyList();
    /** The model's Lab list (ModelRegistry.experimental), rebuilt when the model changes, as MoreScreen keeps it. */
    private java.util.List<String> modelLab(){
        if(scooterService==null)return java.util.Collections.emptyList();
        DeviceDescriptor d=scooterService.ble.descriptor();ModelRegistry.Resolution r=ModelRegistry.resolve(d);
        String model=r.layer+"|"+r.matchedPrefix+"|"+r.conflict+"|"+d.rulePid()+"|"+d.pidSource();
        if(!model.equals(labModel)){labModel=model;labKeys=ModelRegistry.experimental(d);}
        return labKeys;
    }
    /**
     * A hand-built row's search words in the current language (main_search_*, volt:purpose "search keywords"): the
     * scooter pages' search and Hub search both match them. Null for a row with none (Live charging: its name only).
     */
    private static String rowSearchWords(String row){
        switch(row){
            case HubSearchTables.ROW_CHARGE_DONE_BY:return T.mainSearchDoneBy();
            case HubSearchTables.ROW_CLOCK_SYNC:return T.mainSearchClock();
            case HubSearchTables.ROW_CHARGER:return T.mainSearchCharger();
            case HubSearchTables.ROW_CHARGE_ALERT:return T.mainSearchChargeAlert();
            case HubSearchTables.ROW_SCOOTER_NAME:return T.mainSearchName();
            case HubSearchTables.ROW_HEADLIGHT_INFO:return T.mainSearchHeadlight();
            case HubSearchTables.ROW_SCHEDULE_TEST:return T.mainSearchTest();
            case HubSearchTables.ROW_LOW_ALERT:return T.mainSearchLowAlert();
            case HubSearchTables.ROW_SECURITY_LINK:return T.mainSearchSecurity();
            case HubSearchTables.ROW_MAINTENANCE:return T.maintenanceSearch();
            case HubSearchTables.ROW_TOP_SPEED:return T.mainSearchTopSpeed();
            default:return null;
        }
    }
    /** The scooter pages' row groups, in order. A group's English is its id (maps, stored section: actions); its render() is shown. */
    private static Msg[] settingsGroups(){return new Msg[]{M.mainGroupRide(),M.mainGroupBattery(),M.mainGroupLights(),M.mainGroupLineLights(),M.mainGroupStarLights(),M.mainGroupDashboardSound(),M.mainGroupSecurity(),M.mainGroupProfile()};}
    /** The shown name of a settings group id; an id with no group of its own is shown as it is. */
    private static String sectionTitle(String section){for(Msg group:settingsGroups())if(group.english().equals(section))return group.render();return section;}
    private static final String TOP_SPEED_WORDS=normalize("Top speed maximum speed sport mode limit mph km/h");
    private static String normalize(String text){return text==null?"":text.toLowerCase(Locale.ROOT).replaceAll("[\\s_-]+","");}
    /** Dashboard actions reuse the normal control dispatch and its live-state safety checks. */
    private void quickAction(String id) {
        QuickAccessActions.Entry entry = QuickAccessActions.find(id);
        // Clean Home's own (HomeQuickActions; Ride and Record are never in the Quick access catalog). Recording has Home's meaning:
        // it stops a recording ride or starts one, never leaves simulation, and says why a start is refused.
        if (HomeQuickActions.RECORD.equals(id)) { RideRecordingControl rec = RideRecordingApp.of(this); if (rec.recording()) rec.stop(); else rec.start(); return; }
        // Battery alerts: one id and one tap for both Homes (Clean's quick action, in place of Charge done by on models
        // without scheduled charging, owner's answer 11; and the Widgets shortcut, owner's decision of Nov 12 2026 on #383).
        // A stored or restored four can keep charge alerts after the model turns out not to offer them: the tap says why, never nothing.
        if (QuickAccessActions.CHARGE_ALERTS_ID.equals(id)) { chargeAlertsShortcut(); return; }
        boolean ridingMode = HomeQuickActions.RIDING.equals(id);
        if (entry == null && !ridingMode) return;
        if (id.equals("stats") || id.equals("rides")) { openRoute(HubRoutes.pageFor(id), null); return; }
        if (id.equals("charge_done_by")) { toggleChargeDoneBy(); return; }
        if (id.equals("charge_done_time")) { showChargeDoneTime(); return; }
        if (id.equals("feature:timed_charging")) { toggleManualCharge(); return; }
        if (id.equals("feature:charge_start")) { showChargingTime(); return; }
        if (scooterService == null) { toast(quickRefusal(ChargeBarDrag.Gate.NO_SERVICE)); return; }
        if (ridingMode) { openRiding(); return; }
        // A quick-control group keeps its pop-up sheet; a shortcut to a whole settings page opens that page (HubRoutes).
        String sheet = HubRoutes.sheetFor(id);
        if (sheet != null) { showQuickSettings(sheet); return; }
        String page = HubRoutes.pageFor(id);
        if (page != null) { closeQuickMenu(); openRoute(page, null); return; }
        if (id.equals("section:Profile")) { renameScooter(); return; }
        ScooterCommands.Feature feature = entry.feature();
        if (feature == null) return;
        if (feature.key.equals("range_algorithm")) { closeQuickMenu(); showRangeSource(); return; }
        // The same resolver as the settings rows and the write gate: an unmapped control says why.
        CapabilityResolver.Decision decision = scooterService.ble.decision(feature.key);
        if (decision.support != CapabilityResolver.Support.KNOWN_ENCODING) { toast(decision.reasonMessage()); return; }
        if (decision.variant != null && decision.variant.lab) { openRoute(HubRoutes.forFeature(feature, true), HubNav.Args.inspect(feature.key)); return; }
        // Another model's region, firmware or full-ID rule refuses it: say why, as its Scooter row does (never on the UT5 MAX).
        if (decision.reason == CapabilityResolver.Reason.REGION_RULE || decision.reason == CapabilityResolver.Reason.FIRMWARE_UNKNOWN
                || decision.reason == CapabilityResolver.Reason.FIRMWARE_OLD || decision.reason == CapabilityResolver.Reason.FULL_PID_NEEDED) {
            toast(decision.reasonMessage()); return;
        }
        // A labelled sentinel the resolver won't change from (the charge limit's "Default (80%)"): the tap says why, in its
        // Controls row's words, instead of opening choices it would refuse.
        Integer shownValue = scooterService.ble.featureValue(feature.key);
        if (shownValue != null && QuickAccessActions.sentinelRefused(decision, shownValue)) { toast(decision.reasonMessage()); return; }
        String securityPage = HubRoutes.forFeature(feature, false);
        if (securityPage != null) { openRoute(securityPage, null); return; }
        BleController ble = scooterService.ble;
        if (!ble.ready()) { toast(quickRefusal(ChargeBarDrag.Gate.NOT_CONNECTED)); return; }
        if (ble.pending() != null) { toast(quickRefusal(ChargeBarDrag.Gate.BUSY)); return; }
        boolean fresh = feature.type == ScooterCommands.Type.TIME
                ? scooterService.readingFresh("scheduled_charge_time_raw")
                : scooterService.featureFresh(feature.key);
        Integer actual = ble.featureValue(feature.key);
        if (!fresh || (feature.type != ScooterCommands.Type.TIME && actual == null)) {
            toast(quickRefusal(ChargeBarDrag.Gate.NOT_FRESH)); return;
        }
        if (entry.directToggle(decision)) {
            int target = actual == 1 ? 0 : 1;
            confirmChange(feature, target, () -> {
                if (!ble.set(feature.key, target)) toast(ble.displayText());
                // The stable window survives a synchronous readback/redraw. Answer the
                // accepted tap once, using its requested direction, before rebuilding Home.
                else Haptics.toggle(getWindow().getDecorView(), target == 1);
                redraw();
            });
        } else {
            closeQuickMenu();
            if (controlDialog != null) { controlDialog.dismiss(); controlDialog = null; }
            editFeature(feature);
        }
    }

    private void closeQuickMenu() {
        AlertDialog old = quickMenuDialog; quickMenuDialog = null;
        quickMenuRows.clear();
        quickChargeRows.clear();
        if (old != null) old.dismiss();
    }

    /**
     * A quick-control group shown above Home, keeping the underlying layout untouched: Lights, and the Ride, Battery,
     * Line lights, Star lights and Dashboard & sound groups (HubRoutes.sheetFor). A single setting changed in a moment
     * keeps its pop-up sheet (owner's answer 3, #383); whole settings pages open as pages.
     */
    private void showQuickSettings(String section) {
        closeQuickMenu();
        if (controlDialog != null) { controlDialog.dismiss(); controlDialog = null; }
        final AlertDialog[] self = new AlertDialog[1];
        LinearLayout body = sheetContent(sectionTitle(section), null, () -> { if (self[0] != null) self[0].dismiss(); });
        body.setTag("quick-settings-sheet");
        LinearLayout settings = design.groupCard(); body.addView(settings);
        ArrayList<ScooterCommands.Feature> features = new ArrayList<>(ScooterCommands.catalog());
        // Another model's own light controls join the Lights sheet only where it maps them.
        for (ScooterCommands.Feature f : ScooterCommands.oemOnly()) if (scooterService.ble.controlOffered(f.key)) features.add(f);
        for (ScooterCommands.Feature f : features) {
            if (f.experimental && !ordinaryOemRow(f.key) || f.sensitive || f.key.equals("lock") || f.key.equals("proximity_key")) continue;
            boolean match = section.equals("Lights") && (f.key.equals("headlight") || f.key.equals("auto_sensor") || ScooterCommands.oemOnly(f.key)
                            || f.key.startsWith("line_") || f.key.startsWith("star_"))
                    || section.equals("Line lights") && f.key.startsWith("line_")
                    || section.equals("Star lights") && f.key.startsWith("star_")
                    || section.equals("Dashboard & sound") && (f.group.equals("Preferences")
                            || f.key.equals("turn_sound"))
                    || section.equals(f.group);
            if (!match) continue;
            if (settings.getChildCount() > 0) design.divider(settings);
            ControlRow row = new ControlRow(f); quickMenuRows.add(row);
            settings.addView(row.card); row.refresh();
            if((f.key.equals("timed_charging")||f.key.equals("charge_start"))&&chargeDoneOffered()){
                design.divider(settings);ChargeDoneRow done=new ChargeDoneRow(f.key.equals("charge_start"),false);
                quickChargeRows.add(done);settings.addView(done.row.card);done.refresh();
            }
        }
        AlertDialog dialog = showSheet(body); self[0] = dialog; quickMenuDialog = dialog;
        dialog.setOnDismissListener(d -> {
            if (quickMenuDialog == dialog) { quickMenuDialog = null; quickMenuRows.clear(); quickChargeRows.clear(); }
        });
    }

    /** How long a failure chip outlives the first fresh readback that follows it. */
    private static final long RESULT_CHIP_MS=4000;
    /**
     * Short-lived row state for a command result: "Rejected" or "Not confirmed", or null. It clears once a fresh
     * readback arrives a few seconds after the result, so the row returns to showing the scooter's own value.
     */
    private String resultChip(BleController ble,String key){
        String evidence=ble==null?null:ble.commandResults().get(key);
        if(evidence==null||evidence.equals("Confirmed")||evidence.startsWith("Setting confirmed")||evidence.startsWith("Accepted; no clock"))return null;
        long at=ble.commandResultTime(key);
        // Saved results from earlier launches feed Command evidence only; chips are for this session's changes.
        if(at<=0)return null;
        if(ble.ready()&&System.currentTimeMillis()-ble.statusAge()>at+RESULT_CHIP_MS)return null;
        return failureWords(evidence);
    }
    /** The clock row's spinner with its margin (rowSpinnerSize), kept out of the Sync pill's decision (ActionBannerFit). */
    static final int CLOCK_SPINNER_ROOM_DP=30;
    /** How the clock row's spinner hides while no sync runs: keeping its room (ActionBannerFit.ASIDE_KEEPS_ROOM), INVISIBLE. */
    private static int idleAside(){return ActionBannerFit.ASIDE_KEEPS_ROOM?View.INVISIBLE:View.GONE;}
    private LinearLayout.LayoutParams rowSpinnerSize(){LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(design.dp(20),design.dp(20));p.setMarginStart(design.dp(10));return p;}
    /** A small red chip for a failed change; it sits on the row just before the value or switch. */
    private TextView failureChip(){
        TextView chip=design.text("",11.5f,true);chip.setTextColor(design.danger);chip.setMaxLines(1);
        chip.setPadding(design.dp(8),design.dp(2),design.dp(8),design.dp(3));chip.setBackground(design.shape(Ui.withAlpha(design.danger,design.dark?40:28),100,0));
        chip.setVisibility(View.GONE);return chip;
    }
    /** Phone-width labels; search still matches the catalog's full names and descriptions. */
    private String shortLabel(ScooterCommands.Feature f){
        if(f.key.equals("charge_start"))return T.mainShortChargeStart();
        if(f.key.equals("charge_limit"))return T.mainShortChargeLimit();
        // "Dashboard" also names the Home tab; this setting is the scooter's own display.
        if(f.key.equals(KEY_DISPLAY_UNITS))return T.mainShortDisplayUnits();
        if(f.key.endsWith("_boost_color"))return T.mainShortBoostColor();
        if(f.key.endsWith("_pattern"))return T.mainShortPattern();
        if(f.key.endsWith("_color"))return T.mainShortColor();
        return f.label().render();
    }
    private String rowDetail(ScooterCommands.Feature f){
        if(f.key.equals("parking_assist"))return T.mainDetailParking();
        if(f.key.equals("low_power"))return T.mainDetailLowPower();
        return null;
    }
    private String rowIcon(ScooterCommands.Feature f){
        if(f.key.equals("hill_start_assist"))return "walk";
        if(f.key.equals("charge_start")||f.key.equals("timed_charging"))return "clock";
        return design.featureIcon(f.key);
    }
    /** Picker sheets have no explanation line, except Lock duration's lock-out warning. */
    private String explanation(ScooterCommands.Feature f){
        return f.key.equals(KEY_LOCK_EXPIRY)?f.description().toString():null;
    }
    private boolean inlineChoice(ScooterCommands.Feature f){return f.type==ScooterCommands.Type.CHOICE&&(f.key.startsWith("line_")||f.key.startsWith("star_"));}
    /** Short value forms for the right edge of a row; pickers still list the full labels. */
    private String valueText(ScooterCommands.Feature feature,int value){
        if(feature.key.equals("range_algorithm") && scooterService != null && scooterService.followsRidingMode()) return T.mainAutoRange();
        if(feature.key.equals(KEY_DISPLAY_UNITS)&&(value==0||value==1))return value==0?T.mainValueMiles():T.mainValueKilometers();
        String label=featureLabel(feature,value);
        if(lockHours(feature,value)>0)return T.mainValueHoursShort(Fmt.integer(lockHours(feature,value)));
        if(feature.key.equals("lock_expiry"))return label.replace(" hours"," h");
        return label;
    }
    /** Lock duration's hours for an option value (the same table on every model), or 0 for a value that has none. */
    private static int lockHours(ScooterCommands.Feature feature,int value){return feature.key.equals("lock_expiry")?DisplayUnits.lockHours(value):0;}
    private android.graphics.drawable.RippleDrawable rowRipple(){
        return new android.graphics.drawable.RippleDrawable(ColorStateList.valueOf(Ui.withAlpha(design.accent,26)),null,design.shape(android.graphics.Color.WHITE,10,0));
    }
    /** Small red pill action; the inset keeps a 48dp touch target around the visible pill. */
    private TextView pill(String label,Runnable action){
        TextView pill=design.text(label,12.5f,true);pill.setGravity(Gravity.CENTER);
        pill.setTextColor(new ColorStateList(new int[][]{new int[]{-android.R.attr.state_enabled},new int[]{}},new int[]{design.dim,design.onAccent}));
        pill.setMinHeight(design.dp(48));pill.setMinWidth(design.dp(ActionBannerFit.PILL_MIN_DP));
        android.graphics.drawable.StateListDrawable fill=new android.graphics.drawable.StateListDrawable();
        fill.addState(new int[]{-android.R.attr.state_enabled},design.shape(design.raised,100,0));
        fill.addState(new int[]{},design.shape(design.accent,100,0));
        pill.setBackground(new android.graphics.drawable.InsetDrawable(new android.graphics.drawable.RippleDrawable(ColorStateList.valueOf(Ui.withAlpha(android.graphics.Color.WHITE,50)),fill,null),0,design.dp(7),0,design.dp(7)));
        // InsetDrawable supplies vertical padding but also resets both horizontal sides to zero: put the label's back, so
        // it never reaches the pill's ends (at 1.4x text "Connect" filled a bare pill and lost its "t").
        pill.setPadding(design.dp(ActionBannerFit.PILL_PAD_DP),pill.getPaddingTop(),design.dp(ActionBannerFit.PILL_PAD_DP),pill.getPaddingBottom());
        pill.setContentDescription(label);pill.setClickable(true);pill.setFocusable(true);
        pill.setOnClickListener(v->{if(action!=null)action.run();});
        design.pressFeedback(pill);
        return pill;
    }
    /** A banner's words and pill after its icon: the icon's 10 dp gap, the rest of the banner's width. */
    private LinearLayout.LayoutParams bannerBodyParams(){
        LinearLayout.LayoutParams params=new LinearLayout.LayoutParams(0,-2,1);params.leftMargin=design.dp(10);return params;
    }
    /**
     * A row's words with its pill: beside them while the words' longest word still fits on a line beside the pill, else
     * the pill under the words (ActionBannerFit), so neither the label nor a word is cut at any text size or width. The
     * subject pages' banners, the clock row's Sync and the sheets' Allow rows: every pill() row. The order (words, then the pill) is the same either way, for
     * TalkBack too.
     */
    private final class BannerBody extends LinearLayout {
        private final View content,aside;private final TextView words,action;private final int gap,reserve,pad,besideLines;private final boolean indent;
        /** The pill's line when something comes and goes beside the words (the clock row's spinner), else null. */
        private final Slot actionLine;
        private int indentPx=-1;
        /** A banner: its words and pill, 8 dp apart. */
        BannerBody(TextView words,TextView action){this(words,words,action,ActionBannerFit.GAP_DP,false,0,null,0);}
        /**
         * @param content what stays first (a row's words column), measured by {@code words} (its name, with its icon tile)
         * @param indent under the words, the pill starts where the name's text does (after its icon tile) where it fits
         * @param reserveDp room the content always keeps beside the words (the clock row's spinner), shown or not
         * @param aside what that room is for, the last child of {@code content} (a Slot): beside the pill, it stays at the
         *              end of the words' line, next to the pill; under the words it goes after the pill on the pill's line
         *              where both fit, or where keeping its room on the words' line would break their longest word
         *              (ActionBannerFit.asideByPill). Shown or not, it keeps its room (INVISIBLE, never GONE),
         *              so nothing in the row moves or re-wraps when it comes and goes.
         * @param besideLines the most lines the words may take beside the pill (0: any); with more, the pill goes under
         *                    them, where they take what they need (the clock row's name: two beside Sync, never cut)
         */
        BannerBody(View content,TextView words,TextView action,int gapDp,boolean indent,int reserveDp,View aside,int besideLines){
            super(MainActivity.this);this.content=content;this.words=words;this.action=action;this.gap=design.dp(gapDp);this.indent=indent;this.reserve=design.dp(reserveDp);
            this.pad=design.dp(ActionBannerFit.PILL_PAD_DP);this.aside=aside;this.besideLines=besideLines;
            setOrientation(HORIZONTAL);setGravity(Gravity.CENTER_VERTICAL);setBaselineAligned(false);
            addView(content,new LinearLayout.LayoutParams(0,-2,1));
            if(aside==null){actionLine=null;addView(action,new LinearLayout.LayoutParams(-2,-2));}
            else{
                actionLine=new Slot();actionLine.setGravity(Gravity.CENTER_VERTICAL);actionLine.setBaselineAligned(false);
                actionLine.addView(action,new LinearLayout.LayoutParams(-2,-2));addView(actionLine,new LinearLayout.LayoutParams(-2,-2));
            }
            // TextView.setText only asks for a new layout when the text's height changes, so a new text with as many lines
            // would keep the old beside-or-under decision (a long word broken beside the pill): decide again on every change.
            android.text.TextWatcher refit=new android.text.TextWatcher(){
                @Override public void beforeTextChanged(CharSequence s,int start,int count,int after){}
                @Override public void onTextChanged(CharSequence s,int start,int before,int count){}
                @Override public void afterTextChanged(android.text.Editable s){requestLayout();}
            };
            words.addTextChangedListener(refit);action.addTextChangedListener(refit);
            arrange(false,false);
        }
        private View actionView(){return actionLine!=null?actionLine:action;}
        private void arrange(boolean below,boolean byPill){
            setOrientation(below?VERTICAL:HORIZONTAL);setGravity(below?Gravity.START|Gravity.CENTER_VERTICAL:Gravity.CENTER_VERTICAL);
            LinearLayout.LayoutParams w=(LinearLayout.LayoutParams)content.getLayoutParams();
            w.width=below?-1:0;w.weight=below?0:1;w.rightMargin=below?0:gap;
            LinearLayout.LayoutParams a=(LinearLayout.LayoutParams)actionView().getLayoutParams();
            a.leftMargin=below?Math.max(0,indentPx):0;
            if(aside!=null){
                // Moved during this measure, before the rows are measured: no second layout pass.
                Slot target=byPill?actionLine:(Slot)content;
                if(aside.getParent()!=target){ViewGroup.LayoutParams p=aside.getLayoutParams();((Slot)aside.getParent()).take(aside);target.put(aside,p);}
            }
        }
        @Override protected void onMeasure(int widthSpec,int heightSpec){
            boolean below=false,byPill=false;int side=pad;
            if(MeasureSpec.getMode(widthSpec)!=MeasureSpec.UNSPECIFIED&&action.getVisibility()!=GONE){
                float room=MeasureSpec.getSize(widthSpec)-getPaddingLeft()-getPaddingRight();
                // The room the aside takes: while it shows, or hidden but keeping its room (INVISIBLE, never GONE).
                float reserve=aside==null?this.reserve:ActionBannerFit.reserved(this.reserve,aside.getVisibility()==VISIBLE,aside.getVisibility()!=GONE);
                // The pill's own width: its label with its own padding (ActionBannerFit.pill), whatever padding a narrow
                // window left it with last time, so the decision never depends on that.
                action.measure(MeasureSpec.makeMeasureSpec(0,MeasureSpec.UNSPECIFIED),MeasureSpec.makeMeasureSpec(0,MeasureSpec.UNSPECIFIED));
                int label=action.getMeasuredWidth()-action.getPaddingLeft()-action.getPaddingRight();
                float pill=ActionBannerFit.pill(label,pad,action.getMinWidth());
                float word=ActionBannerFit.longestWord(words.getText().toString(),text->words.getPaint().measureText(text))
                        +words.getCompoundPaddingLeft()+words.getCompoundPaddingRight();
                // Words limited to a number of lines beside the pill (the clock row's name, two), or by their own line
                // limit, count their lines there too, so a word is never cut off at the end of their last line.
                int own=words.getMaxLines(),max=besideLines>0?besideLines:own>0&&own<Integer.MAX_VALUE?own:0,lines=0;
                if(max>0&&words.length()>0){
                    int beside=(int)Math.floor(ActionBannerFit.wordsRoom(room,pill,gap,reserve,false,false))-words.getCompoundPaddingLeft()-words.getCompoundPaddingRight();
                    CharSequence t=words.getText();
                    lines=beside<=0?Integer.MAX_VALUE:android.text.StaticLayout.Builder.obtain(t,0,t.length(),words.getPaint(),beside)
                            .setBreakStrategy(words.getBreakStrategy()).setHyphenationFrequency(words.getHyphenationFrequency())
                            .setIncludePad(words.getIncludeFontPadding()).setLineSpacing(words.getLineSpacingExtra(),words.getLineSpacingMultiplier())
                            .build().getLineCount();
                }
                below=ActionBannerFit.actionBelow(room,pill,gap,word,reserve,lines,max);
                // Under the words, the spinner after the pill where both fit, or where keeping its room on the words' line
                // would break their longest word (the pill's padding then narrows): the same idle and syncing.
                byPill=below&&aside!=null&&ActionBannerFit.asideByPill(room,pill,reserve,label,word);
                int wanted=below&&indent?Math.round(ActionBannerFit.stackedIndent(room,byPill?pill+reserve:pill,words.getCompoundPaddingLeft())):0;
                if(wanted!=indentPx){indentPx=wanted;if(below&&getOrientation()==VERTICAL)arrange(true,byPill);}
                // Under the words in a window narrower than the pill (and the spinner after it) itself: only the room
                // around the label, kept whole.
                float line=ActionBannerFit.stackedLine(room,wanted,reserve,byPill);
                if(below&&pill>line)side=(int)Math.floor(ActionBannerFit.stackedPad(line,label,pad));
            }
            if(action.getPaddingLeft()!=side||action.getPaddingRight()!=side)action.setPadding(side,action.getPaddingTop(),side,action.getPaddingBottom());
            if(below!=(getOrientation()==VERTICAL)||aside!=null&&(aside.getParent()==actionLine)!=byPill)arrange(below,byPill);
            super.onMeasure(widthSpec,heightSpec);
        }
    }
    /** A horizontal row whose children BannerBody can move during its own measure (no new layout pass). */
    private final class Slot extends LinearLayout {
        Slot(){super(MainActivity.this);setOrientation(HORIZONTAL);}
        void take(View child){removeViewInLayout(child);}
        void put(View child,ViewGroup.LayoutParams params){addViewInLayout(child,-1,params,true);}
    }
    /** "Label, value" as a row is spoken. */
    private String labelValue(String label,String value){return T.mainLabelValue(label,value);}
    /**
     * A SettingLine's card, which carries its own row, so a page can restyle the rows it places (ControlsScreen: icon
     * tiles). The record lives on the view, not in a map the activity keeps: a closed page's rows go with its views.
     */
    private static final class SettingCard extends LinearLayout {
        SettingLine line;
        SettingCard(Context context){super(context);setOrientation(VERTICAL);}
    }
    /** The SettingLine whose card this is, or null. */
    private static SettingLine settingLine(View card){return card instanceof SettingCard?((SettingCard)card).line:null;}
    /** One divided row inside a group card: boxed icon, label with optional sub-text, then a value, switch or action. */
    private final class SettingLine {
        final LinearLayout card=new SettingCard(MainActivity.this),line=row(),words=column();
        final TextView name,sub,value;
        SettingLine(String icon,CharSequence label,CharSequence detail){
            ((SettingCard)card).line=this;
            line.setGravity(Gravity.CENTER_VERTICAL);line.setBaselineAligned(false);line.setMinimumHeight(design.dp(60));line.setPadding(0,design.dp(8),0,design.dp(8));
            name=design.text(label,15,false);name.setMaxLines(2);design.decorate(name,icon);
            value=design.text("",14,false);value.setTextColor(design.muted);value.setGravity(Gravity.END);value.setMaxLines(1);
            value.setEllipsize(android.text.TextUtils.TruncateAt.END);
            LinearLayout heading=new LinearLayout(MainActivity.this){
                @Override protected void onMeasure(int widthSpec,int heightSpec){
                    int available=Math.max(0,MeasureSpec.getSize(widthSpec)-getPaddingLeft()-getPaddingRight());
                    if(sub.getParent()==this){
                        // The EXPERIMENTAL tag (tag()): after the name on its line when both fit, else under the name.
                        float titleWidth=android.text.Layout.getDesiredWidth(name.getText(),name.getPaint())+name.getCompoundPaddingLeft()+name.getCompoundPaddingRight();
                        CharSequence shown=sub.getTransformationMethod()==null?sub.getText():sub.getTransformationMethod().getTransformation(sub.getText(),sub);
                        float tagWidth=android.text.Layout.getDesiredWidth(shown,sub.getPaint())+sub.getCompoundPaddingLeft()+sub.getCompoundPaddingRight();
                        boolean inline=MeasureSpec.getMode(widthSpec)==MeasureSpec.UNSPECIFIED
                                ||Math.ceil(titleWidth)+design.dp(8)+Math.ceil(tagWidth)<=available;
                        setOrientation(inline?HORIZONTAL:VERTICAL);
                        LinearLayout.LayoutParams np=(LinearLayout.LayoutParams)name.getLayoutParams();
                        np.width=inline?-2:-1;np.weight=0;
                        LinearLayout.LayoutParams tp=(LinearLayout.LayoutParams)sub.getLayoutParams();
                        tp.setMarginStart(inline?design.dp(8):name.getCompoundPaddingStart());tp.topMargin=inline?0:design.dp(4);
                        tp.gravity=inline?Gravity.CENTER_VERTICAL:Gravity.START;tp.resolveLayoutDirection(getLayoutDirection());
                        super.onMeasure(widthSpec,heightSpec);
                        return;
                    }
                    boolean hasValue=value.getVisibility()!=View.GONE&&value.length()>0;
                    float titleWidth=android.text.Layout.getDesiredWidth(name.getText(),name.getPaint())+name.getCompoundPaddingLeft()+name.getCompoundPaddingRight();
                    float valueWidth=android.text.Layout.getDesiredWidth(value.getText(),value.getPaint())+value.getCompoundPaddingLeft()+value.getCompoundPaddingRight();
                    // The outer row has already reserved room for its switch, swatches,
                    // status and action. Decide from intrinsic text widths, independent
                    // of our previous orientation, and measure the chosen layout once.
                    boolean stack=hasValue&&MeasureSpec.getMode(widthSpec)!=MeasureSpec.UNSPECIFIED
                            &&Math.ceil(titleWidth)+Math.ceil(valueWidth)+design.dp(10)>available;
                    setOrientation(stack?VERTICAL:HORIZONTAL);
                    LinearLayout.LayoutParams np=(LinearLayout.LayoutParams)name.getLayoutParams();
                    np.width=stack?-1:0;np.weight=stack?0:1;
                    LinearLayout.LayoutParams vp=(LinearLayout.LayoutParams)value.getLayoutParams();
                    vp.width=stack?-1:-2;vp.setMarginStart(stack?name.getCompoundPaddingStart():hasValue?design.dp(10):0);
                    vp.topMargin=stack?design.dp(3):0;vp.resolveLayoutDirection(getLayoutDirection());
                    int gravity=(stack?Gravity.START:Gravity.END)|Gravity.TOP;if(value.getGravity()!=gravity)value.setGravity(gravity);
                    super.onMeasure(widthSpec,heightSpec);
                }
            };
            heading.setGravity(Gravity.CENTER_VERTICAL);heading.setBaselineAligned(false);
            heading.addView(name,new LinearLayout.LayoutParams(0,-2,1));heading.addView(value,new LinearLayout.LayoutParams(-2,-2));
            words.addView(heading,new LinearLayout.LayoutParams(-1,-2));
            sub=design.caption("");sub.setPaddingRelative(icon==null||icon.isEmpty()?0:design.dp(42),design.dp(3),0,0);words.addView(sub);setSub(detail);
            line.addView(words,new LinearLayout.LayoutParams(0,-2,1));
            card.addView(line);
        }
        void chevron(Runnable action){
            View chevron=design.icon("chevron",15,design.muted);LinearLayout.LayoutParams cp=new LinearLayout.LayoutParams(design.dp(15),design.dp(15));cp.leftMargin=design.dp(6);line.addView(chevron,cp);
            // With a sub-line under the name, the chevron centres on the name's line, where the value sits, not on both lines.
            words.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob)->alignChevron(chevron));
            line.setClickable(true);line.setFocusable(true);line.setBackground(rowRipple());line.setOnClickListener(v->action.run());
        }
        private void alignChevron(View chevron){
            View heading=(View)name.getParent();LinearLayout.LayoutParams p=(LinearLayout.LayoutParams)chevron.getLayoutParams();
            boolean twoLines=sub.getParent()==words&&sub.getVisibility()==View.VISIBLE&&heading.getHeight()>0;
            int gravity=twoLines?Gravity.TOP:Gravity.CENTER_VERTICAL;
            int margin=twoLines?Math.max(0,words.getTop()+heading.getTop()+(heading.getHeight()-design.dp(15))/2-line.getPaddingTop()):0;
            if(p.gravity!=gravity||p.topMargin!=margin){p.gravity=gravity;p.topMargin=margin;chevron.setLayoutParams(p);}
        }
        /** The Layout Plan's raised icon tile (Ui.raiseIcon); the sub-line's indent follows the wider tile. */
        void raise(){
            design.raiseIcon(name);
            // The name's line centres on the 33 dp tile (a TextView sets its text at the top beside a taller drawable), so
            // it is level with the value, chevron and switch, which centre on the whole row.
            name.setGravity((name.getGravity()&~Gravity.VERTICAL_GRAVITY_MASK)|Gravity.CENTER_VERTICAL);
            // From the tile's own bounds: the name's compound padding is not resolved until it is laid out.
            android.graphics.drawable.Drawable tile=name.getCompoundDrawablesRelative()[0];
            if(tile!=null&&sub.getParent()==words&&sub.getPaddingStart()>0)
                sub.setPaddingRelative(name.getPaddingStart()+tile.getBounds().width()+name.getCompoundDrawablePadding(),sub.getPaddingTop(),sub.getPaddingEnd(),sub.getPaddingBottom());
        }
        void setSub(String text){sub.setText(text==null?"":text);sub.setVisibility(text==null||text.isEmpty()?View.GONE:View.VISIBLE);}
        void setSub(CharSequence text){setSub(text==null?null:text.toString());}
        /** No icon tile: the name and its sub-line start at the card's padding. */
        void bare(){
            android.graphics.drawable.Drawable[] old=name.getCompoundDrawablesRelative();
            name.setCompoundDrawablesRelative(null,old[1],old[2],old[3]);name.setCompoundDrawablePadding(0);
            // The EXPERIMENTAL tag keeps its pill's inner padding; its indent follows the name (the heading's onMeasure).
            if(sub.getBackground()==null)sub.setPaddingRelative(0,sub.getPaddingTop(),sub.getPaddingEnd(),sub.getPaddingBottom());
            ViewGroup.LayoutParams p=sub.getLayoutParams();if(p instanceof ViewGroup.MarginLayoutParams)((ViewGroup.MarginLayoutParams)p).setMarginStart(0);
        }
        /**
         * The sub-line as the Layout Plan's EXPERIMENTAL tag (Ui.experimentalTag): after the name on the same line when
         * both fit, otherwise under the name where the icon tile's indent ends. Rows with a tag show no value.
         */
        void tag(CharSequence text){
            setSub(text);design.experimentalTag(sub);
            value.setVisibility(View.GONE);words.removeView(sub);
            ((LinearLayout)name.getParent()).addView(sub,1,new LinearLayout.LayoutParams(-2,-2));
        }
    }
    private boolean chargeAlertsOffered(){return scooterService!=null&&scooterService.chargeAlertsOffered();}
    /** Keep the scooter on while charging shows for the selected scooter's model (ScooterService.keepOnOffered). */
    private boolean keepOnOffered(){return scooterService!=null&&scooterService.keepOnOffered();}
    /**
     * Keep the scooter on while charging (KeepOnCharging): the switch on the row itself, under the row's one-line summary.
     * Saved at once; turned off during a charge it puts the rider's lock duration back (ScooterService.setKeepOnEnabled).
     */
    private final class KeepOnRow {
        final SettingLine row;
        final Switch toggle;
        KeepOnRow(){
            row=new SettingLine("lock",M.chargingKeepOnRow(),M.chargingKeepOnRowDetail());
            row.line.setTag(KEEP_ON_ROW);
            toggle=new Haptics.FeedbackSwitch(MainActivity.this);toggle.setShowText(false);toggle.setMinHeight(design.dp(48));toggle.setMinimumWidth(design.dp(54));
            design.styleSwitch(toggle);toggle.setTag(KEEP_ON_SWITCH);toggle.setContentDescription(row.name.getText());
            toggle.setOnClickListener(v->{if(scooterService!=null)scooterService.setKeepOnEnabled(toggle.isChecked());redraw();});
            LinearLayout.LayoutParams tp=new LinearLayout.LayoutParams(-2,-2);tp.leftMargin=design.dp(10);row.line.addView(toggle,tp);
            row.line.setClickable(true);row.line.setFocusable(true);row.line.setBackground(rowRipple());row.line.setOnClickListener(v->toggle.performClick());
        }
        void refresh(){
            boolean on=scooterService!=null&&scooterService.keepOnEnabled();
            if(toggle.isChecked()!=on)toggle.setChecked(on);
        }
    }
    /** View tags of the keep-on row and its switch (validations find them by these). */
    static final String KEEP_ON_ROW=HubSearchTables.ROW_KEEP_ON,KEEP_ON_SWITCH="keep_on_charging_switch";
    /** Why an alert can't reach the owner now, or null; shared by the rows and the sheet. */
    private String chargeAlertBlocked(ChargeAlertPolicy.Settings a){
        if(!a.charge&&!a.low)return null;
        if(!a.notify&&!a.alarm)return T.mainAlertChooseDelivery();
        if(scooterService!=null&&(!scooterService.alertWatchAllowed()||a.notify&&!a.alarm&&!scooterService.alertNotificationsAllowed()))return T.mainAlertNotificationsOff();
        return null;
    }
    /** Scooter › Battery, models without a native charge limit: one row per alert; both open the same sheet. */
    private final class ChargeAlertRow {
        final SettingLine row;final boolean low;
        ChargeAlertRow(boolean low){
            this.low=low;row=new SettingLine(low?"battery":"bolt",low?M.mainAlertLow():M.mainAlertCharge(),null);
            row.card.setTag("charge-alert");row.line.setTag(low?"charge-alert-low-row":"charge-alert-charge-row");row.value.setTag(low?"charge-alert-low-value":"charge-alert-charge-value");
            row.chevron(MainActivity.this::showChargeAlerts);
        }
        void refresh(){
            ChargeAlertPolicy.Settings a=scooterService==null?ChargeAlertPolicy.Settings.OFF:scooterService.chargeAlerts();
            boolean on=low?a.low:a.charge;
            String value=!on?T.commonOff():low?T.mainAlertBelow(Fmt.integer(a.lowBelow)):ChargeAlertPolicy.levelText(a.chargeAt);
            String sub=!on?null:chargeAlertBlocked(a);
            if(sub==null&&on&&!low&&scooterService!=null&&scooterService.chargeAlertWatching())sub=T.mainAlertWatching();
            if(!value.contentEquals(row.value.getText()))row.value.setText(value);
            String subKind=sub!=null&&on&&chargeAlertBlocked(a)==null?WATCHING:null;
            row.setSub(sub);row.sub.setTextColor(sub!=null&&!WATCHING.equals(subKind)?design.danger:design.muted);
            row.line.setContentDescription(sub==null?T.mainLabelValue(low?T.mainAlertLow():chargeAlertName(),value):T.mainLabelValueDetail(low?T.mainAlertLow():T.mainAlertCharge(),value,sub));
        }
    }
    /** Scooter › Battery › Live charging: On or Off, and why the card can't show when notifications are off. */
    private final class ChargeLiveRow {
        final SettingLine row;
        ChargeLiveRow(){
            row=new SettingLine("bolt",M.chargeLiveRow(),null);
            row.card.setTag("charge_live");row.line.setTag("charge_live_row");row.value.setTag("charge_live_value");
            row.chevron(MainActivity.this::showChargeLive);
        }
        void refresh(){
            boolean on=scooterService==null||scooterService.chargeLiveEnabled();
            String value=on?T.commonOn():T.commonOff();
            // The warning first; else the Layout Plan's "On the lock screen" while the card shows there (PageRows.liveSub).
            PageRows.LiveSub kind=PageRows.liveSub(on,scooterService==null||scooterService.chargeLiveAllowed(),
                    scooterService!=null&&scooterService.chargeLiveDetail()==ChargeLiveState.Detail.HIDDEN);
            String sub=kind==PageRows.LiveSub.NOTIFICATIONS_OFF?T.mainAlertNotificationsOff():kind==PageRows.LiveSub.LOCK_SCREEN?lockScreenTitle():null;
            if(!value.contentEquals(row.value.getText()))row.value.setText(value);
            row.setSub(sub);row.sub.setTextColor(kind==PageRows.LiveSub.NOTIFICATIONS_OFF?design.danger:design.muted);
            row.line.setContentDescription(sub==null?T.mainLabelValue(T.chargeLiveRow(),value):T.mainLabelValueDetail(T.chargeLiveRow(),value,sub));
        }
    }
    private ChargeLiveSheet chargeLiveSheet;
    /** "On the lock screen": the Live charging sheet's section and the row's sub-line while the card shows there. */
    private String lockScreenTitle(){return T.chargeLiveLockTitle();}
    private void showChargeLive(){
        if(scooterService==null)return;
        if(controlDialog!=null)controlDialog.dismiss();
        chargeLiveSheet=new ChargeLiveSheet();
    }
    /** Volt's own choices for live charging, saved as they change; nothing here sends a scooter command. */
    private final class ChargeLiveSheet {
        final AlertDialog dialog;
        final Switch toggle;
        final SegmentedSelector lock;
        /** Android 16 and later: what the Live Update's chip shows; null on older Androids, which have no chip. */
        final SegmentedSelector chip;
        final LinearLayout permission;
        ChargeLiveSheet(){
            final AlertDialog[] self=new AlertDialog[1];
            LinearLayout body=sheetContent(T.chargeLiveRow(),T.chargeLiveIntro(),
                    ()->{if(self[0]!=null)self[0].dismiss();});
            body.setTag("charge_live_sheet");
            LinearLayout card=design.groupCard();body.addView(card,new LinearLayout.LayoutParams(-1,-2));
            SettingLine line=new SettingLine("bolt",M.chargeLiveRow(),M.chargeLiveSwitchDetail());
            toggle=new Haptics.FeedbackSwitch(MainActivity.this);toggle.setShowText(false);toggle.setMinHeight(design.dp(48));toggle.setMinimumWidth(design.dp(54));
            design.styleSwitch(toggle);toggle.setTag("charge_live_switch");toggle.setContentDescription(line.name.getText());
            toggle.setOnClickListener(v->save());
            LinearLayout.LayoutParams tp=new LinearLayout.LayoutParams(-2,-2);tp.leftMargin=design.dp(10);line.line.addView(toggle,tp);
            line.line.setClickable(true);line.line.setFocusable(true);line.line.setBackground(rowRipple());line.line.setOnClickListener(v->toggle.performClick());
            card.addView(line.card);
            body.addView(design.sectionLabel(lockScreenTitle()));
            lock=new SegmentedSelector(design,T.chargeLiveLockTitle(),new String[]{T.chargeLiveLockDetails(),T.chargeLiveLockLevel(),T.chargeLiveLockHidden()},choice->{
                if(scooterService==null){dialog().dismiss();return;}
                scooterService.setChargeLiveDetail(ChargeLiveState.Detail.values()[choice]);
            });
            lock.setTag("charge_live_lock");
            body.addView(lock,new LinearLayout.LayoutParams(-1,-2));
            // The chip's choice (owner, Nov 24 2026): Level, as 2.0 shipped it, or Finish time (the card's own time, the level while it has none).
            if(Build.VERSION.SDK_INT>=ChargeLiveUpdate.SDK){
                body.addView(design.sectionLabel(T.chargeLiveChipTitle()));
                chip=new SegmentedSelector(design,T.chargeLiveChipTitle(),new String[]{T.chargeLiveLockLevel(),T.chargeLiveChipFinish()},choice->{
                    if(scooterService==null){dialog().dismiss();return;}
                    scooterService.setChargeLiveChip(ChargeLiveState.Chip.values()[choice]);
                });
                chip.setTag("charge_live_chip");
                body.addView(chip,new LinearLayout.LayoutParams(-1,-2));
            }else chip=null;
            // Notifications off: the card can't show, so say so and take the owner to the one place that fixes it.
            permission=row();permission.setGravity(Gravity.CENTER_VERTICAL);permission.setTag("charge_live_permission");
            permission.setPadding(design.dp(14),design.dp(4),design.dp(8),design.dp(4));permission.setMinimumHeight(design.dp(56));
            permission.setBackground(design.shape(Ui.withAlpha(design.accent,design.dark?36:22),16,Ui.withAlpha(design.accent,design.dark?100:80)));
            TextView permissionText=design.text(T.chargeLivePerm(),13,false);
            TextView allow=pill(T.mainAlertAllow(),MainActivity.this::allowChargeLiveNotifications);allow.setContentDescription(T.mainAlertAllowDescription());
            // Allow beside the text while its longest word fits beside it, else under it (ActionBannerFit).
            permission.addView(new BannerBody(permissionText,allow),new LinearLayout.LayoutParams(0,-2,1));
            LinearLayout.LayoutParams pp=new LinearLayout.LayoutParams(-1,-2);pp.topMargin=design.dp(12);body.addView(permission,pp);
            TextView when=design.caption(T.chargeLiveWhen());
            when.setPadding(design.dp(4),design.dp(12),design.dp(4),0);body.addView(when);
            dialog=showSheet(body);self[0]=dialog;controlDialog=dialog;
            dialog.setOnDismissListener(d->{if(chargeLiveSheet==this)chargeLiveSheet=null;if(controlDialog==dialog)controlDialog=null;redraw();});
            refresh();
        }
        AlertDialog dialog(){return dialog;}
        void save(){
            if(destroyed||scooterService==null){dialog.dismiss();return;}
            boolean on=toggle.isChecked();
            scooterService.setChargeLiveEnabled(on);
            // Turning it on with notifications off asks for them once, as the battery alerts do.
            if(on&&!scooterService.chargeLiveAllowed())allowChargeLiveNotifications();
            refresh();redraw();
        }
        void refresh(){
            if(destroyed||scooterService==null){dialog.dismiss();return;}
            boolean on=scooterService.chargeLiveEnabled();
            toggle.setChecked(on);
            lock.select(scooterService.chargeLiveDetail().ordinal(),false);
            lock.setAlpha(on?1f:0.5f);
            if(chip!=null){chip.select(scooterService.chargeLiveChip().ordinal(),false);chip.setAlpha(on?1f:0.5f);}
            permission.setVisibility(on&&!scooterService.chargeLiveAllowed()?View.VISIBLE:View.GONE);
        }
    }
    /** Home's Charge alerts shortcut: the Battery page's sheet, for the selected scooter; a model with a charge limit says why not. */
    private void chargeAlertsShortcut(){
        // Says why in the resolver's words: "Not on this model" only where the model has its own charge limit.
        if(scooterService!=null&&scooterService.profiles.active()!=null&&!chargeAlertsOffered()){toast(CapabilityResolver.message(scooterService.chargeAlertsMissing()));return;}
        closeQuickMenu();showChargeAlerts();
    }
    private ChargeAlertSheet chargeAlertSheet;
    private void showChargeAlerts(){
        if(scooterService==null||scooterService.profiles.active()==null){toast(T.mainAlertChooseScooter());return;}
        if(!chargeAlertsOffered())return;
        if(controlDialog!=null)controlDialog.dismiss();
        chargeAlertSheet=new ChargeAlertSheet();
    }
    /** Volt's own per-scooter choices, saved as they change; nothing here sends a scooter command. */
    private final class ChargeAlertSheet {
        final String profile=scooterService.profiles.active().id;
        final AlertDialog dialog;
        final SettingLine chargeLine,lowLine,notifyLine,alarmLine;
        final Switch charge,low,notify,alarm;
        final SeekBar chargeLevel,lowLevel;
        final View chargeLevels,lowLevels;
        final TextView deliveryNote,permissionText,permissionAction;
        final LinearLayout permission,body;
        boolean dragging;
        ChargeAlertSheet(){
            final AlertDialog[] self=new AlertDialog[1];
            body=sheetContent(T.mainAlertTitle(),T.mainAlertIntro(),
                    ()->{if(self[0]!=null)self[0].dismiss();});
            body.setTag("charge-alert-sheet");
            LinearLayout levels=design.groupCard();body.addView(levels,new LinearLayout.LayoutParams(-1,-2));
            chargeLine=new SettingLine("bolt",M.mainAlertCharge(),null);charge=sheetSwitch(levels,chargeLine,"charge-alert-charge");
            chargeLevel=levelSlider((ChargeAlertPolicy.CHARGE_MAX-ChargeAlertPolicy.CHARGE_MIN)/ChargeAlertPolicy.STEP,T.mainAlertChargeLevel(),"charge-alert-charge-level");
            chargeLevels=levelRow(levels,chargeLevel,T.fmtPercent(Fmt.integer(ChargeAlertPolicy.CHARGE_MIN)),T.mainAlertFull());
            design.divider(levels);
            lowLine=new SettingLine("battery",M.mainAlertLow(),null);low=sheetSwitch(levels,lowLine,"charge-alert-low");
            lowLevel=levelSlider((ChargeAlertPolicy.LOW_MAX-ChargeAlertPolicy.LOW_MIN)/ChargeAlertPolicy.STEP,T.mainAlertLowLevel(),"charge-alert-low-level");
            lowLevels=levelRow(levels,lowLevel,T.fmtPercent(Fmt.integer(ChargeAlertPolicy.LOW_MIN)),T.fmtPercent(Fmt.integer(ChargeAlertPolicy.LOW_MAX)));
            body.addView(design.sectionLabel(T.mainAlertWith()));
            LinearLayout delivery=design.groupCard();body.addView(delivery,new LinearLayout.LayoutParams(-1,-2));
            notifyLine=new SettingLine("screen",M.mainAlertNotify(),null);notify=sheetSwitch(delivery,notifyLine,"charge-alert-notify");
            design.divider(delivery);
            alarmLine=new SettingLine("sound",M.mainAlertAlarm(),M.mainAlertAlarmDetail());alarm=sheetSwitch(delivery,alarmLine,"charge-alert-alarm");
            deliveryNote=design.caption(T.mainAlertNeedDelivery());deliveryNote.setTextColor(design.danger);deliveryNote.setTag("charge-alert-delivery-note");
            deliveryNote.setPadding(design.dp(4),design.dp(8),design.dp(4),0);body.addView(deliveryNote);
            // Notifications off: say what that means and take the owner to the one place that fixes it.
            permission=row();permission.setGravity(Gravity.CENTER_VERTICAL);permission.setTag("charge-alert-permission");
            permission.setPadding(design.dp(14),design.dp(4),design.dp(8),design.dp(4));permission.setMinimumHeight(design.dp(56));
            permission.setBackground(design.shape(Ui.withAlpha(design.accent,design.dark?36:22),16,Ui.withAlpha(design.accent,design.dark?100:80)));
            permissionText=design.text("",13,false);
            permissionAction=pill(T.mainAlertAllow(),MainActivity.this::allowChargeAlertNotifications);permissionAction.setTag("charge-alert-allow");
            // Allow beside the text while its longest word fits beside it, else under it (ActionBannerFit).
            permission.addView(new BannerBody(permissionText,permissionAction),new LinearLayout.LayoutParams(0,-2,1));
            LinearLayout.LayoutParams pp=new LinearLayout.LayoutParams(-1,-2);pp.topMargin=design.dp(12);body.addView(permission,pp);
            TextView background=design.caption(T.mainAlertBackground());
            background.setPadding(design.dp(4),design.dp(12),design.dp(4),0);background.setTag("charge-alert-background");body.addView(background);
            TextView saver=design.caption(T.mainAlertSaver());
            saver.setPadding(design.dp(4),design.dp(8),design.dp(4),0);saver.setTag("charge-alert-battery-hint");body.addView(saver);
            TextView settings=design.text(T.mainAlertAppSettings(),14,false);settings.setTypeface(design.medium());settings.setTextColor(design.accent);
            settings.setMinHeight(design.dp(48));settings.setGravity(Gravity.CENTER_VERTICAL);settings.setPadding(design.dp(4),0,design.dp(4),0);
            settings.setClickable(true);settings.setFocusable(true);settings.setContentDescription(T.mainAlertAppSettingsDescription());settings.setTag("charge-alert-app-settings");
            settings.setOnClickListener(v->openAppSettings(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS));
            body.addView(settings,new LinearLayout.LayoutParams(-2,-2));
            dialog=showSheet(body);self[0]=dialog;controlDialog=dialog;
            dialog.setOnDismissListener(d->{if(chargeAlertSheet==this)chargeAlertSheet=null;if(controlDialog==dialog)controlDialog=null;redraw();});
            refresh();
        }
        Switch sheetSwitch(LinearLayout card,SettingLine line,String tag){
            Switch toggle=new Haptics.FeedbackSwitch(MainActivity.this);toggle.setShowText(false);toggle.setMinHeight(design.dp(48));toggle.setMinimumWidth(design.dp(54));
            design.styleSwitch(toggle);toggle.setTag(tag);toggle.setContentDescription(line.name.getText());
            toggle.setOnClickListener(v->save());
            LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-2,-2);p.leftMargin=design.dp(10);line.line.addView(toggle,p);
            line.line.setClickable(true);line.line.setFocusable(true);line.line.setBackground(rowRipple());line.line.setOnClickListener(v->toggle.performClick());
            card.addView(line.card);return toggle;
        }
        SeekBar levelSlider(int steps,String label,String tag){
            SeekBar slider=new SeekBar(MainActivity.this);slider.setMax(steps);slider.setTag(tag);slider.setContentDescription(label);
            slider.setProgressTintList(ColorStateList.valueOf(design.accent));slider.setThumbTintList(ColorStateList.valueOf(design.accent));slider.setProgressBackgroundTintList(ColorStateList.valueOf(design.outline));
            slider.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){
                public void onStartTrackingTouch(SeekBar s){dragging=true;}
                public void onProgressChanged(SeekBar s,int n,boolean user){if(!user)return;if(dragging)labels(chosen());else save();}
                public void onStopTrackingTouch(SeekBar s){dragging=false;save();}
            });
            return slider;
        }
        View levelRow(LinearLayout card,SeekBar slider,String low,String high){
            LinearLayout box=column();box.addView(slider,new LinearLayout.LayoutParams(-1,design.dp(48)));
            LinearLayout ends=row();ends.setPadding(design.dp(4),0,design.dp(4),design.dp(8));ends.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            ends.addView(design.caption(low),new LinearLayout.LayoutParams(0,-2,1));TextView end=design.caption(high);end.setGravity(Gravity.END);ends.addView(end,new LinearLayout.LayoutParams(-2,-2));
            box.addView(ends,new LinearLayout.LayoutParams(-1,-2));card.addView(box,new LinearLayout.LayoutParams(-1,-2));return box;
        }
        ChargeAlertPolicy.Settings chosen(){
            return new ChargeAlertPolicy.Settings(charge.isChecked(),ChargeAlertPolicy.CHARGE_MIN+chargeLevel.getProgress()*ChargeAlertPolicy.STEP,
                    low.isChecked(),ChargeAlertPolicy.LOW_MIN+lowLevel.getProgress()*ChargeAlertPolicy.STEP,notify.isChecked(),alarm.isChecked());
        }
        boolean current(){return !destroyed&&scooterService!=null&&scooterService.profiles.active()!=null&&profile.equals(scooterService.profiles.active().id)&&scooterService.chargeAlertsOffered();}
        void save(){
            if(!current()){dialog.dismiss();return;}
            scooterService.setChargeAlerts(chosen());refresh();redraw();
        }
        void labels(ChargeAlertPolicy.Settings a){
            chargeLine.value.setText(ChargeAlertPolicy.levelText(a.chargeAt));lowLine.value.setText(T.mainAlertBelow(Fmt.integer(a.lowBelow)));
            if(Build.VERSION.SDK_INT>=30){chargeLevel.setStateDescription(ChargeAlertPolicy.levelText(a.chargeAt));lowLevel.setStateDescription(T.mainAlertBelow(Fmt.integer(a.lowBelow)));}
        }
        void refresh(){
            if(!current()){dialog.dismiss();return;}
            ChargeAlertPolicy.Settings a=scooterService.chargeAlerts();
            charge.setChecked(a.charge);low.setChecked(a.low);notify.setChecked(a.notify);alarm.setChecked(a.alarm);
            if(!dragging){chargeLevel.setProgress((a.chargeAt-ChargeAlertPolicy.CHARGE_MIN)/ChargeAlertPolicy.STEP);lowLevel.setProgress((a.lowBelow-ChargeAlertPolicy.LOW_MIN)/ChargeAlertPolicy.STEP);labels(a);}
            // Rows a switch reveals fade in and out while the rest of the sheet, and its height, glide (Motion.reveal);
            // a refresh that keeps them as they are moves nothing.
            Motion.reveal(body,chargeLevels,a.charge);Motion.reveal(body,lowLevels,a.low);
            Motion.reveal(body,chargeLine.value,a.charge);Motion.reveal(body,lowLine.value,a.low);
            Motion.reveal(body,deliveryNote,(a.charge||a.low)&&!a.notify&&!a.alarm);
            boolean app=notificationsOn(),alerts=scooterService.alertNotificationsAllowed(),watch=scooterService.alertWatchAllowed();
            String text=!app?T.mainAlertPermApp()
                    :!watch?T.mainAlertPermWatch()
                    :a.notify&&!alerts?T.mainAlertPermAlerts():null;
            Motion.reveal(body,permission,text!=null);if(text!=null&&!text.contentEquals(permissionText.getText()))permissionText.setText(text);
            permissionAction.setContentDescription(T.mainAlertAllowDescription());
        }
    }
    private boolean notificationsOn(){
        android.app.NotificationManager manager=getSystemService(android.app.NotificationManager.class);return manager!=null&&manager.areNotificationsEnabled();
    }
    /**
     * Live charging's Allow (#645 F03): the permission prompt or the app's notification settings while Volt's
     * notifications are off, as the battery alerts do; with them on, the card's own channel is what's off, so its page
     * (Rides and charging) opens, where one switch brings the card back.
     */
    private void allowChargeLiveNotifications(){
        boolean appOn=(Build.VERSION.SDK_INT<33||checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)==PackageManager.PERMISSION_GRANTED)
                &&getSystemService(android.app.NotificationManager.class).areNotificationsEnabled();
        if(!appOn||scooterService==null){allowChargeAlertNotifications();return;}
        Intent channel=new Intent(android.provider.Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE,getPackageName())
                .putExtra(android.provider.Settings.EXTRA_CHANNEL_ID,scooterService.liveNoticeChannel());
        try{startActivity(channel);}catch(android.content.ActivityNotFoundException|SecurityException unavailable){allowChargeAlertNotifications();}
    }
    /** Android 13+ asks once; after that (or when a channel is off) only Android's notification settings can change it. */
    private void allowChargeAlertNotifications(){
        if(Build.VERSION.SDK_INT>=33&&checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED
                &&(!preferences.getBoolean("notification_prompted",false)||shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS))){
            preferences.edit().putBoolean("notification_prompted",true).apply();requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS},NOTIFICATION_PERMISSION);return;
        }
        openAppSettings(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS);
    }
    private void openAppSettings(String action){
        Intent intent=new Intent(action);
        if(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS.equals(action))intent.putExtra(android.provider.Settings.EXTRA_APP_PACKAGE,getPackageName());
        else intent.setData(Uri.parse("package:"+getPackageName()));
        try{startActivity(intent);}catch(android.content.ActivityNotFoundException|SecurityException unavailable){
            try{startActivity(new Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,Uri.parse("package:"+getPackageName())));}
            catch(android.content.ActivityNotFoundException|SecurityException missing){toast(T.mainAlertOpenSettings());}
        }
    }
    /**
     * An alert that fired while Volt was open: a dialog instead of a notification; closing it stops the alarm. In riding
     * mode it is riding mode's banner instead (RidingAlertBanner), so nothing covers the speed mid-ride.
     */
    private void maybeShowChargeAlert(){
        if(scooterService==null||!resumed||onboarding!=null||chargeAlertDialog!=null&&chargeAlertDialog.isShowing())return;
        if(riding!=null||ridingRestore){showChargeAlertInRiding();return;}
        String[] alert=scooterService.pendingChargeAlert();if(alert==null)return;
        boolean sounding=scooterService.chargeAlarmPlaying();
        AlertDialog dialog=new AlertDialog.Builder(dialogContext()).setTitle(alert[0]).setMessage(alert[1])
                .setPositiveButton(sounding?T.mainAlertStopAlarm():T.commonOk(),null).create();
        dialog.setOnDismissListener(d->{if(scooterService!=null)scooterService.stopChargeAlarm();if(chargeAlertDialog==dialog)chargeAlertDialog=null;});
        chargeAlertDialog=dialog;dialog.show();styleDialog(dialog,AlertDialog.BUTTON_POSITIVE);
        scooterService.chargeAlertShown();
    }
    /** Riding mode open (or about to be restored): the pending alert waits for riding mode's screen, then shows as its banner. */
    private void showChargeAlertInRiding(){
        if(riding==null||rebuilding||!(screen instanceof RidingScreen))return;
        if(!scooterService.showChargeAlertInRiding())return;
        scooterService.chargeAlertShown();
        screen.refresh();
    }
    private boolean chargeDoneOffered(){
        return scooterService==null||scooterService.ble==null
                ||scooterService.ble.controlOffered("timed_charging")&&scooterService.ble.controlOffered("charge_start");
    }
    private void scheduleResult(String message){
        if(destroyed)return;
        if(message!=null)toast(scooterService==null?message:ChargeScheduleText.shown(message));
        redraw();
    }
    private String doneByActionBlocked(ChargeScheduleController.View charge){
        if(!charge.doneByEnabled)return charge.doneByBlockedReason;
        if(scooterService==null||!scooterService.ble.ready())return T.mainScheduleConnectYourScooter();
        return charge.busy?T.mainScheduleWaitScooterChange():null;
    }
    private void toggleChargeDoneBy(){toggleChargeDoneBy(true);}
    private void toggleChargeDoneBy(boolean feedback){
        if(scooterService==null){toast(T.commonConnectChargerFirst());return;}
        if(scooterService.isChargeMeasuring()){showChargeMeasure();return;}
        ChargeScheduleController.View charge=scooterService.chargeSchedule();
        String blocked=doneByActionBlocked(charge);if(blocked!=null){toast(blocked);return;}
        boolean enable=!charge.doneByEnabled;
        if(enable&&scooterService.chargeMeasureOffered()){offerChargeMeasure();return;}
        scooterService.setChargeDoneByEnabled(enable,this::scheduleResult);
        if(feedback)Haptics.toggle(getWindow().getDecorView(),enable);redraw();
    }
    /** A bounded connection is the owner's choice: ask, and say what it does, before measuring. */
    private void offerChargeMeasure(){
        boolean background=preferences.getBoolean("background_connection",false);
        AlertDialog dialog=new AlertDialog.Builder(dialogContext()).setTitle(T.mainScheduleMeasureTitle())
                .setMessage(background?T.mainScheduleMeasureBody():T.mainScheduleMeasureBodyForeground())
                .setPositiveButton(T.mainScheduleMeasureFirst(),(d,which)->{
                    if(scooterService==null)return;
                    // Conditions can change while the dialog is open; never leave the request unanswered.
                    if(scooterService.startChargeMeasure())toast(T.mainScheduleMeasuringToast(Fmt.integer(scooterService.chargeMeasureMinutesLeft())));
                    else scooterService.setChargeDoneByEnabled(true,this::scheduleResult);
                    redraw();
                })
                .setNegativeButton(T.mainScheduleScheduleNow(),(d,which)->{if(scooterService!=null)scooterService.setChargeDoneByEnabled(true,this::scheduleResult);redraw();})
                .create();
        controlDialog=dialog;dialog.show();styleDialog(dialog,AlertDialog.BUTTON_POSITIVE);
    }
    private void showChargeMeasure(){
        if(scooterService.chargeMeasureArming()){toast(T.mainScheduleSettingSchedule());return;}
        AlertDialog dialog=new AlertDialog.Builder(dialogContext()).setTitle(T.mainScheduleMeasuringTitle())
                .setMessage(T.mainScheduleMeasuringBody(Fmt.integer(scooterService.chargeMeasureMinutesLeft())))
                .setPositiveButton(T.mainScheduleKeepMeasuring(),null)
                .setNeutralButton(T.mainScheduleScheduleNow(),(d,which)->{if(scooterService!=null)scooterService.scheduleChargeNow();redraw();})
                .setNegativeButton(T.mainScheduleStopMeasuring(),(d,which)->{if(scooterService!=null)scooterService.cancelChargeMeasure();redraw();})
                .create();
        controlDialog=dialog;dialog.show();styleDialog(dialog,AlertDialog.BUTTON_POSITIVE);
    }
    /** A scheduled start that passed without charging: say so plainly and offer to turn the schedule off. */
    private void maybeShowMissedStart(){
        if(scooterService==null||!resumed||onboarding!=null||missedStartDialog!=null&&missedStartDialog.isShowing()||scheduleTestDialog!=null&&scheduleTestDialog.isShowing())return;
        ChargeScheduleController.View charge=scooterService.chargeSchedule();ChargeScheduleController.Missed missed=charge.missed;
        if(missed==null||charge.busy||missedStartOffered==missed.startWallMs)return;
        missedStartOffered=missed.startWallMs;
        AlertDialog dialog=new AlertDialog.Builder(dialogContext()).setTitle(scooterService.missedStartTitle(missed)).setMessage(scooterService.missedStartText(missed,true))
                .setPositiveButton(T.mainScheduleTurnOffSchedule(),(d,which)->{
                    if(scooterService==null)return;
                    // Failure keeps the alert, so the next visit offers it again.
                    scooterService.turnOffMissedStart(result->{if(destroyed)return;toast(result!=null?result:T.mainScheduleScheduleOff());redraw();});redraw();
                })
                .setNegativeButton(T.commonOk(),(d,which)->{if(scooterService!=null)scooterService.acknowledgeMissedStart();})
                .setOnCancelListener(d->{if(scooterService!=null)scooterService.acknowledgeMissedStart();})
                .create();
        missedStartDialog=dialog;dialog.show();styleDialog(dialog,AlertDialog.BUTTON_POSITIVE);
        scooterService.missedStartShown();
    }
    /** Scheduled charging test: confirm first, since it pauses charging for a few minutes. */
    private void scheduleTestAction(){
        if(scooterService==null){toast(T.mainScheduleConnectTheScooter());return;}
        if(scooterService.scheduleTesting()){showScheduleTest();return;}
        String blocked=scooterService.chargeSchedule().testBlockedReason;if(blocked!=null){toast(blocked);return;}
        AlertDialog dialog=new AlertDialog.Builder(dialogContext()).setTitle(T.mainScheduleTestTitle())
                .setMessage(T.mainScheduleTestIntro())
                .setPositiveButton(T.mainScheduleStartTest(),(d,which)->{if(scooterService==null)return;toast(scooterService.startScheduleTest());redraw();})
                .setNegativeButton(T.commonCancel(),null)
                .create();
        controlDialog=dialog;dialog.show();styleDialog(dialog,AlertDialog.BUTTON_POSITIVE);
    }
    private void showScheduleTest(){
        ChargeScheduleController.View charge=scooterService.chargeSchedule();
        if(charge.testPhase==null||charge.testPhase==ChargeScheduleTest.Phase.ENDING){toast(scooterService.scheduleTestStatus());return;}
        AlertDialog dialog=new AlertDialog.Builder(dialogContext()).setTitle(T.mainScheduleTestingTitle())
                .setMessage(T.mainScheduleTestBody(DisplayTime.clock(this,preferences,charge.testStartWallMs)))
                .setPositiveButton(T.mainScheduleKeepTesting(),null)
                .setNegativeButton(T.mainScheduleCancelTest(),(d,which)->{if(scooterService!=null)scooterService.cancelScheduleTest();redraw();})
                .create();
        controlDialog=dialog;dialog.show();styleDialog(dialog,AlertDialog.BUTTON_POSITIVE);
    }
    /** A finished test's result, once; out of sight the service posted it as a notification, which this replaces. */
    private void maybeShowScheduleTestResult(){
        if(scooterService==null||!resumed||onboarding!=null||scheduleTestDialog!=null&&scheduleTestDialog.isShowing()||missedStartDialog!=null&&missedStartDialog.isShowing())return;
        ChargeScheduleController.TestResult result=scooterService.pendingScheduleTest();if(result==null)return;
        AlertDialog dialog=new AlertDialog.Builder(dialogContext()).setTitle(scooterService.scheduleTestTitle(result)).setMessage(scooterService.scheduleTestText(result))
                .setPositiveButton(T.commonOk(),null).create();
        scheduleTestDialog=dialog;dialog.show();styleDialog(dialog,AlertDialog.BUTTON_POSITIVE);
        scooterService.scheduleTestShown();
    }
    private boolean scheduleTestOffered(){return scooterService!=null&&scooterService.scheduleTestOffered();}
    private static String lastTestLabel(ChargeScheduleTest.Outcome outcome){
        switch(outcome){
            case PASSED:return T.mainScheduleResultPassed();case RESUMED_EARLY:return T.mainScheduleResultAhead();case RESUMED_LATE:return T.mainScheduleResultBehind();case NO_PAUSE:return T.mainScheduleResultNoPause();
            case NO_RESUME:return T.mainScheduleResultNoResume();case LIMIT_REACHED:return T.mainScheduleResultLimit();case CANCELLED:return T.mainScheduleResultCancelled();case INTERRUPTED:return T.mainScheduleResultInterrupted();
            case NOT_STARTED:return T.mainScheduleResultNotStarted();default:return "";
        }
    }
    /** UT5 MAX: shows a running test's progress, else the last result; a blocked row says why, as other rows do. */
    private final class ScheduleTestRow {
        final SettingLine row=new SettingLine("clock",M.mainScheduleTestRow(),null);final View spinner=new Spinner();
        ScheduleTestRow(){
            row.card.setTag("schedule-test");row.line.setTag("schedule-test-row");
            spinner.setVisibility(View.GONE);row.line.addView(spinner,rowSpinnerSize());row.chevron(MainActivity.this::scheduleTestAction);
        }
        void refresh(){
            ChargeScheduleController.View charge=scooterService==null?null:scooterService.chargeSchedule();
            String status=scooterService==null?null:scooterService.scheduleTestStatus();
            String blocked=status!=null?null:charge==null?T.mainScheduleConnectTheScooter():charge.testBlockedReason;
            String value=status!=null?status:charge==null?"":lastTestLabel(charge.lastTest);
            blocked=ChargeScheduleText.shown(blocked);
            boolean ready=scooterService!=null&&scooterService.ble.ready();
            row.name.setTextColor(blocked==null?design.text:design.muted);row.value.setText(value);row.line.setAlpha(blocked==null?1f:.5f);
            row.setSub(ready?blocked:null);spinner.setVisibility(status!=null?View.VISIBLE:View.GONE);
            row.line.setContentDescription(value.isEmpty()&&blocked==null?T.mainScheduleTestRow():value.isEmpty()?T.mainLabelValue(T.mainScheduleTestRow(),blocked):blocked==null?T.mainLabelValue(T.mainScheduleTestRow(),value):T.mainScheduleTestRowBoth(value,blocked));
        }
    }
    private void toggleManualCharge(){toggleManualCharge(true);}
    private void toggleManualCharge(boolean feedback){
        if(scooterService==null){toast(T.mainScheduleConnectYourScooter());return;}
        ChargeScheduleController.View charge=scooterService.chargeSchedule();
        if(charge.manualBlockedReason!=null){toast(ChargeScheduleText.shown(charge.manualBlockedReason));return;}
        boolean enable=!charge.manualEnabled;
        scooterService.setManualChargeEnabled(enable,this::scheduleResult);
        if(feedback)Haptics.toggle(getWindow().getDecorView(),enable);redraw();
    }
    private void showChargeDoneTime(){
        if(scooterService==null){toast(T.mainScheduleSelectScooter());return;}
        ChargeScheduleController.View charge=scooterService.chargeSchedule();
        if(charge.timeBlockedReason!=null){toast(ChargeScheduleText.shown(charge.timeBlockedReason));return;}
        final String profile=scooterService.profiles.active()==null?"":scooterService.profiles.active().id;
        TimePickerDialog picker=new TimePickerDialog(dialogContext(),(view,hour,minute)->{
            if(scooterService==null||scooterService.profiles.active()==null
                    ||!profile.equals(scooterService.profiles.active().id)){toast(T.mainScheduleScooterChanged());return;}
            boolean deferred=scooterService.chargeSchedule().doneByEnabled&&!scooterService.ble.ready();
            scooterService.setChargeDoneByTime(hour,minute,result->{
                if(result==null&&deferred)toast(T.mainScheduleSavedNext());
                scheduleResult(result);
            });redraw();
        },charge.doneByMinuteOfDay/60,charge.doneByMinuteOfDay%60,DisplayTime.is24Hour(this,preferences));
        picker.setTitle(doneByTitle());controlDialog=picker;picker.show();
        styleDialogButton(picker.getButton(AlertDialog.BUTTON_POSITIVE),design.accent);
        styleDialogButton(picker.getButton(AlertDialog.BUTTON_NEGATIVE),design.muted);
    }
    /** The rows of the open Charge done by sheet (the switch, then the time); empty while it is closed. */
    private final ArrayList<ChargeDoneRow> doneSheetRows=new ArrayList<>();
    /**
     * The open Charge done by sheet, kept apart from controlDialog: its time row opens the picker over it (which then
     * becomes controlDialog), and the page's close and onDestroy still close the sheet.
     */
    private AlertDialog chargeDoneSheet;
    private void closeChargeDoneSheet(){AlertDialog sheet=chargeDoneSheet;chargeDoneSheet=null;doneSheetRows.clear();if(sheet!=null)sheet.dismiss();}
    /** Battery & charging's Charge done by sheet: the on/off switch and the finish time, the rows the page used to show. */
    private void showChargeDoneSheet(){
        // No scooter: the time row's own answer (select a scooter first).
        if(scooterService==null){showChargeDoneTime();return;}
        if(controlDialog!=null)controlDialog.dismiss();
        closeChargeDoneSheet();
        final AlertDialog[] self=new AlertDialog[1];
        LinearLayout body=sheetContent(doneByTitle(),null,()->{if(self[0]!=null)self[0].dismiss();});
        body.setTag("charge-done-sheet");
        LinearLayout card=design.groupCard();body.addView(card,new LinearLayout.LayoutParams(-1,-2));
        doneSheetRows.clear();
        for(boolean time:new boolean[]{false,true}){
            if(time)design.divider(card);
            ChargeDoneRow row=new ChargeDoneRow(time);doneSheetRows.add(row);card.addView(row.row.card);row.refresh();
        }
        AlertDialog dialog=showSheet(body);self[0]=dialog;chargeDoneSheet=dialog;
        dialog.setOnDismissListener(d->{if(chargeDoneSheet==dialog){chargeDoneSheet=null;doneSheetRows.clear();}if(!destroyed)redraw();});
    }
    /** "Charge done by": the page's row, the time picker's and the sheet's title (the sheet's own rows are Enable and Finish charging by). */
    private String doneByTitle(){return T.mainScheduleDoneBy();}
    /**
     * Local charge planning uses the same row and picker language as scooter-owned settings. A row is the on/off switch,
     * the finish time, or (summary) Battery & charging's one Charge done by row (the Layout Plan: "Charge done by
     * 7:30 am ›"): the finish time while it is on, Off, or the measuring minutes (PageRows.doneBy); a tap opens the
     * sheet that holds the other two. Same preferences and schedule. In that sheet (inSheet, under its "Charge done by"
     * title; the contributor's decision, 14 Nov) the switch row reads "Enable" and the time row "Finish charging by"
     * (HubText.doneByEnable, doneByFinish); the switch's spoken name keeps the sheet's title in front ("Charge done by,
     * Enable"), so it makes sense alone. Elsewhere (the quick menu's charging sheet) both rows keep "Charge done by".
     */
    private final class ChargeDoneRow {
        final SettingLine row;final Switch toggle;final boolean time,summary,inSheet;final View spinner;
        /** A row of the Charge done by sheet: the switch ("Enable") or the time ("Finish charging by"). */
        ChargeDoneRow(boolean time){this(time,false,true);}
        ChargeDoneRow(boolean time,boolean summary){this(time,summary,false);}
        ChargeDoneRow(boolean time,boolean summary,boolean inSheet){
            this.time=time;this.summary=summary;this.inSheet=inSheet&&!summary;
            row=new SettingLine("clock",this.inSheet?(time?HubText.doneByFinish():HubText.doneByEnable()):M.mainScheduleDoneBy(),null);row.card.setTag("charge-done-by");
            row.line.setTag(summary?"charge-done-row":time?"charge-done-time":"charge-done-toggle");
            spinner=new Spinner();spinner.setVisibility(View.GONE);row.line.addView(spinner,rowSpinnerSize());
            if(summary){toggle=null;row.chevron(MainActivity.this::showChargeDoneSheet);}
            else if(time){toggle=null;row.chevron(MainActivity.this::showChargeDoneTime);}
            else{
                row.value.setVisibility(View.GONE);
                toggle=new Haptics.FeedbackSwitch(MainActivity.this);toggle.setShowText(false);toggle.setMinHeight(design.dp(48));
                toggle.setMinimumWidth(design.dp(54));design.styleSwitch(toggle);toggle.setContentDescription(spokenName());
                toggle.setOnClickListener(v->{toggle.setChecked(scooterService!=null&&scooterService.chargeSchedule().doneByEnabled);toggleChargeDoneBy(false);});
                LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-2,-2);p.leftMargin=design.dp(10);row.line.addView(toggle,p);
                row.line.setClickable(true);row.line.setFocusable(true);row.line.setBackground(rowRipple());
                row.line.setOnClickListener(v->toggleChargeDoneBy());
            }
        }
        /**
         * The row's name for TalkBack: in the sheet the switch row is "Charge done by, Enable" and the time row "Finish
         * charging by"; elsewhere "Charge done by" and "Charge done by time".
         */
        String spokenName(){
            if(inSheet)return time?HubText.doneByFinish().render():labelValue(doneByTitle(),HubText.doneByEnable().render());
            return time?T.mainScheduleDoneByTime():T.mainScheduleDoneBy();
        }
        /** A name and its value (or a name and what it enables) as TalkBack reads them: "Charge done by, Off". */
        private String labelValue(String label,String value){return T.mainLabelValue(label,value);}
        void refresh(){
            ChargeScheduleController.View charge=scooterService==null?null:scooterService.chargeSchedule();
            // The summary row is held back only without a scooter (as the time row is); its sheet says why for each row.
            String blocked=charge==null?(time||summary?T.mainScheduleSelectScooter():T.commonConnectChargerFirst()):summary?null:time?charge.timeBlockedReason:doneByActionBlocked(charge);
            boolean measuring=!time&&scooterService!=null&&scooterService.isChargeMeasuring();if(measuring)blocked=null;
            blocked=ChargeScheduleText.shown(blocked);
            boolean on=charge!=null&&charge.doneByEnabled;int minute=charge==null?8*60:charge.doneByMinuteOfDay;
            Calendar at=Calendar.getInstance();at.set(Calendar.HOUR_OF_DAY,minute/60);at.set(Calendar.MINUTE,minute%60);
            String clock=DisplayTime.clock(MainActivity.this,preferences,at.getTimeInMillis());
            String state=measuring?T.mainScheduleMeasuringValue(Fmt.integer(scooterService.chargeMeasureMinutesLeft())):on?T.commonOn():T.commonOff();
            String value=summary?(PageRows.doneBy(on,measuring)==PageRows.DoneBy.TIME?clock:state):time?clock:state;
            if(!time&&!summary)row.value.setVisibility(measuring?View.VISIBLE:View.GONE);
            row.name.setTextColor(blocked==null?design.text:design.muted);row.value.setText(value);
            row.line.setAlpha(blocked==null?1f:.5f);row.line.setEnabled(true);
            row.line.setContentDescription(blocked==null?labelValue(spokenName(),value):T.mainLabelValueDetail(spokenName(),value,blocked));
            boolean pending=charge!=null&&charge.busy||measuring;spinner.setVisibility(pending&&!summary?View.VISIBLE:View.GONE);
            if(toggle!=null){toggle.setChecked(on);toggle.setContentDescription(spokenName());toggle.setEnabled(blocked==null&&!pending);toggle.setClickable(blocked==null&&!pending);toggle.setFocusable(blocked==null&&!pending);toggle.setVisibility(pending?View.GONE:View.VISIBLE);}
        }
    }
    private final class ControlRow {
        final ScooterCommands.Feature feature;final LinearLayout card;final SettingLine row;final TextView value,name,result;final Switch toggle;final View action,spinner;
        final String haystack;final boolean inline;SegmentedSelector patternSelector;
        final LinkedHashMap<Integer,View> options=new LinkedHashMap<>();
        /** Colour swatches; another model with more colours adds its swatches on their own full-width line. */
        private LinearLayout swatchRow;private boolean wideSwatches;
        /** Moving while this setting needs the scooter parked: the row greys out and a tap says why. */
        private boolean parkedBlocked;
        /** Refused because the scooter is switched off: greyed but tappable, and the tap says why (offWords). */
        private String offWords;
        /** A change the scooter hasn't confirmed: the spinner takes the switch's (or value's) slot after 1 s (PendingControl). */
        private final PendingControl waitLook=new PendingControl();
        ControlRow(ScooterCommands.Feature feature){
            this.feature=feature;inline=inlineChoice(feature);
            String detail=rowDetail(feature);
            row=new SettingLine(inline?null:rowIcon(feature),shortLabel(feature),detail);card=row.card;name=row.name;value=row.value;action=row.line;
            haystack=normalize(feature.searchText()+" "+shortLabel(feature)+" "+feature.key+" "+(detail==null?"":detail));
            if(feature.key.equals("range_algorithm"))action.setTag("scooter-range-estimate");
            // Result state lives on the row line: a red chip for a failed change, a spinner while one is pending.
            result=failureChip();LinearLayout.LayoutParams chipSize=new LinearLayout.LayoutParams(-2,-2);chipSize.setMarginStart(design.dp(8));row.line.addView(result,1,chipSize);
            spinner=new Spinner();spinner.setVisibility(View.GONE);row.line.addView(spinner,2,rowSpinnerSize());
            if(feature.type==ScooterCommands.Type.TOGGLE){
                value.setVisibility(View.GONE);
                toggle=new Haptics.FeedbackSwitch(MainActivity.this);toggle.setShowText(false);toggle.setTextOn("");toggle.setTextOff("");toggle.setMinHeight(design.dp(48));toggle.setMinimumWidth(design.dp(54));design.styleSwitch(toggle);
                toggle.setContentDescription(shortLabel(feature));
                toggle.setOnClickListener(v->{if(scooterService!=null){if(feature.key.equals("timed_charging")){toggle.setChecked(scooterService.chargeSchedule().manualEnabled);toggleManualCharge(false);return;}int target=toggle.isChecked()?1:0;Integer old=scooterService.ble.featureValue(feature.key);toggle.setChecked(old!=null&&old==1);confirmChange(feature,target,()->{scooterService.ble.set(feature.key,target);redraw();});}});
                LinearLayout.LayoutParams tp=new LinearLayout.LayoutParams(-2,-2);tp.leftMargin=design.dp(10);row.line.addView(toggle,tp);
                row.line.setFocusable(true);row.line.setBackground(rowRipple());row.line.setOnClickListener(v->{if(feature.key.equals("timed_charging"))toggleManualCharge();else if(parkedBlocked)toast(quickRefusal(ChargeBarDrag.Gate.PARKED));else if(offWords!=null)toast(offWords);else if(toggle.isEnabled())toggle.performClick();});
            }else if(inline){
                toggle=null;value.setVisibility(View.GONE);
                if(feature.key.endsWith("_pattern")){
                    // Firmware readback owns the selected value, including while a write is pending.
                    row.line.setMinimumHeight(design.dp(40));row.line.setPadding(0,design.dp(10),0,0);
                    patternSelector=new SegmentedSelector(design,feature.label().toString(),optionTexts(feature),index->{
                        restorePatternSelection(false);
                        if(offWords!=null){toast(offWords);return;}
                        chooseInline(feature,feature.optionValues[index]);
                    });
                    patternSelector.setWrapChoices(true);
                    patternSelector.setTag("scooter-selector-"+feature.key);
                    LinearLayout.LayoutParams pp=new LinearLayout.LayoutParams(-1,-2);pp.topMargin=design.dp(6);pp.bottomMargin=design.dp(8);card.addView(patternSelector,pp);
                }else{
                    // Colours are swatches on the right of the row.
                    LinearLayout swatches=row();swatches.setGravity(Gravity.CENTER_VERTICAL);swatchRow=swatches;
                    for(int i=0;i<feature.optionValues.length;i++){
                        final int choice=feature.optionValues[i];String label=feature.options[i];
                        Swatch swatch=new Swatch(label.equals("Red")?design.accent:label.equals("Ice blue")?design.blue:design.muted);
                        swatch.setContentDescription(T.mainSwatchDescription(shortLabel(feature),feature.optionLabel(i)));swatch.setOnClickListener(v->{if(offWords!=null){toast(offWords);return;}chooseInline(feature,choice);});
                        options.put(choice,swatch);swatches.addView(swatch,new LinearLayout.LayoutParams(design.dp(48),design.dp(48)));
                    }
                    row.line.addView(swatches);
                }
            }else{toggle=null;row.chevron(()->{if(feature.key.equals("charge_start"))showChargingTime();else if(parkedBlocked)toast(T.mainRowStopToChange());else if(offWords!=null)toast(offWords);else editFeature(feature);});}
        }
        /**
         * Search also matches what the row shows in the current language. In English the haystack is what it always was;
         * in another language it holds searchText()'s English and the shown short label and detail, not their English.
         */
        boolean matchesShown(String query){return StatsLabels.matchesShown(query,feature.label().toString(),feature.description().toString(),shortLabel(feature));}
        void refresh(){
            if(feature.key.equals("timed_charging")||feature.key.equals("charge_start")){refreshChargeSchedule();return;}
            if(feature.key.equals("range_algorithm")){
                boolean editable=scooterService!=null&&scooterService.profiles.active()!=null;
                String source=editable&&scooterService.usesLearnedRange()?T.mainRowRangeLearned():T.mainRowRangeScooter();
                parkedBlocked=false;offWords=null;name.setTextColor(editable?design.text:design.muted);action.setEnabled(editable);
                row.line.setAlpha(1f);value.setText(source);value.setTextColor(design.muted);row.setSub(null);
                spinner.setVisibility(View.GONE);result.setVisibility(View.GONE);
                action.setContentDescription(T.mainRowRangeDescription(source));return;
            }
            BleController ble=scooterService==null?null:scooterService.ble;Integer liveActual=ble==null?null:ble.featureValue(feature.key);Integer actual=liveActual!=null?liveActual:scooterService==null?null:scooterService.displayFeatures().get(feature.key);
            // The same decision admits the write; riding keeps a parked-only row tappable to say "Stop to change". A scooter
            // switched off is not a ride: its row says the off reason instead (Decision.parkedOnly, rowRefusal), and stays
            // tappable so the tap says it too (Decision.rowTappable).
            CapabilityResolver.Decision decision=ble==null?null:ble.decision(feature.key);boolean parked=decision!=null&&decision.parkedOnly();
            boolean decided=decision!=null&&decision.rowTappable();
            boolean off=decided&&!decision.available()&&!parked;
            boolean available=decided&&liveActual!=null&&scooterService.featureFresh(feature.key);
            String shown;
            if(feature.type==ScooterCommands.Type.TIME){Double seconds=ble==null?null:ble.telemetry.number("scheduled_charge_time_raw");if(seconds==null&&scooterService!=null){TelemetryHistory.Reading cached=scooterService.displayReadings().get("scheduled_charge_time_raw");if(cached!=null)seconds=cached.number;}available=decided&&seconds!=null&&scooterService.readingFresh("scheduled_charge_time_raw");shown=seconds==null?T.commonNotReported():seconds<=0?T.mainRowNotScheduled():DisplayTime.clock(MainActivity.this,preferences,(long)(seconds*1000)-TimeZone.getDefault().getOffset(System.currentTimeMillis()));}
            else shown=actual==null?T.commonNotReported():valueText(feature,actual);
            boolean choices=feature.type!=ScooterCommands.Type.CHOICE||(ble!=null&&ble.featureChoices(feature.key).length>0);
            // Parked-only settings grey out while the scooter moves; the row stays tappable to say "Stop to change".
            parkedBlocked=available&&choices&&parked;
            CharSequence noteMessage=rowNote(ble,decision,parked);String note=noteMessage==null?null:noteMessage.toString();
            offWords=available&&choices&&off?note:null;
            boolean usable=available&&choices&&!parkedBlocked&&offWords==null;
            name.setTextColor(usable?design.text:design.muted);action.setEnabled(available&&choices);
            row.line.setAlpha(parkedBlocked||offWords!=null?.45f:1f);
            if(toggle==null&&!inline){
                // A long value moves under the label so the row never wraps beside the chevron.
                // Another model's caption joins a long time value under the label too, so neither is squeezed (never on the UT5 MAX).
                boolean captioned=note!=null&&decision!=null&&decision.layer!=ModelRegistry.Layer.UT5_MAX;
                boolean wide=(feature.type!=ScooterCommands.Type.TIME||captioned)&&textOver(shown,10,5.12,value);value.setText(wide?NO_TEXT:shown);row.setSub(joinNote(wide?shown:rowDetail(feature),note));
            }else if(inline)row.setSub(actual==null?T.commonNotReported():note);
            else row.setSub(joinNote(rowDetail(feature),note));
            // Switched off: the choices stay tappable (greyed) so a tap says why, like the other rows (offWords).
            boolean tappable=usable||offWords!=null;
            if(patternSelector!=null){restorePatternSelection(true);patternSelector.setEnabled(tappable);patternSelector.setAlpha(usable?1f:.5f);patternSelector.setRefusal(offWords!=null?()->toast(offWords):null);}
            if(swatchRow!=null)extraSwatches(decision);
            for(Map.Entry<Integer,View> option:options.entrySet()){
                boolean on=actual!=null&&actual.intValue()==option.getKey();View view=option.getValue();
                ((Swatch)view).set(on);
                view.setEnabled(tappable);view.setAlpha(usable?1f:.5f);
                if(Build.VERSION.SDK_INT>=30)view.setStateDescription(on?T.commonSelected():"");
            }
            // Short-lived result state: a spinner in the switch slot once a change has waited 1 s for the scooter (a quicker
            // confirmation shows nothing new), then a red chip if it failed.
            boolean pending=ble!=null&&feature.key.equals(ble.pending());
            boolean spin=pendingLook(waitLook,feature.key,pending,ble==null?0:ble.pendingSinceMs(),action);
            String chip=pending?null:resultChip(ble,feature.key);
            spinner.setVisibility(spin?View.VISIBLE:View.GONE);
            result.setText(chip==null?"":chip);result.setVisibility(chip==null?View.GONE:View.VISIBLE);
            // TalkBack reads the name and value, plus any short state.
            action.setContentDescription(labelValueState(shortLabel(feature),shown,pending?rowConfirmingPart():chip!=null?T.mainRowStateNote(lowerInEnglish(chip)):parkedBlocked?T.mainRowStopPart():note!=null?rowStateNote(note):""));
            // The first second shows the asked side (as the lock switch does), so the tap doesn't look refused; the readback decides after.
            Long asked=pending?ble.pendingValue():null;
            if(toggle!=null){toggle.setVisibility(spin?View.GONE:View.VISIBLE);toggle.setEnabled(usable);toggle.setClickable(offWords==null);toggle.setChecked(asked!=null?asked==1:actual!=null&&actual==1);if(Build.VERSION.SDK_INT>=30)toggle.setStateDescription(actual==null?T.commonNotReported():actual==1?T.commonOn():T.commonOff());}
        }
        private void refreshChargeSchedule(){
            ChargeScheduleController.View charge=scooterService==null?null:scooterService.chargeSchedule();
            BleController ble=scooterService==null?null:scooterService.ble;
            CapabilityResolver.Decision decision=ble==null?null:ble.decision(feature.key);
            String note=rowNote(ble,decision,decision!=null&&decision.parkedOnly());
            String blocked=charge==null?T.mainScheduleConnectYourScooter():toggle==null?charge.manualTimeBlockedReason:charge.manualBlockedReason;
            boolean pending=charge!=null&&charge.busy,on=charge!=null&&charge.manualEnabled;
            // The schedule's writes go one after another: the spinner counts from the operation's start, its backstop from the latest write.
            boolean spin=pendingLook(waitLook,SCHEDULE_WAIT,pending,charge==null?0:charge.busySinceMs,ble==null||ble.pending()==null?0:ble.pendingSinceMs(),action);
            String shown=toggle!=null?(on?T.commonOn():T.commonOff()):charge==null||charge.manualStartWallMs<=0?T.mainRowNotScheduled()
                    :DisplayTime.clock(MainActivity.this,preferences,charge.manualStartWallMs);
            blocked=ChargeScheduleText.shown(blocked);
            // As in refresh(): another model's caption takes a long time value under the label with it (never on the UT5 MAX).
            boolean wide=toggle==null&&note!=null&&decision!=null&&decision.layer!=ModelRegistry.Layer.UT5_MAX&&textOver(shown,10,5.12,value);
            name.setTextColor(blocked==null?design.text:design.muted);value.setText(wide?"":shown);row.setSub(wide?joinNote(shown,note):note);
            action.setEnabled(true);row.line.setAlpha(blocked==null?1f:.5f);parkedBlocked=false;offWords=null;
            spinner.setVisibility(spin?View.VISIBLE:View.GONE);result.setVisibility(View.GONE);
            action.setContentDescription(note==null||note.equals(blocked)?(blocked==null?T.mainLabelValue(shortLabel(feature),shown):T.mainLabelValueDetail(shortLabel(feature),shown,blocked))
                    :blocked==null?T.mainLabelValueDetail(shortLabel(feature),shown,note):T.mainLabelValueDetails(shortLabel(feature),shown,blocked,note));
            // Scheduled charging turned on or off shows the asked side until the scooter answers.
            if(toggle!=null){toggle.setVisibility(spin?View.GONE:View.VISIBLE);toggle.setChecked(pending&&charge.busyManualTarget!=null?charge.busyManualTarget:on);toggle.setEnabled(blocked==null&&!pending);toggle.setClickable(blocked==null&&!pending);toggle.setFocusable(blocked==null&&!pending);}
        }
        /**
         * Short caption for a connected row: why the control is refused (not the transient states the row
         * already shows), else "Unconfirmed here" where an owner saw this model keep its old value (controlNote).
         */
        private String rowNote(BleController ble,CapabilityResolver.Decision d,boolean parked){return controlNote(ble,d,parked,feature.key);}
        /** UT5 MAX swatches never change; colours beyond them (another model's table) show only while that model offers them. */
        private void extraSwatches(CapabilityResolver.Decision decision){
            int[] offered=decision==null||decision.variant==null||decision.variant.decode==FeatureVariant.Decode.UT5_FEATURE?new int[0]:decision.values();
            java.util.HashSet<Integer> base=new java.util.HashSet<>();for(int v:feature.optionValues)base.add(v);
            for(int v:offered)if(!options.containsKey(v)){
                if(!wideSwatches){
                    // Six colours do not fit beside the label: the swatches take their own line, sharing its width.
                    wideSwatches=true;row.line.removeView(swatchRow);
                    for(int i=0;i<swatchRow.getChildCount();i++)swatchRow.getChildAt(i).setLayoutParams(new LinearLayout.LayoutParams(0,design.dp(48),1));
                    LinearLayout.LayoutParams wide=new LinearLayout.LayoutParams(-1,-2);wide.bottomMargin=design.dp(6);card.addView(swatchRow,wide);
                }
                final int choice=v;String label=decision.label(v);
                Swatch swatch=new Swatch(swatchColor(label));swatch.rainbow=label.equals("Rainbow");
                swatch.setContentDescription(T.mainSwatchDescription(shortLabel(feature),decision.labelText(v)));swatch.setOnClickListener(x->{if(offWords!=null){toast(offWords);return;}chooseInline(feature,choice);});
                options.put(choice,swatch);swatchRow.addView(swatch,new LinearLayout.LayoutParams(0,design.dp(48),1));
            }
            for(Map.Entry<Integer,View> option:options.entrySet())if(!base.contains(option.getKey())){
                boolean shown=false;for(int v:offered)shown|=v==option.getKey();option.getValue().setVisibility(shown?View.VISIBLE:View.GONE);
            }
        }
        private void restorePatternSelection(boolean animate){
            Integer actual=scooterService==null?null:scooterService.ble.featureValue(feature.key);
            if(actual==null&&scooterService!=null)actual=scooterService.displayFeatures().get(feature.key);
            int selected=-1;for(int i=0;i<feature.optionValues.length;i++)if(actual!=null&&actual==feature.optionValues[i])selected=i;
            patternSelector.select(selected,animate);
        }
    }
    private void chooseInline(ScooterCommands.Feature feature,int target){
        if(scooterService==null)return;Integer actual=scooterService.ble.featureValue(feature.key);if(actual!=null&&actual==target)return;
        confirmChange(feature,target,()->{if(!scooterService.ble.set(feature.key,target))toast(scooterService.ble.displayMessage());redraw();});
    }
    /** A row's option names in the current language; the ids in feature.options stay what code compares. */
    private static String[] optionTexts(ScooterCommands.Feature feature){
        String[] out=new String[feature.options.length];for(int i=0;i<out.length;i++)out[i]=feature.optionLabel(i).render();return out;
    }
    /** TextFit.over for this text on this view: the layout's width choice, a character count in English. */
    private static boolean textOver(String text,int chars,double ems,TextView view){return TextFit.over(text.length(),chars,ems,view.getPaint().measureText(text),view.getTextSize());}
    /** Swatch colour for a lamp colour label (UT5 MAX: ice blue and red). */
    private int swatchColor(String label){
        switch(label){
            case "Red": return design.accent;
            case "Ice blue": return design.blue;
            case "Blue": return android.graphics.Color.parseColor("#3D6BE0");
            case "Green": return design.ok;
            case "Purple": return android.graphics.Color.parseColor("#8E5BD0");
            default: return design.muted;
        }
    }
    /** Lamp colour swatch; the selected colour gains a ring. */
    private final class Swatch extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);private final int color;private boolean on;
        /** A multicolour lamp mode: drawn as a colour wheel. */
        boolean rainbow;
        Swatch(int color){super(MainActivity.this);this.color=color;setClickable(true);setFocusable(true);
            setBackground(new android.graphics.drawable.RippleDrawable(ColorStateList.valueOf(Ui.withAlpha(design.accent,40)),null,null));}
        void set(boolean selected){if(on!=selected){on=selected;invalidate();}setSelected(selected);}
        @Override public CharSequence getAccessibilityClassName(){return android.widget.RadioButton.class.getName();}
        @Override public void onInitializeAccessibilityNodeInfo(AccessibilityNodeInfo info){super.onInitializeAccessibilityNodeInfo(info);info.setCheckable(true);info.setChecked(on);}
        @Override protected void onDraw(Canvas canvas){
            float cx=getWidth()/2f,cy=getHeight()/2f;paint.setStyle(Paint.Style.FILL);paint.setColor(color);
            if(rainbow)paint.setShader(new android.graphics.SweepGradient(cx,cy,new int[]{0xFFE5484D,0xFFF5B83D,0xFF3DBE6B,0xFF3D6BE0,0xFF8E5BD0,0xFFE5484D},null));
            canvas.drawCircle(cx,cy,design.dp(10),paint);paint.setShader(null);
            if(on){paint.setStyle(Paint.Style.STROKE);paint.setStrokeWidth(design.dp(2));paint.setColor(design.text);canvas.drawCircle(cx,cy,design.dp(14),paint);}
        }
    }
    /** Four signal bars, filled up to a rank. Used by the top speed options and the scooter picker. */
    private final class SignalBars extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);private int rank,color,off;
        /** The top speed the scooter hasn't confirmed yet, after 1 s: the bars turn a spinner (TopSpeedCard). */
        private boolean waiting;
        SignalBars(int rank){super(MainActivity.this);this.rank=rank;setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);}
        void set(int rank,int color,int off){this.rank=rank;this.color=color;this.off=off;invalidate();}
        void waiting(boolean next){if(waiting!=next){waiting=next;invalidate();}}
        @Override protected void onDraw(Canvas canvas){
            if(waiting){
                float size=Math.min(getWidth(),getHeight()),cx=getWidth()/2f,cy=getHeight()/2f;
                if(PendingSpinner.draw(canvas,new RectF(cx-size/2,cy-size/2,cx+size/2,cy+size/2),paint,design.dp(2),color,off)&&resumed&&isShown())postInvalidateOnAnimation();
                paint.setStyle(Paint.Style.FILL);return;
            }
            float bar=design.dp(3),gap=design.dp(2),h=getHeight(),x=(getWidth()-(4*bar+3*gap))/2;float[] heights={.34f,.58f,.82f,1f};
            for(int i=0;i<4;i++){paint.setColor(i<rank?color:off);canvas.drawRoundRect(new RectF(x,h-h*heights[i],x+bar,h),design.dp(1),design.dp(1),paint);x+=bar+gap;}
        }
    }
    /** Small rotating arc for waiting states. */
    private final class Spinner extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
        Spinner(){super(MainActivity.this);setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);}
        @Override protected void onDraw(Canvas canvas){
            float stroke=design.dp(2);RectF arc=new RectF(stroke,stroke,getWidth()-stroke,getHeight()-stroke);
            paint.setStyle(Paint.Style.STROKE);paint.setStrokeWidth(stroke);paint.setStrokeCap(Paint.Cap.ROUND);
            paint.setColor(design.raised);canvas.drawOval(arc,paint);
            boolean motion=Ui.endlessMotionEnabled();
            paint.setColor(design.accent);canvas.drawArc(arc,motion?(SystemClock.uptimeMillis()%1000)*.36f:0,100,false,paint);
            if(resumed&&isShown()&&motion)postInvalidateDelayed(32);
        }
    }
    /** Volt top speed card (ph/24): the current maximum in the rider's units and four raised choices. Commands stay in km/h. */
    private final class TopSpeedCard {
        final ScooterCommands.Feature feature=ScooterCommands.find("maximum_speed");
        final LinearLayout card=column(),options=row();
        final TextView title,amount,unit,status;
        final ArrayList<LinearLayout> buttons=new ArrayList<>();final ArrayList<TextView> numbers=new ArrayList<>();final ArrayList<SignalBars> bars=new ArrayList<>();
        private String styled="";
        /** The speed the rider tapped; its bars turn a spinner once it has waited 1 s for the scooter, until it settles. */
        private Integer requested;private final PendingControl waitLook=new PendingControl();
        TopSpeedCard(){
            card.setPadding(design.dp(16),design.dp(14),design.dp(16),design.dp(16));
            LinearLayout.LayoutParams cardParams=new LinearLayout.LayoutParams(-1,-2);cardParams.bottomMargin=design.dp(10);card.setLayoutParams(cardParams);
            // Naming Sport here states the "Sport mode only" fact without a separate line.
            title=design.text(T.mainSpeedTitle(),12.5f,false);title.setTypeface(design.medium());card.addView(title);
            LinearLayout reading=row();reading.setPadding(0,design.dp(8),0,design.dp(14));
            amount=design.text("—",42,true);amount.setIncludeFontPadding(false);reading.addView(amount);
            unit=design.text("",14,false);unit.setPadding(design.dp(8),0,0,0);reading.addView(unit);
            card.addView(reading);unit.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            for(int i=0;i<feature.optionValues.length;i++){
                final int kmh=feature.optionValues[i];
                LinearLayout button=column();button.setGravity(Gravity.CENTER);button.setMinimumHeight(design.dp(60));button.setPadding(0,design.dp(8),0,design.dp(10));
                SignalBars signal=new SignalBars(i+1);button.addView(signal,new LinearLayout.LayoutParams(design.dp(18),design.dp(12)));
                TextView number=design.text("",16,true);number.setGravity(Gravity.CENTER);number.setPadding(0,design.dp(6),0,0);button.addView(number);
                button.setClickable(true);button.setFocusable(true);button.setOnClickListener(v->choose(v,kmh));
                LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(0,-2,1);if(i>0)p.leftMargin=design.dp(7);options.addView(button,p);
                buttons.add(button);numbers.add(number);bars.add(signal);
            }
            card.addView(options,new LinearLayout.LayoutParams(-1,-2));
            status=design.text("",12,false);status.setPadding(0,design.dp(10),0,0);status.setVisibility(View.GONE);card.addView(status);
        }
        private String number(int kmh,String units){return UNIT_KM.equals(units)?Fmt.integer(kmh):Fmt.integer(Math.round(kmh/1.609344));}
        /** Spoken form: the rounded figure the rider sees, plus the exact OEM km/h value it sends. */
        private String spoken(int kmh,String units){return "km".equals(units)?T.mainSpeedSpokenKm(Fmt.integer(kmh)):T.mainSpeedSpokenMi(number(kmh,units),Fmt.integer(kmh));}
        private void choose(View source,int kmh){
            if(scooterService==null)return;BleController ble=scooterService.ble;
            Integer actual=ble.featureValue(feature.key);if(actual!=null&&actual==kmh)return;
            if(!ble.set(feature.key,kmh))toast(ble.displayMessage());else{requested=kmh;Haptics.tick(source);}redraw();
        }
        void refresh(){
            BleController ble=scooterService==null?null:scooterService.ble;
            Integer live=ble==null?null:ble.featureValue(feature.key);
            Integer actual=live!=null?live:scooterService==null?null:scooterService.displayFeatures().get(feature.key);
            boolean ready=ble!=null&&ble.ready();
            CapabilityResolver.Decision decision=ble==null?null:ble.decision(feature.key);
            boolean available=decision!=null&&(decision.available()||decision.blockedByRide())&&live!=null&&scooterService.featureFresh(feature.key)&&ble.featureChoices(feature.key).length>0;
            String units=preferences.getString("units","mi");
            amount.setText(actual==null?"—":number(actual,units));
            unit.setText("km".equals(units)?T.unitsKmh():"dual".equals(units)&&actual!=null?T.mainSpeedUnitDual(Fmt.integer(actual)):T.unitsMph());
            amount.setContentDescription(actual==null?(ready?T.mainSpeedNotReported():T.mainSpeedNotReportedSeen()):ready?T.mainSpeedValue(spoken(actual,units)):T.mainSpeedValueSeen(spoken(actual,units)));
            for(int i=0;i<buttons.size();i++){
                int kmh=feature.optionValues[i];boolean on=actual!=null&&actual==kmh;
                numbers.get(i).setText(number(kmh,units));
                LinearLayout button=buttons.get(i);button.setEnabled(available);button.setSelected(on);
                button.setContentDescription(T.mainSpeedSet(spoken(kmh,units)));
                if(Build.VERSION.SDK_INT>=30)button.setStateDescription(on?T.commonSelected():"");
            }
            boolean pending=ble!=null&&feature.key.equals(ble.pending());
            // The asked speed is the write's own, so a card rebuilt mid-wait still marks its button.
            Long asked=pending?ble.pendingValue():null;requested=asked==null?null:asked.intValue();
            int index=-1;for(int i=0;i<buttons.size();i++)if(requested!=null&&requested==feature.optionValues[i])index=i;
            boolean spin=pendingLook(waitLook,feature.key,pending,ble==null?0:ble.pendingSinceMs(),card);
            for(int i=0;i<bars.size();i++)bars.get(i).waiting(spin&&i==index);
            if(pending&&index>=0&&Build.VERSION.SDK_INT>=30)buttons.get(index).setStateDescription(waitingWords());
            // A change with no tapped button (an automatic one, or a tap from before the activity was rebuilt) says it in words.
            String feedback=pending?(spin&&index<0?T.mainSpeedConfirmingVisible():null):resultChip(ble,feature.key);
            // An owner saw this model keep its old top speed after a change: say so until a report shows it kept.
            if(feedback==null&&ready&&ModelRegistry.unconfirmed(ble.descriptor(),feature.key))feedback=T.mainRowUnconfirmed();
            status.setText(feedback==null?"":feedback);status.setVisibility(feedback==null?View.GONE:View.VISIBLE);
            String state=ready+"|"+available+"|"+actual;
            if(!state.equals(styled)){styled=state;style(!ready,available,actual);}
        }
        /** Red gradient while live; a grey card when only last-seen values are known. */
        private void style(boolean grey,boolean available,Integer actual){
            int fg=grey?(design.dark?Ui.withAlpha(design.text,200):design.text):design.onAccent;
            if(grey)card.setBackground(design.shape(design.outline,22,0));
            else{android.graphics.drawable.GradientDrawable gradient=new android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TL_BR,new int[]{design.accent,design.accentDeep});gradient.setCornerRadius(design.dp(22));card.setBackground(gradient);}
            title.setTextColor(Ui.withAlpha(fg,220));amount.setTextColor(fg);unit.setTextColor(Ui.withAlpha(fg,220));status.setTextColor(Ui.withAlpha(fg,235));
            int selectedFill=design.dark?design.bg:design.text,selectedText=design.dark?design.text:design.bg;
            for(int i=0;i<buttons.size();i++){
                boolean on=actual!=null&&actual==feature.optionValues[i];
                int fill=on?selectedFill:Ui.withAlpha(android.graphics.Color.BLACK,grey?30:40);
                int ring=on?Ui.withAlpha(android.graphics.Color.WHITE,grey?70:150):Ui.withAlpha(fg,60);
                buttons.get(i).setBackground(raisedOption(fill,ring,on?2:1));
                int ink=on?selectedText:fg;numbers.get(i).setTextColor(ink);
                int barColor=on&&!grey?design.accent:ink;bars.get(i).set(i+1,barColor,Ui.withAlpha(barColor,90));
                buttons.get(i).setAlpha(available||grey?1f:.6f);
            }
        }
        private android.graphics.drawable.Drawable raisedOption(int fill,int ring,int ringDp){
            android.graphics.drawable.GradientDrawable shadow=design.shape(Ui.withAlpha(android.graphics.Color.BLACK,40),12,0);
            android.graphics.drawable.GradientDrawable face=new android.graphics.drawable.GradientDrawable();face.setColor(fill);face.setCornerRadius(design.dp(12));face.setStroke(design.dp(ringDp),ring);
            android.graphics.drawable.LayerDrawable layers=new android.graphics.drawable.LayerDrawable(new android.graphics.drawable.Drawable[]{shadow,face});
            layers.setLayerInset(0,0,design.dp(2),0,0);layers.setLayerInset(1,0,0,0,design.dp(2));
            return new android.graphics.drawable.RippleDrawable(ColorStateList.valueOf(Ui.withAlpha(android.graphics.Color.WHITE,50)),layers,null);
        }
    }
    // ---- Volt dialogs ------------------------------------------------------------------------------
    /** Rounded Volt surface and Saira buttons for the small AlertDialogs; only the primary action (if any) is red. */
    /** One offer per Model ID per app session (it survives Activity recreation), a few seconds after a connection settles; answers persist under ReportInvite.PREFIX. */
    private static final java.util.Set<String> reportInvited=java.util.Collections.synchronizedSet(new java.util.HashSet<>());private Dialog reportDialog;private long reportReadySinceMs;
    /** The offer's read-only check is running; onDestroy stops it (a dialog's dismiss listener runs too late). */
    private boolean reportChecking;
    private void maybeInviteReport(){
        BleController ble=scooterService==null?null:scooterService.ble;
        if(ble==null||!ble.ready()){reportReadySinceMs=0;return;}
        long now=SystemClock.elapsedRealtime();if(reportReadySinceMs==0)reportReadySinceMs=now;
        // The same guard as the check itself: never offer what Check & share would refuse (rides, charge capture or measurement, tests, pending changes).
        if(now-reportReadySinceMs<2500||onboarding!=null||!resumed||reportDialog!=null&&reportDialog.isShowing()
                ||controlDialog!=null&&controlDialog.isShowing()||!ble.discoveryAllowed())return;
        String model=ReportInvite.model(ble.descriptor());
        if(model.isEmpty()||reportInvited.contains(model)||!ReportInvite.due(preferences.getString(ReportInvite.PREFIX+model,""),System.currentTimeMillis()))return;
        reportInvited.add(model);showReportInvite(model);
    }
    /** Help Volt support this scooter: one tap starts the read-only check and opens "Which scooter is this?"; the email app then opens with the report to read before sending. */
    private void showReportInvite(String model){
        LinearLayout box=column();box.setPadding(design.dp(24),design.dp(4),design.dp(24),design.dp(4));
        box.addView(design.text(T.mainReportInviteBody(model),15,false));
        addressLine(box);
        TextView privacy=design.caption(T.mainReportInvitePrivacy());privacy.setPadding(0,design.dp(6),0,0);box.addView(privacy);
        TextView status=design.caption("");status.setPadding(0,design.dp(10),0,0);status.setVisibility(View.GONE);status.setTag("report-invite-status");
        status.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);box.addView(status);
        android.widget.ScrollView scroll=new android.widget.ScrollView(this);scroll.addView(box);
        AlertDialog dialog=new AlertDialog.Builder(dialogContext()).setCustomTitle(dialogTitle(T.mainReportInviteTitle())).setView(scroll)
                .setPositiveButton(T.mainReportCheckShare(),null).setNegativeButton(T.mainReportNotNow(),null).setNeutralButton(T.mainReportDontAsk(),null).create();
        reportDialog=dialog;dialog.show();styleDialog(dialog,AlertDialog.BUTTON_POSITIVE);
        reportChecking=false;
        dialog.getButton(AlertDialog.BUTTON_NEGATIVE).setOnClickListener(v->{preferences.edit().putString(ReportInvite.PREFIX+model,ReportInvite.later(System.currentTimeMillis())).apply();dialog.dismiss();});
        dialog.getButton(AlertDialog.BUTTON_NEUTRAL).setOnClickListener(v->{preferences.edit().putString(ReportInvite.PREFIX+model,"never").apply();dialog.dismiss();});
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v->{
            String[] scooter={""};String problem=startReportCheck(scooter);
            if(problem!=null){status.setText(problem);status.setVisibility(View.VISIBLE);return;}
            dialog.dismiss();showReportPicker(model,scooter,null);
        });
        dialog.setOnDismissListener(d->{if(reportDialog==dialog)reportDialog=null;});
    }
    /** Starts the offer's read-only check on the active scooter (its id goes in scooter[0]); what stopped it, or null once it runs. */
    private String startReportCheck(String[] scooter){
        BleController ble=scooterService==null?null:scooterService.ble;
        if(ble==null||!ble.ready())return T.mainReportConnectFirst();
        ScooterProfiles.Profile checked=scooterService.profiles.active();scooter[0]=checked==null?"":checked.id;
        ble.startDiscovery();
        if(!ble.discovering())return ble.displayText();
        reportChecking=true;return null;
    }
    /** The compatibility checker's Email to Volt: the same sheet and email as the offer, for the check already finished. */
    @Override public void emailReport(CompatibilityReport report){
        if(report==null||scooterService==null||reportDialog!=null&&reportDialog.isShowing())return;
        ScooterProfiles.Profile p=scooterService.profiles.active();
        showReportPicker(scooterService.ble.descriptor().rulePid(),new String[]{p==null?"":p.id},report);
    }
    /**
     * The check runs while the owner says which scooter this is. Next waits for both; a check that stops offers Try again whatever the answer.
     * With finished (from the checker), there is no check to wait for and closing stores no answer to the offer.
     */
    private void showReportPicker(String model,String[] scooter,CompatibilityReport finished){
        CompatibilityReport[] ready={finished};Dialog[] self={null};ModelPicker[] picker={null};
        Runnable phase=()->{
            ModelPicker p=picker[0];
            if(reportChecking){p.primary(T.mainReportNext(),false);p.status(T.mainReportChecking(),true);}
            else if(ready[0]==null)p.primary(T.commonTryAgain(),true);
            else{p.primary(T.mainReportNext(),p.choice()!=null);p.status(p.choice()==null?T.mainReportCheckChoose():T.mainReportCheckFinished(),false);}
        };
        Runnable watch=new Runnable(){@Override public void run(){
            Dialog dialog=self[0];
            if(destroyed||dialog==null||!dialog.isShowing()||!reportChecking)return;
            BleController ble=scooterService==null?null:scooterService.ble;
            // A check that finishes while Volt is in the background waits: the email app opens only in front of Volt.
            if(ble!=null&&ble.discovering()||!resumed){handler.postDelayed(this,400);return;}
            reportChecking=false;
            ScooterProfiles.Profile now=scooterService==null?null:scooterService.profiles.active();
            DiscoveryCoordinator finished=ble==null||now==null||!now.id.equals(scooter[0])?null:ble.discovery();
            ready[0]=finished==null||finished.interrupted()?null:ble.compatibilityReport(AppVersion.name(MainActivity.this));
            if(ready[0]==null)picker[0].status(T.mainReportCheckStopped(),false);
            phase.run();
        }};
        Runnable next=()->{
            if(reportChecking)return;
            if(ready[0]!=null){if(picker[0].choice()!=null)finishReport(model,ready[0],picker[0].choice(),scooter[0],self[0]);return;}
            String problem=startReportCheck(scooter);
            if(problem!=null){picker[0].status(problem,false);return;}
            phase.run();handler.postDelayed(watch,400);
        };
        Runnable close=()->{if(finished==null)preferences.edit().putString(ReportInvite.PREFIX+model,ReportInvite.later(System.currentTimeMillis())).apply();if(self[0]!=null)self[0].dismiss();};
        picker[0]=new ModelPicker(this,design,c->phase.run());
        LinearLayout content=sheetContent(T.mainReportWhich(),null,close);
        picker[0].build(content,new Spinner(),T.mainReportNext(),next);
        Dialog dialog=showTallSheet(content);self[0]=dialog;reportDialog=dialog;
        dialog.setOnCancelListener(d->close.run());
        dialog.setOnDismissListener(d->{if(reportChecking&&scooterService!=null)scooterService.ble.stopDiscovery();reportChecking=false;if(reportDialog==dialog)reportDialog=null;});
        phase.run();if(finished==null)handler.postDelayed(watch,400);
    }
    /** After the check and the owner's answer: optionally name the drive modes, then open the email, still for the same scooter. */
    private void finishReport(String model,CompatibilityReport report,NaveeModels.Choice choice,String scooter,Dialog dialog){
        // A check on the developer simulator says nothing about the saved scooter it stands in for.
        dialog.dismiss();if(scooterService!=null&&!scooterService.simulating())rememberModel(scooter,choice,false);
        java.util.function.Consumer<DriveModeSurvey> send=modes->{
            if(destroyed)return;
            java.util.function.BooleanSupplier same=()->{
                ScooterProfiles.Profile current=scooterService==null?null:scooterService.profiles.active();
                if(current==null||!current.id.equals(scooter)){toast(T.mainReportChanged());return false;}
                return true;
            };
            if(!same.getAsBoolean())return;
            showEmailSheet(ReportInvite.subject(model),ReportInvite.body(report,choice,modes,model),report,same,()->{
                // Its tries now travel with a report the owner is sending: they keep their results but may be pruned.
                if(scooterService!=null)scooterService.ble.markReported(report);
                if(!model.isEmpty())preferences.edit().putString(ReportInvite.PREFIX+model,"sent").apply();toast(T.mainReportThanksReport());
            });
        };
        BleController ble=scooterService==null?null:scooterService.ble;
        // Optional: the owner names each drive mode the scooter reports (DriveModeStep); skipping still sends the report.
        if(ble!=null&&ble.ready()&&ble.telemetry.number("driving_mode")!=null)
            reportDialog=new DriveModeStep(this,design,ble,modes->{if(!destroyed)reportDialog=null;send.accept(modes);}).show();
        else send.accept(null);
    }
    /**
     * Keeps the owner's answer on that scooter, so Volt names and pictures it until Volt can identify it itself (ModelRegistry.ownerModel).
     * A listed model replaces any earlier answer; Not sure clears it only when the owner chose it in Edit scooter (cleared).
     */
    private void rememberModel(String profileId,NaveeModels.Choice choice,boolean cleared){
        ScooterProfiles.Profile p=null;if(scooterService!=null)for(ScooterProfiles.Profile item:scooterService.profiles.all())if(item.id.equals(profileId))p=item;
        if(p==null||choice==null)return;
        String model=choice.source==NaveeModels.Choice.Source.LIST?choice.name:cleared&&!choice.known()?"":null;
        if(model==null||model.equals(p.ownerModel))return;
        p.ownerModel=model;
        // A name Volt chose itself follows the answer, as it follows an identified model on connecting.
        if(p.nameDefault){String name=ModelRegistry.modelName(p.savedDescriptor());p.name=name.isEmpty()?"NAVEE scooter":name;}
        scooterService.profiles.update(p);redraw();
    }
    /** More › My scooters › Edit scooter › Which model is it?: the same sheet as the report flows, saving the owner's answer for that scooter. */
    @Override public void chooseScooterModel(String profileId){
        if(scooterService==null||reportDialog!=null&&reportDialog.isShowing())return;
        ScooterProfiles.Profile p=null;for(ScooterProfiles.Profile item:scooterService.profiles.all())if(item.id.equals(profileId))p=item;
        if(p==null)return;
        Dialog[] self={null};ModelPicker[] picker={null};
        String saved=p.ownerModel;
        Runnable save=()->{
            NaveeModels.Choice choice=picker[0].choice();
            if(choice==null||choice.source==NaveeModels.Choice.Source.TYPED)return; // listed-only below; never a save that keeps nothing
            rememberModel(profileId,choice,true);if(self[0]!=null)self[0].dismiss();
        };
        // Save keeps exactly the row shown as chosen: never an answer the search has hidden.
        picker[0]=new ModelPicker(this,design,c->picker[0].primary(T.mainReportSave(),picker[0].choice()!=null&&picker[0].choiceShown())).listedOnly();
        LinearLayout content=sheetContent(T.mainReportWhich(),null,()->{if(self[0]!=null)self[0].dismiss();});
        picker[0].build(content,null,T.mainReportSave(),save);
        if(!saved.isEmpty()&&saved.equals(NaveeModels.exact(saved)))picker[0].select(NaveeModels.Choice.listed(saved));
        picker[0].primary(T.mainReportSave(),picker[0].choice()!=null&&picker[0].choiceShown());
        picker[0].status(T.mainReportModelNote(),false);
        Dialog dialog=showTallSheet(content);self[0]=dialog;reportDialog=dialog;
        dialog.setOnDismissListener(d->{if(reportDialog==dialog)reportDialog=null;});
    }
    /** After repeated failures on a scooter that has never connected, offer once per app session to email its connection details. */
    private static final java.util.Set<String> connectOffered=java.util.Collections.synchronizedSet(new java.util.HashSet<>());
    private void maybeOfferConnectionReport(){
        BleController ble=scooterService==null?null:scooterService.ble;
        if(ble==null||ble.simulating()||!resumed||ble.state()!=BleController.State.DISCONNECTED)return;
        if(reportDialog!=null&&reportDialog.isShowing()||controlDialog!=null&&controlDialog.isShowing())return;
        ScooterProfiles.Profile p=scooterService.profiles.active();
        if(p==null||!p.configured()||connectOffered.contains(p.id))return;
        if(!ConnectionReport.due(p.lastConnected==0,ble.connectionAttempts(p.id),preferences.getString(ConnectionReport.PREFIX+p.id,""),System.currentTimeMillis()))return;
        connectOffered.add(p.id);showConnectionReportOffer(p);
    }
    /** Volt couldn't connect: Send details asks which scooter this is, then the email app opens with the redacted connection details to read before sending. */
    private void showConnectionReportOffer(ScooterProfiles.Profile p){
        LinearLayout box=column();box.setPadding(design.dp(24),design.dp(4),design.dp(24),design.dp(4));
        box.addView(design.text(T.mainReportFailureBody(),15,false));
        addressLine(box);
        TextView privacy=design.caption(T.mainReportFailurePrivacy());
        privacy.setPadding(0,design.dp(6),0,0);box.addView(privacy);
        android.widget.ScrollView scroll=new android.widget.ScrollView(this);scroll.addView(box);
        AlertDialog dialog=new AlertDialog.Builder(dialogContext()).setCustomTitle(dialogTitle(T.mainReportFailureTitle())).setView(scroll)
                .setPositiveButton(T.mainReportSendDetails(),null).setNegativeButton(T.mainReportNotNow(),null).setNeutralButton(T.mainReportDontAsk(),null).create();
        reportDialog=dialog;dialog.show();styleDialog(dialog,AlertDialog.BUTTON_POSITIVE);
        String key=ConnectionReport.PREFIX+p.id;
        dialog.getButton(AlertDialog.BUTTON_NEGATIVE).setOnClickListener(v->{preferences.edit().putString(key,ReportInvite.later(System.currentTimeMillis())).apply();dialog.dismiss();});
        dialog.getButton(AlertDialog.BUTTON_NEUTRAL).setOnClickListener(v->{preferences.edit().putString(key,"never").apply();dialog.dismiss();});
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v->{dialog.dismiss();showConnectionPicker(p,key);});
        dialog.setOnDismissListener(d->{if(reportDialog==dialog)reportDialog=null;});
    }
    private void showConnectionPicker(ScooterProfiles.Profile p,String key){
        Dialog[] self={null};ModelPicker[] picker={null};
        Runnable send=()->{
            if(picker[0].choice()==null||scooterService==null)return;
            rememberModel(p.id,picker[0].choice(),false);
            BleController ble=scooterService.ble;String model=ble.advertisedModelId(p);
            String json=ConnectionReport.json(AppVersion.name(this),Build.VERSION.SDK_INT,Build.MANUFACTURER+" "+Build.MODEL,model,ble.advertisedTransport(p),ble.mtu(),
                    ble.connectionAttempts(p.id),ble.connectionActivity(p.id),KeyRoute.reported(p.keyRoute,OnboardingScreen.madeKeyRecord(this,p.id)),
                    OnboardingScreen.setupReport(this,p.id));
            if(email(ConnectionReport.subject(model),ConnectionReport.body(json,picker[0].choice(),model))){preferences.edit().putString(key,"sent").apply();self[0].dismiss();toast(T.mainReportThanksDetails());}
            else toast(T.mainReportNoEmailDetails());
        };
        Runnable close=()->{preferences.edit().putString(key,ReportInvite.later(System.currentTimeMillis())).apply();if(self[0]!=null)self[0].dismiss();};
        picker[0]=new ModelPicker(this,design,c->{picker[0].primary(T.mainReportSend(),true);picker[0].status(T.mainReportEmailNext(),false);});
        LinearLayout content=sheetContent(T.mainReportWhich(),null,close);
        picker[0].build(content,null,T.mainReportSend(),send);
        picker[0].primary(T.mainReportSend(),false);picker[0].status(T.mainReportChooseSend(),false);
        Dialog dialog=showTallSheet(content);self[0]=dialog;reportDialog=dialog;
        dialog.setOnCancelListener(d->close.run());
        dialog.setOnDismissListener(d->{if(reportDialog==dialog)reportDialog=null;});
    }
    /** The report address on its own line, so it never wraps mid-address. */
    private void addressLine(LinearLayout box){
        TextView to=design.caption(T.mainReportTo(ReportInvite.ADDRESS));to.setPadding(0,design.dp(10),0,0);to.setTextIsSelectable(true);box.addView(to);
    }
    /** More › Report an issue: the email sheet, with the finished compatibility check's report in the file when there is one. */
    @Override public boolean emailVolt(String subject,String body){
        if(reportDialog!=null&&reportDialog.isShowing())return true;
        CompatibilityReport report=scooterService==null?null:scooterService.ble.compatibilityReport(AppVersion.name(this));
        showEmailSheet(subject,body,report,null,null);return true;
    }
    /**
     * Battery & charging › Charge history & recordings › Email to Volt: the exported recordings ride the report emails'
     * attachment (DiagnosticsProvider: a read-only snapshot only the receiving app may read), under their own name,
     * volt-charge-recordings.json (ChargeSend.attachment). The export can be tens of MB, so it is moved into place off
     * the main thread, never read into memory; over 25 MB it arrives already gzip-compressed, as
     * volt-charge-recordings.json.gz (the owner's decisions on #383): the service compresses it as the last step of
     * the export, under its exporting flag and before the mailbox hand-over (ChargeSend.prepare; #412 review), so this
     * step stays a rename and a recreation during the compression can't lose the email. The subject is fixed English for the
     * developer's inbox (IssueReport.chargeRecordingsSubject) and names the model; the body carries only Volt's version
     * and that model, as Report an issue does. The model line comes with the file, taken when the row was tapped
     * (ChargeSend.Export), so a scooter selected meanwhile can't relabel it. The attachment, once in place, goes back
     * through ChargeSend.MAILBOX (ChargeSend.Export.attached), so the activity showing Volt then opens the email, a
     * recreated one too, exactly once (#419 review: a recreation during this step lost the email); one that can't be
     * prepared goes the same way as a failure. Toasts when the attachment can't be prepared, or no email app can take it.
     */
    /**
     * ChargeSend.MAILBOX's receiver while this activity shows Volt: it moves a finished export into place, emails an
     * attachment that is ready, or toasts a failed one ("Charge recordings could not be exported", or the service's other
     * status), rendered now in the current language, once (#412 round-2 review; #419 review).
     */
    private final java.util.function.Consumer<ChargeSend.Export> chargeMail=export->{
        if(export.failed()){if(!destroyed)toast(export.failure.length()==0?ScooterService.chargeExportFailed():export.failure);}
        else if(destroyed)export.discard();
        else if(export.attached())openChargeEmail(export);
        else emailChargeRecordings(export.file,export.model);};
    @Override public void emailChargeRecordings(File recordings,String model){
        Context app=getApplicationContext();
        new Thread(()->{
            Uri uri;try{uri=DiagnosticsProvider.adopt(app,recordings);}catch(java.io.IOException|RuntimeException failed){uri=null;}
            // An attachment that couldn't be prepared says so, not "no email app" (#387 review).
            ChargeSend.Export ready=uri==null?ChargeSend.Export.failed(ScooterService.chargeExportFailed())
                    :ChargeSend.Export.attached(uri.toString(),DiagnosticsProvider.file(app,uri),model);
            // Not this activity's handler: onDestroy clears its queue, which would drop the hand-over with it.
            new Handler(Looper.getMainLooper()).post(()->ChargeSend.MAILBOX.deliver(ready,System.currentTimeMillis()));
        },"Volt-email-export").start();
    }
    /** Opens the email for an attachment already in place (ChargeSend.Export.attached); toasts when no app can take it. */
    private void openChargeEmail(ChargeSend.Export export){
        String version=AppVersion.name(this);
        String subject=IssueReport.chargeRecordingsSubject(version,export.model);
        String body="Volt "+version+(export.model.isEmpty()?"":"\n"+export.model)+"\n";
        ChargeSend.Outcome outcome=ChargeSend.outcome(true,sendWithUri(subject,body,Uri.parse(export.attachment)));
        if(outcome==ChargeSend.Outcome.NO_EMAIL_APP)toast(HubText.chargeSendNoEmail());
        // Handed to Android, not yet taken: Battery & charging's invite counts as answered only once an app takes the email
        // (onStop), never when a chooser opens and is closed again (#537 review, F03; ChargeInvite.HandOver).
        else if(outcome==ChargeSend.Outcome.SENT)chargeHandOver.opened();
    }
    /** Email to Volt's hand-over, waiting to learn whether an app took the email (ChargeInvite.HandOver). */
    private final ChargeInvite.HandOver chargeHandOver=new ChargeInvite.HandOver();
    /** The Language sheet's drafts: straight to the email app, never the diagnostics sheet. */
    @Override public boolean emailDraft(String subject,String body){return email(subject,body);}
    /** app_settings: whether report emails carry the diagnostics file; on until the owner unticks it, then remembered. */
    static final String REPORT_DIAGNOSTICS="report_diagnostics";
    /** The open diagnostics preview, over the email sheet. */
    private Dialog diagnosticsPreview;
    /**
     * The last step of both report emails, before the email app opens: Include diagnostics, what the file holds, and
     * Preview, which shows it exactly. The file is built once, here, so what the owner previews is what is attached.
     * ready is asked again on Open email (false closes the sheet, sending nothing); sent runs once the email app opened.
     */
    private void showEmailSheet(String subject,String body,CompatibilityReport report,java.util.function.BooleanSupplier ready,Runnable sent){
        final String bundle=scooterService==null?null:scooterService.diagnosticsBundle(report);
        Dialog[] self={null};
        LinearLayout content=sheetContent(T.mainReportEmailTitle(),null,()->{if(self[0]!=null)self[0].dismiss();});
        TextView to=design.caption(T.mainReportTo(ReportInvite.ADDRESS));to.setTextIsSelectable(true);to.setPadding(design.dp(4),0,design.dp(4),design.dp(12));content.addView(to);
        LinearLayout card=design.card();card.setTag("diagnostics-card");
        LinearLayout line=row();line.setGravity(Gravity.CENTER_VERTICAL);line.setMinimumHeight(design.dp(48));line.setTag("diagnostics-row");
        android.widget.CheckBox include=new android.widget.CheckBox(dialogContext());include.setTag("diagnostics-include");
        include.setButtonTintList(new ColorStateList(new int[][]{new int[]{-android.R.attr.state_enabled},new int[]{android.R.attr.state_checked},new int[]{}},new int[]{design.dim,design.accent,design.muted}));
        include.setChecked(bundle!=null&&preferences.getBoolean(REPORT_DIAGNOSTICS,true));include.setEnabled(bundle!=null);
        include.setClickable(false);include.setFocusable(false);include.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        line.addView(include,new LinearLayout.LayoutParams(design.dp(36),design.dp(36)));
        // The narrow-label ladder: the full label, then the short one; never a word broken or the text shrunk.
        TextView label=new TextView(this){@Override protected void onMeasure(int width,int height){
            int room=MeasureSpec.getSize(width)-getTotalPaddingLeft()-getTotalPaddingRight();
            String full=T.mainReportInclude();
            String want=MeasureSpec.getMode(width)==MeasureSpec.UNSPECIFIED||getPaint().measureText(full)<=room?full:T.mainReportIncludeShort();
            if(!want.contentEquals(getText()))setText(want);
            super.onMeasure(width,height);
        }};
        label.setText(T.mainReportInclude());label.setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP,15*design.textScale);label.setTypeface(design.bold());
        label.setTextColor(bundle==null?design.muted:design.text);label.setIncludeFontPadding(false);label.setMaxLines(1);label.setPadding(design.dp(6),0,design.dp(6),0);
        label.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);label.setTag("diagnostics-label");
        line.addView(label,new LinearLayout.LayoutParams(0,-2,1));
        line.setClickable(bundle!=null);line.setFocusable(bundle!=null);line.setBackground(rowRipple());line.setContentDescription(T.mainReportInclude());
        line.setAccessibilityDelegate(new View.AccessibilityDelegate(){@Override public void onInitializeAccessibilityNodeInfo(View v,AccessibilityNodeInfo info){
            super.onInitializeAccessibilityNodeInfo(v,info);info.setClassName(android.widget.CheckBox.class.getName());info.setCheckable(true);info.setChecked(include.isChecked());info.setEnabled(include.isEnabled());}});
        line.setOnClickListener(v->{if(!include.isEnabled())return;include.setChecked(!include.isChecked());preferences.edit().putBoolean(REPORT_DIAGNOSTICS,include.isChecked()).apply();});
        TextView preview=design.text(T.mainReportPreview(),14,false);preview.setTypeface(design.medium());preview.setTextColor(design.accent);preview.setGravity(Gravity.CENTER);
        preview.setMinHeight(design.dp(48));preview.setMinWidth(design.dp(48));preview.setPadding(design.dp(12),0,design.dp(4),0);preview.setMaxLines(1);
        preview.setClickable(true);preview.setFocusable(true);preview.setTag("diagnostics-preview");preview.setContentDescription(T.mainReportPreviewDescription());
        preview.setOnClickListener(v->{if(bundle!=null)showDiagnosticsPreview(bundle);});preview.setVisibility(bundle==null?View.GONE:View.VISIBLE);
        line.addView(preview,new LinearLayout.LayoutParams(-2,-2));
        card.addView(line);
        TextView note=design.caption(bundle==null?T.mainReportNoBundle():T.mainReportDiagnosticsNote());
        note.setPadding(design.dp(4),design.dp(6),design.dp(4),0);note.setTag(TAG_DIAGNOSTICS_NOTE);card.addView(note);
        content.addView(card);
        TextView open=design.button(T.mainReportOpenEmail(),()->{
            if(ready!=null&&!ready.getAsBoolean()){if(self[0]!=null)self[0].dismiss();return;}
            boolean attach=bundle!=null&&include.isChecked(),opened=attach&&emailWithFile(subject,body,bundle);
            if(!opened){opened=email(subject,body);if(opened&&attach)toast(T.mainReportNoAttach());}
            if(!opened){toast(T.mainReportNoEmail());return;}
            if(self[0]!=null)self[0].dismiss();if(sent!=null)sent.run();
        });
        open.setTag("email-open");content.addView(open);
        AlertDialog dialog=showSheet(content);self[0]=dialog;reportDialog=dialog;
        dialog.setOnDismissListener(d->{if(diagnosticsPreview!=null)diagnosticsPreview.dismiss();if(reportDialog==dialog)reportDialog=null;});
    }
    /** The exact diagnostics file, readable and scrollable, over the email sheet. */
    private void showDiagnosticsPreview(String bundle){
        if(diagnosticsPreview!=null&&diagnosticsPreview.isShowing())return;
        Dialog[] self={null};
        int bytes=bundle.getBytes(StandardCharsets.UTF_8).length;
        String size=bytes<1024?T.mainReportSizeBytes(bytes,bytes):T.mainReportSizeKb(Fmt.decimal(Locale.ROOT, bytes / 1024.0, 1));
        LinearLayout content=sheetContent(T.mainReportDiagnosticsTitle(),T.mainReportPreviewBody(DiagnosticsProvider.NAME,size),()->{if(self[0]!=null)self[0].dismiss();});
        // A recycled list of 40-line blocks (DiagnosticsBundle.previewBlocks): only the blocks on screen are laid out, so a
        // worst-case file opens without stalling. Joined with line breaks, the blocks are the exact file.
        final java.util.List<String> blocks=DiagnosticsBundle.previewBlocks(bundle);
        android.widget.ListView list=new android.widget.ListView(this);list.setTag("diagnostics-preview-list");list.setBackground(design.shape(design.surface,16,0));
        list.setDivider(null);list.setDividerHeight(0);list.setSelector(new android.graphics.drawable.ColorDrawable(0));list.setItemsCanFocus(true);
        list.setPadding(design.dp(12),design.dp(12),design.dp(12),design.dp(12));list.setClipToPadding(false);list.setScrollBarStyle(View.SCROLLBARS_OUTSIDE_OVERLAY);
        list.setAdapter(new android.widget.BaseAdapter(){
            @Override public int getCount(){return blocks.size();}
            @Override public Object getItem(int position){return blocks.get(position);}
            @Override public long getItemId(int position){return position;}
            @Override public View getView(int position,View recycled,android.view.ViewGroup parent){
                TextView block=recycled instanceof TextView?(TextView)recycled:design.text("",12,false);
                if(recycled==null){block.setTypeface(android.graphics.Typeface.MONOSPACE);block.setTextIsSelectable(true);block.setTag("diagnostics-preview-block");}
                block.setText(blocks.get(position));return block;
            }
        });
        content.addView(list,new LinearLayout.LayoutParams(-1,0,1));
        Dialog dialog=showTallSheet(content);self[0]=dialog;diagnosticsPreview=dialog;
        dialog.setOnDismissListener(d->{if(diagnosticsPreview==dialog)diagnosticsPreview=null;});
    }
    /**
     * As email(), with the diagnostics file attached (DiagnosticsProvider). Only the app that receives this intent may
     * read it, through the intent's own read grant; false when the file can't be written or no app can take it.
     */
    private boolean emailWithFile(String subject,String body,String bundle){
        Uri uri;try{uri=DiagnosticsProvider.write(this,bundle);}catch(java.io.IOException|RuntimeException failed){return false;}
        return sendWithUri(subject,body,uri);
    }
    /**
     * emailWithFile's send, for a snapshot DiagnosticsProvider already holds, typed and named as the provider serves it
     * (volt-diagnostics.json, or the charge recordings' own name, gzip-compressed over 25 MB); false when no app can take it.
     */
    private boolean sendWithUri(String subject,String body,Uri uri){
        String name=uri.getLastPathSegment(),type=DiagnosticsProvider.type(name);
        Intent send=new Intent(Intent.ACTION_SEND);send.setType(type==null?DiagnosticsProvider.TYPE:type);
        send.putExtra(Intent.EXTRA_EMAIL,new String[]{ReportInvite.ADDRESS});send.putExtra(Intent.EXTRA_SUBJECT,subject);send.putExtra(Intent.EXTRA_TEXT,body);
        send.putExtra(Intent.EXTRA_STREAM,uri);send.setClipData(android.content.ClipData.newRawUri(name,uri));
        send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        // Email apps only, as the plain email opens them (a mailto selector); else the chooser of apps that take an email.
        send.setSelector(new Intent(Intent.ACTION_SENDTO,Uri.parse("mailto:")));
        try{startActivity(send);return true;}catch(android.content.ActivityNotFoundException none){}
        send.setSelector(null);send.setType("message/rfc822");
        try{startActivity(Intent.createChooser(send,T.mainReportChooser()));return true;}catch(RuntimeException none){return false;}
    }
    /** Opens the owner's email app addressed to Volt's report alias and filled in; false when no app can. */
    private boolean email(String subject,String body){
        Intent mail=new Intent(Intent.ACTION_SENDTO,Uri.parse("mailto:"));
        mail.putExtra(Intent.EXTRA_EMAIL,new String[]{ReportInvite.ADDRESS});mail.putExtra(Intent.EXTRA_SUBJECT,subject);
        mail.putExtra(Intent.EXTRA_TEXT,body);
        try{startActivity(mail);return true;}catch(android.content.ActivityNotFoundException none){}
        Intent send=new Intent(Intent.ACTION_SEND);send.setType("message/rfc822");send.putExtras(mail);
        try{startActivity(Intent.createChooser(send,T.mainReportChooser()));return true;}catch(RuntimeException none){return false;}
    }
    /** The sheets and dialogs shown through showSheet, showTallSheet and styleDialog, held weakly, for dialogShowing. */
    private final java.util.Set<Dialog> shownDialogs=java.util.Collections.newSetFromMap(new java.util.WeakHashMap<>());
    /**
     * One of this activity's sheets or dialogs is showing: riding mode's silent alert banner waits under it (its time
     * held) and shows once it closes. Asked anew on every look, so however a dialog goes, it stops counting at once.
     */
    @Override public boolean dialogShowing(){
        for(Dialog d:new Dialog[]{scanDialog,controlDialog,missedStartDialog,scheduleTestDialog,chargeAlertDialog,quickMenuDialog,reportDialog,tallSheet})if(d!=null&&d.isShowing())return true;
        for(Dialog d:shownDialogs)if(d.isShowing())return true;
        return sheetShowing();
    }
    private void styleDialog(AlertDialog dialog,int primaryButton){
        OwnDialogs.track(dialog);
        shownDialogs.add(dialog);
        android.view.Window window=dialog.getWindow();
        if(window!=null)window.setBackgroundDrawable(new android.graphics.drawable.InsetDrawable(design.shape(design.surface,24,0),design.dp(16)));
        TextView message=dialog.findViewById(android.R.id.message);
        if(message!=null){message.setTypeface(design.regular());message.setTextColor(design.muted);message.setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP,14*design.textScale);message.setLineSpacing(design.dp(3),1);}
        for(int which:new int[]{AlertDialog.BUTTON_POSITIVE,AlertDialog.BUTTON_NEGATIVE,AlertDialog.BUTTON_NEUTRAL})
            styleDialogButton(dialog.getButton(which),which==primaryButton?design.accent:design.text);
    }
    private void styleDialogButton(android.widget.Button button,int color){
        if(button==null)return;button.setTextColor(color);button.setTypeface(design.semibold());button.setAllCaps(false);
        button.setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP,14*design.textScale);
    }
    private TextView dialogTitle(String title){
        TextView view=design.text(title,20,true);view.setPadding(design.dp(24),design.dp(22),design.dp(24),design.dp(6));
        if(Build.VERSION.SDK_INT>=28)view.setAccessibilityHeading(true);return view;
    }
    /** Bottom sheet frame (ph/27): grab handle, title, close button and an optional one-line explanation. */
    @Override public LinearLayout sheetContent(String title,String explanation,Runnable close){
        LinearLayout content=column();content.setPadding(design.dp(18),design.dp(8),design.dp(18),design.dp(18));
        View grab=new View(this);grab.setBackground(design.shape(design.outline,2,0));
        LinearLayout.LayoutParams grabParams=new LinearLayout.LayoutParams(design.dp(36),design.dp(4));grabParams.gravity=Gravity.CENTER_HORIZONTAL;grabParams.bottomMargin=design.dp(8);content.addView(grab,grabParams);
        LinearLayout head=row();head.setGravity(Gravity.CENTER_VERTICAL);
        TextView heading=design.text(title,20,true);if(Build.VERSION.SDK_INT>=28)heading.setAccessibilityHeading(true);head.addView(heading,new LinearLayout.LayoutParams(0,-2,1));
        FrameLayout dismiss=new FrameLayout(this);
        android.graphics.drawable.GradientDrawable disc=new android.graphics.drawable.GradientDrawable();disc.setShape(android.graphics.drawable.GradientDrawable.OVAL);disc.setColor(design.surface);
        dismiss.setBackground(new android.graphics.drawable.RippleDrawable(ColorStateList.valueOf(Ui.withAlpha(design.accent,40)),disc,null));
        dismiss.addView(design.icon("close",16,design.text),new FrameLayout.LayoutParams(design.dp(16),design.dp(16),Gravity.CENTER));
        dismiss.setContentDescription(T.commonClose());dismiss.setClickable(true);dismiss.setFocusable(true);dismiss.setOnClickListener(v->close.run());
        LinearLayout.LayoutParams dismissParams=new LinearLayout.LayoutParams(design.dp(48),design.dp(48));dismissParams.leftMargin=design.dp(10);head.addView(dismiss,dismissParams);
        content.addView(head);
        if(explanation!=null&&!explanation.isEmpty()){TextView line=design.caption(explanation);line.setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP,13*design.textScale);line.setPadding(0,design.dp(6),0,design.dp(14));content.addView(line);}
        else{View gap=new View(this);content.addView(gap,new LinearLayout.LayoutParams(1,design.dp(10)));}
        return content;
    }
    @Override public AlertDialog showSheet(View content){
        ScrollView holder=new ScrollView(this);holder.addView(content,new ScrollView.LayoutParams(-1,-2));
        AlertDialog dialog=new AlertDialog.Builder(dialogContext()).setView(holder).create();
        android.view.Window window=dialog.getWindow();
        Motion.present(dialog,Motion.SHEET);if(openingInPlace)Motion.inPlace(dialog);
        if(window!=null){
            android.graphics.drawable.GradientDrawable sheet=new android.graphics.drawable.GradientDrawable();sheet.setColor(design.bg);
            float r=design.dp(24);sheet.setCornerRadii(new float[]{r,r,r,r,0,0,0,0});sheet.setStroke(design.dp(1),design.raised);
            // Its height glides with the rows a switch or chip reveals inside it (Motion.reveal) instead of jumping.
            Motion.sheet(dialog,holder,sheet);window.setGravity(Gravity.BOTTOM);
            window.setLayout(ViewGroup.LayoutParams.MATCH_PARENT,ViewGroup.LayoutParams.WRAP_CONTENT);
            window.getDecorView().setPadding(0,0,0,0);
        }
        dialog.show();shownDialogs.add(dialog);
        if(window!=null)window.setLayout(ViewGroup.LayoutParams.MATCH_PARENT,ViewGroup.LayoutParams.WRAP_CONTENT);
        return dialog;
    }
    /**
     * A sheet that follows a finger (the dock's All sheet), kept for dialogShowing and for Back: it is drawn in this
     * window, so Back asks it first (navigateBack).
     */
    @Override public DragSheet dragSheet(DragSheet.Source source,View content,View... header){return new DragSheet(this,design,source,content,header,dragSheets::add);}
    private final java.util.Set<DragSheet> dragSheets=java.util.Collections.newSetFromMap(new java.util.WeakHashMap<>());
    /** One of this window's own sheets (DragSheet) is over the page. */
    private boolean sheetShowing(){for(DragSheet s:dragSheets)if(s.showing())return true;return false;}
    /** The open tall sheet, kept nine-tenths of Volt's window tall through rotation, folding and window resizing. */
    private Dialog tallSheet;private boolean tallSheetFollows;
    private int tallSheetHeight(){int h=getWindow().getDecorView().getHeight();return Math.round((h>0?h:getResources().getDisplayMetrics().heightPixels)*.9f);}
    private void fitTallSheet(){
        android.view.Window window=tallSheet==null||!tallSheet.isShowing()?null:tallSheet.getWindow();
        if(window!=null&&window.getAttributes().height!=tallSheetHeight())window.setLayout(ViewGroup.LayoutParams.MATCH_PARENT,tallSheetHeight());
    }
    /** A bottom sheet of fixed height whose content fills it, so a long list scrolls between a fixed title and footer. */
    private Dialog showTallSheet(LinearLayout content){
        Dialog dialog=new Dialog(dialogContext());dialog.requestWindowFeature(android.view.Window.FEATURE_NO_TITLE);
        dialog.setContentView(content,new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,ViewGroup.LayoutParams.MATCH_PARENT));
        content.setFocusableInTouchMode(true);content.requestFocus();
        android.view.Window window=dialog.getWindow();
        Motion.present(dialog,Motion.SHEET);if(openingInPlace)Motion.inPlace(dialog);
        if(window!=null){
            android.graphics.drawable.GradientDrawable sheet=new android.graphics.drawable.GradientDrawable();sheet.setColor(design.bg);
            float r=design.dp(24);sheet.setCornerRadii(new float[]{r,r,r,r,0,0,0,0});sheet.setStroke(design.dp(1),design.raised);
            window.setBackgroundDrawable(sheet);window.setGravity(Gravity.BOTTOM);window.getDecorView().setPadding(0,0,0,0);
            // The keyboard waits for a tap on the search box; while it is up, the sheet rises so the results above it stay in view.
            window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_HIDDEN|WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
        }
        dialog.show();shownDialogs.add(dialog);
        if(window!=null)window.setLayout(ViewGroup.LayoutParams.MATCH_PARENT,tallSheetHeight());
        tallSheet=dialog;
        // Volt's window changes size without being recreated (configChanges): follow it, keeping the sheet's answer and check.
        if(!tallSheetFollows){tallSheetFollows=true;getWindow().getDecorView().addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob)->{if(b-t!=ob-ot)fitTallSheet();});}
        return dialog;
    }
    private static final String RANGE_INTRO_SEEN="range_learned_intro_seen";
    private RangeSourceSheet rangeSourceSheet;
    private void showRangeSource(){
        if(scooterService==null||scooterService.profiles.active()==null){toast(T.mainAlertChooseScooter());return;}
        if(controlDialog!=null)controlDialog.dismiss();
        rangeSourceSheet=new RangeSourceSheet();
    }
    /** Local source choice; the scooter option retains the guarded drive-mode follower. */
    private final class RangeSourceSheet {
        final String profile=scooterService.profiles.active().id;
        final AlertDialog dialog;
        final ArrayList<LinearLayout> options=new ArrayList<>();
        final ArrayList<Ui.RadioDot> dots=new ArrayList<>();
        final ArrayList<TextView> names=new ArrayList<>();
        final TextView status;
        final View progress;
        final LinearLayout statusRow;
        AlertDialog intro;
        boolean pending;
        int requestId;
        long requestedRevision=-1;
        LearnedRangeEstimate.Result result;
        RangeSourceSheet(){
            final AlertDialog[] self=new AlertDialog[1];
            LinearLayout body=sheetContent(T.mainRangeTitle(),null,()->{if(self[0]!=null)self[0].dismiss();});
            body.setTag("range-source-sheet");
            LinearLayout list=design.groupCard();body.addView(list,new LinearLayout.LayoutParams(-1,-2));
            String[] labels={T.mainRangeScooter(),T.mainRangeVolt()};
            for(int i=0;i<labels.length;i++){
                if(i>0)design.divider(list);
                final boolean learned=i==1;
                LinearLayout option=row();option.setGravity(Gravity.CENTER_VERTICAL);
                option.setMinimumHeight(design.dp(64));option.setPadding(design.dp(4),design.dp(12),design.dp(4),design.dp(12));
                TextView name=design.text(labels[i],16,false);name.setMaxLines(3);
                option.addView(name,new LinearLayout.LayoutParams(0,-2,1));
                Ui.RadioDot dot=design.radioDot();LinearLayout.LayoutParams dp=new LinearLayout.LayoutParams(design.dp(24),design.dp(24));dp.leftMargin=design.dp(14);option.addView(dot,dp);
                option.setTag(learned?"range-source-volt":"range-source-scooter");
                option.setClickable(true);option.setFocusable(true);option.setBackground(rowRipple());option.setContentDescription(labels[i]);
                name.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
                dot.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
                option.setAccessibilityDelegate(new View.AccessibilityDelegate(){@Override public void onInitializeAccessibilityNodeInfo(View v,AccessibilityNodeInfo info){super.onInitializeAccessibilityNodeInfo(v,info);info.setClassName(android.widget.RadioButton.class.getName());info.setCheckable(true);info.setChecked(dot.checked);}});
                option.setOnClickListener(v->choose(learned));list.addView(option);options.add(option);dots.add(dot);names.add(name);
            }
            statusRow=row();statusRow.setGravity(Gravity.CENTER_VERTICAL);statusRow.setPadding(design.dp(4),design.dp(14),design.dp(4),0);
            progress=new Spinner();LinearLayout.LayoutParams sp=new LinearLayout.LayoutParams(design.dp(16),design.dp(16));sp.rightMargin=design.dp(10);statusRow.addView(progress,sp);
            status=design.caption("");status.setTag("range-learning-status");status.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
            statusRow.addView(status,new LinearLayout.LayoutParams(0,-2,1));body.addView(statusRow);
            dialog=showSheet(body);self[0]=dialog;controlDialog=dialog;
            dialog.setOnDismissListener(d->{requestId++;if(intro!=null)intro.dismiss();if(rangeSourceSheet==this)rangeSourceSheet=null;if(controlDialog==dialog)controlDialog=null;});
            refresh();
            request();
        }
        boolean current(){return !destroyed&&scooterService!=null&&scooterService.profiles.active()!=null&&profile.equals(scooterService.profiles.active().id);}
        void choose(boolean learned){
            if(!current()){dialog.dismiss();return;}
            Haptics.tick(options.get(learned?1:0));
            if(learned&&scooterService.simulating()){toast(T.mainRangeExitSimulation());return;}
            if(learned&&requestedRevision!=scooterService.learnedRangeRevision())request();
            if(learned&&(pending||result==null)){toast(T.mainRangeChecking());return;}
            if(learned&&result.status==LearnedRangeEstimate.Status.UNAVAILABLE){request();return;}
            if(learned&&result.status==LearnedRangeEstimate.Status.INSUFFICIENT){
                showExplanation(false);return;
            }
            scooterService.useLearnedRange(learned);
            // An explicit scooter choice means following drive mode. Opening the picker or
            // choosing Volt preserves an existing fixed firmware preference without writes.
            if(!learned&&!scooterService.followsRidingMode())scooterService.followRidingMode(true);
            if(learned&&!preferences.getBoolean(RANGE_INTRO_SEEN,false))showExplanation(true);
            refresh();
        }
        void showExplanation(boolean firstUse){
            if(intro!=null&&intro.isShowing())return;
            final AlertDialog[] shown=new AlertDialog[1];
            LinearLayout body=sheetContent(firstUse?T.mainRangeIntroTitle():T.mainRangeMoreTitle(),null,()->{if(shown[0]!=null)shown[0].dismiss();});
            body.setTag(firstUse?"range-learned-intro":"range-more-rides");
            LinearLayout message=row();message.setGravity(Gravity.TOP);message.setPadding(design.dp(16),design.dp(16),design.dp(16),design.dp(16));
            message.setBackground(design.shape(Ui.withAlpha(design.accent,design.dark?24:14),18,Ui.withAlpha(design.accent,50)));
            message.addView(design.icon("route",26,design.accent),new LinearLayout.LayoutParams(design.dp(26),design.dp(26)));
            TextView words=design.text(firstUse?T.mainRangeIntroBody():T.mainRangeMoreBody(),15,false);
            LinearLayout.LayoutParams wp=new LinearLayout.LayoutParams(0,-2,1);wp.leftMargin=design.dp(14);message.addView(words,wp);body.addView(message);
            TextView gotIt=design.button(T.mainRangeGotIt(),()->{if(shown[0]!=null)shown[0].dismiss();});gotIt.setTag("range-intro-done");
            LinearLayout.LayoutParams bp=new LinearLayout.LayoutParams(-1,-2);bp.topMargin=design.dp(16);body.addView(gotIt,bp);
            intro=showSheet(body);shown[0]=intro;if(firstUse)preferences.edit().putBoolean(RANGE_INTRO_SEEN,true).apply();
            intro.setOnDismissListener(d->intro=null);
        }
        void request(){
            if(pending||!current()||!dialog.isShowing())return;
            pending=true;result=null;requestedRevision=scooterService.learnedRangeRevision();int id=++requestId;refresh();
            java.util.function.Consumer<LearnedRangeEstimate.Result> done=next->{
                if(id!=requestId||!current()||!dialog.isShowing())return;
                result=next;pending=false;requestedRevision=scooterService.learnedRangeRevision();refresh();
            };
            scooterService.requestLearnedRangeEstimate(done);
        }
        void refresh(){
            if(!current()){dialog.dismiss();return;}
            if(!pending&&requestedRevision>=0&&requestedRevision!=scooterService.learnedRangeRevision()){request();return;}
            boolean learned=scooterService.usesLearnedRange();
            boolean ready=!pending&&result!=null&&result.status==LearnedRangeEstimate.Status.READY;
            for(int i=0;i<options.size();i++){
                boolean on=learned==(i==1);dots.get(i).set(on);names.get(i).setTypeface(on?design.semibold():design.regular());
                boolean unavailable=i==1&&!ready;
                names.get(i).setTextColor(unavailable?design.muted:design.text);
                dots.get(i).setAlpha(unavailable?.45f:1f);
                String state=on?T.commonSelected():T.mainRangeNotSelected();
                if(unavailable)state+=scooterService.simulating()?T.mainRangeStateSimulation():pending||result==null?T.mainRangeStateChecking():result.status==LearnedRangeEstimate.Status.INSUFFICIENT?T.mainRangeStateMore():T.mainRangeStateRetry();
                if(Build.VERSION.SDK_INT>=30)options.get(i).setStateDescription(state);
            }
            String message=scooterService.simulating()?T.mainRangeExitSimulation():pending?T.mainRangeChecking():result==null?"":result.status==LearnedRangeEstimate.Status.UNAVAILABLE?T.mainRangeReadFailed()
                    :learned&&result.status==LearnedRangeEstimate.Status.INSUFFICIENT?T.mainRangeUsingScooter()
                    :learned&&ready?learnedSummary():"";
            status.setText(message);progress.setVisibility(pending?View.VISIBLE:View.GONE);
            statusRow.setVisibility(!message.isEmpty()?View.VISIBLE:View.GONE);
        }
        /** "About 10 km at 50% · likely 8–12 km": the learned forecast at the last battery reading. */
        String learnedSummary(){
            TelemetryHistory.Reading soc=scooterService.displayReadings().get("battery_percent");
            Double percent=soc==null||soc.value==null?null:soc.number,km=result.remainingKm(percent);
            if(km==null)return "";
            Double low=result.likelyLowKm(percent),high=result.likelyHighKm(percent);
            return low==null||high==null?T.mainRangeSummary(wholeDistance(km,km),Fmt.integer(Math.round(percent))):T.mainRangeSummaryLikely(wholeDistance(km,km),Fmt.integer(Math.round(percent)),wholeDistance(low,high));
        }
        String wholeDistance(double lowKm,double highKm){
            String units=preferences.getString("units","mi");
            String km=span(lowKm,highKm,T.unitsKm()),mi=span(lowKm/1.609344,highKm/1.609344,T.unitsMi());
            return units.equals("km")?km:units.equals("dual")?T.fmtDual(mi,km):mi;
        }
        String span(double low,double high,String unit){
            long a=Math.round(low),b=Math.round(high);
            return a==b?T.fmtQuantity(Fmt.integer(a),unit):T.fmtRange(Fmt.integer(a),Fmt.integer(b),unit);
        }
    }

    /** Local per-scooter estimate preference: never sends a charger command or starts capture. */
    private void showChargerEstimateChoice(){
        if(scooterService==null||scooterService.profiles.active()==null||!scooterService.chargerChoosable())return;
        String profile=scooterService.profiles.active().id;
        final AlertDialog[] sheet=new AlertDialog[1];
        LinearLayout content=sheetContent(T.mainRowCharger(),
                T.mainChargerIntro(),
                ()->{if(sheet[0]!=null)sheet[0].dismiss();});
        SegmentedSelector selector=new SegmentedSelector(design,T.mainRowCharger(),new String[]{T.mainChargerAuto(),T.mainRowStock(),T.mainRowHighSpeed()},choice->{
            if(scooterService==null||scooterService.profiles.active()==null||!profile.equals(scooterService.profiles.active().id)){
                if(sheet[0]!=null)sheet[0].dismiss();return;
            }
            if(scooterService.setChargeCharger(choice==0?null:choice==1?ChargeSessionStore.Charger.STOCK:ChargeSessionStore.Charger.HIGH_SPEED)){
                if(sheet[0]!=null)sheet[0].dismiss();redraw();
            }else toast(T.mainChargerStopRecording());
        });
        selector.setTag("estimate-charger-selector");
        ChargeSessionStore.Charger selected=scooterService.chargeCharger();
        selector.select(selected==null?0:selected==ChargeSessionStore.Charger.STOCK?1:2,false);
        content.addView(selector,new LinearLayout.LayoutParams(-1,-2));
        TextView explanation=design.caption(T.mainChargerNote());
        explanation.setPadding(0,design.dp(12),0,design.dp(4));content.addView(explanation);
        controlDialog=showSheet(content);sheet[0]=controlDialog;
    }
    private void editFeature(ScooterCommands.Feature feature){
        if(feature.key.equals("range_algorithm")){showRangeSource();return;}
        if(feature.type==ScooterCommands.Type.TIME){showChargingTime();return;}
        // A slider on the UT5 MAX can be an explicit value list: another model's OEM table, or a non-US UT5 MAX's 3–5 km/h kick-start.
        FeatureVariant variant=scooterService==null?null:scooterService.ble.decision(feature.key).variant;
        if(feature.type!=ScooterCommands.Type.SLIDER||variant!=null&&variant.values.length>0){showChoice(feature);return;}
        if(scooterService==null||!scooterService.ble.ready()||scooterService.ble.pending()!=null)return;
        Integer current=scooterService.ble.featureValue(feature.key);if(current==null)return;
        final AlertDialog[] sheet=new AlertDialog[1];Runnable close=()->{if(sheet[0]!=null)sheet[0].dismiss();};
        LinearLayout body=sheetContent(shortLabel(feature),explanation(feature),close);
        TextView amount=design.text(featureLabel(feature,current),28,true);amount.setPadding(design.dp(2),design.dp(4),0,design.dp(10));body.addView(amount);
        SeekBar slider=new SeekBar(this);slider.setMax((feature.max-feature.min)/feature.step);slider.setProgress(Math.max(0,(current-feature.min)/feature.step));slider.setProgressTintList(ColorStateList.valueOf(design.accent));slider.setThumbTintList(ColorStateList.valueOf(design.accent));slider.setProgressBackgroundTintList(ColorStateList.valueOf(design.outline));slider.setContentDescription(shortLabel(feature));body.addView(slider,new LinearLayout.LayoutParams(-1,design.dp(48)));
        // Built from the numbers: the low end is a bare number where the high end names the unit (DisplayUnits.sliderEnds).
        String[] range=DisplayUnits.sliderEnds(feature,preferences.getString("units","mi"));String low=range[0],high=range[1];
        // The range ends sit under the slider instead of a sentence about them.
        LinearLayout ends=row();ends.setPadding(design.dp(4),0,design.dp(4),design.dp(6));ends.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        TextView lowText=design.caption(low);ends.addView(lowText,new LinearLayout.LayoutParams(0,-2,1));
        TextView highText=design.caption(high);highText.setGravity(Gravity.END);ends.addView(highText,new LinearLayout.LayoutParams(-2,-2));
        body.addView(ends,new LinearLayout.LayoutParams(-1,-2));
        final int[] selected={current},base={current};slider.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){public void onStartTrackingTouch(SeekBar s){}public void onProgressChanged(SeekBar s,int n,boolean user){if(user){selected[0]=feature.min+n*feature.step;amount.setText(featureLabel(feature,selected[0]));}}public void onStopTrackingTouch(SeekBar s){}});
        TextView error=design.caption("");error.setTextColor(design.danger);error.setPadding(design.dp(2),design.dp(4),0,design.dp(4));body.addView(error);
        LinearLayout actions=row();
        TextView cancel=design.secondaryButton(T.commonCancel(),close);
        final ApplyCheck[] check=new ApplyCheck[1];
        TextView apply=design.button(T.mainEditApply(),()->{
            Integer latest=scooterService.ble.featureValue(feature.key);
            if(!scooterService.ble.ready()||latest==null){error.setText(T.mainEditNotConnected());return;}
            if(!latest.equals(base[0])){
                // The scooter changed underneath: reload the slider to its readback and say so with a brief checkmark.
                base[0]=latest;selected[0]=latest;error.setText("");
                slider.setProgress(Math.max(0,(latest-feature.min)/feature.step));amount.setText(featureLabel(feature,latest));
                check[0].show();return;
            }
            int value=selected[0];
            confirmChange(feature,value,()->{if(scooterService.ble.set(feature.key,value)){if(sheet[0]!=null)sheet[0].dismiss();}else error.setText(scooterService.ble.displayMessage());redraw();});});
        check[0]=new ApplyCheck(apply,"Apply");
        LinearLayout.LayoutParams left=new LinearLayout.LayoutParams(0,-2,1);left.rightMargin=design.dp(5);actions.addView(cancel,left);
        LinearLayout.LayoutParams right=new LinearLayout.LayoutParams(0,-2,1);right.leftMargin=design.dp(5);actions.addView(apply,right);
        body.addView(actions);
        AlertDialog dialog=showSheet(body);sheet[0]=dialog;controlDialog=dialog;
    }
    /**
     * Apply button feedback: the label gives way to a checkmark that springs in, holds a few seconds, then the
     * label returns. Spoken as "Updated on scooter".
     */
    private final class ApplyCheck {
        private final TextView button;private final Msg label;private final ColorStateList colors;
        private float progress;private android.animation.ValueAnimator motion;
        private final Runnable hide=()->animateTo(0);
        private final android.graphics.drawable.Drawable mark=new android.graphics.drawable.Drawable(){
            @Override public void draw(Canvas canvas){
                if(progress<=0)return;android.graphics.Rect b=getBounds();
                float grow=progress<1?(float)(1+.18*Math.sin(Math.PI*progress))*progress:1;
                design.drawIcon(canvas,"check",colors.getColorForState(button.getDrawableState(),design.onAccent),b.exactCenterX(),b.exactCenterY(),design.dp(24)*grow);
            }
            @Override public void setAlpha(int alpha){}
            @Override public void setColorFilter(android.graphics.ColorFilter filter){}
            @Override public int getOpacity(){return android.graphics.PixelFormat.TRANSLUCENT;}
        };
        ApplyCheck(TextView button,String action){this.button=button;this.label=M.mainEditApply();this.colors=button.getTextColors();}
        void show(){
            button.removeCallbacks(hide);
            mark.setBounds(0,0,button.getWidth(),button.getHeight());button.getOverlay().remove(mark);button.getOverlay().add(mark);
            button.setContentDescription(T.mainEditUpdated());button.announceForAccessibility(T.mainEditUpdated());
            animateTo(1);button.postDelayed(hide,2600);
        }
        private void animateTo(float target){
            if(motion!=null){motion.cancel();motion=null;}
            if(!Ui.motionEnabled()||!button.isAttachedToWindow()){apply(target);finish(target);return;}
            motion=android.animation.ValueAnimator.ofFloat(progress,target);motion.setDuration(target>0?260:200);
            motion.setInterpolator(new android.view.animation.PathInterpolator(.2f,0,0,1));
            motion.addUpdateListener(a->apply((Float)a.getAnimatedValue()));
            motion.addListener(new android.animation.AnimatorListenerAdapter(){
                private boolean cancelled;
                @Override public void onAnimationCancel(android.animation.Animator a){cancelled=true;}
                @Override public void onAnimationEnd(android.animation.Animator a){if(!cancelled)finish(target);}
            });
            motion.start();
        }
        /** The label fades out as the mark grows in, and back. */
        private void apply(float value){progress=value;button.setTextColor(colors.withAlpha(Math.round(255*Math.max(0,1-value*1.6f))));button.invalidate();}
        private void finish(float target){
            if(target>0)return;
            button.getOverlay().remove(mark);button.setTextColor(colors);button.setText(label);button.setContentDescription(label);
        }
    }
    private ChoiceSheet choiceSheet;
    private void showChoice(ScooterCommands.Feature feature){
        if(scooterService==null||!scooterService.ble.ready()||scooterService.ble.pending()!=null)return;
        int[] choices=scooterService.ble.featureChoices(feature.key);if(choices.length==0){toast(quickRefusal(ChargeBarDrag.Gate.NO_CHOICES));return;}
        if(feature.key.equals("range_algorithm")) {
            int[] withFollow=new int[choices.length+1]; withFollow[0]=-1;
            System.arraycopy(choices,0,withFollow,1,choices.length); choices=withFollow;
        }
        choiceSheet=new ChoiceSheet(feature,choices);
    }
    /** Choice picker (ph/27). It stays open until the scooter confirms the new value by readback. */
    private final class ChoiceSheet {
        final ScooterCommands.Feature feature;final int[] choices;final AlertDialog dialog;
        final ArrayList<LinearLayout> options=new ArrayList<>();final ArrayList<Ui.RadioDot> dots=new ArrayList<>();final ArrayList<TextView> names=new ArrayList<>();
        final SegmentedSelector selector;
        final LinearLayout wait;final TextView status;
        Integer target;boolean sent;CharSequence failure;
        /** The chosen value the scooter hasn't confirmed: the waiting line after 1 s, a quicker answer shows nothing (PendingControl). */
        private final PendingControl waitLook=new PendingControl();
        ChoiceSheet(ScooterCommands.Feature feature,int[] choices){
            this.feature=feature;this.choices=choices;
            final AlertDialog[] self=new AlertDialog[1];
            LinearLayout content=sheetContent(shortLabel(feature),explanation(feature),()->{if(self[0]!=null)self[0].dismiss();});
            String[] labels=new String[choices.length];boolean compact=choices.length>=2&&choices.length<=5&&!feature.key.equals("range_algorithm");
            for(int i=0;i<choices.length;i++){labels[i]=featureLabel(feature,choices[i]);compact&=!textOver(labels[i],18,9.2,design.text(labels[i],15,false));}
            selector=compact?new SegmentedSelector(design,shortLabel(feature),labels,this::choose):null;
            // Another model's longer tables (five speeds, five sounds) wrap onto rows instead of scrolling past the edge.
            if(selector!=null&&oemVariant(feature.key)!=null)selector.setWrapChoices(true);
            if(selector!=null){selector.setTag("scooter-selector-"+feature.key);content.addView(selector,new LinearLayout.LayoutParams(-1,-2));}
            else{
            LinearLayout list=design.groupCard();
            for(int i=0;i<choices.length;i++){
                if(i>0)design.divider(list);
                final int index=i;
                LinearLayout option=row();option.setGravity(Gravity.CENTER_VERTICAL);option.setMinimumHeight(design.dp(54));option.setPadding(design.dp(4),design.dp(6),design.dp(2),design.dp(6));
                boolean auto=feature.key.equals("range_algorithm")&&choices[i]==-1;
                TextView label=design.text(auto?T.mainAutoRange():featureLabel(feature,choices[i]),15,false);option.addView(label,new LinearLayout.LayoutParams(0,-2,1));
                if(auto){
                    // The Auto chip marks the one choice that follows the riding mode by itself.
                    TextView chip=design.text(T.mainEditAuto(),11,true);chip.setTextColor(design.blue);chip.setPadding(design.dp(8),design.dp(2),design.dp(8),design.dp(3));
                    chip.setBackground(design.shape(Ui.withAlpha(design.blue,design.dark?40:28),100,0));chip.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
                    LinearLayout.LayoutParams chipSize=new LinearLayout.LayoutParams(-2,-2);chipSize.setMarginStart(design.dp(8));option.addView(chip,chipSize);
                }
                Ui.RadioDot dot=design.radioDot();LinearLayout.LayoutParams dotParams=new LinearLayout.LayoutParams(design.dp(22),design.dp(22));dotParams.leftMargin=design.dp(10);option.addView(dot,dotParams);
                option.setClickable(true);option.setFocusable(true);option.setBackground(rowRipple());option.setContentDescription(label.getText());
                option.setAccessibilityDelegate(new View.AccessibilityDelegate(){@Override public void onInitializeAccessibilityNodeInfo(View host,AccessibilityNodeInfo info){super.onInitializeAccessibilityNodeInfo(host,info);info.setClassName(android.widget.RadioButton.class.getName());info.setCheckable(true);info.setChecked(dot.checked);}});
                option.setOnClickListener(v->choose(index));
                list.addView(option);options.add(option);dots.add(dot);names.add(label);
            }
            content.addView(list);
            }
            wait=row();wait.setGravity(Gravity.CENTER_VERTICAL);wait.setPadding(design.dp(4),design.dp(4),0,design.dp(4));
            wait.addView(new Spinner(),new LinearLayout.LayoutParams(design.dp(14),design.dp(14)));
            TextView waiting=design.caption(T.mainSpeedConfirmingVisible());waiting.setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP,13*design.textScale);
            LinearLayout.LayoutParams wp=new LinearLayout.LayoutParams(-2,-2);wp.leftMargin=design.dp(10);wait.addView(waiting,wp);wait.setVisibility(View.GONE);content.addView(wait);
            status=design.caption("");status.setPadding(design.dp(4),design.dp(4),0,0);status.setVisibility(View.GONE);content.addView(status);
            dialog=showSheet(content);self[0]=dialog;controlDialog=dialog;
            dialog.setOnDismissListener(d->{if(choiceSheet==ChoiceSheet.this)choiceSheet=null;});
            refresh();
        }
        void choose(int index){
            if(selector!=null)restoreSelection(false);
            if(scooterService==null||sent)return;BleController ble=scooterService.ble;
            if(feature.key.equals("range_algorithm")) {
                if(choices[index]==-1) { scooterService.followRidingMode(true); dialog.dismiss(); return; }
                scooterService.followRidingMode(false);
            }
            Integer actual=ble.featureValue(feature.key);if(actual!=null&&actual==choices[index]){dialog.dismiss();return;}
            int choice=choices[index];
            confirmChange(feature,choice,()->{
                if(sent)return;failure=null;
                if(ble.set(feature.key,choice)){target=choice;sent=true;}else failure=ble.displayMessage();
                refresh();redraw();
            });
        }
        void refresh(){
            BleController ble=scooterService==null?null:scooterService.ble;boolean ready=ble!=null&&ble.ready();String pending=ble==null?null:ble.pending();
            Integer actual=ble==null?null:ble.featureValue(feature.key);
            boolean waiting=sent&&feature.key.equals(pending);
            if(sent&&!waiting){
                sent=false;
                if(target!=null&&target.equals(actual)){dialog.dismiss();return;}
                String feedback=ble==null?null:ble.commandResults().get(feature.key);
                failure=feedback==null||feedback.equals("Confirmed")||feedback.startsWith("Setting confirmed")||!feedback.startsWith("Rejected")?M.mainChipNotConfirmed():M.mainChipRejected();target=null;
            }
            Integer shown=waiting?target:feature.key.equals("range_algorithm") && scooterService != null && scooterService.followsRidingMode() ? Integer.valueOf(-1) : actual;boolean enabled=ready&&pending==null&&!sent;
            if(selector!=null){restoreSelection(true);boolean fresh=enabled&&actual!=null&&scooterService.featureFresh(feature.key);selector.setEnabled(fresh);selector.setAlpha(fresh?1f:.5f);}
            else for(int i=0;i<choices.length;i++){
                boolean on=shown!=null&&shown==choices[i];dots.get(i).set(on);dots.get(i).setEnabled(enabled);
                names.get(i).setTypeface(on?design.bold():design.regular());names.get(i).setTextColor(enabled||on?design.text:design.muted);
                options.get(i).setEnabled(enabled);if(Build.VERSION.SDK_INT>=30)options.get(i).setStateDescription(on?T.commonSelected():T.mainEditNotSelected());
            }
            String failure=this.failure==null?null:this.failure.toString();
            wait.setVisibility(pendingLook(waitLook,feature.key,waiting,ble==null?0:ble.pendingSinceMs(),wait)?View.VISIBLE:View.GONE);
            String message=failure!=null?failure:!ready&&!waiting?T.mainEditNotConnected():null;
            status.setText(message==null?"":message);status.setTextColor(failure!=null?design.danger:design.muted);status.setVisibility(message==null?View.GONE:View.VISIBLE);
        }
        private void restoreSelection(boolean animate){
            Integer actual=scooterService==null?null:scooterService.ble.featureValue(feature.key);int selected=-1;
            for(int i=0;i<choices.length;i++)if(actual!=null&&actual==choices[i])selected=i;
            selector.select(selected,animate);
        }
    }
    private void showChargingTime(){
        if(scooterService==null){toast(T.mainScheduleConnectYourScooter());return;}
        ChargeScheduleController.View charge=scooterService.chargeSchedule();
        if(charge.manualTimeBlockedReason!=null){toast(charge.manualTimeBlockedReason);return;}
        Calendar initial=Calendar.getInstance();if(charge.manualStartWallMs>0)initial.setTimeInMillis(charge.manualStartWallMs);
        final String profile=scooterService.profiles.active()==null?"":scooterService.profiles.active().id;
        // Other models retain their official whole-hour start-time domain.
        boolean wholeHours=scooterService.ble.decision("charge_start").layer!=ModelRegistry.Layer.UT5_MAX;
        if(wholeHours)initial.set(Calendar.MINUTE,0);
        TimePickerDialog picker=new TimePickerDialog(dialogContext(),(view,hour,picked)->{
            if(scooterService==null||scooterService.profiles.active()==null
                    ||!profile.equals(scooterService.profiles.active().id)){toast(T.mainScheduleScooterChanged());return;}
            long chosen=ChargeScheduleController.nextOccurrence(System.currentTimeMillis(),hour*60+(wholeHours?0:picked),TimeZone.getDefault());
            scooterService.setManualChargeStart(chosen,this::scheduleResult);redraw();
        },initial.get(Calendar.HOUR_OF_DAY),initial.get(Calendar.MINUTE),DisplayTime.is24Hour(this,preferences));
        picker.setTitle(wholeHours?T.mainEditNextStartHour():T.mainEditNextStart());controlDialog=picker;picker.show();
        styleDialogButton(picker.getButton(AlertDialog.BUTTON_POSITIVE),design.accent);
        styleDialogButton(picker.getButton(AlertDialog.BUTTON_NEGATIVE),design.muted);
    }
    /** The gutter follows the actual fold bounds within this content pane. */
    private final class TwoPane extends LinearLayout {
        final View first,second,gutter;
        TwoPane(View left,View right){super(MainActivity.this);setOrientation(HORIZONTAL);first=left;second=right;gutter=new View(MainActivity.this);addView(first,new LinearLayout.LayoutParams(0,-2,1));addView(gutter,new LinearLayout.LayoutParams(design.dp(20),1));addView(second,new LinearLayout.LayoutParams(0,-2,1));setBaselineAligned(false);}
        @Override protected void onAttachedToWindow(){super.onAttachedToWindow();post(this::requestLayout);}
        @Override protected void onMeasure(int width,int height){
            int size=View.MeasureSpec.getSize(width);int gap=design.dp(20);int firstWidth=(size-gap)/2;
            if(verticalHinge()){int relative=fold.hinge.left-Ui.layoutLeftInWindow(this);int hingeGap=Math.max(design.dp(20),fold.hinge.width()+design.dp(16));int proposed=relative-design.dp(8);if(proposed>=design.dp(220)&&size-proposed-hingeGap>=design.dp(220)){firstWidth=proposed;gap=hingeGap;}}
            LinearLayout.LayoutParams p=(LinearLayout.LayoutParams)first.getLayoutParams();p.width=Math.max(0,firstWidth);p.weight=0;LinearLayout.LayoutParams g=(LinearLayout.LayoutParams)gutter.getLayoutParams();g.width=gap;LinearLayout.LayoutParams s=(LinearLayout.LayoutParams)second.getLayoutParams();s.width=Math.max(0,size-firstWidth-gap);s.weight=0;super.onMeasure(width,height);
        }
    }
    @Override public void exportDashboardLayouts(){
        if(scooterService==null||scooterService.profiles.active()==null){toast(T.mainImportChooseScooter());return;}
        // Flush edits before creating a separate dashboard reader.
        if(screen instanceof DashboardScreen){screen.close();screen=null;rebuild();}
        // The model's Setting tiles, as Home builds them: a fallback for an unreadable dashboard exports what Home shows.
        try{ScooterProfiles.Profile active=scooterService.profiles.active();DashboardConfig config=new DashboardConfig(preferences,active.id,false,ModelTiles.settingTiles(active.savedDescriptor()));
            saveText("volt-dashboards.json","application/json",config.exportLayouts());
        }catch(Exception error){toast(T.mainImportExportFailed());}
    }
    @Override public void importDashboardLayouts(){
        if(scooterService==null||scooterService.profiles.active()==null){toast(T.mainImportChooseScooter());return;}
        Intent picker=new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*");
        picker.putExtra(Intent.EXTRA_MIME_TYPES,new String[]{"application/json","text/plain","application/octet-stream"});
        try{startActivityForResult(picker,IMPORT_LAYOUTS);}catch(Exception missing){toast(T.mainImportNoPicker());}
    }
    private void confirmDashboardImport(String text,DashboardConfig.LayoutTransfer info){
        if(destroyed||enteringMaintenance||scooterService==null||scooterService.profiles.active()==null)return;
        String profileId=scooterService.profiles.active().id;
        AlertDialog dialog=new AlertDialog.Builder(dialogContext()).setTitle(T.mainImportReplaceTitle())
                .setMessage(T.mainImportReplaceBody(scooterService.profiles.active().shownName()))
                .setNegativeButton(T.commonCancel(),null).setPositiveButton(T.mainImportImportLayouts(),(d,n)->{
                    if(destroyed||enteringMaintenance||DataMaintenance.active())return;
                    if(scooterService==null||scooterService.profiles.active()==null||!profileId.equals(scooterService.profiles.active().id)){toast(T.mainImportScooterChanged());return;}
                    if(screen!=null){screen.close();screen=null;}
                    boolean restored=new DashboardConfig(preferences,profileId).importLayouts(text);
                    rebuild();toast(restored?T.mainImportImported():T.mainImportNotImported());
                }).create();controlDialog=dialog;dialog.show();styleDialog(dialog,AlertDialog.BUTTON_POSITIVE);
    }
    @Override public void dataBackup(Boolean restore,String preselect){
        if(enteringMaintenance||destroyed)return;
        if(restore==null){
            LinearLayout box=new LinearLayout(dialogContext());box.setOrientation(LinearLayout.VERTICAL);box.setPadding(design.dp(22),design.dp(18),design.dp(22),design.dp(4));
            TextView summary=design.caption(preselect!=null&&preselect.equals("rides")
                    ?T.mainImportRidesSummary()
                    :T.mainImportAllSummary());
            summary.setPadding(0,0,0,design.dp(12));box.addView(summary);
            TextView backUp=design.button(T.mainImportBackUp(),null),restoreButton=design.secondaryButton(T.mainImportRestore(),null);
            backUp.setTag("data-backup-create");restoreButton.setTag("data-backup-restore");box.addView(backUp);box.addView(restoreButton);
            AlertDialog dialog=new AlertDialog.Builder(dialogContext()).setTitle(preselect!=null&&preselect.equals("rides")?T.mainImportRidesTitle():T.mainImportAllTitle()).setView(box).setNegativeButton(T.commonCancel(),null).create();
            backUp.setOnClickListener(v->{dialog.dismiss();dataBackup(false,preselect);});restoreButton.setOnClickListener(v->{dialog.dismiss();dataBackup(true,preselect);});
            controlDialog=dialog;dialog.show();styleDialog(dialog,AlertDialog.BUTTON_NEGATIVE);return;
        }
        AlertDialog dialog=new AlertDialog.Builder(dialogContext()).setTitle(restore?T.mainImportRestoreTitle():T.mainImportBackUpTitle())
                .setMessage(restore?T.mainImportRestoreBody():T.mainImportPauseBody())
                .setNegativeButton(T.commonCancel(),null).setPositiveButton(T.mainConfirmContinue(),(d,n)->beginBackup(restore,preselect)).create();
        controlDialog=dialog;dialog.show();styleDialog(dialog,AlertDialog.BUTTON_POSITIVE);
    }
    private void beginBackup(boolean restore,String preselect){
        if(enteringMaintenance||destroyed)return;
        if(binding&&!bound){toast(T.mainImportStillOpening());return;}
        if(!preparingExports.isEmpty()||documents.contains("path")||applyingOwnerImport||pendingOwnerFile().exists()||new File(getFilesDir(),"pending-owner-import.tmp").exists()){
            toast(M.mainImportFinishFirst());return;
        }
        if(!StoreBuild.PLAY){ShizukuCaptureClient capture=ShizukuCaptureClient.get(this);
        if(capture.busy||capture.pendingCleanup()){toast(T.mainImportFinishShizuku());return;}}
        if(scooterService==null)scooterService=ScooterService.currentForMaintenance();
        String unavailable=scooterService==null?null:scooterService.dataMaintenanceUnavailable();
        if(unavailable!=null){toast(unavailable);return;}
        enteringMaintenance=true;resumed=false;connectionHaptics.cancel();pendingConnect=pendingScan=pendingFind=false;
        closeQuickMenu();if(scanDialog!=null)scanDialog.dismiss();if(controlDialog!=null)controlDialog.dismiss();
        if(screen!=null){screen.close();screen=null;}closeHomePane();onboarding=null;
        preferences.unregisterOnSharedPreferenceChangeListener(settingsChanged);
        handler.removeCallbacksAndMessages(null);fold.stop();
        if(scooterService!=null)scooterService.unlisten(serviceChanged);
        TextView wait=design.text(T.mainImportPreparing(),20,true);wait.setGravity(Gravity.CENTER);wait.setBackgroundColor(design.bg);setContentView(wait);
        java.util.function.Consumer<String> prepared=error->{
            if(!DataMaintenance.active())DataMaintenance.enter();
            Intent transfer=new Intent(this,BackupActivity.class).putExtra("restore",restore);
            if(preselect!=null)transfer.putExtra("preselect",preselect);
            if(error!=null)transfer.putExtra("preparation_error",error);
            DataMaintenance.preparedTransfer(transfer);
            startActivity(transfer);stopService(new Intent(this,ScooterService.class));finish();
        };
        if(scooterService==null){DataMaintenance.enter();prepared.accept(null);}
        else scooterService.prepareDataMaintenance(prepared);
    }
    @Override public void importOwner(){
        if(pendingOwnerFile().exists()){maybeApplyOwnerImport();if(pendingOwnerFile().exists())toast(T.mainImportOwnerWaiting());return;}
        Intent intent=new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*");intent.putExtra(Intent.EXTRA_MIME_TYPES,new String[]{"application/json","text/plain","application/octet-stream"});startActivityForResult(intent,IMPORT_OWNER);
    }
    @Override public void saveText(String name,String mime,String content){prepareSave(name,mime,null,content==null?"":content,"",null);}
    @Override public void saveFile(String name,String mime,File content){saveFile(name,mime,content,null);}
    /** copied runs once the pending copy of content is written or failed (on the copy thread), or now when the save is refused. */
    @Override public void saveFile(String name,String mime,File content,Runnable copied){if(content==null||!content.isFile()){toast(T.mainImportExportMissing());if(copied!=null)copied.run();return;}prepareSave(name,mime,content,null,"",copied);}
    /** Like saveText; the report's tries count as reported only once the file is written (a refused, cancelled or failed save leaves them unreported). */
    @Override public void saveReport(CompatibilityReport report){prepareSave("volt-compat-report.json","application/json",null,report.json(),android.text.TextUtils.join(",",report.included()),null);}
    private void prepareSave(String name,String mime,File source,String text,String reportTests,Runnable copied){
        if(documents.contains("path")){toast(T.mainImportFinishSave());if(copied!=null)copied.run();return;}
        File staging=new File(getFilesDir(),"pending-export-"+System.currentTimeMillis());preparingExports.add(staging.getAbsolutePath());documents.edit().putString("path",staging.getAbsolutePath()).putString("name",name).putString("mime",mime).putString("report_tests",reportTests).putBoolean("ready",false).putBoolean("picker",false).commit();
        new Thread(()->{try(OutputStream out=new FileOutputStream(staging)){if(source==null)out.write(text.getBytes(StandardCharsets.UTF_8));else try(InputStream in=new FileInputStream(source)){copy(in,out);}documents.edit().putBoolean("ready",true).commit();handler.post(this::maybeLaunchSave);}catch(Exception e){staging.delete();documents.edit().clear().commit();handler.post(()->toast(T.mainImportPrepareFailed()));}finally{preparingExports.remove(staging.getAbsolutePath());if(copied!=null)copied.run();}},"Volt-export").start();
    }
    private void maybeLaunchSave(){
        if(!resumed||destroyed||!documents.getBoolean("ready",false)||documents.getBoolean("picker",false))return;
        Intent intent=new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType(documents.getString("mime","application/octet-stream"));intent.putExtra(Intent.EXTRA_TITLE,documents.getString("name","navee-export"));documents.edit().putBoolean("picker",true).commit();
        try{startActivityForResult(intent,SAVE_DOCUMENT);}catch(Exception e){documents.edit().putBoolean("picker",false).apply();toast(T.mainImportNoPicker());}
    }
    @Override protected void onActivityResult(int request,int result,Intent data){
        super.onActivityResult(request,result,data);
        if(!StoreBuild.PLAY&&request==ShizukuSetupActivity.REQUEST){
            if(result==ShizukuSetupActivity.RESULT_IMPORT_BACKUP&&onboarding!=null){onboarding.showImport();return;}
            OwnerIdentityParser.Result owner=ShizukuCaptureClient.get(this).takeApproved();
            if(result==RESULT_OK&&owner!=null){try{
                if(pendingOwnerFile().exists())throw new IllegalStateException();
                JSONObject setup=new JSONObject();setup.put("owner_identity",owner.identity);setup.put("role",owner.role);setup.put("name",IMPORTED_NAME);
                stageOwnerImport(setup.toString(),KeyRoute.SHIZUKU);
                if(onboarding!=null)onboarding.onOwnerImportStaged();
                maybeApplyOwnerImport();
            }catch(Exception ignored){toast(T.mainImportRetrySetup());}}
            return;
        }
        if(request==ENABLE_BLUETOOTH){if(result==RESULT_OK){if(pendingScan){resumePendingScan();}else if(pendingConnect){pendingConnect=false;connect();}}else pendingConnect=pendingScan=pendingFind=false;return;}
        if(request==SAVE_DOCUMENT){File staging=new File(documents.getString("path",new File(getFilesDir(),"missing-export").getAbsolutePath()));String reportTests=documents.getString("report_tests","");if(result!=RESULT_OK||data==null||data.getData()==null){staging.delete();documents.edit().clear().apply();return;}Uri destination=data.getData();new Thread(()->{try(InputStream in=new FileInputStream(staging);OutputStream out=getContentResolver().openOutputStream(destination,"wt")){if(out==null)throw new java.io.IOException();copy(in,out);handler.post(()->{toast(T.mainImportSaved());if(!reportTests.isEmpty()&&scooterService!=null)scooterService.ble.markReported(java.util.Arrays.asList(reportTests.split(",")));});}catch(Exception e){handler.post(()->toast(T.mainImportSaveFailed()));}finally{staging.delete();documents.edit().clear().commit();}},"Volt-save").start();return;}
        if(request==IMPORT_LAYOUTS&&result==RESULT_OK&&data!=null&&data.getData()!=null){
            Uri uri=data.getData();
            new Thread(()->{try(InputStream in=getContentResolver().openInputStream(uri)){
                if(in==null)throw new java.io.IOException();
                String text=readLimited(in); DashboardConfig.LayoutTransfer info=DashboardConfig.inspectLayouts(text);
                handler.post(()->confirmDashboardImport(text,info));
            }catch(Exception error){handler.post(()->toast(T.mainImportNotLayout()));}},"Volt-layout-import").start();
            return;
        }
        if(request==IMPORT_OWNER&&result==RESULT_OK&&data!=null&&data.getData()!=null){Uri uri=data.getData();pickedOwnerUri=null;try(InputStream in=getContentResolver().openInputStream(uri)){if(in==null)throw new java.io.IOException();stageOwnerImport(readLimited(in));pickedOwnerUri=uri;maybeApplyOwnerImport();}catch(Exception e){pickedOwnerUri=null;
            if(onboarding==null&&e instanceof IllegalArgumentException){toast(SetupException.shown((IllegalArgumentException)e));return;}
            // First-run setup shows its own inline "Not an owner file."; elsewhere the parser's reason is a toast.
            if(onboarding==null)toast(e instanceof IllegalArgumentException?e.getMessage():T.mainImportSetupUnreadable());else onboarding.onOwnerImported(false);}}
    }
    /** A picked owner file, staged with its route: a helper's capture file takes the helper route setup is on (KeyRoute.ofFile). */
    private void stageOwnerImport(String text)throws Exception{stageOwnerImport(text,KeyRoute.ofFile(onboarding==null?null:onboarding.fileRouteHelper(),text));}
    /** Only the normalized owner setup is staged, never raw Bluetooth capture logs; with it, how the key came (KeyRoute). */
    private void stageOwnerImport(String text,String route)throws Exception{
        OwnerIdentityParser.Result parsed=OwnerIdentityParser.parse(text);String name=IMPORTED_NAME,mac="",serial="";
        try{JSONObject json=new JSONObject(text);name=json.optString("name",name);mac=json.optString("scooter_address","");serial=json.optString("scooter_serial","");}catch(Exception ignored){}
        name=name.trim();if(name.isEmpty())name=IMPORTED_NAME;if(name.length()>80)name=name.substring(0,80);
        if(!mac.matches("(?i)([0-9a-f]{2}:){5}[0-9a-f]{2}"))mac="";else mac=mac.toUpperCase(Locale.ROOT);if(!serial.matches("[A-Za-z][A-Za-z0-9]{16}"))serial="";
        JSONObject normalized=new JSONObject();normalized.put("format","navee-private-pending-owner-v1");normalized.put("import_id",UUID.randomUUID().toString());normalized.put("owner_identity",parsed.identity);normalized.put("role",parsed.role);normalized.put("name",name);normalized.put("scooter_address",mac);normalized.put("scooter_serial",serial);normalized.put("key_route",KeyRoute.known(route));
        writePendingOwnerImport(normalized);importWaitNotified=false;
    }
    private void writePendingOwnerImport(JSONObject normalized)throws java.io.IOException{
        File temporary=new File(getFilesDir(),"pending-owner-import.tmp");try(FileOutputStream out=new FileOutputStream(temporary)){out.write(normalized.toString().getBytes(StandardCharsets.UTF_8));out.getFD().sync();}
        if(!temporary.renameTo(pendingOwnerFile())){temporary.delete();throw new java.io.IOException("Could not stage owner setup");}
    }
    /** The document the rider picked for the last owner import, so its Downloads copy can be removed. */
    private Uri pickedOwnerUri;
    /** True while the owner-setup document picked during this session can still be offered for deletion. */
    public boolean hasPickedOwnerFile(){return downloadsDocument(pickedOwnerUri);}
    /** Only a Downloads (or on-device Download folder) document is called a "Downloads copy". */
    private static boolean downloadsDocument(Uri uri){
        if(uri==null)return false;String authority=uri.getAuthority();
        if("com.android.providers.downloads.documents".equals(authority))return true;
        if(!"com.android.externalstorage.documents".equals(authority))return false;
        try{String id=android.provider.DocumentsContract.getDocumentId(uri);int colon=id.indexOf(':');String path=colon<0?id:id.substring(colon+1);
            return path.equals("Download")||path.startsWith("Download/");}catch(RuntimeException invalid){return false;}
    }
    /** Deletes the picked owner-setup document; false when nothing was picked or the provider cannot delete it. */
    public boolean deletePickedOwnerFile(){
        Uri uri=pickedOwnerUri;if(!downloadsDocument(uri))return false;
        try{if(!android.provider.DocumentsContract.deleteDocument(getContentResolver(),uri))return false;pickedOwnerUri=null;return true;}
        catch(Exception unsupported){return false;}
    }
    /** Name given to an imported profile whose setup file carries none. */
    static final String IMPORTED_NAME="Imported scooter";
    private File pendingOwnerFile(){return new File(getFilesDir(),"pending-owner-import.json");}
    private void maybeApplyOwnerImport(){
        File pending=pendingOwnerFile();if(destroyed||!resumed||applyingOwnerImport||!pending.isFile())return;
        if(scooterService==null){if(hasBluetoothPermission())ensureService();return;}
        String unavailable=scooterService.scooterChangeUnavailable();
        if(unavailable!=null){if(!importWaitNotified){toast(unavailable);importWaitNotified=true;}return;}
        // A held list (ScooterProfiles.held) takes no new or changed scooter: the import waits with its staged key file,
        // and no link is ended, until the unreadable data is set aside. Said once per wait.
        if(scooterService.profiles.held()){if(!importWaitNotified){toast(T.moreScootersUnreadableFirst());importWaitNotified=true;}return;}
        applyingOwnerImport=true;
        try(InputStream in=new FileInputStream(pending)){
            String text=readLimited(in);OwnerIdentityParser.Result parsed=OwnerIdentityParser.parse(text);JSONObject json=new JSONObject(text);String importId=json.getString("import_id");
            if(!"navee-private-pending-owner-v1".equals(json.optString("format")))throw new SetupException(M.mainImportPickAgain());
            String newProfileId=ScooterProfiles.ownerImportProfileId(importId),targetId=json.optString("target_profile_id","");
            boolean applied=importId.equals(preferences.getString("owner_import_applied",""));
            String name=json.optString("name",IMPORTED_NAME),mac=json.optString("scooter_address",""),serial=json.optString("scooter_serial",""),route=KeyRoute.known(json.optString("key_route",""));
            // NAVEE's owner identity belongs to the account, not the physical scooter. An earlier
            // unconnected scooter with the same identity must not absorb a fresh Add a scooter flow.
            ScooterProfiles.Profile match=null;
            for(ScooterProfiles.Profile profile:scooterService.profiles.all()){
                if(profile.id.equals(targetId.isEmpty()?newProfileId:targetId)){match=profile;break;}
            }
            if(match!=null&&!ownerImportCompatible(match,parsed,mac,serial))throw new SetupException(M.mainImportNoLongerMatches());
            if(match==null&&!targetId.isEmpty()&&!targetId.equals(newProfileId))throw new SetupException(M.mainImportRemoved());
            if(match==null&&targetId.isEmpty()){
                for(ScooterProfiles.Profile profile:scooterService.profiles.all()){
                    if(!ownerImportCompatible(profile,parsed,mac,serial))continue;
                    if((!serial.isEmpty()&&serial.equals(profile.serial))||(!mac.isEmpty()&&mac.equalsIgnoreCase(profile.mac))){match=profile;break;}
                }
                if(match==null&&onboarding!=null){
                    ScooterProfiles.Profile earlier=onboarding.ownerImportProfile();
                    if(ownerImportCompatible(earlier,parsed,mac,serial))match=earlier;
                }
            }
            if(applied&&match==null)throw new SetupException(M.mainImportUnavailable());
            if(applied&&onboarding==null){pending.delete();return;}
            // At the profile limit a new profile couldn't be saved: the import waits with its staged key file, and says why once.
            if(!scooterService.profiles.roomFor(match==null?1:0)){if(!importWaitNotified){toast(T.mainImportTooManyScooters());importWaitNotified=true;}return;}
            // Bind an existing target in the private recovery file before changing it. Newly
            // created targets use the request's deterministic ID from their very first save.
            String selectedId=match==null?newProfileId:match.id;
            if(!selectedId.equals(targetId)){json.put("target_profile_id",selectedId);writePendingOwnerImport(json);}
            // A picker return can trigger automatic reconnect. Cancel that session before
            // selecting a profile, after checking recording and pending-command state.
            scooterService.ble.disconnect();
            // Volt's own fallback stays a default name, so a later model name can replace it.
            if(match==null)match=scooterService.profiles.createForOwnerImport(importId,name,parsed.identity,parsed.role,route);
            else{scooterService.profiles.select(match.id);scooterService.ble.scooterSwitched();}
            // The same key arriving again keeps the route it first came by; one saved with none takes this one.
            if(match.keyRoute.isEmpty())match.keyRoute=KeyRoute.saved(route);
            if(match.id.equals(newProfileId)&&(match.name.trim().isEmpty()||IMPORTED_NAME.equals(match.name.trim())))match.nameDefault=true;
            if(!mac.isEmpty())match.mac=mac;if(!serial.isEmpty())match.serial=serial;scooterService.profiles.update(match);
            // The staged key file goes only once the profile is really saved (2.0.8): a save refused or not on disk waits and retries.
            if(!scooterService.profiles.saveNow())throw new java.io.IOException();
            // Commit the existing profile snapshot before deleting its recovery staging file.
            SharedPreferences profilePrefs=getSharedPreferences("profiles",MODE_PRIVATE);String savedProfiles=profilePrefs.getString("items","[]");if(!profilePrefs.edit().putString("items",savedProfiles).commit())throw new java.io.IOException();
            if(!preferences.edit().putString("owner_import_applied",importId).commit())throw new java.io.IOException();
            // During first-run setup the flow connects at its own step, after Nearby devices.
            if(onboarding!=null){onboarding.onOwnerImported(true);pending.delete();importWaitNotified=false;return;}
            pending.delete();importWaitNotified=false;
            showPage(HubPages.HOME);scrollPositions.put(HubPages.HOME,0);scrollPage=PAGE_HOME;if(scroll!=null)scroll.scrollTo(0,0);rebuild();toast(M.mainImportImportedOwner());scooterService.ble.connectLast();if(match.mac.isEmpty())showScanner(false);
        // A held list (ScooterProfiles.held) takes no new scooter: the import waits, its staged key file kept, until the
        // unreadable data is set aside.
        }catch(ScooterProfiles.Held held){if(!importWaitNotified){toast(T.moreScootersUnreadableFirst());importWaitNotified=true;}
        // A permanent refusal (the scooter removed, no longer matching, unavailable) ends the import as before 2.0.8.
        }catch(IllegalArgumentException e){pending.delete();if(onboarding==null)toast(SetupException.shown(e));else onboarding.onOwnerImported(false);}
        catch(Exception e){if(!importWaitNotified){toast(T.mainImportPaused());importWaitNotified=true;}}
        finally{applyingOwnerImport=false;}
    }
    /** Missing hardware identifiers are not matches, but known contradictions forbid reuse. */
    private static boolean ownerImportCompatible(ScooterProfiles.Profile profile,OwnerIdentityParser.Result parsed,String mac,String serial){
        return profile!=null&&profile.identity.equalsIgnoreCase(parsed.identity)&&profile.role==parsed.role
                &&(serial.isEmpty()||profile.serial.isEmpty()||serial.equals(profile.serial))
                &&(mac.isEmpty()||profile.mac.isEmpty()||mac.equalsIgnoreCase(profile.mac));
    }
    private static String readLimited(InputStream in)throws java.io.IOException{ByteArrayOutputStream buffer=new ByteArrayOutputStream();byte[] chunk=new byte[8192];int count;while((count=in.read(chunk))!=-1){if(buffer.size()+count>1048576)throw new SetupException(M.mainImportTooBig());buffer.write(chunk,0,count);}return new String(buffer.toByteArray(),StandardCharsets.UTF_8);}
    private static void copy(InputStream in,OutputStream out)throws java.io.IOException{byte[] buffer=new byte[65536];int count;while((count=in.read(buffer))!=-1)out.write(buffer,0,count);}
}
