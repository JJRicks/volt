#!/usr/bin/env python3
"""Cases for tools/ci/ci_plan.py: which CI jobs run for which changed paths and events, duplicate runs, stale commits."""
import contextlib
import io
import os
import subprocess
import sys
import unittest
from unittest import mock

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools", "ci"))
import ci_plan  # noqa: E402
import ios_paths_check  # noqa: E402

PR = "pull_request"


def mac(paths, event=PR, count=None):
    return ci_plan.mac_needed(event, paths, len(paths) if count is None and paths is not None else (count or 0))


def english(paths, event=PR, count=None):
    return ci_plan.english_needed(event, paths, len(paths) if count is None and paths is not None else (count or 0))


class EnglishProof(unittest.TestCase):
    def test_iphone_only_skips(self):
        for paths in (["ios/VoltKit/Sources/VoltKit/Session.swift"], ["ios/App/Sources/AppModel.swift"],
                      ["ios/Parity/rides-v1.json", "ios/README.md"], ["tests/ParityExport.java"],
                      ["tests/ParityExportBackup.java"], ["tests/parity-exports.tsv"],
                      ["ios/Package.swift", "tests/ParityExportText.java", "tests/parity-exports.tsv"]):
            self.assertFalse(english(paths), paths)

    def test_anything_else_runs(self):
        for path in ("src/com/jjricks/volt/Protocol.java", "res/values/strings.xml", "l10n/lang/de.json",
                     "tools/l10n/gen_ios_catalog.py", "tools/ios/replay-check.sh", "tools/ci/ci_plan.py",
                     ".github/workflows/ios.yml", ".github/workflows/tests.yml", "tests/run.sh",
                     "tests/RealDataFixtures.java", "tests/ci-plan-test.py", "README.md", "docs/x.md",
                     "tests/ParityExport.java.orig", "tests/sub/ParityExportX.java", "iosx/a.swift"):
            self.assertTrue(english(["ios/App/Sources/A.swift", path]), path)

    def test_the_android_manifest_runs_it(self):
        # Not an iPhone-only file: the Android app's version code lives there.
        self.assertTrue(english(["AndroidManifest.xml"]))
        self.assertTrue(english(["AndroidManifest.xml", "ios/VoltKit/Sources/VoltKit/App/AppBackup.swift"]))

    def test_a_rename_out_of_ios_runs(self):
        # The files API lists the new path and the old one; the new one is under src/.
        self.assertTrue(english(["src/com/jjricks/volt/Moved.java", "ios/VoltKit/Sources/VoltKit/Moved.swift"], count=1))

    def test_a_rename_into_ios_from_src_runs(self):
        self.assertTrue(english(["ios/Moved.swift", "src/com/jjricks/volt/Moved.java"], count=1))

    def test_unreadable_empty_or_at_the_limit_runs(self):
        self.assertTrue(english(None))
        self.assertTrue(english([]))
        self.assertTrue(english(["ios/a.swift"] * 3000))
        self.assertTrue(english(["ios/a.swift"], count=3000))
        self.assertFalse(english(["ios/a.swift"] * 2999))

    def test_pushes_and_hand_started_runs_always_run(self):
        for event in ("push", "workflow_dispatch"):
            self.assertTrue(english(["ios/a.swift"], event=event))


