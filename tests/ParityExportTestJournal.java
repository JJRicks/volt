package com.jjricks.volt;

import java.io.IOException;
import java.lang.reflect.Field;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.zip.CRC32;

/**
 * The iPhone parity kit's golden cases for the tries journal (ios/Parity/test-journal-v1.json; ios/README.md, "Parity
 * kit"): TestJournal run as it is, over an in-memory storage, so the iPhone's port writes the same file byte for byte
 * and reads what Android's reads.
 *
 * - "scripts": steps on one journal and its storage (commit, resolve, markReported, clearTries, failing writes or
 *   reads, reopening the stored text, or replacing it with a hand-made file: valid, damaged, version 1, an unknown
 *   format), and after each step what Java has: the outcome (ok, io for an IOException, arg for an
 *   IllegalArgumentException), clearTries' count, the stored text when it changed (its SHA-256 past 4 KiB) and how many
 *   writes reached it, healthy, dropped,
 *   canStart, the kept ids (and after a reopen every kept entry's line), the unresolved ids, owner-1's revisions, the tried memory, and a fixed set of
 *   latestTry and triedBefore questions.
 * - "outcomes": GuidedTest.Outcome.parse over journal tokens, valid and not.
 * - "append": TestJournal.append past MAX_OUTCOMES.
 *
 * An entry is given as its line's key=value fields (TestJournal.line's text for each), so an invalid one can be given
 * too. Synthetic data only: made-up profile ids, firmware and times.
 */
final class ParityExportTestJournal {
    private ParityExportTestJournal() {}

    private static final long WALL = 1700000000000L, DAY = 24L * 3600 * 1000;
    private static final String[][] LATEST = {{"owner-1", "turn_sound"}, {"owner-1", "start_speed"}, {"owner-1", "traction_control"},
            {"owner-1", "range_algorithm"}, {"other", "turn_sound"}};

    /** GuidedTestTest.Memory's twin: a storage in memory that can fail its reads or writes. */
    private static final class Memory implements TestJournal.Storage {
        String text; int writes; boolean failWrites, failReads;
        @Override public String read() throws IOException { if (failReads) throw new IOException("unreadable"); return text; }
        @Override public void writeAtomic(String t) throws IOException { if (failWrites) throw new IOException("disk full"); text = t; writes++; }
    }

    /** One script: its journal, its storage, and the JSON written so far. */
    private static final class Script {
        final ParityExport.Json out; final Memory m = new Memory(); TestJournal j;
        /** The stored text last written to the file, so an unchanged one is only marked as such. */
        private String lastText; private boolean first = true;
        Script(ParityExport.Json out, String name, String covers) {
            this.out = out;
            j = new TestJournal(m);
            out.open('{').key("name").str(name).key("covers").str(covers).key("steps").open('[');
        }
        void end() { out.close(']').close('}'); }

        void commit(TestJournal.Entry e) {
            step("commit").key("entry"); fields(out, e);
            run(() -> j.commit(e), -1);
        }
        void resolve(String id, String how, String note, long wall) {
            step("resolve").key("id").str(id).key("how").str(how).key("note"); if (note == null) out.nul(); else out.str(note);
            out.key("wall").num(wall);
            run(() -> j.resolve(id, how, note, wall), -1);
        }
        void markReported(List<String> revisions, long wall) {
            step("markReported").key("revisions").open('['); for (String r : revisions) out.str(r); out.close(']').key("wall").num(wall);
            run(() -> j.markReported(revisions, wall), -1);
        }
        void clearTries(String profile) {
            step("clearTries").key("profile").str(profile);
            int[] n = {-1};
            run(() -> n[0] = j.clearTries(profile), 0, n);
        }
        void failWrites(boolean on) { step("failWrites").key("on").bool(on); m.failWrites = on; expect("ok", -1); }
        void failReads(boolean on) { step("failReads").key("on").bool(on); m.failReads = on; expect("ok", -1); }
        /** The stored text replaced (a file another Volt wrote, or a damaged one); the journal is not reopened. */
        void store(String text) { step("store").key("text"); if (text == null) out.nul(); else out.str(text); m.text = text; expect("ok", -1); }
        /** A new journal over the same storage (the app started again). */
        void reopen() { step("reopen"); j = new TestJournal(m); expect("ok", -1, true); }

