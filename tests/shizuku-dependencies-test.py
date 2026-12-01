#!/usr/bin/env python3
"""setup/shizuku-dependencies.py's download: tries again after a temporary refusal, with a wait that doubles, and never
after any other one. A fake opener and clock, never the network."""
import email.message
import importlib.util
import io
import pathlib
import socket
import unittest
import urllib.error

SOURCE = pathlib.Path(__file__).resolve().parents[1] / 'setup' / 'shizuku-dependencies.py'
spec = importlib.util.spec_from_file_location('shizuku_dependencies', SOURCE)
deps = importlib.util.module_from_spec(spec)
spec.loader.exec_module(deps)
URL = 'https://repo.example.invalid/dev/rikka/shizuku/api/13.1.5/api-13.1.5.aar'


def refusal(code, retry_after=None):
    headers = email.message.Message()
    if retry_after is not None:
        headers['Retry-After'] = retry_after
    return urllib.error.HTTPError(URL, code, 'refused', headers, io.BytesIO(b''))


class Server:
    """Answers each try with the next of its outcomes: bytes, or an exception to raise."""
    def __init__(self, *outcomes):
        self.outcomes = list(outcomes)
        self.tries = 0

    def __call__(self, url, timeout):
        assert url == URL and timeout == 30
        self.tries += 1
        outcome = self.outcomes.pop(0)
        if isinstance(outcome, BaseException):
            raise outcome
        return io.BytesIO(outcome)


class DownloadTest(unittest.TestCase):
    def fetch(self, server, **kwargs):
        self.waits, self.lines = [], []
        return deps.download(URL, opener=server, sleep=self.waits.append, log=self.lines.append, **kwargs)

    def test_first_try(self):
        server = Server(b'jar')
        self.assertEqual(self.fetch(server), b'jar')
        self.assertEqual((server.tries, self.waits), (1, []))

    def test_429_then_success_backs_off(self):
        server = Server(refusal(429), refusal(429), refusal(503), b'jar')
        self.assertEqual(self.fetch(server), b'jar')
        self.assertEqual(server.tries, 4)
        self.assertEqual(self.waits, [2.0, 4.0, 8.0])
        self.assertIn('HTTP 429, trying again in 2 s (2 of 5)', self.lines[0])

    def test_retry_after_is_honoured_and_capped(self):
        server = Server(refusal(429, '7'), refusal(429, '600'), refusal(429, 'Wed, 21 Oct 2026 07:28:00 GMT'), b'jar')
        self.assertEqual(self.fetch(server), b'jar')
        # 7 s asked (more than the 2 s backoff); 600 s capped at a minute; a date isn't read, so the backoff's 8 s.
        self.assertEqual(self.waits, [7.0, 60.0, 8.0])

    def test_gives_up_after_the_last_try(self):
        server = Server(*[refusal(429)] * 5)
        with self.assertRaises(urllib.error.HTTPError) as caught:
            self.fetch(server)
        self.assertEqual(caught.exception.code, 429)
        self.assertEqual(server.tries, 5)
        self.assertEqual(self.waits, [2.0, 4.0, 8.0, 16.0])

    def test_other_refusals_fail_at_once(self):
        for code in (403, 404, 410):
            server = Server(refusal(code), b'jar')
            with self.assertRaises(urllib.error.HTTPError):
                self.fetch(server)
            self.assertEqual((server.tries, self.waits), (1, []), code)

    def test_network_failures_are_tried_again(self):
        server = Server(urllib.error.URLError('reset'), socket.timeout('slow'), ConnectionResetError(), b'jar')
        self.assertEqual(self.fetch(server), b'jar')
        self.assertEqual(self.waits, [2.0, 4.0, 8.0])

    def test_fetch_still_checks_the_pinned_hash(self):
        # main() hashes whatever download returns before writing it (a cache restore is checked the same way).
        source = SOURCE.read_text(encoding='utf-8')
        self.assertIn("data = download(url)\n            if hashlib.sha256(data).hexdigest() != expected:", source)
        self.assertIn("if hashlib.sha256(path.read_bytes()).hexdigest() != expected:", source)


if __name__ == '__main__':
    unittest.main()
