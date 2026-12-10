#!/usr/bin/env bash
# Build the separate native validation runner with the same SDK and signing key.
set -euo pipefail
umask 077
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../build.sh"
navee_find_sdk
navee_find_java
APP_JAR="$BUILD_DIR/compiled.jar"
[[ -f "$APP_JAR" ]] || { echo "Build the main app first: bash build.sh" >&2; exit 1; }
navee_load_signing_identity false
TEST_BUILD_DIR="$NAVEE_BUILD_DIR/parked-validation"
rm -rf -- "$TEST_BUILD_DIR/classes" "$TEST_BUILD_DIR/dex"
mkdir -p "$TEST_BUILD_DIR/classes" "$TEST_BUILD_DIR/dex"
"$BUILD_TOOLS/aapt" package -f -M "$SCRIPT_DIR/AndroidManifest.xml" \
    -I "$ANDROID_JAR" -F "$TEST_BUILD_DIR/resources.apk"
javac --release 8 -encoding UTF-8 \
    -cp "$ANDROID_JAR:$BUILD_TOOLS/core-lambda-stubs.jar:$APP_JAR" \
    -d "$TEST_BUILD_DIR/classes" \
    "$SCRIPT_DIR/ValidationInstrumentation.java" \
    "$SCRIPT_DIR/ValidationPart.java" \
    "$SCRIPT_DIR/PartsValidation.java" \
    "$SCRIPT_DIR/FirstConnectionValidation.java" \
    "$SCRIPT_DIR/MyScootersValidation.java" \
    "$SCRIPT_DIR/NewOwnerKeyValidation.java" \
    "$SCRIPT_DIR/TypedKeyOfferValidation.java" \
    "$SCRIPT_DIR/SetupQuestionsValidation.java" \
    "$SCRIPT_DIR/ParkedValidation.java" \
    "$SCRIPT_DIR/LiveChargingHoldCheck.java" \
    "$SCRIPT_DIR/LiveChargingHoldProbe.java" \
    "$SCRIPT_DIR/RidesOpenTiming.java" \
    "$SCRIPT_DIR/LaunchValidation.java" \
    "$SCRIPT_DIR/PhoneRideValidation.java" \
    "$SCRIPT_DIR/UiOrganizationValidation.java" \
    "$SCRIPT_DIR/DashboardValidation.java" \
    "$SCRIPT_DIR/HistoryValidation.java" \
    "$SCRIPT_DIR/SearchFocusValidation.java" \
    "$SCRIPT_DIR/PasswordKeyboardChecks.java" \
    "$SCRIPT_DIR/WindowTouchTrace.java" \
    "$SCRIPT_DIR/MapTilesValidation.java" \
    "$SCRIPT_DIR/RouteGestureValidation.java" \
    "$SCRIPT_DIR/DashboardSlotsValidation.java" \
    "$SCRIPT_DIR/DashboardTransferValidation.java" \
    "$SCRIPT_DIR/AppDataBackupValidation.java" \
    "$SCRIPT_DIR/AppDataMaintenanceValidation.java" \
    "$SCRIPT_DIR/BackupUiValidation.java" \
    "$SCRIPT_DIR/RideBackupValidation.java" \
    "$SCRIPT_DIR/FullBackupJourneyValidation.java" \
    "$SCRIPT_DIR/BackupInventoryValidation.java" \
    "$SCRIPT_DIR/BackupScenarioValidation.java" \
    "$SCRIPT_DIR/ResponsiveDashboardValidation.java" \
    "$SCRIPT_DIR/DeveloperSettingsValidation.java" \
    "$SCRIPT_DIR/LiveStatsValidation.java" \
    "$SCRIPT_DIR/RidesAnalysisValidation.java" \
    "$SCRIPT_DIR/RidesTimingValidation.java" \
    "$SCRIPT_DIR/BatteryWidgetValidation.java" \
    "$SCRIPT_DIR/CapacityWidgetValidation.java" \
    "$SCRIPT_DIR/WidgetsEditValidation.java" \
    "$SCRIPT_DIR/LearnedRangeValidation.java" \
    "$SCRIPT_DIR/ChargeCaptureValidation.java" \
    "$SCRIPT_DIR/ChargeEstimateValidation.java" \
    "$SCRIPT_DIR/ChargeScheduleValidation.java" \
    "$SCRIPT_DIR/ChargeScheduleWireValidation.java" \
    "$SCRIPT_DIR/ChargeEvidenceValidation.java" \
    "$SCRIPT_DIR/ChargeLiveUnplugValidation.java" \
    "$SCRIPT_DIR/LiveUpdatesValidation.java" \
    "$SCRIPT_DIR/ChargeAutoRecordValidation.java" \
    "$SCRIPT_DIR/IdleEfficiencyValidation.java" \
    "$SCRIPT_DIR/ChargeInviteValidation.java" \
    "$SCRIPT_DIR/ChargingWordingValidation.java" \
    "$SCRIPT_DIR/MailStub.java" \
    "$SCRIPT_DIR/LearnedCurveValidation.java" \
    "$SCRIPT_DIR/QuickHapticsValidation.java" \
    "$SCRIPT_DIR/ConnectionHapticsValidation.java" \
    "$SCRIPT_DIR/MotionPolishValidation.java" \
    "$SCRIPT_DIR/RidingChipRowValidation.java" \
    "$SCRIPT_DIR/RidingChipFitCheck.java" \
    "$SCRIPT_DIR/RidingChipChoicesValidation.java" \
    "$SCRIPT_DIR/RidingBatteryGaugeValidation.java" \
    "$SCRIPT_DIR/RidingStoppedMotionValidation.java" \
    "$SCRIPT_DIR/ControlPendingValidation.java" \
    "$SCRIPT_DIR/LockHonestyValidation.java" \
    "$SCRIPT_DIR/RidingFromZeroValidation.java" \
    "$SCRIPT_DIR/RidingRangeStartValidation.java" \
    "$SCRIPT_DIR/RidingRangeLearningValidation.java" \
    "$SCRIPT_DIR/RegenDisplayValidation.java" \
    "$SCRIPT_DIR/GpsAccuracyValidation.java" \
    "$SCRIPT_DIR/RideChartsValidation.java" \
    "$SCRIPT_DIR/RidingAutoCloseValidation.java" \
    "$SCRIPT_DIR/RidingConfigMenuValidation.java" \
    "$SCRIPT_DIR/RidingDisconnectedValidation.java" \
    "$SCRIPT_DIR/RidingLostConnectionValidation.java" \
    "$SCRIPT_DIR/RideAutoStopValidation.java" \
    "$SCRIPT_DIR/RideAutoExportValidation.java" \
    "$SCRIPT_DIR/AutoStartValidation.java" \
    "$SCRIPT_DIR/ReportInviteValidation.java" \
    "$SCRIPT_DIR/UpdateCheckValidation.java" \
    "$SCRIPT_DIR/ReportShortcutsValidation.java" \
    "$SCRIPT_DIR/ReportDiagnosticsValidation.java" \
    "$SCRIPT_DIR/MoreMenuValidation.java" \
    "$SCRIPT_DIR/HubValidation.java" \
    "$SCRIPT_DIR/DockSheetValidation.java" \
    "$SCRIPT_DIR/OwnerModelValidation.java" \
    "$SCRIPT_DIR/ModelHomeValidation.java" \
    "$SCRIPT_DIR/CompatibilityGatingValidation.java" \
    "$SCRIPT_DIR/Ut5SimulationScreens.java" \
    "$SCRIPT_DIR/SimulatorScenesValidation.java" \
    "$SCRIPT_DIR/ChargeTransitionValidation.java" \
    "$SCRIPT_DIR/GuidedTestValidation.java" \
    "$SCRIPT_DIR/CompatControlsValidation.java" \
    "$SCRIPT_DIR/ChargeAlertValidation.java" \
    "$SCRIPT_DIR/ChargeTimeTileValidation.java" \
    "$SCRIPT_DIR/ChargeTimeSizeValidation.java" \
    "$SCRIPT_DIR/BackupSaveCheckValidation.java" \
    "$SCRIPT_DIR/ScooterOffValidation.java" \
    "$SCRIPT_DIR/ControlsTouchupsValidation.java" \
    "$SCRIPT_DIR/EuModelsNoteValidation.java" \
    "$SCRIPT_DIR/RidingVolumeKeysValidation.java" \
    "$SCRIPT_DIR/SecurityHoldValidation.java" \
    "$SCRIPT_DIR/FastRideRecordingValidation.java" \
    "$SCRIPT_DIR/ChargingPillValidation.java" \
    "$SCRIPT_DIR/ChargeEstimatingFirstValidation.java" \
    "$SCRIPT_DIR/ChargeTimeSteadyValidation.java" \
    "$SCRIPT_DIR/OverviewReadingsValidation.java" \
    "$SCRIPT_DIR/ModelPhotosValidation.java" \
    "$SCRIPT_DIR/RevealMotionValidation.java" \
    "$SCRIPT_DIR/ChargeBarValidation.java" \
    "$SCRIPT_DIR/EstimateTipValidation.java" \
    "$SCRIPT_DIR/KeepOnChargingValidation.java" \
    "$SCRIPT_DIR/ChargePictureValidation.java" \
    "$SCRIPT_DIR/JustBackBasemapValidation.java" \
    "$SCRIPT_DIR/RecordingMomentValidation.java" \
    "$SCRIPT_DIR/FoldPlaceValidation.java" \
    "$SCRIPT_DIR/RideTotalsValidation.java" \
    "$SCRIPT_DIR/MapStyleValidation.java" \
    "$SCRIPT_DIR/MapStorageValidation.java" \
    "$SCRIPT_DIR/MaintenanceOfflineValidation.java" \
    "$SCRIPT_DIR/MaintenanceSpecsValidation.java" \
    "$SCRIPT_DIR/ShortcutPickerValidation.java" \
    "$SCRIPT_DIR/UnlockGuideValidation.java" \
    "$SCRIPT_DIR/TextCensus.java" \
    "$SCRIPT_DIR/TextFit.java" \
    "$SCRIPT_DIR/HubTestPages.java" \
    "$SCRIPT_DIR/LocaleValidation.java"