        private ParityExport.Json step(String op) { out.open('{').key("op").str(op); return out; }
        private interface Action { void run() throws IOException; }
        private void run(Action a, int unused) { run(a, unused, null); }
        private void run(Action a, int unused, int[] returned) {
            String outcome = "ok";
            try { a.run(); } catch (IOException e) { outcome = "io"; } catch (IllegalArgumentException e) { outcome = "arg"; }
            expect(outcome, returned == null || !outcome.equals("ok") ? -1 : returned[0]);
        }
        private void expect(String outcome, int returned) { expect(outcome, returned, false); }
        /** After a step: the stored text when it changed (else "textSame"), and each kept entry's line after a reopen. */
        private void expect(String outcome, int returned, boolean lines) {
            out.key("expect").open('{').key("outcome").str(outcome).key("returned").num(returned);
            boolean same = !first && (m.text == null ? lastText == null : m.text.equals(lastText));
            first = false; lastText = m.text;
            if (same) out.key("textSame").bool(true);
            else if (m.text != null && m.text.length() > 4096) out.key("textSha256").str(sha256(m.text));
            else { out.key("text"); if (m.text == null) out.nul(); else out.str(m.text); }
            out.key("writes").num(m.writes).key("healthy").bool(j.healthy()).key("dropped").num(j.dropped()).key("canStart").bool(j.canStart());
            if (lines) {
                out.key("lines").open('[');
                for (TestJournal.Entry e : entries(j)) out.str(TestJournal.line(e));
                out.close(']');
            }
            out.key("ids").open('['); for (String id : j.ids()) out.str(id); out.close(']');
            out.key("unresolved").open('['); for (TestJournal.Entry e : j.unresolved()) out.str(e.testId); out.close(']');
            out.key("revisions").open('['); for (String r : j.revisions("owner-1")) out.str(r); out.close(']');
            out.key("tried").open('['); for (String t : tried(j)) out.str(t); out.close(']');
            out.key("latest").open('[');
            for (String[] q : LATEST) { TestJournal.Entry e = j.latestTry(q[0], q[1]); if (e == null) out.nul(); else out.str(e.testId); }
            out.close(']');
            out.key("triedBefore").open('['); for (String[] q : LATEST) out.bool(j.triedBefore(q[0], q[1])); out.close(']');
            out.close('}').close('}');
        }
    }

    /** Every kept entry, in the journal's order (all() per profile would reorder across profiles). */
    private static List<TestJournal.Entry> entries(TestJournal j) {
        List<TestJournal.Entry> out = new ArrayList<>();
        for (String id : j.ids()) out.add(j.find(id));
        return out;
    }

    @SuppressWarnings("unchecked")
    private static List<String> tried(TestJournal j) {
        try {
            Field f = TestJournal.class.getDeclaredField("tried");
            f.setAccessible(true);
            return new ArrayList<>((Set<String>) f.get(j));
        } catch (ReflectiveOperationException e) { throw new IllegalStateException(e); }
    }

    /** An entry as its line's fields, each value exactly as TestJournal.line writes it (a tab or newline kept inside). */
    private static void fields(ParityExport.Json out, TestJournal.Entry e) {
        String[] keys = {"id", "profile", "feature", "variant", "pid_prefix", "pid_source", "meter", "registry", "baseline", "target", "related",
                "phase", "effect", "restoration", "resolution", "outcomes", "elapsed", "created", "updated", "resolved", "kind", "layer", "reported"};
        String[] values = {e.testId, e.profileId, e.feature, e.variantId, e.pidPrefix, e.pidSource, e.meterFw, Integer.toString(e.registryVersion),
                Integer.toString(e.baseline), Integer.toString(e.target), Integer.toString(e.related), e.phase, e.effect, e.restoration, e.resolution,
                String.join(",", e.outcomes), join(e.elapsedMs), Long.toString(e.createdWall), Long.toString(e.updatedWall), e.resolved ? "1" : "0",
                e.kind, e.layer, e.reported ? "1" : "0"};
        out.open('{');
        for (int i = 0; i < keys.length; i++) out.key(keys[i]).str(values[i]);
        out.close('}');
    }

