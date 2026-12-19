#!/usr/bin/env python3
"""The Google Play bundle's build steps (tools/play/play_build.py) and build.sh's switch (VOLT_STORE), without the
Android SDK: the Play manifest from the real one, the drawings in place of the real photos, the class check on small
classes javac compiles here, the base module's layout, and the default build untouched. Run by tests/run.sh."""
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile
from xml.etree import ElementTree

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True  # no __pycache__ in the source tree: the Play build counts tools/play/ as its input
sys.path.insert(0, str(ROOT / 'tools' / 'play'))
sys.path.insert(0, str(ROOT / 'setup'))
import play_build  # noqa: E402
import bundletool  # noqa: E402

ANDROID = play_build.ANDROID
NAME = play_build.NAME


def elements(root, path=''):
    """Every element as (its path, its attributes), in order."""
    here = path + '/' + root.tag
    found = [(here, tuple(sorted(root.attrib.items())))]
    for child in root:
        found += elements(child, here)
    return found


class ManifestTest(unittest.TestCase):
    def setUp(self):
        self.text = (ROOT / 'AndroidManifest.xml').read_text(encoding='utf-8')

    def test_the_play_manifest_has_no_shizuku_queries_or_update_job(self):
        out = play_build.play_manifest(self.text)
        lowered = out.lower()
        for word in ('shizuku', 'rikka', '<queries', 'com.navee.ucaret', 'updatecheckjob', 'access_network_state',
                     'ownercapture'):
            self.assertNotIn(word, lowered)

    def test_everything_else_is_kept_as_it_was(self):
        before = elements(ElementTree.fromstring(self.text))
        after = elements(ElementTree.fromstring(play_build.play_manifest(self.text)))
        removed = {name for _, _, name in play_build.REMOVED} | set(play_build.QUERIES)
        expected = [(path, attrs) for path, attrs in before
                    if dict(attrs).get(NAME) not in removed and not path.endswith('/queries')]
        self.assertEqual(after, expected)
        self.assertEqual(len(before) - len(after), len(play_build.REMOVED) + 1 + len(play_build.QUERIES))
        root = ElementTree.fromstring(play_build.play_manifest(self.text))
        self.assertEqual(root.get('package'), 'com.jjricks.volt')
        version = ElementTree.fromstring(self.text)
        for attr in ('versionCode', 'versionName'):
            self.assertEqual(root.get('{%s}%s' % (ANDROID, attr)), version.get('{%s}%s' % (ANDROID, attr)))
        self.assertIsNotNone(root.find("application/activity[@{%s}name='.MainActivity']" % ANDROID))
        self.assertIsNotNone(root.find("application/service[@{%s}name='.ScooterService']" % ANDROID))

    def test_a_missing_or_doubled_entry_is_refused(self):
        provider = '<provider android:name="rikka.shizuku.ShizukuProvider"'
        self.assertIn(provider, self.text)
        with self.assertRaisesRegex(play_build.Refused, 'ShizukuProvider'):
            play_build.play_manifest(self.text.replace(provider, '<provider android:name="rikka.shizuku.Other"'))
        doubled = self.text.replace('<uses-permission android:name="moe.shizuku.manager.permission.API_V23" />',
                                    '<uses-permission android:name="moe.shizuku.manager.permission.API_V23" />' * 2)
        with self.assertRaisesRegex(play_build.Refused, 'found 2'):
            play_build.play_manifest(doubled)

    def test_a_new_queries_entry_needs_a_decision(self):
        extra = self.text.replace('<package android:name="com.navee.ucaret" />',
                                  '<package android:name="com.navee.ucaret" /><package android:name="com.example.other" />')
        with self.assertRaisesRegex(play_build.Refused, 'queries'):
            play_build.play_manifest(extra)

    def test_any_shizuku_left_is_refused(self):
        leftover = self.text.replace('<application', '<!-- x --><uses-feature android:name="moe.shizuku.feature" /><application')
        with self.assertRaisesRegex(play_build.Refused, 'shizuku'):
            play_build.play_manifest(leftover)


