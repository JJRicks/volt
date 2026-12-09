package com.jjricks.volt;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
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
 * The restore planner's golden cases (ios/README.md, "Parity kit"): ios/Parity/backup-planner-v1.json, replayed by
 * ios/VoltKit/Tests/VoltKitTests/BackupPlannerParityTests.swift.
 *
 * The phone and the complete backup are backup-restore-v1.json's pinned ones (ParityExportBackupPlan), so nothing here
 * is random. Phone variants change only its settings: a fresh phone; owner keys the backup lacks, with and without a
 * saved backup of them; a made key; a key the backup holds; two scooters sharing one key. For each variant: its
 * inventory and hasData, then plan requests (categories, Add or Replace everything, the rider's mapping or Java's
 * suggestions) and Java's answer to each: the destinations and the plan in every field, or the refusal in Android's
 * words; for a plan, the staged files after it re-associated journals, and the store after applying it.
 * The staged folder is given as Java staged it (before any plan), with what staging found, so Swift builds the same
 * Prepared from the folder alone (no backup encryption needed).
 */
final class ParityExportBackupPlanner {
    private ParityExportBackupPlanner() { }
    static final String C = BackupArchiveTest.C, A = BackupTestStore.A, B = BackupTestStore.B;
    static final String D = "d0000000-0000-4000-8000-00000000000d", E = "e0000000-0000-4000-8000-00000000000e";

    static String build(Path repo) throws Exception {
        Path restore = repo.resolve("ios/Parity/backup-restore-v1.json");
        Map<String, Object> pinned = BackupJson.object(BackupJson.parse(new String(Files.readAllBytes(restore), StandardCharsets.UTF_8), 16));
        Map<String, Object> pinnedBlobs = BackupJson.object(pinned.get("blobs"));
        Map<String, String> phoneTree = new TreeMap<>(), blobs = new TreeMap<>();
        for (Object e : (List<?>) pinned.get("phone")) { List<?> pair = (List<?>) e; phoneTree.put((String) pair.get(0), (String) pair.get(1)); }
        for (Map.Entry<String, String> e : phoneTree.entrySet()) if (!e.getValue().isEmpty()) blobs.put(e.getValue(), (String) pinnedBlobs.get(e.getValue()));
        byte[] complete = Base64.getDecoder().decode((String) pinned.get("complete"));
        File root = Files.createTempDirectory("volt-parity-planner").toFile();
        try {
            ParityExport.Json out = new ParityExport.Json();
            out.open('{');
            out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportBackupPlanner.java")
                    .key("covers").str("BackupArchive.inventory, hasData, destinations, plan (Add, Replace everything, the owner-key rule, mappings, refusals), apply of the planned restore, made and typed keys' records through a restore");
            // What staging made of the backup (the same for every variant: the phone's settings don't change it).
            BackupTestStore first = ParityExportBackupPlan.phone(new File(root, "stage-probe"), phoneTree, blobs);
            BackupArchive.Prepared p = first.stage(complete);
            out.key("staged"); ParityExportBackupPlan.pairs(out, ParityExportBackupPlan.tree(p.directory, blobs, false));
            prepared(out.key("prepared"), p);
            BackupArchive.discard(first, p);
            out.key("variants").open('[');
            for (String variant : new String[]{"phone", "fresh", "key-lacking", "key-lacking-saved", "made-key", "key-held", "shared-identity",
                    "aside-key", "aside-key-saved", "aside-plain", "aside-listed"})
                variant(out, root, variant, phoneTree, blobs, complete);
            out.close(']');
            records(out.key("records"));
            keyTies(out.key("keyTies"), new File(root, "key-ties"));
            out.key("blobs").open('{');
            for (Map.Entry<String, String> e : blobs.entrySet()) out.key(e.getKey()).str(e.getValue());
            out.close('}');
            out.close('}');
            return out.toString();
        } finally { BackupTestStore.delete(root); }
    }

