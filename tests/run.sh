#!/usr/bin/env bash
# Pure Java tests: no Android SDK, phone, internet connection, or signing key.
set -euo pipefail
umask 077
TEST_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$TEST_DIR/../build.sh"
navee_find_java
TEST_BUILD_DIR="$NAVEE_BUILD_DIR/core-tests"
# The suites' temporary folders (Files.createTempDirectory, File.createTempFile) go in one folder
# for this run, which is removed when the run ends, pass or fail; otherwise each run leaves
# thousands behind. VOLT_KEEP_TEST_TMP=1 keeps it, to look at after a failure.
TEST_TMP="$(mktemp -d "${TMPDIR:-/tmp}/volt-core-tests.XXXXXX")"
TEST_SHM_TMP=""
SITE_TEST_PID=""
remove_test_tmp() {
    # A run that stops early (a failed suite) also stops the homepage suite running beside it (below).
    [[ -z "$SITE_TEST_PID" ]] || kill "$SITE_TEST_PID" 2>/dev/null || true
    if [[ "${VOLT_KEEP_TEST_TMP:-}" == 1 ]]; then
        echo "Kept the tests' temporary files: $TEST_TMP${TEST_SHM_TMP:+ and $TEST_SHM_TMP}" >&2
    else
        rm -rf -- "$TEST_TMP" ${TEST_SHM_TMP:+"$TEST_SHM_TMP"}
    fi
}
trap remove_test_tmp EXIT
java() { command java -Djava.io.tmpdir="$TEST_TMP" "$@"; }
# The homepage suite (about two minutes on a CI runner) reads only site/ and a few repository files and builds in
# its own temporary folders, so it runs beside the Java suites. Its output is printed, and its result checked, where
# it used to run, near the end; a failure still fails this script.
SITE_TEST_LOG="$TEST_TMP/site-homepage-test.log"
if [[ "${VOLT_COMPILE_ONLY:-}" != 1 ]]; then
    python3 -I "$TEST_DIR/site-homepage-test.py" >"$SITE_TEST_LOG" 2>&1 &
    SITE_TEST_PID=$!
fi
rm -rf -- "$TEST_BUILD_DIR/classes"
mkdir -p "$TEST_BUILD_DIR/classes"
sources=()
for name in ChargeScheduleController ChargeScheduleTest ChargerDetection Protocol Telemetry ScooterCommands OwnerIdentityParser RideStore RideArchive PhoneRideStore DashboardLayout BatteryCapacityEstimate LearnedRangeEstimate ChargingEstimate OwnerCaptureEngine ScooterSimulation QuickAccessActions DisplayTemperature GaugeScaleInput RangeFollowPolicy RideChartData RegenInference ChartScale ChargeSessionStore ChargeEstimateHistory ChargeChartData StatsFavouriteOrder AppDataArchive BackupExportCache ConnectionFeedbackState ChargeRecoveryPolicy ConnectionEventLog LockSliderGeometry ChartAxisLayout ChargeTraceDetail; do
    sources+=("$APP_DIR/src/com/jjricks/volt/$name.java" "$TEST_DIR/${name}Test.java")
