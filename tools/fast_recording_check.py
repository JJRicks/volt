#!/usr/bin/env python3
"""Checks the faster readings in a Volt ride journal (2.0.9 FAST rows; docs/recording-reference.md).

Reads one ride's sensor CSV (the journal, or the Sensor CSV export, a byte copy of it) and reports, without changing it:

- every FAST speed lies inside the window of the push that confirmed it (the next speed push after it landed), the test
  Volt's recording and riding mode's Max use (FastSpeedReads.window), and inside the previous push's window when that push
  was fresh (1.5 s) when the read was asked; pushes are matched only on the same clock (a RECOVER, or a frame clock that
  goes back, starts a new one: after a phone reboot the clock starts again and can repeat earlier values);
- every FAST row sits where the writer puts it: right after a COMMIT, numbered with that frame, no newer than the frame and
  at most 5 s older, never before its segment's first frame (no row across a gap), never after STOP;
- voltage and current come in pairs (same clock);
- the journal grows at most 15 % with the FAST rows;
- the highest speed (FAST or push) for the summary's Max, and the FAST rows per minute (to see both stretches of a ride).

Exit 0 when every check passes, 1 when one fails, 2 when the file can't be read. Nothing it prints holds coordinates or
identifiers: clocks are relative to the ride's START.

    python3 -I tools/fast_recording_check.py <ride.csv> [--max-growth 0.15] [--json]
"""
import argparse
import csv
import io
import json
import sys

HEADER = ["schema_version", "event", "recorded_utc", "wall_ms", "monotonic_ms", "frame", "key", "numeric", "text", "unit",
          "source_command", "sensor_updated_monotonic_ms", "sensor_age_ms", "current_direction", "details"]
# FastSpeedReads' bounds (window()).
REACH_KMH, RISE_KMH_PER_S, FALL_KMH_PER_S = 4.0, 25.0, 35.0
PUSH_LAG_MS, PUSH_FRESH_MS = 200, 1500
FAST_MAX_AGE_MS = 5000  # RideStore.FAST_MAX_AGE_MS
SEGMENT_BREAK_MS = 5000  # a frame this long after the last starts a new segment (RideStore.MAX_INTEGRATION_INTERVAL_MS)
SPEED_PUSH_COMMANDS = {0x91, 0x92}
SEGMENT_EVENTS = {"START", "GAP", "HEARTBEAT", "RECOVER"}


def window(kmh, ref_from, ref_to, from_ms, to_ms):
    """FastSpeedReads.window: where the speed can be at a reading taken between from_ms and to_ms."""
    after = max(0, to_ms - ref_from) / 1000.0
    before = max(0, ref_to - from_ms) / 1000.0
    return (kmh - REACH_KMH - max(FALL_KMH_PER_S * after, RISE_KMH_PER_S * before),
            kmh + REACH_KMH + max(RISE_KMH_PER_S * after, FALL_KMH_PER_S * before))


def _int(text):
    return int(text) if text not in ("", None) else None


def _float(text):
    return float(text) if text not in ("", None) else None


def _asked(details):
    for part in (details or "").split(";"):
        if part.startswith("asked="):
            try:
                return int(part[6:])
            except ValueError:
                return None
    return None


