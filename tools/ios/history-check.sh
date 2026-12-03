#!/usr/bin/env bash
# Android's TelemetryHistory against the iPhone's (ios/VoltKit/Sources/VoltKit/History/TelemetryHistory.swift).
#
# Runs the Java source itself, unchanged (src/com/jjricks/volt/TelemetryHistory.java), on this computer's JVM over
# SQLite, with small stand-ins for Android's SQLiteDatabase, SQLiteOpenHelper, Cursor and ContentValues over the SQLite
# JDBC driver (tools/ios/history-check/shims). The driver, org.json and slf4j-api come from Maven Central, pinned by
# SHA-1, cached in $NAVEE_BUILD_DIR/history-check (default .local/build/history-check).
#
#   history-check.sh golden   rewrites ios/Parity/history-v1.json (the script, Android's tables, snapshots, chart points
#                             and the size-pressure case) and ios/Parity/history-android-db.bin (Android's database)
#   history-check.sh check    the iPhone records the same script (swift test, TelemetryHistoryParityTests, which writes
#                             its database and its own reading of it), then Android's TelemetryHistory opens the
#                             iPhone's database and must read back the same tables, snapshots, keys and points
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BUILD="${NAVEE_BUILD_DIR:-$ROOT/.local/build}/history-check"
mkdir -p "$BUILD/lib"
fetch() { # name url sha1
  local file="$BUILD/lib/$1"
  if [[ ! -f "$file" ]] || [[ "$(shasum -a 1 "$file" | cut -d' ' -f1)" != "$3" ]]; then
    curl -fsSL -o "$file.part" "$2"
    [[ "$(shasum -a 1 "$file.part" | cut -d' ' -f1)" == "$3" ]] || { echo "history-check: $1 checksum mismatch" >&2; rm -f "$file.part"; exit 1; }
    mv "$file.part" "$file"
  fi
}
fetch sqlite-jdbc.jar https://repo1.maven.org/maven2/org/xerial/sqlite-jdbc/3.46.1.3/sqlite-jdbc-3.46.1.3.jar 6840edacf0868e0466a05bfbb29aaa4916f15869
fetch json.jar https://repo1.maven.org/maven2/org/json/json/20240303/json-20240303.jar 0ebb88e8fb5122b7506d5cf1d69f1ccdb790d22a
fetch slf4j-api.jar https://repo1.maven.org/maven2/org/slf4j/slf4j-api/1.7.36/slf4j-api-1.7.36.jar 6c62681a2f655b49963a5983b8b0950a6120ae14
CP="$BUILD/lib/sqlite-jdbc.jar:$BUILD/lib/json.jar:$BUILD/lib/slf4j-api.jar"

rm -rf "$BUILD/classes" "$BUILD/generated"; mkdir -p "$BUILD/classes"
# The text catalog (T, M, EnglishText, AppLanguages) is generated, as tests/run.sh does.
python3 "$ROOT/tools/l10n/gen_catalog.py" --res "$ROOT/res" --lang "$ROOT/l10n/lang" --out "$BUILD/generated" >/dev/null
javac -nowarn -encoding UTF-8 -d "$BUILD/classes" -cp "$CP" \
  -sourcepath "$ROOT/tools/ios/history-check:$ROOT/tools/ios/history-check/shims:$BUILD/generated:$ROOT/src" \
  "$ROOT/tools/ios/history-check/HistoryCheck.java" "$ROOT/src/com/jjricks/volt/TelemetryHistory.java" 2>&1 | grep -v "^Note:" || true
[[ -f "$BUILD/classes/com/jjricks/volt/HistoryCheck.class" ]] || { echo "history-check: the Java didn't compile" >&2; exit 1; }
JAVA=(java -cp "$BUILD/classes:$CP" com.jjricks.volt.HistoryCheck)

case "${1:-check}" in
  golden)
    "${JAVA[@]}" golden "$ROOT/ios/Parity/history-v1.json" "$ROOT/ios/Parity/history-android-db.bin"
    echo "history-check: wrote ios/Parity/history-v1.json and ios/Parity/history-android-db.bin" ;;
  check)
    OUT="$BUILD/iphone"; rm -rf "$OUT"; mkdir -p "$OUT"
    (cd "$ROOT/ios" && VOLT_HISTORY_OUT="$OUT" swift test -j 4 --filter TelemetryHistoryParityTests 2>&1 | tail -3)
    [[ -f "$OUT/iphone.db" && -f "$OUT/iphone-read.json" ]] || { echo "history-check: the iPhone's run left no database" >&2; exit 1; }
    "${JAVA[@]}" read "$OUT/iphone.db" "$(cat "$OUT/now")" "$(cat "$OUT/t0")" "$OUT/java-read.json"
    python3 -I - "$OUT/iphone-read.json" "$OUT/java-read.json" <<'PY'
import json, sys
a, b = (json.load(open(p)) for p in sys.argv[1:3])
for key in ("tables", "latest", "recordedKeys", "windows", "ranges"):
    if a[key] != b[key]:
        print("history-check: Android reads the iPhone's database differently:", key); sys.exit(1)
rows = {t: len(a["tables"][t]) for t in a["tables"]}
points = sum(len(w[-1]) for w in a["windows"]) + sum(len(r[-1]) for r in a["ranges"])
print("history-check: Android's TelemetryHistory reads the iPhone's database the same: rows", rows, "and", points, "chart points")
PY
    ;;
  *) echo "usage: history-check.sh golden|check" >&2; exit 2 ;;
esac