class ResourcesTest(unittest.TestCase):
    def setUp(self):
        self.dir = pathlib.Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.dir)
        self.res, self.art, self.out = self.dir / 'res', self.dir / 'art', self.dir / 'out'
        for folder in (self.res / 'drawable-nodpi', self.res / 'values', self.art / 'drawable-nodpi'):
            folder.mkdir(parents=True)
        for name in ('a.webp', 'b_folded.webp'):
            (self.res / 'drawable-nodpi' / name).write_bytes(b'photo ' + name.encode())
            (self.art / 'drawable-nodpi' / name).write_bytes(b'drawing ' + name.encode())
        (self.res / 'values' / 'strings.xml').write_text('<resources/>')
        (self.res / 'values' / '.hidden').write_text('x')

    def test_drawings_replace_every_photo(self):
        self.assertEqual(play_build.play_res(self.res, self.art, self.out), 2)
        for name in ('a.webp', 'b_folded.webp'):
            self.assertEqual((self.out / 'drawable-nodpi' / name).read_bytes(), b'drawing ' + name.encode())
        self.assertEqual((self.out / 'values' / 'strings.xml').read_text(), '<resources/>')
        self.assertFalse((self.out / 'values' / '.hidden').exists(), 'aapt skips hidden files; so does the copy')

    def test_a_photo_without_a_drawing_is_refused(self):
        (self.art / 'drawable-nodpi' / 'a.webp').unlink()
        with self.assertRaisesRegex(play_build.Refused, 'photos without a drawing: a.webp'):
            play_build.play_res(self.res, self.art, self.out)

    def test_a_drawing_without_a_photo_is_refused(self):
        (self.art / 'drawable-nodpi' / 'c.webp').write_bytes(b'drawing c')
        with self.assertRaisesRegex(play_build.Refused, 'drawings without a photo: c.webp'):
            play_build.play_res(self.res, self.art, self.out)

    def test_a_photo_anywhere_in_the_result_is_refused(self):
        (self.res / 'drawable').mkdir()
        (self.res / 'drawable' / 'copy.webp').write_bytes(b'photo a.webp')
        with self.assertRaisesRegex(play_build.Refused, 'drawable/copy.webp'):
            play_build.play_res(self.res, self.art, self.out)
        shutil.rmtree(self.res / 'drawable')
        (self.art / 'drawable-nodpi' / 'a.webp').write_bytes(b'photo a.webp')
        with self.assertRaisesRegex(play_build.Refused, 'still in the Play resources'):
            play_build.play_res(self.res, self.art, self.out)

    def test_store_art_holds_only_the_pictures(self):
        (self.art / 'values').mkdir()
        with self.assertRaisesRegex(play_build.Refused, 'more than drawable-nodpi'):
            play_build.play_res(self.res, self.art, self.out)

    def test_the_real_drawings_cover_the_real_photos(self):
        count = play_build.play_res(ROOT / 'res', ROOT / 'store-art' / 'res', self.out)
        self.assertEqual(count, len(list((ROOT / 'res' / 'drawable-nodpi').glob('*.webp'))))
        self.assertEqual(sorted(p.name for p in (self.out / 'drawable-nodpi').iterdir()),
                         sorted(p.name for p in (ROOT / 'store-art' / 'res' / 'drawable-nodpi').iterdir()))
        self.assertTrue((self.out / 'values' / 'strings.xml').is_file())

    def test_licence_texts_of_left_out_libraries_go(self):
        assets = self.dir / 'assets'
        assets.mkdir()
        for name in play_build.DROPPED_LICENCES + ('Saira-OFL.txt',):
            (assets / name).write_text('licence')
        play_build.play_assets(assets)
        self.assertEqual(sorted(p.name for p in assets.iterdir()), ['Saira-OFL.txt'])
        with self.assertRaisesRegex(play_build.Refused, 'Shizuku-MIT.txt'):
            play_build.play_assets(assets)
        for name in play_build.DROPPED_LICENCES:
            self.assertTrue((ROOT / 'licenses' / name).is_file(), name + ' is a licence the GitHub build ships')


