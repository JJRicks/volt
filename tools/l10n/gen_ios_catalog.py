#!/usr/bin/env python3
"""Generate the iPhone app's text catalog (ios/VoltKit/Sources/VoltKit/Text/Volt.xcstrings.json) from Android's strings.

One catalog for every word the iPhone app shows, keyed by Android's string names, in all of Volt's languages:

  res/values/strings*.xml            English, read by gen_catalog.py exactly as T and EnglishText read it
  res/values-*/strings*.xml          the other languages, one per l10n/lang/*.tsv row
  ios/Text/strings_ios.xml           iPhone-only English (keys start with ios_), in the same XML format
  ios/Text/values-*/strings_ios.xml  its translations, in the same folders as res/ (merge.py writes them from the
                                     council's decisions of the area "ios", as it writes res/values-*/)

The output is an Apple String Catalog (the .xcstrings JSON schema, stored as .xcstrings.json so Xcode copies it
rather than compiling it: Xcode's compiler wants each plural's count to be a format argument, and Android's quantity
is separate): Apple's one-file format for all languages, with plural
variations and numbered arguments. VoltKit's TextCatalog reads it at run time and renders it the way Android's T does,
so the same key and arguments give the same text on both phones (ios/Parity/text-v1.json proves it; see
ios/README.md, "Text"). Conversion rules:

  * Keys are Android's resource names unchanged. A plural is a key with variations.plural; its items are the
    Android <item quantity> names, which are CLDR's categories, as Apple's are.
  * A key T formats (its English text contains %, and formatted is not false) converts %N$s to %N$@, %N$d to
    %N$lld and keeps %%. Any other placeholder is refused (gen_catalog.py allows only s, d and f, and the
    catalog has no f today). Argument numbers never change, so a translation's own order stays.
  * Every other key is shown as written, as T shows it: each % becomes %% so the value is still a valid
    format string.
  * A language folder that lacks a key leaves that localization out; TextCatalog then shows English with English
    plural rules, as Android serves res/values. pt-BR (values-pt-rBR) falls back to pt-PT's values-pt first,
    as Android does. Untranslatable keys (translatable="false") exist in English only. An iPhone-only key takes
    its translations from ios/Text/<folder>/ by the same rules (pt-BR's ios/Text/values-pt-rBR/, then values-pt/),
    so a key no language folder has yet stays English; an iPhone-only plural only values-pt has is left out of pt-BR,
    and TextCatalog shows pt-PT's by pt-PT's plural rules.
  * Comments carry the Android note and screen, for translators.

The app switches its languages on in TextCatalog.enabledLanguages (all of Android's). From that list this script also
writes the VoltLive extension's widget gallery table (Widgets.xcstrings) and the app's Info.plist table
(InfoPlist.xcstrings: the permission prompts, from their ios_permission_ keys), and checks that both Info.plists
declare exactly those languages (CFBundleLocalizations: iOS Settings' per-app Language page and the App Store's list).

  gen_ios_catalog.py --write     rewrite the committed catalog
  gen_ios_catalog.py --check     fail when the committed catalog differs from what Android's strings give
"""

import argparse
import collections
import json
import os
import plistlib
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_catalog  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CATALOG = os.path.join("ios", "VoltKit", "Sources", "VoltKit", "Text", "Volt.xcstrings.json")
# The home-screen widgets' gallery words, for the VoltLive extension (which has no VoltKit, so no catalog): the same
# entries, in the languages the app has switched on, as a String Catalog Xcode compiles into the extension's Widgets table.
WIDGET_TABLE = os.path.join("ios", "App", "Live", "Extension", "Widgets.xcstrings")
WIDGET_KEYS = ["dashboard_model_type_battery", "dashboard_model_type_charging", "dashboard_model_type_lockbar",
               "ios_widget_battery_description", "ios_widget_charging_description", "ios_widget_lock_description"]