jar cf "$TEST_BUILD_DIR/runner.jar" -C "$TEST_BUILD_DIR/classes" .
"$BUILD_TOOLS/d8" --lib "$ANDROID_JAR" --classpath "$APP_JAR" --min-api 26 \
    --output "$TEST_BUILD_DIR/dex" "$TEST_BUILD_DIR/runner.jar"
cp "$TEST_BUILD_DIR/resources.apk" "$TEST_BUILD_DIR/unsigned.apk"
zip -q -j "$TEST_BUILD_DIR/unsigned.apk" "$TEST_BUILD_DIR"/dex/classes*.dex
"$BUILD_TOOLS/zipalign" -P 16 -f 4 "$TEST_BUILD_DIR/unsigned.apk" "$TEST_BUILD_DIR/aligned.apk"
"$BUILD_TOOLS/apksigner" sign --ks "$SIGNING_KEYSTORE" \
    --ks-key-alias "$SIGNING_ALIAS" --ks-pass env:NAVEE_SIGNING_PASSWORD \
    --key-pass env:NAVEE_SIGNING_PASSWORD \
    --out "$TEST_BUILD_DIR/parked-validation.apk" "$TEST_BUILD_DIR/aligned.apk"
"$BUILD_TOOLS/apksigner" verify "$TEST_BUILD_DIR/parked-validation.apk"
"$BUILD_TOOLS/zipalign" -c -P 16 4 "$TEST_BUILD_DIR/parked-validation.apk"
echo "Built and verified separate validation APK: $TEST_BUILD_DIR/parked-validation.apk"