def javac():
    home = os.environ.get('JAVA_HOME')
    path = shutil.which('javac', path=(os.path.join(home, 'bin') + os.pathsep if home else '') + os.environ.get('PATH', ''))
    if not path:
        raise unittest.SkipTest('no javac')
    return path


class ClassesTest(unittest.TestCase):
    """The kept-class check on small classes in Volt's package, compiled here with PLAY true."""

    LIBRARY = {'rikka/shizuku/Shizuku.java': 'package rikka.shizuku; public class Shizuku { public static void ping() {} }'}

    def compile(self, sources, play=True):
        work = pathlib.Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, work)
        library, app, classes, lib_out = work / 'lib', work / 'app', work / 'classes', work / 'lib-classes'
        for rel, text in self.LIBRARY.items():
            (library / rel).parent.mkdir(parents=True, exist_ok=True)
            (library / rel).write_text(text)
        lib_out.mkdir()
        subprocess.run([javac(), '-nowarn', '-d', str(lib_out)] + [str(p) for p in library.rglob('*.java')], check=True)
        base = {'StoreBuild': 'final class StoreBuild { static final boolean PLAY = %s; }' % ('true' if play else 'false'),
                'MoreScreen': 'class MoreScreen { void checkForUpdates() { if (StoreBuild.PLAY) { openPlayPage(); return; } '
                              'Runnable r = () -> runUpdateCheck(); r.run(); } void openPlayPage() {} void runUpdateCheck() {} }',
                'UpdateCheckJob': 'class UpdateCheckJob { static void sync(boolean on) { if (StoreBuild.PLAY || !on) cancel(); '
                                  'else schedule(); } static void cancel() {} static void schedule() {} }'}
        for name in play_build.DROPPED:
            base[name] = 'class %s { static Object x; static void use() { rikka.shizuku.Shizuku.ping(); } }' % name
        base.update(sources)
        for name, body in base.items():
            path = app / 'com' / 'jjricks' / 'volt' / (name + '.java')
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text('package com.jjricks.volt;\n' + body + '\n')
        classes.mkdir()
        subprocess.run([javac(), '-nowarn', '-cp', str(lib_out), '-d', str(classes)] + [str(p) for p in app.rglob('*.java')],
                       check=True)
        return classes, work / 'kept'

    def test_folded_guards_pass_and_dropped_classes_go(self):
        classes, kept = self.compile({'Setup': 'class Setup { void go(int request) { '
                                               'if (!StoreBuild.PLAY && request == 5) ShizukuSetupActivity.use(); '
                                               'if (!StoreBuild.PLAY) { Object o = ShizukuCaptureClient.x; } } }'})
        count, removed = play_build.play_classes(classes, kept)
        self.assertEqual(removed, len(play_build.DROPPED))
        names = sorted(p.stem for p in (kept / 'com' / 'jjricks' / 'volt').iterdir())
        self.assertEqual(names, ['MoreScreen', 'Setup', 'StoreBuild', 'UpdateCheckJob'])
        self.assertEqual(count, 4)

    def test_a_kept_class_naming_a_dropped_one_is_refused(self):
        for body in ('class Setup { Object o = ShizukuStatus.x; }',
                     'class Setup { Runnable r = () -> OwnerCaptureEngine.use(); }',
                     'class Setup { Class<?> c = ShizukuSetupActivity.class; }',
                     'class Setup { void f(IOwnerCaptureService s) {} }'):
            classes, kept = self.compile({'Setup': body})
            with self.assertRaisesRegex(play_build.Refused, 'names the dropped'):
                play_build.play_classes(classes, kept)

    def test_a_kept_class_naming_the_library_is_refused(self):
        classes, kept = self.compile({'Setup': 'class Setup { void f() { rikka.shizuku.Shizuku.ping(); } }'})
        with self.assertRaisesRegex(play_build.Refused, 'names rikka'):
            play_build.play_classes(classes, kept)

    def test_the_github_update_check_from_check_for_updates_is_refused(self):
        classes, kept = self.compile({}, play=False)
        with self.assertRaisesRegex(play_build.Refused, r'MoreScreen.checkForUpdates calls a lambda[\s\S]*UpdateCheckJob.sync calls schedule'):
            play_build.play_classes(classes, kept)

    def test_a_missing_dropped_class_or_checked_method_is_refused(self):
        classes, kept = self.compile({})
        (classes / 'com' / 'jjricks' / 'volt' / 'ShizukuStatus.class').unlink()
        with self.assertRaisesRegex(play_build.Refused, 'no class com/jjricks/volt/ShizukuStatus to drop'):
            play_build.play_classes(classes, kept)
        classes, kept = self.compile({'MoreScreen': 'class MoreScreen { void other() {} }'})
        with self.assertRaisesRegex(play_build.Refused, 'MoreScreen has no method checkForUpdates'):
            play_build.play_classes(classes, kept)

    def test_instruction_lengths_cover_switches(self):
        """The call scan walks whole instructions: switches and wide operands don't throw it off."""
        classes, kept = self.compile({'MoreScreen': 'class MoreScreen { void checkForUpdates() { int k = 0; '
                                                    'for (int i = 0; i < 300; i++) k += i; long big = 70000L; double d = 1.5; '
                                                    'switch (k) { case 1: k++; break; case 2: k--; break; case 3: k = 9; break; } '
                                                    'switch (k) { case 1: k++; break; case 1000: k--; break; } openPlayPage(); } '
                                                    'void openPlayPage() {} void runUpdateCheck() {} }'})
        play_build.play_classes(classes, kept)
        calls = play_build.ClassFile((kept / 'com' / 'jjricks' / 'volt' / 'MoreScreen.class').read_bytes()).calls('checkForUpdates')
        self.assertEqual(calls, ({'openPlayPage'}, False))


