package com.jjricks.volt;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;

/**
 * The backup container's golden cases (ios/README.md, "Parity kit"): ios/Parity/backup-v1.json, replayed by
 * ios/VoltKit/Tests/VoltKitTests/BackupParityTests.swift.
 *
 * Synthetic files of every kind BackupArchive.stage accepts, written by Android's own writers (BackupArchive.write,
 * AppDataArchive.write, RideArchive.write over BackupTestStore.rich), refused copies, and what Java's staging says about
 * each. An encrypted file draws a random salt and the writers stamp the time, so the files are pinned: when the golden
 * file already holds a file of that name, its bytes are reused and only Java's staging of them is computed again (a
 * --check run then still proves that Java reads the committed bytes this way). Delete a file's entry to make it afresh.
 *
 * Also: the record key for passwords of each shape and the sealed records over a fixed header (deterministic, so they
 * are computed every run), the preference encoding of typed maps byte for byte, and its refusals.
 */
final class ParityExportBackup {
    private ParityExportBackup() { }
    static final String PASSWORD = new String(BackupTestStore.PASSWORD);

    static String build(Path repo) throws Exception {
        Map<String, String> pinned = pinned(repo.resolve("ios/Parity/backup-v1.json"));
        File root = Files.createTempDirectory("volt-parity-backup").toFile();
        try {
            ParityExport.Json out = new ParityExport.Json();
            out.open('{');
            out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportBackup.java")
                    .key("covers").str("AppDataArchive's container, key and preference encoding; BackupArchive.sniff and stage of every kind; RideArchive; refusals");
            out.key("password").str(PASSWORD);
            passwords(out);
            preferences(out, root);
            files(out, root, pinned);
            crafted(out, root);
            out.close('}');
            return out.toString();
        } finally { BackupTestStore.delete(root); }
    }

    // ---------------------------------------------------------------- the key and the records

    static byte[] fixedHeader() {
        byte[] header = Arrays.copyOf(AppDataArchive.MAGIC, AppDataArchive.MAGIC.length + 24);
        for (int i = 0; i < 24; i++) header[AppDataArchive.MAGIC.length + i] = (byte) (0x11 * (i + 1));
        return header;
    }
    static byte[] pattern(int length) {
        byte[] plain = new byte[length];
        for (int i = 0; i < length; i++) plain[i] = (byte) (i * 31 + (i >> 8));
        return plain;
    }

    private static void passwords(ParityExport.Json out) throws Exception {
        StringBuilder longer = new StringBuilder();
        while (longer.length() < 1024) longer.append("long password é🛴 ");
        // Exactly 1,024 UTF-16 units, never ending inside a surrogate pair (Swift text cannot hold half of one).
        String limit = Character.isHighSurrogate(longer.charAt(1022)) ? longer.substring(0, 1022) + "ab" : longer.substring(0, 1023) + "a";
        String[] passwords = {PASSWORD, "pässwörd Ñandú café", "café pässwörd", "🛴 scooter key 🔑", "🛴🛴🛴🛴",
                limit, "Grüße aus Zürich – ключ – 鍵", "1234567", limit + "x", ""};
        byte[] header = fixedHeader();
        out.key("header").str(hex(header));
        out.key("passwords").open('[');
        for (String password : passwords) {
            out.open('{').key("password").str(password);
            try {
                AppDataArchive.requirePassword(password.toCharArray());
                out.key("accepted").bool(true).key("key").str(hex(AppDataArchive.key(password.toCharArray(), header).getEncoded()));
                // The sealed records of a plain stream over the fixed header: the whole framing, byte for byte.
                for (int length : new int[] {0, 5, 65536, 65537 + 300}) {
                    if (length != 65537 + 300 && !password.equals(PASSWORD)) continue;
                    ByteArrayOutputStream sealed = new ByteArrayOutputStream();
                    sealed.write(header);
                    AppDataArchive.RecordOutput records = new AppDataArchive.RecordOutput(sealed, header, AppDataArchive.key(password.toCharArray(), header));
                    records.write(pattern(length), 0, length);
                    records.finish();
                    out.key("records" + length).str(sha256(sealed.toByteArray()) + " " + sealed.size());
                }
            } catch (IOException refused) { out.key("accepted").bool(false).key("refusal").str(refusal(refused)); }
            out.close('}');
        }
        out.close(']');
    }

    // ---------------------------------------------------------------- preferences