class MacJob(unittest.TestCase):
    def test_skippable_paths_skip(self):
        for paths in (["src/com/jjricks/volt/Protocol.java"], ["tests/ParityExportRides.java"], ["docs/x.md"],
                      ["ios/Parity/rides-v1.json"], ["ios/README.md"], ["README.md"], ["tests/run.sh"]):
            self.assertFalse(mac(paths), paths)

    def test_app_and_package_paths_run(self):
        for path in ("ios/App/Sources/A.swift", "ios/App/README.md", "ios/VoltKit/Sources/VoltKit/A.swift",
                     "ios/VoltKit/Tests/VoltKitTests/A.swift", "ios/Package.swift", "ios/Tools/volt-digest/x.swift",
                     ".github/workflows/ios.yml", "tools/ios/replay-check.sh", "tools/ci/ci_plan.py",
                     "res/font/saira_bold.ttf", "res/values/strings.xml", "l10n/lang/de.json"):
            self.assertTrue(mac(["docs/x.md", path]), path)

    def test_backup_paths_need_the_mac(self):
        for path in ("ios/Parity/backup-v1.json", "ios/Parity/backup-container-v1.json",
                     "src/com/jjricks/volt/BackupEngine.java", "src/com/jjricks/volt/BackupCrypto.java",
                     "src/com/jjricks/volt/AppDataArchive.java", "src/com/jjricks/volt/AppDataBackup.java",
                     "src/com/jjricks/volt/RideArchive.java", "src/com/jjricks/volt/RideBackup.java",
                     "src/com/jjricks/volt/KeyBackups.java", "tests/ParityExportBackup.java",
                     "tests/ParityExportBackupContainer.java", "tests/RealDataFixtures.java", "tests/RealDataDigest.java",
                     "tests/BackupTestStore.java", "tests/BackupArchiveTest.java", "tests/BackupPlanTest.java"):
            self.assertTrue(mac(["src/com/jjricks/volt/Protocol.java", path]), path)

    def test_the_android_manifest_needs_the_mac(self):
        self.assertTrue(mac(["AndroidManifest.xml"]))

    def test_a_rename_out_of_ios_app_runs(self):
        self.assertTrue(mac(["src/com/jjricks/volt/Moved.java", "ios/App/Sources/Moved.swift"], count=1))

    def test_unreadable_empty_or_at_the_limit_runs(self):
        self.assertTrue(mac(None))
        self.assertTrue(mac([]))
        self.assertTrue(mac(["src/a.java"] * 3000))
        self.assertFalse(mac(["src/a.java"] * 2999))

    def test_pushes_and_hand_started_runs_always_run(self):
        for event in ("push", "workflow_dispatch"):
            self.assertTrue(mac(["docs/x.md"], event=event))


class IosPaths(unittest.TestCase):
    """tools/ci/ios_paths_check.py: GitHub's path-filter globs and the generated block."""

    def test_globs(self):
        cover = ios_paths_check.covered
        self.assertTrue(cover("tests/ParityExportRiding.java", ["tests/ParityExport*.java"]))
        self.assertTrue(cover("tests/ParityExportRidingStats.java", ["tests/ParityExport*.java"]))
        self.assertFalse(cover("tests/sub/ParityExportX.java", ["tests/ParityExport*.java"]))
        self.assertTrue(cover("ios/VoltKit/Sources/A.swift", ["ios/**"]))
        self.assertTrue(cover("res/values-de/strings_backup.xml", ["res/values*/strings*.xml"]))
        self.assertTrue(cover("AndroidManifest.xml", ["AndroidManifest.xml"]))
        self.assertFalse(cover("app/AndroidManifest.xml", ["AndroidManifest.xml"]))
        self.assertFalse(cover("src/com/jjricks/volt/Protocol.java", ["src/com/jjricks/volt/Proto?.java"]))

    def test_reads_the_list_and_rewrites_only_the_block(self):
        text = ("on:\n  push:\n    paths: &ios-paths\n      - 'ios/**'\n      # note\n"
                f"      {ios_paths_check.BEGIN}\n      - 'src/Old.java'\n      {ios_paths_check.END}\n"
                "  pull_request:\n    paths: *ios-paths\n")
        self.assertEqual(ios_paths_check.workflow_paths(text), ["ios/**", "src/Old.java"])
        self.assertEqual(ios_paths_check.hand_patterns(text), ["ios/**"])
        out = ios_paths_check.write_block(text, ["src/B.java", "src/A.java"])
        self.assertEqual(ios_paths_check.workflow_paths(out), ["ios/**", "src/A.java", "src/B.java"])
        self.assertTrue(out.endswith("  pull_request:\n    paths: *ios-paths\n"))

    def test_this_repository_is_covered(self):
        root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()) as err:
            status = ios_paths_check.main(["--root", root])
        self.assertEqual(status, 0, err.getvalue())