done
sources+=("$APP_DIR/src/com/jjricks/volt/Ut5MaxStockVoltageReference.java" "$TEST_DIR/StockStartupReferenceTest.java" "$TEST_DIR/StockVoltageReferenceTest.java" "$TEST_DIR/StockVoltageReplayTrace.java" "$TEST_DIR/StockVoltageReplayTest.java" "$TEST_DIR/DualChargerEstimateTest.java" "$APP_DIR/src/com/jjricks/volt/Ut5MaxFastChargeReference.java" "$TEST_DIR/Ut5MaxFastChargeReferenceTest.java" "$APP_DIR/src/com/jjricks/volt/ChargeTaperMatcher.java" "$TEST_DIR/StockChargeHoldoutTrace.java" "$TEST_DIR/ChargeTaperMatcherTest.java" "$APP_DIR/src/com/jjricks/volt/OwnerCaptureProcess.java" "$APP_DIR/src/com/jjricks/volt/Ut5MaxStockChargeReference.java" "$APP_DIR/src/com/jjricks/volt/ChargeReferenceGate.java" "$TEST_DIR/CompletedChargeEstimateTest.java" "$TEST_DIR/StitchedChargeEstimateTest.java" "$APP_DIR/src/com/jjricks/volt/LearnedCurveChart.java" "$TEST_DIR/LearnedCurveChartTest.java" "$TEST_DIR/ChargeJumpRecordings.java" "$TEST_DIR/LearnedJumpTest.java" "$TEST_DIR/ChargeJumpEstimatesTest.java" "$TEST_DIR/LearnNormalTemperatureTest.java" "$APP_DIR/src/com/jjricks/volt/UsableCapacity.java" "$TEST_DIR/UsableCapacityTest.java" "$APP_DIR/src/com/jjricks/volt/FinishAllowance.java" "$TEST_DIR/FinishAllowanceTest.java" "$TEST_DIR/PlugInCatchUpTest.java" "$TEST_DIR/StockChargeReferenceTest.java" "$TEST_DIR/ChargeReferenceGateTest.java")
sources+=( )
# Compile the actual Android coordinator against test-only binding and preferences APIs.
# These stubs are confined to this test output and never enter the Android build.
for source in "$TEST_DIR"/shizuku-stubs/android/content/*.java \
              "$TEST_DIR"/shizuku-stubs/android/content/pm/*.java \
              "$TEST_DIR"/shizuku-stubs/android/os/*.java \
              "$TEST_DIR"/shizuku-stubs/rikka/shizuku/*.java \
              "$TEST_DIR"/shizuku-stubs/com/jjricks/volt/*.java; do
    sources+=("$source")
done
sources+=("$APP_DIR/src/com/jjricks/volt/ShizukuCaptureClient.java" "$TEST_DIR/ShizukuCaptureClientTest.java")
# Route speed colours (depends on PhoneRideStore and RideStore above).
sources+=("$APP_DIR/src/com/jjricks/volt/RouteSpeedScale.java" "$TEST_DIR/RouteSpeedScaleTest.java")
# The iPhone's phone journal (tests/fixtures/ios-phone-ride) read by PhoneRideStore.
sources+=("$TEST_DIR/IosPhoneJournalTest.java")
# Lock slider motion trail.
sources+=("$APP_DIR/src/com/jjricks/volt/LockSliderTrail.java" "$TEST_DIR/LockSliderTrailTest.java")
# The lock switch's locked thumb and padlock, seen on both themes' bars (light theme: white on white before 2.0.7).
sources+=("$APP_DIR/src/com/jjricks/volt/LockThumbInk.java" "$TEST_DIR/LockThumbInkTest.java")
# The emulator validations' hold on the never-ending animations: off by default, and no way in from the app.
sources+=("$APP_DIR/src/com/jjricks/volt/EndlessMotion.java" "$TEST_DIR/EndlessMotionTest.java")
# Lock taps held from the connection haptic until the scooter takes writes.
sources+=("$APP_DIR/src/com/jjricks/volt/LockTapQueue.java" "$TEST_DIR/LockTapQueueTest.java")
# The short-ride bar's Undo ignores taps for 500 ms after it appears (owner, Dec 10 2026), and notes each Undo.
sources+=("$APP_DIR/src/com/jjricks/volt/ShortRideUndoGuard.java" "$TEST_DIR/ShortRideUndoGuardTest.java")
# The lock is honest (owner, Dec 10 2026): a waiting lock change says Updating… in the confirmed colours until the readback.
sources+=("$APP_DIR/src/com/jjricks/volt/LockWaitLook.java" "$TEST_DIR/LockWaitLookTest.java")
# A control waiting on the scooter: its spinner after 1 s, until confirmed, timed out or dropped (PendingControl).
sources+=("$APP_DIR/src/com/jjricks/volt/PendingControl.java" "$TEST_DIR/PendingControlTest.java")
# Riding mode core: layouts, live values, gauge smoothing, storage and burn-in drift (riding-mode plan, PR 1).
for name in RidingLayout RidingValues GaugeSmoother RidingConfig PowerSign RidingPowerCue; do sources+=("$APP_DIR/src/com/jjricks/volt/$name.java" "$TEST_DIR/${name}Test.java"); done
sources+=("$APP_DIR/src/com/jjricks/volt/RidingBurnIn.java")
# Riding mode's chip row: which chips fit, and at which compact rung.
sources+=("$APP_DIR/src/com/jjricks/volt/RidingChipFit.java" "$TEST_DIR/RidingChipFitTest.java")
# Riding mode and the phone's volume buttons: which key events it keeps, the held-button offer, the setting's backup and the
# volume slider's label ladder (RidingVolumeKeys; the session holds its offer, so every RidingSession list needs it).
sources+=("$APP_DIR/src/com/jjricks/volt/RidingVolumeKeys.java" "$APP_DIR/src/com/jjricks/volt/TileRung.java" "$TEST_DIR/RidingVolumeKeysTest.java")
# GPS accuracy (owner, Nov 12): the ride graph's line and riding mode's reading.
sources+=("$APP_DIR/src/com/jjricks/volt/GpsAccuracy.java" "$TEST_DIR/GpsAccuracyTest.java")
# Riding mode's reading names in a group: icons for all or names for all, by one rule (Halo's strip and readings).
sources+=("$APP_DIR/src/com/jjricks/volt/RidingNameGroup.java" "$TEST_DIR/RidingNameGroupTest.java")
# Wide layout or phone layout: window width over text scale (WideLayout).
sources+=("$APP_DIR/src/com/jjricks/volt/WideLayout.java" "$TEST_DIR/WideLayoutTest.java")
# A fold, an unfold or a rotation keeps what the page holds open (KeptPlace; 2.0.5).
sources+=("$APP_DIR/src/com/jjricks/volt/KeptPlace.java" "$TEST_DIR/KeptPlaceTest.java")
# Icon labels: a centred label's text centres on the whole label, never at the cost of its text (IconLabelBalance).
sources+=("$APP_DIR/src/com/jjricks/volt/IconLabelBalance.java" "$TEST_DIR/IconLabelBalanceTest.java")
# Hub pages: the page tree, legacy ids, and MainActivity's page stack (hub layout plan, PR 1).
sources+=("$APP_DIR/src/com/jjricks/volt/HubPages.java" "$TEST_DIR/HubPagesTest.java" "$APP_DIR/src/com/jjricks/volt/HubNav.java" "$TEST_DIR/HubNavTest.java")
# Home model: Home style and its seed, the top area's height, moments and Clean's quick actions (hub layout plan, PR 6),
# the What's new sheet's bundled release notes (part 9) and Settings' rows (part 11),
# and the wide Clean Home's pane split (part 13).
for name in HomeStyle TopArea HomeMoment HomeQuickActions WhatsNewNotes SettingsRows HubSplit HubServiceFit PageColumn; do sources+=("$APP_DIR/src/com/jjricks/volt/$name.java" "$TEST_DIR/${name}Test.java"); done
# What the activity does when an app setting changes, a restore's clear() (null key) included.
sources+=("$APP_DIR/src/com/jjricks/volt/SettingsChange.java" "$TEST_DIR/SettingsChangeTest.java")
# Clean Home's charging view: what shows in its slot as the Layout Plan draws it, nothing dropped (decisions on #383).
sources+=("$APP_DIR/src/com/jjricks/volt/ChargingFit.java" "$TEST_DIR/ChargingFitTest.java")
sources+=("$APP_DIR/src/com/jjricks/volt/ChargeTimeReadings.java")
# Clean Home's animated charging picture (UT5 MAX): its model table, geometry and pulse timing (the contributor's animation, 14 Nov).
sources+=("$APP_DIR/src/com/jjricks/volt/ChargeWireModels.java" "$APP_DIR/src/com/jjricks/volt/ChargeWire.java" "$APP_DIR/src/com/jjricks/volt/ChargeWirePulses.java" "$APP_DIR/src/com/jjricks/volt/ChargeWireComet.java" "$TEST_DIR/ChargeWireTest.java")
# The folded charging pictures and the percentage's shade per picture type (the contributor's charging pictures).
sources+=("$APP_DIR/src/com/jjricks/volt/ChargeFolded.java" "$APP_DIR/src/com/jjricks/volt/ChargePercentShade.java" "$APP_DIR/src/com/jjricks/volt/ChargePictureFit.java" "$TEST_DIR/ChargePictureTest.java")
# Clean Home's round quick actions: columns, circle and one short name on one line (decisions on #383, part 8b).
sources+=("$APP_DIR/src/com/jjricks/volt/QuickActionLayout.java" "$TEST_DIR/QuickActionLayoutTest.java")
# Clean Home's header: 48 dp targets at about the mock-up's height, the name smaller before it wraps (part 8b).
sources+=("$APP_DIR/src/com/jjricks/volt/CleanHeaderFit.java" "$TEST_DIR/CleanHeaderFitTest.java")
sources+=("$APP_DIR/src/com/jjricks/volt/ChargeBarDrag.java" "$TEST_DIR/ChargeBarDragTest.java")
# The dock's All sheet that follows a finger: its springs, release decision and rubber band (DragSheet, owner Nov 15).
sources+=("$APP_DIR/src/com/jjricks/volt/SheetSpring.java" "$TEST_DIR/SheetSpringTest.java" "$APP_DIR/src/com/jjricks/volt/SheetMorph.java" "$TEST_DIR/SheetMorphTest.java" "$APP_DIR/src/com/jjricks/volt/SheetCover.java" "$TEST_DIR/SheetCoverTest.java")
# Just back's tiles: names and values take the first rung that fits whole (part 9, council early review).
sources+=("$APP_DIR/src/com/jjricks/volt/TileFit.java" "$TEST_DIR/TileFitTest.java")
# A subject page's banner: its pill's label whole, the pill under the words when their longest word no longer fits beside it.
sources+=("$APP_DIR/src/com/jjricks/volt/ActionBannerFit.java" "$TEST_DIR/ActionBannerFitTest.java")
# A wrapping selector's rows and columns: Data's section tabs, the lights' patterns and Rides' colours keep every name whole.
sources+=("$APP_DIR/src/com/jjricks/volt/SelectorWrap.java" "$TEST_DIR/SelectorWrapTest.java")
# Just back as the Layout Plan draws it: average speed from distance and time, the signed battery change, the
# distance's size and the route giving way first (the contributor's decisions on #383, part 9).
sources+=("$APP_DIR/src/com/jjricks/volt/JustBackFit.java" "$TEST_DIR/JustBackFitTest.java")
# A finished ride's average speed, one rule for Just back and the ride's page and compare sheet on Rides (RideStore above).
sources+=("$APP_DIR/src/com/jjricks/volt/RideAverages.java" "$TEST_DIR/RideAveragesTest.java")
# Reading tiles: the last tile spans a part-filled row (ReadingSpan).
sources+=("$APP_DIR/src/com/jjricks/volt/ReadingSpan.java" "$TEST_DIR/ReadingSpanTest.java")
# Scooter tab menu layout: order, hiding and its backup rule (scooter-menu-edit plan, PR 1).
sources+=("$APP_DIR/src/com/jjricks/volt/ScooterMenuLayout.java" "$TEST_DIR/ScooterMenuLayoutTest.java")
# Hub subjects: which scooter rows each page shows, and the subjects' summaries (hub layout plan, PR 3).
sources+=("$APP_DIR/src/com/jjricks/volt/ControlsPages.java" "$TEST_DIR/ControlsPagesTest.java" "$APP_DIR/src/com/jjricks/volt/HubSummaries.java" "$TEST_DIR/HubSummariesTest.java")
# Hub routes: where each saved Quick access id leads once the quick-access sheets are gone (hub layout plan, PR 4).
sources+=("$APP_DIR/src/com/jjricks/volt/HubRoutes.java" "$TEST_DIR/HubRoutesTest.java")
# The Ride page's tiles and recent rides, and Battery & charging's summary card, charge track, rows and HISTORY bars (the owner's Layout Plan).
sources+=("$APP_DIR/src/com/jjricks/volt/RideRecordTile.java" "$APP_DIR/src/com/jjricks/volt/ChargeTrackShape.java" "$APP_DIR/src/com/jjricks/volt/BatterySummaryFit.java" "$APP_DIR/src/com/jjricks/volt/ChargeHistoryBars.java" "$APP_DIR/src/com/jjricks/volt/PageRows.java" "$TEST_DIR/HubPageTilesTest.java")
# The shortcut picker's sections, first open section, search and availability; the Charge alerts shortcut's value.
sources+=("$APP_DIR/src/com/jjricks/volt/ShortcutPicker.java" "$TEST_DIR/ShortcutPickerTest.java")
# Ride and Data as subjects: the moved switches keep their keys and defaults (hub layout plan, PR 5).
sources+=("$TEST_DIR/HubRideDataTest.java")
# Email to Volt: which refusal of the charge export is worth a toast (council review of #396).
sources+=("$APP_DIR/src/com/jjricks/volt/ChargeSend.java" "$TEST_DIR/ChargeSendTest.java")
# A drag in ReorderList counts from where the finger is when the row lifts, past the touch slop.
sources+=("$APP_DIR/src/com/jjricks/volt/ReorderDrag.java" "$TEST_DIR/ReorderDragTest.java")
# Ride auto-end policy and its journal/learned-range effects.
for name in RideAutoStopPolicy OffReconnectHold; do
    sources+=("$APP_DIR/src/com/jjricks/volt/$name.java" "$TEST_DIR/${name}Test.java")
done
sources+=("$TEST_DIR/RideAutoStopStoreTest.java")
# Riding mode's Max and Avg, fed from telemetry as readings arrive; and the auto-end count, recoverable with the journal.
sources+=("$APP_DIR/src/com/jjricks/volt/RidingSpeed.java" "$APP_DIR/src/com/jjricks/volt/RideAutoEnds.java" "$TEST_DIR/RideAutoEndsTest.java")
# Whether riding mode shows Home after a lost connection, and which ends of a link count.
sources+=("$APP_DIR/src/com/jjricks/volt/RidingLink.java" "$TEST_DIR/RidingLinkTest.java")
# Saved ride summaries for a fast first Rides open (RideSummaryStore; RideStore and RideArchive are above).
sources+=("$APP_DIR/src/com/jjricks/volt/RideSummaryStore.java" "$TEST_DIR/RideSummaryStoreTest.java")
# Scooter warning codes in ride details, derived from the journal (RideStore.WarningCode).
sources+=("$TEST_DIR/RideWarningCodesTest.java")
# The hardware check's Rides first-open timing helper (android-tests, no Android types).
sources+=("$APP_DIR/android-tests/RidesOpenTiming.java" "$TEST_DIR/RidesOpenTimingTest.java")
# Unified backup: category registry, archive, plan and transaction (pure Java, temporary files only).
for name in BackupRegistry BackupJson BackupProfiles BackupArchive BackupTransaction; do sources+=("$APP_DIR/src/com/jjricks/volt/$name.java"); done
# The restore's progress bar, its worker threads and the lock-free reader its checks use (2.0.9; RideStore reads with it too).
for name in RestoreProgress RestoreWorkers PlainReader; do sources+=("$APP_DIR/src/com/jjricks/volt/$name.java"); done
sources+=("$TEST_DIR/RestoreProgressTest.java")
# Saved scooters Volt can't read (design A, 2.0.8): ScooterProfiles holds them, Back up and the Replace guard read its Set aside.
sources+=("$APP_DIR/src/com/jjricks/volt/ScooterProfiles.java" "$APP_DIR/src/com/jjricks/volt/SetupException.java" "$TEST_DIR/ScooterProfilesTest.java")
for name in BackupRegistryTest BackupTestStore BackupArchiveTest BackupPlanTest BackupTransactionTest; do sources+=("$TEST_DIR/$name.java"); done
# Times each restore pass over a big synthetic backup (run by hand; the 2.0.9 restore progress PR's numbers).
sources+=("$TEST_DIR/RestoreTimingProbe.java")
# A saved backup counts only once read back and checked (2.0.8): damaged copies and refusing providers record nothing.
sources+=("$APP_DIR/src/com/jjricks/volt/BackupSaveCheck.java" "$TEST_DIR/BackupSaveCheckTest.java")
# Charge recordings as a compressed rotating buffer: budget, rotation, compression, recovery and the plain backup round trip.
sources+=("$TEST_DIR/ChargeRecordingBudgetTest.java")
# Range at this pace while Volt is still learning (riding mode's "?"): why, the shortfall, rings, the seen flag's backup.
sources+=("$APP_DIR/src/com/jjricks/volt/RangeLearning.java" "$TEST_DIR/RangeLearningTest.java")
# Faster live readings (Lab): the 0x71 speed layout, the read scheduler and its guards, riding mode's shown speed, the backup.
sources+=("$APP_DIR/src/com/jjricks/volt/FastSpeedReads.java" "$TEST_DIR/FastSpeedReadsTest.java")
# Faster live power: the 0x72 voltage and current between the pushes, alternating with the 0x71 read; riding mode's shown power.
sources+=("$APP_DIR/src/com/jjricks/volt/FastPowerReads.java" "$TEST_DIR/FastPowerReadsTest.java")
# Its automatic check per scooter (FastVerify): verdicts on synthesized rides, the stored record, the switch's default.
sources+=("$APP_DIR/src/com/jjricks/volt/FastVerify.java" "$TEST_DIR/FastVerifyTest.java")
# Report diagnostics' charging evidence (fuller diagnostics, part 1); uses the compat suites' CommandLog.
sources+=("$APP_DIR/src/com/jjricks/volt/ChargeEvidence.java" "$TEST_DIR/ChargeEvidenceTest.java")
# Report diagnostics, part 2: the settings allow-list, this connection's drive modes and power sign (Telemetry above
# feeds them) and the last crash's record (CrashRecord runs with the compat suites).
sources+=("$APP_DIR/src/com/jjricks/volt/DiagnosticsSettings.java" "$APP_DIR/src/com/jjricks/volt/DiagnosticsTally.java")
# Report diagnostics' scooter setup: how the selected scooter's owner key reached Volt (KeyRoute) and a made key's state
# (NewOwnerKey's record); BackupProfiles checks a backup's route word by KeyRoute's shape.
# Diagnostics provider columns: a snapshot's modified time (2.0.5 item 5).
sources+=("$APP_DIR/src/com/jjricks/volt/SnapshotColumns.java" "$TEST_DIR/SnapshotColumnsTest.java")
# A scooter switched off but answering: its words seam (ScooterPowerState runs with the compat suites).
sources+=("$APP_DIR/src/com/jjricks/volt/ScooterOffWords.java")
sources+=("$APP_DIR/src/com/jjricks/volt/KeyRoute.java" "$APP_DIR/src/com/jjricks/volt/NewOwnerKey.java" "$TEST_DIR/KeyRouteTest.java")
# My scooters' NAVEE account number (2.0.8): derived from a key the NAVEE app sent, never for a made key, never logged.
sources+=("$APP_DIR/src/com/jjricks/volt/AccountNumber.java" "$TEST_DIR/AccountNumberTest.java")
# Setup's questions and "Best ways for you" (2.0.8): the ranking, and the connection report's setup record.
sources+=("$APP_DIR/src/com/jjricks/volt/SetupWays.java" "$TEST_DIR/SetupWaysTest.java")
# The Google Play build's Java side: its flag, its update page, its setup routes and its drawings (StoreBuild).
sources+=("$APP_DIR/src/com/jjricks/volt/StoreBuild.java" "$TEST_DIR/PlayBuildTest.java")
# The iPhone parity kit's exporter (reads ProtocolTest's and TelemetryTest's fixtures; run after javac, below).
sources+=("$TEST_DIR/ParityExport.java" "$TEST_DIR/ParityExportCharging.java")
# Every exporter tests/parity-exports.tsv lists (one line per file, sorted: add a line there, not here). Extra sources an
# exporter needs go in their own line below.
while IFS=$'\t' read -r _ target || [[ -n "$target" ]]; do
    [[ -n "$target" ]] && sources+=("$TEST_DIR/${target%.*}.java")
done < <(grep -v '^#' "$TEST_DIR/parity-exports.tsv")
# Widgets Home's cases (ParityExportDashboard) run the real DashboardConfig, with a test-only copy of Android's org.json.
sources+=("$TEST_DIR"/json-stubs/org/json/*.java)
for name in DashboardConfig DashboardLayout DashboardEditHistory DefaultDashboard AllWidgetsDashboard DashboardExampleIds RecorderTap ModelTiles Fmt; do sources+=("$APP_DIR/src/com/jjricks/volt/$name.java"); done
# An unreadable stored dashboard is kept until the rider changes it (DashboardConfig with the backup suites' stores).
sources+=("$TEST_DIR/DashboardConfigKeepTest.java")
# The connection policy's cases (ParityExportConnection) need Android's WorkReasons.
sources+=("$APP_DIR/src/com/jjricks/volt/WorkReasons.java")
# Its range and rides cases (tests/ParityExportRides.java; LiveRangeScenarios, RideText and RangeFigure come from the lists above and below).
sources+=("$TEST_DIR/ParityExportRides.java" "$APP_DIR/src/com/jjricks/volt/RangeSource.java" "$APP_DIR/src/com/jjricks/volt/RideChargeRule.java")
# A ride's details and a comparison (ParityExportRideHistory) say a Saved automatically pill's words.
sources+=("$APP_DIR/src/com/jjricks/volt/RideAutoStopText.java")
# Settings' cases (ParityExportSettings) run the language picker as it is.
sources+=("$APP_DIR/src/com/jjricks/volt/LanguagePicker.java")
# The replay kit's Java side and its synthetic folders (tools/ios/replay-compare.sh).
sources+=("$TEST_DIR/RealDataDigest.java" "$TEST_DIR/RealDataFixtures.java" "$TEST_DIR/IphoneBackupRestore.java")
# Model compatibility suites (separate block to limit merge conflicts with sibling branches).
COMPAT_TESTS=(DeviceDescriptor AdvertisedIdentity StatusFields WireCommands ModelRegistry ScooterPowerState CapabilityResolver MutationGate ReadPolicy DiscoveryCoordinator CompatibilityReport TestJournal GuidedTest ReportInvite ConnectionReport UpdateCheck VersionName DriveModeSurvey NaveeModels IssueReport ModelTiles CommandLog DiagnosticsBundle CrashRecord ProximityFollowUp)
for name in "${COMPAT_TESTS[@]}"; do sources+=("$APP_DIR/src/com/jjricks/volt/$name.java" "$TEST_DIR/${name}Test.java"); done
sources+=("$APP_DIR/src/com/jjricks/volt/FeatureVariant.java" "$APP_DIR/src/com/jjricks/volt/KickStartTry.java" "$TEST_DIR/OemControlsTest.java" "$APP_DIR/src/com/jjricks/volt/OwnerNotes.java" "$TEST_DIR/ExperimentalControlsTest.java")
# Standard-charger pack model (ut5-stock-pack-v6), its generated parity table, charge-age tracking and the averaged current.
for name in Ut5MaxStockPackModel ChargeProgressTracker ChargeMeasureWindow ChargeCurrentAverage; do sources+=("$APP_DIR/src/com/jjricks/volt/$name.java" "$TEST_DIR/${name}Test.java"); done
sources+=("$TEST_DIR/StockPackParity.java")
# High-speed voltage/current taper (ut5-fast-taper-v8) and its owner-charge replay.
sources+=("$APP_DIR/src/com/jjricks/volt/FastChargeTaper.java" "$TEST_DIR/FastChargeTaperTest.java" "$TEST_DIR/FastChargeTaperReplay.java")
# UT5 MAX fast charger: "Charging slowed" and the temperature-aware estimate (ut5-fast-thermal-v10).
sources+=("$APP_DIR/src/com/jjricks/volt/ChargeSlowdown.java" "$TEST_DIR/ChargeSlowdownTest.java")
# "Estimating time left" first: the plug-in hold on the time shown (owner, Nov 23 2026).
sources+=("$APP_DIR/src/com/jjricks/volt/ChargeEstimateHold.java" "$TEST_DIR/ChargeEstimateHoldTest.java")
# Battery alerts (charge level, full, low) for models without a native charge limit; uses the compat suites' resolver.
sources+=("$APP_DIR/src/com/jjricks/volt/ChargeAlertPolicy.java" "$TEST_DIR/ChargeAlertPolicyTest.java")
# Notification spacing under Android's per-app enqueue rate limit.
sources+=("$APP_DIR/src/com/jjricks/volt/NotificationPacer.java" "$TEST_DIR/NotificationPacerTest.java")
# Riding mode's live range: estimator, calm readout and synthetic rides (docs/validation/live-range.md).
sources+=("$APP_DIR/src/com/jjricks/volt/LiveRangeEstimator.java" "$APP_DIR/src/com/jjricks/volt/RangeReadout.java" "$TEST_DIR/LiveRangeScenarios.java" "$TEST_DIR/LiveRangeEstimatorTest.java")
# Maintenance reminders core: manual intervals, the forward-only odometer, due-ness and storage (maintenance plan, PR 1).
for name in MaintenanceDistance MaintenancePolicy MaintenanceStore; do sources+=("$APP_DIR/src/com/jjricks/volt/$name.java" "$TEST_DIR/${name}Test.java"); done
sources+=("$APP_DIR/src/com/jjricks/volt/MaintenanceDefaults.java" "$TEST_DIR/MaintenanceBackupTest.java")
# Settings › Home style's overview readings: catalogue, defaults, each slot, fallback, diagnostics and the backup round trip.
sources+=("$APP_DIR/src/com/jjricks/volt/HomeReadings.java" "$TEST_DIR/HomeReadingsTest.java")
# Keep the scooter on while charging (2.0.7): raise, restore, the rider's change, the write gate, the suggestion, backup.
sources+=("$APP_DIR/src/com/jjricks/volt/KeepOnCharging.java" "$TEST_DIR/KeepOnChargingTest.java")
# The scooter pages' "Limited features on EU models" note: when it applies, its per-scooter dismissal and that dismissal's backup.
sources+=("$APP_DIR/src/com/jjricks/volt/EuModelsNote.java" "$TEST_DIR/EuModelsNoteTest.java")
# The Ride page's riding totals (2.0.7): today, 3 days, this week and this month over the saved rides.
sources+=("$APP_DIR/src/com/jjricks/volt/RideTotals.java" "$APP_DIR/src/com/jjricks/volt/RideTotalsLadder.java" "$TEST_DIR/RideTotalsTest.java")
# One tap for the PIN and proximity switches (2.0.8): the wait for Volt's own PIN read, and where BleController applies it.
sources+=("$APP_DIR/src/com/jjricks/volt/PinReadHold.java" "$TEST_DIR/PinReadHoldTest.java")
# 2.0.8's Ride page: the live chart on a long ride, the Battery temperature line, and the rides list's loading count.
sources+=("$APP_DIR/src/com/jjricks/volt/RideListProgress.java" "$TEST_DIR/RideReadingsTest.java")
# Localization (l10n/README.md): the generated text catalog (T, M, EnglishText, AppLanguages), the Msg
# that M needs, and every tests/l10n/*.sources list. Each line of a list is a repository path to compile
# ("#" starts a comment); every listed tests/l10n/**Test.java then runs from the repository root as
# com.jjricks.volt.<Name>. Like build.sh, all of it waits for the first res/values/strings_*.xml, and a
# batch adds its own .sources file instead of editing this script.
l10n_tests=()
if navee_l10n_active; then
    L10N_GENERATED="$TEST_BUILD_DIR/generated"
    rm -rf -- "$L10N_GENERATED"
    python3 "$APP_DIR/tools/l10n/gen_catalog.py" --res "$APP_DIR/res" --lang "$APP_DIR/l10n/lang" --out "$L10N_GENERATED"
    for name in T M EnglishText AppLanguages; do sources+=("$L10N_GENERATED/com/jjricks/volt/$name.java"); done
    sources+=("$APP_DIR/src/com/jjricks/volt/Msg.java")
    for list in "$TEST_DIR"/l10n/*.sources; do
        [[ -f "$list" ]] || continue
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="${line%%#*}"; line="${line#"${line%%[![:space:]]*}"}"; line="${line%"${line##*[![:space:]]}"}"
            [[ -n "$line" ]] || continue
            [[ -f "$APP_DIR/$line" && "$line" == *.java ]] || { echo "$list: not a Java file in this repository: $line" >&2; exit 1; }
            sources+=("$APP_DIR/$line")
            if [[ "$line" == tests/l10n/*Test.java ]]; then l10n_tests+=("$(basename -- "$line" .java)"); fi
        done < "$list"
    done
fi
# Faster readings in ride recordings (2.0.9: RideStore's FAST rows, the expanded chart's merge). RideStoreFastTest reads the
# Everything export with RideExportEverythingTest's reader (tests/l10n/ride-export-everything.sources).
if navee_l10n_active; then sources+=("$TEST_DIR/RideStoreFastTest.java" "$TEST_DIR/FastRideFixture.java" "$TEST_DIR/RideChartDataFastTest.java" "$APP_DIR/src/com/jjricks/volt/FastRecording.java" "$TEST_DIR/FastRecordingTest.java" "$TEST_DIR/FastRecordingReplayTest.java"); fi
# The iPhone's FAST-row cases (ParityExportRideFast) run FastRecording itself.
sources+=("$APP_DIR/src/com/jjricks/volt/FastRecording.java")
# A list may name a source the lines above already compile; javac rejects a file given twice.
unique_sources=(); seen_sources=$'\n'
for source in "${sources[@]}"; do
    case "$seen_sources" in *$'\n'"$source"$'\n'*) continue ;; esac
    unique_sources+=("$source"); seen_sources+="$source"$'\n'
done
javac --release 8 -encoding UTF-8 -d "$TEST_BUILD_DIR/classes" "${unique_sources[@]}"
# The iPhone parity kit (ios/README.md): Volt's Java output for the frame, reading and model cases that ios/VoltKit
# replays. tests/parity-export.sh rewrites them after a deliberate change (VOLT_PARITY_WRITE=1 stops here).
# VOLT_COMPILE_ONLY=1 stops here: tools/ios/replay-compare.sh needs only the classes.
if [[ "${VOLT_COMPILE_ONLY:-}" == 1 ]]; then exit 0; fi
# The iPhone's text catalog (ios/VoltKit/Sources/VoltKit/Text/Volt.xcstrings.json) is generated from res/values*/strings*.xml and
# ios/Text/strings_ios.xml by tools/l10n/gen_ios_catalog.py; it must match them, as the parity cases must match the Java.
if [[ "${VOLT_PARITY_WRITE:-}" == 1 ]]; then
    python3 -I "$APP_DIR/tools/l10n/gen_ios_catalog.py" --write
    java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ParityExport --write "$APP_DIR/ios/Parity"; exit 0
