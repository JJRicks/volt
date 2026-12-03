#!/usr/bin/env python3
"""Which CI jobs a run needs (ios/README.md, "What runs where"; tests/ci-plan-test.py holds every rule to cases).

Two workflows call it from a small ubuntu job, and print its key=value lines into $GITHUB_OUTPUT:

  ci_plan.py ios --sha SHA --branch BRANCH [--pr N]      (.github/workflows/ios.yml, job plan)
      run=true|false   false: this run checks nothing (its commit is no longer the branch's head, or another run
                       for the same commit is already covering it); the workflow then cancels the run.
      app=true|false   whether the Mac job is needed.
  ci_plan.py english [--pr N]                             (.github/workflows/tests.yml, job changes)
      english=true|false   whether english-proof is needed.

The decisions are the pure functions below; main() only reads GitHub through `gh api` (GH_TOKEN, GITHUB_REPOSITORY,
GITHUB_EVENT_NAME, GITHUB_RUN_ID from the job's environment). Any question GitHub can't answer means "run it", and
the workflows read only an explicit "false" as "skip": a crash fails the step (pipefail) and a missing answer runs.
"""
import argparse
import fnmatch
import json
import os
import subprocess
import sys

# GitHub lists at most 3000 files for a pull request; a list that long may be cut short.
FILE_LIMIT = 3000

# The Mac job may skip a pull request whose every path is one of these (Java, docs, parity data, Markdown outside
# ios/App), unless it is also a backup or replay-kit path below.
MAC_SKIPPABLE = ["src/*", "tests/*", "docs/*", "ios/Parity/*", "*.md"]
# The Mac job runs the replay kit's backup steps and the encrypted backup cases, which Linux can't: anything that can
# change the backup parity data or the kit's backups needs it.
MAC_BACKUP = [
    "ios/Parity/backup-*",
    "src/com/jjricks/volt/Backup*.java",
    "src/com/jjricks/volt/AppDataArchive.java",
    "src/com/jjricks/volt/AppDataBackup.java",
    "src/com/jjricks/volt/RideArchive.java",
    "src/com/jjricks/volt/RideBackup.java",
    "src/com/jjricks/volt/KeyBackups.java",
    "tests/ParityExportBackup*.java",
    "tests/RealData*.java",
    # The kit's backup files come from BackupTestStore's rich data, which uses BackupArchiveTest and BackupPlanTest.
    "tests/Backup*.java",
    # The phone rides in the kit's backups (the encrypted backup replay of tests/fixtures/ios-app-ride) are stored by it.
    "src/com/jjricks/volt/PhoneRideStore.java",
]
# english-proof may skip a pull request whose every path is one of these: iPhone files and the parity exporters,
# which the Android app never reads.
ENGLISH_SKIPPABLE = ["ios/*", "tests/ParityExport*.java", "tests/parity-exports.tsv"]

FAILED = {"failure", "cancelled", "timed_out", "startup_failure"}


def _matches(path, patterns):
    return any(fnmatch.fnmatchcase(path, p) for p in patterns)


def _usable(paths, file_count):
    """A file list a skip may rely on: read, not empty, not at GitHub's limit."""
    return paths is not None and 0 < file_count < FILE_LIMIT


def mac_needed(event, paths, file_count):
    """paths: every changed path plus every renamed file's old path, or None if unreadable."""
    if event != "pull_request" or not _usable(paths, file_count):
        return True
    for path in paths:
        if path.startswith("ios/App/") or _matches(path, MAC_BACKUP) or not _matches(path, MAC_SKIPPABLE):
            return True
    return False


def english_needed(event, paths, file_count):
    if event != "pull_request" or not _usable(paths, file_count):
        return True
    return not all(_matches(path, ENGLISH_SKIPPABLE) for path in paths)


def is_stale(event, sha, head_sha, later_has_run=False):
    """The run's commit is no longer its pull request's (or branch's) head. Unknown head: not stale.

    For a push to main, only when a commit after this one (the head or one before it) has a run of this workflow that
    counts (run_counts): a push that touches no iPhone file starts no run of this workflow, so main's run for an
    iPhone merge may be the only one even when main has already moved on, and it is the backstop for what the pull
    requests' checks missed.
    """
    if not head_sha or head_sha == sha:
        return False
    return later_has_run if event == "push" else True


def run_counts(run, jobs=()):
    """Whether a later commit's run checks what this one would: still going (planning included), or finished
    successfully with a job past its plan. A run cancelled or failed, or one whose plan stood it down (its other jobs
    skipped), checks nothing."""
    if run.get("status") != "completed":
        return True
    return run.get("conclusion") == "success" and any(
        j.get("name") != "plan" and j.get("conclusion") == "success" for j in jobs)


def _start(run):
    # run_started_at moves when a run is re-run (its id doesn't), so a re-run of an old run counts as the newest.
    return (run.get("run_started_at") or "", run["id"])


def covering_run(me, runs):
    """The id of another unfinished run for the same commit that started before this one and still covers it, or None.

    A run stops covering once one of its jobs has failed or been cancelled, or once it has skipped its Mac job (a
    hand-started run then goes ahead to get the Mac checks). A run whose jobs haven't been planned yet still covers.
    """
    for run in sorted(runs, key=_start):
        if run["id"] == me["id"] or run.get("status") == "completed" or _start(run) >= _start(me):
            continue
        jobs = run.get("jobs") or []
        if any(j.get("conclusion") in FAILED for j in jobs):
            continue
        if any(j.get("name") == "app" and j.get("conclusion") == "skipped" for j in jobs):
            continue
        return run["id"]
    return None


