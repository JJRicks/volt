package com.jjricks.volt;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

/**
 * The restore transaction's golden cases (ios/README.md, "Parity kit"): ios/Parity/backup-restore-v1.json, replayed by
 * ios/VoltKit/Tests/VoltKitTests/BackupRestoreParityTests.swift.
 *
 * Two scripted restores of BackupTestStore.rich's complete backup onto BackupArchiveTest.phone (Add and Replace
 * everything), and one `.voltrides` restore. For each: the phone's files and settings, the staged folder as the
 * transaction sees it (after the plan re-associated its journals), Java's plan, the named boundaries, the store's whole
 * content before and after (every file's SHA-256 and the settings' encoded bytes), and, for a process death at every
 * boundary, the whole folder tree Java left on disk and what Java's recovery made of it. Swift recovers the same trees.
 *
 * The phone and the backup are made from random IDs and the time, so they are pinned: when the golden file already
 * holds them, Java rebuilds the phone from the committed files and stages the committed backup bytes. File contents are
 * kept once each, by SHA-256 ("blobs"). A staging folder's random name reads as stage-00000000-0000-0000-0000-000000000000,
 * and the file identities in additions.bin and paths.bin (device and inode, which differ on every machine) are
 * written as "path:<path>" for the replaying side to fill in with its own files' identities.
 */
final class ParityExportBackupPlan {
    private ParityExportBackupPlan() { }
    static final String STAGE = "stage-00000000-0000-0000-0000-000000000000";

    static String build(Path repo) throws Exception {
        Path golden = repo.resolve("ios/Parity/backup-restore-v1.json");
        Map<String, Object> pinned = Files.exists(golden) ? BackupJson.object(BackupJson.parse(new String(Files.readAllBytes(golden), StandardCharsets.UTF_8), 16)) : null;
        File root = Files.createTempDirectory("volt-parity-restore").toFile();
        Map<String, String> blobs = new TreeMap<>();
        try {
            ParityExport.Json out = new ParityExport.Json();
            out.open('{');
            out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportBackupPlan.java")
                    .key("covers").str("BackupTransaction.apply and recover (every boundary, process death), AppDataArchive's version 1 recovery, RideArchive.plan, apply and recover");
            // The pinned inputs: the phone's tree and the backup's bytes.
            Map<String, String> phoneTree; byte[] complete, rides;
            if (pinned != null && pinned.containsKey("phone")) {
                Map<String, Object> pinnedBlobs = BackupJson.object(pinned.get("blobs"));
                phoneTree = new TreeMap<>();
                for (Object e : (List<?>) pinned.get("phone")) { List<?> pair = (List<?>) e; phoneTree.put((String) pair.get(0), (String) pair.get(1)); }
                for (Map.Entry<String, String> e : phoneTree.entrySet()) if (!e.getValue().isEmpty()) blobs.put(e.getValue(), (String) pinnedBlobs.get(e.getValue()));
                complete = Base64.getDecoder().decode((String) pinned.get("complete"));
                rides = Base64.getDecoder().decode((String) pinned.get("rides"));
            } else {
                BackupTestStore phone = BackupArchiveTest.phone(new File(root, "phone-source"));
                phoneTree = tree(phone.root, blobs, false);
                BackupTestStore source = BackupTestStore.rich(new File(root, "source"));
                complete = source.export(BackupTestStore.all());
                ByteArrayOutputStream b = new ByteArrayOutputStream();
                Map<String, String> names = new LinkedHashMap<>(); names.put(BackupTestStore.A, "Fold UT5"); names.put(BackupTestStore.B, "Spare");
                RideArchive.write(new RideArchive.Storage() {
                    public File files() { return source.files(); }
                    public File work() { return new File(root, "ride-work"); }
                }, b, names);
                rides = b.toByteArray();
            }
            out.key("phone"); pairs(out, phoneTree);
            out.key("complete").str(Base64.getEncoder().encodeToString(complete));
            out.key("rides").str(Base64.getEncoder().encodeToString(rides));
            out.key("password").str(new String(BackupTestStore.PASSWORD));
            out.key("cases").open('[');
            for (String mode : new String[] {"merge", "replace"}) restoreCase(out, root, phoneTree, blobs, complete, mode);
            out.close(']');
            rideCase(out.key("ride"), root, phoneTree, blobs, rides);
            out.key("blobs").open('{');
            for (Map.Entry<String, String> e : blobs.entrySet()) out.key(e.getKey()).str(e.getValue());
            out.close('}');
            out.close('}');
            return out.toString();
        } finally { BackupTestStore.delete(root); }
    }

    private static int counter;
    static BackupTestStore phone(File root, Map<String, String> tree, Map<String, String> blobs) throws IOException {
        for (Map.Entry<String, String> e : tree.entrySet()) {
            if (e.getKey().endsWith("/")) { new File(root, e.getKey()).mkdirs(); continue; }
            File file = new File(root, e.getKey()); file.getParentFile().mkdirs();
            Files.write(file.toPath(), Base64.getDecoder().decode(blobs.get(e.getValue())));
        }
        BackupTestStore store = new BackupTestStore(root); store.fast = true;
        return store;
    }
    static BackupArchive.Plan plan(BackupTestStore store, byte[] complete, String mode) throws IOException {
        return store.plan(store.stage(complete), BackupTestStore.all(), mode.equals("replace"), BackupArchive.SKIP);
    }