fi
python3 -I "$APP_DIR/tools/l10n/gen_ios_catalog.py" --check
# No new user-facing English in the iPhone's Swift outside that catalog (ios/Text/english-baseline.tsv only shrinks).
python3 -I "$APP_DIR/tools/l10n/ios_english_check.py"
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ParityExport --check "$APP_DIR/ios/Parity"
for name in ChargeScheduleController ChargeScheduleTest ChargerDetection Protocol Telemetry ScooterCommands OwnerIdentityParser RideStore RideArchive PhoneRideStore DashboardLayout BatteryCapacityEstimate LearnedRangeEstimate ChargingEstimate OwnerCaptureEngine ScooterSimulation QuickAccessActions DisplayTemperature GaugeScaleInput RangeFollowPolicy RideChartData RegenInference ChartScale ChargeSessionStore ChargeEstimateHistory ChargeChartData StatsFavouriteOrder AppDataArchive BackupExportCache ConnectionFeedbackState ChargeRecoveryPolicy ConnectionEventLog LockSliderGeometry ChartAxisLayout ChargeTraceDetail; do
    java -cp "$TEST_BUILD_DIR/classes" "com.jjricks.volt.${name}Test"
done
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.IosPhoneJournalTest "$APP_DIR/tests/fixtures/ios-phone-ride"

