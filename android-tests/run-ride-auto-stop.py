#!/usr/bin/env python3
"""Automatic ride end checks on synthetic journals and synthetic recordings left to the service tick; disposable emulator only, never a phone serial."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import time

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--adb', required=True)
parser.add_argument('--serial', required=True)
parser.add_argument('--app', type=Path, required=True)
parser.add_argument('--runner', type=Path, required=True)
parser.add_argument('--out', type=Path, required=True)
parser.add_argument('--case', action='append', help='widthxheight:theme:system-font-scale[:reduced]')
parser.add_argument('--no-live', action='store_true', help='skip the went-quiet checks through the service tick (about 2.5 minutes per case)')
args = parser.parse_args()
if not re.fullmatch(r'emulator-\d+', args.serial):
    parser.error('An explicit emulator serial is required; physical devices are refused')
prefix = [args.adb, '-s', args.serial]
def run(*values, check=True, timeout=180):
    result = subprocess.run(prefix + list(values), text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)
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
    for case in args.case or ['344x882:dark:1', '344x882:light:1.4', '725x604:light:1.4', '725x604:dark:1']:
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
        runner = 'RideAutoStopValidation'
        # The went-quiet checks wait out the real 1-minute countdown twice.
        output = run('shell', 'am', 'instrument', '-w', '-e', 'theme', theme, '-e', 'variant', case.replace(':', '-'),
                     '-e', 'live', '0' if args.no_live else '1',
                     'com.jjricks.volt.tests/com.jjricks.volt.tests.' + runner, timeout=600)
        destination = args.out / case.replace(':', '-'); destination.mkdir(exist_ok=True)
        (destination / 'result.txt').write_text(output)
        directory = 'auto-stop-validation'
        run('pull', '/sdcard/Android/data/com.jjricks.volt/files/' + directory, str(destination.resolve()), check=False)
        if 'result=PASS' in output:
            # The fixture leaves "Ride saved automatically" posted; capture it in the real shade.
            run('shell', 'cmd', 'statusbar', 'expand-notifications'); time.sleep(2.5)
            shade = subprocess.run(prefix + ['exec-out', 'screencap', '-p'], stdout=subprocess.PIPE, timeout=60).stdout
            shot = destination / f"{case.replace(':', '-')}-notification-shade.png"
            shot.write_bytes(shade)
            # Its census (the app's notifications, TextCensus.writeNotifications) came with the pull; put it beside the PNG.
            for suffix in ('.census.tsv', '.census-error.txt'):
                for taken in list(destination.rglob(shot.stem + suffix)):
                    if taken.parent != destination: taken.replace(destination / (shot.stem + suffix))
            run('shell', 'cmd', 'statusbar', 'collapse', check=False)
        passed = 'result=PASS' in output and 'result=FAIL' not in output
        results.append(dict(case=case, passed=passed)); print(f'{case}: {"PASS" if passed else "FAIL"}', flush=True)
        if not passed: print(output, flush=True)
finally:
    run('shell', 'wm', 'size', 'reset', check=False); run('shell', 'wm', 'density', 'reset', check=False)
    if found_font in ('', 'null'): run('shell', 'settings', 'delete', 'system', 'font_scale', check=False)
    else: run('shell', 'settings', 'put', 'system', 'font_scale', found_font, check=False)
    # Found unset, it stays an explicit 1: deleting it keeps Android's in-memory scale (run-release-sweep.py).
    run('shell', 'settings', 'put', 'global', 'animator_duration_scale', found_animator if found_animator not in ('', 'null') else '1', check=False)
    (args.out / 'results.json').write_text(json.dumps(results, indent=2) + '\n')
if not all(result['passed'] for result in results):
    raise SystemExit(1)