    private static void restoreCase(ParityExport.Json out, File root, Map<String, String> phoneTree, Map<String, String> blobs, byte[] complete, String mode) throws Exception {
        BackupTestStore probe = phone(new File(root, "probe-" + mode), phoneTree, blobs);
        Map<String, String> before = state(probe, blobs);
        BackupArchive.Plan plan = plan(probe, complete, mode);
        out.open('{').key("mode").str(mode);
        out.key("staged"); pairs(out, tree(plan.prepared.directory, blobs, false));
        planJson(out.key("plan"), plan);
        probe.events.clear();
        BackupTransaction.apply(probe, plan);
        List<String> boundaries = new ArrayList<>();
        for (String event : probe.events) if (!event.startsWith("sync:") && !event.startsWith("prefs:")) boundaries.add(event);
        out.key("boundaries").open('['); for (String b : boundaries) out.str(b); out.close(']');
        out.key("before"); stateJson(out, before);
        out.key("after"); stateJson(out, state(probe, blobs));
        // A process death at each boundary (and after each settings namespace commits): the tree Java left, and its recovery.
        out.key("deaths").open('[');
        List<String> points = new ArrayList<>();
        for (String b : boundaries) if (!b.equals("cleanup")) points.add(b);
        for (String name : plan.preferences.keySet()) points.add("prefs:" + name);
        for (String point : points) {
            BackupTestStore store = phone(new File(root, "death-" + (counter++)), phoneTree, blobs);
            BackupArchive.Plan p = plan(store, complete, mode);
            if (point.startsWith("prefs:")) store.crashPrefsAt = point.substring(6); else store.crashStep = point;
            try { BackupTransaction.apply(store, p); throw new AssertionError("death expected at " + point); } catch (BackupTestStore.Crash expected) { }
            Map<String, String> left = tree(store.root, blobs, true);
            BackupTestStore reopened = new BackupTestStore(store.root);
            boolean recovered = BackupTransaction.recover(reopened);
            Map<String, String> recoveredState = state(reopened, blobs);
            if (!recoveredState.equals(before)) throw new AssertionError(mode + " recovery after death at " + point + " is not the previous data");
            out.open('{').key("point").str(point).key("recovered").bool(recovered).key("tree"); pairs(out, left); out.close('}');
        }
        out.close(']');
        out.close('}');
    }

    private static void rideCase(ParityExport.Json out, File root, Map<String, String> phoneTree, Map<String, String> blobs, byte[] rides) throws Exception {
        BackupTestStore probe = phone(new File(root, "ride-probe"), phoneTree, blobs);
        Map<String, String> before = state(probe, blobs);
        List<String> copies = new ArrayList<>();
        RideArchive.Storage view = rideView(probe, copies, null);
        RideArchive.Prepared prepared = RideArchive.stage(view, new ByteArrayInputStream(rides));
        out.open('{');
        out.key("staged"); pairs(out, tree(prepared.directory, blobs, false));
        Map<String, String> mappings = new LinkedHashMap<>(); mappings.put(BackupTestStore.A, BackupArchiveTest.C); mappings.put(BackupTestStore.B, BackupTestStore.B);
        out.key("mappings").open('{'); for (Map.Entry<String, String> e : mappings.entrySet()) out.key(e.getKey()).str(e.getValue()); out.close('}');
        RideArchive.Plan plan = RideArchive.plan(view, prepared, mappings);
        out.key("paths").open('['); for (String p : plan.paths) out.str(p); out.close(']');
        out.key("added").num(plan.added).key("identical").num(plan.identical).key("conflicts").num(plan.conflicts);
        RideArchive.apply(view, plan);
        out.key("boundaries").open('['); for (String c : copies) out.str(c); out.close(']');
        out.key("before"); stateJson(out, before);
        out.key("after"); stateJson(out, state(probe, blobs));
        out.key("deaths").open('[');
        for (String point : copies) {
            BackupTestStore store = phone(new File(root, "ride-death-" + (counter++)), phoneTree, blobs);
            RideArchive.Storage dying = rideView(store, new ArrayList<>(), point);
            RideArchive.Prepared p = RideArchive.stage(dying, new ByteArrayInputStream(rides));
            try { RideArchive.apply(dying, RideArchive.plan(dying, p, mappings)); throw new AssertionError("death expected"); } catch (BackupTestStore.Crash expected) { }
            Map<String, String> left = tree(store.root, blobs, true);
            RideArchive.recover(rideView(store, new ArrayList<>(), null));
            if (!state(store, blobs).equals(before)) throw new AssertionError("ride recovery after death at " + point + " is not the previous data");
            out.open('{').key("point").str(point).key("tree"); pairs(out, left); out.close('}');
        }
        out.close(']');
        out.close('}');
    }
    static RideArchive.Storage rideView(BackupTestStore store, List<String> copies, String crashAt) {
        return new RideArchive.Storage() {
            public File files() { return store.files(); }
            public File work() { return new File(store.root, "no_backup/ride-transfer"); }
            public void sync(File directory) { }
            public void copied(String path) { copies.add(path); if (path.equals(crashAt)) throw new BackupTestStore.Crash("copied:" + path); }
        };
    }