java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.Ut5MaxStockPackModelTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ChargeProgressTrackerTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ChargeCurrentAverageTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ChargeMeasureWindowTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ChargeAlertPolicyTest "$APP_DIR/src/com/jjricks/volt/ScooterService.java"
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.RideTotalsTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.RideReadingsTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.NotificationPacerTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.LiveRangeEstimatorTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.FastChargeTaperTest "$APP_DIR/docs/validation/data/fast-charge-taper-v7"
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ChargeSlowdownTest "$APP_DIR/docs/validation/data/fast-charge-taper-v7"
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ChargeEstimateHoldTest "$APP_DIR/docs/validation/data/fast-charge-taper-v7"
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.CompletedChargeEstimateTest
# Partial recordings join, and a percent one recording covers counts provisionally (stitched-estimate-v1).
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.StitchedChargeEstimateTest
# What Volt has learned: a learned curve's shape and words (Charge history & recordings).
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.LearnedCurveChartTest
# The scooter's own percent jump on What Volt has learned: named, never a gap, and display only (estimates unchanged).
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.LearnedJumpTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ChargeJumpEstimatesTest
# Fast-charger percents outside 20–38 C battery temperature teach no curve (normal-temps-v1).
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.LearnNormalTemperatureTest
# A scooter's usable charge per gauge percent, learned below 80% (usable-capacity-v1).
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.UsableCapacityTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.FinishAllowanceTest "$APP_DIR"
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.PlugInCatchUpTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.StockStartupReferenceTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.StockChargeReferenceTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.StockVoltageReplayTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ChargeTaperMatcherTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ChargeReferenceGateTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ShizukuCaptureClientTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.RouteSpeedScaleTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.LockSliderTrailTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.LockThumbInkTest "$APP_DIR/src/com/jjricks/volt/Ui.java" "$APP_DIR/src/com/jjricks/volt/MainActivity.java"
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.EndlessMotionTest "$APP_DIR/src" "$APP_DIR/android-tests"
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.LockTapQueueTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ShortRideUndoGuardTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.LockWaitLookTest "$APP_DIR/src/com/jjricks/volt/MainActivity.java" "$APP_DIR/src/com/jjricks/volt/LockWaitLook.java"
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.PendingControlTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.WideLayoutTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.KeptPlaceTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.IconLabelBalanceTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.GpsAccuracyTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.HubPagesTest "$APP_DIR/src/com/jjricks/volt/MoreScreen.java" "$APP_DIR/src/com/jjricks/volt/Ui.java"
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.HubNavTest
for name in HomeStyle TopArea HomeMoment HomeQuickActions WhatsNewNotes SettingsRows HubSplit HubServiceFit PageColumn; do java -cp "$TEST_BUILD_DIR/classes" "com.jjricks.volt.${name}Test"; done
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.SettingsChangeTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ChargingFitTest
(cd "$APP_DIR" && java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ChargeWireTest)
(cd "$APP_DIR" && java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ChargePictureTest)
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.TileFitTest
java -Djava.awt.headless=true -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ActionBannerFitTest "$APP_DIR/res/font/saira_regular.ttf" "$APP_DIR/res/font/saira_bold.ttf"
java -Djava.awt.headless=true -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.SelectorWrapTest "$APP_DIR/res/font/saira_bold.ttf"
java -Djava.awt.headless=true -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.JustBackFitTest "$APP_DIR/res/font/saira_regular.ttf"
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.RideAveragesTest
java -Djava.awt.headless=true -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.QuickActionLayoutTest "$APP_DIR/res/font/saira_regular.ttf"
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.CleanHeaderFitTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ChargeBarDragTest "$APP_DIR/src/com/jjricks/volt/ChargeBar.java"
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.SheetSpringTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.SheetMorphTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.SheetCoverTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ReadingSpanTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ScooterMenuLayoutTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ControlsPagesTest "$APP_DIR/src/com/jjricks/volt/MainActivity.java"
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.HubSummariesTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.HubPageTilesTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.HubRoutesTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ShortcutPickerTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.HubRideDataTest "$APP_DIR/src/com/jjricks/volt/MoreScreen.java" "$APP_DIR/src/com/jjricks/volt/RidesScreen.java"
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ChargeSendTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.SnapshotColumnsTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ReorderDragTest
for name in RidingLayout RidingValues GaugeSmoother RidingConfig PowerSign RidingPowerCue; do java -cp "$TEST_BUILD_DIR/classes" "com.jjricks.volt.${name}Test"; done
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.RidingChipFitTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.RidingNameGroupTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.RideAutoStopPolicyTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.OffReconnectHoldTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.RideAutoStopStoreTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.RideAutoEndsTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.RidingLinkTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.RideSummaryStoreTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.RideWarningCodesTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.RidesOpenTimingTest