    static TestJournal.Entry entry(String id, boolean resolved, long wall) {
        TestJournal.Entry e = new TestJournal.Entry();
        e.testId = id; e.profileId = "owner-1"; e.feature = "display_units"; e.variantId = "display_units.ut5"; e.pidPrefix = "2538"; e.pidSource = "serial";
        e.meterFw = "2.0.3.1"; e.registryVersion = 19; e.baseline = 1; e.target = 0; e.phase = resolved ? "DONE" : "OUTSTANDING"; e.effect = "observed";
        e.restoration = resolved ? "confirmed" : "outstanding"; e.outcomes = new ArrayList<>(Arrays.asList("setting_confirmed", "rejected_3"));
        e.elapsedMs = new ArrayList<>(Arrays.asList(400L, 900L)); e.createdWall = wall; e.updatedWall = wall; e.resolved = resolved; return e;
    }
    static TestJournal.Entry tryEntry(String id, String kind, String feature, String variant, boolean resolved, long wall) {
        TestJournal.Entry e = entry(id, resolved, wall); e.kind = kind; e.feature = feature; e.variantId = variant; e.layer = "oem_group";
        e.pidPrefix = "2213"; e.pidSource = "advertised"; e.restoration = resolved ? "declined" : "outstanding"; e.resolution = resolved ? "kept" : ""; return e;
    }
    /** A long stored text's SHA-256 (lower-case hex of its UTF-8): the file is kept small, the comparison exact. */
    private static String sha256(String text) {
        try {
            byte[] h = java.security.MessageDigest.getInstance("SHA-256").digest(text.getBytes(StandardCharsets.UTF_8));
            StringBuilder b = new StringBuilder(); for (byte x : h) b.append(String.format(Locale.ROOT, "%02x", x & 255)); return b.toString();
        } catch (java.security.NoSuchAlgorithmException e) { throw new IllegalStateException(e); }
    }
    static String id(int n) { return String.format(Locale.ROOT, "%016x", n + 1); }
    private static String crc(String text) { CRC32 c = new CRC32(); c.update(text.getBytes(StandardCharsets.UTF_8)); return String.format(Locale.ROOT, "%08x", c.getValue()); }

    static String build() throws Exception {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportTestJournal.java")
                .key("covers").str("TestJournal's file (version 2, CRC32 lines, tried lines), its tolerant load (damaged, duplicate, "
                        + "out-of-range, version 1, unknown format, unreadable), commit, resolve, markReported and its revisions, "
                        + "clearTries, pruning and bounds, latestTry and triedBefore; GuidedTest.Outcome.parse; TestJournal.append");
        out.key("scripts").open('[');
        roundTrip(out); atomic(out); corrupt(out); unreadable(out); bounds(out); prune(out); forbidden(out); versionOne(out);
        kinds(out); retention(out); retentionFull(out); triedBefore(out); triedFiles(out);
        out.close(']');
        out.key("outcomes").open('[');
        for (String t : new String[] {"read_supported", "rejected_3", "rejected_0", "rejected_255", "rejected_256", "rejected_03", "rejected",
                "readback_unchanged_12", "readback_different_200", "setting_confirmed", "effect_observed", "restoration_confirmed", "interrupted",
                "not_sent", "acknowledged_unconfirmed", "ack_unconfirmed", "setting_confirmed_1", "READ_SUPPORTED", "", "deadbeef", "rejected_-1",
                "rejected_1000", "rejected_x"}) {
            out.open('{').key("token").str(t).key("valid").bool(GuidedTest.Outcome.parse(t) != null).close('}');
        }
        out.close(']');
        TestJournal.Entry a = entry(id(1), false, WALL);
        a.outcomes.clear(); a.elapsedMs.clear();
        out.key("append").open('[');
        for (int i = 0; i < 20; i++) {
            TestJournal.append(a, i % 2 == 0 ? "setting_confirmed" : "rejected_" + i, 100L * i);
            out.open('{').key("outcomes").str(String.join(",", a.outcomes)).key("elapsed").str(join(a.elapsedMs)).close('}');
        }
        out.close(']');
        out.close('}');
        return out.toString();
    }
    private static String join(List<Long> list) { StringBuilder b = new StringBuilder(); for (Long l : list) b.append(b.length() == 0 ? "" : ",").append(l); return b.toString(); }

    // TestJournalTest's cases, step by step.