# The languages the app has switched on (TextCatalog.enabledLanguages): the widget table carries only these, so the
# gallery speaks the app's languages, and switching one on fails here until every widget key has it.
# The app's Info.plist strings: each usage description's catalog key. Info.plist holds the English (iOS's fallback), which
# must equal the key's; InfoPlist.xcstrings carries each switched-on language that has a translation.
INFOPLIST_TABLE = os.path.join("ios", "App", "Sources", "InfoPlist.xcstrings")
INFOPLIST_KEYS = collections.OrderedDict([
    ("NSBluetoothAlwaysUsageDescription", "ios_permission_bluetooth"),
    ("NSCameraUsageDescription", "ios_permission_camera"),
    ("NSLocationWhenInUseUsageDescription", "ios_permission_location"),
    ("NSMotionUsageDescription", "ios_permission_motion"),
])
APP_PLIST = os.path.join("ios", "App", "Sources", "Info.plist")
# Every Info.plist that must declare the switched-on languages (CFBundleLocalizations).
LOCALIZED_PLISTS = [APP_PLIST, os.path.join("ios", "App", "Live", "Extension", "Info.plist")]
TEXT_CATALOG_SWIFT = os.path.join("ios", "VoltKit", "Sources", "VoltKit", "Text", "TextCatalog.swift")
ENABLED = re.compile(r"static let enabledLanguages: \[String\] = \[([^\]]*)\]")
# TextCatalog.parents: a regional language that shows its parent's value for a key it lacks.
TEXT_CATALOG_PARENTS = {"pt-BR": "pt-PT"}
IOS_TEXT = os.path.join("ios", "Text")
IOS_SOURCE = os.path.join(IOS_TEXT, "strings_ios.xml")
IOS_PREFIX = "ios_"
PLACEHOLDER = re.compile(r"%(?:(\d+)\$)?([-#+ 0,(]*)(\d+)?(?:\.(\d+))?([a-zA-Z%])")
APPLE = {"s": "@", "d": "lld"}


class Problem(Exception):
    pass


def formats(entry):
    """True when Android's T passes this key's text through String.format (gen_catalog.flag)."""
    return gen_catalog.flag(entry) in ("f", "q")


def convert(text, formatted, where):
    """Android text as T renders it, written as an Apple format string (see the module doc)."""
    if not formatted:
        return text.replace("%", "%%")
    out, at = [], 0
    for m in PLACEHOLDER.finditer(text):
        out.append(text[at:m.start()])
        index, flags, width, precision, conversion = m.groups()
        if conversion == "%" and not (index or flags or width or precision):
            out.append("%%")
        elif index and not (flags or width or precision) and conversion in APPLE:
            out.append("%" + index + "$" + APPLE[conversion])
        else:
            raise Problem("%s: placeholder %r has no rule for the iPhone catalog (only %%N$s, %%N$d and %%%%)"
                          % (where, m.group(0)))
        at = m.end()
    rest = text[at:]
    if "%" in rest:
        raise Problem("%s: a lone %% the iPhone catalog cannot convert" % where)
    out.append(rest)
    return "".join(out)


def read_folder(path):
    """{name: Entry} for every strings*.xml in one res folder (or one ios/Text language folder)."""
    found = {}
    problems = []
    for filename in sorted(os.listdir(path)):
        if not re.match(r"^strings.*\.xml$", filename):
            continue
        entries, file_problems = gen_catalog.read_strings_file(os.path.join(path, filename))
        problems.extend(file_problems)
        for entry in entries:
            found[entry.name] = entry
    if problems:
        raise Problem("\n".join(problems))
    return found


def load_ios(path, english):
    if not os.path.exists(path):
        return []
    entries, problems = gen_catalog.read_strings_file(path, os.path.relpath(path, ROOT))
    for entry in entries:
        if not entry.name.startswith(IOS_PREFIX):
            problems.append("%s: %s: iPhone-only keys start with %s" % (IOS_SOURCE, entry.name, IOS_PREFIX))
        if entry.name in english:
            problems.append("%s: %s is also an Android key" % (IOS_SOURCE, entry.name))
        for item in entry.items.values():
            problems.extend("%s: %s: %s" % (IOS_SOURCE, entry.name, p) for p in item.problems)
        if entry.kind == "plural" and set(entry.items) - set(gen_catalog.ENGLISH_QUANTITIES):
            problems.append("%s: %s: an English plural holds only one and other" % (IOS_SOURCE, entry.name))
    if problems:
        raise Problem("\n".join(problems))
    return entries


