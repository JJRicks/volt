#!/usr/bin/env python3
"""bundletool, pinned: Google's tool that turns the Play build's base module into an Android App Bundle (Apache-2.0).

Only the Google Play bundle needs it (VOLT_STORE=play bash build.sh; docs/play-build.md). The fetch is explicit and
checks the pinned SHA-256; build.sh only verifies the cached copy, offline, and prints its path.

  python3 setup/bundletool.py --fetch   download it once (network), into .local/bundletool/
  python3 setup/bundletool.py --path    verify the cached copy and print its path (what build.sh runs)
"""
import argparse
import hashlib
import pathlib
import sys
import time
import urllib.error
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[1]
CACHE = ROOT / '.local' / 'bundletool'
VERSION = '1.18.3'
NAME = 'bundletool-all-%s.jar' % VERSION
URL = 'https://github.com/google/bundletool/releases/download/%s/%s' % (VERSION, NAME)
SHA256 = 'a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29'
MAX_BYTES = 64 * 1024 * 1024
ATTEMPTS = 4


def fetch(url=URL, opener=urllib.request.urlopen, sleep=time.sleep):
    """The bytes at url, trying again after a network failure or a temporary refusal. The caller checks the hash."""
    wait = 2.0
    for attempt in range(1, ATTEMPTS + 1):
        try:
            with opener(url, timeout=60) as response:
                data = response.read(MAX_BYTES + 1)
            if len(data) > MAX_BYTES:
                raise SystemExit('%s is larger than expected; not saved' % NAME)
            return data
        except urllib.error.HTTPError as error:
            if error.code not in (408, 429, 500, 502, 503, 504) or attempt == ATTEMPTS:
                raise
        except (urllib.error.URLError, TimeoutError, ConnectionError):
            if attempt == ATTEMPTS:
                raise
        print('%s: trying again in %.0f s (%d of %d)' % (NAME, wait, attempt + 1, ATTEMPTS), file=sys.stderr)
        sleep(wait)
        wait *= 2
    raise AssertionError('unreachable')


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--fetch', action='store_true', help='download the pinned jar if it is missing (network)')
    parser.add_argument('--path', action='store_true', help='print the verified jar\'s path')
    args = parser.parse_args(argv)
    path = CACHE / NAME
    if not path.is_file():
        if not args.fetch:
            raise SystemExit('bundletool %s is missing. Run: python3 setup/bundletool.py --fetch' % VERSION)
        data = fetch()
        if hashlib.sha256(data).hexdigest() != SHA256:
            raise SystemExit('bundletool checksum mismatch; not saved')
        CACHE.mkdir(parents=True, exist_ok=True)
        partial = path.with_suffix('.part')
        partial.write_bytes(data)
        partial.replace(path)
    if hashlib.sha256(path.read_bytes()).hexdigest() != SHA256:
        raise SystemExit('bundletool checksum mismatch: %s. Remove it and fetch again.' % path)
    print(path if args.path else 'Pinned bundletool %s verified.' % VERSION)


if __name__ == '__main__':
    main()