class StoreBuildTest(unittest.TestCase):
    def test_the_play_copy_differs_only_in_the_flag(self):
        source = ROOT / 'src' / 'com' / 'jjricks' / 'volt' / 'StoreBuild.java'
        text = source.read_text(encoding='utf-8')
        self.assertIn('static final boolean PLAY = false;', text, 'the source tree is the GitHub build')
        with tempfile.TemporaryDirectory() as work:
            out = pathlib.Path(work) / 'StoreBuild.java'
            play_build.store_build(source, out)
            self.assertEqual(out.read_text(encoding='utf-8'), text.replace('PLAY = false;', 'PLAY = true;'))
            bad = pathlib.Path(work) / 'Bad.java'
            bad.write_text('final class StoreBuild { static final boolean PLAY = true; }')
            with self.assertRaises(play_build.Refused):
                play_build.store_build(bad, out)


class ModuleTest(unittest.TestCase):
    def setUp(self):
        self.dir = pathlib.Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.dir)
        (self.dir / 'dex').mkdir()
        (self.dir / 'dex' / 'classes.dex').write_bytes(b'dex')

    def apk(self, names):
        path = self.dir / 'proto.apk'
        with zipfile.ZipFile(path, 'w') as z:
            for name in names:
                z.writestr(name, name)
        return path

    def test_the_base_module_layout(self):
        out = self.dir / 'base.zip'
        play_build.module(self.apk(['AndroidManifest.xml', 'resources.pb', 'res/drawable-nodpi/a.webp', 'assets/x.txt']),
                          self.dir / 'dex', out)
        with zipfile.ZipFile(out) as z:
            self.assertEqual(sorted(z.namelist()), ['assets/x.txt', 'dex/classes.dex', 'manifest/AndroidManifest.xml',
                                                    'res/drawable-nodpi/a.webp', 'resources.pb'])

    def test_unexpected_or_missing_entries_are_refused(self):
        out = self.dir / 'base.zip'
        with self.assertRaisesRegex(play_build.Refused, 'unexpected entry'):
            play_build.module(self.apk(['AndroidManifest.xml', 'resources.pb', 'lib/x86/a.so']), self.dir / 'dex', out)
        with self.assertRaisesRegex(play_build.Refused, 'resources.pb'):
            play_build.module(self.apk(['AndroidManifest.xml']), self.dir / 'dex', out)
        for word in (b'moe.shizuku.privileged.api', b'Lrikka/shizuku/Shizuku;', b'Lmoe/shizuku/server/IShizukuService;'):
            (self.dir / 'dex' / 'classes.dex').write_bytes(b'dex\0' + word + b'\0')
            with self.assertRaisesRegex(play_build.Refused, 'classes.dex still holds'):
                play_build.module(self.apk(['AndroidManifest.xml', 'resources.pb']), self.dir / 'dex', out)
        (self.dir / 'dex' / 'classes.dex').write_bytes(b'dex\0onboardingOpenShizuku\0')
        play_build.module(self.apk(['AndroidManifest.xml', 'resources.pb']), self.dir / 'dex', out)
        (self.dir / 'dex' / 'classes.dex').unlink()
        with self.assertRaisesRegex(play_build.Refused, 'no classes.dex'):
            play_build.module(self.apk(['AndroidManifest.xml', 'resources.pb']), self.dir / 'dex', out)


