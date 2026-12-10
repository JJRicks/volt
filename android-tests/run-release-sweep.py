#!/usr/bin/env python3
"""Every emulator validation a release needs, on one disposable emulator; never accepts a phone serial.

Build the app and android-tests/build.sh with the same key first, start a read-only AVD yourself,
then pass its explicit emulator serial, SDK adb, both APKs and an evidence directory. Existing
emulator app data is deliberately replaced. Before anything runs, every <instrumentation> in
android-tests/AndroidManifest.xml must be covered by a step below or EXCLUDED with a reason, so a
new validation can't be left out of a release by accident. The guard works per class, not per
mode: when a validation or runner gains a mode with checks of its own, add a step for it here, or
list it in SUBSUMED with the mode whose run already includes it. --only reruns named steps;
--list prints them. Each direct step's on-device files (screenshots) are copied to its evidence
directory before the app is removed. A loaded emulator's System UI, launcher or keyboard can stall
long enough for an "isn't responding" dialog, which takes window focus and covers screenshots in
every later check; system error dialogs stay hidden while steps run and any left over are closed
before each step (a stalled Volt is still killed, so its step fails). A step also waits for a freshly
booted emulator to finish starting its services (see await_settled). The Play Store is disabled and
left that way: on a read-only emulator it updates preinstalled apps, the keyboard among them, for many
minutes after every boot, replacing their processes mid-step, and re-enabling it between --only steps
made the launcher reload into the next step. Heads-up notifications (Play services posts several after
boot) are off while steps run: one slid over a Battery cell's border in a screencap.
Every step starts with Android's animator duration scale explicitly at 1, and at the end a value the
sweep found is put back; a setting it found unset stays at an explicit 1, Android's default. Several
validations turn animations down and restore them only in their own finally block, which a killed
process skips. Deleting the setting is no restore either: Android keeps its in-memory scale when the
setting is deleted, so a validation that found it unset, set 0 and then deleted it left animations off;
with an explicit 1 in place, such a validation puts back 1 instead.

Localization (l10n/README.md). Every step but the locale-* ones runs Volt in English: the emulator's system language must be
en-US, and each fresh install clears any per-app language (API 33+). --census gathers the text census
that every screenshot helper writes (android-tests/TextCensus.java) into <out>/census/<step>/, for
tools/l10n/census_diff.py, with census/sweep.json naming the app and test APKs (SHA-256). Run the same
steps twice for the base APK and once for the head APK, each into a new --out and all with the head's
test APK, then compare with census_diff.py --base A/census --base A2/census HEAD/census: the two base
runs show which records change from run to run (volatile, reported but not compared). A screenshot
without a census, and a step with no census at all, are reported, since G7 then covers nothing there. --pseudo-app adds the pseudo-locale APK (VOLT_PSEUDO_LOCALES=1 build.sh,
build/pseudo/volt-pseudo.apk), whose classes.dex must equal --app's, for the locale-* steps
(LocaleValidation under en-XA and ar-XB); without --pseudo-app they are skipped. Each language with status
beta or stable in l10n/lang/*.tsv (English, the source, aside) also gets locale-<tag>-<size> steps at every
size on the normal --app APK (LocaleValidation under that language, with its rtl field), and
locale-<tag>-scooter-<size> steps (-e walk scooter: Home's shortcuts and Setting tiles on the simulator, the
Maintenance row and page with seeded reminders, riding mode's recording, reconnecting, not connected and
Ride saved pills, all of which the page walk never reaches without a scooter or a ride; en-XA gets them
too, as locale-en-XA-scooter-<size>). All locale-* steps
report only: their findings never fail the sweep. They never join the census, so run them as their own
sweep (own --out, no --census) rather than in a G7 run.

The closing summary counts the two kinds apart: gating steps passed and failed (only those set the exit code),
then report-only steps ran, did not finish and skipped, none of which is a pass. summary.json gives each step a
status (passed, failed, reported, did-not-finish, skipped); only gating steps have the passed field. Every
record also names what the run tested and when it began: app_sha256 and runner_sha256 (the APKs' SHA-256), with
app_version_name, app_version_code, app_cert_sha256 and runner_cert_sha256 when the SDK's aapt2 and apksigner
(build-tools beside --adb, else ANDROID_HOME or ANDROID_SDK_ROOT) can read them, pseudo_app_sha256 when --pseudo-app
is given, and sweep_started (Unix seconds). Those are the SHA-256 of the run's own copies, <out>/apks/app.apk,
runner.apk and pseudo.apk, taken as the sweep starts (the pseudo copy's classes.dex is checked against the app copy's);
every step installs (and runner steps are given) only those copies, so a rebuild into --app's, --runner's or
--pseudo-app's path mid-sweep changes nothing.

Split sweeps. --merge --out DIR RUN_DIR... reads the summary.json (and the <step>.txt outputs) of several runs of
this script and gives each step of this checkout's --list one final verdict. Runs are read oldest first by
sweep_started; per step, the latest verdict from a run that ran the step wins (a rerun's pass replaces an earlier
failure, and a later failure an earlier pass); skipped counts only where no run ran the step. Every try is listed,
a step with no verdict in any run is named, and the closing lines are the ones a single run prints, so they can be
copied the same way; DIR gets the merged summary.json (each record with its run and tries; status no-verdict
where none) and merge.txt, a copy of what was printed. It refuses (exit 2) when the runs used different app or
runner APKs, or when a run's summary.json is missing or predates app_sha256 and runner_sha256. It names the
pseudo-locale APK (pseudo_app_sha256) of the runs that ran a pseudo-locale step, and notes rather than refuses more
than one, or such a run without one: those steps report only, each run checked its pseudo-locale APK's classes.dex
against the same app, and each merged record keeps its own run's pseudo_app_sha256. Exit 1: a gating step failed;
3: a step has no verdict (neither a pass nor a fail).

Sizes. PHONE is the Fold5 cover (344x882 dp, dark, 1x text). WIDE is its open panel (725x604 dp, light) at
1x text, so the wide layout (side rail, two columns) stays checked. WIDE_LARGE is the same panel at 1.4x
Text size: Volt picks the wide layout from the width over the text scale (WideLayout, 650 dp), so 725 dp
at 1.4x (518) is the phone layout (bottom bar, one column) there. Each my-scooters step asserts its layout
(-e layout): phone at 344 and 725-large, wide at 725. The validations that
take a text scale run at all three sizes; the size-only ones at PHONE and WIDE.
"""
import argparse
import hashlib
import json
import os
import shutil
from pathlib import Path
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ElementTree

HERE = Path(__file__).resolve().parent
PKG = 'com.jjricks.volt'
ALL = ('BLUETOOTH_SCAN', 'BLUETOOTH_CONNECT', 'POST_NOTIFICATIONS', 'ACCESS_FINE_LOCATION', 'ACCESS_COARSE_LOCATION')
NEARBY = ALL[:3]
PHONE, WIDE = ('344x882', 'dark', '1'), ('725x604', 'light', '1')
# The open panel at large text: the phone layout on a wide window (WideLayout's rule, see above).
WIDE_LARGE = ('725x604', 'light', '1.4')
SIZES = (PHONE, WIDE, WIDE_LARGE)
LAYOUT = {PHONE: 'phone', WIDE: 'wide', WIDE_LARGE: 'phone'}


def size_name(size_case):
    """Step-name suffix: the width, plus -large for WIDE_LARGE (charge-schedule-725-large)."""
    return size_case[0].split('x')[0] + ('-large' if size_case is WIDE_LARGE else '')

# Registered but deliberately not run here, with the reason; everything else must have a step.
EXCLUDED = {'ParkedValidation': 'physical parked-scooter checks that send real lock, PIN and clock commands; run only under an explicit physical test plan',
            'RideAutoExportValidation': 'drives the system folder and save pickers and deletes Download/VoltRides and Download/ride-* in shared storage; run it with run-ride-auto-export.py on a disposable emulator'}
# Modes not run on their own because a step's mode already runs every check they make.
SUBSUMED = {'ResponsiveDashboardValidation battery, capacity and fold': 'all (in the default responsive matrix)',
            'DeveloperSettingsValidation preferences': 'all (developer-settings steps)',
            'run-backup-scenario --inspect': 'its default prepare run, which ends with inspect',
            'AutoStartValidation cadence and location': 'auto-start (the full pass)',
            'ShortcutPickerValidation look': 'the shortcut-picker steps, which take the same pictures and check them (look runs on any build, for before/after pictures)'}
ANDROID = '{http://schemas.android.com/apk/res/android}'
STATUS_LABEL = {'passed': 'PASS', 'failed': 'FAIL', 'reported': 'REPORT', 'did-not-finish': 'REPORT (did not finish)', 'skipped': 'SKIPPED'}


def runner(name, script, covers, *extra):
    return dict(name=name, kind='runner', script=script, covers=covers, extra=list(extra))


# Validations that extend ValidationPart: no <instrumentation> element of their own (Android 16 refuses more than 100 in the
# runner's manifest); PartsValidation runs each, named with -e part. tests/validation-manifest-test.py checks this list
# against the sources.
PARTS = ('ChargeTimeSizeValidation', 'ChargeTimeSteadyValidation', 'ChargingWordingValidation', 'MaintenanceSpecsValidation',
         'ModelHomeValidation', 'ModelPhotosValidation', 'OwnerModelValidation', 'ReportShortcutsValidation',
         'RidingBatteryGaugeValidation', 'RidingChipRowValidation', 'RidingFromZeroValidation', 'RidingRangeLearningValidation', 'RidingRangeStartValidation',
         'ScooterOffValidation', 'UnlockGuideValidation', 'WidgetsEditValidation', 'ControlsTouchupsValidation',
         'SecurityHoldValidation', 'BackupSaveCheckValidation', 'EuModelsNoteValidation', 'FastRideRecordingValidation',
         'RidingVolumeKeysValidation', 'LockHonestyValidation')


def inst(name, cls, *extra, grant=ALL, size=None, hidden_api=False, pseudo=False, report_only=False):
    """pseudo: install --pseudo-app instead of --app. pseudo or report_only: report the result without failing the sweep.
    A class in PARTS runs as PartsValidation -e part <class>, its other arguments unchanged."""
    package, short = cls.rsplit('.', 1)
    covers = [short]
    if short in PARTS and package + '.' == T:
        cls, extra, covers = T + 'PartsValidation', ('-e', 'part', short) + extra, [short, 'PartsValidation']
    return dict(name=name, kind='inst', cls=cls, covers=covers, extra=list(extra), grant=grant, size=size, hidden_api=hidden_api,
                pseudo=pseudo, report_only=pseudo or report_only)


def shipped_languages():
    """(tag, rtl) for each language with status beta or stable in l10n/lang/*.tsv, the source language aside."""
    found = []
    for path in sorted((HERE.parent / 'l10n' / 'lang').glob('*.tsv')):
        fields = dict(line.split('\t', 1) for line in path.read_text(encoding='utf-8').splitlines()
                      if '\t' in line and not line.startswith('#'))
        if fields.get('status') in ('beta', 'stable') and fields.get('folder') != 'values':
            found.append((fields['tag'], fields.get('rtl') == 'true'))
    return found


