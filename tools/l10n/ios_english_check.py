#!/usr/bin/env python3
"""The iPhone's English check: user-facing English in Swift outside the text catalog may only shrink.

Every word the iPhone app shows belongs in its text catalog (ios/VoltKit/Sources/VoltKit/Text/Volt.xcstrings.json, from
Android's strings and ios/Text/strings_ios.xml), read through VoltKit's TextCatalog. This check scans the app's and
VoltKit's Swift sources for string literals that look like English words a person reads, and compares the count per
file with ios/Text/english-baseline.tsv: a file may hold fewer than its baseline (then lower the baseline with
--write-baseline), never more, and a new file holds none.

What counts as English: a literal with a word of three or more letters, or two words, outside comments, and not
  * a catalog key or a key-like identifier (lower_snake_case, dotted ids, a single word in camelCase or lower case);
  * an SF Symbol, a notification, accessibility or test identifier, a log, assertion or debug message;
  * inside #if DEBUG ... #endif.
The heuristic misses text built from pieces and may flag data that only looks like words; such data is listed in the
baseline with a reason (the tables Android also keeps as English data: model names, option labels, diagnostics).

  ios_english_check.py                   check (CI: tests/run.sh and .github/workflows/ios.yml)
  ios_english_check.py --list [FILE]     print the flagged literals
  ios_english_check.py --write-baseline  rewrite the baseline from the sources
"""

import argparse
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SOURCES = (os.path.join("ios", "App", "Sources"), os.path.join("ios", "VoltKit", "Sources"))
BASELINE = os.path.join("ios", "Text", "english-baseline.tsv")
LITERAL = re.compile(r'"((?:[^"\\\n]|\\.)*)"')
WORD = re.compile(r"[A-Za-z]{3,}")
# Literals passed to these are not shown to a person (or are catalog keys).
NOT_SHOWN = re.compile(r"(TextCatalog\.(?:string|plural|template|render|has|value|isPlural)\(|systemName:|Image\(\"|"
                       r"accessibilityIdentifier\(|Notification\.Name\(|forResource:|withExtension:|"
                       r"print\(|debugPrint\(|NSLog\(|os_log\(|Logger\(|\.log\(|logger\.|assert\(|assertionFailure\(|"
                       r"precondition\(|preconditionFailure\(|fatalError\(|forKey:|UserDefaults|"
                       r"NSRegularExpression\(|identifier:|named:)\s*$")
IDENTIFIER = re.compile(r"^[a-z0-9_.:/\-]*$|^[a-z]+(?:[A-Z][a-z0-9]*)+$|^[A-Z0-9_]+$")


def strip_comment(line):
    """The code part of a line: text after // that isn't inside a literal is a comment."""
    out, i, quoted = [], 0, False
    while i < len(line):
        c = line[i]
        if quoted:
            if c == "\\":
                out.append(line[i:i + 2])
                i += 2
                continue
            if c == '"':
                quoted = False
        elif c == '"':
            quoted = True
        elif line.startswith("//", i):
            break
        out.append(c)
        i += 1
    return "".join(out)


def flagged(path):
    """[(line number, literal)] of user-facing English candidates in one Swift file."""
    found, debug, block = [], 0, False
    with open(path, encoding="utf-8") as f:
        lines = f.read().split("\n")
    for number, raw in enumerate(lines, 1):
        stripped = raw.strip()
        if block:
            if "*/" in raw:
                block = False
            continue
        if stripped.startswith("/*") and "*/" not in stripped:
            block = True
            continue
        if stripped.startswith("#if") and "DEBUG" in stripped:
            debug += 1
            continue
        if debug and stripped.startswith("#if"):
            debug += 1
            continue
        if debug and stripped.startswith("#endif"):
            debug -= 1
            continue
        if debug or stripped.startswith("//"):
            continue
        code = strip_comment(raw)
        for m in LITERAL.finditer(code):
            text = m.group(1)
            if NOT_SHOWN.search(code[:m.start()]) or re.match(r"\s*:\s*TextCatalog\.", code[m.end():]):
                continue
            plain = re.sub(r"\\\([^)]*\)", " ", text)
            if not WORD.search(plain) or IDENTIFIER.match(plain):
                continue
            if " " not in plain.strip() and not re.match(r"^[A-Z][a-z]{2,}", plain):
                continue
            found.append((number, text))
    return found


def scan():
    result = {}
    for top in SOURCES:
        for folder, _, files in os.walk(os.path.join(ROOT, top)):
            for name in sorted(files):
                if name.endswith(".swift"):
                    path = os.path.join(folder, name)
                    result[os.path.relpath(path, ROOT)] = flagged(path)
    return result


def read_baseline():
    counts = {}
    path = os.path.join(ROOT, BASELINE)
    if not os.path.exists(path):
        return counts
    with open(path, encoding="utf-8") as f:
        for line in f:
            cells = line.rstrip("\n").split("\t")
            if line.startswith("#") or not line.strip() or cells[0] == "file":
                continue
            counts[cells[0]] = int(cells[1])
    return counts


def write_baseline(result, old):
    lines = ["# The iPhone's English outside the text catalog (tools/l10n/ios_english_check.py): flagged literals per",
             "# Swift file. Counts may only go down. Columns: file, count, why it is still there.",
             "file\tcount\twhy"]
    reasons = {}
    path = os.path.join(ROOT, BASELINE)
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            for line in f:
                cells = line.rstrip("\n").split("\t")
                if len(cells) >= 3 and not line.startswith("#") and cells[0] != "file":
                    reasons[cells[0]] = cells[2]
    for name in sorted(result):
        if result[name]:
            lines.append("%s\t%d\t%s" % (name, len(result[name]), reasons.get(name, "to move into the catalog")))
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--list", nargs="?", const="", help="print flagged literals (optionally of one file)")
    parser.add_argument("--write-baseline", action="store_true")
    args = parser.parse_args(argv)
    result = scan()
    if args.list is not None:
        for name, items in sorted(result.items()):
            if args.list and args.list not in name:
                continue
            for number, text in items:
                print("%s:%d\t%s" % (name, number, text))
        return 0
    baseline = read_baseline()
    if args.write_baseline:
        write_baseline(result, baseline)
        print("ios_english_check: wrote %s (%d literals in %d files)" % (
            BASELINE, sum(len(v) for v in result.values()), sum(1 for v in result.values() if v)))
        return 0
    problems, lower = [], []
    for name, items in sorted(result.items()):
        allowed = baseline.get(name, 0)
        if len(items) > allowed:
            problems.append("%s: %d English literal(s) outside the text catalog, baseline %d. Move the new text into "
                            "the catalog (TextCatalog.string with an Android key, or an ios_ key in %s):" % (
                                name, len(items), allowed, "ios/Text/strings_ios.xml"))
            problems.extend("    %s:%d  \"%s\"" % (name, n, t) for n, t in items)
        elif len(items) < allowed:
            lower.append(name)
    for problem in problems:
        print("ios_english_check: " + problem, file=sys.stderr)
    if problems:
        return 1
    total = sum(len(v) for v in result.values())
    note = ("; %d file(s) below their baseline: run with --write-baseline to lower it" % len(lower)) if lower else ""
    print("ios_english_check: no new English outside the text catalog (%d baselined literals)%s" % (total, note))
    return 0


if __name__ == "__main__":
    sys.exit(main())
