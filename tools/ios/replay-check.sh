#!/usr/bin/env bash
# The replay kit's own check, on synthetic files only (CI: .github/workflows/ios.yml). tests/RealDataFixtures.java
# writes a charges folder and a rides folder with Volt's own stores and the parity exporters' fixture builders, damaged
# and unfinished files included; then:
#   1. charges: Java and Swift must agree on every file (replay-compare.sh exits 0), a read-only running journal included;
#   2. a tampered Swift line must be caught (exit 1), naming the file and field without printing a journal line;
#   3. a file the process can't read is reported as an error (exit 1), never as a match; a work folder inside the input
#      or left from an earlier run is refused (exit 2);
#   4. rides: Java and Swift must agree on every ride journal (kept, discarded, unfinished, recovered, damaged, and one the
#      iPhone app recorded: tests/fixtures/ios-app-ride), also when
#      Swift reads them through RideLibrary's saved summaries (--summaries): the first pass writes an entry for each
#      finished ride, the second serves every one of them from its entry, and both still match Java.
set -euo pipefail
umask 077
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/volt-replay-check.XXXXXX")"
trap 'chmod -R u+rwx "$SCRATCH" 2>/dev/null; rm -rf -- "$SCRATCH"' EXIT
COMPARE="$REPO/tools/ios/replay-compare.sh"