def check(text, max_growth=0.15):
    """The report for one journal's text: {"ok": bool, "failures": [...], ...}."""
    rows = list(csv.reader(io.StringIO(text)))
    if not rows or rows[0] != HEADER:
        raise ValueError("not a Volt ride journal (header)")
    failures = []
    pushes = []  # (clock, landed mono, km/h), one per push; clock counts RECOVERs (and clocks going back)
    clock = 0
    clock_base = {}  # each clock's first frame mono (clock 0: START's)
    recovered = False  # a RECOVER since the last frame (its new clock already counted)
    seen_push = set()
    fast_speed, fast_power = [], {}
    start_mono = None
    stopped = False
    in_frame = None  # the frame number between BEGIN and COMMIT
    committed = None  # (frame number, frame mono) of the last COMMIT, while only FAST rows follow it
    frame_mono = {}
    last_frame_mono = None
    segment_start = None
    new_segment = True
    fast_bytes = other_bytes = 0
    for line_no, r in enumerate(rows[1:], start=2):
        size = len(",".join(r)) + 1
        if len(r) != len(HEADER):
            other_bytes += size
            continue
        event = r[1]
        mono = _int(r[4])
        if event == "FAST":
            fast_bytes += size
            where = "line %d" % line_no
            if stopped:
                failures.append("%s: FAST row after STOP" % where)
                continue
            if committed is None:
                failures.append("%s: FAST row not right after a COMMIT" % where)
                continue
            number, fmono = committed
            if _int(r[5]) != number:
                failures.append("%s: FAST row numbered %s after frame %s" % (where, r[5], number))
            if mono is None or mono > fmono or fmono - mono > FAST_MAX_AGE_MS:
                failures.append("%s: FAST row outside its frame's 5 s" % where)
            if mono is not None and segment_start is not None and mono < segment_start:
                failures.append("%s: FAST row from before its segment's first frame (across a gap)" % where)
            key, value = r[6], _float(r[7])
            if key == "speed_kmh":
                fast_speed.append((mono, value, _asked(r[14]), line_no, clock))
            elif key in ("voltage_v", "current_a"):
                fast_power.setdefault((clock, mono), {})[key] = value
            else:
                failures.append("%s: FAST row with key %r" % (where, key))
            continue
        other_bytes += size
        committed = None
        if event == "START":
            start_mono = mono
        if event == "STOP":
            stopped = True
        if event == "RECOVER":
            clock += 1
            recovered = True
        if event in SEGMENT_EVENTS:
            new_segment = True
        elif event == "BEGIN":
            in_frame = _int(r[5])
            if last_frame_mono is not None and mono is not None and mono < last_frame_mono and not recovered:
                clock += 1
            recovered = False
            if last_frame_mono is not None and mono is not None and (mono < last_frame_mono or mono - last_frame_mono > SEGMENT_BREAK_MS):
                new_segment = True
            if mono is not None:
                clock_base.setdefault(clock, mono)
            if new_segment:
                segment_start, new_segment = mono, False
            last_frame_mono = mono
            if in_frame is not None:
                frame_mono[in_frame] = mono
        elif event == "COMMIT":
            number = _int(r[5])
            if number is not None and number == in_frame and number in frame_mono:
                committed = (number, frame_mono[number])
            in_frame = None
        elif event == "SENSOR" and r[6] == "speed_kmh":
            cmd, updated, kmh = _int(r[10]), _int(r[11]), _float(r[7])
            if cmd in SPEED_PUSH_COMMANDS and updated is not None and kmh is not None and (clock, updated) not in seen_push:
                seen_push.add((clock, updated))
                pushes.append((clock, updated, kmh))
    by_clock = {}
    for c, updated, kmh in sorted(pushes):
        by_clock.setdefault(c, []).append((updated, kmh))
    outside = 0
    for mono, kmh, asked, line_no, c in fast_speed:
        same = by_clock.get(c, [])
        if asked is None or mono is None or kmh is None:
            failures.append("line %d: FAST speed without its clocks" % line_no)
            continue
        after = next((p for p in same if p[0] >= mono), None)
        if after is None:
            failures.append("line %d: FAST speed with no push after it" % line_no)
            continue
        low, high = window(kmh, asked, mono, after[0] - PUSH_LAG_MS, after[0])
        bad = not (low <= after[1] <= high)
        before = [p for p in same if p[0] <= asked]
        if before and asked - before[-1][0] <= PUSH_FRESH_MS:
            low, high = window(before[-1][1], before[-1][0] - PUSH_LAG_MS, before[-1][0], asked, mono)
            bad = bad or not (low <= kmh <= high)
        if bad:
            outside += 1
            failures.append("line %d: FAST speed %.1f outside its bracketing pushes' window" % (line_no, kmh))
    unpaired = sum(1 for v in fast_power.values() if set(v) != {"voltage_v", "current_a"})
    if unpaired:
        failures.append("%d FAST power rows without their pair" % unpaired)
    growth = fast_bytes / other_bytes if other_bytes else 0.0
    if growth > max_growth:
        failures.append("journal grew %.1f%% with FAST rows (limit %.0f%%)" % (growth * 100, max_growth * 100))
    base = start_mono if start_mono is not None else (min(p[1] for p in pushes if p[0] == 0) if any(p[0] == 0 for p in pushes) else 0)
    per_minute = {}
    for mono, _, _, _, c in fast_speed:
        if mono is not None:
            # Minutes from START; after a RECOVER on a new clock, "r<n>:<minute>" from that clock's first frame.
            minute = max(0, (mono - (base if c == 0 else clock_base.get(c, mono))) // 60000)
            key = minute if c == 0 else "r%d:%d" % (c, minute)
            per_minute[key] = per_minute.get(key, 0) + 1
    push_max = max((k for _, _, k in pushes), default=None)
    fast_max = max((k for _, k, _, _, _ in fast_speed if k is not None), default=None)
    return {
        "ok": not failures,
        "failures": failures,
        "fast_speed_rows": len(fast_speed),
        "fast_power_pairs": len(fast_power) - unpaired,
        "speed_pushes": len(pushes),
        "outside_window": outside,
        "growth": round(growth, 4),
        "push_max_kmh": push_max,
        "fast_max_kmh": fast_max,
        "max_kmh": max([k for k in (push_max, fast_max) if k is not None], default=None),
        "fast_speed_per_minute": {str(k): v for k, v in sorted(per_minute.items(), key=lambda kv: (isinstance(kv[0], str), str(kv[0]).zfill(8)))},
        "stopped": stopped,
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("journal")
    parser.add_argument("--max-growth", type=float, default=0.15)
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args(argv)
    try:
        with open(args.journal, encoding="utf-8", newline="") as f:
            report = check(f.read(), args.max_growth)
    except (OSError, ValueError) as e:
        print("fast_recording_check: %s" % e, file=sys.stderr)
        return 2
    if args.json:
        print(json.dumps(report, indent=2))
    else:
        print("FAST speed rows %d, power pairs %d, speed pushes %d" % (report["fast_speed_rows"], report["fast_power_pairs"], report["speed_pushes"]))
        print("growth %.1f%%, Max %s km/h (pushes %s, FAST %s)" % (report["growth"] * 100, report["max_kmh"], report["push_max_kmh"], report["fast_max_kmh"]))
        print("FAST speeds per minute: %s" % " ".join("%s:%d" % kv for kv in report["fast_speed_per_minute"].items()))
        for failure in report["failures"][:50]:
            print("FAIL " + failure)
        print("PASS" if report["ok"] else "FAIL (%d)" % len(report["failures"]))
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
