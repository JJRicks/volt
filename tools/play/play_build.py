#!/usr/bin/env python3
"""The Google Play bundle's own build steps (VOLT_STORE=play bash build.sh; docs/play-build.md). build.sh runs them.

  manifest --in AndroidManifest.xml --out <file>   the Play manifest: no Shizuku entries, no <queries>, no update job
  res --res res --art store-art/res --out <dir>    res/ with Volt's drawings in place of every product photo
  assets --dir <assets dir>                        drops the licence texts of the libraries the bundle leaves out
  store-build --src <StoreBuild.java> --out <file> the same class with PLAY true
  classes --classes <dir> --out <dir>              the compiled classes the bundle keeps, checked for what it leaves out
  module --apk <proto apk> --dex <dir> --out <zip> bundletool's base module (manifest/, dex/, res/, resources.pb, assets/)

Every step refuses rather than guess: an entry it should remove that isn't there, a photo with no drawing, a kept class
that still names a dropped one. The GitHub build runs none of this.
"""
import argparse
import hashlib
import os
import pathlib
import re
import shutil
import struct
import sys
import zipfile
from xml.etree import ElementTree

ANDROID = 'http://schemas.android.com/apk/res/android'
NAME = '{%s}name' % ANDROID

# Removed from the Play manifest, each found exactly once: (parent, tag, android:name).
REMOVED = (
    # Shizuku key capture (Play's Device and Network Abuse policy): its API permission, its provider and setup screen.
    ('manifest', 'uses-permission', 'moe.shizuku.manager.permission.API_V23'),
    ('application', 'meta-data', 'moe.shizuku.client.V3_SUPPORT'),
    ('application', 'provider', 'rikka.shizuku.ShizukuProvider'),
    ('application', 'activity', '.ShizukuSetupActivity'),
    # The automatic GitHub update check (Play updates Volt itself), and the permission only its network constraint uses.
    ('application', 'service', '.UpdateCheckJob'),
    ('manifest', 'uses-permission', 'android.permission.ACCESS_NETWORK_STATE'),
)
# <queries> goes whole. Shizuku's manager is the Shizuku route's; the NAVEE app's entry is read only by the capture
# helper (OwnerCaptureEngine, in Shizuku's shell process), which the bundle leaves out. A new entry needs a decision here.
QUERIES = frozenset(('moe.shizuku.privileged.api', 'com.navee.ucaret'))
# None of these may be left anywhere in the Play manifest.
MANIFEST_FORBIDDEN = ('shizuku', 'updatecheckjob', 'com.navee.ucaret', 'ownercapture')

# The app's classes the bundle leaves out, with their inner classes: Shizuku key capture, its helper process and the
# helper's guard script (build.sh generates it), and the helper's AIDL interfaces.
PACKAGE = 'com/jjricks/volt/'
DROPPED = ('ShizukuSetupActivity', 'ShizukuCaptureClient', 'ShizukuStatus', 'OwnerCaptureUserService',
           'OwnerCaptureEngine', 'OwnerCaptureProcess', 'OwnerCaptureGuardScript', 'IOwnerCaptureService',
           'IOwnerCaptureCallback')
# Library packages no kept class may name: the Shizuku library and AndroidX annotations (only Shizuku used them); their
# jars stay out of the dex.
LIBRARIES = ('rikka/', 'moe/shizuku/', 'androidx/annotation/')
# Methods whose Play code must not call these (by name), nor make a lambda: "Check for updates" opens Volt's Play page
# and never starts the GitHub check; the update job is never scheduled.
CALL_BANS = {
    (PACKAGE + 'MoreScreen', 'checkForUpdates'): ('runUpdateCheck',),
    (PACKAGE + 'UpdateCheckJob', 'sync'): ('schedule',),
}
# Text no Play dex may hold, in either spelling (a class descriptor or a package name): Shizuku's packages.
DEX_FORBIDDEN = (b'moe.shizuku', b'moe/shizuku', b'rikka.shizuku', b'rikka/shizuku')
# Licence texts (licenses/) of libraries the bundle leaves out.
DROPPED_LICENCES = ('Shizuku-MIT.txt', 'AndroidX-Apache-2.0.txt')
PHOTOS = 'drawable-nodpi'


class Refused(Exception):
    pass


# ---------------------------------------------------------------- manifest