    private static void preferences(ParityExport.Json out, File root) throws Exception {
        List<Map<String, Map<String, Object>>> maps = new ArrayList<>();
        maps.add(BackupTestStore.rich(new File(root, "prefs-rich")).preferences());
        Map<String, Map<String, Object>> edge = BackupTestStore.empty();
        Map<String, Object> app = edge.get("app_settings");
        app.put("z_last", "end"); app.put("a_first", ""); app.put("￿_bmp", "high"); app.put("🛴_astral", "scooter");
        app.put("int_min", Integer.MIN_VALUE); app.put("int_max", Integer.MAX_VALUE); app.put("long_min", Long.MIN_VALUE); app.put("long_max", Long.MAX_VALUE);
        app.put("float_nan", Float.NaN); app.put("float_neg_zero", -0f); app.put("float_inf", Float.NEGATIVE_INFINITY); app.put("float_small", Float.MIN_VALUE);
        app.put("set_empty", new LinkedHashSet<String>()); app.put("set_order", new LinkedHashSet<>(Arrays.asList("zeta", "alpha", "", "é", "🛴")));
        app.put("text_nul", "a\u0000b"); app.put("text_mixed", "Grüße – 鍵 🛴\n\t\"q\"");
        edge.get("onboarding").put("flag", false);
        maps.add(edge);
        out.key("preferences").open('[');
        for (Map<String, Map<String, Object>> map : maps) {
            byte[] bytes = AppDataArchive.encodePreferences(map);
            out.open('{').key("bytes").str(Base64.getEncoder().encodeToString(bytes));
            typed(out.key("decoded"), AppDataArchive.decodePreferences(bytes));
            out.close('}');
        }
        out.close(']');
        // Refusals: every cut of a small encoding, then each rule broken on purpose (full and subset decoding).
        Map<String, Map<String, Object>> small = BackupTestStore.empty();
        small.get("app_settings").put("k", "v"); small.get("app_settings").put("s", new LinkedHashSet<>(Arrays.asList("x", "y")));
        small.get("profiles").put("n", 7); small.get("onboarding").put("b", true);
        byte[] base = AppDataArchive.encodePreferences(small);
        List<byte[]> damaged = new ArrayList<>();
        for (int cut = 0; cut < base.length; cut++) damaged.add(Arrays.copyOf(base, cut));
        damaged.add(Arrays.copyOf(base, base.length + 1));
        for (int at = 0; at < base.length; at++) { byte[] b = base.clone(); b[at] = (byte) 0xff; damaged.add(b); }
        for (int at = 0; at < base.length; at++) { byte[] b = base.clone(); b[at] ^= 0x01; damaged.add(b); }
        out.key("preferenceRefusals").open('[');
        for (byte[] bytes : damaged) {
            for (boolean subset : new boolean[] {false, true}) {
                out.open('{').key("bytes").str(Base64.getEncoder().encodeToString(bytes)).key("subset").bool(subset);
                Map<String, Map<String, Object>> decoded = null;
                String refused = null;
                try { decoded = AppDataArchive.decodePreferences(bytes, subset); } catch (IOException e) { refused = refusal(e); }
                if (decoded != null) typed(out.key("decoded"), decoded); else out.key("refusal").str(refused);
                out.close('}');
            }
        }
        out.close(']');
    }

    /** Each namespace's keys in order, as [key, type, value] (a float as its bits, a set as its items in order). */
    static void typed(ParityExport.Json out, Map<String, Map<String, Object>> prefs) {
        out.open('{');
        for (Map.Entry<String, Map<String, Object>> namespace : prefs.entrySet()) {
            out.key(namespace.getKey()).open('[');
            for (Map.Entry<String, Object> e : namespace.getValue().entrySet()) {
                Object v = e.getValue();
                out.open('[').str(e.getKey());
                if (v instanceof String) out.str("string").str((String) v);
                else if (v instanceof Boolean) out.str("boolean").str(v.toString());
                else if (v instanceof Integer) out.str("int").str(v.toString());
                else if (v instanceof Long) out.str("long").str(v.toString());
                else if (v instanceof Float) out.str("float").str(String.format("%08x", Float.floatToRawIntBits((Float) v)));
                else { out.str("stringSet").open('['); for (Object item : (Set<?>) v) out.str((String) item); out.close(']'); }
                out.close(']');
            }
            out.close(']');
        }
        out.close('}');
    }

