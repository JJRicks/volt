#!/usr/bin/env bash
# The replay kit's own check, on synthetic files only (CI: .github/workflows/ios.yml). tests/RealDataFixtures.java
# writes a charges folder and a rides folder with Volt's own stores and the parity exporters' fixture builders, damaged
# and unfinished files included; then:
#   1. charges: Java and Swift must agree on every file (replay-compare.sh exits 0), a read-only running journal included;
#   2. a tampered Swift line must be caught (exit 1), naming the file and field without printing a journal line;
#   3. a file the process can't read is reported as an error (exit 1), never as a match; a work folder inside the input
#      or left from an earlier run is refused (exit 2);
#   4. rides: Java and Swift must agree on every ride journal (kept, discarded, unfinished, recovered, damaged, and two the
#      iPhone app recorded: tests/fixtures/ios-app-ride, and ios-app-relaunch-ride across a relaunch), also when
#      Swift reads them through RideLibrary's saved summaries (--summaries): the first pass writes an entry for each
#      finished ride, the second serves every one of them from its entry, and both still match Java.
#   5. backups (Mac only; the Linux test build has no backup encryption): Java and Swift must stage every Java-written backup file the same way (refusals included); then VoltKit
#      writes each readable one again (volt-digest rewrite) and Java must read the iPhone's files the same way, with every
#      file and setting entry byte-identical to the Java-written original and every manifest field but the creation
#      time equal (the older full backup, written again as version 2, keeps only its app version code);
#      Then VoltKit restores the complete and the Scooters backup into the iPhone's own stores (AppBackupStorage, volt-digest
#      stores) and writes a backup from them: Java must read both with every field (but the creation time) and every
#      entry size equal, rides attached to the backup's scooters; and Java applies the complete one (IphoneBackupRestore) as Add
#      onto a phone with the same scooters under Android's own IDs (no second copy; everything lands under Android's IDs)
#      and as Replace everything (everything under the restored scooters);
#   6. neither digest tool may create its output over an existing file or inside the input folder.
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
java -cp "${NAVEE_BUILD_DIR:-$REPO/.local/build}/core-tests/classes" com.jjricks.volt.RealDataFixtures "$SCRATCH/charges" "$SCRATCH/rides" "$SCRATCH/backups"
# A ride the iPhone app recorded through its own path (RideRecordingTests' whole ride, against a simulated scooter):
# Android's Java must read it as the iPhone does.
cp "$REPO"/tests/fixtures/ios-app-ride/*.csv "$SCRATCH/rides/"
# A ride recorded across a termination and a Bluetooth relaunch (RelaunchTests): RECOVER, then the reconnect's GAP.
cp "$REPO"/tests/fixtures/ios-app-relaunch-ride/*.csv "$SCRATCH/rides/"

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
DIGEST="$(swift build -c release --package-path "$REPO/ios" --show-bin-path)/volt-digest"
export VOLT_PW="a long backup password"   # BackupTestStore.PASSWORD: synthetic
if [[ "$(uname -s)" == Linux ]]; then
    # VoltKit's Linux test build has no backup encryption (BackupPlatform.swift): the Mac job and the coordinator's Mac
    # check run these two steps.
    echo "== backups: skipped on Linux (no backup encryption in the Linux test build; the Mac runs them)"
else
echo "== backups (Java wrote them)"
VOLT_REPLAY_SKIP_BUILD=1 "$COMPARE" backup "$SCRATCH/backups" "$SCRATCH/out-backups"
python3 -I - "$SCRATCH/out-backups/java.jsonl" <<'PY'
import json, sys
rows = {r["name"]: r for r in (json.loads(line) for line in open(sys.argv[1], encoding="utf-8"))}
kinds = sorted(r["digest"].get("kind", "-") for r in rows.values() if r["readable"])
assert kinds == ["layout", "owner", "rides", "v1", "v2", "v2", "v2", "v2"], kinds
for name in ("wrong-password.voltbackup", "flipped-bit.voltbackup", "cut-short.voltbackup", "cut-at-terminal.voltbackup",
             "trailing-byte.voltbackup", "damaged.voltrides", "notes.txt", "layout-wrong.json"):
    assert not rows[name]["readable"] and rows[name]["digest"].get("refusal"), name
assert rows["wrong-password.voltbackup"]["digest"]["refusal"] == rows["flipped-bit.voltbackup"]["digest"]["refusal"]
for r in rows.values():
    for value in r["digest"].values():
        assert "SERIAL-A" not in value and "ABCDEF012345" not in value and "0A1B2C3D4E5F" not in value, r["name"]
print(f"backups: {len(rows)} files, kinds {kinds}")
PY

echo "== backups (the iPhone wrote them again; Java reads them)"
mkdir -p "$SCRATCH/rewritten"
for name in complete.voltbackup rides-and-settings.voltbackup scooters.voltbackup history-charges.voltbackup full-v1.voltbackup rides.voltrides; do
    "$DIGEST" rewrite "$SCRATCH/backups/$name" "$SCRATCH/rewritten/$name"
done
VOLT_REPLAY_SKIP_BUILD=1 "$COMPARE" backup "$SCRATCH/rewritten" "$SCRATCH/out-rewritten"
python3 -I - "$SCRATCH/out-backups/java.jsonl" "$SCRATCH/out-rewritten/java.jsonl" <<'PY'
import json, sys
original = {r["name"]: r for r in (json.loads(line) for line in open(sys.argv[1], encoding="utf-8"))}
rewritten = {r["name"]: r for r in (json.loads(line) for line in open(sys.argv[2], encoding="utf-8"))}
manifests = 0; tableless = []
for name, r in rewritten.items():
    assert r["readable"], f"Java could not read the iPhone's {name}: {r['digest'].get('refusal')}"
    o = original[name]["digest"]; d = r["digest"]
    # The older full backup is written again as a complete version 2 backup; everything else keeps its kind.
    assert d["kind"] == ("v2" if o["kind"] == "v1" else o["kind"]), name
    # A version 2 backup leaves out this phone's own settings (BackupRegistry's excluded keys), as Android's writer does,
    # so the older full backup's settings are compared only by the version 2 files.
    for key in ("categories", "sources", "profiles", "rides", "charges", "orphans", "history", "fileCount") + (("preferences",) if o["kind"] != "v1" else ()):
        assert d[key] == o[key], f"{name}: {key} differs after the iPhone wrote it"
    files = lambda dd: {k: v for k, v in dd.items() if k.startswith("entry files/") or k.startswith("entry database/")}
    assert files(d) == files(o), f"{name}: a file entry differs after the iPhone wrote it"
    if o["kind"] == "v2":
        prefs = lambda dd: {k: v for k, v in dd.items() if k.startswith("entry prefs/")}
        assert prefs(d) == prefs(o), f"{name}: a settings file is not byte-identical"
    # The manifest, field by field: everything but the creation time (the moment it was written again) must match. The
    # older full backup's manifest is a different format, so none of its fields can: written again it is a version 2
    # manifest (format volt-app-data, version 2, with a registry version, complete flag, categories and scooter count the
    # older one never had, and entries/total counting one settings file per category instead of preferences.bin), and
    # its app version code is not kept either: staging an older backup (Java's and VoltKit's alike) keeps no app version
    # code, so the rewrite writes 1, the lowest valid one. One version 2 field can't always match either: the scooter
    # count. Android's writer takes the scooter table from the phone's own scooter list (BackupArchive.profiles(live)),
    # whatever was picked; the rewrite's "phone" is the staged backup, which holds that list only when the backed-up
    # settings include it. Without it the rewrite writes no table (history-charges.voltbackup: 2 → 0), never a
    # different one.
    manifest = lambda dd: {k: v for k, v in dd.items() if k.startswith("manifest") and k != "manifest created"}
    assert "manifest created" in o and "manifest created" in d and manifest(o).get("manifest") != "unreadable", name
    if o["kind"] == "v1":
        assert o["manifest format"] == "volt-full-app-data" and d["manifest appVersionCode"] == "1", name
        assert d["manifest format"] == "volt-app-data" and d["manifest version"] == "2", name
    else:
        if d.get("manifest profiles") == "0" and o.get("manifest complete") == "false":
            d = {k: v for k, v in d.items() if k != "manifest profiles"}; o = {k: v for k, v in o.items() if k != "manifest profiles"}
            tableless.append(name)
        assert manifest(d) == manifest(o), f"{name}: manifest differs after the iPhone wrote it: " + \
            ", ".join(k for k in sorted(set(manifest(d)) | set(manifest(o))) if manifest(d).get(k) != manifest(o).get(k))
    manifests += 1
print(f"rewritten: {len(rewritten)} files read back by Java, entries identical, {manifests} manifests field by field (scooter table not carried: {tableless or 'none'})")
PY

echo "== backups (restored into the iPhone's own stores, then written from them; Java reads them)"
mkdir -p "$SCRATCH/stores"
for name in complete.voltbackup scooters.voltbackup; do
    "$DIGEST" stores "$SCRATCH/backups/$name" "$SCRATCH/stores/$name"
done
VOLT_REPLAY_SKIP_BUILD=1 "$COMPARE" backup "$SCRATCH/stores" "$SCRATCH/out-stores"
python3 -I - "$SCRATCH/out-backups/java.jsonl" "$SCRATCH/out-stores/java.jsonl" <<'PY'
import json, sys
original = {r["name"]: r for r in (json.loads(line) for line in open(sys.argv[1], encoding="utf-8"))}
stores = {r["name"]: r for r in (json.loads(line) for line in open(sys.argv[2], encoding="utf-8"))}
assert sorted(stores) == ["complete.voltbackup", "scooters.voltbackup"], sorted(stores)
for name, r in stores.items():
    assert r["readable"], f"Java could not read the iPhone stores' {name}: {r['digest'].get('refusal')}"
    o = dict(original[name]["digest"]); d = dict(r["digest"])
    # The complete backup is restored with Replace everything; the Scooters backup with Add, which (as on Android) never
    # takes the older single-scooter settings (BackupRegistry's "scooter" namespace, Replace only): the only setting left out.
    if name == "scooters.voltbackup":
        drop = "scooter:string=1,int=1 "
        assert drop in o["preferences"] and drop not in d["preferences"], name
        for key in ("preferences", "prefs prefs/scooters.bin"): o[key] = o[key].replace(drop, "")
        for key in ("totalBytes", "manifest total", "manifest categories", "entry prefs/scooters.bin", "entry manifest.bin"): o.pop(key); d.pop(key)
    # Every field but the creation time matches: kinds, categories and counts, the scooter table, rides attached to a
    # scooter of the backup (orphans 0), charges, history profiles, settings by type, the manifest field by field.
    fields = lambda dd: {k: v for k, v in dd.items() if not k.startswith("entry ") and k != "manifest created"}
    assert fields(d) == fields(o), f"{name}: " + ", ".join(k for k in sorted(set(fields(d)) | set(fields(o))) if fields(d).get(k) != fields(o).get(k))
    assert d["orphans"] == "0" and d["profiles"] == "2", name
    # Every entry is there with the same size. Bytes differ only in the scooter IDs' spelling: the iPhone keeps a scooter
    # as SavedScooter.id.uuidString (upper case), so a restore brings Android's lower-case IDs to it, everywhere at once.
    sizes = lambda dd: {k: v.split(" ")[0] for k, v in dd.items() if k.startswith("entry ")}
    assert sizes(d) == sizes(o), f"{name}: entries differ"
print(f"stores: {len(stores)} backups restored into the iPhone's stores, written again and read by Java; every field and entry size equal")
PY
echo "== the way back: Java applies the backup the iPhone's stores wrote (Add onto Android's own scooters, and Replace everything)"
java -cp "${NAVEE_BUILD_DIR:-$REPO/.local/build}/core-tests/classes" com.jjricks.volt.IphoneBackupRestore "$SCRATCH/stores/complete.voltbackup" "$SCRATCH/way-back"
fi

echo "== a digest never creates its output over a file or inside the input folder"
cp "$SCRATCH/backups/notes.txt" "$SCRATCH/keep.txt"
for side in java swift; do
    set +e
    if [[ $side == java ]]; then
        java -cp "${NAVEE_BUILD_DIR:-$REPO/.local/build}/core-tests/classes" com.jjricks.volt.RealDataDigest backup "$SCRATCH/backups" "$SCRATCH/backups/notes.txt" 2>/dev/null; a=$?
        java -cp "${NAVEE_BUILD_DIR:-$REPO/.local/build}/core-tests/classes" com.jjricks.volt.RealDataDigest backup "$SCRATCH/backups" "$SCRATCH/backups/new.jsonl" 2>/dev/null; b=$?
        java -cp "${NAVEE_BUILD_DIR:-$REPO/.local/build}/core-tests/classes" com.jjricks.volt.RealDataDigest backup "$SCRATCH/rides" "$SCRATCH/keep.txt" 2>/dev/null; c=$?
    else
        "$DIGEST" backup "$SCRATCH/backups" "$SCRATCH/backups/notes.txt" 2>/dev/null; a=$?
        "$DIGEST" backup "$SCRATCH/backups" "$SCRATCH/backups/new.jsonl" 2>/dev/null; b=$?
        "$DIGEST" backup "$SCRATCH/rides" "$SCRATCH/keep.txt" 2>/dev/null; c=$?
    fi
    set -e
    [[ $a -eq 2 && $b -eq 2 && $c -eq 2 ]] || { echo "$side: expected refusals (2 2 2), got $a $b $c" >&2; exit 1; }
    [[ ! -e "$SCRATCH/backups/new.jsonl" ]] || { echo "$side created an output inside the input folder" >&2; exit 1; }
    cmp -s "$SCRATCH/backups/notes.txt" "$SCRATCH/keep.txt" || { echo "$side changed an input file" >&2; exit 1; }
done
echo "refused, as expected"
echo "replay kit: OK"
