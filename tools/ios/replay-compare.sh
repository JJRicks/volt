#!/usr/bin/env bash
# The replay kit: does the iPhone read a folder of Android files the way Volt's Java does?
#
#   tools/ios/replay-compare.sh charges <folder> <scratch>   charge recordings (charge-recordings/*.csv, .active, gzip)
#   tools/ios/replay-compare.sh rides   <folder> <scratch>   ride journals (rides/*.csv)
#   tools/ios/replay-compare.sh rides --summaries <folder> <scratch>
#       as rides, then two more Swift passes through RideLibrary's saved summaries (volt-digest with
#       VOLT_DIGEST_SUMMARIES=<scratch>/summaries): the first fills the folder, the second reads from it. Both must match
#       Java too. Prints each pass's counts (served from saved entries, replays, entries written) and times.
#   tools/ios/replay-compare.sh backup  <folder> <scratch>   backup files (.voltbackup, .voltrides, layout, owner); the
#                                                            password comes from VOLT_PW only, never an argument
#
# Runs tests/RealDataDigest.java and ios volt-digest over every file in <folder>, one file at a time, and compares their
# JSON lines (<scratch>/java.jsonl, <scratch>/swift.jsonl; the Swift side's per-file time and memory in
# <scratch>/swift-timing.txt). Prints how many files match, and for each one that differs its name, the first differing
# field and the two values. It never prints file contents, and the digests hold none (RealDataDigest.java's notes).
# Exits 0 when every file matches, 1 on any difference or any file that raised an exception on either side, 2 on misuse.
#
# <scratch> must be outside the repository: nothing from a replayed folder is ever written inside it.
# VOLT_REPLAY_SKIP_BUILD=1 reuses the last build (tests/run.sh's classes and ios/.build's release volt-digest).
# VOLT_REPLAY_COMPARE_ONLY=1 only compares the two .jsonl files already in <scratch> (the kit's own check uses it).
set -euo pipefail
umask 077
usage() { echo "usage: tools/ios/replay-compare.sh charges|rides|backup <folder> <scratch-folder>  (rides also takes --summaries first)" >&2; exit 2; }
summaries=0
if [[ $# -eq 4 && "${1:-}" == rides && "$2" == --summaries ]]; then summaries=1; set -- "$1" "$3" "$4"; fi
[[ $# -eq 3 ]] || usage
kind="$1"; folder="$2"; scratch="$3"
[[ "$kind" == charges || "$kind" == rides || "$kind" == backup ]] || usage
[[ -d "$folder" ]] || { echo "Not a folder: $folder" >&2; exit 2; }
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)"
mkdir -p -- "$scratch"
scratch="$(cd -- "$scratch" && pwd -P)"
folder="$(cd -- "$folder" && pwd -P)"
case "$scratch/" in "$REPO"/*) echo "The scratch folder must be outside the repository ($REPO)." >&2; exit 2 ;; esac
case "$scratch/" in "$folder"/*) echo "The scratch folder must be outside the replayed folder." >&2; exit 2 ;; esac
case "$folder/" in "$scratch"/*) echo "The replayed folder must be outside the scratch folder." >&2; exit 2 ;; esac
# The digests' raw work copies: removed on any exit, Ctrl-C included (the tools' own clean-up doesn't run when killed).
remove_work() { rm -rf -- "$scratch/java.jsonl.work" "$scratch/swift.jsonl.swift-work" "$scratch/swift-fill.jsonl.swift-work" "$scratch/swift-saved.jsonl.swift-work"; }
trap remove_work EXIT
trap 'remove_work; trap - EXIT; exit 130' INT TERM HUP
for work in "$scratch/java.jsonl.work" "$scratch/swift.jsonl.swift-work" "$scratch/swift-fill.jsonl.swift-work" "$scratch/swift-saved.jsonl.swift-work"; do
    [[ ! -e "$work" ]] || { echo "A work folder is left from an earlier run: $work (remove it first)." >&2; trap - EXIT; exit 2; }
done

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
[[ $swift_status -eq 0 ]] || { echo "volt-digest failed ($swift_status); see $scratch/swift-timing.txt" >&2; exit 2; }
cat "$scratch/swift-timing.txt" >&2
if [[ $summaries -eq 1 ]]; then
    # The saved summaries live in the scratch folder only (never in the input folder, checked above), new for each run.
    rm -rf -- "$scratch/summaries" "$scratch/swift-fill.jsonl" "$scratch/swift-saved.jsonl"
    for pass in fill saved; do
        set +e
        VOLT_DIGEST_SUMMARIES="$scratch/summaries" "$DIGEST" rides "$folder" "$scratch/swift-$pass.jsonl" 2>"$scratch/swift-$pass-timing.txt"
        swift_status=$?
        set -e
        [[ $swift_status -eq 0 ]] || { echo "volt-digest ($pass pass) failed ($swift_status); see $scratch/swift-$pass-timing.txt" >&2; exit 2; }
    done
fi
fi

compare() {
python3 -I - "$1" "$2" <<'PY'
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
same, differ, errors = 0, [], []
for name in names:
    a, b = java.get(name), swift.get(name)
    # An exception while processing is never a match, even on both sides ("unreadable" is a verdict; this isn't).
    failed = [side for side, row in (("java", a), ("swift", b)) if row is not None and "error" in row["digest"]]
    if failed:
        errors.append((name, " and ".join(failed)))
        continue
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
print(f"{same} of {len(names)} files match ({readable} readable by Java); {len(differ)} differ; {len(errors)} errored.")
for name, field, x, y in differ:
    print(f"DIFFERS {name}: {field}\n  java:  {shown(x, y)}\n  swift: {shown(y, x)}")
for name, sides in errors:
    print(f"ERROR {name}: an exception while processing it ({sides})")
sys.exit(1 if differ or errors else 0)
PY
}

set +e
compare "$scratch/java.jsonl" "$scratch/swift.jsonl"
status=$?
if [[ $summaries -eq 1 && "${VOLT_REPLAY_COMPARE_ONLY:-}" != 1 ]]; then
    for pass in fill saved; do
        echo "== saved summaries, $pass pass: $(grep '^volt-digest summaries:' "$scratch/swift-$pass-timing.txt" | sed 's/^volt-digest summaries: //'); $(grep '^volt-digest: ' "$scratch/swift-$pass-timing.txt" | sed 's/^volt-digest: //')"
        compare "$scratch/java.jsonl" "$scratch/swift-$pass.jsonl" || status=1
    done
fi
exit $status