    // ---------------------------------------------------------------- files

    private static void files(ParityExport.Json out, File root, Map<String, String> pinned) throws Exception {
        Map<String, byte[]> files = new LinkedHashMap<>();
        BackupTestStore store = BackupTestStore.rich(new File(root, "rich"));
        byte[] complete = pin(pinned, files, "complete.voltbackup", () -> store.export(BackupTestStore.all()));
        pin(pinned, files, "rides-and-settings.voltbackup", () -> store.export(Arrays.asList(BackupRegistry.RIDES, BackupRegistry.PREFERENCES)));
        pin(pinned, files, "scooters.voltbackup", () -> store.export(Collections.singleton(BackupRegistry.SCOOTERS)));
        pin(pinned, files, "history-charges.voltbackup", () -> store.export(Arrays.asList(BackupRegistry.HISTORY, BackupRegistry.CHARGES)));
        pin(pinned, files, "dashboards-scooter-preferences.voltbackup", () -> store.export(Arrays.asList(BackupRegistry.DASHBOARDS, BackupRegistry.SCOOTER_PREFERENCES)));
        pin(pinned, files, "full-v1.voltbackup", () -> { ByteArrayOutputStream b = new ByteArrayOutputStream(); AppDataArchive.write(store, b, BackupTestStore.PASSWORD); return b.toByteArray(); });
        byte[] rides = pin(pinned, files, "rides.voltrides", () -> {
            ByteArrayOutputStream b = new ByteArrayOutputStream();
            Map<String, String> names = new LinkedHashMap<>(); names.put(BackupTestStore.A, "Fold UT5"); names.put(BackupTestStore.B, "Spare");
            RideArchive.write(new RideArchive.Storage() {
                public File files() { return store.files(); }
                public File work() { return new File(root, "ride-work"); }
            }, b, names);
            return b.toByteArray();
        });
        pin(pinned, files, "layout.json", () -> ("﻿ {\"format\":\"volt-dashboard-layouts\",\"version\":1,\"columns\":3,\"widgets\":[{\"id\":\"speed\"},{\"id\":\"battery\",\"w\":2.5}],"
                + "\"slots\":[[{\"id\":\"power\"}],null,[]]}").getBytes(StandardCharsets.UTF_8));
        pin(pinned, files, "owner.json", () -> ("{\"format\":\"navee-offline-owner-v1\",\"owner_identity\":\"0a1b2c3d4e5f\",\"role\":1,\"name\":\" Synthetic \","
                + "\"scooter_address\":\"02:00:00:00:00:0a\",\"scooter_serial\":\"SYNTH-1\",\"model_name\":\"UT5 MAX\",\"note\":\"made up\"}").getBytes(StandardCharsets.UTF_8));
        pin(pinned, files, "owner-bad-role.json", () -> "{\"format\":\"navee-offline-owner-v1\",\"owner_identity\":\"0a1b2c3d4e5f\",\"role\":2}".getBytes(StandardCharsets.UTF_8));
        pin(pinned, files, "owner-control-character.json", () -> "{\"format\":\"navee-offline-owner-v1\",\"owner_identity\":\"0a1b2c3d4e5f\",\"role\":0,\"name\":\"a\\u0007b\"}".getBytes(StandardCharsets.UTF_8));
        pin(pinned, files, "layout-wrong.json", () -> "{\"format\":\"something else\"}".getBytes(StandardCharsets.UTF_8));
        pin(pinned, files, "layout-duplicate-key.json", () -> "{\"a\":1,\"a\":2}".getBytes(StandardCharsets.UTF_8));
        pin(pinned, files, "notes.txt", () -> "not a backup\n".getBytes(StandardCharsets.UTF_8));
        pin(pinned, files, "wrong-password.voltbackup", () -> {
            BackupTestStore other = new BackupTestStore(new File(root, "other")); other.put("app_settings", "theme", "light");
            ByteArrayOutputStream b = new ByteArrayOutputStream();
            BackupArchive.write(other, b, "another password entirely".toCharArray(), Collections.singleton(BackupRegistry.PREFERENCES));
            return b.toByteArray();
        });
        byte[] small = files.get("wrong-password.voltbackup");
        // Damage at each part of a sealed file (header, a record's length, its ciphertext and tag, the terminal record).
        int[] offsets = {0, 6, 7, 8, 23, 24, 31, 32, 34, 35, 36, 40, small.length - 21, small.length - 20, small.length - 17, small.length - 16, small.length - 1};
        for (int at : offsets) { final int i = at; pin(pinned, files, "flip-" + at + ".voltbackup", () -> { byte[] b = small.clone(); b[i] ^= 0x01; return b; }); }
        pin(pinned, files, "cut-short.voltbackup", () -> Arrays.copyOf(complete, complete.length / 2));
        pin(pinned, files, "cut-at-terminal.voltbackup", () -> Arrays.copyOf(complete, complete.length - 3));
        pin(pinned, files, "trailing-byte.voltbackup", () -> Arrays.copyOf(complete, complete.length + 1));
        pin(pinned, files, "cut-header.voltbackup", () -> Arrays.copyOf(complete, 20));
        pin(pinned, files, "magic-only.voltbackup", () -> Arrays.copyOf(complete, 7));
        pin(pinned, files, "damaged.voltrides", () -> { byte[] b = rides.clone(); b[b.length / 2] ^= 0x01; return b; });
        pin(pinned, files, "cut.voltrides", () -> Arrays.copyOf(rides, rides.length - 30));

        out.key("files").open('[');
        for (Map.Entry<String, byte[]> file : files.entrySet()) {
            for (int version : file.getKey().equals("complete.voltbackup") ? new int[] {36, 35} : new int[] {36}) {
                out.open('{').key("name").str(file.getKey()).key("versionCode").num(version).key("base64").str(Base64.getEncoder().encodeToString(file.getValue()));
                byte[] head = Arrays.copyOf(file.getValue(), Math.min(64, file.getValue().length));
                out.key("sniff").num(BackupArchive.sniff(head, head.length));
                BackupTestStore stage = new BackupTestStore(new File(root, "stage-" + file.getKey() + "-" + version));
                stage.version = version;
                try {
                    BackupArchive.Prepared p = BackupArchive.stage(stage, new ByteArrayInputStream(file.getValue()), BackupTestStore.PASSWORD);
                    describe(out.key("staged"), p);
                    BackupArchive.discard(stage, p);
                } catch (IOException refused) { out.key("refusal").str(refusal(refused)); }
                File[] left = stage.work().listFiles();
                out.key("leftInWork").num(left == null ? 0 : left.length);
                out.close('}');
            }
        }
        out.close(']');
    }