    /** The phone with one variant's settings (files as pinned; the fresh phone has none). */
    static BackupTestStore phone(File root, String variant, Map<String, String> tree, Map<String, String> blobs) throws IOException {
        BackupTestStore s;
        if (variant.equals("fresh")) { s = new BackupTestStore(root); s.fast = true; s.write(BackupTestStore.empty()); return s; }
        s = ParityExportBackupPlan.phone(root, tree, blobs);
        Map<String, Map<String, Object>> p = s.preferences();
        Map<String, Object> app = p.get("app_settings"), profiles = p.get("profiles");
        String phoneC = BackupTestStore.profileItem(C, "Phone UT5", "0123456789AB", "SERIAL-A");
        switch (variant) {
            case "phone": break;
            case "key-lacking": case "key-lacking-saved": case "made-key":
                profiles.put("items", "[" + phoneC + "," + BackupTestStore.profileItem(D, "Other UT5", "FEDCBA987654", "SERIAL-D") + "]");
                if (variant.equals("key-lacking-saved")) app.put(KeyBackups.key(D), KeyBackups.value(KeyBackups.fingerprint(D, "FEDCBA987654"), 1749000000000L));
                if (variant.equals("made-key")) app.put(NewOwnerKey.key(D), NewOwnerKey.MADE);
                break;
            case "key-held":
                // This phone's key is the backup's own (Fold UT5's), with no saved backup of its own.
                app.remove(KeyBackups.key(C));
                profiles.put("items", "[" + BackupTestStore.profileItem(C, "Phone UT5", "ABCDEF012345", "SERIAL-A") + "]");
                break;
            case "shared-identity":
                // Two scooters of one account share a key; the backup holds the key only for the first's scooter.
                profiles.put("items", "[" + phoneC + "," + BackupTestStore.profileItem(E, "Account twin", "0123456789AB", "SERIAL-E") + "]");
                break;
            case "aside-key": case "aside-key-saved": case "aside-plain": case "aside-listed": {
                // Saved scooter text set aside (design A, #993): a key in it no profile holds guards Replace everything until
                // a backup holding exactly that text was saved here (KeyBackups.saved); with no key, or a key a profile
                // already holds (guarded as that profile), it guards nothing more. Single-quoted and unquoted keys count.
                String aside = variant.equals("aside-plain") ? "[\"{\\\"name\\\":5}\",\"x\"]"
                        : variant.equals("aside-listed") ? "[\"{'identity':'0123456789ab'}\"]"
                        : "[\"{'identity':'FEDCBA987654'}\",\"key 0A0B0C0D0E0F\"]";
                profiles.put(ScooterProfiles.UNREADABLE, aside);
                if (variant.equals("aside-key-saved")) app.put(KeyBackups.UNREADABLE, KeyBackups.value(KeyBackups.fingerprint(aside), 1749000000000L));
                break;
            }
            default: throw new AssertionError(variant);
        }
        s.write(p);
        return s;
    }