# The owner's rule: Volt never blocks screenshots or screen recording. No window in the app sets FLAG_SECURE (or
# SurfaceView.setSecure); the BackupUiValidation emulator step checks the Back up screen as it runs.
if grep -rnE 'FLAG_SECURE|setSecure\(' "$APP_DIR/src"; then echo "FLAG_SECURE (screenshot blocking) is not allowed in src/" >&2; exit 1; fi
# Unified backup suites.
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.BackupRegistryTest "$APP_DIR/src/com/jjricks/volt"
# These suites run hundreds of synthetic restores; a RAM-backed temporary folder keeps their
# fsyncs fast. AppDataArchiveTest and RideArchiveTest still exercise the normal folder.
# Bash 3.2 treats an empty array as unset under nounset. Keep the command array nonempty.
backup_java=(java)
if [[ -d /dev/shm && -w /dev/shm ]]; then
    TEST_SHM_TMP="$(mktemp -d /dev/shm/volt-core-tests.XXXXXX)"
    # The java function puts its own -Djava.io.tmpdir first, and the later one on a command line wins.
    backup_java+=(-Djava.io.tmpdir="$TEST_SHM_TMP")
fi
for name in BackupArchiveTest BackupPlanTest BackupTransactionTest BackupSaveCheckTest ChargeRecordingBudgetTest RestoreProgressTest; do
    (cd "$APP_DIR" && "${backup_java[@]}" -cp "$TEST_BUILD_DIR/classes" "com.jjricks.volt.$name")