# ---- reading GitHub (not unit-tested; every failure falls back to "run it") ----

def _gh(path, jq=None, paginate=False):
    cmd = ["gh", "api"] + (["--paginate"] if paginate else []) + [path] + (["--jq", jq] if jq else [])
    return subprocess.run(cmd, check=True, capture_output=True, text=True).stdout


def _changed_paths(repo, pr):
    """(paths, file_count), or (None, 0) if the list can't be read."""
    try:
        out = _gh(f"repos/{repo}/pulls/{pr}/files?per_page=100",
                  jq='.[] | [.filename, (.previous_filename // "")] | @tsv', paginate=True)
    except (subprocess.CalledProcessError, OSError):
        return None, 0
    rows = [line.split("\t") for line in out.splitlines() if line]
    paths = [p for row in rows for p in row if p]
    return paths, len(rows)


def _head(repo, pr, branch):
    """The head commit, or "" when GitHub's answer isn't one (an error, an empty or malformed reply)."""
    try:
        if pr:
            head = _gh(f"repos/{repo}/pulls/{pr}", jq=".head.sha").strip()
        else:
            head = _gh(f"repos/{repo}/git/ref/heads/{branch}", jq=".object.sha").strip()
    except (subprocess.CalledProcessError, OSError):
        return ""
    return head if len(head) == 40 and all(c in "0123456789abcdef" for c in head) else ""


# The newest commits after this one that a push's plan asks about (GitHub's compare lists up to 250).
LATER_COMMITS = 20


def _later_has_run(repo, sha, head, run_id):
    """Whether a commit after sha, up to head, has a run of this workflow that counts (run_counts). An unreadable
    answer is no (the older run then goes ahead)."""
    try:
        me = json.loads(_gh(f"repos/{repo}/actions/runs/{run_id}", jq="{path}"))
        workflow = os.path.basename(me["path"])
        later = [line.strip() for line in _gh(f"repos/{repo}/compare/{sha}...{head}", jq=".commits[].sha").splitlines()
                 if line.strip()]
        for commit in reversed(later[-LATER_COMMITS:]):
            out = _gh(f"repos/{repo}/actions/workflows/{workflow}/runs?head_sha={commit}&per_page=100",
                      jq=".workflow_runs[] | {id, status, conclusion}")
            for run in (json.loads(line) for line in out.splitlines() if line):
                jobs = []
                if run.get("status") == "completed" and run.get("conclusion") == "success":
                    out = _gh(f"repos/{repo}/actions/runs/{run['id']}/jobs", jq=".jobs[] | {name, conclusion}")
                    jobs = [json.loads(line) for line in out.splitlines() if line]
                if run_counts(run, jobs):
                    return True
        return False
    except (subprocess.CalledProcessError, OSError, ValueError, KeyError, TypeError, AttributeError):
        return False


def _runs(repo, sha, run_id):
    """(me, other runs of this workflow for the commit, with their jobs), or (None, []) if unreadable."""
    try:
        me = json.loads(_gh(f"repos/{repo}/actions/runs/{run_id}", jq="{id, run_started_at, status, path}"))
        workflow = os.path.basename(me["path"])
        if not isinstance(me["id"], int):
            return None, []
        out = _gh(f"repos/{repo}/actions/workflows/{workflow}/runs?head_sha={sha}&per_page=100",
                  jq=".workflow_runs[] | {id, run_started_at, status}")
        runs = [json.loads(line) for line in out.splitlines() if line]
        for run in runs:
            if run["id"] != me["id"] and run["status"] != "completed":
                jobs = _gh(f"repos/{repo}/actions/runs/{run['id']}/jobs", jq=".jobs[] | {name, conclusion}")
                run["jobs"] = [json.loads(line) for line in jobs.splitlines() if line]
        return me, runs
    except (subprocess.CalledProcessError, OSError, ValueError, KeyError, TypeError):
        return None, []


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["ios", "english"])
    ap.add_argument("--sha", default="")
    ap.add_argument("--branch", default="")
    ap.add_argument("--pr", default="")
    args = ap.parse_args(argv)
    repo, event = os.environ["GITHUB_REPOSITORY"], os.environ["GITHUB_EVENT_NAME"]

    paths, count = (None, 0)
    if event == "pull_request":
        paths, count = _changed_paths(repo, args.pr)
        print(f"{count} changed file(s):", *(paths or ["(unreadable)"]), sep="\n  ", file=sys.stderr)

    if args.mode == "english":
        print(f"english={str(english_needed(event, paths, count)).lower()}")
        return 0

    run = True
    head = _head(repo, args.pr, args.branch)
    later_has_run = (event == "push" and bool(head) and head != args.sha and
                     _later_has_run(repo, args.sha, head, os.environ["GITHUB_RUN_ID"]))
    if is_stale(event, args.sha, head, later_has_run):
        print(f"{args.sha} is no longer the head ({head}): a newer commit's run checks the branch.", file=sys.stderr)
        run = False
    else:
        me, runs = _runs(repo, args.sha, os.environ["GITHUB_RUN_ID"])
        other = covering_run(me, runs) if me else None
        if other:
            print(f"Run {other} is already checking {args.sha}.", file=sys.stderr)
            run = False
    print(f"run={str(run).lower()}")
    print(f"app={str(mac_needed(event, paths, count)).lower()}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