    private static int counter;
    private static void variant(ParityExport.Json out, File root, String variant, Map<String, String> tree, Map<String, String> blobs, byte[] complete) throws Exception {
        BackupTestStore base = phone(new File(root, "variant-" + variant), variant, tree, blobs);
        out.open('{').key("name").str(variant);
        out.key("phone"); ParityExportBackupPlan.pairs(out, ParityExportBackupPlan.tree(base.root, blobs, false));
        out.key("inventory").open('{');
        for (Map.Entry<String, long[]> e : BackupArchive.inventory(base).entrySet()) out.key(e.getKey()).open('[').num(e.getValue()[0]).num(e.getValue()[1]).close(']');
        out.close('}');
        out.key("hasData").bool(BackupArchive.hasData(base));
        out.key("requests").open('[');
        List<Object[]> requests = new ArrayList<>();
        Set<String> all = BackupTestStore.all();
        requests.add(new Object[]{all, false, null});
        requests.add(new Object[]{all, true, null});
        if (variant.equals("phone")) {
            requests.add(new Object[]{set(BackupRegistry.RIDES), false, null});
            requests.add(new Object[]{set(BackupRegistry.PREFERENCES), false, null});
            requests.add(new Object[]{set(BackupRegistry.SCOOTERS, BackupRegistry.DASHBOARDS), false, null});
            requests.add(new Object[]{set(BackupRegistry.CHARGES, BackupRegistry.HISTORY), false, null});
            requests.add(new Object[]{set(BackupRegistry.SCOOTER_PREFERENCES, BackupRegistry.DASHBOARDS), false, null});
            requests.add(new Object[]{Collections.emptySet(), false, null});
            requests.add(new Object[]{set(BackupRegistry.RIDES), true, null});
            requests.add(new Object[]{set("unknown"), false, null});
            requests.add(new Object[]{all, false, map(A, BackupArchive.SKIP, B, B)});
            requests.add(new Object[]{all, false, map(A, C, B, C)});
            requests.add(new Object[]{all, false, map(A, BackupArchive.SKIP, B, BackupArchive.SKIP)});
            requests.add(new Object[]{all, false, map(A, C)});
            requests.add(new Object[]{all, false, map(A, "not-a-scooter", B, B)});
            requests.add(new Object[]{all, false, map(A, A, B, B)});
        }
        if (variant.equals("fresh")) requests.add(new Object[]{set(BackupRegistry.DASHBOARDS, BackupRegistry.SCOOTER_PREFERENCES), false, null});
        for (Object[] r : requests) {
            @SuppressWarnings("unchecked") Set<String> categories = (Set<String>) r[0];
            boolean replace = (Boolean) r[1];
            @SuppressWarnings("unchecked") Map<String, String> given = (Map<String, String>) r[2];
            BackupTestStore store = phone(new File(root, "request-" + (counter++)), variant, tree, blobs);
            BackupArchive.Prepared p = store.stage(complete);
            out.open('{');
            out.key("categories").open('['); for (String c : categories) out.str(c); out.close(']');
            out.key("replace").bool(replace);
            out.key("chosen");
            if (given == null) out.nul(); else { out.open('{'); for (Map.Entry<String, String> e : given.entrySet()) out.key(e.getKey()).str(e.getValue()); out.close('}'); }
            try {
                List<BackupArchive.Destination> destinations = BackupArchive.destinations(store, p, categories);
                out.key("destinations").open('[');
                for (BackupArchive.Destination d : destinations) {
                    out.open('{').key("source").str(d.source).key("name").str(d.name).key("suggested");
                    if (d.suggested == null) out.nul(); else out.str(d.suggested);
                    out.key("addable").bool(d.addable).key("accountMatches").open('['); for (String m : d.accountMatches) out.str(m); out.close(']').close('}');
                }
                out.close(']');
            } catch (IOException refused) { out.key("destinationsRefusal").str(refused.getMessage()); }
            Map<String, String> chosen = given;
            if (chosen == null && !replace) {
                chosen = new LinkedHashMap<>();
                try { for (BackupArchive.Destination d : BackupArchive.destinations(store, p, categories)) chosen.put(d.source, d.suggested != null ? d.suggested : BackupArchive.SKIP); }
                catch (IOException refused) { /* the plan refuses the same way */ }
            }
            out.key("used");
            if (chosen == null) out.nul(); else { out.open('{'); for (Map.Entry<String, String> e : chosen.entrySet()) out.key(e.getKey()).str(e.getValue()); out.close('}'); }
            BackupArchive.Plan plan;
            try { plan = BackupArchive.plan(store, p, categories, replace, chosen); }
            catch (IOException refused) { out.key("refusal").str(refused.getMessage()).close('}'); BackupArchive.discard(store, p); continue; }
            ParityExportBackupPlan.planJson(out.key("plan"), plan);
            BackupArchive.Plan again = BackupArchive.plan(store, p, categories, replace, chosen);
            if (!plan.same(again)) throw new AssertionError("planning twice differs: " + variant);
            out.key("stagedAfter"); ParityExportBackupPlan.pairs(out, ParityExportBackupPlan.tree(p.directory, blobs, false));
            // The staged charges' modification times after the plan re-associated them (staging dates each by its start;
            // ChargeSessionStore.reassignJournal keeps that date): the charge store orders by it.
            out.key("chargeTimes").open('{');
            File[] charges = new File(p.data, "files/charge-recordings").listFiles();
            if (charges != null) { Arrays.sort(charges); for (File f : charges) out.key(f.getName()).num(f.lastModified()); }
            out.close('}');
            BackupTransaction.apply(store, plan);
            out.key("after"); ParityExportBackupPlan.pairs(out, ParityExportBackupPlan.state(store, blobs));
            out.close('}');
        }
        out.close(']');
        out.close('}');
    }