T = PKG + '.tests.'
STEPS = [
    runner('backups', 'run-backups.py', ['AppDataBackupValidation', 'AppDataMaintenanceValidation', 'BackupInventoryValidation',
                                         'BackupUiValidation', 'DashboardTransferValidation', 'FullBackupJourneyValidation',
                                         'BackupSaveCheckValidation', 'PartsValidation']),
    runner('backup-scenario', 'run-backup-scenario.py', ['BackupScenarioValidation']),
    runner('backup-render', 'run-backup-scenario.py', [], '--render'),
    runner('backup-render-damaged', 'run-backup-scenario.py', [], '--render', '--render-mode', 'render-damaged'),
    runner('backup-render-scooters', 'run-backup-scenario.py', [], '--render', '--render-mode', 'render-scooters'),
    # The Restore screen mid-wait (2.0.9's progress bar): 344 and 360 dp phones and the unfolded Fold (790x820 dp), at
    # default and largest text, dark and light.
    runner('backup-render-progress', 'run-backup-scenario.py', [], '--render', '--render-mode', 'render-progress',
           '--case', '344x882:dark:1', '--case', '344x882:light:1', '--case', '344x882:dark:2', '--case', '344x882:light:2',
           '--case', '360x800:dark:1', '--case', '360x800:light:2',
           '--case', '790x820:dark:1', '--case', '790x820:light:1', '--case', '790x820:dark:2', '--case', '790x820:light:2'),
    runner('guided', 'run-guided-tests.py', ['GuidedTestValidation']),
    runner('guided-queue', 'run-guided-tests.py', [], '--mode', 'queue'),
    runner('compat-gating', 'run-compat-gating.py', ['CompatibilityGatingValidation']),
    runner('compat-controls', 'run-compat-gating.py', ['CompatControlsValidation'], '--mode', 'controls'),
    runner('compat-ut5-screens', 'run-compat-gating.py', ['Ut5SimulationScreens'], '--mode', 'ut5-screens'),
    runner('compat-import-name', 'run-compat-gating.py', [], '--mode', 'import-name'),
    runner('compat-owner-profiles', 'run-compat-gating.py', [], '--mode', 'owner-profiles'),
    runner('charge-capture', 'run-charge-capture.py', ['ChargeCaptureValidation']),
    runner('charge-estimates', 'run-charge-capture.py', ['ChargeEstimateValidation'], '--suite', 'estimates'),
    # ChargeEvidenceValidation's phases across a process end (a test cut off; a scooter selected offline) and an update
    # (a start armed before it). Here the update is this build standing in for main's (run-charge-evidence.py --previous-app for the real one).
    runner('charge-evidence-phases', 'run-charge-evidence.py', []),
    runner('battery-widgets', 'run-battery-widgets.py', ['BatteryWidgetValidation']),
    runner('learned-range', 'run-learned-range.py', ['LearnedRangeValidation']),
    runner('ride-auto-stop', 'run-ride-auto-stop.py', ['RideAutoStopValidation']),
    runner('ride-backups', 'run-ride-backups.py', ['RideBackupValidation']),
    runner('rides', 'run-rides.py', ['RidesAnalysisValidation']),
    # Seeds many rides, then times a cold launch and two Rides opens (#234, #240: "Volt launches instantly"). --release
    # fails when the best of two cold starts per case misses a generous budget (run-rides-timing.py RELEASE_BUDGETS;
    # every run must report every gated time, and the service start command stands in for connection start):
    # a regression costs seconds, load noise tenths. The plan's tight budgets are still reported, not gated.
    runner('rides-timing', 'run-rides-timing.py', ['RidesTimingValidation'], '--release'),
    runner('live-stats', 'run-live-stats.py', ['LiveStatsValidation']),
    runner('responsive', 'run-responsive.py', ['ResponsiveDashboardValidation']),
    # The default matrix leaves out the modes whose checks run nowhere else.
    runner('responsive-modes', 'run-responsive.py', [], *[arg for mode in ('chart', 'followup', 'gauge', 'quick', 'motion')
                                                          for size in ('344x882', '725x604') for arg in ('--case', f'{size}:1.0:{mode}')]),
    # Reading tiles' spanning last tile and the 2 + 1 wrap of three readings (owner, Nov 15 2026): the unfolded Fold
    # (normal and large text) and phones at 344, 360 and 412 dp.
    runner('responsive-tiles', 'run-responsive.py', [], *[arg for case in ('790x820:1.0', '790x820:1.3', '344x882:1.0', '360x800:1.0', '412x915:1.0')
                                                          for arg in ('--case', f'{case}:tiles')]),
    runner('motion-polish', 'run-motion-polish.py', ['MotionPolishValidation']),
    runner('haptics', 'run-haptics.py', ['QuickHapticsValidation', 'ConnectionHapticsValidation']),
]
for case in SIZES:
    (size, theme, text), w = case, size_name(case)
    STEPS += [inst(f'charge-schedule-{w}', T + 'ChargeScheduleValidation', '-e', 'theme', theme, '-e', 'text_scale', text, size=size),
              inst(f'charge-alerts-{w}', T + 'ChargeAlertValidation', '-e', 'theme', theme, '-e', 'text_scale', text, size=size),
              inst(f'my-scooters-{w}', T + 'MyScootersValidation', '-e', 'theme', theme, '-e', 'text_scale', text,
                   '-e', 'layout', LAYOUT[case], size=size),
              # Setup's Make a new owner key route: keys kept or deleted, refusal, done note.
              inst(f'new-owner-key-{w}', T + 'NewOwnerKeyValidation', '-e', 'theme', theme, '-e', 'text_scale', text,
                   '-e', 'label', w, size=size)]
    if case is PHONE:
        # The account number line at 344 dp with 1.4x Volt text and a large system font (#959 review): the digits on one
        # line, never broken, with Hide and Copy moved below them.
        STEPS += [inst('my-scooters-344-large', T + 'MyScootersValidation', '-e', 'theme', theme, '-e', 'text_scale', '1.4',
                       '-e', 'font_scale', '1.3', '-e', 'layout', 'phone', '-e', 'account_below', 'true', size=size)]
    # The Record charges automatically switch beside the recording controls, off and on.
    STEPS += [inst(f'charge-auto-record-page-{w}', PKG + '.ChargeAutoRecordValidation', '-e', 'mode', 'page', '-e', 'theme', theme,
                   '-e', 'text_scale', text, size=size, hidden_api=True)]
    if case is not WIDE_LARGE:
        # Setup's typed key: a key a scooter may hold (its reply lost) stays when the rider corrects it (#823 r1 F02).
        STEPS += [inst(f'typed-key-offer-{w}', T + 'TypedKeyOfferValidation', '-e', 'theme', theme, '-e', 'text_scale', text,
                       '-e', 'label', w, size=size)]
        STEPS += [inst(f'developer-settings-{w}', T + 'DeveloperSettingsValidation', '-e', 'theme', theme, size=size),
                  inst(f'dashboard-offline-lock-{w}', T + 'DashboardValidation', '-e', 'mode', 'offline-lock', '-e', 'theme', theme, size=size)]
# Setup's questions and Best ways for you (2.0.8, docket item 7): rankings, the account number route, and the owner's
# renders at the narrow and common phone widths and the unfolded Fold, in both themes.
for size, w in (('344x882', '344'), ('412x915', '412'), ('790x820', 'fold')):
    for theme in ('dark', 'light'):
        STEPS += [inst(f'setup-questions-{w}-{theme}', T + 'SetupQuestionsValidation', '-e', 'theme', theme, '-e', 'label', w, size=size)]