def run(id, started, status="in_progress", jobs=None):
    return {"id": id, "run_started_at": started, "status": status, "jobs": jobs or []}


class Duplicates(unittest.TestCase):
    def test_an_earlier_unfinished_run_covers(self):
        me = run(20, "2026-12-02T10:05:00Z")
        self.assertEqual(ci_plan.covering_run(me, [run(10, "2026-12-02T10:00:00Z"), me]), 10)

    def test_the_earliest_goes_ahead(self):
        me = run(10, "2026-12-02T10:00:00Z")
        self.assertIsNone(ci_plan.covering_run(me, [me, run(20, "2026-12-02T10:05:00Z", status="queued")]))

    def test_a_finished_run_doesnt_cover(self):
        me = run(20, "2026-12-02T10:05:00Z")
        self.assertIsNone(ci_plan.covering_run(me, [run(10, "2026-12-02T10:00:00Z", status="completed"), me]))

    def test_a_run_with_a_failed_job_doesnt_cover(self):
        me = run(20, "2026-12-02T10:05:00Z")
        for conclusion in ("failure", "cancelled", "timed_out"):
            earlier = run(10, "2026-12-02T10:00:00Z", jobs=[{"name": "swift", "conclusion": conclusion},
                                                            {"name": "app", "conclusion": None}])
            self.assertIsNone(ci_plan.covering_run(me, [earlier, me]), conclusion)

    def test_a_run_that_skipped_the_mac_doesnt_cover(self):
        me = run(20, "2026-12-02T10:05:00Z")
        earlier = run(10, "2026-12-02T10:00:00Z", jobs=[{"name": "plan", "conclusion": "success"},
                                                        {"name": "swift", "conclusion": None},
                                                        {"name": "app", "conclusion": "skipped"}])
        self.assertIsNone(ci_plan.covering_run(me, [earlier, me]))

    def test_a_run_still_planning_or_going_covers(self):
        me = run(20, "2026-12-02T10:05:00Z")
        earlier = run(10, "2026-12-02T10:00:00Z", jobs=[{"name": "plan", "conclusion": "success"},
                                                        {"name": "swift", "conclusion": "success"},
                                                        {"name": "app", "conclusion": None}])
        self.assertEqual(ci_plan.covering_run(me, [earlier, me]), 10)
        self.assertEqual(ci_plan.covering_run(me, [run(10, "2026-12-02T10:00:00Z"), me]), 10)

    def test_a_rerun_of_an_older_run_defers_to_the_newer_one(self):
        # Run 10 finished, run 20 started; then run 10 is re-run: same id, later start. It must not go ahead of 20.
        me = run(10, "2026-12-02T10:10:00Z")
        self.assertEqual(ci_plan.covering_run(me, [me, run(20, "2026-12-02T10:05:00Z")]), 20)
        # And run 20, planning after the re-run started, goes ahead (the re-run started later).
        me20 = run(20, "2026-12-02T10:05:00Z")
        self.assertIsNone(ci_plan.covering_run(me20, [run(10, "2026-12-02T10:10:00Z"), me20]))

    def test_same_start_falls_back_to_id(self):
        me = run(20, "2026-12-02T10:00:00Z")
        self.assertEqual(ci_plan.covering_run(me, [run(10, "2026-12-02T10:00:00Z"), me]), 10)
        me10 = run(10, "2026-12-02T10:00:00Z")
        self.assertIsNone(ci_plan.covering_run(me10, [me10, run(20, "2026-12-02T10:00:00Z")]))

    def test_no_other_runs(self):
        me = run(20, "2026-12-02T10:05:00Z")
        self.assertIsNone(ci_plan.covering_run(me, [me]))
        self.assertIsNone(ci_plan.covering_run(me, []))


