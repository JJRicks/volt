"""Unit tests for the iPhone text catalog's generator (gen_ios_catalog.py) and English check (ios_english_check.py)."""

import json
import os
import re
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

    def write_ios(self, folder, body):
        os.makedirs(os.path.join(self.dir, folder), exist_ok=True)
        with open(os.path.join(self.dir, folder, "strings_ios.xml"), "w") as f:
            f.write(RESOURCES % body)

    def add_portuguese(self):
        with open(os.path.join(self.lang, "pt-PT.tsv"), "w") as f:
            f.write(LANG % ("pt-PT", "values-pt", "1", "beta", "one,many,other"))
        with open(os.path.join(self.lang, "pt-BR.tsv"), "w") as f:
            f.write(LANG % ("pt-BR", "values-pt-rBR", "1", "beta", "one,many,other"))

    def test_iphone_only_keys_take_their_translations_from_the_ios_language_folders(self):
        with open(self.ios, "w") as f:
            f.write(RESOURCES % '<string name="ios_only">iPhone %1$d</string>\n<string name="ios_plain">Plain</string>\n'
                                '<plurals name="ios_count"><item quantity="one">%1$d key</item>'
                                '<item quantity="other">%1$d keys</item></plurals>')
        self.write_ios("values-pl", '<!-- src:x -->\n<string name="ios_only">iPhone pl %1$d</string>\n'
                                    '<plurals name="ios_count"><item quantity="one">%1$d klucz</item>'
                                    '<item quantity="few">%1$d klucze</item><item quantity="many">%1$d kluczy</item>'
                                    '<item quantity="other">%1$d klucza</item></plurals>')
        catalog, _, _ = gen_ios_catalog.build(self.res, self.lang, self.ios)
        strings = json.loads(gen_ios_catalog.render(catalog))["strings"]
        self.assertEqual(strings["ios_only"]["localizations"]["pl"]["stringUnit"]["value"], "iPhone pl %1$lld")
        self.assertEqual(sorted(strings["ios_count"]["localizations"]["pl"]["variations"]["plural"]),
                         ["few", "many", "one", "other"])
        self.assertEqual(list(strings["ios_plain"]["localizations"]), ["en"])  # not translated yet: English

    def test_no_ios_language_folder_changes_nothing(self):
        before = gen_ios_catalog.render(gen_ios_catalog.build(self.res, self.lang, self.ios)[0])
        os.makedirs(os.path.join(self.dir, "values-pl"))  # an empty folder holds no text
        self.assertEqual(gen_ios_catalog.render(gen_ios_catalog.build(self.res, self.lang, self.ios)[0]), before)

    def test_brazilian_portuguese_falls_back_to_the_portuguese_ios_folder(self):
        self.add_portuguese()
        with open(self.ios, "w") as f:
            f.write(RESOURCES % '<string name="ios_a">A</string>\n<string name="ios_b">B</string>')
        self.write_ios("values-pt", '<string name="ios_a">A pt</string>\n<string name="ios_b">B pt</string>')
        self.write_ios("values-pt-rBR", '<string name="ios_a">A br</string>')
        strings = gen_ios_catalog.build(self.res, self.lang, self.ios)[0]["strings"]
        self.assertEqual(strings["ios_a"]["localizations"]["pt-BR"]["stringUnit"]["value"], "A br")
        self.assertEqual(strings["ios_a"]["localizations"]["pt-PT"]["stringUnit"]["value"], "A pt")
        self.assertEqual(strings["ios_b"]["localizations"]["pt-BR"]["stringUnit"]["value"], "B pt")

    def test_a_brazilian_iphone_plural_only_portuguese_has_is_left_to_textcatalogs_parent(self):
        self.add_portuguese()
        with open(self.ios, "w") as f:
            f.write(RESOURCES % '<plurals name="ios_charges"><item quantity="one">%1$d charge</item>'
                                '<item quantity="other">%1$d charges</item></plurals>')
        pt = ('<plurals name="ios_charges"><item quantity="one">%1$d carga</item><item quantity="many">%1$d de cargas'
              '</item><item quantity="other">%1$d cargas</item></plurals>')
        self.write_ios("values-pt", pt)
        strings = gen_ios_catalog.build(self.res, self.lang, self.ios)[0]["strings"]
        self.assertEqual(sorted(strings["ios_charges"]["localizations"]), ["en", "pt-PT"])  # pt-BR: TextCatalog.shown
        self.write_ios("values-pt-rBR", pt.replace("carga", "recarga"))
        strings = gen_ios_catalog.build(self.res, self.lang, self.ios)[0]["strings"]
        self.assertEqual(strings["ios_charges"]["localizations"]["pt-BR"]["variations"]["plural"]["one"],
                         {"stringUnit": {"state": "translated", "value": "%1$lld recarga"}})

    def test_an_android_plural_only_the_parent_folder_has_is_still_refused(self):
        self.add_portuguese()
        os.makedirs(os.path.join(self.res, "values-pt"))
        with open(os.path.join(self.res, "values-pt", "strings.xml"), "w") as f:
            f.write(RESOURCES % '<plurals name="count"><item quantity="one">%1$d viagem</item>'
                                '<item quantity="many">%1$d de viagens</item><item quantity="other">%1$d viagens</item>'
                                '</plurals>')
        with self.assertRaises(gen_ios_catalog.Problem) as caught:
            gen_ios_catalog.build(self.res, self.lang, self.ios)
        self.assertIn("plural count is missing from pt-BR but in pt-PT", str(caught.exception))

    def test_textcatalogs_parents_are_the_generators(self):
        with open(os.path.join(gen_ios_catalog.ROOT, gen_ios_catalog.TEXT_CATALOG_SWIFT), encoding="utf-8") as f:
            swift = f.read()
        found = re.search(r"static let parents = \[([^\]]*)\]", swift)
        self.assertEqual(dict(re.findall(r'"([^"]+)": "([^"]+)"', found.group(1))), gen_ios_catalog.TEXT_CATALOG_PARENTS)

    def test_ios_language_folders_hold_only_iphone_only_keys_of_listed_languages(self):
        self.write_ios("values-pl", '<string name="ios_gone">Old</string>')
        with self.assertRaises(gen_ios_catalog.Problem) as caught:
            gen_ios_catalog.build(self.res, self.lang, self.ios)
        self.assertIn("ios_gone", str(caught.exception))
        os.remove(os.path.join(self.dir, "values-pl", "strings_ios.xml"))
        self.write_ios("values-de", '<string name="ios_only">iPhone de %1$d</string>')
        with self.assertRaises(gen_ios_catalog.Problem) as caught:
            gen_ios_catalog.build(self.res, self.lang, self.ios)
        self.assertIn("values-de", str(caught.exception))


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