STEPS += [
    inst('dashboard', T + 'DashboardValidation'),
    inst('dashboard-layout-slots', T + 'DashboardValidation', '-e', 'mode', 'layout-slots'),
    inst('dashboard-home-widgets', T + 'DashboardValidation', '-e', 'mode', 'home-widgets'),
    inst('dashboard-slots', T + 'DashboardSlotsValidation'),
    inst('capacity-widget', T + 'CapacityWidgetValidation'),
    # Widgets Home in edit mode: the controls leave each card's first words readable (README #613); and the Reading
    # tiles fit their card again when a value grows after layout (#514 review, F02), at 1.3x text.
    inst('widgets-edit-412', T + 'WidgetsEditValidation', '-e', 'mode', 'edit', '-e', 'size_label', '412', '-e', 'theme', 'dark', size='412x915'),
    inst('widgets-edit-412-light', T + 'WidgetsEditValidation', '-e', 'mode', 'edit', '-e', 'size_label', '412', '-e', 'theme', 'light', size='412x915'),
    inst('widgets-edit-344', T + 'WidgetsEditValidation', '-e', 'mode', 'edit', '-e', 'size_label', '344', '-e', 'theme', 'dark', size='344x882'),
    inst('widgets-edit-fold', T + 'WidgetsEditValidation', '-e', 'mode', 'edit', '-e', 'size_label', 'fold', '-e', 'theme', 'dark', size='790x820'),
    inst('widgets-fallback-412', T + 'WidgetsEditValidation', '-e', 'mode', 'fallback', '-e', 'size_label', '412', '-e', 'theme', 'dark', size='412x915'),
    inst('widgets-tiles-412-large', T + 'WidgetsEditValidation', '-e', 'mode', 'tiles', '-e', 'size_label', '412', '-e', 'text_scale', '1.3', size='412x915'),
    inst('widgets-tiles-fold-large', T + 'WidgetsEditValidation', '-e', 'mode', 'tiles', '-e', 'size_label', 'fold', '-e', 'text_scale', '1.3', '-e', 'theme', 'light', size='790x820'),
    inst('charge-schedule-wire', PKG + '.ChargeScheduleWireValidation', hidden_api=True),
    # Report diagnostics' charge evidence on a fake link through Report an issue, and Preview on a worst-case file at the narrow size.
    inst('charge-evidence', PKG + '.ChargeEvidenceValidation', size='344x882', hidden_api=True),
    inst('charge-live-unplug', PKG + '.ChargeLiveUnplugValidation', hidden_api=True),
    inst('charge-live-unplug-notifications-off', PKG + '.ChargeLiveUnplugValidation', '-e', 'mode', 'notifications-off', grant=('BLUETOOTH_SCAN', 'BLUETOOTH_CONNECT'), hidden_api=True),
    # 2.0.6: the ride recording's notice as a Live Update (chip, no reposts, a swipe away keeps it away) and the live
    # card's chip choice, through the real service; Android 16 (API 36) emulators only.
    inst('live-updates', PKG + '.LiveUpdatesValidation', hidden_api=True),
    # Record charges automatically: turns the emulator's Bluetooth on for its run (a recording ends at once with it off) and off again.
    inst('charge-auto-record', PKG + '.ChargeAutoRecordValidation', hidden_api=True),
    # A charge recording (by hand or automatic) shows the live card as a charge without one does, Live Update or not (owner, Nov 20 2026).
    inst('charge-live-recording', PKG + '.ChargeAutoRecordValidation', '-e', 'only', 'livecard', hidden_api=True),
    # Recording rules (owner, Nov 24 2026): a plug-in ends the ride and the automatic charge recording and live card follow,
    # a flickering charger starts no ride, and a ride under 20 s or 0.01 mi is not kept.
    inst('charge-auto-record-ride-rules', PKG + '.ChargeAutoRecordValidation', '-e', 'only', 'riderules', hidden_api=True),
    # The same out of sight with Stay connected in background off: the plug-in ends the ride and the link stays for the charge recording.
    inst('charge-auto-record-ride-rules-away', PKG + '.ChargeAutoRecordValidation', '-e', 'only', 'riderulesaway', hidden_api=True),
    # Storage full when the plug-in ends a ride: one try and one toast, no loop; the rider's Stop saves it.
    inst('charge-auto-record-ride-rules-full', PKG + '.ChargeAutoRecordValidation', '-e', 'only', 'riderulesfull', hidden_api=True),
    # A short ride's message with Undo (owner, Nov 24 2026): on screen the bar, Undo restores the ride byte for byte; out of
    # sight one silent notice, the newer replacing the older, whose action restores it. At 344 dp, 412 dp and the Fold.
    inst('short-ride-undo', PKG + '.ChargeAutoRecordValidation', '-e', 'only', 'undoshort', '-e', 'size_label', '344', '-e', 'theme', 'dark', size='344x882', hidden_api=True),
    inst('short-ride-undo-412-large', PKG + '.ChargeAutoRecordValidation', '-e', 'only', 'undoshort', '-e', 'size_label', '412', '-e', 'theme', 'light', '-e', 'text_scale', '1.3', size='412x915', hidden_api=True),
    inst('short-ride-undo-fold-large', PKG + '.ChargeAutoRecordValidation', '-e', 'only', 'undoshort', '-e', 'size_label', 'fold', '-e', 'theme', 'dark', '-e', 'text_scale', '1.3', size='790x820', hidden_api=True),
    # Idle efficiency: the connection notice posts only on a change, the keep-screen-on flag only on a change, the simulator's service stops out of sight.
    inst('idle-efficiency', PKG + '.IdleEfficiencyValidation', hidden_api=True),
    inst('first-connection', T + 'FirstConnectionValidation', hidden_api=True),
    inst('charge-alerts-notifications-off', T + 'ChargeAlertValidation', '-e', 'mode', 'notifications-off', grant=('BLUETOOTH_SCAN', 'BLUETOOTH_CONNECT')),
    # The charging view's one time tile; its restart mode needs the same install, so it runs by hand after this one.
    inst('charge-time-tile', T + 'ChargeTimeTileValidation', size=PHONE[0]),
    inst('charge-time-tile-layout-344', T + 'ChargeTimeTileValidation', '-e', 'mode', 'layout', '-e', 'size_label', '344', size=PHONE[0]),
    inst('charge-time-tile-layout-725', T + 'ChargeTimeTileValidation', '-e', 'mode', 'layout', '-e', 'size_label', '725', size=WIDE[0]),
    # The same tile on Clean Home's charging view (the owner's request, 19 Nov 2026), the simulator charging first.
    inst('charge-time-tile-clean', T + 'ChargeTimeTileValidation', '-e', 'home', 'clean', size=PHONE[0]),
    # Clean's matrix relaunches through a simulated plug-in each time: two languages a step, to finish inside a step's time.
    inst('charge-time-tile-layout-clean-344', T + 'ChargeTimeTileValidation', '-e', 'home', 'clean', '-e', 'mode', 'layout', '-e', 'size_label', '344', '-e', 'locales', 'en,de', size=PHONE[0]),
    inst('charge-time-tile-layout-clean-344-pt', T + 'ChargeTimeTileValidation', '-e', 'home', 'clean', '-e', 'mode', 'layout', '-e', 'size_label', '344', '-e', 'locales', 'pt-PT,pt-BR', size=PHONE[0]),
    inst('charge-time-tile-layout-clean-725', T + 'ChargeTimeTileValidation', '-e', 'home', 'clean', '-e', 'mode', 'layout', '-e', 'size_label', '725', '-e', 'locales', 'en,de', size=WIDE[0]),
    inst('charge-time-tile-layout-clean-725-pt', T + 'ChargeTimeTileValidation', '-e', 'home', 'clean', '-e', 'mode', 'layout', '-e', 'size_label', '725', '-e', 'locales', 'pt-PT,pt-BR', size=WIDE[0]),
    # The time's value at Charging power's size (owner, Nov 15 2026): phones at 412, 360 and 344 dp and the Fold unfolded.
    inst('charge-time-sizes-412', T + 'ChargeTimeSizeValidation', '-e', 'size_label', '412', size='412x915'),
    inst('charge-time-sizes-360', T + 'ChargeTimeSizeValidation', '-e', 'size_label', '360', size='360x800'),
    inst('charge-time-sizes-344', T + 'ChargeTimeSizeValidation', '-e', 'size_label', '344', size=PHONE[0]),
    # Home's change between parked and charging, frame by frame (Clean one pane and Widgets at 344; Clean's scooter pane of two at 725).
    inst('charge-transition-344', T + 'ChargeTransitionValidation', '-e', 'size_label', '344', size=PHONE[0]),
    inst('charge-transition-725', T + 'ChargeTransitionValidation', '-e', 'size_label', '725', size=WIDE[0]),
    inst('charge-time-sizes-fold', T + 'ChargeTimeSizeValidation', '-e', 'size_label', 'fold', size='790x820'),
    # The charging pill's states (charging, the limit, slowed hot, cold and plain, back): phones at 412 and 344 dp, the
    # Fold unfolded, and Clean at 344 dp with the largest Text size, where a slowed pill keeps its short rung.
    inst('charging-pill-412', T + 'ChargingPillValidation', '-e', 'size_label', '412', size='412x915'),
    inst('charging-pill-344', T + 'ChargingPillValidation', '-e', 'size_label', '344', size=PHONE[0]),
    inst('charging-pill-fold', T + 'ChargingPillValidation', '-e', 'size_label', 'fold', size='790x820'),
    # A scooter switched off but still answering (2.0.5 item 5): Home's Scooter off, the refusals, the charge limit still
    # usable and Connected again, through the detector's validation-only hook (the simulator never pushes); Clean and
    # Widgets, dark and light, at a phone's size, the narrowest phone and the Fold unfolded.
    inst('scooter-off-412', T + 'ScooterOffValidation', '-e', 'size_label', '412', size='412x915'),
    inst('scooter-off-344', T + 'ScooterOffValidation', '-e', 'size_label', '344', size=PHONE[0]),
    inst('scooter-off-fold', T + 'ScooterOffValidation', '-e', 'size_label', 'fold', size='790x820'),
    # 2.0.8's controls touch-ups (no limited banner on an identified model, Power tinted only when signed, a labelled
    # sentinel on Home's tiles, the unlocked switch's words): phone and the unfolded Fold, dark and light. 344 dp too, for
    # the sentinel's short form on a one-row card of four tiles (#965 F05).
    *[inst(f'controls-touchups-{label}-{theme}', T + 'ControlsTouchupsValidation', '-e', 'size_label', label, '-e', 'theme', theme, size=size)
      for label, size in (('344', PHONE[0]), ('412', '412x915'), ('fold', '790x820')) for theme in ('dark', 'light')],
    # The scooter pages' "Limited features on EU models" note (owner, Dec 8 2026): shown for an ES GT3 Max, none for a US one,
    # its × remembered per saved scooter through a reconnect, another scooter still shown; its words whole beside the × at
    # 344 dp (1x and 1.3x system font), a phone and the unfolded Fold, dark and light.
    *[inst(f'eu-models-note-{label}-{theme}', T + 'EuModelsNoteValidation', '-e', 'size_label', label, '-e', 'theme', theme, size=size)
      for label, size in (('344', PHONE[0]), ('412', '412x915'), ('fold', '790x820')) for theme in ('dark', 'light')],
    inst('eu-models-note-344-large', T + 'EuModelsNoteValidation', '-e', 'size_label', '344', '-e', 'theme', 'light', '-e', 'font_scale', '1.3', size=PHONE[0]),
    # Riding mode and the phone's volume buttons (2.0.9; owner, Dec 9 2026): Normal changes the volume, a 2 s hold brings the
    # one-time question (kept through a rebuild, waiting while moving, the buttons still working meanwhile), Ignore saves
    # Ignored and puts back the volume from before the first held press, Ignored keeps holds and presses from the volume and
    # its panel with music playing, the volume slider's −, +, drag and TalkBack steps, Not now. Then renders and room checks
    # at each window, dark and light, default and largest (2x) system font: the slider alone, beside or above brightness
    # (tracks lined up, brightness's sun read as Brightness) in Focus, Halo and Trace, brightness alone with its sun, the
    # question and the tune menu's choice. 344 and 360 dp phones, the Fold folded (411x900), a 600 dp window (riding mode's
    # wide rule, where the two sliders still stack: council round 1 of #1047, F03) and the Fold unfolded (790x820).
    *[inst(f'riding-volume-keys-{label}', T + 'RidingVolumeKeysValidation', '-e', 'size_label', label, size=size)
      for label, size in (('344', PHONE[0]), ('360', '360x800'), ('fold-folded', '411x900'), ('600', '600x900'), ('fold-open', '790x820'))],
    inst('charging-pill-344-large', T + 'ChargingPillValidation', '-e', 'size_label', '344', '-e', 'text', '1.8', '-e', 'styles', 'clean', '-e', 'unit', 'c', size=PHONE[0]),
    # "Estimating time left" first (ChargeEstimateHold, owner Nov 23 2026): the held and shown time on the tile, the live card
    # and Charge done by, Widgets and Clean, dark and light, on a phone and the unfolded Fold.
    inst('charge-estimating-first-412', T + 'ChargeEstimatingFirstValidation', '-e', 'size_label', '412', size='412x915'),
    inst('charge-estimating-first-fold', T + 'ChargeEstimatingFirstValidation', '-e', 'size_label', 'fold', size='790x820'),
    # The held time's words hold still through a page change (owner, Nov 24 2026: "Estimating time" flashed as Settings
    # opened): a refresh keeps the rung drawn, the page change's snapshot and frames; Widgets and Clean, dark and light. At
    # 457 dp wide Clean's tile draws "Estimating" where the long words' first line, "Estimating time", fits: the owner's flash.
    inst('charge-time-steady-412', T + 'ChargeTimeSteadyValidation', '-e', 'size_label', '412', size='412x915'),
    inst('charge-time-steady-457', T + 'ChargeTimeSteadyValidation', '-e', 'size_label', '457', size='457x915'),
    inst('charge-time-steady-fold', T + 'ChargeTimeSteadyValidation', '-e', 'size_label', 'fold', size='790x820'),
    # Clean Home's Just back basemap switch (owner, Nov 19 2026): off by default, the shared explanation, on, saved across a
    # relaunch, off, both themes, a provider that can't be reached, and a ride ending in the switch's corner; at a phone's
    # sizes and the Fold's folded and unfolded screens. With a network the "on" pictures show tiles.
    inst('just-back-basemap-344', PKG + '.JustBackBasemapValidation', '-e', 'size_label', '344', size=PHONE[0]),
    inst('just-back-basemap-412', PKG + '.JustBackBasemapValidation', '-e', 'size_label', '412', size='412x915'),
    inst('just-back-basemap-fold-folded', PKG + '.JustBackBasemapValidation', '-e', 'size_label', 'fold-folded', size='411x900'),
    inst('just-back-basemap-fold', PKG + '.JustBackBasemapValidation', '-e', 'size_label', 'fold', size='790x820'),
    # Clean Home's recording moment, the Ride clock (Ollie, Nov 24 2026): a seeded recording on the simulator with the
    # mock-up's readings (the mock-up's 390x844 dp phone, a 412 dp phone dark and light, 344 dp at 1x and 1.3x text, 280
    # dp at 1.4x, the wide two panes in both units); the Lock bar stays put, the time is the Ride row's, the ribbon shows
    # where RecordingFit gives it room, the button whole and tapped, the link lost, stopped straight to Just back, no speed
    # yet. The range steps: without the simulator, the Range cell is the parked card's figure under both range sources,
    # in miles, in both units at 1x, and in both units at 1.4x on the narrowest phone (the first unit, the row's fallback).
    inst('recording-moment-390', PKG + '.RecordingMomentValidation', '-e', 'size_label', '390', size='390x844'),
    inst('recording-moment-412', PKG + '.RecordingMomentValidation', '-e', 'size_label', '412', size='412x915'),
    inst('recording-moment-412-light', PKG + '.RecordingMomentValidation', '-e', 'size_label', '412-light', '-e', 'theme', 'light', size='412x915'),
    inst('recording-moment-344', PKG + '.RecordingMomentValidation', '-e', 'size_label', '344', size=PHONE[0]),
    inst('recording-moment-344-large', PKG + '.RecordingMomentValidation', '-e', 'size_label', '344-large', '-e', 'text_scale', '1.3', size=PHONE[0]),
    inst('recording-moment-280-large', PKG + '.RecordingMomentValidation', '-e', 'size_label', '280-large', '-e', 'text_scale', '1.4', size='280x640'),
    inst('recording-moment-725', PKG + '.RecordingMomentValidation', '-e', 'size_label', '725', '-e', 'theme', 'light', '-e', 'units', 'dual', size=WIDE[0]),
    # The largest system font (2x, -e font_scale) in a window short enough that the top area stops at its 208 dp floor (as
    # the largest display size leaves it): the readings row gives way so the Open riding mode button stays whole inside the
    # area (#650 F03), dark and light. 412 dp wide, so the button's words fit whole at 2x.
    inst('recording-moment-412-short-largest', PKG + '.RecordingMomentValidation', '-e', 'size_label', '412-short-largest', '-e', 'font_scale', '2',
         size='412x620'),
    inst('recording-moment-412-short-largest-light', PKG + '.RecordingMomentValidation', '-e', 'size_label', '412-short-largest-light',
         '-e', 'theme', 'light', '-e', 'font_scale', '2', size='412x620'),
    # The head row's warnings (scooter off, link lost, saving paused) whole by the narrow-label ladder in Italian, the
    # longest shipped words for them beside "Recording", at 1.3x text on the 344 dp phone and a 412 dp phone.
    inst('recording-moment-problem-344-it-large', PKG + '.RecordingMomentValidation', '-e', 'size_label', 'problem-344-it-large', '-e', 'mode', 'problem',
         '-e', 'language', 'it', '-e', 'text_scale', '1.3', size=PHONE[0]),
    inst('recording-moment-problem-412-it-large', PKG + '.RecordingMomentValidation', '-e', 'size_label', 'problem-412-it-large', '-e', 'mode', 'problem',
         '-e', 'language', 'it', '-e', 'text_scale', '1.3', '-e', 'theme', 'light', size='412x915'),
    inst('recording-moment-range-412', PKG + '.RecordingMomentValidation', '-e', 'size_label', 'range-412', '-e', 'mode', 'range', size='412x915'),
    inst('recording-moment-range-344-dual', PKG + '.RecordingMomentValidation', '-e', 'size_label', 'range-344-dual', '-e', 'mode', 'range',
         '-e', 'units', 'dual', size=PHONE[0]),
    inst('recording-moment-range-280-dual-large', PKG + '.RecordingMomentValidation', '-e', 'size_label', 'range-280-dual-large', '-e', 'mode', 'range',
         '-e', 'units', 'dual', '-e', 'text_scale', '1.4', size='280x640'),
    # The online maps' shared dark/light style (MapStyle): ride maps and Just back together, theme changes, a fold change, Map settings.
    inst('map-style-344', PKG + '.MapStyleValidation', '-e', 'size_label', '344', size=PHONE[0]),
    inst('map-style-412', PKG + '.MapStyleValidation', '-e', 'size_label', '412', size='412x915'),
    inst('map-style-fold', PKG + '.MapStyleValidation', '-e', 'size_label', 'fold', size='790x820'),
    # Map settings' Map storage rows (N5): the size line, the limit (a lower one trims at once) and Clear.
    inst('map-storage-344', PKG + '.MapStorageValidation', '-e', 'theme', 'dark', '-e', 'size_label', '344', size=PHONE[0]),
    inst('map-storage-344-large', PKG + '.MapStorageValidation', '-e', 'theme', 'light', '-e', 'text_scale', '1.4', '-e', 'size_label', '344-large', size=PHONE[0]),
    inst('map-storage-fold', PKG + '.MapStorageValidation', '-e', 'theme', 'light', '-e', 'size_label', 'fold', size='790x820'),
    # Folding and unfolding keep the owner's place (2.0.5): the validation switches the size itself (wm size 2074x2153, the
    # Fold unfolded, and 1080x2400, at density 420) at each depth: Rides' details, expanded map and chart, a charge
    # recording and its chart, Battery & charging's sheet, a Settings page, Search and riding mode. Both Home styles: the
    # wide Clean Home hosts pages beside the scooter pane; the wide Widgets layout shows All rides in two panes.
    inst('fold-keeps-place-clean', PKG + '.FoldPlaceValidation', '-e', 'home', 'clean', '-e', 'theme', 'dark'),
    inst('fold-keeps-place-widgets', PKG + '.FoldPlaceValidation', '-e', 'home', 'widgets', '-e', 'theme', 'light'),
    # Riding totals on the Ride page (2.0.7): Today, 3 days, This week and This month over the saved rides, at the phone's size
    # and the unfolded Fold (the validation sets wm size and density itself), dark and light, the largest Text size and both
    # units; the ride being recorded left out; Today emptied at midnight with the page open and after a return to the app.
    inst('ride-totals', PKG + '.RideTotalsValidation'),
    # Every model's photo framed like the UT5 MAX's (owner, Nov 17 2026): the whole set side by side, and Home (Widgets and Clean)
    # as the UT5 MAX, GT3 Max, GT5 Max and N65i, at 412 dp in light and dark and on the Fold unfolded.
    inst('model-photos-412-light', T + 'ModelPhotosValidation', '-e', 'theme', 'light', '-e', 'size_label', '412', size='412x915'),
    inst('model-photos-412-dark', T + 'ModelPhotosValidation', '-e', 'theme', 'dark', '-e', 'size_label', '412', size='412x915'),
    inst('model-photos-fold', T + 'ModelPhotosValidation', '-e', 'theme', 'light', '-e', 'size_label', 'fold', size='790x820'),
    # Security's Unlock without phone guide and its handlebar drawing (owner, Nov 17 2026): light, dark and large text
    # at 412 dp, at 344 dp and on the unfolded Fold.
    # Scooter › Security's one-tap PIN switch with a change waiting for Volt's own read (#964 review): the switch stays
    # tappable and a second tap cancels; a timed-out read is said; a late answer never settles a retry; "already on/off".
    inst('security-held-412', T + 'SecurityHoldValidation', '-e', 'size_label', '412', size='412x915', hidden_api=True),
    inst('security-held-412-light', T + 'SecurityHoldValidation', '-e', 'size_label', '412', '-e', 'theme', 'light', size='412x915', hidden_api=True),
    inst('security-held-fold', T + 'SecurityHoldValidation', '-e', 'size_label', 'fold', size='790x820', hidden_api=True),
    inst('unlock-guide-412', T + 'UnlockGuideValidation', '-e', 'size_label', '412', size='412x915'),
    inst('unlock-guide-344', T + 'UnlockGuideValidation', '-e', 'size_label', '344', size='344x882'),
    inst('unlock-guide-fold', T + 'UnlockGuideValidation', '-e', 'size_label', 'fold', size='790x820'),
    # Battery & charging's Charge history & recordings row and its invite to record charges (owner, Nov 17 2026): the row and
    # the bar graph open the page; the banner's sheet, its actions, and the X's lasting answer. 412 dp both themes, the Fold open.
    inst('charge-invite-412', T + 'ChargeInviteValidation', '-e', 'size_label', '412', '-e', 'theme', 'light', size='412x915'),
    inst('charge-invite-412-dark', T + 'ChargeInviteValidation', '-e', 'size_label', '412', '-e', 'theme', 'dark', size='412x915'),
    inst('charge-invite-344', T + 'ChargeInviteValidation', '-e', 'size_label', '344', '-e', 'theme', 'dark', size=PHONE[0]),
    inst('charge-invite-fold', T + 'ChargeInviteValidation', '-e', 'size_label', 'fold', '-e', 'theme', 'light', size='790x820'),
    # 2.0.5 charging wording: a model with no charge limit at all (GT3 Max) names its time the plain time to full, a UT5 MAX
    # whose limit isn't read yet keeps "if uncapped" (README #613), in English and German at 1.3x, both themes, phone and
    # the Fold open; Clean on the simulator's GT3 Max. Battery & charging's range line keeps "38 km" together (#452), also
    # at its trigger (344 dp, 1.4x). Email to Volt's chooser closed with Back leaves the invite unanswered (#537, F03).
    inst('charge-time-tile-wording-412', T + 'ChargeTimeTileValidation', '-e', 'mode', 'wording', '-e', 'size_label', '412', '-e', 'text_scale', '1.3', size='412x915'),
    inst('charge-time-tile-wording-fold', T + 'ChargeTimeTileValidation', '-e', 'mode', 'wording', '-e', 'size_label', 'fold', '-e', 'text_scale', '1.3', size='790x820'),
    inst('charge-time-tile-wording-clean-412', T + 'ChargeTimeTileValidation', '-e', 'mode', 'wording', '-e', 'home', 'clean', '-e', 'size_label', '412', '-e', 'text_scale', '1.3', size='412x915'),
    inst('charging-range-line-412', T + 'ChargingWordingValidation', '-e', 'mode', 'range', '-e', 'size_label', '412', '-e', 'text_scale', '1.3', size='412x915'),
    inst('charging-range-line-fold', T + 'ChargingWordingValidation', '-e', 'mode', 'range', '-e', 'size_label', 'fold', '-e', 'text_scale', '1.3', size='790x820'),
    inst('charging-range-line-344-large', T + 'ChargingWordingValidation', '-e', 'mode', 'range', '-e', 'size_label', '344', '-e', 'text_scale', '1.4', '-e', 'themes', 'dark', size=PHONE[0]),
    inst('charge-invite-handover', T + 'ChargingWordingValidation', '-e', 'mode', 'invite', size='412x915'),
    # Charge history & recordings' What Volt has learned (owner's 2.0.1 item 13): a card per learned charger from synthesized
    # recordings (nothing learned, one partial, a joined pair, stock and high-speed, a gap and a disagreement, the scooter's
    # own percent jump); 412 dp both themes and large text, 344 dp, the Fold unfolded.
    inst('learned-curve-412', T + 'LearnedCurveValidation', '-e', 'size_label', '412', '-e', 'theme', 'light', size='412x915'),
    inst('learned-curve-412-dark', T + 'LearnedCurveValidation', '-e', 'size_label', '412', '-e', 'theme', 'dark', size='412x915'),
    inst('learned-curve-412-large', T + 'LearnedCurveValidation', '-e', 'size_label', '412', '-e', 'theme', 'dark', '-e', 'text_scale', '1.4', size='412x915'),
    inst('learned-curve-344', T + 'LearnedCurveValidation', '-e', 'size_label', '344', '-e', 'theme', 'dark', size=PHONE[0]),
    inst('learned-curve-fold', T + 'LearnedCurveValidation', '-e', 'size_label', 'fold', '-e', 'theme', 'light', size='790x820'),
    inst('reveal-motion-find-widgets', T + 'RevealMotionValidation', '-e', 'part', 'find', '-e', 'home', 'widgets', size='412x915'),
    inst('reveal-motion-find-clean', T + 'RevealMotionValidation', '-e', 'part', 'find', '-e', 'home', 'clean', size='412x915'),
    inst('reveal-motion-controls', T + 'RevealMotionValidation', '-e', 'part', 'controls', size='412x915'),
    inst('reveal-motion-rides', T + 'RevealMotionValidation', '-e', 'part', 'rides', size='412x915', hidden_api=True),
    inst('reveal-motion-night', T + 'RevealMotionValidation', '-e', 'part', 'night', size='412x915'),
    inst('reveal-motion-scooters', T + 'RevealMotionValidation', '-e', 'part', 'scooters', size='412x915'),
    inst('reveal-motion-charge-alerts', T + 'RevealMotionValidation', '-e', 'part', 'charge-alerts', size='412x915'),
    inst('reveal-motion-maintenance-mode', T + 'RevealMotionValidation', '-e', 'part', 'maintenance-mode', size='412x915'),
    inst('reveal-motion-maintenance-earlier', T + 'RevealMotionValidation', '-e', 'part', 'maintenance-earlier', size='412x915'),
    inst('reveal-motion-battery', T + 'RevealMotionValidation', '-e', 'part', 'battery', size='412x915'),
    inst('reveal-motion-riding-alert', T + 'RevealMotionValidation', '-e', 'part', 'riding-alert', size='412x915'),
    inst('reveal-motion-onboarding', T + 'RevealMotionValidation', '-e', 'part', 'onboarding', size='412x915'),
    # Home's lock card on connect (C2): the Lock bar on Widgets and Clean, narrow and wide, the Fold's Widgets, and the full lock card.
    inst('reveal-motion-lock-widgets-344', T + 'RevealMotionValidation', '-e', 'part', 'lock', '-e', 'home', 'widgets', size='344x882'),
    inst('reveal-motion-lock-widgets-725', T + 'RevealMotionValidation', '-e', 'part', 'lock', '-e', 'home', 'widgets', size='725x604'),
    inst('reveal-motion-lock-widgets-fold', T + 'RevealMotionValidation', '-e', 'part', 'lock', '-e', 'home', 'widgets', size='790x820'),
    inst('reveal-motion-lock-card-412', T + 'RevealMotionValidation', '-e', 'part', 'lock', '-e', 'home', 'widgets', '-e', 'card', 'lock', size='412x915'),
    inst('reveal-motion-lock-clean-344', T + 'RevealMotionValidation', '-e', 'part', 'lock', '-e', 'home', 'clean', size='344x882'),
    inst('reveal-motion-lock-clean-725', T + 'RevealMotionValidation', '-e', 'part', 'lock', '-e', 'home', 'clean', size='725x604'),
    # The page header's connection line (C2), with each page's own banner on the same connection.
    inst('reveal-motion-page-line-controls', T + 'RevealMotionValidation', '-e', 'part', 'page-line', '-e', 'page', 'controls', size='412x915'),
    inst('reveal-motion-page-line-battery', T + 'RevealMotionValidation', '-e', 'part', 'page-line', '-e', 'page', 'battery', size='412x915'),
    inst('reveal-motion-page-line-lights', T + 'RevealMotionValidation', '-e', 'part', 'page-line', '-e', 'page', 'lights', size='412x915'),
    inst('reveal-motion-page-line-security', T + 'RevealMotionValidation', '-e', 'part', 'page-line', '-e', 'page', 'security', size='412x915'),
    inst('reveal-motion-page-line-rides', T + 'RevealMotionValidation', '-e', 'part', 'page-line', '-e', 'page', 'rides', size='412x915'),
    # Live Stats: the section tabs crossfade in place, the favourites card and its hint fade into each other's place.
    inst('reveal-motion-stats-tabs-344', T + 'RevealMotionValidation', '-e', 'part', 'stats-tabs', size='344x882'),
    inst('reveal-motion-stats-tabs-725', T + 'RevealMotionValidation', '-e', 'part', 'stats-tabs', size='725x604'),
    inst('reveal-motion-stats-favourites-344', T + 'RevealMotionValidation', '-e', 'part', 'stats-favourites', size='344x882'),
    inst('reveal-motion-stats-favourites-725', T + 'RevealMotionValidation', '-e', 'part', 'stats-favourites', size='725x604'),
    # The charging bar's draggable limit or alert mark (simulator): behaviour on the phone (dark) and the wide window (light),
    # then the mark and its value label at both ends in both themes at 1x and 1.4x text.
    inst('charge-bar', PKG + '.ChargeBarValidation', '-e', 'theme', 'dark', size=PHONE[0]),
    inst('charge-bar-725', PKG + '.ChargeBarValidation', '-e', 'theme', 'light', size=WIDE[0]),
    inst('charge-bar-layout-344', PKG + '.ChargeBarValidation', '-e', 'mode', 'layout', '-e', 'size_label', '344', size=PHONE[0]),
    inst('charge-bar-layout-725', PKG + '.ChargeBarValidation', '-e', 'mode', 'layout', '-e', 'size_label', '725', size=WIDE[0]),
    # The same bar as Clean Home's charge track (the owner's request, 19 Nov 2026), with Clean's time tile and the choice
    # it shares with Widgets; the scooter pane of two at 725 dp.
    inst('charge-bar-clean', PKG + '.ChargeBarValidation', '-e', 'home', 'clean', '-e', 'theme', 'dark', size=PHONE[0]),
    # Home's estimate tip (ChargeEstimateTip): with no recordings it shows under the charging time; a tap opens its sheet;
    # Hide this tip and a saved recording each make it go. Widgets and Clean at the 344 dp phone, Clean on the Fold open.
    inst('estimate-tip-widgets', PKG + '.EstimateTipValidation', '-e', 'home', 'widgets', '-e', 'theme', 'dark', '-e', 'size_label', '344', size=PHONE[0]),
    inst('estimate-tip-clean', PKG + '.EstimateTipValidation', '-e', 'home', 'clean', '-e', 'theme', 'light', '-e', 'size_label', '412', size='412x915'),
    inst('estimate-tip-clean-fold', PKG + '.EstimateTipValidation', '-e', 'home', 'clean', '-e', 'theme', 'dark', '-e', 'size_label', 'fold', size='790x820'),
    inst('estimate-tip-charger-widgets', PKG + '.EstimateTipValidation', '-e', 'mode', 'charger', '-e', 'recording', 'true', '-e', 'home', 'widgets', '-e', 'theme', 'dark', '-e', 'size_label', '344', size=PHONE[0]),
    inst('estimate-tip-charger-clean', PKG + '.EstimateTipValidation', '-e', 'mode', 'charger', '-e', 'home', 'clean', '-e', 'theme', 'light', '-e', 'size_label', '412', size='412x915'),
    inst('estimate-tip-charger-widgets-412', PKG + '.EstimateTipValidation', '-e', 'mode', 'charger', '-e', 'home', 'widgets', '-e', 'theme', 'light', '-e', 'size_label', '412', size='412x915'),
    inst('estimate-tip-charger-clean-344', PKG + '.EstimateTipValidation', '-e', 'mode', 'charger', '-e', 'recording', 'true', '-e', 'home', 'clean', '-e', 'theme', 'dark', '-e', 'size_label', '344', size=PHONE[0]),
    # Keep the scooter on while charging (2.0.7): raise, restore, the rider wins, the switch, the suggestion; and renders.
    inst('keep-on-charging-widgets', PKG + '.KeepOnChargingValidation', '-e', 'home', 'widgets', '-e', 'theme', 'dark', '-e', 'size_label', '412', size='412x915'),
    inst('keep-on-charging-clean-fold', PKG + '.KeepOnChargingValidation', '-e', 'home', 'clean', '-e', 'theme', 'light', '-e', 'size_label', 'fold', size='790x820'),
    inst('keep-on-charging-look-344', PKG + '.KeepOnChargingValidation', '-e', 'mode', 'look', '-e', 'home', 'widgets', '-e', 'theme', 'light', '-e', 'size_label', '344', size=PHONE[0]),
    inst('charge-bar-clean-725', PKG + '.ChargeBarValidation', '-e', 'home', 'clean', '-e', 'theme', 'light', size=WIDE[0]),
    inst('charge-bar-layout-clean-344', PKG + '.ChargeBarValidation', '-e', 'home', 'clean', '-e', 'mode', 'layout', '-e', 'size_label', '344', size=PHONE[0]),
    inst('charge-bar-layout-clean-725', PKG + '.ChargeBarValidation', '-e', 'home', 'clean', '-e', 'mode', 'layout', '-e', 'size_label', '725', size=WIDE[0]),
    # The charging pictures (the UT5 MAX and Ultra X wire, five folded stills) on Widgets and Clean Home: the percentage on
    # each picture as the prototype draws it, the takeover's height while it opens, and the cable's clipping (simulator).
    inst('charge-pictures-344', PKG + '.ChargePictureValidation', '-e', 'theme', 'dark', '-e', 'size_label', '344', size=PHONE[0]),
    inst('charge-pictures-344-14', PKG + '.ChargePictureValidation', '-e', 'theme', 'dark', '-e', 'text_scale', '1.4', '-e', 'size_label', '344', size=PHONE[0]),
    inst('charge-pictures-344-light', PKG + '.ChargePictureValidation', '-e', 'theme', 'light', '-e', 'size_label', '344', size=PHONE[0]),
    inst('charge-pictures-725', PKG + '.ChargePictureValidation', '-e', 'theme', 'light', '-e', 'size_label', '725', size=WIDE[0]),
    inst('launch-denied', T + 'LaunchValidation', '-e', 'mode', 'denied', grant=()),
    inst('launch-granted', T + 'LaunchValidation', '-e', 'mode', 'granted'),
    inst('phone-ride-denied', T + 'PhoneRideValidation', '-e', 'mode', 'denied', grant=NEARBY),
    inst('phone-ride-granted', T + 'PhoneRideValidation', '-e', 'mode', 'granted'),
    inst('riding-from-zero', T + 'RidingFromZeroValidation'),
    # Range at this pace shows a dash until this ride's pace is known (owner, 2.0.5): opened stopped and moving, a stop,
    # rotation and a fold or unfold. The window and theme are the validation's own (it sets wm size and density).
    inst('riding-range-start', T + 'RidingRangeStartValidation', '-e', 'window', 'phone', '-e', 'theme', 'dark'),
    inst('riding-range-start-fold', T + 'RidingRangeStartValidation', '-e', 'window', 'fold', '-e', 'theme', 'light'),
    # Range at this pace while Volt is still learning (owner, Dec 7 2026): the greyed dash and the "?" in Focus, Halo and
    # Trace, its rings (until the first tap, never moving or with Reduce motion), and the shortfall sheets. Both windows, both themes.
    inst('riding-range-learning', T + 'RidingRangeLearningValidation', '-e', 'window', 'phone', '-e', 'theme', 'dark'),
    inst('riding-range-learning-light', T + 'RidingRangeLearningValidation', '-e', 'window', 'phone', '-e', 'theme', 'light'),
    inst('riding-range-learning-fold', T + 'RidingRangeLearningValidation', '-e', 'window', 'fold', '-e', 'theme', 'dark'),
    inst('riding-range-learning-fold-light', T + 'RidingRangeLearningValidation', '-e', 'window', 'fold', '-e', 'theme', 'light'),
    inst('regen-display', T + 'RegenDisplayValidation'),
    inst('riding-auto-close', T + 'RidingAutoCloseValidation', hidden_api=True),
    inst('riding-lost-connection', T + 'RidingLostConnectionValidation', hidden_api=True),
    # Auto-record and auto ride mode. Location stays ungranted: these steps press its prompt themselves. The restored-* steps are the
    # restored-settings first launch. The harness's other -e only scenarios follow one permission across runs of one install, which
    # a step's fresh install can't do (order in its class comment).
    inst('auto-start', PKG + '.AutoStartValidation', grant=NEARBY, hidden_api=True),
    *[inst(f'auto-start-{mode}', PKG + '.AutoStartValidation', '-e', 'only', mode, grant=NEARBY, hidden_api=True)
      for mode in ('gates', 'gps-grant', 'gps-decline', 'gps-riding', 'dialog-guard', 'cancel-empty', 'restored-grant', 'restored-decline', 'own-pause')],
]
for theme in ('dark', 'light'):
    STEPS += [inst(f'report-invite-{theme}', T + 'ReportInviteValidation', '-e', 'theme', theme),
              inst(f'report-shortcuts-{theme}', T + 'ReportShortcutsValidation', '-e', 'theme', theme),
              inst(f'report-diagnostics-{theme}', T + 'ReportDiagnosticsValidation', '-e', 'theme', theme),
              inst(f'owner-model-{theme}', T + 'OwnerModelValidation', '-e', 'theme', theme),
              inst(f'model-home-{theme}', T + 'ModelHomeValidation', '-e', 'theme', theme)]