# The build (compile only, release volt-digest), then the synthetic folders.
VOLT_COMPILE_ONLY=1 bash "$REPO/tests/run.sh" >"$SCRATCH/build-java.log" 2>&1 || { cat "$SCRATCH/build-java.log"; exit 1; }
swift build -c release --package-path "$REPO/ios" --product volt-digest >"$SCRATCH/build-swift.log" 2>&1 || { cat "$SCRATCH/build-swift.log"; exit 1; }
source "$REPO/build.sh"
navee_find_java
java -cp "${NAVEE_BUILD_DIR:-$REPO/.local/build}/core-tests/classes" com.jjricks.volt.RealDataFixtures "$SCRATCH/charges" "$SCRATCH/rides"
# A ride the iPhone app recorded through its own path (RideRecordingTests' whole ride, against a simulated scooter):
# Android's Java must read it as the iPhone does.
cp "$REPO"/tests/fixtures/ios-app-ride/*.csv "$SCRATCH/rides/"

# A read-only running journal: the library's work copy must still take the recovery append.
chmod a-w "$SCRATCH/charges/00000007-0000-4000-8000-000000000000.active"

echo "== charges"
VOLT_REPLAY_SKIP_BUILD=1 "$COMPARE" charges "$SCRATCH/charges" "$SCRATCH/out-charges"
files=$(ls -1 "$SCRATCH/charges" | wc -l | tr -d ' ')
lines=$(wc -l <"$SCRATCH/out-charges/java.jsonl" | tr -d ' ')
[[ "$files" == "$lines" ]] || { echo "Expected a line for each of $files files, got $lines" >&2; exit 1; }
python3 -I - "$SCRATCH/out-charges/java.jsonl" <<'PY'
import json, sys
rows = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8")]
readable = [r for r in rows if r["readable"]]
assert len(readable) >= 6 and len(rows) - len(readable) >= 4, "the folder needs readable and unreadable files"
assert any(r["digest"].get("evidence") != "null" and "evidenceMinutes" in r["digest"] for r in readable), "no qualified charge"
assert any(r["digest"].get("snapshotCurves") for r in readable), "no learned curve"
assert any(int(r["digest"].get("estimates", "0")) > 0 for r in readable), "no reading with an estimate"
assert any(r["name"].endswith(".active") and "INTERRUPTED" in r["digest"].get("history", "") for r in rows), "no recovered journal"
for r in rows:
    for key, value in r["digest"].items():
        assert "p-synthetic" not in value, f"{r['name']}: {key} carries a profile id in the clear"
print(f"charges: {len(rows)} files, {len(readable)} readable, digests checked")
PY

echo "== a tampered line is caught"
python3 -I - "$SCRATCH/out-charges/swift.jsonl" <<'PY'
import json, sys
rows = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8")]
for r in rows:
    if r["readable"]:
        r["digest"]["readings"] = str(int(r["digest"]["readings"]) + 1); break
with open(sys.argv[1], "w", encoding="utf-8") as out:
    for r in rows: out.write(json.dumps(r) + "\n")
PY
set +e
output=$(VOLT_REPLAY_COMPARE_ONLY=1 "$COMPARE" charges "$SCRATCH/charges" "$SCRATCH/out-charges" 2>&1)
status=$?
set -e
echo "$output"
[[ $status -eq 1 ]] || { echo "Expected exit 1 for a difference, got $status" >&2; exit 1; }
grep -q "DIFFERS .*: readings" <<<"$output" || { echo "The difference wasn't named" >&2; exit 1; }
if grep -q "charge-v2\|^s,\|p-synthetic" <<<"$output"; then echo "The compare printed file contents" >&2; exit 1; fi

echo "== a file the process can't read is an error on both sides, never a match"
mkdir -p "$SCRATCH/errors"
cp "$SCRATCH/charges/00000001-0000-4000-8000-000000000000.csv" "$SCRATCH/charges/00000002-0000-a000-0100-000000000000.csv" "$SCRATCH/errors/"
chmod 000 "$SCRATCH/errors/00000002-0000-a000-0100-000000000000.csv"
if [[ -r "$SCRATCH/errors/00000002-0000-a000-0100-000000000000.csv" ]]; then
    echo "(skipped: this user can read a mode-000 file)"
else
    set +e
    output=$(VOLT_REPLAY_SKIP_BUILD=1 "$COMPARE" charges "$SCRATCH/errors" "$SCRATCH/out-errors" 2>/dev/null)
    status=$?
    set -e
    echo "$output"
    [[ $status -eq 1 ]] || { echo "Expected exit 1 for an errored file, got $status" >&2; exit 1; }
    grep -q "^ERROR 00000002-0000-a000-0100-000000000000.csv: .*(java and swift)" <<<"$output" || { echo "The errored file wasn't named" >&2; exit 1; }
    grep -q "1 of 2 files match.*1 errored" <<<"$output" || { echo "The error was counted as a match" >&2; exit 1; }
fi
chmod 600 "$SCRATCH/errors/00000002-0000-a000-0100-000000000000.csv"

echo "== a work folder inside the replayed folder is refused"
set +e
VOLT_REPLAY_SKIP_BUILD=1 "$COMPARE" charges "$SCRATCH/errors" "$SCRATCH/errors/out" >/dev/null 2>&1
status=$?
set -e
[[ $status -eq 2 ]] || { echo "Expected exit 2 for a scratch folder inside the input, got $status" >&2; exit 1; }
mkdir -p "$SCRATCH/stale/java.jsonl.work"
set +e
VOLT_REPLAY_SKIP_BUILD=1 "$COMPARE" charges "$SCRATCH/errors" "$SCRATCH/stale" >/dev/null 2>&1
status=$?
set -e
[[ $status -eq 2 && -d "$SCRATCH/stale/java.jsonl.work" ]] || { echo "Expected a refusal (exit 2) over a left work folder, got $status" >&2; exit 1; }
echo "refused, as expected"

echo "== rides"
# Names, sizes and modified times only: the compare must leave the replayed folder exactly as it was.
listing() { python3 -I -c 'import os,sys; d=sys.argv[1]; print(sorted((n, os.stat(os.path.join(d,n)).st_size, os.stat(os.path.join(d,n)).st_mtime_ns) for n in os.listdir(d)))' "$1"; }
rides_before="$(listing "$SCRATCH/rides")"
VOLT_REPLAY_SKIP_BUILD=1 "$COMPARE" rides --summaries "$SCRATCH/rides" "$SCRATCH/out-rides" | tee "$SCRATCH/rides-compare.txt"
python3 -I - "$SCRATCH/rides-compare.txt" <<'PY'
import re, sys
passes = {}
for line in open(sys.argv[1], encoding="utf-8"):
    m = re.match(r"== saved summaries, (\w+) pass: served (\d+), replays (\d+), written (\d+)", line)
    if m: passes[m.group(1)] = tuple(int(x) for x in m.groups()[1:])
fill, saved = passes["fill"], passes["saved"]
assert fill[0] == 0 and fill[2] > 0, f"the fill pass serves nothing and writes entries: {fill}"
assert saved[0] == fill[2] and saved[2] == 0, f"the second pass serves every written entry and writes none: {saved}"
assert saved[1] == fill[1] - fill[2], f"the second pass replays only what can't be saved: {fill} {saved}"
print(f"saved summaries: {fill[2]} written, then {saved[0]} served without a replay")
PY
[[ "$(listing "$SCRATCH/rides")" == "$rides_before" ]] || { echo "The rides folder changed during the compare" >&2; exit 1; }
python3 -I - "$SCRATCH/out-rides/java.jsonl" <<'PY'
import json, sys
rows = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8")]
verdicts = sorted(r["digest"].get("keep", "-") for r in rows)
assert {"keep", "discard", "unfinished"} <= set(verdicts), verdicts
assert sum(1 for r in rows if not r["readable"]) >= 2, "the folder needs unreadable files"
for r in rows:
    for key, value in r["digest"].items():
        assert "scooter-synthetic" not in value and "Synthetic ride" not in value and "synthetic note" not in value, f"{r['name']}: {key} in the clear"
print(f"rides: {len(rows)} files, verdicts {verdicts}")
PY
echo "replay kit: OK"