    // ---------------------------------------------------------------- content

    /** Every file below files/ and databases/, by path, with its SHA-256; and the settings' encoded bytes. */
    static Map<String, String> state(BackupTestStore store, Map<String, String> blobs) throws Exception {
        Map<String, String> result = new TreeMap<>();
        for (Map.Entry<String, String> e : tree(store.root, blobs, false).entrySet())
            if (e.getKey().startsWith("files/") || e.getKey().startsWith("databases/")) result.put(e.getKey(), e.getValue());
        result.put("(preferences)", blob(AppDataArchive.encodePreferences(store.preferences()), blobs));
        return result;
    }
    /** A folder's files by relative path → content blob. With `whole`, the work folder too (normalised as the class says). */
    static Map<String, String> tree(File base, Map<String, String> blobs, boolean whole) throws Exception {
        Map<String, String> result = new TreeMap<>();
        walk(base, "", result, blobs, whole);
        return result;
    }
    private static void walk(File folder, String prefix, Map<String, String> into, Map<String, String> blobs, boolean whole) throws Exception {
        File[] children = folder.listFiles();
        if (children == null) return;
        for (File child : children) {
            String name = child.getName().matches("stage-[a-f0-9-]{36}") ? STAGE : child.getName();
            String path = prefix + name;
            if (!whole && path.startsWith("no_backup/")) continue;
            // Android's copies of journals a merge plan re-associated (BackupArchive.keepOriginal, beside a stage's data/)
            // stay out of the cases: they are never installed, and the iPhone stages the file again instead (2.0.8, A3).
            if (name.equals("originals") && child.isDirectory() && (prefix.isEmpty() || prefix.endsWith(STAGE + "/") || prefix.endsWith("transaction/incoming/"))) continue;
            if (child.isDirectory()) { walk(child, path + "/", into, blobs, whole); if (child.list().length == 0) into.put(path + "/", ""); }
            else {
                byte[] bytes = Files.readAllBytes(child.toPath());
                if (name.equals("additions.bin") || name.equals("paths.bin")) bytes = placeholders(bytes);
                into.put(path, blob(bytes, blobs));
            }
        }
    }
    /** additions.bin and paths.bin with each identity written as "path:<path>". */
    static byte[] placeholders(byte[] bytes) throws IOException {
        DataInputStream in = new DataInputStream(new ByteArrayInputStream(bytes));
        ByteArrayOutputStream buffer = new ByteArrayOutputStream(); DataOutputStream out = new DataOutputStream(buffer);
        int count = in.readInt(); out.writeInt(count);
        for (int i = 0; i < count; i++) { String path = in.readUTF(); in.readUTF(); out.writeUTF(path); out.writeUTF("path:" + path); }
        out.flush();
        return buffer.toByteArray();
    }
    static String blob(byte[] bytes, Map<String, String> blobs) throws Exception {
        StringBuilder hex = new StringBuilder();
        for (byte b : MessageDigest.getInstance("SHA-256").digest(bytes)) hex.append(String.format("%02x", b));
        blobs.put(hex.toString(), Base64.getEncoder().encodeToString(bytes));
        return hex.toString();
    }
    static void pairs(ParityExport.Json out, Map<String, String> map) {
        out.open('['); for (Map.Entry<String, String> e : map.entrySet()) out.open('[').str(e.getKey()).str(e.getValue()).close(']'); out.close(']');
    }
    private static void stateJson(ParityExport.Json out, Map<String, String> state) { pairs(out, state); }
    static void planJson(ParityExport.Json out, BackupArchive.Plan plan) throws IOException {
        out.open('{').key("replace").bool(plan.replace).key("history").bool(plan.history);
        out.key("categories").open('['); for (String c : plan.categories) out.str(c); out.close(']');
        out.key("mapping").open('{'); for (Map.Entry<String, String> e : plan.mapping.entrySet()) out.key(e.getKey()).str(e.getValue()); out.close('}');
        out.key("historyMapping").open('{'); for (Map.Entry<String, String> e : plan.historyMapping.entrySet()) out.key(e.getKey()).str(e.getValue()); out.close('}');
        out.key("additions").open('['); for (String a : plan.additions) out.str(a); out.close(']');
        out.key("lines").open('['); for (String l : plan.lines) out.str(l); out.close(']');
        out.key("preferences").str(Base64.getEncoder().encodeToString(AppDataArchive.encodePreferences(plan.preferences, plan.preferences.keySet())));
        out.close('}');
    }
}