# The report sheet's diagnostics consent line is the longest privacy text there: check it on the narrowest phone too.
STEPS += [inst('report-diagnostics-344', T + 'ReportDiagnosticsValidation', '-e', 'theme', PHONE[1], size=PHONE[0])]
# Developer simulator: UT5 MAX, GT3 Max and GT5 Max EU in Parked, Riding and Charging, then every store compared (phone and wide, dark and light).
STEPS += [inst(f'simulator-scenes-{size.split("x")[0]}-{theme}', T + 'SimulatorScenesValidation', '-e', 'theme', theme, size=size)
          for size in (PHONE[0], WIDE[0]) for theme in ('dark', 'light')]
# Home's Choose shortcut picker (sections, search, the Charge alerts shortcut): every size, the Fold5 cover at 1.4x text too,
# and German and European Portuguese (the longest names) on that tightest case.
PHONE_LARGE = ('344x882', 'dark', '1.4')
STEPS += [inst(f'shortcut-picker-{w}', T + 'ShortcutPickerValidation', '-e', 'theme', theme, '-e', 'text_scale', text, size=size)
          for (size, theme, text), w in [(case, size_name(case)) for case in SIZES] + [(PHONE_LARGE, '344-large')]]
STEPS += [inst(f'shortcut-picker-{tag}-344-large', T + 'ShortcutPickerValidation', '-e', 'language', tag, '-e', 'theme', 'light',
               '-e', 'text_scale', '1.4', size='344x882') for tag in ('de', 'pt-PT')]