def comment(entry):
    parts = []
    if entry.note:
        parts.append(" ".join(entry.note.split()))
    for name in ("screen", "purpose", "max", "safety", "dnt"):
        if name in entry.meta:
            parts.append("%s: %s" % (name, entry.meta[name]))
    return "; ".join(parts)


def unit(value):
    return {"stringUnit": {"state": "translated", "value": value}}


def localization(english, entry, where):
    """One language's catalog value for a key: a stringUnit, or plural variations."""
    formatted = formats(english)
    if english.kind != entry.kind:
        raise Problem("%s: is a %s in English but a %s here" % (where, english.kind, entry.kind))
    if entry.kind == "string":
        return unit(convert(entry.items["other"].text, formatted, where))
    return {"variations": {"plural": collections.OrderedDict(
        (q, unit(convert(item.text, formatted, "%s[%s]" % (where, q)))) for q, item in entry.items.items())}}


def read_ios_folders(ios_dir, languages, ios_by_name):
    """{tag: {name: Entry}} of ios/Text/<folder>/strings_ios.xml per language. Only language folders may hold text
    there (as in res/), and only iPhone-only keys the English has."""
    problems = gen_catalog.check_text_folders(ios_dir, languages, ROOT)
    folders = {}
    for lang in languages[1:]:
        directory = os.path.join(ios_dir, lang.folder)
        folders[lang.tag] = read_folder(directory) if os.path.isdir(directory) else {}
        for name in sorted(folders[lang.tag]):
            if name not in ios_by_name:
                problems.append("%s: %s is not an iPhone-only key of %s" % (
                    os.path.relpath(directory, ROOT), name, IOS_SOURCE))
    if problems:
        raise Problem("\n".join(problems))
    return folders


def build(res_dir=None, lang_dir=None, ios_source=None):
    res_dir = res_dir or os.path.join(ROOT, "res")
    lang_dir = lang_dir or os.path.join(ROOT, "l10n", "lang")
    entries, _ = gen_catalog.load_catalog(os.path.join(res_dir, "values"), ROOT)
    english = collections.OrderedDict((e.name, e) for e in entries)
    ios_source = ios_source or os.path.join(ROOT, IOS_SOURCE)
    ios_entries = load_ios(ios_source, english)
    languages = gen_catalog.load_languages(lang_dir)
    folders = {}
    for lang in languages[1:]:
        directory = os.path.join(res_dir, lang.folder)
        folders[lang.tag] = read_folder(directory) if os.path.isdir(directory) else {}
    ios_by_name = dict((e.name, e) for e in ios_entries)
    ios_folders = read_ios_folders(os.path.dirname(ios_source), languages, ios_by_name)
    # Android's resolution for a key a regional folder lacks: the language's folder without a region, then English.
    by_folder = dict((lang.folder, lang.tag) for lang in languages)
    chains = {}
    for lang in languages[1:]:
        chain = [lang.tag]
        parsed = gen_catalog.folder_locale(lang.folder)
        if parsed and parsed[2]:
            for other in languages[1:]:
                p = gen_catalog.folder_locale(other.folder)
                if other.tag != lang.tag and p and p[0] == parsed[0] and not p[2]:
                    chain.append(other.tag)
        chains[lang.tag] = chain

    strings = collections.OrderedDict()
    for name in sorted(list(english) + [e.name for e in ios_entries]):
        strings[name] = None
    for name in strings:
        source = english.get(name) or ios_by_name[name]
        record = collections.OrderedDict()
        note = comment(source)
        if note:
            record["comment"] = note
        record["extractionState"] = "manual"
        locs = collections.OrderedDict()
        locs["en"] = localization(source, source, "%s (en)" % name)
        if source.translatable:
            translations = folders if name in english else ios_folders
            for lang in languages[1:]:
                for i, tag in enumerate(chains[lang.tag]):
                    entry = translations[tag].get(name)
                    if entry is None:
                        continue
                    if i > 0 and entry.kind == "plural":
                        # The fallback folder's plural rules pick the item. Copied here, TextCatalog would pick it by
                        # the language's own (pt-BR counts 0 as one, pt-PT as other), so an iPhone-only plural is left
                        # out and TextCatalog.shown serves the parent's value by the parent's rules, as
                        # ParityExportText.iosText does. An Android plural is refused until a language needs it.
                        if name in english or TEXT_CATALOG_PARENTS.get(lang.tag) != tag:
                            raise Problem("%s: plural %s is missing from %s but in %s" % (
                                lang.folder, name, lang.tag, tag))
                        break
                    locs[lang.tag] = localization(source, entry, "%s (%s)" % (name, lang.tag))
                    break
        if not source.translatable:
            record["shouldTranslate"] = False
        record["localizations"] = collections.OrderedDict(sorted(locs.items()))
        strings[name] = record
    catalog = collections.OrderedDict([("sourceLanguage", "en"), ("strings", strings), ("version", "1.0")])
    return catalog, languages, ios_entries