def play_manifest(text):
    """The Play manifest's text for the GitHub manifest's text."""
    ElementTree.register_namespace('android', ANDROID)
    root = ElementTree.fromstring(text)
    if root.tag != 'manifest':
        raise Refused('not an Android manifest')
    application = root.find('application')
    if application is None:
        raise Refused('the manifest has no <application>')
    parents = {'manifest': root, 'application': application}
    for parent, tag, name in REMOVED:
        found = [e for e in parents[parent].findall(tag) if e.get(NAME) == name]
        if len(found) != 1:
            raise Refused('expected one <%s android:name="%s"> in <%s>, found %d' % (tag, name, parent, len(found)))
        parents[parent].remove(found[0])
    queries = root.findall('queries')
    if len(queries) != 1:
        raise Refused('expected one <queries>, found %d' % len(queries))
    listed = [(e.tag, e.get(NAME)) for e in queries[0]]
    if sorted(listed) != sorted(('package', q) for q in QUERIES):
        raise Refused('<queries> lists %s; the Play build knows only %s' % (listed, sorted(QUERIES)))
    root.remove(queries[0])
    out = ElementTree.tostring(root, encoding='unicode')
    left = [word for word in MANIFEST_FORBIDDEN if word in out.lower()]
    if left:
        raise Refused('the Play manifest still names: ' + ', '.join(left))
    return '<?xml version="1.0" encoding="utf-8"?>\n' + out + '\n'


# ---------------------------------------------------------------- resources

def _sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def _visible(rel):
    """aapt's rule: hidden names and editor backups (*~) aren't resources."""
    return not any(part.startswith('.') or part.endswith('~') for part in rel.parts)


def play_res(res, art, out):
    """Copies res/ to out with every product photo replaced by its drawing (same name, same size). Returns the count."""
    res, art, out = pathlib.Path(res), pathlib.Path(art), pathlib.Path(out)
    extra = sorted(p.name for p in art.iterdir() if p.name != PHOTOS and _visible(pathlib.Path(p.name)))
    if extra:
        raise Refused('store-art/res holds more than %s/: %s' % (PHOTOS, ', '.join(extra)))
    photos = sorted(p.name for p in (res / PHOTOS).iterdir() if _visible(pathlib.Path(p.name)))
    drawings = sorted(p.name for p in (art / PHOTOS).iterdir() if _visible(pathlib.Path(p.name)))
    if photos != drawings:
        raise Refused('photos without a drawing: %s; drawings without a photo: %s' % (
            ', '.join(sorted(set(photos) - set(drawings))) or 'none', ', '.join(sorted(set(drawings) - set(photos))) or 'none'))
    if out.exists():
        shutil.rmtree(out)
    for path in sorted(res.rglob('*')):
        rel = path.relative_to(res)
        if path.is_file() and _visible(rel):
            (out / rel).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(path, out / rel)
    for name in drawings:
        shutil.copyfile(art / PHOTOS / name, out / PHOTOS / name)
    photo_hashes = {_sha256(res / PHOTOS / name) for name in photos}
    for path in sorted(out.rglob('*')):
        if path.is_file() and _sha256(path) in photo_hashes:
            raise Refused('a product photo is still in the Play resources: %s' % path.relative_to(out))
    return len(drawings)


def play_assets(folder):
    folder = pathlib.Path(folder)
    for name in DROPPED_LICENCES:
        path = folder / name
        if not path.is_file():
            raise Refused('expected the licence text %s in the assets' % name)
        path.unlink()