# Maintenance reminders added with no connection (never-read and stale scooters, a restart), phone and wide.
STEPS += [inst(f'maintenance-offline-{size_name(case)}', T + 'MaintenanceOfflineValidation', '-e', 'theme', case[1], '-e', 'text_scale', case[2], size=case[0])
          for case in (PHONE, WIDE)]
# The manual rows' printed numbers and instruction lines (2.0.7): S40, GT3 Max, then the S65C and UT5 MAX with none; phone in km,
# wide in mi (each run also checks the other unit), and the phone at 1.4x text.
STEPS += [inst(f'maintenance-specs-{name}', T + 'MaintenanceSpecsValidation', '-e', 'theme', theme, '-e', 'text_scale', text, '-e', 'units', units, size=size)
          for name, (size, theme, text), units in (('344', PHONE, 'km'), ('725', WIDE, 'mi'), ('344-large', ('344x882', 'dark', '1.4'), 'km'))]
STEPS += [inst('riding-chip-row', T + 'RidingChipRowValidation', size='344x882')]
STEPS += [inst('riding-chip-choices', T + 'RidingChipChoicesValidation')]
# Riding chips holding a value past their widest (12,345.6 V held): Focus's rows at every width, each chip shown whole (a
# widened chip wider than its row narrowed, not cut), and Trace's column, where a follower's growing value never narrows
# the widened pill (the councils on #500).
STEPS += [inst(f'riding-chip-fit-{part}', T + 'RidingChipRowValidation', '-e', 'chips', part, size='344x882') for part in ('focus', 'trace')]
# GPS accuracy: the riding reading in every state (no location permission at first; fixes from a GPS test provider) in
# English and every shipped language, at 344 dp (the narrowest chip row, where a state's words must fit its 130dp@17sp
# budget) and in the wide window (725x604, the chip and tile looks only); and the ride graph's line in English, German and
# both Portuguese. The translated runs are report only, as the other translated steps are, so they stay out of the English
# text census.
GPS_TAGS = ('',) + tuple(tag for tag, _ in shipped_languages())
STEPS += [inst('gps-accuracy-riding' + ('-' + tag if tag else ''), T + 'GpsAccuracyValidation', '-e', 'part', 'riding',
               *(('-e', 'locale', tag) if tag else ()), grant=NEARBY, report_only=bool(tag)) for tag in GPS_TAGS]
STEPS += [inst('gps-accuracy-riding' + ('-' + tag if tag else '') + '-725', T + 'GpsAccuracyValidation', '-e', 'part', 'riding',
               *(('-e', 'locale', tag) if tag else ()), '-e', 'size', '725x604', grant=NEARBY, report_only=bool(tag), size='725x604')
          for tag in GPS_TAGS]
STEPS += [inst('gps-accuracy-graph' + ('-' + tag if tag else ''), T + 'GpsAccuracyValidation', '-e', 'part', 'graph',
               *(('-e', 'locale', tag) if tag else ()), report_only=bool(tag)) for tag in ('', 'de', 'pt-PT', 'pt-BR')]
# The ride graph (2.0.5): with Power, Wheel speed, Battery %, Elevation and Distance chosen, every value axis shows on the
# unfolded Fold (inline and expanded) and at least three on a phone, and the expanded graph fills its page down to Done;
# and the charge graph's estimate detail under the cursor stays inside its row at phone width, font scale 1 and 1.3.
# RideChartsValidation sets its own window (1080x2400 or 2074x2153 at 420 dpi) and puts it back.
STEPS += [inst(f'ride-charts-{size}', T + 'RideChartsValidation', '-e', 'part', 'ride', '-e', 'size', size) for size in ('phone', 'fold')]
STEPS += [inst('charge-trace-detail', T + 'RideChartsValidation', '-e', 'part', 'charge', '-e', 'size', 'phone')]
# Faster readings in ride recordings (2.0.9): FAST rows written, read, shown, exported, backed up and undone; sets its own window.
STEPS += [inst(f'fast-ride-recording-{size}', T + 'FastRideRecordingValidation', '-e', 'size', size) for size in ('phone', 'fold')]
# Scooter warning codes in ride details (2.0.8): seeded rides with one code, four codes and none; phone and unfolded Fold.
STEPS += [inst(f'ride-warning-codes-{size}', T + 'RideChartsValidation', '-e', 'part', 'warnings', '-e', 'size', size) for size in ('phone', 'fold')]
# 2.0.8: the Ride page's live chart on a 40-minute ride, and the rides list's "Reading rides… N of M" (same window rule).
STEPS += [inst(f'ride-live-chart-{size}', T + 'RideChartsValidation', '-e', 'part', 'live', '-e', 'size', size) for size in ('phone', 'fold')]
STEPS += [inst(f'rides-loading-{size}', T + 'RideChartsValidation', '-e', 'part', 'loading', '-e', 'size', size) for size in ('phone', 'fold')]
STEPS += [inst('riding-config-menu', T + 'RidingConfigMenuValidation'),
          inst('riding-config-menu-narrow', T + 'RidingConfigMenuValidation', '-e', 'label', 'narrow', size='344x882')]
