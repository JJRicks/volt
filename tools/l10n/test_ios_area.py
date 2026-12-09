"""The iPhone-only area ("ios"): ios/Text/strings_ios.xml through the council's tools (translib, pack, merge, beta).

Its translations live in ios/Text/values-<qual>/strings_ios.xml, the same layout as res/, written by merge.py from
l10n/decisions/<tag>/ios.jsonl and read by gen_ios_catalog.py (test_gen_ios_catalog.py). Android's tools never count it.
"""

import contextlib
import io
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import council  # noqa: E402
import council_fixture as cf  # noqa: E402
import gen_catalog  # noqa: E402
import merge  # noqa: E402
import pack  # noqa: E402
import translib  # noqa: E402

IOS_ENGLISH = """<?xml version="1.0" encoding="utf-8"?>
<resources xmlns:volt="https://volt.jjricks.com/ns/l10n">
    <string name="ios_key_copy" volt:screen="Owner key" volt:purpose="button">Copy key</string>
    <string name="ios_key_count">%1$d of 12</string>
    <!-- The Keychain: Apple's name for the iPhone's password store. -->
    <string name="ios_key_stored" volt:dnt="Volt|Keychain">Volt keeps the key in this iPhone\\'s Keychain.</string>
    <plurals name="ios_charges">
        <item quantity="one">%1$d charge</item>
        <item quantity="other">%1$d charges</item>
    </plurals>
</resources>
"""
SPANISH = {"ios_key_copy": "Copiar clave", "ios_key_count": "%1$d de 12",
           "ios_key_stored": "Volt guarda la clave en el Llavero de este iPhone.",
           "ios_charges": {"one": "%1$d carga", "many": "%1$d de cargas", "other": "%1$d cargas"}}
FOLDER = "ios/Text/values-es/strings_ios.xml"