class InfoPlistTableTest(unittest.TestCase):
    """The app's InfoPlist table and both Info.plists' CFBundleLocalizations (the committed tree's)."""
    CATALOG = json.load(open(os.path.join(gen_ios_catalog.ROOT, gen_ios_catalog.CATALOG), encoding="utf-8"))

    def test_carries_each_usage_description_in_the_switched_on_languages_that_have_it(self):
        catalog = json.loads(json.dumps(self.CATALOG))
        catalog["strings"]["ios_permission_camera"]["localizations"]["de"] = {
            "stringUnit": {"state": "translated", "value": "Kamera"}}
        table = gen_ios_catalog.infoplist_table(catalog, ["en", "de"])
        self.assertEqual(list(table["strings"]), list(gen_ios_catalog.INFOPLIST_KEYS))
        self.assertEqual(sorted(table["strings"]["NSCameraUsageDescription"]["localizations"]), ["de", "en"])
        self.assertEqual(list(gen_ios_catalog.infoplist_table(catalog, ["en"])["strings"]["NSCameraUsageDescription"]
                              ["localizations"]), ["en"], "a language that isn't switched on is left out")

    def test_refuses_english_that_differs_from_info_plist(self):
        catalog = json.loads(json.dumps(self.CATALOG))
        catalog["strings"]["ios_permission_motion"]["localizations"]["en"]["stringUnit"]["value"] = "Something else."
        with self.assertRaises(gen_ios_catalog.Problem) as caught:
            gen_ios_catalog.infoplist_table(catalog, ["en"])
        self.assertIn("NSMotionUsageDescription", str(caught.exception))

    def test_both_info_plists_declare_the_switched_on_languages(self):
        gen_ios_catalog.check_plist_languages(gen_ios_catalog.enabled_languages())
        with self.assertRaises(gen_ios_catalog.Problem):
            gen_ios_catalog.check_plist_languages(["en"])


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
