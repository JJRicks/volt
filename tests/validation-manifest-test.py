#!/usr/bin/env python3
"""The validation runner's manifest (android-tests/AndroidManifest.xml) must stay installable on the emulators.

Android 16 (API 36) refuses to install an APK whose manifest has more than 100 <instrumentation> elements:
"INSTALL_PARSE_FAILED_UNEXPECTED_EXCEPTION ... The number of child instrumentation elements exceeded the max allowed in
manifest". Lowering the runner's targetSdkVersion to 35 doesn't lift it (tried on an API 36 emulator, Dec 2026). CI
installs nothing on a device, so without this check the 101st validation class passes CI and then every emulator step
refuses the runner APK. Validations past the cap extend ValidationPart and run through PartsValidation (-e part <class>);
this also checks that run-release-sweep.py's PARTS list matches those sources. No SDK, device or network."""
import ast
import pathlib
import re
import sys
import tempfile
import unittest
from xml.etree import ElementTree

ANDROID = '{http://schemas.android.com/apk/res/android}'
TESTS = pathlib.Path(__file__).resolve().parents[1] / 'android-tests'
MANIFEST = TESTS / 'AndroidManifest.xml'
SWEEP = TESTS / 'run-release-sweep.py'
# Android 16's cap on child <instrumentation> elements in one manifest.
INSTRUMENTATION_CAP = 100


def registered(path):
    root = ElementTree.parse(path).getroot()
    return [element.get(ANDROID + 'name').rsplit('.', 1)[1] for element in root.findall('instrumentation')]


def manifest_problem(path):
    """None when the manifest is under Android 16's cap, else why it isn't."""
    count = len(registered(path))
    if count > INSTRUMENTATION_CAP:
        return (f'{path.name}: {count} <instrumentation> elements; Android 16 refuses more than {INSTRUMENTATION_CAP} '
                'at install. Make the new validation a ValidationPart (see android-tests/ValidationPart.java).')
    return None


def sweep_parts():
    """run-release-sweep.py's PARTS tuple, read without running the sweep."""
    for node in ast.parse(SWEEP.read_text(encoding='utf-8')).body:
        if isinstance(node, ast.Assign) and any(isinstance(t, ast.Name) and t.id == 'PARTS' for t in node.targets):
            return set(ast.literal_eval(node.value))
    raise AssertionError('run-release-sweep.py has no PARTS')


def source_parts():
    return {path.stem for path in TESTS.glob('*.java')
            if re.search(r'\bclass\s+' + re.escape(path.stem) + r'\s+extends\s+ValidationPart\b', path.read_text(encoding='utf-8'))}


def synthetic(count):
    entries = ''.join(f'<instrumentation android:name="t.V{i}" android:targetPackage="t" />' for i in range(count))
    return ('<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="t.tests">'
            f'<uses-sdk android:minSdkVersion="26" android:targetSdkVersion="35" />{entries}</manifest>')


class ValidationManifestTest(unittest.TestCase):
    def check(self, count):
        with tempfile.TemporaryDirectory() as folder:
            path = pathlib.Path(folder) / 'AndroidManifest.xml'
            path.write_text(synthetic(count), encoding='utf-8')
            return manifest_problem(path)

    def test_cap_edges(self):
        self.assertIsNone(self.check(100))
        self.assertIn('101 <instrumentation>', self.check(101))  # whatever the targetSdkVersion

    def test_runner_manifest_is_under_the_cap(self):
        self.assertIsNone(manifest_problem(MANIFEST))

    def test_parts_run_through_parts_validation(self):
        parts, names = source_parts(), set(registered(MANIFEST))
        self.assertTrue(parts, 'no ValidationPart sources found')
        self.assertEqual(sweep_parts(), parts, "run-release-sweep.py's PARTS must list exactly the ValidationPart classes")
        self.assertIn('PartsValidation', names)
        self.assertFalse(parts & names, 'a ValidationPart has its own <instrumentation> element: ' + ', '.join(sorted(parts & names)))


if __name__ == '__main__':
    sys.exit(0 if unittest.main(exit=False, verbosity=1).result.wasSuccessful() else 1)