    private static void roundTrip(ParityExport.Json out) {
        Script s = new Script(out, "round trip", "commit, reopen, update in place, resolve (declined), an unknown resolution");
        s.commit(entry(id(1), false, WALL)); s.commit(entry(id(2), true, WALL + 1)); s.reopen();
        TestJournal.Entry e = s.j.find(id(1)); e.phase = "CONFLICT"; s.commit(e);
        s.resolve(id(1), TestJournal.DECLINED, "kept", WALL + 5);
        s.resolve(id(2), "restored", null, WALL);
        s.resolve(id(7), TestJournal.CONFIRMED, null, WALL);
        s.end();
    }

    private static void atomic(ParityExport.Json out) {
        Script s = new Script(out, "atomic", "a failed write changes nothing; an invalid entry is refused unwritten");
        s.commit(entry(id(1), false, WALL)); s.failWrites(true); s.commit(entry(id(2), false, WALL));
        TestJournal.Entry e = s.j.find(id(1)); e.phase = "CONFLICT"; s.commit(e);
        s.failWrites(false);
        TestJournal.Entry bad = entry(id(3), false, WALL); bad.feature = "maximum_speed"; bad.variantId = "maximum_speed.ut5"; s.commit(bad);
        s.end();
    }

    private static void corrupt(ParityExport.Json out) {
        Memory m = new Memory(); TestJournal j = new TestJournal(m);
        try { j.commit(entry(id(1), false, WALL)); j.commit(entry(id(2), false, WALL)); } catch (IOException e) { throw new IllegalStateException(e); }
        String[] lines = m.text.split("\n");
        String flipped = lines[1].replace("baseline=1", "baseline=0"), truncated = lines[2].substring(0, lines[2].length() / 2);
        Script s = new Script(out, "corrupt", "damaged, garbage, truncated and duplicate lines dropped; an unknown format read-only; out of range; empty");
        s.store(lines[0] + "\n" + flipped + "\n" + lines[2] + "\n" + "garbage line\n" + truncated); s.reopen();
        s.store(lines[0] + "\n" + lines[1] + "\n" + lines[1] + "\n"); s.reopen();
        s.store("volt-compat-tests v9\n" + lines[1] + "\n"); s.reopen(); s.commit(entry(id(5), false, WALL));
        TestJournal.Entry e = entry(id(4), false, WALL); e.baseline = 300;
        s.store(TestJournal.HEADER + "\n" + TestJournal.line(e) + "\n"); s.reopen();
        s.store(""); s.reopen();
        s.store(TestJournal.HEADER + "\r\n" + lines[1] + "\n"); s.reopen();
        s.store(TestJournal.HEADER + "\n\n" + lines[1] + "\n\n" + lines[2]); s.reopen();
        s.store(TestJournal.HEADER); s.reopen();
        s.end();
    }

    private static void unreadable(ParityExport.Json out) {
        Script s = new Script(out, "unreadable", "a journal that can't be read refuses every commit and starts nothing");
        s.commit(entry(id(1), false, WALL)); s.failReads(true); s.reopen(); s.commit(entry(id(2), false, WALL)); s.clearTries("owner-1");
        s.markReported(Arrays.asList(id(1)), WALL); s.failReads(false); s.reopen();
        s.end();
    }

    private static void bounds(ParityExport.Json out) {
        Script s = new Script(out, "bounds", "twenty unresolved: no new test, never evicted; the oldest resolved makes room");
        for (int i = 0; i < TestJournal.MAX_ENTRIES; i++) s.commit(entry(id(i), false, WALL + i));
        s.commit(entry(id(99), false, WALL + 99));
        TestJournal.Entry e = s.j.find(id(5)); e.phase = "CONFLICT"; s.commit(e);
        s.resolve(id(0), TestJournal.CONFIRMED, "restored", WALL + 100); s.resolve(id(1), TestJournal.CONFIRMED, "restored", WALL + 101);
        s.commit(entry(id(50), false, WALL + 200));
        s.end();
    }

    private static void prune(ParityExport.Json out) {
        Script s = new Script(out, "prune", "resolved entries older than 30 days go; unresolved stay");
        s.commit(entry(id(1), true, WALL)); s.commit(entry(id(2), false, WALL)); s.commit(entry(id(3), true, WALL + 20 * DAY));
        s.commit(entry(id(4), false, WALL + 31 * DAY));
        s.end();
    }

