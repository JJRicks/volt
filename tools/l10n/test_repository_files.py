"""The committed l10n/ files keep their formats: languages, glossary, ledgers and lint baselines."""

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_catalog  # noqa: E402
import hardcoded_lint  # noqa: E402
import l10nlib  # noqa: E402
import ledger_check  # noqa: E402
import translib  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
L10N = os.path.join(ROOT, "l10n")
GLOSSARY_HEADER = ("id", "term", "definition", "pos", "dnt", "safety", "source")


class RepositoryFilesTest(unittest.TestCase):
    def test_languages(self):
        languages = gen_catalog.load_languages(os.path.join(L10N, "lang"))
        english = languages[0]
        self.assertEqual((english.tag, english.folder, english.status, english.plurals), ("en", "values", "stable", "one,other"))

    def test_glossaries(self):
        directory = os.path.join(L10N, "glossary")
        self.assertIn("en.tsv", os.listdir(directory))
        for name in os.listdir(directory):
            if not name.endswith(".tsv"):
                continue
            _, rows = l10nlib.read_tsv(l10nlib.read_text(os.path.join(directory, name)), GLOSSARY_HEADER)
            ids = [fields[0] for _, fields in rows]
            self.assertEqual(len(ids), len(set(ids)), name)
            for line, (term_id, term, definition, pos, dnt, safety, source) in rows:
                where = "%s:%d" % (name, line)
                self.assertRegex(term_id, r"^[a-z][a-z0-9-]*$", where)
                self.assertTrue(term and definition and pos and source, where)
                self.assertIn(dnt, ("yes", "no"), where)
                self.assertTrue(safety == "-" or safety in gen_catalog.SAFETY, where)
                # One matchable term and one part of speech per row; aliases get rows of their own.
                self.assertNotIn(";", term, where)
                self.assertNotIn("(", term, where)
                self.assertNotIn(";", pos, where)
            if name == "en.tsv":
                self.assertGreaterEqual(len(rows), 50)
                for term_id in ("not-affiliated", "owner-key", "handlebar-pin"):
                    self.assertIn(term_id, ids)

    def test_committed_glossaries_pass_glossary_check(self):
        self.assertEqual(translib.committed_glossary_problems(translib.Paths(ROOT)), {})

    def test_ledgers_parse(self):
        directory = os.path.join(L10N, "ledger")
        for name in sorted(os.listdir(directory)) if os.path.isdir(directory) else []:
            if name.endswith(".tsv"):
                ledger_check.parse_ledger(l10nlib.read_text(os.path.join(directory, name)), name)

    def test_golden_reports_see_the_catalog_and_stay_off_it(self):
        """G9: the classes the reports reach may use T, M and Msg, so golden.sh compiles GoldenReports with the
        generated catalog on the sourcepath (B3, B4, B5 and B9 could not otherwise touch Telemetry, ModelRegistry,
        ChargeScheduleController or GuidedTest); the reports themselves must still come out the same with a
        non-English text source and with one that throws on any use."""
        script = l10nlib.read_text(os.path.join(ROOT, "tests", "l10n", "golden.sh"))
        self.assertIn('gen_catalog.py" --res "$APP_DIR/res" --lang "$APP_DIR/l10n/lang" --out "$WORK/gen"', script)
        code = "\n".join(line for line in script.splitlines() if not line.lstrip().startswith("#"))
        self.assertNotIn("--android", code)
        self.assertIn('-sourcepath "$APP_DIR/src:$WORK/gen"', script)
        self.assertIn("for text in foreign throwing; do", script)
        self.assertIn('com.jjricks.volt.GoldenReports "$out" "$text"', script)
        self.assertIn('elif ! diff -r "$first" "$out"', script)
        reports = l10nlib.read_text(os.path.join(ROOT, "tests", "l10n", "GoldenReports.java"))
        self.assertIn('T.install(textSource(args.length == 2 ? args[1] : "english"));', reports)
        for source in ('case "foreign"', 'case "throwing"', 'public String language() { return "de"; }',
                       'throw new AssertionError("a report read catalog text "'):
            self.assertIn(source, reports)

    def test_ci_checks_the_shipped_languages(self):
        workflow = l10nlib.read_text(os.path.join(ROOT, ".github", "workflows", "tests.yml"))
        gates = workflow[workflow.index("Localization proof gates"):workflow.index("web-setup:")]
        self.assertIn("python3 tools/l10n/ship_check.py\n", gates)
        self.assertNotIn("--release", gates, "pull requests run the report-only mode; releases run --release")

    def test_releasing_runs_the_strict_ship_check(self):
        steps = l10nlib.read_text(os.path.join(ROOT, "RELEASING.md"))
        strict = steps.index("python3 tools/l10n/ship_check.py --release --aapt required")
        # On the merged release commit: final merges first, then the strict check, then the same-SHA check and the tag.
        self.assertLess(steps.index("Merge the reviewed pull requests into `main`"), strict)
        self.assertLess(strict, steps.index("the checked, built and tagged commit are one SHA"))
        self.assertLess(steps.index("the checked, built and tagged commit are one SHA"), steps.index("tag that exact `main` commit"))

    def test_a_release_build_runs_the_strict_ship_check_first(self):
        script = l10nlib.read_text(os.path.join(ROOT, "build.sh"))
        # The catalog is generated in navee_generate_sources, which both builds (the GitHub APK, the Play bundle) call.
        generate = script[script.index("navee_generate_sources() {"):]
        self.assertIn("gen_catalog.py", generate[:generate.index("\n}\n")])
        for build in ("navee_build_app() {", "navee_build_play() {"):
            body = script[script.index(build):]
            body = body[:body.index("\n}\n")]
            guard = body.index('if [[ "${VOLT_RELEASE:-}" == 1 ]]; then\n        navee_release_translations\n')
            self.assertLess(body.index('version_name="$(navee_version_name)"'), guard, build + " after the clean-tree check")
            self.assertLess(guard, body.index("navee_generate_sources"), build + " before anything is compiled")

    def test_pseudo_build_repairs_aapts_text_before_the_round_trip(self):
        script = l10nlib.read_text(os.path.join(ROOT, "build.sh"))
        body = script[script.index("navee_build_pseudo() {"):script.index("Built pseudo-locale APK")]
        repair = body.index('tools/l10n/pseudo_fix.py" --apk "$work/resources.apk"')
        self.assertLess(body.index("--pseudo-localize"), repair)
        self.assertLess(repair, body.index('navee_l10n_roundtrip "$work/resources.apk" --allow-pseudo'))
        self.assertEqual(script.count("pseudo_fix.py"), 1, "the release APK never goes through it")

    def test_baselines_parse_and_name_real_files(self):
        # Baselines only shrink as batches convert files, so this checks their shape, not their number.
        sources = set(hardcoded_lint.baseline_name(p) for p in hardcoded_lint.source_files(ROOT))
        directory = os.path.join(L10N, "baseline")
        names = [n for n in os.listdir(directory) if n.endswith(".txt")] if os.path.isdir(directory) else []
        for name in names:
            self.assertIn(name, sources)
            counter = hardcoded_lint.parse_baseline(l10nlib.read_text(os.path.join(directory, name)))
            self.assertTrue(counter, "%s is empty; delete it instead" % name)


if __name__ == "__main__":
    unittest.main()
