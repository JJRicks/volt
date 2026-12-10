#!/usr/bin/env python3
"""tools/fast_recording_check.py on synthetic journals: a good ride passes, and each way a FAST row can be wrong fails."""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))
import fast_recording_check as frc  # noqa: E402

HEADER = ",".join(frc.HEADER)
BASE_WALL, BASE_MONO = 1791806400000, 3600000


def row(event, mono, frame="", key="", numeric="", unit="", cmd="", updated="", details=""):
    wall = BASE_WALL + (mono - BASE_MONO)
    return "1,%s,2026-10-12T12:00:00.000Z,%d,%d,%s,%s,%s,,%s,%s,%s,,,%s" % (event, wall, mono, frame, key, numeric, unit, cmd, updated, details)


def speed_at(ms):
    """A launch to 40 km/h at 10 km/h/s, then cruising."""
    s = (ms - BASE_MONO) / 1000.0
    return round(min(40.0, max(0.0, (s - 1) * 10)), 1)


def ride(seconds=60, filler=93, fast=True, mutate=None):
    """A synthetic journal: a frame a second (a push each, filler readings), three FAST speeds and power pairs after each."""
    lines = [HEADER, row("START", BASE_MONO, details="time_zone=UTC")]
    for k in range(1, seconds + 1):
        mono = BASE_MONO + k * 1000
        push = mono - 100  # the push landed 100 ms before the tick
        lines.append(row("BEGIN", mono, k, numeric=str(filler + 1)))
        lines.append(row("SENSOR", mono, k, "speed_kmh", "%.1f" % speed_at(push - 100), "km/h", 146, push))
        for i in range(filler):
            lines.append(row("SENSOR", mono, k, "reading_%d" % i, "1", "", 0x90, mono - 200))
        lines.append(row("COMMIT", mono, k))
        if fast and k > 1:
            for j, land in enumerate((mono - 900, mono - 600, mono - 300)):
                if land >= push:  # the writer drains only samples a push confirmed before the tick
                    continue
                lines.append(row("FAST", land, k, "speed_kmh", "%.1f" % speed_at(land - 40), "km/h", 113, land, "asked=%d" % (land - 200)))
                lines.append(row("FAST", land + 10, k, "voltage_v", "50.1", "V", 114, land + 10, "asked=%d" % (land - 190)))
                lines.append(row("FAST", land + 10, k, "current_a", "12.0", "A", 114, land + 10, "asked=%d" % (land - 190)))
    end = BASE_MONO + (seconds + 1) * 1000
    lines.append(row("STOP", end, details="reason=Stopped"))
    if mutate:
        mutate(lines)
    return "\n".join(lines) + "\n"


def insert_after(lines, predicate, new_row):
    for i, line in enumerate(lines):
        if predicate(line):
            lines.insert(i + 1, new_row)
            return
    raise AssertionError("no line matched")