    private static void forbidden(ParityExport.Json out) {
        Script s = new Script(out, "forbidden", "every field typed and bounded: identities, names, packets and free text refused");
        String serial = "Q2443ZZ9US7777777", mac = "C0:FF:EE:12:34:56", identity = "A1B2C3D4E5F6", name = "Alice's scooter";
        String[][] attempts = {{"meterFw", serial}, {"meterFw", mac}, {"variantId", mac}, {"profileId", name}, {"resolution", identity}, {"pidPrefix", "24431"},
                {"pidSource", "mac"}, {"testId", identity}, {"effect", "seen it"}, {"feature", "pin"}, {"variantId", "turn_sound.oem"}, {"profileId", "owner\tx=1"},
                {"resolution", "kept\nentry"}, {"phase", "LATER"}, {"restoration", "maybe"}, {"layer", "Q2213ZZ9US"}, {"kind", "guess"}, {"profileId", ""},
                {"profileId", "p-" + String.join("", java.util.Collections.nCopies(63, "x"))}, {"meterFw", "1234567890abcdefg"}, {"resolution", String.join("", java.util.Collections.nCopies(33, "a"))}};
        for (String[] a : attempts) {
            TestJournal.Entry e = entry(id(7), false, WALL);
            switch (a[0]) {
                case "meterFw": e.meterFw = a[1]; break; case "variantId": e.variantId = a[1]; break; case "profileId": e.profileId = a[1]; break;
                case "resolution": e.resolution = a[1]; break; case "pidPrefix": e.pidPrefix = a[1]; break; case "pidSource": e.pidSource = a[1]; break;
                case "testId": e.testId = a[1]; break; case "effect": e.effect = a[1]; break; case "phase": e.phase = a[1]; break;
                case "restoration": e.restoration = a[1]; break; case "layer": e.layer = a[1]; break; case "kind": e.kind = a[1]; break;
                default: e.feature = a[1]; e.variantId = a[1] + ".x";
            }
            s.commit(e);
        }
        int[][] numbers = {{-1, 0}, {256, 0}, {0, 256}, {0, -1}};
        for (int[] n : numbers) { TestJournal.Entry e = entry(id(7), false, WALL); e.baseline = n[0]; e.target = n[1]; s.commit(e); }
        TestJournal.Entry related = entry(id(7), false, WALL); related.related = -2; s.commit(related);
        TestJournal.Entry registry = entry(id(7), false, WALL); registry.registryVersion = 10000; s.commit(registry);
        TestJournal.Entry outcome = entry(id(8), false, WALL); outcome.outcomes = new ArrayList<>(Arrays.asList("deadbeef")); outcome.elapsedMs = new ArrayList<>(Arrays.asList(1L)); s.commit(outcome);
        TestJournal.Entry mismatch = entry(id(8), false, WALL); mismatch.elapsedMs = new ArrayList<>(Arrays.asList(1L)); s.commit(mismatch);
        TestJournal.Entry slow = entry(id(8), false, WALL); slow.elapsedMs = new ArrayList<>(Arrays.asList(1L, 24L * 3600 * 1000 + 1)); s.commit(slow);
        TestJournal.Entry backwards = entry(id(8), false, WALL); backwards.updatedWall = WALL - 1; s.commit(backwards);
        TestJournal.Entry related255 = entry(id(9), false, WALL); related255.related = 255; related255.layer = "ut5_max"; related255.meterFw = ""; related255.pidPrefix = "";
        related255.pidSource = "none"; related255.outcomes.clear(); related255.elapsedMs.clear(); s.commit(related255);
        s.end();
    }

    private static void versionOne(ParityExport.Json out) {
        String body = TestJournal.line(entry(id(1), false, WALL));
        String v1 = body.substring(0, body.indexOf("\tkind="));
        v1 = v1 + "\tcrc=" + crc(v1);
        Script s = new Script(out, "version 1", "a version 1 file loads as guided tests; the next commit writes version 2; a v1 line under v2 is dropped");
        s.store(TestJournal.HEADER_V1 + "\n" + v1 + "\n"); s.reopen(); s.commit(entry(id(2), true, WALL)); s.reopen();
        s.store(TestJournal.HEADER + "\n" + v1 + "\n"); s.reopen();
        s.end();
    }