def bash(script, local_env=None, **env):
    """Runs script after sourcing a copy of build.sh in a temporary folder, so this checkout's own local-build.env (if
    any) is never read; local_env, if given, is that folder's local-build.env."""
    full = dict((k, v) for k, v in os.environ.items() if not k.startswith(('VOLT_', 'NAVEE_')))
    full.update(env)
    with tempfile.TemporaryDirectory() as folder:
        shutil.copyfile(ROOT / 'build.sh', pathlib.Path(folder) / 'build.sh')
        if local_env is not None:
            (pathlib.Path(folder) / 'local-build.env').write_text(local_env, encoding='utf-8')
        return subprocess.run(['bash', '-c', 'source "$1/build.sh"; ' + script, '_', folder], env=full,
                              capture_output=True, text=True)


class BuildScriptTest(unittest.TestCase):
    def test_the_switch_is_off_by_default_and_refuses_typos(self):
        self.assertEqual(bash('navee_store').stdout.strip(), 'github')
        self.assertEqual(bash('navee_store', VOLT_STORE='').stdout.strip(), 'github')
        self.assertEqual(bash('navee_store', VOLT_STORE='play').stdout.strip(), 'play')
        for value in ('Play', 'github', '1', 'google'):
            result = bash('navee_store', VOLT_STORE=value)
            self.assertNotEqual(result.returncode, 0, value)
            self.assertIn('VOLT_STORE must be play', result.stderr)

    def test_the_environment_beats_local_build_env(self):
        local = 'VOLT_STORE=play\n'
        self.assertEqual(bash('navee_store', local_env=local).stdout.strip(), 'play')
        self.assertEqual(bash('navee_store', local_env=local, VOLT_STORE='').stdout.strip(), 'github')
        self.assertEqual(bash('navee_store', local_env='VOLT_STORE=\n', VOLT_STORE='play').stdout.strip(), 'play')
        result = bash('navee_load_upload_identity', local_env='VOLT_UPLOAD_ALIAS=from-file\n', VOLT_UPLOAD_ALIAS='',
                      VOLT_UPLOAD_KEYSTORE='/nonexistent.p12', VOLT_UPLOAD_PASSWORD='x')
        self.assertIn('VOLT_UPLOAD_KEYSTORE, VOLT_UPLOAD_ALIAS and VOLT_UPLOAD_PASSWORD', result.stderr)

    def test_the_upload_key_is_required(self):
        with tempfile.NamedTemporaryFile() as keystore:
            full = dict(VOLT_UPLOAD_KEYSTORE=keystore.name, VOLT_UPLOAD_ALIAS='upload', VOLT_UPLOAD_PASSWORD='x')
            self.assertEqual(bash('navee_load_upload_identity', **full).returncode, 0)
            for missing in full:
                env = dict(full)
                del env[missing]
                result = bash('navee_load_upload_identity', **env)
                self.assertNotEqual(result.returncode, 0, missing)
                self.assertIn('VOLT_UPLOAD_KEYSTORE, VOLT_UPLOAD_ALIAS and VOLT_UPLOAD_PASSWORD', result.stderr)
        result = bash('navee_load_upload_identity', VOLT_UPLOAD_KEYSTORE='/nonexistent.p12', VOLT_UPLOAD_ALIAS='u',
                      VOLT_UPLOAD_PASSWORD='x')
        self.assertIn('does not exist', result.stderr)

    def test_the_default_build_never_touches_the_play_inputs(self):
        script = (ROOT / 'build.sh').read_text(encoding='utf-8')
        body = script[script.index('navee_build_app() {'):]
        body = body[:body.index('\n}\n')]
        for word in ('store-art', 'play_build', 'aapt2', 'bundletool', 'StoreBuild', 'VOLT_UPLOAD', 'AAB_PATH'):
            self.assertNotIn(word, body)
        self.assertIn('navee_compile_java\n', body, 'the GitHub build compiles src/ whole, its own StoreBuild.java included')
        entry = script[script.rindex('\nnavee_load_config\n'):]
        self.assertIn('if [[ "$store" == play ]]; then navee_build_play; else navee_build_app; fi', entry)

    def test_the_play_build_never_writes_the_apk(self):
        script = (ROOT / 'build.sh').read_text(encoding='utf-8')
        body = script[script.index('navee_build_play() {'):]
        body = body[:body.index('\n}\n')]
        for word in ('APK_PATH', 'apksigner', 'NAVEE_SIGNING', 'navee_load_signing_identity', 'local-build.env'):
            self.assertNotIn(word, body.replace('AAB_PATH', ''))
        self.assertIn('BUILD_DIR="$NAVEE_BUILD_DIR/volt-play"', body)