STEPS += [inst('riding-stopped-motion', T + 'RidingStoppedMotionValidation', size='344x882')]
# The pending spinner on the lock switch and a controls row, on a slowed simulator (owner, Nov 23, 2.0.5 item 6).
STEPS += [inst('control-pending', T + 'ControlPendingValidation', size='344x882')]
# The lock switch's settled thumb, locked and unlocked, against its bar, and its padlock against it, on both themes at the
# phone and the unfolded Fold (2.0.7: the light theme's locked thumb was white on the white Lock bar).
STEPS += [inst(f'lock-thumb-{w}-{theme}', T + 'ControlPendingValidation', '-e', 'part', 'thumb', '-e', 'theme', theme, '-e', 'shots', f'thumb-{w}-{theme}', size=size)
          for w, size in (('344', '344x882'), ('fold', '790x820')) for theme in ('light', 'dark')]
# The lock is honest (owner, Dec 10 2026): riding mode's lock, Clean Home's lock bar and Widgets Home's lock card say
# Updating… in the confirmed colours while a change waits (held for a stop, sent, refused, timed out), each tap one command.
STEPS += [inst(f'lock-honesty-{w}-{theme}', T + 'LockHonestyValidation', '-e', 'theme', theme, '-e', 'size_label', w, size=size)
          for w, size in (('phone', None), ('fold', '790x820')) for theme in ('dark', 'light')]
STEPS += [inst('riding-battery-gauge', T + 'RidingBatteryGaugeValidation')]
STEPS += [inst('riding-disconnected', T + 'RidingDisconnectedValidation', hidden_api=True),
          inst('riding-disconnected-narrow', T + 'RidingDisconnectedValidation', '-e', 'label', 'narrow', size='344x882', hidden_api=True)]
# The Hub walk (part 11b): both Homes, every subject page and sub-page, the page stack, the dock and its All sheet, Settings
# and search on the simulator, phone (four dock items) and wide (all seven); the walk also opens Search and Settings from
# Widgets Home's All sheet. hub-widgets-pages checks those two rows on their own, starting on Widgets Home. hub-344-large
# walks the phone again at large text, where the dock holds fewer items. hub-725-large walks the wide window at large text,
# where Volt takes the phone layout (725 / 1.4 < 650 dp), its dock holds all seven, and Widgets' Lock bar opens under the
# pinned dock (-e lock_bar_arrival under). hub-no-nearby grants every permission but Nearby devices (the service never binds): every scooter
# page and sub-page shows the not-connected line, which opens the connection details with Allow Nearby devices, and Settings shows the
# Allow Nearby devices card above its rows, its app rows working (Language changed and back); last, the permission is granted from
# that card and Settings changes in place (the card fades, the rows glide up, nothing jumps as the service binds). In every step the dock stays pinned to the bottom (it never lifts or steps
# aside for the Lock bar; the contributor's decision of 14 Nov), and Home scrolls the Lock bar and its last card clear of it.
STEPS += [inst('hub-344', T + 'HubValidation', '-e', 'wide', 'false', '-e', 'theme', 'dark', size='344x882'),
          inst('hub-344-large', T + 'HubValidation', '-e', 'wide', 'false', '-e', 'theme', 'dark', '-e', 'text_scale', '1.4', size='344x882'),
          inst('hub-725', T + 'HubValidation', '-e', 'wide', 'true', '-e', 'theme', 'light', size='725x604'),
          inst('hub-725-large', T + 'HubValidation', '-e', 'wide', 'true', '-e', 'theme', 'light', '-e', 'text_scale', '1.4', '-e', 'lock_bar_arrival', 'under', size='725x604'),
          inst('hub-widgets-pages-344', T + 'HubValidation', '-e', 'mode', 'widgets-pages', '-e', 'theme', 'dark', size='344x882'),
          inst('hub-no-nearby-344', T + 'HubValidation', '-e', 'mode', 'no-nearby', '-e', 'theme', 'dark', size='344x882', grant=ALL[2:])]
# The same start, one grant each (#523 council review, findings 2 and 3): hub-no-nearby-target-344 grants Nearby devices
# from the loading page a search result opened (Record rides automatically's, Ride › Recording settings), and that result's
# target is revealed once the service binds, with no return to Search; hub-no-nearby-still-344 grants it from Settings'
# card scrolled partly out of view at animator scale 0 (Remove animations), and Settings lands where the card's top was.
# hub-no-nearby-external-344 grants it from outside with Volt resumed throughout, as Android's settings beside Volt in split
# screen do (#536 council review, finding 3): the service starts and binds from Settings' own refresh.
STEPS += [inst(f'hub-no-nearby-{m}-344', T + 'HubValidation', '-e', 'mode', f'no-nearby-{m}', '-e', 'theme', 'dark', size='344x882', grant=ALL[2:])
          for m in ('target', 'still', 'external')]
# Search lands on what it names (#393 council review, second round): every page, setting, hand-built row and control search
# lists on the simulator, and every row title a page's search words name, opened from its result (HubValidation -e mode
# search-targets), at the walk's four sizes.
STEPS += [inst(f'hub-search-targets-{w}', T + 'HubValidation', '-e', 'mode', 'search-targets', '-e', 'theme', theme, '-e', 'text_scale', text, size=size)
          for w, size, theme, text in (('344', '344x882', 'dark', '1'), ('344-large', '344x882', 'dark', '1.4'),
                                       ('725', '725x604', 'light', '1'), ('725-large', '725x604', 'light', '1.4'))]
# Widgets Home's dock and its All sheet under a finger (DragSheet, the owner's request of 15 Nov): pulls from the dock follow
# the finger and spring open or back, the open sheet drags and swipes away (its list scrolls first), taps, ACTION_CANCEL,
# a second finger, a catch while it closes, the activity recreated mid-pull, every frame at animator scale 5 (one bounded
# overshoot, no gap under the sheet; the dock itself growing into the sheet and back, SheetMorph, frame by frame) and
# animations off. A phone in dark, the wide window in light, where the sheet is taller than the window and its list
# scrolls (-e list_scrolls true), and an unfolded Fold's inner screen in dark, where the centred dock widens to the sheet.
STEPS += [inst('dock-sheet-344', T + 'DockSheetValidation', '-e', 'theme', 'dark', size='344x882'),
          inst('dock-sheet-725', T + 'DockSheetValidation', '-e', 'theme', 'light', '-e', 'list_scrolls', 'true', size='725x604'),
          inst('dock-sheet-fold', T + 'DockSheetValidation', '-e', 'theme', 'dark', size='790x820')]
# Settings › Home style › Overview readings (owner, 19 Nov 2026): the overview card's two small readings picked by taps
# on the simulator (Battery voltage and Battery power), shown on Clean in place with nothing on the card moving, read as
# Not reported where unreported, swapped by picking the other slot's, on Widgets' Scooter overview too and after a
# relaunch (phone, dark). The render steps take the pictures with the defaults and two long readings fed to the card
# (the 344 dp phone at large text in light; an unfolded Fold's inner screen in dark), and of the setting itself.
STEPS += [inst('overview-readings-344', T + 'OverviewReadingsValidation', '-e', 'theme', 'dark', '-e', 'size_label', '344', size='344x882'),
          inst('overview-readings-render-344-large', T + 'OverviewReadingsValidation', '-e', 'mode', 'render', '-e', 'theme', 'light',
               '-e', 'text_scale', '1.4', '-e', 'size_label', '344', size='344x882'),
          inst('overview-readings-render-fold', T + 'OverviewReadingsValidation', '-e', 'mode', 'render', '-e', 'theme', 'dark',
               '-e', 'size_label', '790', size='790x820')]
STEPS += [inst('more-menu-phone', T + 'MoreMenuValidation', '-e', 'wide', 'false', '-e', 'theme', 'dark', size='344x882'),
          inst('more-menu-wide', T + 'MoreMenuValidation', '-e', 'wide', 'true', '-e', 'theme', 'light', size='850x880')]
STEPS += [inst(name, cls) for name, cls in (
    ('map-tiles', PKG + '.MapTilesValidation'), ('history', T + 'HistoryValidation'),
    ('route-gesture', T + 'RouteGestureValidation'), ('search-focus', T + 'SearchFocusValidation'),
    ('ui-organization', T + 'UiOrganizationValidation'), ('update-check', T + 'UpdateCheckValidation'))]
# The automatic check's "Update available" notice tapped while Volt's activity is not running, without Nearby devices
# permission (no service bind is coming): Settings opens and its update check runs at once (update-check taps the
# notice with the permission, where the check outlasts the bind; #523 review, finding 1).
STEPS += [inst('update-check-no-nearby', T + 'UpdateCheckValidation', '-e', 'mode', 'notice-no-nearby', grant=ALL[2:])]
# The notice's cold start on Clean Home's two panes (725x604), the simulated scooter connected through a service that
# outlived the closed activity, a rebuild run from inside the bind callback (#523 council review, second round).
STEPS += [inst('update-check-725', T + 'UpdateCheckValidation', '-e', 'mode', 'notice-wide', '-e', 'theme', 'light', size='725x604')]
# Pseudo-locale text and layout checks (plan section 6.2): report only until the localization gate.
for locale in ('en-XA', 'ar-XB'):
    for case in SIZES:
        (size, theme, text), w = case, size_name(case)
        STEPS.append(inst(f'locale-{locale}-{w}', T + 'LocaleValidation', '-e', 'locale', locale, '-e', 'theme', theme, '-e', 'text_scale', text,
                          '-e', 'variant', f'{locale}-{w}', size=size, pseudo=True))
        # The scooter walk's screens checked for unextracted text too; ar-XB's right-to-left checks are on hold (owner).
        if locale == 'en-XA':
            STEPS.append(inst(f'locale-{locale}-scooter-{w}', T + 'LocaleValidation', '-e', 'walk', 'scooter', '-e', 'locale', locale, '-e', 'theme', theme,
                              '-e', 'text_scale', text, '-e', 'variant', f'{locale}-scooter-{w}', size=size, pseudo=True))
# Each shipped language on the normal APK (plan 7.2 step 6), report only like the pseudo-locales.
for tag, rtl in shipped_languages():
    for case in SIZES:
        (size, theme, text), w = case, size_name(case)
        STEPS.append(inst(f'locale-{tag}-{w}', T + 'LocaleValidation', '-e', 'locale', tag, '-e', 'rtl', str(rtl).lower(), '-e', 'theme', theme,
                          '-e', 'text_scale', text, '-e', 'variant', f'{tag}-{w}', size=size, report_only=True))
        # The states the page walk can't reach without a scooter or a ride: Home's shortcuts and Setting tiles on the
        # simulator, the Maintenance row and page with seeded reminders, and riding mode's recording pill.
        STEPS.append(inst(f'locale-{tag}-scooter-{w}', T + 'LocaleValidation', '-e', 'walk', 'scooter', '-e', 'locale', tag, '-e', 'rtl', str(rtl).lower(),
                          '-e', 'theme', theme, '-e', 'text_scale', text, '-e', 'variant', f'{tag}-scooter-{w}', size=size, report_only=True))


def registered():
    root = ElementTree.parse(HERE / 'AndroidManifest.xml').getroot()
    return sorted(element.get(ANDROID + 'name').rsplit('.', 1)[1] for element in root.iter('instrumentation'))


def uncovered():
    """Every validation with no step: those with a manifest element and the ValidationParts (PARTS), which have none."""
    covered = {c for step in STEPS for c in step['covers']}
    return [name for name in sorted(set(registered()) | set(PARTS)) if name not in covered and name not in EXCLUDED]


def closing_lines(rows):
    """The sweep's closing Gating / Report-only lines (RELEASING.md step 5 copies them as printed)."""
    def with_status(status): return [r['step'] for r in rows if r['status'] == status]
    failed, unfinished, skipped = with_status('failed'), with_status('did-not-finish'), with_status('skipped')
    return [f'Gating steps: {len(with_status("passed"))} passed, {len(failed)} failed' + (': ' + ', '.join(failed) if failed else ''),
            f'Report-only steps (never counted as passes): {len(with_status("reported"))} ran, {len(unfinished)} did not finish, {len(skipped)} skipped'
            + ('; did not finish: ' + ', '.join(unfinished) if unfinished else '') + ('; skipped: ' + ', '.join(skipped) if skipped else '')]


# A step that ran ends in one of these; skipped (no --pseudo-app) means it did not run.
RAN = ('passed', 'failed', 'reported', 'did-not-finish')
IDENTITY = ('app_sha256', 'runner_sha256')


def refuse(message):
    print('Refusing to merge: ' + message, file=sys.stderr)
    raise SystemExit(2)