    private static void kinds(ParityExport.Json out) {
        Script s = new Script(out, "kinds", "Experimental tries of Experimental keys, Help verify of the guided-test table, layers");
        s.commit(tryEntry(id(1), TestJournal.EXPERIMENTAL, "start_speed", "start_speed.0_5.lab", true, WALL));
        s.commit(tryEntry(id(2), TestJournal.VERIFY, "range_algorithm", "range_algorithm.oem_personal", true, WALL + 1));
        s.commit(tryEntry(id(3), TestJournal.EXPERIMENTAL, "speed_limit", "speed_limit.ut5", false, WALL + 2));
        s.reopen();
        String[][] invalid = {{TestJournal.TEST, "start_speed", "start_speed.0_5.lab"}, {TestJournal.VERIFY, "start_speed", "start_speed.0_5.lab"},
                {TestJournal.EXPERIMENTAL, "display_units", "display_units.oem"}, {TestJournal.EXPERIMENTAL, "maximum_speed", "maximum_speed.ut5"},
                {TestJournal.EXPERIMENTAL, "charge_limit", "charge_limit.oem"}, {TestJournal.EXPERIMENTAL, "pin", "pin.oem"},
                {TestJournal.EXPERIMENTAL, "lock", "lock.shared"}, {"guess", "turn_sound", "turn_sound.oem"}};
        for (String[] bad : invalid) s.commit(tryEntry(id(9), bad[0], bad[1], bad[2], true, WALL));
        for (String key : new String[] {"cruise_control", "traction_control", "hill_start_assist", "parking_assist", "turn_sound", "headlight",
                "auto_sensor", "display_units", "range_algorithm", "tail_light", "speed_limit", "energy_recovery", "start_speed"}) {
            s.commit(tryEntry(id(20), TestJournal.EXPERIMENTAL, key, key + ".x", true, WALL + 3));
            s.commit(tryEntry(id(21), TestJournal.VERIFY, key, key + ".x", true, WALL + 3));
        }
        TestJournal.Entry layer = tryEntry(id(8), TestJournal.EXPERIMENTAL, "turn_sound", "turn_sound.oem.lab", true, WALL); layer.layer = "Q2213ZZ9US"; s.commit(layer);
        for (String l : new String[] {"ut5_max", "oem_group", "shared", "unsupported_product", "unsupported_transport", "UT5_MAX", "ut5max"}) {
            TestJournal.Entry e = tryEntry(id(8), TestJournal.EXPERIMENTAL, "turn_sound", "turn_sound.oem.lab", true, WALL); e.layer = l; s.commit(e);
        }
        s.end();
    }

    private static void retention(ParityExport.Json out) {
        Script s = new Script(out, "retention", "reported as a sent report saw it (revisions), new evidence unreported, 30 days, clear");
        s.commit(tryEntry(id(1), TestJournal.EXPERIMENTAL, "turn_sound", "turn_sound.oem.lab", true, WALL));
        s.commit(tryEntry(id(2), TestJournal.EXPERIMENTAL, "traction_control", "traction_control.oem.lab", true, WALL));
        s.commit(tryEntry(id(3), TestJournal.EXPERIMENTAL, "start_speed", "start_speed.0_5.lab", false, WALL));
        s.commit(entry(id(4), true, WALL));
        s.markReported(Arrays.asList(TestJournal.revision(s.j.find(id(2)))), WALL + 1);
        s.reopen();
        String old = TestJournal.revision(s.j.find(id(1)));
        TestJournal.Entry moved = s.j.find(id(1)); TestJournal.append(moved, "restoration_confirmed", 700); s.commit(moved);
        s.markReported(Arrays.asList(id(1), old), WALL + 1);
        TestJournal.Entry same = s.j.find(id(2)); same.updatedWall = WALL + 2; s.commit(same);
        TestJournal.Entry later = s.j.find(id(2)); TestJournal.append(later, "restoration_confirmed", 5000); later.resolution = "restored"; later.restoration = "confirmed"; s.commit(later);
        TestJournal.Entry claimed = s.j.find(id(1)); claimed.reported = true; s.commit(claimed);
        s.markReported(Arrays.asList(TestJournal.revision(s.j.find(id(2)))), WALL + 3);
        s.markReported(Arrays.asList(TestJournal.revision(s.j.find(id(2)))), WALL + 3);
        s.commit(entry(id(5), false, WALL + 31 * DAY));
        s.clearTries("owner-1"); s.clearTries("owner-1"); s.clearTries("other");
        s.end();
    }