    interface Maker { byte[] make() throws Exception; }
    private static byte[] pin(Map<String, String> pinned, Map<String, byte[]> files, String name, Maker maker) throws Exception {
        byte[] bytes = pinned.containsKey(name) ? Base64.getDecoder().decode(pinned.get(name)) : maker.make();
        files.put(name, bytes);
        return bytes;
    }
    /** The committed files' bytes by name (none when the golden file is missing). */
    private static Map<String, String> pinned(Path golden) throws IOException {
        Map<String, String> result = new LinkedHashMap<>();
        if (!Files.exists(golden)) return result;
        Object parsed = BackupJson.parse(new String(Files.readAllBytes(golden), StandardCharsets.UTF_8), 16);
        for (Object item : (List<?>) BackupJson.object(parsed).get("files")) {
            Map<String, Object> file = BackupJson.object(item);
            result.put((String) file.get("name"), (String) file.get("base64"));
        }
        return result;
    }

    static void describe(ParityExport.Json out, BackupArchive.Prepared p) throws Exception {
        out.open('{').key("kind").str(p.kind).key("createdAtMs").num(p.createdAtMs).key("complete").bool(p.complete)
                .key("appVersionCode").num(p.appVersionCode).key("fileCount").num(p.fileCount).key("totalBytes").num(p.totalBytes)
                .key("preferenceCount").num(p.preferenceCount);
        out.key("categories").open('[');
        for (Map.Entry<String, Integer> e : p.categories.entrySet()) out.open('[').str(e.getKey()).num(e.getValue()).close(']');
        out.close(']');
        out.key("sources").open('[');
        for (BackupArchive.Source s : p.sources.values()) out.open('[').str(s.id).str(s.name).str(s.serial).close(']');
        out.close(']');
        typed(out.key("preferences"), p.preferences);
        out.key("profiles").open('[');
        for (BackupProfiles.Profile pr : p.profiles) out.open('[').str(pr.id).str(pr.name).str(pr.identity).str(pr.mac).str(pr.serial).num(pr.role).close(']');
        out.close(']');
        recordings(out.key("rides"), p.rides);
        recordings(out.key("charges"), p.charges);
        out.key("orphans").open('['); for (String o : p.orphans) out.str(o); out.close(']');
        out.key("history").open('['); for (String h : p.history) out.str(h); out.close(']');
        // Every staged file below data/, with its size and SHA-256.
        Map<String, String> staged = new TreeMap<>();
        list(p.data, "", staged);
        out.key("data").open('[');
        for (Map.Entry<String, String> e : staged.entrySet()) out.open('[').str(e.getKey()).str(e.getValue()).close(']');
        out.close(']');
        out.close('}');
    }
    private static void recordings(ParityExport.Json out, List<BackupArchive.Recording> list) {
        out.open('[');
        for (BackupArchive.Recording r : list) {
            out.open('{').key("id").str(r.id).key("path").str(r.path).key("profile").str(r.profile).key("wall").num(r.wall).key("mono").num(r.mono)
                    .key("readable").bool(r.readable).key("group").open('[');
            for (String g : r.group) out.str(g);
            out.close(']').close('}');
        }
        out.close(']');
    }
    private static void list(File folder, String prefix, Map<String, String> into) throws Exception {
        File[] children = folder.listFiles();
        if (children == null) return;
        for (File child : children) {
            if (child.isDirectory()) list(child, prefix + child.getName() + "/", into);
            else into.put(prefix + child.getName(), child.length() + " " + sha256(Files.readAllBytes(child.toPath())));
        }
    }