def read_run(folder, listed):
    """One run folder: its summary.json records, start, APK identity and the steps whose <step>.txt it kept."""
    summary = folder / 'summary.json'
    if not folder.is_dir(): refuse(f'{folder} is not a folder')
    try: rows = json.loads(summary.read_text(encoding='utf-8'))
    except FileNotFoundError: refuse(f'{folder} has no summary.json (a run writes it as it ends), so which APKs it tested is unknown')
    except (OSError, ValueError) as error: refuse(f'{summary} could not be read: {error}')
    if not isinstance(rows, list) or not all(isinstance(r, dict) and isinstance(r.get('step'), str) for r in rows):
        refuse(f'{summary} is not a run-release-sweep.py summary (a list of step records)')
    if not rows: refuse(f'{summary} records no steps, so which APKs it tested is unknown')
    lacking = [r['step'] for r in rows if not all(isinstance(r.get(key), str) and len(r[key]) == 64 for key in IDENTITY)]
    if lacking:
        refuse(f'{summary} has no app and runner SHA-256 (app_sha256, runner_sha256) for {len(lacking)} of {len(rows)} step(s), '
               f'first {lacking[0]}: runs from before the sweep recorded them cannot show which candidate they tested. '
               'Rerun those steps with this run-release-sweep.py.')
    identities = {tuple(r[key] for key in IDENTITY) for r in rows}
    if len(identities) > 1: refuse(f'{summary} names more than one app or runner APK within one run')
    started = [r['sweep_started'] for r in rows if isinstance(r.get('sweep_started'), (int, float))]
    if not started: refuse(f'{summary} records no sweep_started, so the runs cannot be put in order')
    outputs = {path.name[:-4] for path in folder.glob('*.txt') if path.name[:-4] in listed}
    (app, runner), = identities
    return dict(folder=folder, rows=rows, started=min(started), app=app, runner=runner, outputs=outputs)


def pseudo_apk_lines(runs, pseudo_steps):
    """Which pseudo-locale APK each run that ran a pseudo-locale step used. Different ones are noted, not refused: those steps
    report only, and each run checked its pseudo-locale APK's classes.dex against its app copy, the same app in every run."""
    used = {}
    for number, run in enumerate(runs, 1):
        ran = [r.get('pseudo_app_sha256') for r in run['rows'] if r['step'] in pseudo_steps and r.get('status') in RAN]
        for sha in {sha if isinstance(sha, str) and sha else None for sha in ran}:
            used.setdefault(sha, []).append(number)
    def which(numbers): return ('run ' if len(numbers) == 1 else 'runs ') + ', '.join(map(str, numbers))
    if not used: return []
    if len(used) == 1 and None not in used:
        (sha, numbers), = used.items()
        return [f'Pseudo-locale steps ran with one pseudo-locale APK: SHA-256 {sha} ({which(numbers)}).']
    kinds = sorted(used.items(), key=lambda pair: pair[1][0])
    return ['Note: the pseudo-locale steps (report only, so no gating effect) did not all run with one recorded pseudo-locale APK: '
            + '; '.join(f'SHA-256 {sha} in {which(numbers)}' if sha else f'no SHA-256 recorded in {which(numbers)}' for sha, numbers in kinds)
            + ". Each pseudo-locale record keeps its own run's pseudo_app_sha256; record this in VERIFICATION.txt."]


def merge(out, folders):
    """--merge (see the module docstring); returns the exit code."""
    listed = [step['name'] for step in STEPS]
    report_only = {step['name'] for step in STEPS if step.get('report_only')}
    pseudo_steps = {step['name'] for step in STEPS if step.get('pseudo')}
    if not folders: refuse('name at least one run folder')
    if any(out.resolve() == folder.resolve() for folder in folders): refuse(f'--out {out} is one of the run folders; its summary.json would be replaced')
    runs = [read_run(folder, set(listed)) for folder in folders]
    for key, what in (('app', 'app'), ('runner', 'runner (test)')):
        used = {}
        for run in runs: used.setdefault(run[key], []).append(str(run['folder']))
        if len(used) > 1:
            refuse(f'the runs used different {what} APKs: ' + '; '.join(f'SHA-256 {sha} in {", ".join(names)}' for sha, names in used.items())
                   + '. Every run of a split sweep must test the same candidate with the same runner.')
    runs = [run for _, run in sorted(enumerate(runs), key=lambda pair: (pair[1]['started'], pair[0]))]
    first = runs[0]['rows'][0]
    version = (f', Volt {first["app_version_name"]} ({first.get("app_version_code")})' if first.get('app_version_name') else '') + \
              (f', certificate SHA-256 {first["app_cert_sha256"]}' if first.get('app_cert_sha256') else '')
    lines = [f'Merging {len(runs)} run(s) over the {len(listed)} steps of this checkout\'s --list, oldest first '
             f'(app SHA-256 {runs[0]["app"]}, runner SHA-256 {runs[0]["runner"]}{version}):']
    lines += [f'  run {number}: {run["folder"]}, started {time.strftime("%Y-%m-%d %H:%M:%S UTC", time.gmtime(run["started"]))}, '
              f'{len(run["rows"])} step record(s)' for number, run in enumerate(runs, 1)]
    label = dict(STATUS_LABEL, **{'no-verdict': 'NO VERDICT'})
    merged, changed = [], []
    for name in listed:
        tries, final = [], None
        for number, run in enumerate(runs, 1):
            records = [r for r in run['rows'] if r['step'] == name]
            for record in records:
                status = record.get('status') if record.get('status') in STATUS_LABEL else 'no-verdict'
                tries.append(dict(run=number, folder=str(run['folder']), status=status))
                if status in RAN or (status == 'skipped' and (final is None or final[1]['status'] not in RAN)):
                    final = (number, record)
            if not records and name in run['outputs']:
                # Its output was kept but no record: the run stopped first, or a later run into the same --out replaced summary.json.
                tries.append(dict(run=number, folder=str(run['folder']), status='no-verdict'))
        if final:
            row = dict(final[1], run=final[0], run_folder=str(runs[final[0] - 1]['folder']), tries=tries)
        else:
            row = dict(step=name, status='no-verdict', **({'report_only': True} if name in report_only else {}),
                       **{key: first[key] for key in IDENTITY}, tries=tries)
        merged.append(row)
        history = ', '.join(f'run {t["run"]} {label[t["status"]]}' for t in tries)
        where = f' (run {row["run"]})' if final else ' (no run ran it)' if not tries else ''
        lines.append(f'{name}: {label[row["status"]]}{where}' + (f'; tries: {history}' if len(tries) > 1 or not final and tries else ''))
        if len({t['status'] for t in tries}) > 1: changed.append(f'{name} ({history})')
    unknown = sorted({r['step'] for run in runs for r in run['rows']} - set(listed))
    if unknown: lines.append(f'Not in this checkout\'s --list, left out: {len(unknown)}: ' + ', '.join(unknown))
    if changed: lines.append(f'Verdicts that changed between tries (record each reason in VERIFICATION.txt): {len(changed)}: ' + '; '.join(changed))
    lines += pseudo_apk_lines(runs, pseudo_steps)
    lines += closing_lines(merged)
    missing = [r['step'] for r in merged if r['status'] == 'no-verdict']
    if missing: lines.append(f'Without a verdict in any run (neither a pass nor a fail): {len(missing)}: ' + ', '.join(missing))
    out.mkdir(parents=True, exist_ok=True)
    (out / 'summary.json').write_text(json.dumps(merged, indent=2) + '\n')
    (out / 'merge.txt').write_text('\n'.join(lines) + '\n')
    print('\n'.join(lines))
    return 3 if missing else 1 if any(r['status'] == 'failed' for r in merged) else 0


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--adb')
parser.add_argument('--serial')
parser.add_argument('--app', type=Path)
parser.add_argument('--runner', type=Path)
parser.add_argument('--out', type=Path)
parser.add_argument('--only', action='append', help='step name (repeatable)')
parser.add_argument('--census', action='store_true', help='gather every step\'s text census into <out>/census/ for tools/l10n/census_diff.py (sweep the base APK twice, the head once)')
parser.add_argument('--pseudo-app', type=Path, help='the pseudo-locale APK for the en-XA and ar-XB locale-* steps; its classes.dex must equal --app\'s')
parser.add_argument('--list', action='store_true', help='print the steps and exit')
parser.add_argument('--merge', action='store_true', help='merge the RUN_DIR folders of a split sweep into --out (no emulator; see Split sweeps above)')
parser.add_argument('runs', nargs='*', type=Path, metavar='RUN_DIR', help='with --merge: the --out folder of each run')
args = parser.parse_args()
missing = uncovered()
if missing:
    raise SystemExit('Not covered by the release sweep: ' + ', '.join(missing) + '. Add a step for each.')
if args.list:
    for step in STEPS: print(step['name'])
    for name, why in EXCLUDED.items(): print(f'(excluded) {name}: {why}')
    for name, where in SUBSUMED.items(): print(f'(subsumed) {name}: by {where}')
    raise SystemExit(0)
if args.runs and not args.merge: parser.error('run folders are read only with --merge')
if args.merge:
    if args.out is None: parser.error('--merge needs --out')
    raise SystemExit(merge(args.out, args.runs))
for flag in ('adb', 'serial', 'app', 'runner', 'out'):
    if getattr(args, flag) is None: parser.error(f'--{flag} is required')
if not re.fullmatch(r'emulator-\d+', args.serial):
    parser.error('An explicit emulator serial is required; physical devices are refused')
for flag in ('app', 'runner', 'pseudo_app'):
    if getattr(args, flag) is not None and not getattr(args, flag).is_file():
        parser.error(f'--{flag.replace("_", "-")} {getattr(args, flag)} is not a file')
names = {step['name'] for step in STEPS}
for name in args.only or []:
    if name not in names: parser.error(f'Unknown step {name}; see --list')
# The run's own copies: every step installs these, and summary.json names their SHA-256, so a rebuild into
# --app's, --runner's or --pseudo-app's path while the sweep runs changes neither what is installed nor what is recorded.
copies = args.out / 'apks'
copies.mkdir(parents=True, exist_ok=True)
for flag, name in (('app', 'app'), ('runner', 'runner'), ('pseudo_app', 'pseudo')):
    if getattr(args, flag) is None: continue
    copy = copies / f'{name}.apk'
    if getattr(args, flag).resolve() != copy.resolve(): shutil.copyfile(getattr(args, flag), copy)
    setattr(args, flag, copy)


def dex_hash(apk):
    import zipfile
    with zipfile.ZipFile(apk) as archive:
        return hashlib.sha256(archive.read('classes.dex')).hexdigest()


if args.pseudo_app:
    if dex_hash(args.pseudo_app) != dex_hash(args.app):
        parser.error('--pseudo-app has a different classes.dex from --app; build both with the same build.sh run (VOLT_PSEUDO_LOCALES=1)')
prefix = [args.adb, '-s', args.serial]


def sdk_tool(name):
    """The newest build-tools' name in the SDK beside --adb (<sdk>/platform-tools/adb), else ANDROID_HOME or ANDROID_SDK_ROOT."""
    roots = [Path(args.adb).resolve().parent.parent] + [Path(os.environ[v]) for v in ('ANDROID_HOME', 'ANDROID_SDK_ROOT') if os.environ.get(v)]
    for root in roots:
        found = sorted((root / 'build-tools').glob('*/' + name), key=lambda p: [int(x) if x.isdigit() else -1 for x in re.split(r'[.-]', p.parent.name)])
        if found: return found[-1]
    return None


def tool_output(*command):
    try: return subprocess.run([str(value) for value in command], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120).stdout
    except (OSError, subprocess.SubprocessError): return ''


def apk_identity():
    """What every summary.json record names (see the module docstring); fields the SDK's tools can't read are left out."""
    identity = dict(app_sha256=hashlib.sha256(args.app.read_bytes()).hexdigest(), runner_sha256=hashlib.sha256(args.runner.read_bytes()).hexdigest())
    if args.pseudo_app: identity['pseudo_app_sha256'] = hashlib.sha256(args.pseudo_app.read_bytes()).hexdigest()
    aapt2, apksigner = sdk_tool('aapt2'), sdk_tool('apksigner')
    badging = tool_output(aapt2, 'dump', 'badging', args.app) if aapt2 else ''
    package = next((line for line in badging.splitlines() if line.startswith('package:')), '')
    name, code = re.search(r" versionName='([^']*)'", package), re.search(r" versionCode='(\d+)'", package)
    if name and code: identity.update(app_version_name=name.group(1), app_version_code=int(code.group(1)))
    for key, apk in (('app', args.app), ('runner', args.runner)):
        cert = re.search(r'Signer #1 certificate SHA-256 digest: ([0-9a-f]{64})', tool_output(apksigner, 'verify', '--print-certs', apk)) if apksigner else None
        if cert: identity[f'{key}_cert_sha256'] = cert.group(1)
    return identity


RUN = dict(apk_identity(), sweep_started=round(time.time(), 3))


def adb(*values, check=True, timeout=240):
    result = subprocess.run(prefix + list(values), text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)
    if check and result.returncode: raise RuntimeError(result.stdout)
    return result.stdout


if adb('shell', 'getprop', 'ro.kernel.qemu').strip() != '1' or adb('shell', 'getprop', 'sys.boot_completed').strip() != '1':
    raise SystemExit('A booted disposable emulator is required')
# English pin: the steps assert English text, and the census compares English. Volt follows the system
# language (System default), so the emulator itself must be en-US.
SYSTEM_LOCALE = adb('shell', 'getprop', 'persist.sys.locale').strip() or adb('shell', 'getprop', 'ro.product.locale').strip()
if SYSTEM_LOCALE != 'en-US':
    raise SystemExit(f'The emulator\'s system language is {SYSTEM_LOCALE or "unknown"}; set it to English (United States) first')