    private static void retentionFull(ParityExport.Json out) {
        Script s = new Script(out, "retention at the limit", "over the limit, a reported try goes first, then the oldest unreported one");
        for (int i = 0; i < TestJournal.MAX_ENTRIES; i++) s.commit(tryEntry(id(10 + i), TestJournal.EXPERIMENTAL, "turn_sound", "turn_sound.oem.lab", true, WALL + i));
        s.markReported(Arrays.asList(TestJournal.revision(s.j.find(id(15)))), WALL + 100);
        s.commit(tryEntry(id(60), TestJournal.EXPERIMENTAL, "turn_sound", "turn_sound.oem.lab", true, WALL + 200));
        s.commit(tryEntry(id(61), TestJournal.EXPERIMENTAL, "turn_sound", "turn_sound.oem.lab", true, WALL + 300));
        s.end();
    }

    private static void triedBefore(ParityExport.Json out) {
        Script s = new Script(out, "tried before", "pruned tries remembered by their two names, on disk; room-making prunes too; clear forgets");
        s.commit(tryEntry(id(1), TestJournal.EXPERIMENTAL, "turn_sound", "turn_sound.oem.lab", true, WALL));
        s.commit(tryEntry(id(2), TestJournal.VERIFY, "range_algorithm", "range_algorithm.oem_personal", true, WALL));
        s.markReported(Arrays.asList(TestJournal.revision(s.j.find(id(1))), TestJournal.revision(s.j.find(id(2)))), WALL + 1);
        s.commit(entry(id(3), false, WALL + 31 * DAY));
        s.reopen();
        s.clearTries("owner-1"); s.reopen();
        Script r = s;
        r.commit(tryEntry(id(10), TestJournal.EXPERIMENTAL, "traction_control", "traction_control.oem.lab", true, WALL + 32 * DAY));
        for (int i = 1; i <= TestJournal.MAX_ENTRIES; i++) r.commit(tryEntry(id(10 + i), TestJournal.EXPERIMENTAL, "turn_sound", "turn_sound.oem.lab", true, WALL + 32 * DAY + i));
        r.reopen();
        s.end();
    }

    private static void triedFiles(ParityExport.Json out) {
        Script s = new Script(out, "tried lines", "a damaged, unknown or out-of-bounds tried line dropped alone; at most MAX_TRIED read; v1 has none");
        String a = "tried\tprofile=owner-1\tfeature=turn_sound", b = "tried\tprofile=owner-1\tfeature=range_algorithm";
        s.store(TestJournal.HEADER + "\n" + a + "\tcrc=" + crc(a) + "\n" + b + "\tcrc=0" + crc(b) + "\n"); s.reopen();
        String unknown = "tried\tprofile=owner-1\tfeature=not_a_control";
        s.store(TestJournal.HEADER + "\n" + unknown + "\tcrc=" + crc(unknown) + "\n"); s.reopen();
        String badProfile = "tried\tprofile=owner 1\tfeature=turn_sound", extra = "tried\tprofile=owner-1\tfeature=turn_sound\tmore=1";
        s.store(TestJournal.HEADER + "\n" + badProfile + "\tcrc=" + crc(badProfile) + "\n" + extra + "\tcrc=" + crc(extra) + "\n"); s.reopen();
        StringBuilder many = new StringBuilder(TestJournal.HEADER).append('\n');
        for (int i = 0; i < TestJournal.MAX_TRIED + 5; i++) { String t = "tried\tprofile=p" + i + "\tfeature=turn_sound"; many.append(t).append("\tcrc=").append(crc(t)).append('\n'); }
        s.store(many.toString()); s.reopen();
        s.commit(tryEntry(id(1), TestJournal.EXPERIMENTAL, "turn_sound", "turn_sound.oem.lab", true, WALL));
        s.store(TestJournal.HEADER_V1 + "\n" + a + "\tcrc=" + crc(a) + "\n"); s.reopen();
        s.end();
    }
}