class IosAreaTest(unittest.TestCase):
    def setUp(self):
        self.repo = cf.FixtureRepo()
        self.paths = self.repo.paths
        self.repo.write("ios/Text/strings_ios.xml", IOS_ENGLISH)
        # Spanish ships on Android first (res/values-es/ with its l10n_tag), as every language does.
        sources, _ = translib.load_source(self.paths)
        translib.write_jsonl(self.paths.decisions("es", "common"), [
            {"key": s.key, "kind": s.kind, "outcome": "agreed", "text": cf.SPANISH[s.key],
             "source_sha1": translib.source_sha1(s.kind, s.items)}
            for s in sources["common"] if s.translatable and s.key in cf.SPANISH])
        self.assertEqual(self.run_merge("--tag", "es", "--area", "common")[0], 0)

    def tearDown(self):
        self.repo.close()

    def decide(self, texts=None, tag="es", stale=()):
        texts = dict(SPANISH if texts is None else texts)
        sources, _ = translib.load_source(self.paths, ios=True)
        rows = []
        for s in sources[translib.IOS_AREA]:
            if s.key in texts:
                rows.append({"key": s.key, "kind": s.kind, "outcome": "agreed", "text": texts[s.key],
                             "source_sha1": "1" * 40 if s.key in stale else translib.source_sha1(s.kind, s.items)})
        translib.write_jsonl(self.paths.decisions(tag, translib.IOS_AREA), rows)

    def run_merge(self, *args):
        out = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
            code = merge.main(["--root", self.repo.root] + list(args) + ["--aapt", "off"])
        return code, out.getvalue()

    def test_android_tools_leave_the_iphone_area_out_unless_asked(self):
        android, _ = translib.load_source(self.paths)
        self.assertNotIn(translib.IOS_AREA, android)
        both, _ = translib.load_source(self.paths, ios=True)
        self.assertEqual(sorted(both), sorted(list(android) + ["ios"]))
        rows = both[translib.IOS_AREA]
        self.assertEqual([s.key for s in rows], ["ios_key_copy", "ios_key_count", "ios_key_stored", "ios_charges"])
        self.assertEqual([s.order for s in rows], [0, 1, 2, 3])
        self.assertEqual(rows[2].meta["dnt"], "Volt|Keychain")
        self.assertEqual(self.paths.rel(self.paths.area_file("values-pt-rBR", "ios")),
                         os.path.join("ios", "Text", "values-pt-rBR", "strings_ios.xml"))
        self.assertEqual(self.paths.rel(self.paths.area_file("values-es", "common")),
                         os.path.join("res", "values-es", "strings_common.xml"))

    def test_iphone_only_keys_keep_their_prefix_and_never_repeat_an_android_key(self):
        self.repo.write("ios/Text/strings_ios.xml", IOS_ENGLISH.replace("ios_key_copy", "common_cancel"))
        with self.assertRaises(translib.L10nError) as caught:
            translib.load_source(self.paths, ios=True)
        self.assertIn("start with ios_", str(caught.exception))
        self.assertIn("also an Android key", str(caught.exception))

    def test_no_iphone_file_no_area(self):
        os.remove(self.repo.path("ios/Text/strings_ios.xml"))
        self.assertNotIn(translib.IOS_AREA, translib.load_source(self.paths, ios=True)[0])

    def test_pack_reads_the_iphone_english_and_its_current_translation(self):
        self.decide()
        self.assertEqual(self.run_merge("--tag", "es", "--area", "ios")[0], 0)
        built = pack.build_pack(self.paths, "es", "ios", cf_measurer())
        self.assertEqual(built["source_file"], "ios/Text/strings_ios.xml")
        by = dict((e["key"], e) for e in built["entries"])
        self.assertEqual(by["ios_key_copy"]["screen"], "Owner key")
        self.assertEqual(by["ios_key_stored"]["dnt"], ["Volt", "Keychain"])
        self.assertEqual(by["ios_key_copy"]["status"], "current")
        self.assertEqual(by["ios_key_copy"]["current"]["text"], "Copiar clave")
        self.assertEqual(by["ios_key_count"]["neighbours"][0]["key"], "ios_key_copy")

    def test_merge_writes_the_ios_language_folder_and_checks_it(self):
        self.decide(stale=("ios_key_count",))
        code, out = self.run_merge("--tag", "es", "--area", "ios")
        self.assertEqual(code, 0, out)
        self.assertIn("ios_key_count: the English changed since the decision", out)
        self.assertFalse(os.path.exists(self.repo.path("res/values-es/strings_ios.xml")))
        text = self.repo.read(FOLDER)
        self.assertNotIn("l10n_tag", text)
        self.assertIn("ios_key_count", IOS_ENGLISH)
        self.assertNotIn("ios_key_count", text)
        entries, problems = gen_catalog.read_strings_file(self.repo.path(FOLDER))
        self.assertEqual(problems, [])
        by = dict((e.name, e) for e in entries)
        self.assertEqual(by["ios_key_stored"].items["other"].text, SPANISH["ios_key_stored"])
        self.assertEqual(list(by["ios_charges"].items), ["one", "many", "other"])
        self.assertEqual(by["ios_key_copy"].note, "src:" + translib.source_sha1("string", {"other": "Copy key"}))
        code, out = self.run_merge("--tag", "es", "--check")
        self.assertEqual(code, 0, out)

    def test_check_finds_hand_edits_stale_text_and_strays_in_the_ios_folder(self):
        self.decide()
        self.assertEqual(self.run_merge("--tag", "es", "--all")[0], 0)  # --all includes the decided ios area
        original = self.repo.read(FOLDER)
        self.repo.write(FOLDER, original.replace(">Copiar clave<", ">Copiar<"))
        code, out = self.run_merge("--tag", "es", "--check")
        self.assertEqual(code, 1, out)
        self.assertIn(FOLDER + ": not what merge.py --tag es --all writes", out)
        self.repo.write(FOLDER, original)
        self.repo.write("ios/Text/strings_ios.xml", IOS_ENGLISH.replace(">Copy key<", ">Copy the key<"))
        code, out = self.run_merge("--tag", "es", "--check")
        self.assertEqual(code, 1, out)
        self.assertIn("ios_key_copy: stale", out)
        self.repo.write("ios/Text/strings_ios.xml", IOS_ENGLISH)
        self.repo.write("ios/Text/values-es/strings_common.xml", "<resources></resources>")
        code, out = self.run_merge("--tag", "es", "--check")
        self.assertEqual(code, 1, out)
        self.assertIn("only strings_ios.xml files belong in a language folder of ios/Text/", out)
        os.remove(self.repo.path("ios/Text/values-es/strings_common.xml"))
        self.repo.write("ios/Text/values-fr/strings_ios.xml", '<resources><string name="ios_key_copy">Copier'
                                                              '</string></resources>')
        code, out = self.run_merge("--tag", "es", "--check")
        self.assertEqual(code, 1, out)
        self.assertIn("values-fr", out)

    def test_an_android_key_in_the_ios_folder_is_refused(self):
        self.decide()
        self.assertEqual(self.run_merge("--tag", "es", "--area", "ios")[0], 0)
        self.repo.write(FOLDER, self.repo.read(FOLDER).replace(
            "</resources>", '    <string name="common_cancel">Cancelar</string>\n</resources>'))
        code, out = self.run_merge("--tag", "es", "--check")
        self.assertEqual(code, 1, out)
        self.assertIn("common_cancel: not in the default catalog", out)

    def test_beta_counts_android_and_the_iphone_area_separately(self):
        self.decide()
        passes, lines = council.beta_report(self.paths, "es")
        self.assertFalse(any(line.strip().startswith("ios ") for line in lines))
        passes, lines = council.beta_report(self.paths, "es", ios=True)
        self.assertTrue(passes, lines)
        self.assertEqual([line.split()[0] for line in lines[1:-1]], ["ios"])
        self.assertIn("0 of 4 keys fall back", lines[0])
        self.decide(stale=("ios_key_copy",))
        passes, lines = council.beta_report(self.paths, "es", ios=True)
        self.assertFalse(passes)
        self.assertIn("1 of 4 keys fall back", lines[0])


def cf_measurer():
    import fontmetrics
    return fontmetrics.Measurer(translib.Paths().font(), use_java=False)


if __name__ == "__main__":
    unittest.main()