SDK = int(adb('shell', 'getprop', 'ro.build.version.sdk').strip() or 0)
args.out.mkdir(parents=True, exist_ok=True)
if args.census:
    # census_diff.py reads this to refuse base runs of different app APKs (HEAD passed as a base by
    # mistake would turn every change into a volatile record) and runs with different test APKs.
    (args.out / 'census').mkdir(exist_ok=True)
    (args.out / 'census' / 'sweep.json').write_text(json.dumps(dict(
        format='volt-census-sweep-v1', app_sha256=RUN['app_sha256'], runner_sha256=RUN['runner_sha256'], only=args.only or []), indent=2) + '\n')


# A system error dialog's window title names the stalled process; a crash dialog also has focus.
ERROR_DIALOG = re.compile(r'Window\{\S+ u\d+ Application (?:Not Responding|Error): ([\w.:]+)\}')
# Its own buttons, by locale-independent ID: Wait for a stalled app, Close for a crashed one.
DIALOG_BUTTON = re.compile(r'resource-id="android:id/aerr_(wait|close)"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')


def clear_error_dialogs():
    """Answer dialogs shown before they were hidden (boot, or between steps) as a person would.

    Pressing the dialog's own button works for every owner; the persistent System UI ignores force-stop."""
    for _ in range(10):
        owners = set(ERROR_DIALOG.findall(adb('shell', 'dumpsys', 'window', 'windows')))
        if not owners: return
        dump = adb('shell', 'f=/data/local/tmp/volt-sweep-ui.xml; uiautomator dump $f >/dev/null && cat $f; rm -f $f', check=False)
        buttons = sorted(DIALOG_BUTTON.findall(dump), key=lambda button: button[0] != 'wait')
        if buttons:
            left, top, right, bottom = map(int, buttons[0][1:])
            adb('shell', 'input', 'tap', str((left + right) // 2), str((top + bottom) // 2))
        time.sleep(1)
    raise RuntimeError('System error dialogs would not close: ' + ', '.join(sorted(owners)))


def anrs_since(mark):
    lines = adb('shell', f"logcat -d -b events -t '{mark}'", check=False).splitlines()
    return [line.split(' I am_anr  : ', 1)[1][:200] for line in lines if ' I am_anr  : ' in line]


def running_seconds(process):
    pids = adb('shell', 'pidof', process, check=False).split()
    clock = adb('shell', 'ps', '-o', 'ETIME=', '-p', pids[0], check=False).split() if pids else []
    if not clock or not re.fullmatch(r'(\d+-)?[\d:]+', clock[0]): return 0
    days, _, clock = clock[0].rpartition('-'); seconds = 0
    for part in clock.split(':'): seconds = seconds * 60 + int(part)
    return seconds + int(days or 0) * 86400


def await_settled(quiet=60, limit=600):
    """sys.boot_completed comes minutes before a fresh emulator has started its services: four emulators booted
    together logged System UI, keyboard and Play services startup ANRs for about three minutes (one restarted
    its system server), and steps run then found no keyboard. Startup ANRs fire within ~20 s, so begin once
    System UI and the selected keyboard have each run for a minute and no other app has stopped responding
    in that minute; a service still missing counts as unsettled. After the limit, say so and run anyway."""
    end = time.monotonic() + limit
    while True:
        try:
            now = int(adb('shell', 'date', '+%s').strip())
            recent = [anr for anr in anrs_since(f'{now - quiet}.000') if PKG not in anr]
            ime = adb('shell', 'settings', 'get', 'secure', 'default_input_method').strip().partition('/')[0]
            young = [name for name in ('com.android.systemui', ime) if name not in ('', 'null') and running_seconds(name) < quiet]
        except (RuntimeError, ValueError) as error: recent, young = [f'{type(error).__name__}: {error}'.strip()[:200]], []
        if not recent and not young: return
        if time.monotonic() > end:
            print(f'{args.serial} not settled after {limit} s: ' + '; '.join(recent[-2:] + [name + ' just started' for name in young]), flush=True)
            return
        time.sleep(5)


def fresh(grant, app=None):
    for package in (PKG + '.tests', PKG): adb('uninstall', package, check=False)
    adb('install', '--no-incremental', str((app or args.app).resolve())); adb('install', '--no-incremental', str(args.runner.resolve()))
    # English reset: no per-app language survives into a step (API 33+; uninstalling already clears it below).
    if SDK >= 33: adb('shell', f"cmd locale set-app-locales {PKG} --locales ''", check=False)
    for permission in grant: adb('shell', 'pm', 'grant', PKG, 'android.permission.' + permission, check=False)


def gather_census(step_name):
    """Copies a step's census files into <out>/census/<step>/; returns (screens, problems).

    A problem is a census that could not be taken or a screenshot with no census beside it (a helper
    that does not call TextCensus.write, or a runner that does not pull the census files). A
    <name>.census-skip.txt (TextCensus.skip, for a render that holds no text) stands in for the
    census and counts no screen.
    """
    source, target = args.out / step_name, args.out / 'census' / step_name
    screens, errors = 0, []
    if not source.is_dir(): return screens, errors
    for path in sorted(source.rglob('*')):
        if path.name.endswith('.census.tsv') or path.name.endswith('.census-error.txt'):
            destination = target / path.relative_to(source); destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(path, destination)
            if path.name.endswith('.census.tsv'): screens += 1
            else: errors.append(f'{path.relative_to(source)}: {path.read_text(errors="replace").strip()[:200]}')
        elif path.suffix == '.png':
            stem = path.with_suffix('')
            if not any(stem.with_name(stem.name + s).exists() for s in ('.census.tsv', '.census-error.txt', '.census-skip.txt')):
                errors.append(f'{path.relative_to(source)}: no census beside this screenshot')
    return screens, errors


def run_step(step):
    if step['kind'] == 'runner':
        command = [sys.executable, '-I', str(HERE / step['script']), '--adb', args.adb, '--serial', args.serial,
                   '--app', str(args.app), '--runner', str(args.runner), '--out', str(args.out / step['name'])] + step['extra']
        result = subprocess.run(command, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=7200)
        return result.returncode == 0, result.stdout
    if step['pseudo'] and not args.pseudo_app:
        return True, 'skipped: give --pseudo-app (build/pseudo/volt-pseudo.apk) to run the pseudo-locale checks'
    if step['size']:
        w, h = map(int, step['size'].split('x'))
        adb('shell', 'wm', 'density', '480'); adb('shell', 'wm', 'size', f'{w * 3}x{h * 3}')
    if step['hidden_api']: adb('shell', 'settings', 'put', 'global', 'hidden_api_policy', '1')
    try:
        fresh(step['grant'], args.pseudo_app if step['pseudo'] else None)
        output = adb('shell', 'am', 'instrument', '-w', '-r', *step['extra'], f'{PKG}.tests/{step["cls"]}', check=False, timeout=1800)
    finally:
        # Screenshots live in the app's files; keep them (failures too) before the next install removes them.
        destination = args.out / step['name']; destination.mkdir(parents=True, exist_ok=True)
        adb('pull', f'/sdcard/Android/data/{PKG}/files', str(destination), check=False, timeout=600)
        if step['hidden_api']: adb('shell', 'settings', 'delete', 'global', 'hidden_api_policy', check=False)
        if step['size']: adb('shell', 'wm', 'size', 'reset', check=False); adb('shell', 'wm', 'density', 'reset', check=False)
    passed = 'result=PASS' in output and 'result=FAIL' not in output and 'INSTRUMENTATION_FAILED' not in output and 'Process crashed' not in output
    return passed, output


await_settled()
adb('shell', 'cmd', 'bluetooth_manager', 'disable')
adb('shell', 'settings', 'delete', 'global', 'hidden_api_policy', check=False)
hide_dialogs = adb('shell', 'settings', 'get', 'global', 'hide_error_dialogs').strip()
STORE = 'com.android.vending'
store_enabled = f'package:{STORE}' in adb('shell', 'pm', 'list', 'packages', '-e', STORE).split()
heads_up = adb('shell', 'settings', 'get', 'global', 'heads_up_notifications_enabled').strip()
animator = adb('shell', 'settings', 'get', 'global', 'animator_duration_scale').strip()
# Put back as found at the end, as each runner does (a step that changes it puts back what it found too).
font = adb('shell', 'settings', 'get', 'system', 'font_scale').strip()
if animator not in ('', 'null', '1', '1.0'):
    print(f'animator_duration_scale was {animator} on {args.serial}: every step runs at 1, and {animator} is put back at the end', flush=True)


def animations_on():
    adb('shell', 'settings', 'put', 'global', 'animator_duration_scale', '1', check=False)


def font_default():
    """Every step starts at font scale 1. Runners put back the scale they found, so a runner stopped at its timeout
    (its finally never ran) would otherwise hand its last case's scale to every later step."""
    adb('shell', 'settings', 'put', 'system', 'font_scale', '1.0', check=False)


results = []
try:
    # Android then kills an app that stops responding instead of showing a focus-taking dialog.
    adb('shell', 'settings', 'put', 'global', 'hide_error_dialogs', '1')
    if store_enabled:
        adb('shell', 'pm', 'disable-user', '--user', '0', STORE)
        print(f'Play Store disabled on {args.serial} for the sweep; re-enable with: adb -s {args.serial} shell pm enable {STORE}', flush=True)
    adb('shell', 'settings', 'put', 'global', 'heads_up_notifications_enabled', '0')
    for step in STEPS:
        if args.only and step['name'] not in args.only: continue
        started = time.monotonic()
        mark = adb('shell', "date '+%m-%d %H:%M:%S.000'").strip()
        try: await_settled(); clear_error_dialogs(); animations_on(); font_default(); passed, output = run_step(step)
        except Exception as error: passed, output = False, f'{type(error).__name__}: {error}'
        if not passed:
            try: output += ''.join(f'\nANR during step: {anr}' for anr in anrs_since(mark))
            except Exception as error: output += f'\nANR log unavailable: {error}'
        (args.out / f'{step["name"]}.txt').write_text(output)
        report_only = step.get('report_only', False)
        detail = ' '.join(re.findall(r'(?:assertions|checks|check_count|screens|unextracted|glued|unfilled|fit_problems|direction_problems|truncated_tiles)=\d+', output)[:9])
        if output.startswith('skipped:'): detail = output
        error = re.search(r'error=(.{0,240})', output)
        if report_only: status = 'skipped' if output.startswith('skipped:') else 'reported' if passed else 'did-not-finish'
        else: status = 'passed' if passed else 'failed'
        result = dict(step=step['name'], status=status, seconds=round(time.monotonic() - started))
        label = STATUS_LABEL[status]
        if report_only: result['report_only'] = True
        else: result['passed'] = passed
        result.update(RUN)
        # Report-only locale steps are not English, so they never join the G7 census.
        if args.census and not report_only:
            screens, census_errors = gather_census(step['name'])
            result['census_screens'], result['census_errors'] = screens, census_errors
            detail += f' census={screens}' + (f' census_errors={len(census_errors)}' if census_errors else '')
            if not screens: detail += ' (no screenshots: this step proves nothing for G7)'
        results.append(result)
        print(f'{step["name"]}: {label} {detail}' + ('' if passed or not error else f' :: {error.group(1)}'), flush=True)
finally:
    for package in (PKG + '.tests', PKG): adb('uninstall', package, check=False)
    adb('shell', 'wm', 'size', 'reset', check=False); adb('shell', 'wm', 'density', 'reset', check=False)
    if font in ('', 'null'): adb('shell', 'settings', 'delete', 'system', 'font_scale', check=False)
    else: adb('shell', 'settings', 'put', 'system', 'font_scale', font, check=False)
    # A setting found unset stays at an explicit 1: deleting it keeps Android's in-memory scale, and
    # Android applies a put asynchronously, so a delete straight after putting 1 could still keep a 0.
    if animator in ('', 'null', '1', '1.0'): animations_on()
    else: adb('shell', 'settings', 'put', 'global', 'animator_duration_scale', animator, check=False)
    if heads_up in ('', 'null'): adb('shell', 'settings', 'delete', 'global', 'heads_up_notifications_enabled', check=False)
    else: adb('shell', 'settings', 'put', 'global', 'heads_up_notifications_enabled', heads_up, check=False)
    if hide_dialogs in ('', 'null'): adb('shell', 'settings', 'delete', 'global', 'hide_error_dialogs', check=False)
    else: adb('shell', 'settings', 'put', 'global', 'hide_error_dialogs', hide_dialogs, check=False)
    (args.out / 'summary.json').write_text(json.dumps(results, indent=2) + '\n')
print('\n'.join(closing_lines(results)))
if args.census:
    census_errors = [f'{r["step"]}/{e}' for r in results for e in r.get('census_errors', [])]
    empty = [r['step'] for r in results if 'census_screens' in r and not r['census_screens']]
    print(f'census: {sum(r.get("census_screens", 0) for r in results)} screen(s) in {args.out / "census"}'
          + (f'; {len(census_errors)} problem(s): ' + '; '.join(census_errors[:5]) if census_errors else '')
          + (f'; no census from {len(empty)} step(s) (G7 covers nothing there): ' + ', '.join(empty) if empty else ''))
raise SystemExit(1 if any(r['status'] == 'failed' for r in results) else 0)