class Stale(unittest.TestCase):
    def test_head_moved(self):
        for event in ("pull_request", "workflow_dispatch"):
            self.assertTrue(ci_plan.is_stale(event, "a" * 40, "b" * 40), event)

    def test_still_head_or_unknown(self):
        self.assertFalse(ci_plan.is_stale("pull_request", "a" * 40, "a" * 40))
        self.assertFalse(ci_plan.is_stale("pull_request", "a" * 40, ""))

    def test_a_push_to_main_only_when_the_newer_head_has_a_run(self):
        # An iPhone merge, then a docs-only merge seconds later (which starts no run of this workflow): main's run for
        # the iPhone merge still checks it.
        self.assertFalse(ci_plan.is_stale("push", "a" * 40, "b" * 40))
        self.assertFalse(ci_plan.is_stale("push", "a" * 40, "b" * 40, head_has_run=False))
        # Two iPhone merges seconds apart: the newer one has its own run, so the older stands down.
        self.assertTrue(ci_plan.is_stale("push", "a" * 40, "b" * 40, head_has_run=True))
        self.assertFalse(ci_plan.is_stale("push", "a" * 40, "a" * 40, head_has_run=True))
        self.assertFalse(ci_plan.is_stale("push", "a" * 40, "", head_has_run=True))


class Main(unittest.TestCase):
    """main() with GitHub answering badly: every answer must still mean "run it"."""

    ENV = {"GITHUB_REPOSITORY": "o/r", "GITHUB_RUN_ID": "7"}
    SHA = "a" * 40

    def run_main(self, gh, mode, event):
        # As the workflows pass it: a pull request number only for a pull_request event.
        argv = [mode, "--pr", "5" if event == "pull_request" else ""] + (["--sha", self.SHA, "--branch", "b"] if mode == "ios" else [])
        out, err = io.StringIO(), io.StringIO()
        with mock.patch.dict(os.environ, dict(self.ENV, GITHUB_EVENT_NAME=event)), \
                mock.patch.object(ci_plan, "_gh", gh), contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            self.assertEqual(ci_plan.main(argv), 0)
        return dict(line.split("=", 1) for line in out.getvalue().split())

    @staticmethod
    def failing(*args, **kwargs):
        raise subprocess.CalledProcessError(1, "gh")

    BROKEN = {
        "error": failing.__func__,
        "empty": lambda *a, **k: "",
        "malformed": lambda *a, **k: "{not json\n<html>",
    }

    def test_english_runs_on_any_broken_answer(self):
        for name, gh in self.BROKEN.items():
            self.assertEqual(self.run_main(gh, "english", "pull_request"), {"english": "true"}, name)

    def test_ios_runs_on_any_broken_answer(self):
        for event in ("pull_request", "workflow_dispatch", "push"):
            for name, gh in self.BROKEN.items():
                self.assertEqual(self.run_main(gh, "ios", event), {"run": "true", "app": "true"}, (event, name))

    def test_a_push_to_main_stands_down_only_for_a_newer_run(self):
        def gh_for(total):
            def gh(path, jq=None, paginate=False):
                if path.startswith("repos/o/r/git/ref/heads/"):
                    return "b" * 40 + "\n"
                if jq == "{path}":
                    return '{"path": ".github/workflows/ios.yml"}'
                if ("runs?head_sha=" + "b" * 40) in path:
                    return f"{total}\n"
                return ""
            return gh
        self.assertEqual(self.run_main(gh_for(0), "ios", "push"), {"run": "true", "app": "true"})
        self.assertEqual(self.run_main(gh_for(2), "ios", "push"), {"run": "false", "app": "true"})

    def test_an_exception_in_main_exits_non_zero(self):
        script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools", "ci", "ci_plan.py")
        env = {k: v for k, v in os.environ.items() if k not in ("GITHUB_REPOSITORY", "GITHUB_EVENT_NAME")}
        result = subprocess.run([sys.executable, "-I", script, "english"], env=env, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")


if __name__ == "__main__":
    unittest.main(verbosity=1)
