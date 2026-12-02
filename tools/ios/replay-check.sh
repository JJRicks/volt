#!/usr/bin/env bash
# The replay kit's own check, on synthetic files only (CI: .github/workflows/ios.yml). tests/RealDataFixtures.java
# writes a charges folder and a rides folder with Volt's own stores and the parity exporters' fixture builders, damaged
# and unfinished files included; then:
#   1. charges: Java and Swift must agree on every file (replay-compare.sh exits 0);
#   2. a tampered Swift line must be caught (exit 1), naming the file and field without printing a journal line;
#   3. rides: the Java side digests every journal; the compare reports that the Swift side waits for #702 (exit 3).
set -euo pipefail
umask 077
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/volt-replay-check.XXXXXX")"
trap 'rm -rf -- "$SCRATCH"' EXIT
COMPARE="$REPO/tools/ios/replay-compare.sh"

# The build (compile only, release volt-digest), then the synthetic folders.
VOLT_COMPILE_ONLY=1 bash "$REPO/tests/run.sh" >"$SCRATCH/build-java.log" 2>&1 || { cat "$SCRATCH/build-java.log"; exit 1; }
swift build -c release --package-path "$REPO/ios" --product volt-digest >"$SCRATCH/build-swift.log" 2>&1 || { cat "$SCRATCH/build-swift.log"; exit 1; }
source "$REPO/build.sh"
navee_find_java
java -cp "${NAVEE_BUILD_DIR:-$REPO/.local/build}/core-tests/classes" com.jjricks.volt.RealDataFixtures "$SCRATCH/charges" "$SCRATCH/rides"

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

echo "== rides (Java side)"
set +e
VOLT_REPLAY_SKIP_BUILD=1 "$COMPARE" rides "$SCRATCH/rides" "$SCRATCH/out-rides"
status=$?
set -e
[[ $status -eq 3 ]] || { echo "Expected exit 3 (Swift side waits for #702), got $status" >&2; exit 1; }
python3 -I - "$SCRATCH/out-rides/java.jsonl" <<'PY'
import json, sys
rows = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8")]
verdicts = sorted(r["digest"].get("keep", "-") for r in rows)
assert {"keep", "discard", "unfinished"} <= set(verdicts), verdicts
for r in rows:
    for key, value in r["digest"].items():
        assert "scooter-synthetic" not in value and "Synthetic ride" not in value and "synthetic note" not in value, f"{r['name']}: {key} in the clear"
print(f"rides: {len(rows)} files, verdicts {verdicts}")
PY
echo "replay kit: OK"
