"""Unit tests for the iPhone text catalog's generator (gen_ios_catalog.py) and English check (ios_english_check.py)."""

import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_ios_catalog  # noqa: E402
import ios_english_check  # noqa: E402

RESOURCES = """<?xml version="1.0" encoding="utf-8"?>
<resources xmlns:volt="https://volt.jjricks.com/ns/l10n">
%s
</resources>
"""
LANG = "field\tvalue\ntag\t%s\nfolder\t%s\nendonym\tX\nwave\t%s\nstatus\t%s\nformality\tn/a\nplurals\t%s\n" \
       "quote_style\t\"…\"\npercent_style\t%%1$s%%%%\ndecimal_style\t1,234.5\nscript\tLatn\nfont\tsaira\nrtl\tfalse\n" \
       "unit_symbols\tsi\ndrive_mode_names\tenglish\n"


class ConvertTest(unittest.TestCase):
    def test_formatted_text_takes_apple_placeholders_in_the_same_order(self):
        self.assertEqual(gen_ios_catalog.convert("%2$s, then %1$d %%", True, "k"), "%2$@, then %1$lld %%")

    def test_unformatted_text_escapes_every_percent(self):
        self.assertEqual(gen_ios_catalog.convert("100% sure", False, "k"), "100%% sure")

    def test_unknown_placeholders_are_refused(self):
        for text in ("%1$.1f km", "%1$5d", "50% off"):
            with self.assertRaises(gen_ios_catalog.Problem):
                gen_ios_catalog.convert(text, True, "k")


class BuildTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.res = os.path.join(self.dir, "res")
        self.lang = os.path.join(self.dir, "lang")
        os.makedirs(os.path.join(self.res, "values"))
        os.makedirs(self.lang)
        self.write("values", '<string name="l10n_tag" translatable="false">en</string>\n'
                             '<string name="greet">Hello %1$s</string>\n<string name="plain">Plain</string>\n'
                             '<string name="literal_percent" formatted="false">50%</string>\n'
                             '<string name="brand" translatable="false">Volt</string>\n'
                             '<plurals name="count"><item quantity="one">%1$d ride</item>'
                             '<item quantity="other">%1$d rides</item></plurals>')
        with open(os.path.join(self.lang, "en.tsv"), "w") as f:
            f.write(LANG % ("en", "values", "source", "stable", "one,other"))
        with open(os.path.join(self.lang, "pl.tsv"), "w") as f:
            f.write(LANG % ("pl", "values-pl", "1", "beta", "one,few,many,other"))
        self.write("values-pl", '<string name="l10n_tag" translatable="false">pl</string>\n'
                                '<string name="greet">Cześć %1$s</string>\n'
                                '<plurals name="count"><item quantity="one">%1$d jazda</item><item quantity="few">%1$d jazdy'
                                '</item><item quantity="many">%1$d jazd</item><item quantity="other">%1$d jazdy</item></plurals>')
        self.ios = os.path.join(self.dir, "strings_ios.xml")
        with open(self.ios, "w") as f:
            f.write(RESOURCES % '<string name="ios_only">iPhone %1$d</string>')

    def write(self, folder, body):
        os.makedirs(os.path.join(self.res, folder), exist_ok=True)
        with open(os.path.join(self.res, folder, "strings_test.xml"), "w") as f:
            f.write(RESOURCES % body)

    def test_catalog_holds_every_language_and_falls_back_by_leaving_keys_out(self):
        catalog, languages, ios = gen_ios_catalog.build(self.res, self.lang, self.ios)
        strings = json.loads(gen_ios_catalog.render(catalog))["strings"]
        self.assertEqual([l.tag for l in languages], ["en", "pl"])
        self.assertEqual(strings["greet"]["localizations"]["pl"]["stringUnit"]["value"], "Cześć %1$@")
        self.assertNotIn("pl", strings["plain"]["localizations"])  # English shows, as Android serves res/values
        self.assertEqual(strings["literal_percent"]["localizations"]["en"]["stringUnit"]["value"], "50%%")
        self.assertFalse(strings["brand"]["shouldTranslate"])
        self.assertEqual(sorted(strings["count"]["localizations"]["pl"]["variations"]["plural"]), ["few", "many", "one", "other"])
        self.assertEqual(list(strings["ios_only"]["localizations"]), ["en"])
        self.assertEqual(strings["ios_only"]["localizations"]["en"]["stringUnit"]["value"], "iPhone %1$lld")

    def test_iphone_only_keys_need_their_prefix(self):
        with open(self.ios, "w") as f:
            f.write(RESOURCES % '<string name="greeting">Hi</string>')
        with self.assertRaises(gen_ios_catalog.Problem):
            gen_ios_catalog.build(self.res, self.lang, self.ios)


class WidgetTableTest(unittest.TestCase):
    CATALOG = {"strings": dict((k, {"comment": "c", "localizations": {"en": {"stringUnit": {"value": k}},
                                                                          "de": {"stringUnit": {"value": k + " de"}}}})
                               for k in gen_ios_catalog.WIDGET_KEYS)}

    def test_carries_only_the_switched_on_languages(self):
        table = gen_ios_catalog.widget_table(self.CATALOG, ["en"])
        self.assertEqual(list(table["strings"]), gen_ios_catalog.WIDGET_KEYS)
        for entry in table["strings"].values():
            self.assertEqual(list(entry["localizations"]), ["en"])
        both = gen_ios_catalog.widget_table(self.CATALOG, ["en", "de"])
        self.assertEqual(sorted(both["strings"]["ios_widget_lock_description"]["localizations"]), ["de", "en"])

    def test_refuses_a_switched_on_language_missing_a_widget_key(self):
        catalog = json.loads(json.dumps(self.CATALOG))
        del catalog["strings"]["ios_widget_lock_description"]["localizations"]["de"]
        with self.assertRaises(gen_ios_catalog.Problem) as caught:
            gen_ios_catalog.widget_table(catalog, ["en", "de"])
        self.assertIn("ios_widget_lock_description", str(caught.exception))

    def test_reads_the_apps_switched_on_languages(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "TextCatalog.swift")
            with open(path, "w") as f:
                f.write('    public static let enabledLanguages: [String] = ["en", "es"]\n')
            self.assertEqual(gen_ios_catalog.enabled_languages(path), ["en", "es"])
        self.assertIn("en", gen_ios_catalog.enabled_languages())


class EnglishCheckTest(unittest.TestCase):
    def flagged(self, source):
        with tempfile.NamedTemporaryFile("w", suffix=".swift", delete=False) as f:
            f.write(source)
        try:
            return [t for _, t in ios_english_check.flagged(f.name)]
        finally:
            os.unlink(f.name)

    def test_flags_shown_english_only(self):
        source = "\n".join([
            'let a = "Forget this scooter"',
            'let b = TextCatalog.string("more_scooters_forget")',
            'Image(systemName: "lock.fill")',
            'let c = "speed_kmh"  // "A comment"',
            'assertionFailure("Something went wrong")',
            '#if DEBUG',
            'let d = "Debug only words"',
            '#endif',
            'let e = ["Security": TextCatalog.string("controls_group_security")]',
            'let f = "Save"',
        ])
        self.assertEqual(self.flagged(source), ["Forget this scooter", "Save"])


if __name__ == "__main__":
    unittest.main()