done
(cd "$APP_DIR" && "${backup_java[@]}" -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.RangeLearningTest)
(cd "$APP_DIR" && "${backup_java[@]}" -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.FastSpeedReadsTest)
(cd "$APP_DIR" && "${backup_java[@]}" -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.FastPowerReadsTest)
(cd "$APP_DIR" && "${backup_java[@]}" -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.FastVerifyTest)

# Maintenance reminders (MaintenanceStoreTest uses the compat suites' NaveeModels; the backup round trip uses the backup stores).
for name in MaintenanceDistanceTest MaintenancePolicyTest MaintenanceStoreTest; do java -cp "$TEST_BUILD_DIR/classes" "com.jjricks.volt.$name"; done
(cd "$APP_DIR" && "${backup_java[@]}" -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.MaintenanceBackupTest)
(cd "$APP_DIR" && "${backup_java[@]}" -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.HomeReadingsTest)
(cd "$APP_DIR" && "${backup_java[@]}" -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.KeepOnChargingTest)
(cd "$APP_DIR" && "${backup_java[@]}" -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.EuModelsNoteTest)
# From the repo root: it checks the riding wiring in the source; its backup round trip uses the backup stores.
(cd "$APP_DIR" && "${backup_java[@]}" -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.RidingVolumeKeysTest)
# From the repo root: it checks BleController's and More's wiring in their source.
(cd "$APP_DIR" && java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.PinReadHoldTest)
(cd "$APP_DIR" && "${backup_java[@]}" -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.DashboardConfigKeepTest)

