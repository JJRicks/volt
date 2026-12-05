#!/bin/bash
# The home-screen widgets as SpringBoard draws them, for the owner page (ios/App/WidgetShots). Per phone width: one
# fresh simulator; the widgets are added once through SpringBoard (Edit › Add Widget), then for each appearance, text
# size and fixture Volt writes the fixture snapshot and the screen is taken. The simulator is deleted by its UDID.
# usage: widget-shots.sh <out dir>   (run in a heavy slot; DEVICES, LOOKS, SIZES, FIXTURES override the sets)
set -uo pipefail
OUT=${1:?usage: widget-shots.sh <out dir>}
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
IFS=';' read -r -a DEVICES <<< "${DEVICES:-iPhone SE (3rd generation);iPhone 17 Pro Max}"
read -r -a LOOKS <<< "${LOOKS:-light dark}"
read -r -a SIZES <<< "${SIZES:-large accessibility-extra-large}"
read -r -a FIXTURES <<< "${FIXTURES:-charging stale parked unlocked}"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/volt-widget-shots.XXXXXX")
DD="$WORK/dd"
cleanup() { [ -n "${UDID:-}" ] && xcrun simctl delete "$UDID" >/dev/null 2>&1; rm -rf "$WORK"; }
trap cleanup EXIT

cd "$ROOT/ios/App" && xcodegen generate --quiet || exit 1
xcodebuild -jobs 4 -project Volt.xcodeproj -scheme VoltWidgetShots -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$DD" build-for-testing > "$OUT/build.log" 2>&1 || { echo "widget-shots: build failed (build.log)"; exit 1; }

run() { # tag fixture add
  TEST_RUNNER_WIDGET_SHOTS_DIR="$OUT" TEST_RUNNER_WIDGET_SHOTS_TAG="$1" TEST_RUNNER_WIDGET_FIXTURE="$2" TEST_RUNNER_WIDGET_SHOTS_ADD="$3" \
    xcodebuild -project Volt.xcodeproj -scheme VoltWidgetShots -destination "id=$UDID" -derivedDataPath "$DD" \
    test-without-building >> "$OUT/test.log" 2>&1
}

for device in "${DEVICES[@]}"; do
  short=$(echo "$device" | tr -cd '[:alnum:]' | tr '[:upper:]' '[:lower:]')
  UDID=$(xcrun simctl create "volt-wshots-$short" "$device") || continue
  xcrun simctl boot "$UDID" && xcrun simctl bootstatus "$UDID" -b > /dev/null
  xcrun simctl ui "$UDID" appearance light
  xcrun simctl ui "$UDID" content_size large
  # The widgets added once, with the first fixture.
  run "$short-added" "${FIXTURES[0]}" 1 || echo "widget-shots: $device: adding the widgets failed (test.log, *.txt)"
  for look in "${LOOKS[@]}"; do
    xcrun simctl ui "$UDID" appearance "$look"
    for size in "${SIZES[@]}"; do
      xcrun simctl ui "$UDID" content_size "$size"
      for fixture in "${FIXTURES[@]}"; do
        run "$short-$look-$size" "$fixture" 0 || echo "widget-shots: $device $look $size $fixture failed"
      done
    done
  done
  xcrun simctl delete "$UDID"; UDID=
done
ls "$OUT"/*.png 2>/dev/null | wc -l | xargs echo "widget-shots: PNGs:"