    // ---------------------------------------------------------------- crafted archives

    static final String R1 = "files/rides/0000000a-0000-4000-8000-000000000001.csv", C1 = "files/charge-recordings/0000000c-0000-4000-8000-000000000001.csv";
    static final byte[] RIDE = "not a journal\n".getBytes(StandardCharsets.UTF_8), PREFS;
    static {
        Map<String, Map<String, Object>> p = new LinkedHashMap<>(); Map<String, Object> app = new LinkedHashMap<>(); app.put("theme", "light"); p.put("app_settings", app);
        try { PREFS = AppDataArchive.encodePreferences(p, Collections.singleton("app_settings")); } catch (IOException e) { throw new AssertionError(e); }
    }

    /** A version 2 manifest; `fields` overrides any of: format, version, created, app, registry, complete, categories
     * (id, items, bytes triples), profiles (id, name, serial triples), entries, total, trailing. */
    static byte[] manifest(Object... fields) throws IOException {
        Map<String, Object> f = new LinkedHashMap<>();
        f.put("format", "volt-app-data"); f.put("version", 2); f.put("created", 1760000000000L); f.put("app", 36); f.put("registry", 1); f.put("complete", false);
        f.put("categories", new Object[] {"rides", 1, (long) RIDE.length}); f.put("profiles", new Object[0]); f.put("entries", 1); f.put("total", (long) RIDE.length); f.put("trailing", false);
        for (int i = 0; i < fields.length; i += 2) f.put((String) fields[i], fields[i + 1]);
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        java.io.DataOutputStream m = new java.io.DataOutputStream(bytes);
        m.writeUTF((String) f.get("format")); m.writeInt((Integer) f.get("version")); m.writeLong((Long) f.get("created")); m.writeInt((Integer) f.get("app"));
        m.writeInt((Integer) f.get("registry")); m.writeBoolean((Boolean) f.get("complete"));
        Object[] categories = (Object[]) f.get("categories");
        m.writeInt(categories.length / 3);
        for (int i = 0; i < categories.length; i += 3) { m.writeUTF((String) categories[i]); m.writeInt((Integer) categories[i + 1]); m.writeLong((Long) categories[i + 2]); }
        Object[] profiles = (Object[]) f.get("profiles");
        m.writeInt(profiles.length / 3);
        for (Object p : profiles) m.writeUTF((String) p);
        m.writeInt((Integer) f.get("entries")); m.writeLong((Long) f.get("total"));
        if ((Boolean) f.get("trailing")) m.writeByte(0);
        m.flush();
        return bytes.toByteArray();
    }
    /** A ZIP of STORED entries written by hand (Java's ZipOutputStream refuses a repeated name), sealed over the fixed
     * header with the test password: deterministic bytes. */
    static byte[] sealed(Object... entries) throws Exception {
        ByteArrayOutputStream zip = new ByteArrayOutputStream();
        for (int i = 0; i < entries.length; i += 2) {
            byte[] name = ((String) entries[i]).getBytes(StandardCharsets.UTF_8), data = (byte[]) entries[i + 1];
            java.util.zip.CRC32 crc = new java.util.zip.CRC32(); crc.update(data);
            java.nio.ByteBuffer h = java.nio.ByteBuffer.allocate(30).order(java.nio.ByteOrder.LITTLE_ENDIAN);
            h.putInt(0x04034b50).putShort((short) 10).putShort((short) 0x800).putShort((short) 0).putInt(0x5b210000).putInt((int) crc.getValue())
                    .putInt(data.length).putInt(data.length).putShort((short) name.length).putShort((short) 0);
            zip.write(h.array()); zip.write(name); zip.write(data);
        }
        byte[] header = fixedHeader();
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        out.write(header);
        AppDataArchive.RecordOutput records = new AppDataArchive.RecordOutput(out, header, AppDataArchive.key(BackupTestStore.PASSWORD, header));
        byte[] plain = zip.toByteArray();
        records.write(plain, 0, plain.length); records.finish();
        return out.toByteArray();
    }