# From the repo root: ModelRegistryTest checks the bundled model photos.
for name in "${COMPAT_TESTS[@]}" OemControls ExperimentalControls; do (cd "$APP_DIR" && java -cp "$TEST_BUILD_DIR/classes" "com.jjricks.volt.${name}Test"); done

java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.DualChargerEstimateTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ChargeEvidenceTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.KeyRouteTest
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.ScooterProfilesTest "$APP_DIR/ios/VoltKit/Sources/VoltKit/Controls/ScooterModels.swift"
(cd "$APP_DIR" && java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.AccountNumberTest)
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.SetupWaysTest
(cd "$APP_DIR" && java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.PlayBuildTest)
java -cp "$TEST_BUILD_DIR/classes" com.jjricks.volt.Ut5MaxFastChargeReferenceTest "$TEST_DIR/fixtures/ut5-max-fast-charge-calibration.csv"

for name in StockVoltageReferenceTest; do java -cp "$TEST_BUILD_DIR/classes" "com.jjricks.volt.$name"; done

# build.sh versionName: dev marker, release flag, trees that aren't their own checkout.
bash "$TEST_DIR/build-version-test.sh"
# The Google Play bundle's build steps (tools/play/play_build.py, build.sh's VOLT_STORE) on the real manifest, res and store-art.
python3 -I "$TEST_DIR/play-build-test.py"
# The validation runner's manifest stays under Android 16's cap of 100 instrumentation elements (ValidationPart).
python3 -I "$TEST_DIR/validation-manifest-test.py"
# The owner-ride checker for faster readings in ride recordings (tools/fast_recording_check.py) on synthetic journals.
python3 -I "$TEST_DIR/fast-recording-check-test.py"
# Which CI jobs run for which changed paths and events, duplicate runs, stale commits (tools/ci/ci_plan.py).
python3 -I "$TEST_DIR/ci-plan-test.py"
# The iPhone workflow's trigger paths cover every file its tests depend on (tools/ci/ios_paths_check.py).
python3 -I "$APP_DIR/tools/ci/ios_paths_check.py" --root "$APP_DIR"
# Homepage variants: site/build.sh contract, variant markup and CSP check, nginx headers, live switch (site/README.md).
site_status=0
wait "$SITE_TEST_PID" || site_status=$?
SITE_TEST_PID=""
cat "$SITE_TEST_LOG"
if (( site_status != 0 )); then echo "site-homepage-test.py failed (exit $site_status)" >&2; exit "$site_status"; fi
# Localization suites from tests/l10n/*.sources (see above), from the repository root.
for name in ${l10n_tests[@]+"${l10n_tests[@]}"}; do (cd "$APP_DIR" && java -cp "$TEST_BUILD_DIR/classes" "com.jjricks.volt.$name"); done
if navee_l10n_active; then for name in RideStoreFastTest RideChartDataFastTest FastRecordingTest FastRecordingReplayTest; do (cd "$APP_DIR" && java -cp "$TEST_BUILD_DIR/classes" "com.jjricks.volt.$name"); done; fi
