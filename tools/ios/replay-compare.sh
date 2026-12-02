#!/usr/bin/env bash
# The replay kit: does the iPhone read a folder of Android files the way Volt's Java does?
#
#   tools/ios/replay-compare.sh charges <folder> <scratch>   charge recordings (charge-recordings/*.csv, .active, gzip)
#   tools/ios/replay-compare.sh rides   <folder> <scratch>   ride journals (rides/*.csv): Java side only until #702
#
# Runs tests/RealDataDigest.java and ios volt-digest over every file in <folder>, one file at a time, and compares their
# JSON lines (<scratch>/java.jsonl, <scratch>/swift.jsonl; the Swift side's per-file time and memory in
# <scratch>/swift-timing.txt). Prints how many files match, and for each one that differs its name, the first differing
# field and the two values. It never prints file contents, and the digests hold none (RealDataDigest.java's notes).
# Exits 0 when every file matches, 1 on any difference, 3 when the Swift side for the kind doesn't exist yet, 2 on misuse.
#
# <scratch> must be outside the repository: nothing from a replayed folder is ever written inside it.
# VOLT_REPLAY_SKIP_BUILD=1 reuses the last build (tests/run.sh's classes and ios/.build's release volt-digest).
# VOLT_REPLAY_COMPARE_ONLY=1 only compares the two .jsonl files already in <scratch> (the kit's own check uses it).
set -euo pipefail
umask 077
usage() { echo "usage: tools/ios/replay-compare.sh charges|rides <folder> <scratch-folder>" >&2; exit 2; }
[[ $# -eq 3 ]] || usage
kind="$1"; folder="$2"; scratch="$3"
[[ "$kind" == charges || "$kind" == rides ]] || usage
[[ -d "$folder" ]] || { echo "Not a folder: $folder" >&2; exit 2; }
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)"
mkdir -p -- "$scratch"
scratch="$(cd -- "$scratch" && pwd -P)"
folder="$(cd -- "$folder" && pwd -P)"
case "$scratch/" in "$REPO"/*) echo "The scratch folder must be outside the repository ($REPO)." >&2; exit 2 ;; esac

if [[ "${VOLT_REPLAY_COMPARE_ONLY:-}" != 1 ]]; then
source "$REPO/build.sh"
CLASSES="${NAVEE_BUILD_DIR:-$REPO/.local/build}/core-tests/classes"
if [[ "${VOLT_REPLAY_SKIP_BUILD:-}" != 1 ]]; then
    echo "Building the Java side (tests/run.sh, compile only) and volt-digest (release)..." >&2
    VOLT_COMPILE_ONLY=1 bash "$REPO/tests/run.sh" >"$scratch/build-java.log" 2>&1 || { echo "Java build failed: $scratch/build-java.log" >&2; exit 2; }
    swift build -c release --package-path "$REPO/ios" --product volt-digest >"$scratch/build-swift.log" 2>&1 \
        || { echo "Swift build failed: $scratch/build-swift.log" >&2; exit 2; }
fi
DIGEST="$(swift build -c release --package-path "$REPO/ios" --show-bin-path)/volt-digest"
navee_find_java

rm -f -- "$scratch/java.jsonl" "$scratch/swift.jsonl" "$scratch/swift-timing.txt"
java -cp "$CLASSES" com.jjricks.volt.RealDataDigest "$kind" "$folder" "$scratch/java.jsonl"
set +e
"$DIGEST" "$kind" "$folder" "$scratch/swift.jsonl" 2>"$scratch/swift-timing.txt"
swift_status=$?
set -e
if [[ $swift_status -eq 3 ]]; then
    python3 -I - "$scratch/java.jsonl" <<'PY'
import json, sys
rows = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8")]
print(f"{len(rows)} files digested by Java, {sum(r['readable'] for r in rows)} readable. "
      "The Swift side for ride journals arrives with RideLibrary (#702); nothing compared.")
PY
    exit 3
fi
[[ $swift_status -eq 0 ]] || { echo "volt-digest failed ($swift_status); see $scratch/swift-timing.txt" >&2; exit 2; }
cat "$scratch/swift-timing.txt" >&2
fi

python3 -I - "$scratch/java.jsonl" "$scratch/swift.jsonl" <<'PY'
import json, sys

def load(path):
    rows = {}
    for line in open(path, encoding="utf-8"):
        row = json.loads(line)
        rows[row["name"]] = row
    return rows

def shown(value, other):
    """The value, or a window of it around its first difference from the other when it is long."""
    value, other = str(value), str(other)
    if len(value) <= 120:
        return value
    at = next((i for i, (a, b) in enumerate(zip(value, other)) if a != b), min(len(value), len(other)))
    start = max(0, at - 40)
    return ("…" if start else "") + value[start:start + 120] + ("…" if start + 120 < len(value) else "") + f" (at {at} of {len(value)})"

java, swift = load(sys.argv[1]), load(sys.argv[2])
names = sorted(set(java) | set(swift))
same, differ = 0, []
for name in names:
    a, b = java.get(name), swift.get(name)
    if a is None or b is None:
        differ.append((name, "(file)", "present" if a else "missing", "present" if b else "missing"))
        continue
    found = None
    for field in ("size", "readable"):
        if a[field] != b[field]:
            found = (field, a[field], b[field]); break
    if found is None:
        da, db = a["digest"], b["digest"]
        for key in list(da) + [k for k in db if k not in da]:
            if da.get(key, "(missing)") != db.get(key, "(missing)"):
                found = (key, da.get(key, "(missing)"), db.get(key, "(missing)")); break
        if found is None and list(da) != list(db):
            found = ("(field order)", " ".join(da), " ".join(db))
    if found is None:
        same += 1
    else:
        differ.append((name,) + found)
readable = sum(1 for n in names if n in java and java[n]["readable"])
print(f"{same} of {len(names)} files match ({readable} readable by Java).")
for name, field, x, y in differ:
    print(f"DIFFERS {name}: {field}\n  java:  {shown(x, y)}\n  swift: {shown(y, x)}")
sys.exit(1 if differ else 0)
PY