    /** What staging found, for Swift's finish (BackupArchive.finish) over the same folder, and to compare with it. */
    private static void prepared(ParityExport.Json out, BackupArchive.Prepared p) throws IOException { prepared(out, p, p.createdAtMs); }
    /** `created` in place of the backup's own time: a backup written by this run is dated now, and the cases must not move. */
    private static void prepared(ParityExport.Json out, BackupArchive.Prepared p, long created) throws IOException {
        out.open('{').key("kind").str(p.kind).key("created").num(created).key("complete").bool(p.complete).key("appVersionCode").num(p.appVersionCode);
        out.key("categories").open('{'); for (Map.Entry<String, Integer> e : p.categories.entrySet()) out.key(e.getKey()).num(e.getValue()); out.close('}');
        out.key("sources").open('[');
        for (BackupArchive.Source s : p.sources.values()) out.open('[').str(s.id).str(s.name).str(s.serial).close(']');
        out.close(']');
        out.key("preferences").str(Base64.getEncoder().encodeToString(AppDataArchive.encodePreferences(p.preferences)));
        out.key("profiles").open('['); for (BackupProfiles.Profile x : p.profiles) out.str(x.id); out.close(']');
        recordings(out.key("rides"), p.rides);
        recordings(out.key("charges"), p.charges);
        out.key("orphans").open('['); for (String o : p.orphans) out.str(o); out.close(']');
        out.key("history").open('['); for (String h : p.history) out.str(h); out.close(']');
        out.key("fileCount").num(p.fileCount).key("totalBytes").num(p.totalBytes);
        out.close('}');
    }
    private static void recordings(ParityExport.Json out, List<BackupArchive.Recording> list) {
        out.open('[');
        for (BackupArchive.Recording r : list) {
            out.open('{').key("id").str(r.id).key("path").str(r.path).key("profile").str(r.profile).key("wall").num(r.wall).key("mono").num(r.mono).key("readable").bool(r.readable);
            out.key("group").open('['); for (String g : r.group) out.str(g); out.close(']').close('}');
        }
        out.close(']');
    }
    /** The record merges plan applies, case by case: NewOwnerKey.merged, OdometerCarry.merged, MaintenanceStore.movedToAnotherScooter. */
    private static void records(ParityExport.Json out) {
        out.open('{');
        String[] made = {null, "made", "offered", "02:00:00:00:00:AA", "02:00:00:00:00:BB"};
        out.key("madeKey").open('[');
        for (String here : made) for (String incoming : made) { out.open('['); str(out, here); str(out, incoming); str(out, NewOwnerKey.merged(here, incoming)); out.close(']'); }
        out.close(']');
        String older = "{\"version\":1,\"last_raw_km\":120.5,\"bits\":16,\"last_wall\":1000,\"wrapped_km\":0.0,\"carries\":[{\"wall\":500,\"from_km\":100.0,\"to_km\":0.0,\"seen\":true},{\"wall\":900,\"from_km\":3.25,\"to_km\":1.0,\"seen\":false}]}";
        String newer = "{\"version\":1,\"last_raw_km\":140,\"bits\":16,\"last_wall\":2000,\"wrapped_km\":6553.6,\"left_out_km\":12.5,\"carries\":[{\"wall\":500,\"from_km\":100,\"to_km\":0,\"seen\":false},{\"wall\":900,\"from_km\":3.25,\"to_km\":1,\"seen\":true},{\"wall\":1500,\"from_km\":1e-7,\"to_km\":0,\"seen\":false}]}";
        String plain = "{\"version\":1,\"bits\":8,\"last_wall\":3000,\"wrapped_km\":256,\"carries\":[]}";
        String[] odometer = {null, "not json", older, newer, plain, "{\"last_wall\":-5,\"carries\":[{\"wall\":1,\"from_km\":1,\"to_km\":2}]}"};
        out.key("odometer").open('[');
        for (String here : odometer) for (String incoming : odometer) { out.open('['); str(out, here); str(out, incoming); str(out, OdometerCarry.merged(here, incoming)); out.close(']'); }
        out.close(']');
        String doc = "{\"v\":1,\"on\":true,\"distance\":{\"lastRawKm\":1234.5,\"lastWall\":17,\"bits\":32,\"accKm\":10.25,\"resetWall\":0},\"reminders\":[{\"id\":\"r1\",\"km\":300,\"baseAccKm\":0.1}]}";
        Object[][] moved = {{"maintenance_v1_a", doc}, {"maintenance_v1_a", "{\"v\":1,\"distance\":{\"accKm\":3}}"}, {"maintenance_v1_a", "broken"},
                {"dashboard_v1_a", doc}, {"maintenance_v1_a", 5}, {"maintenance_v1_a", "{\"distance\":{\"lastRawKm\":1e20,\"x\":-0.0,\"y\":1.0E-5}}"}};
        out.key("moved").open('[');
        for (Object[] m : moved) {
            Object result = MaintenanceStore.movedToAnotherScooter((String) m[0], m[1]);
            out.open('[').str((String) m[0]);
            if (m[1] instanceof String) out.str((String) m[1]); else out.num((Integer) m[1]);
            if (result instanceof String) out.str((String) result); else out.num((Integer) result);
            out.close(']');
        }
        out.close(']');
        out.close('}');
    }
    /**
     * A made key's and a typed key's records through a Scooters restore (#989 F01, F02): one backup of ten same-key
     * profiles (two groups of five, each holding no record, made, offered, tied to TIE or tied to OTHER under both
     * prefixes), staged once, then planned onto phone variants: a fresh phone, the same ID with the same or another key,
     * a chosen profile with the same or another key, two backup profiles onto one profile here (both orders), and
     * Replace everything. Each case: the phone's preferences, the request, and the records app_settings holds under either
     * prefix once the plan is applied (the plan's, or this phone's when the plan leaves app_settings as it is), or the refusal.
     */
    private static void keyTies(ParityExport.Json out, File root) throws Exception {
        final String key = "0000000000A1", otherKey = "0000000000B2", local = "a1000000-0000-4000-8000-0000000000a1";
        final String[] values = {null, NewOwnerKey.MADE, NewOwnerKey.OFFERED, "C0:FF:EE:00:00:0A", "C0:FF:EE:00:00:0B"};
        final String[] prefixes = {NewOwnerKey.PREFIX, SetupKeyOffers.PREFIX};
        BackupTestStore backup = new BackupTestStore(new File(root, "backup"));
        Map<String, Map<String, Object>> b = BackupTestStore.empty();
        StringBuilder items = new StringBuilder("[");
        List<String> ids = new ArrayList<>();
        for (int g = 1; g <= 2; g++) for (int i = 0; i < values.length; i++) {
            String id = tieId(g, i);
            ids.add(id);
            if (items.length() > 1) items.append(',');
            items.append(BackupTestStore.profileItem(id, "Typed " + g + i, key, ""));
            if (values[i] != null) for (String prefix : prefixes) b.get("app_settings").put(prefix + id, values[i]);
        }
        b.get("profiles").put("items", items.append(']').toString()); b.get("profiles").put("active", ids.get(0));
        b.get("onboarding").put("onboarding_done", true);
        backup.write(b);
        Set<String> scooters = set(BackupRegistry.SCOOTERS);
        BackupTestStore phone = new BackupTestStore(new File(root, "phone"));
        // Every category, so Replace everything can be planned (Add plans Scooters & setup keys only).
        BackupArchive.Prepared p = phone.stage(backup.export(BackupTestStore.all()));
        out.open('{');
        // Written now, so dated now: the time is pinned (planning never reads it).
        out.key("prepared"); prepared(out, p, 1_765_000_000_000L);
        out.key("cases").open('[');
        // A fresh phone: each backup profile added under its own ID.
        for (int i = 0; i < values.length; i++) tieCase(out, phone, p, scooters, new Object[0][], only(ids, tieId(1, i), tieId(1, i)), false);
        // The same ID here, the same key (every here × incoming) or another key.
        for (int i = 0; i < values.length; i++) for (String here : values)
            tieCase(out, phone, p, scooters, new Object[][]{{tieId(1, i), key, here}}, only(ids, tieId(1, i), tieId(1, i)), false);
        for (String here : new String[]{null, values[3]})
            tieCase(out, phone, p, scooters, new Object[][]{{tieId(1, 3), otherKey, here}}, only(ids, tieId(1, 3), tieId(1, 3)), false);
        // A chosen profile here with the same key, or another key.
        for (int i = 0; i < values.length; i++) for (int h = 0; h < 4; h++)
            tieCase(out, phone, p, scooters, new Object[][]{{local, key, values[h]}}, only(ids, tieId(1, i), local), false);
        tieCase(out, phone, p, scooters, new Object[][]{{local, otherKey, null}}, only(ids, tieId(1, 3), local), false);
        // Two same-key backup profiles onto one profile here, in both orders (F02: merged against the running result).
        for (int i = 0; i < 4; i++) for (int j = 0; j < 4; j++) for (int h = 0; h < 2; h++) {
            Map<String, String> chosen = only(ids, tieId(1, i), local); chosen.put(tieId(2, j), local);
            tieCase(out, phone, p, scooters, new Object[][]{{local, key, values[h]}}, chosen, false);
        }
        // Replace everything: an empty phone, then every backup profile here with the same key and one record each.
        tieCase(out, phone, p, BackupTestStore.all(), new Object[0][], null, true);
        for (String here : values) {
            Object[][] all = new Object[ids.size()][];
            for (int n = 0; n < ids.size(); n++) all[n] = new Object[]{ids.get(n), key, here};
            tieCase(out, phone, p, BackupTestStore.all(), all, null, true);
        }
        out.close(']');
        out.close('}');
        BackupArchive.discard(phone, p);
    }
    private static String tieId(int group, int index) { return group + "" + index + "000000-0000-4000-8000-0000000000" + group + index; }
    /** Every backup profile skipped but `source`, which goes to `target`. */
    private static Map<String, String> only(List<String> ids, String source, String target) {
        Map<String, String> m = new LinkedHashMap<>();
        for (String id : ids) m.put(id, id.equals(source) ? target : BackupArchive.SKIP);
        return m;
    }
    /** One phone (profiles {id, key, record under both prefixes}), one plan, the records it holds. */
    private static void tieCase(ParityExport.Json out, BackupTestStore phone, BackupArchive.Prepared p, Set<String> categories, Object[][] profiles,
                                Map<String, String> chosen, boolean replace) throws IOException {
        Map<String, Map<String, Object>> prefs = BackupTestStore.empty();
        StringBuilder items = new StringBuilder("[");
        for (Object[] x : profiles) {
            if (items.length() > 1) items.append(',');
            items.append(BackupTestStore.profileItem((String) x[0], "Here " + ((String) x[0]).substring(0, 2), (String) x[1], ""));
            if (x[2] != null) for (String prefix : new String[]{NewOwnerKey.PREFIX, SetupKeyOffers.PREFIX}) prefs.get("app_settings").put(prefix + x[0], x[2]);
        }
        if (profiles.length > 0) { prefs.get("profiles").put("items", items.append(']').toString()); prefs.get("profiles").put("active", profiles[0][0]); }
        phone.write(prefs);
        out.open('{').key("phone").str(Base64.getEncoder().encodeToString(AppDataArchive.encodePreferences(prefs))).key("replace").bool(replace);
        out.key("categories").open('['); for (String c : categories) out.str(c); out.close(']');
        out.key("chosen");
        if (chosen == null) out.nul(); else { out.open('{'); for (Map.Entry<String, String> e : chosen.entrySet()) out.key(e.getKey()).str(e.getValue()); out.close('}'); }
        try {
            BackupArchive.Plan plan = BackupArchive.plan(phone, p, categories, replace, chosen);
            Map<String, String> records = new TreeMap<>();
            // A plan holds only the namespaces it changes: an unchanged app_settings is this phone's.
            Map<String, Object> app = plan.preferences.containsKey("app_settings") ? plan.preferences.get("app_settings") : prefs.get("app_settings");
            if (app != null) for (Map.Entry<String, Object> e : app.entrySet())
                if (e.getKey().startsWith(NewOwnerKey.PREFIX) || e.getKey().startsWith(SetupKeyOffers.PREFIX)) records.put(e.getKey(), String.valueOf(e.getValue()));
            out.key("records").open('{'); for (Map.Entry<String, String> e : records.entrySet()) out.key(e.getKey()).str(e.getValue()); out.close('}');
        } catch (IOException refused) { out.key("refusal").str(refused.getMessage()); }
        out.close('}');
    }
    private static void str(ParityExport.Json out, String value) { if (value == null) out.nul(); else out.str(value); }
    private static Set<String> set(String... values) { return new LinkedHashSet<>(Arrays.asList(values)); }
    private static Map<String, String> map(String... pairs) {
        Map<String, String> m = new LinkedHashMap<>();
        for (int i = 0; i < pairs.length; i += 2) m.put(pairs[i], pairs[i + 1]);
        return m;
    }
}