    private static void crafted(ParityExport.Json out, File root) throws Exception {
        Map<String, byte[]> cases = new LinkedHashMap<>();
        String upper = R1.toUpperCase(java.util.Locale.ROOT).replace("FILES/RIDES/", "files/rides/").replace(".CSV", ".csv");
        long two = 2L * RIDE.length;
        cases.put("stored-entries", sealed("manifest.bin", manifest(), R1, RIDE));
        cases.put("dot-dot", sealed("manifest.bin", manifest(), "files/rides/../rides/0000000a-0000-4000-8000-000000000001.csv", RIDE));
        cases.put("absolute", sealed("manifest.bin", manifest(), "/" + R1, RIDE));
        cases.put("backslash", sealed("manifest.bin", manifest(), R1.replace('/', '\\'), RIDE));
        cases.put("directory", sealed("manifest.bin", manifest("entries", 2), "files/rides/", new byte[0], R1, RIDE));
        cases.put("repeated", sealed("manifest.bin", manifest("categories", new Object[] {"rides", 2, two}, "entries", 2, "total", two), R1, RIDE, R1, RIDE));
        Map<String, byte[]> caseOnly = new LinkedHashMap<>();
        // Names that differ only in case: Java's staging writes them to the file system as they are, so its answer depends
        // on the folder's case rule (Android's is case-sensitive: two rides, or a repeated charge refused; a Mac's is not).
        // Their bytes are listed without Java's answer; the iPhone refuses both (BackupParityTests, "Differences").
        caseOnly.put("case-only", sealed("manifest.bin", manifest("categories", new Object[] {"rides", 2, two}, "entries", 2, "total", two), R1, RIDE, upper, RIDE));
        caseOnly.put("charge-case-only", sealed("manifest.bin", manifest("categories", new Object[] {"charges", 2, two}, "entries", 2, "total", two), C1, RIDE,
                C1.toUpperCase(java.util.Locale.ROOT).replace("FILES/CHARGE-RECORDINGS/", "files/charge-recordings/").replace(".CSV", ".csv"), RIDE));
        cases.put("unknown-file", sealed("manifest.bin", manifest(), "files/other/x.csv", RIDE));
        cases.put("undeclared-category", sealed("manifest.bin", manifest(), C1, RIDE));
        cases.put("prefs-undeclared", sealed("manifest.bin", manifest("categories", new Object[] {"rides", 1, (long) RIDE.length}, "entries", 2, "total", (long) RIDE.length + PREFS.length), R1, RIDE, "prefs/preferences.bin", PREFS));
        cases.put("prefs-unassigned-partial", sealed("manifest.bin", manifest("categories", new Object[] {"preferences", 0, 0L}, "entries", 1, "total", (long) PREFS.length), "prefs/unassigned.bin", PREFS));
        cases.put("prefs-repeated-key", sealed("manifest.bin", manifest("categories", new Object[] {"preferences", 1, (long) PREFS.length, "dashboards", 1, (long) PREFS.length}, "entries", 2, "total", 2L * PREFS.length),
                "prefs/preferences.bin", PREFS, "prefs/dashboards.bin", PREFS));
        cases.put("prefs-ok", sealed("manifest.bin", manifest("categories", new Object[] {"preferences", 1, (long) PREFS.length}, "entries", 1, "total", (long) PREFS.length), "prefs/preferences.bin", PREFS));
        cases.put("too-many-entries", sealed("manifest.bin", manifest("entries", 0, "total", 0L, "categories", new Object[] {"rides", 0, 0L}), R1, RIDE));
        cases.put("total-mismatch", sealed("manifest.bin", manifest("total", (long) RIDE.length + 1), R1, RIDE));
        cases.put("category-mismatch", sealed("manifest.bin", manifest("categories", new Object[] {"rides", 2, (long) RIDE.length}), R1, RIDE));
        cases.put("missing-entry", sealed("manifest.bin", manifest()));
        cases.put("format", sealed("manifest.bin", manifest("format", "volt-something")));
        cases.put("version-3", sealed("manifest.bin", manifest("version", 3)));
        cases.put("newer-app", sealed("manifest.bin", manifest("app", 37)));
        cases.put("zero-app", sealed("manifest.bin", manifest("app", 0)));
        cases.put("registry-2", sealed("manifest.bin", manifest("registry", 2)));
        cases.put("created-zero", sealed("manifest.bin", manifest("created", 0L)));
        cases.put("no-categories", sealed("manifest.bin", manifest("categories", new Object[0])));
        cases.put("unknown-category", sealed("manifest.bin", manifest("categories", new Object[] {"maps", 1, 1L})));
        cases.put("negative-items", sealed("manifest.bin", manifest("categories", new Object[] {"rides", -1, 1L})));
        cases.put("huge-bytes", sealed("manifest.bin", manifest("categories", new Object[] {"rides", 1, Long.MAX_VALUE})));
        cases.put("repeated-category", sealed("manifest.bin", manifest("categories", new Object[] {"rides", 1, 1L, "rides", 1, 1L})));
        cases.put("complete-missing-categories", sealed("manifest.bin", manifest("complete", true)));
        cases.put("profiles", sealed("manifest.bin", manifest("profiles", new Object[] {"p1", "Scooter one", "SER-1", "p2", "", ""}), R1, RIDE));
        cases.put("repeated-profile", sealed("manifest.bin", manifest("profiles", new Object[] {"p1", "a", "", "p1", "b", ""}), R1, RIDE));
        cases.put("empty-profile-id", sealed("manifest.bin", manifest("profiles", new Object[] {"", "a", ""}), R1, RIDE));
        cases.put("negative-entries", sealed("manifest.bin", manifest("entries", -1)));
        cases.put("trailing-manifest", sealed("manifest.bin", manifest("trailing", true), R1, RIDE));
        cases.put("manifest-not-first", sealed(R1, RIDE, "manifest.bin", manifest()));
        cases.put("empty-archive", sealed());
        cases.put("cut-manifest", sealed("manifest.bin", Arrays.copyOf(manifest(), 20)));
        out.key("caseOnly").open('[');
        for (Map.Entry<String, byte[]> c : caseOnly.entrySet()) out.open('{').key("name").str(c.getKey()).key("base64").str(Base64.getEncoder().encodeToString(c.getValue())).close('}');
        out.close(']');
        out.key("crafted").open('[');
        for (Map.Entry<String, byte[]> c : cases.entrySet()) {
            out.open('{').key("name").str(c.getKey()).key("base64").str(Base64.getEncoder().encodeToString(c.getValue()));
            BackupTestStore stage = new BackupTestStore(new File(root, "crafted-" + c.getKey()));
            try {
                BackupArchive.Prepared p = BackupArchive.stage(stage, new ByteArrayInputStream(c.getValue()), BackupTestStore.PASSWORD);
                describe(out.key("staged"), p);
                BackupArchive.discard(stage, p);
            } catch (IOException refused) { out.key("refusal").str(refusal(refused)); }
            File[] left = stage.work().listFiles();
            out.key("leftInWork").num(left == null ? 0 : left.length);
            out.close('}');
        }
        out.close(']');
    }

    static String refusal(IOException e) { return e.getClass().getSimpleName() + ": " + (e.getMessage() == null ? "" : e.getMessage()); }
    static String sha256(byte[] bytes) throws Exception { return hex(MessageDigest.getInstance("SHA-256").digest(bytes)); }
    static String hex(byte[] bytes) { StringBuilder b = new StringBuilder(); for (byte x : bytes) b.append(String.format("%02x", x)); return b.toString(); }
}