def store_build(src, out):
    text = pathlib.Path(src).read_text(encoding='utf-8')
    line = 'static final boolean PLAY = false;'
    if text.count(line) != 1:
        raise Refused('StoreBuild.java must hold "%s" once' % line)
    out = pathlib.Path(out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(text.replace(line, 'static final boolean PLAY = true;'), encoding='utf-8')


# ---------------------------------------------------------------- class files

# Instruction lengths (JVMS 6.5) other than 1; tableswitch, lookupswitch and wide are measured where they stand.
_LENGTHS = dict.fromkeys((0x10, 0x12, 0xa9, 0xbc) + tuple(range(0x15, 0x1a)) + tuple(range(0x36, 0x3b)), 2)
_LENGTHS.update(dict.fromkeys((0x11, 0x13, 0x14, 0x84, 0xbb, 0xbd, 0xc0, 0xc1, 0xc6, 0xc7) + tuple(range(0x99, 0xa9))
                              + tuple(range(0xb2, 0xb9)), 3))
_LENGTHS.update({0xc5: 4, 0xb9: 5, 0xba: 5, 0xc8: 5, 0xc9: 5})


def _length(code, i):
    op = code[i]
    if op in (0xaa, 0xab):
        p = (i + 4) & ~3
        if op == 0xaa:
            low, high = struct.unpack('>ii', code[p + 4:p + 12])
            return p + 12 + 4 * (high - low + 1) - i
        return p + 8 + 8 * struct.unpack('>i', code[p + 4:p + 8])[0] - i
    if op == 0xc4:
        return 6 if code[i + 1] == 0x84 else 4
    return _LENGTHS.get(op, 1)


class ClassFile:
    """The parts of a class file the checks read: its name, its constant pool's text, and each method's calls."""

    def __init__(self, data):
        if data[:4] != b'\xca\xfe\xba\xbe':
            raise Refused('not a class file')
        self.data = data
        count = struct.unpack('>H', data[8:10])[0]
        self.pool = [None] * count
        i, n = 10, 1
        while n < count:
            tag = data[i]
            if tag == 1:
                size = struct.unpack('>H', data[i + 1:i + 3])[0]
                self.pool[n] = (1, data[i + 3:i + 3 + size].decode('utf-8', 'replace'))
                i += 3 + size
            elif tag in (7, 8, 16, 19, 20):
                self.pool[n] = (tag, struct.unpack('>H', data[i + 1:i + 3])[0])
                i += 3
            elif tag == 15:
                i += 4
            elif tag in (3, 4, 9, 10, 11, 12, 17, 18):
                self.pool[n] = (tag,) + struct.unpack('>HH', data[i + 1:i + 5])
                i += 5
            elif tag in (5, 6):
                i += 9
                n += 1
            else:
                raise Refused('unknown constant pool tag %d' % tag)
            n += 1
        self.name = self._text(self.pool[struct.unpack('>H', data[i + 2:i + 4])[0]][1])
        i += 6
        interfaces = struct.unpack('>H', data[i:i + 2])[0]
        i += 2 + 2 * interfaces
        self.methods = {}
        for kind in ('fields', 'methods'):
            members = struct.unpack('>H', data[i:i + 2])[0]
            i += 2
            for _ in range(members):
                name = self._text(struct.unpack('>H', data[i + 2:i + 4])[0])
                attributes = struct.unpack('>H', data[i + 6:i + 8])[0]
                i += 8
                for _ in range(attributes):
                    attribute = self._text(struct.unpack('>H', data[i:i + 2])[0])
                    size = struct.unpack('>I', data[i + 2:i + 6])[0]
                    if kind == 'methods' and attribute == 'Code':
                        length = struct.unpack('>I', data[i + 10:i + 14])[0]
                        self.methods.setdefault(name, []).append(data[i + 14:i + 14 + length])
                    i += 6 + size

    def _text(self, index):
        entry = self.pool[index]
        return entry[1] if entry and entry[0] == 1 else ''

    def texts(self):
        return [e[1] for e in self.pool if e and e[0] == 1]

    def calls(self, method):
        """(the names this method's code invokes, whether it makes a lambda or other invokedynamic), over its overloads;
        None when the class has no such method."""
        if method not in self.methods:
            return None
        names, dynamic = set(), False
        for code in self.methods[method]:
            i = 0
            while i < len(code):
                op = code[i]
                if 0xb6 <= op <= 0xb9:
                    ref = self.pool[struct.unpack('>H', code[i + 1:i + 3])[0]]
                    names.add(self._text(self.pool[ref[2]][1]))
                elif op == 0xba:
                    dynamic = True
                i += _length(code, i)
        return names, dynamic


_DROPPED = re.compile(re.escape(PACKAGE) + r'(%s)(?=[;$<.]|$)' % '|'.join(DROPPED))


def dropped(name):
    """Whether a class (internal name, e.g. com/jjricks/volt/ShizukuStatus$1) is one the bundle leaves out."""
    return name.split('$', 1)[0] in {PACKAGE + d for d in DROPPED}


def problems(cls):
    """What a kept class may not hold: a name of a dropped class or a left-out library, or a banned call."""
    found = []
    for text in cls.texts():
        for library in LIBRARIES:
            if library in text:
                found.append('names %s (%s)' % (library.rstrip('/'), text))
        for match in _DROPPED.finditer(text):
            found.append('names the dropped %s' % match.group(1))
    return found


def play_classes(classes, out):
    """Copies the kept classes to out. Refuses a kept class that names a dropped one or a library, a banned call, or a
    dropped class (or banned method) that isn't there to drop. Returns (kept, dropped) counts."""
    classes, out = pathlib.Path(classes), pathlib.Path(out)
    if out.exists():
        shutil.rmtree(out)
    kept = removed = 0
    seen, errors, bans = set(), [], dict(CALL_BANS)
    for path in sorted(classes.rglob('*.class')):
        cls = ClassFile(path.read_bytes())
        if dropped(cls.name):
            seen.add(cls.name.split('$', 1)[0][len(PACKAGE):])
            removed += 1
            continue
        errors += ['%s %s' % (cls.name, p) for p in problems(cls)]
        for (owner, method), names in CALL_BANS.items():
            if cls.name != owner:
                continue
            calls = cls.calls(method)
            if calls is None:
                errors.append('%s has no method %s to check' % (owner, method))
                continue
            bans.pop((owner, method), None)
            hits = sorted(calls[0] & set(names))
            if hits or calls[1]:
                errors.append('%s.%s calls %s' % (owner, method, ', '.join(hits + (['a lambda'] if calls[1] else []))))
        target = out / path.relative_to(classes)
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(path, target)
        kept += 1
    errors += ['no class %s%s to drop' % (PACKAGE, d) for d in DROPPED if d not in seen]
    errors += ['no class %s to check' % owner for owner, _ in bans]
    if errors:
        raise Refused('the Play classes:\n  ' + '\n  '.join(errors))
    return kept, removed


# ---------------------------------------------------------------- base module

def module(apk, dex, out):
    """bundletool's base module from aapt2's proto-format APK and d8's dex: manifest/, dex/, res/, resources.pb, assets/."""
    dexes = sorted(pathlib.Path(dex).glob('classes*.dex'))
    if not dexes:
        raise Refused('no classes.dex in %s' % dex)
    for path in dexes:
        data = path.read_bytes()
        found = [word.decode() for word in DEX_FORBIDDEN if word in data]
        if found:
            raise Refused('%s still holds %s' % (path.name, ', '.join(found)))
    names = set()
    with zipfile.ZipFile(apk) as source, zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as target:
        for info in source.infolist():
            name = info.filename
            if name == 'AndroidManifest.xml':
                path = 'manifest/AndroidManifest.xml'
            elif name == 'resources.pb' or name.startswith(('res/', 'assets/')):
                path = name
            else:
                raise Refused('unexpected entry in the proto APK: %s' % name)
            names.add(path)
            target.writestr(path, source.read(name))
        for path in dexes:
            target.write(path, 'dex/' + path.name)
    for required in ('manifest/AndroidManifest.xml', 'resources.pb'):
        if required not in names:
            raise Refused('the proto APK has no %s' % required.split('/')[-1])


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest='step', required=True)
    p = sub.add_parser('manifest'); p.add_argument('--in', dest='source', required=True); p.add_argument('--out', required=True)
    p = sub.add_parser('res'); p.add_argument('--res', required=True); p.add_argument('--art', required=True); p.add_argument('--out', required=True)
    p = sub.add_parser('assets'); p.add_argument('--dir', required=True)
    p = sub.add_parser('store-build'); p.add_argument('--src', required=True); p.add_argument('--out', required=True)
    p = sub.add_parser('classes'); p.add_argument('--classes', required=True); p.add_argument('--out', required=True)
    p = sub.add_parser('module'); p.add_argument('--apk', required=True); p.add_argument('--dex', required=True); p.add_argument('--out', required=True)
    args = parser.parse_args(argv)
    try:
        if args.step == 'manifest':
            text = play_manifest(pathlib.Path(args.source).read_text(encoding='utf-8'))
            pathlib.Path(args.out).parent.mkdir(parents=True, exist_ok=True)
            pathlib.Path(args.out).write_text(text, encoding='utf-8')
        elif args.step == 'res':
            print('Play resources: %d drawings in place of the product photos' % play_res(args.res, args.art, args.out))
        elif args.step == 'assets':
            play_assets(args.dir)
        elif args.step == 'store-build':
            store_build(args.src, args.out)
        elif args.step == 'classes':
            kept, removed = play_classes(args.classes, args.out)
            print('Play classes: %d kept, %d left out (Shizuku key capture)' % (kept, removed))
        else:
            module(args.apk, args.dex, args.out)
    except Refused as error:
        print('Play build refused: %s' % error, file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