def render(catalog):
    """Compact JSON with one key per line: about half the size of Xcode's indented layout, and a string change is a
    one-line diff. Xcode reads it as is (it re-indents only a file someone edits there; this one is generated)."""
    def dump(value):
        return json.dumps(value, ensure_ascii=False, separators=(",", ":"))
    lines = ["{", '"sourceLanguage":%s,' % dump(catalog["sourceLanguage"]), '"strings":{']
    names = list(catalog["strings"])
    for i, name in enumerate(names):
        lines.append("%s:%s%s" % (dump(name), dump(catalog["strings"][name]), "," if i < len(names) - 1 else ""))
    lines += ["},", '"version":%s' % dump(catalog["version"]), "}"]
    return "\n".join(lines) + "\n"


def enabled_languages(path=None):
    """TextCatalog.enabledLanguages, read from its Swift source."""
    with open(path or os.path.join(ROOT, TEXT_CATALOG_SWIFT), encoding="utf-8") as f:
        found = ENABLED.search(f.read())
    if not found:
        raise Problem("%s: enabledLanguages not found" % TEXT_CATALOG_SWIFT)
    return re.findall(r'"([^"]+)"', found.group(1))


def widget_table(catalog, enabled):
    """The extension's Widgets table: WIDGET_KEYS in the switched-on languages only. A switched-on language that lacks
    one of them is refused, so the widget gallery never mixes a language with English."""
    strings = collections.OrderedDict()
    for key in WIDGET_KEYS:
        entry = json.loads(json.dumps(catalog["strings"][key]))
        localizations = entry.get("localizations", {})
        missing = [tag for tag in enabled if tag not in localizations]
        if missing:
            raise Problem("%s has no %s: the widget gallery would show English there; translate it before switching the "
                          "language on (TextCatalog.enabledLanguages)" % (key, ", ".join(missing)))
        entry["localizations"] = collections.OrderedDict((tag, localizations[tag]) for tag in localizations if tag in enabled)
        strings[key] = entry
    return collections.OrderedDict([("sourceLanguage", "en"), ("strings", strings), ("version", "1.0")])