class FastRecordingCheckTest(unittest.TestCase):
    def test_good_ride_passes(self):
        report = frc.check(ride(seconds=90))
        self.assertTrue(report["ok"], report["failures"][:5])
        self.assertGreater(report["fast_speed_rows"], 100)
        self.assertEqual(report["fast_power_pairs"], report["fast_speed_rows"])
        self.assertLessEqual(report["growth"], 0.15)
        self.assertEqual(report["max_kmh"], 40.0)
        self.assertEqual(set(report["fast_speed_per_minute"]), {"0", "1"})

    def test_ride_without_fast_rows_passes(self):
        report = frc.check(ride(fast=False))
        self.assertTrue(report["ok"])
        self.assertEqual(report["fast_speed_rows"], 0)
        self.assertEqual(report["growth"], 0)

    def test_speed_outside_the_window_fails(self):
        def wrong(lines):
            for i, line in enumerate(lines):
                if ",FAST," in line and ",speed_kmh,40.0," in line:
                    lines[i] = line.replace(",speed_kmh,40.0,", ",speed_kmh,14.4,")  # a band (25.6) off
                    return
            raise AssertionError("no 40 km/h FAST row")
        report = frc.check(ride(mutate=wrong))
        self.assertFalse(report["ok"])
        self.assertEqual(report["outside_window"], 1)

    def test_fast_after_stop_fails(self):
        def after(lines):
            stop_mono = BASE_MONO + 61000
            lines.append(row("FAST", stop_mono - 500, 60, "speed_kmh", "40.0", "km/h", 113, stop_mono - 500, "asked=%d" % (stop_mono - 700)))
        report = frc.check(ride(mutate=after))
        self.assertIn("FAST row after STOP", " ".join(report["failures"]))

    def test_fast_across_a_gap_fails(self):
        def gap(lines):
            # A GAP before frame 30: frame 30 starts a new segment; a FAST row after it from before that frame crosses the gap.
            mono30 = BASE_MONO + 30000
            insert_after(lines, lambda l: l.split(",")[1] == "COMMIT" and l.split(",")[5] == "29", row("GAP", mono30 - 500, details="Bluetooth disconnected"))
            insert_after(lines, lambda l: ",COMMIT," in l and l.split(",")[5] == "30", row("FAST", mono30 - 700, 30, "speed_kmh", "40.0", "km/h", 113, mono30 - 700, "asked=%d" % (mono30 - 900)))
        report = frc.check(ride(mutate=gap))
        self.assertIn("across a gap", " ".join(report["failures"]))

    def test_fast_not_after_a_commit_fails(self):
        def inside(lines):
            insert_after(lines, lambda l: ",BEGIN," in l and l.split(",")[5] == "20", row("FAST", BASE_MONO + 19500, 19, "speed_kmh", "40.0", "km/h", 113, BASE_MONO + 19500, "asked=%d" % (BASE_MONO + 19300)))
        report = frc.check(ride(mutate=inside))
        self.assertIn("not right after a COMMIT", " ".join(report["failures"]))

    def test_fast_newer_than_its_frame_or_too_old_fails(self):
        def newer(lines):
            insert_after(lines, lambda l: ",COMMIT," in l and l.split(",")[5] == "20", row("FAST", BASE_MONO + 20500, 20, "speed_kmh", "40.0", "km/h", 113, BASE_MONO + 20500, "asked=%d" % (BASE_MONO + 20300)))
        self.assertIn("outside its frame's 5 s", " ".join(frc.check(ride(mutate=newer))["failures"]))

        def older(lines):
            insert_after(lines, lambda l: ",COMMIT," in l and l.split(",")[5] == "20", row("FAST", BASE_MONO + 14000, 20, "speed_kmh", "40.0", "km/h", 113, BASE_MONO + 14000, "asked=%d" % (BASE_MONO + 13800)))
        self.assertIn("outside its frame's 5 s", " ".join(frc.check(ride(mutate=older))["failures"]))

    def test_unpaired_power_fails(self):
        def unpaired(lines):
            for i, line in enumerate(lines):
                if ",FAST," in line and ",current_a," in line:
                    del lines[i]
                    return
        self.assertIn("without their pair", " ".join(frc.check(ride(mutate=unpaired))["failures"]))

    def test_growth_over_the_limit_fails(self):
        report = frc.check(ride(filler=2))
        self.assertGreater(report["growth"], 0.15)
        self.assertIn("journal grew", " ".join(report["failures"]))

    def test_pushes_matched_within_their_clock_after_a_reboot(self):
        # #1057 round 1, F07: a phone reboot mid-ride (RECOVER), and the new clock happens to start inside the old one's
        # range. Before the reboot the rider cruises at 40; after it, the rider waits at 0. A FAST row on the new clock
        # must be judged against that clock's pushes, never against an older push with the same clock values.
        lines = [HEADER, row("START", BASE_MONO, details="time_zone=UTC")]

        def frame(k, mono, kmh, fast_kmh):
            push = mono - 100
            lines.append(row("BEGIN", mono, k, numeric="94"))
            lines.append(row("SENSOR", mono, k, "speed_kmh", "%.1f" % kmh, "km/h", 146, push))
            for i in range(93):
                lines.append(row("SENSOR", mono, k, "reading_%d" % i, "1", "", 0x90, mono - 200))
            lines.append(row("COMMIT", mono, k))
            if fast_kmh is not None:
                land = mono - 600
                lines.append(row("FAST", land, k, "speed_kmh", "%.1f" % fast_kmh, "km/h", 113, land, "asked=%d" % (land - 200)))
                lines.append(row("FAST", land + 10, k, "voltage_v", "50.1", "V", 114, land + 10, "asked=%d" % (land - 190)))
                lines.append(row("FAST", land + 10, k, "current_a", "12.0", "A", 114, land + 10, "asked=%d" % (land - 190)))
        for k in range(1, 31):
            frame(k, BASE_MONO + k * 1000, 40.0, 40.0 if k > 1 else None)
        lines.append(row("RECOVER", BASE_MONO + 30000, details="Recorder process restarted"))
        reboot = BASE_MONO + 10_250  # the new clock repeats the old one's values, 250 ms off the old frames
        for k in range(31, 61):
            frame(k, reboot + (k - 30) * 1000, 0.0, 0.0 if k > 31 else None)
        lines.append(row("STOP", reboot + 31000, details="reason=Stopped"))
        report = frc.check("\n".join(lines) + "\n")
        self.assertTrue(report["ok"], report["failures"][:5])
        self.assertEqual(report["outside_window"], 0)
        self.assertEqual(report["fast_speed_rows"], 29 + 29)
        self.assertEqual(report["fast_power_pairs"], 29 + 29)
        self.assertIn("r1:0", report["fast_speed_per_minute"])

    def test_not_a_journal(self):
        with self.assertRaises(ValueError):
            frc.check("a,b,c\n1,2,3\n")


if __name__ == "__main__":
    unittest.main()
