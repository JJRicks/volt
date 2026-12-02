#!/usr/bin/env python3
"""Ride backup merge and UI checks; disposable emulator only, never a physical phone."""
import argparse
import json
from pathlib import Path
import re
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--adb', required=True)
parser.add_argument('--serial', required=True)
parser.add_argument('--app', type=Path, required=True)
parser.add_argument('--runner', type=Path, required=True)
parser.add_argument('--out', type=Path, required=True)
parser.add_argument('--case', action='append', help='widthxheight:theme:system-font-scale[:reduced]')
args = parser.parse_args()
if not re.fullmatch(r'emulator-\d+', args.serial):
    parser.error('An explicit emulator serial is required; physical devices are refused')
prefix = [args.adb, '-s', args.serial]
def run(*values, check=True):
    result = subprocess.run(prefix + list(values), text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180)
    if check and result.returncode:
        raise RuntimeError(result.stdout)
    return result.stdout
if run('shell', 'getprop', 'ro.kernel.qemu').strip() != '1' or run('shell', 'getprop', 'sys.boot_completed').strip() != '1':
    raise SystemExit('A booted disposable emulator is required')
args.out.mkdir(parents=True, exist_ok=True)
for package in ('com.jjricks.volt.tests', 'com.jjricks.volt'):
    run('uninstall', package, check=False)
run('install', str(args.app.resolve()))
run('install', str(args.runner.resolve()))
run('shell', 'cmd', 'bluetooth_manager', 'disable')
# Font and animator scale go back to what this run found (as run-backups.py does), not to fixed defaults.
found_font = run('shell', 'settings', 'get', 'system', 'font_scale').strip()
found_animator = run('shell', 'settings', 'get', 'global', 'animator_duration_scale').strip()
results = []
try:
    # 725x604 at 1x keeps the wide layout (rail, two columns); at 1.4x it is the phone layout (WideLayout: width over text scale).
    for case in args.case or ['344x882:dark:1', '725x604:light:1', '725x604:light:1.4']:
        fields = case.split(':')
        width, height = map(int, fields[0].split('x')); theme, font = fields[1:3]
        if theme not in ('dark', 'light') or not 280 <= width <= 1400 or not 280 <= height <= 1600 or not 1 <= float(font) <= 2:
            raise ValueError('Unsupported test case')
        reduced = len(fields) == 4 and fields[3] == 'reduced'
        run('shell', 'wm', 'density', '480'); run('shell', 'wm', 'size', f'{width * 3}x{height * 3}')
        run('shell', 'settings', 'put', 'system', 'font_scale', font)
        run('shell', 'settings', 'put', 'global', 'animator_duration_scale', '0' if reduced else '1')
        run('shell', 'pm', 'clear', 'com.jjricks.volt')
        for permission in ('BLUETOOTH_SCAN', 'BLUETOOTH_CONNECT', 'POST_NOTIFICATIONS'):
            run('shell', 'pm', 'grant', 'com.jjricks.volt', 'android.permission.' + permission)
        runner = 'RideBackupValidation'
        output = run('shell', 'am', 'instrument', '-w', '-e', 'theme', theme,
                     'com.jjricks.volt.tests/com.jjricks.volt.tests.' + runner)
        destination = args.out / case.replace(':', '-'); destination.mkdir(exist_ok=True)
        (destination / 'result.txt').write_text(output)
        # Each screenshot and the text census beside it (android-tests/TextCensus.java), for run-release-sweep.py --census.
        for image in [stem + suffix for stem in ('ride-backup-mapping', 'ride-backup-preview') for suffix in ('.png', '.census.tsv', '.census-error.txt')]:
            run('pull', '/sdcard/Android/data/com.jjricks.volt/files/' + image, str(destination.resolve() / image), check=False)
        passed = 'status=PASS' in output and 'status=FAIL' not in output
        results.append(dict(case=case, passed=passed)); print(f'{case}: {"PASS" if passed else "FAIL"}', flush=True)
        if not passed: print(output, flush=True)
        if passed:
            reopened = run('shell', 'am', 'instrument', '-w', '-e', 'mode', 'check-reopened-range',
                           'com.jjricks.volt.tests/com.jjricks.volt.tests.' + runner)
            (destination / 'reopened-range.txt').write_text(reopened)
            reopened_ok = 'status=PASS' in reopened and 'status=FAIL' not in reopened
            results.append(dict(case=case + ':cold-reopen', passed=reopened_ok))
            print(f'{case}:cold-reopen: {"PASS" if reopened_ok else "FAIL"}', flush=True)
            if not reopened_ok: print(reopened, flush=True)
finally:
    run('shell', 'wm', 'size', 'reset', check=False); run('shell', 'wm', 'density', 'reset', check=False)
    if found_font in ('', 'null'): run('shell', 'settings', 'delete', 'system', 'font_scale', check=False)
    else: run('shell', 'settings', 'put', 'system', 'font_scale', found_font, check=False)
    # Found unset, it stays an explicit 1: deleting it keeps Android's in-memory scale (run-release-sweep.py).
    run('shell', 'settings', 'put', 'global', 'animator_duration_scale', found_animator if found_animator not in ('', 'null') else '1', check=False)
    (args.out / 'results.json').write_text(json.dumps(results, indent=2) + '\n')
if not all(result['passed'] for result in results):
    raise SystemExit(1)