def infoplist_table(catalog, enabled, root=None):
    """The app's InfoPlist table: each usage description in the switched-on languages that have it. Its English must be
    Info.plist's own, so the two never drift; a language without a translation yet shows Info.plist's English."""
    with open(os.path.join(root or ROOT, APP_PLIST), "rb") as f:
        plist = plistlib.load(f)
    strings = collections.OrderedDict()
    for name, key in INFOPLIST_KEYS.items():
        if key not in catalog["strings"]:
            raise Problem("%s has no %s for Info.plist's %s" % (CATALOG, key, name))
        entry = json.loads(json.dumps(catalog["strings"][key]))
        localizations = entry.get("localizations", {})
        english = localizations.get("en", {}).get("stringUnit", {}).get("value")
        if plist.get(name) != english.replace("%%", "%"):
            raise Problem("Info.plist's %s (%r) differs from %s (%r): change both together"
                          % (name, plist.get(name), key, english))
        entry["comment"] = "%s (%s). %s" % (name, key, entry.get("comment", ""))
        entry["localizations"] = collections.OrderedDict((tag, localizations[tag]) for tag in localizations if tag in enabled)
        strings[name] = entry
    return collections.OrderedDict([("sourceLanguage", "en"), ("strings", strings), ("version", "1.0")])


def check_plist_languages(enabled, root=None):
    """Both Info.plists declare the switched-on languages, in TextCatalog.enabledLanguages' order."""
    for path in LOCALIZED_PLISTS:
        with open(os.path.join(root or ROOT, path), "rb") as f:
            declared = plistlib.load(f).get("CFBundleLocalizations")
        if declared != enabled:
            raise Problem("%s: CFBundleLocalizations is %s; TextCatalog.enabledLanguages is %s. Make them equal."
                          % (path, declared, enabled))


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--write", action="store_true", help="rewrite " + CATALOG)
    mode.add_argument("--check", action="store_true", help="fail when " + CATALOG + " is out of date")
    parser.add_argument("--out", default=os.path.join(ROOT, CATALOG))
    args = parser.parse_args(argv)
    try:
        catalog, languages, ios_entries = build()
        enabled = enabled_languages()
        widget_catalog = widget_table(catalog, enabled)
        check_plist_languages(enabled)
        infoplist_catalog = infoplist_table(catalog, enabled)
    except (Problem, gen_catalog.CatalogError) as error:
        print("gen_ios_catalog: %s" % error, file=sys.stderr)
        return 1
    text = render(catalog)
    widget_text = render(widget_catalog)
    widget_out = os.path.join(ROOT, WIDGET_TABLE)
    infoplist_text = render(infoplist_catalog)
    infoplist_out = os.path.join(ROOT, INFOPLIST_TABLE)
    keys = len(catalog["strings"])
    summary = "%d keys (%d Android, %d iPhone-only), %d languages" % (
        keys, keys - len(ios_entries), len(ios_entries), len(languages))
    if args.write:
        os.makedirs(os.path.dirname(args.out), exist_ok=True)
        with open(args.out, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
        if args.out == os.path.join(ROOT, CATALOG):
            with open(widget_out, "w", encoding="utf-8", newline="\n") as f:
                f.write(widget_text)
            with open(infoplist_out, "w", encoding="utf-8", newline="\n") as f:
                f.write(infoplist_text)
        print("gen_ios_catalog: wrote %s: %s" % (os.path.relpath(args.out, ROOT), summary))
        return 0
    try:
        with open(args.out, encoding="utf-8") as f:
            committed = f.read()
    except OSError:
        committed = None
    try:
        with open(widget_out, encoding="utf-8") as f:
            committed_widgets = f.read()
    except OSError:
        committed_widgets = None
    try:
        with open(infoplist_out, encoding="utf-8") as f:
            committed_infoplist = f.read()
    except OSError:
        committed_infoplist = None
    tables_stale = committed_widgets != widget_text or committed_infoplist != infoplist_text
    if committed != text or (args.out == os.path.join(ROOT, CATALOG) and tables_stale):
        print("gen_ios_catalog: %s is out of date with Android's strings. Run: bash tests/parity-export.sh "
              "(or python3 tools/l10n/gen_ios_catalog.py --write), and commit the result." % CATALOG, file=sys.stderr)
        return 1
    print("gen_ios_catalog: %s matches Android's strings: %s" % (CATALOG, summary))
    return 0


if __name__ == "__main__":
    sys.exit(main())