class PinsTest(unittest.TestCase):
    def test_bundletool_is_pinned_and_documented(self):
        self.assertRegex(bundletool.SHA256, '^[0-9a-f]{64}$')
        self.assertTrue(bundletool.URL.startswith('https://github.com/google/bundletool/releases/download/'))
        for doc in ('docs/building.md', 'docs/play-build.md'):
            text = (ROOT / doc).read_text(encoding='utf-8')
            self.assertTrue('setup/bundletool.py --fetch' in text, doc + ' says how to fetch bundletool')
            self.assertTrue(bundletool.VERSION in text, doc + ' names bundletool ' + bundletool.VERSION)
        self.assertTrue(bundletool.SHA256 in (ROOT / 'docs' / 'play-build.md').read_text(encoding='utf-8'),
                        'docs/play-build.md gives the pinned SHA-256')

    def test_every_language_stays_in_every_install(self):
        import json
        config = json.loads((ROOT / 'tools' / 'play' / 'BundleConfig.json').read_text(encoding='utf-8'))
        dims = config['optimizations']['splitsConfig']['splitDimension']
        self.assertIn({'value': 'LANGUAGE', 'negate': True}, dims)


if __name__ == '__main__':
    result = unittest.main(argv=[sys.argv[0]], exit=False, verbosity=1).result
    if result.skipped:
        print('play-build-test: %d skipped: %s' % (len(result.skipped), result.skipped[0][1]), file=sys.stderr)
        sys.exit(1)
    sys.exit(0 if result.wasSuccessful() else 1)
