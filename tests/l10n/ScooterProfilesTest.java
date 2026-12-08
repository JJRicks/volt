package com.jjricks.volt;

import android.content.Context;
import android.content.SharedPreferences;
import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.util.*;

/**
 * ScooterProfiles' saved list (2.0.8): one entry Volt can't read is kept, never ends the read, and no save drops it, so an
 * owner key saved after it survives (owner's rule: a path that drops an owner key needs a saved backup first). Before
 * 2.0.8 the loader stopped at the first such entry and the next save deleted it and every scooter after it. Synthetic
 * keys only.
 */
public final class ScooterProfilesTest {
    private static int checks;
    private static void check(boolean ok, String message) { checks++; if (!ok) throw new AssertionError(message); }

    private static final String OWNER = "0123456789AB", OTHER = "A1B2C3D4E5F6", LATER = "FEDCBA987654";
    private static final String A = "a0000000-0000-4000-8000-00000000000a", B = "b0000000-0000-4000-8000-00000000000b",
            L = "f0000000-0000-4000-8000-00000000000f";

    public static void main(String[] args) throws Exception {
        readableUnchanged();
        malformedFirst();
        malformedMiddle();
        malformedLast();
        wrongTypeField();
        wholeListSplit();
        wholeListUnreadable();
        emptyList();
        saveKeepsUnreadable();
        noTextForm();
        nestedTooDeep();
        File root = Files.createTempDirectory("volt-scooter-profiles-").toFile();
        try { restoreBringsOne(root); backUpWithKept(root); guardWithKept(root); } finally { AppDataArchive.deleteTree(root); }
        System.out.println("ScooterProfilesTest: " + checks + " checks passed (unreadable entries kept, later owner keys survive load and save)");
    }

    // ---- A phone's two preference files, in memory --------------------------------------------------------------

    static final class Prefs implements SharedPreferences {
        final Map<String, Object> values = new HashMap<>();
        public boolean getBoolean(String key, boolean fallback) { Object v = values.get(key); return v instanceof Boolean ? (Boolean) v : fallback; }
        public String getString(String key, String fallback) { Object v = values.get(key); return v instanceof String ? (String) v : fallback; }
        public int getInt(String key, int fallback) { Object v = values.get(key); return v instanceof Integer ? (Integer) v : fallback; }
        public boolean contains(String key) { return values.containsKey(key); }
        public Map<String, ?> getAll() { return new HashMap<>(values); }
        public Editor edit() {
            Map<String, Object> pending = new HashMap<>(); Set<String> removed = new HashSet<>();
            return new Editor() {
                public Editor putBoolean(String key, boolean value) { pending.put(key, value); return this; }
                public Editor putString(String key, String value) { pending.put(key, value); return this; }
                public Editor putInt(String key, int value) { pending.put(key, value); return this; }
                public Editor remove(String key) { removed.add(key); return this; }
                public Editor clear() { removed.addAll(values.keySet()); return this; }
                public boolean commit() { for (String k : removed) values.remove(k); values.putAll(pending); return true; }
            };
        }
    }
    static final class Phone extends Context {
        final Map<String, Prefs> files = new HashMap<>();
        public SharedPreferences getSharedPreferences(String name, int mode) { return files.computeIfAbsent(name, n -> new Prefs()); }
        String items() { return getSharedPreferences("profiles", MODE_PRIVATE).getString("items", null); }
        Phone items(String items) { getSharedPreferences("profiles", MODE_PRIVATE).edit().putString("items", items).putBoolean("legacy_migrated", true).commit(); return this; }
    }
    private static Phone phone(String items) { return new Phone().items(items); }

    private static String item(String id, String identity, int role) {
        return "{\"id\":\"" + id + "\",\"name\":\"Synthetic " + id.charAt(0) + "\",\"identity\":\"" + identity + "\",\"role\":" + role
                + ",\"mac\":\"02:00:00:00:00:0" + id.charAt(0) + "\",\"serial\":\"\",\"lastConnected\":5,\"key_route\":\"typed\"}";
    }
    private static String list(String... entries) { return "[" + String.join(",", entries) + "]"; }
    private static List<String> ids(List<ScooterProfiles.Profile> profiles) { List<String> r = new ArrayList<>(); for (ScooterProfiles.Profile p : profiles) r.add(p.id); return r; }
    private static ScooterProfiles.Profile find(List<ScooterProfiles.Profile> profiles, String id) { for (ScooterProfiles.Profile p : profiles) if (p.id.equals(id)) return p; return null; }
    /** The owner key under L survives: read, configured, still the same key. */
    private static void laterOwnerKey(List<ScooterProfiles.Profile> profiles, String where) {
        ScooterProfiles.Profile later = find(profiles, L);
        check(later != null && LATER.equals(later.identity) && later.role == 0 && later.configured(), where + ": the owner key saved after the damaged entry survives");
    }
    /** Load, save, load again: the profiles and every unreadable entry come back. */
    private static ScooterProfiles.Stored roundTrip(Phone phone) {
        new ScooterProfiles(phone).save();
        return ScooterProfiles.read(phone.items());
    }

    // ---- Rows of the decision table ------------------------------------------------------------------------------

    /** Row 11: entries that read fine before read the same now, in order, every field. */
    private static void readableUnchanged() {
        String full = "{\"id\":\"" + A + "\",\"name\":\"Mine\",\"identity\":\"" + OWNER + "\",\"role\":1,\"mac\":\"02:00:00:00:00:0A\",\"serial\":\"N1234X\",\"lastConnected\":77,"
                + "\"pid_advertised\":\"1234\",\"pid_advertised_wall\":88,\"name_default\":true,\"fw_meter\":\"m1\",\"fw_controller\":\"c1\",\"fw_bms\":\"b1\",\"fw_screen\":\"s1\",\"fw_uwb\":\"u1\",\"fw_wall\":99,"
                + "\"owner_model\":\"UT5 MAX\",\"key_route\":\"typed\",\"pushes_seen\":true}";
        ScooterProfiles.Stored s = ScooterProfiles.read(list(full, item(B, OTHER, 0)));
        check(ids(s.profiles).equals(Arrays.asList(A, B)) && s.unreadable.isEmpty(), "a readable list reads whole, in order, nothing kept aside");
        ScooterProfiles.Profile p = s.profiles.get(0);
        check(p.name.equals("Mine") && p.identity.equals(OWNER) && p.role == 1 && p.mac.equals("02:00:00:00:00:0A") && p.serial.equals("N1234X") && p.lastConnected == 77
                && p.advertisedPid.equals("1234") && p.advertisedPidWall == 88 && p.nameDefault && p.fwMeter.equals("m1") && p.fwController.equals("c1") && p.fwBms.equals("b1")
                && p.fwScreen.equals("s1") && p.fwUwb.equals("u1") && p.fwWall == 99 && p.ownerModel.equals("UT5 MAX") && p.keyRoute.equals("typed") && p.pushesSeen,
                "every saved field reads as before");
        ScooterProfiles.Profile bare = ScooterProfiles.read("[{\"id\":\"x\"}]").profiles.get(0);
        check(bare.name.equals("UT5 MAX") && bare.identity.isEmpty() && bare.role == 0 && bare.keyRoute.isEmpty() && !bare.pushesSeen, "missing fields keep their old defaults");
        Phone phone = phone(list(full, item(B, OTHER, 0)));
        new ScooterProfiles(phone).save();
        ScooterProfiles.Stored again = ScooterProfiles.read(phone.items());
        check(ids(again.profiles).equals(Arrays.asList(A, B)) && again.unreadable.isEmpty() && !phone.items().contains("]["), "a readable list saves as before");
    }

    /** Rows 1 and 10: the first entry is damaged; both later scooters, the owner key among them, are read and saved. */
    private static void malformedFirst() {
        String items = list("\"not a scooter\"", item(B, OTHER, 0), item(L, LATER, 0));
        ScooterProfiles.Stored s = ScooterProfiles.read(items);
        check(ids(s.profiles).equals(Arrays.asList(B, L)), "a damaged first entry no longer ends the read: " + ids(s.profiles));
        check(s.unreadable.equals(Collections.singletonList("\"not a scooter\"")), "the damaged entry is kept as stored: " + s.unreadable);
        laterOwnerKey(s.profiles, "first");
        Phone phone = phone(items);
        ScooterProfiles store = new ScooterProfiles(phone);
        check(ids(store.all()).equals(Arrays.asList(B, L)), "the service sees both scooters");
        check(store.active() != null && store.active().id.equals(B), "with no selection, the first readable scooter is active");
        ScooterProfiles.Stored saved = roundTrip(phone);
        laterOwnerKey(saved.profiles, "first, after save");
        check(saved.unreadable.equals(s.unreadable), "save writes the damaged entry back unchanged");
    }

    /** Rows 2 and 10: an object with no "id" in the middle. */
    private static void malformedMiddle() {
        String bad = "{\"name\":\"no id\",\"identity\":\"" + OTHER + "\"}";
        String items = list(item(A, OWNER, 0), bad, item(L, LATER, 0));
        ScooterProfiles.Stored s = ScooterProfiles.read(items);
        check(ids(s.profiles).equals(Arrays.asList(A, L)) && s.unreadable.equals(Collections.singletonList(bad)), "a damaged middle entry is skipped and kept: " + ids(s.profiles));
        laterOwnerKey(s.profiles, "middle");
        ScooterProfiles.Stored saved = roundTrip(phone(items));
        laterOwnerKey(saved.profiles, "middle, after save");
        check(saved.unreadable.equals(Collections.singletonList(bad)), "the entry with no ID is written back exactly");
        // An "id" that is JSON null reads as before (Android's reader gives "null"): not new behaviour, still not dropped.
        check(ScooterProfiles.read(list("{\"id\":null}", item(L, LATER, 0))).profiles.size() == 2, "an id of null reads as it did, and the next entry too");
    }

    /** Rows 3 and 10: a number, a null and a list at the end; the scooters before them survive. */
    private static void malformedLast() {
        for (String bad : new String[]{"42", "null", "[1,2]", "true", "{}"}) {
            String items = list(item(A, OWNER, 0), item(L, LATER, 0), bad);
            ScooterProfiles.Stored s = ScooterProfiles.read(items);
            check(ids(s.profiles).equals(Arrays.asList(A, L)) && s.unreadable.equals(Collections.singletonList(bad)), "a damaged last entry " + bad + " is kept: " + s.unreadable);
            ScooterProfiles.Stored saved = roundTrip(phone(items));
            laterOwnerKey(saved.profiles, "last " + bad);
            check(saved.unreadable.equals(Collections.singletonList(bad)), "the damaged last entry " + bad + " is written back");
        }
        // Several damaged entries, each kept, in their order.
        String items = list("1", item(A, OWNER, 0), "{\"x\":2}", "\"three\"", item(L, LATER, 0), "null");
        ScooterProfiles.Stored saved = roundTrip(phone(items));
        check(ids(saved.profiles).equals(Arrays.asList(A, L)) && saved.unreadable.equals(Arrays.asList("1", "{\"x\":2}", "\"three\"", "null")), "every damaged entry is kept, in order: " + saved.unreadable);
    }

    /** Row 4: a known field of the wrong type reads with the fallbacks it always had, and never ends the read. */
    private static void wrongTypeField() {
        String odd = "{\"id\":\"" + B + "\",\"name\":null,\"identity\":5,\"role\":\"x\",\"lastConnected\":\"abc\",\"mac\":[1],\"fw_wall\":\"later\",\"pushes_seen\":\"yes\",\"key_route\":7}";
        String numberId = "{\"id\":7,\"identity\":\"" + OTHER + "\",\"role\":0}";
        String items = list(item(A, OWNER, 0), odd, numberId, item(L, LATER, 0));
        ScooterProfiles.Stored s = ScooterProfiles.read(items);
        check(ids(s.profiles).equals(Arrays.asList(A, B, "7", L)) && s.unreadable.isEmpty(), "wrong-type fields read as before, nothing skipped: " + ids(s.profiles));
        ScooterProfiles.Profile p = s.profiles.get(1);
        check(p.role == 0 && p.lastConnected == 0 && p.fwWall == 0 && !p.pushesSeen && p.keyRoute.isEmpty() && !p.configured(), "the old fallbacks: role 0, no time, no route, not configured");
        laterOwnerKey(s.profiles, "wrong type");
        ScooterProfiles.Stored saved = roundTrip(phone(items));
        laterOwnerKey(saved.profiles, "wrong type, after save");
        check(find(saved.profiles, "7") != null && OTHER.equals(find(saved.profiles, "7").identity), "a number ID keeps its key, as before");
    }

    /** Row 5: a list the backup's strict reader refuses but Android's lenient one splits: each entry is still read. */
    private static void wholeListSplit() {
        String lenient = "{'id':'" + B + "','identity':'" + OTHER + "','role':0}";
        String items = list(lenient, "\"bad\"", item(L, LATER, 0));
        ScooterProfiles.Stored s = ScooterProfiles.read(items);
        check(ids(s.profiles).equals(Arrays.asList(B, L)) && s.unreadable.equals(Collections.singletonList("\"bad\"")), "a list only Android's reader can split is read entry by entry: " + ids(s.profiles) + s.unreadable);
        laterOwnerKey(s.profiles, "lenient list");
        ScooterProfiles.Stored saved = roundTrip(phone(items));
        laterOwnerKey(saved.profiles, "lenient list, after save");
        check(saved.unreadable.equals(Collections.singletonList("\"bad\"")) && find(saved.profiles, B) != null, "both readers agree after the save");
    }

    /** Row 6: no reader can split it: nothing is read, and the whole text is kept as one entry that every save writes back. */
    private static void wholeListUnreadable() throws Exception {
        String[] damaged = {list(item(A, OWNER, 0), item(L, LATER, 0)).substring(0, 60), "{\"id\":\"" + L + "\",\"identity\":\"" + LATER + "\"}",
                list(item(L, LATER, 0), "{\"id\":\"z\",\"lastConnected\":1e400}"), "not json at all"};
        for (String items : damaged) {
            ScooterProfiles.Stored s = ScooterProfiles.read(items);
            check(s.profiles.isEmpty() && s.unreadable.size() == 1, "an unreadable list reads as no scooters, kept whole: " + items);
            Phone phone = phone(items);
            ScooterProfiles store = new ScooterProfiles(phone);
            check(store.all().isEmpty(), "the service sees no scooters");
            store.create("New", OTHER, 0);
            ScooterProfiles.Stored saved = ScooterProfiles.read(phone.items());
            check(saved.profiles.size() == 1 && saved.profiles.get(0).identity.equals(OTHER), "a scooter set up afterwards is saved");
            check(saved.unreadable.size() == 1, "and the unreadable list is written back beside it");
            Object kept = new org.json.JSONArray(phone.items()).get(1);
            check(items.equals(kept), "exactly as it was stored: " + kept);
            ScooterProfiles.Stored twice = roundTrip(phone);
            check(twice.profiles.size() == 1 && twice.unreadable.equals(saved.unreadable), "and stays across later loads and saves");
        }
    }

    /** Row 7: blank, missing and empty lists hold nothing, and nothing is invented for them. */
    private static void emptyList() {
        for (String items : new String[]{null, "", "  ", "[]"}) {
            ScooterProfiles.Stored s = ScooterProfiles.read(items);
            check(s.profiles.isEmpty() && s.unreadable.isEmpty(), "an empty list is empty: " + items);
        }
        Phone phone = new Phone();
        ScooterProfiles store = new ScooterProfiles(phone);
        store.create("", OWNER, 0);
        check(ScooterProfiles.read(phone.items()).unreadable.isEmpty() && phone.items().startsWith("[{") && phone.items().endsWith("}]"), "a fresh phone saves a plain list: " + phone.items());
    }

    /** Rows 8 and 10: update, create, remove and saveNow all write an unreadable entry back; a remove takes only its own. */
    private static void saveKeepsUnreadable() {
        String bad = "{\"name\":\"no id\",\"identity\":\"" + OTHER + "\",\"future\":{\"x\":[1,2]}}";
        Phone phone = phone(list(item(A, OWNER, 0), bad, item(L, LATER, 0)));
        ScooterProfiles store = new ScooterProfiles(phone);
        ScooterProfiles.Profile a = store.all().get(0);
        a.name = "Renamed"; a.nameDefault = false; store.update(a);
        check(phone.items().contains(bad), "update() writes the damaged entry back exactly: " + phone.items());
        laterOwnerKey(ScooterProfiles.read(phone.items()).profiles, "after update");
        ScooterProfiles.Profile made = store.create("Second", OTHER, 1);
        check(phone.items().contains(bad) && find(ScooterProfiles.read(phone.items()).profiles, made.id) != null, "create() too");
        store.remove(A);
        ScooterProfiles.Stored left = ScooterProfiles.read(phone.items());
        check(find(left.profiles, A) == null && left.unreadable.equals(Collections.singletonList(bad)), "remove() takes only its own scooter");
        laterOwnerKey(left.profiles, "after remove");
        check(store.saveNow() && phone.items().contains(bad), "saveNow() too");
        ScooterProfiles reloaded = new ScooterProfiles(phone);
        check(ids(reloaded.all()).equals(Arrays.asList(L, made.id)), "a restart reads the same scooters: " + ids(reloaded.all()));
        reloaded.save();
        check(ScooterProfiles.read(phone.items()).unreadable.equals(Collections.singletonList(bad)), "kept once, never doubled, across restarts");
    }

    /**
     * Row 9: a restore can't bring an unreadable entry in. A backup made on a phone that holds one leaves it out (the
     * phone keeps it); staging that backup elsewhere accepts it, and what it would write holds no such entry. A backup
     * list that does hold one is refused whole at staging.
     */
    private static void restoreBringsOne(File root) throws Exception {
        BackupTestStore source = BackupArchiveTest.phone(new File(root, "source"));
        String damaged = list(item(A, OWNER, 0), "{\"name\":\"no id\"}", item(L, LATER, 0));
        source.put("profiles", "items", damaged);
        byte[] backup = source.export(BackupTestStore.all());
        BackupTestStore target = BackupArchiveTest.phone(new File(root, "target"));
        BackupArchive.Prepared staged = target.stage(backup);
        String carried = BackupProfiles.join(staged.profiles, Collections.<BackupProfiles.Profile>emptyList());
        check(ScooterProfiles.read(carried).unreadable.isEmpty() && staged.profiles.size() == 2, "the backup holds the two scooters, not the unreadable entry");
        laterOwnerKey(ScooterProfiles.read(carried).profiles, "the backup made beside it");
        check(source.preferences().get("profiles").get("items").equals(damaged), "the backed-up phone keeps its list as it was");
        // A list holding one, as an older Volt's backup carried it exactly: staging reads a backup's list with parse(), which refuses it whole.
        boolean refused = false;
        try { BackupProfiles.parse(damaged, true); } catch (IOException expected) { refused = true; }
        check(refused, "a backup whose list holds an unreadable entry is refused at staging, before anything is written");
    }

    /**
     * Row N (round 1, F02): an element Android's lenient reader lets in but its writer has no text for (1e400, NaN, alone or
     * nested in a list) never throws while loading: the whole list is kept as one text entry, exactly. Before the fix
     * keeping it threw at every start.
     */
    private static void noTextForm() throws Exception {
        String owner = item(L, LATER, 0);
        for (String items : new String[]{list(owner, "1e400"), list(owner, "NaN"), list(owner, "[1,[NaN]]"), list(owner, "-Infinity"),
                list(owner, "{\"id\":\"n\",\"v\":NaN}"), list("NaN", owner)}) {
            ScooterProfiles.Stored s = ScooterProfiles.read(items);
            check(s.profiles.isEmpty() && s.unreadable.size() == 1, "an element with no text form keeps the whole list: " + items);
            Phone phone = phone(items);
            ScooterProfiles store = new ScooterProfiles(phone);
            check(store.all().isEmpty(), "loading never throws: " + items);
            store.save();
            check(items.equals(new org.json.JSONArray(phone.items()).get(0)), "the list is written back exactly, as one entry: " + phone.items());
            check(new ScooterProfiles(phone).all().isEmpty() && ScooterProfiles.read(phone.items()).unreadable.size() == 1, "and a restart reads it the same");
        }
    }

    /** Row D (round 1, F05): an entry nested past the backup reader's depth is refused alone; the others stay readable to every reader. */
    private static void nestedTooDeep() {
        String deep = "{\"id\":\"deep\",\"identity\":\"" + OTHER + "\",\"x\":[[[[[[[[[[1]]]]]]]]]]}";
        String items = list(item(A, OWNER, 0), deep, item(L, LATER, 0));
        ScooterProfiles.Stored s = ScooterProfiles.read(items);
        check(ids(s.profiles).equals(Arrays.asList(A, "deep", L)) && s.unreadable.isEmpty(), "Volt reads a deep entry as before");
        List<BackupProfiles.Profile> strict = BackupProfiles.readable(items);
        check(strict.size() == 2 && strict.get(0).id.equals(A) && strict.get(1).id.equals(L), "the backup reader refuses only the deep entry, not the list: " + strict.size());
        BackupProfiles.Backable b = BackupProfiles.backable(items);
        check(b.profiles.size() == 2 && b.left == 1, "a backup holds the other two and leaves the deep one out");
    }

    /**
     * Back up, Forget and merge restore with kept entries (round 1, F01): Back up still works and holds every scooter and
     * key a restore accepts; the kept entries stay on the phone, out of the backup, and Back up says so; the backup
     * restores on another phone; the keys it holds are the ones it records, so Forget's "Save backup first" can be met;
     * a merge restore onto the phone still refuses before writing anything.
     */
    private static void backUpWithKept(File root) throws Exception {
        String keyBearing = "{\"identity\":\"" + LATER + "\",\"role\":0}", junk = "\"not a scooter\"";
        for (String kept : new String[]{junk, keyBearing, "{\"id\":\"deep\",\"x\":[[[[[[[[[[1]]]]]]]]]]}", "{\"id\":\"" + B + "\",\"role\":5}"}) {
            BackupTestStore phone = BackupArchiveTest.phone(new File(root, "kept-" + Math.abs(kept.hashCode())));
            String own = (String) phone.preferences().get("profiles").get("items");
            String items = "[" + kept + "," + own.substring(1, own.length() - 1) + "," + item(L, LATER, 0) + "]";
            phone.put("profiles", "items", items);
            Map<String, Map<String, Object>> prefs = phone.preferences();
            check(BackupArchive.inventory(phone).get(BackupRegistry.SCOOTERS)[0] == 2, "Back up counts the two scooters it can hold: " + kept);
            check(BackupArchive.unbacked(prefs) == 1 && BackupArchive.hasData(phone), "one entry left out, and the phone still has data");
            Map<String, String> held = KeyBackups.held(BackupArchive.backedUp(prefs));
            check(held.containsKey(KeyBackups.key(BackupArchiveTest.C)) && held.containsKey(KeyBackups.key(L)), "the keys the backup holds are recorded, so Forget can go ahead: " + held.keySet());
            byte[] backup = phone.export(BackupTestStore.all());
            check(phone.preferences().get("profiles").get("items").equals(items), "backing up leaves the saved list on this phone as it was");
            BackupTestStore other = new BackupTestStore(new File(root, "other-" + Math.abs(kept.hashCode())));
            BackupArchive.Prepared staged = other.stage(backup);
            check(staged.profiles.size() == 2, "the backup restores on another phone: " + staged.profiles.size());
            BackupTransaction.apply(other, BackupArchive.plan(other, staged, BackupTestStore.all(), true, Collections.<String, String>emptyMap()));
            ScooterProfiles.Stored restored = ScooterProfiles.read((String) other.preferences().get("profiles").get("items"));
            check(ids(restored.profiles).equals(Arrays.asList(BackupArchiveTest.C, L)) && restored.unreadable.isEmpty(), "the restored phone has both scooters and their keys, nothing kept: " + ids(restored.profiles));
            laterOwnerKey(restored.profiles, "restored from a backup made beside a kept entry");
            // Merge restore onto the phone with the kept entry: refused before anything is written.
            Map<String, Map<String, Object>> before = phone.preferences();
            boolean refused = false;
            try { BackupArchive.plan(phone, phone.stage(backup), Collections.singleton(BackupRegistry.PREFERENCES), false, Collections.<String, String>emptyMap()); }
            catch (IOException expected) { refused = true; }
            check(refused, "a merge restore onto a phone with an entry a restore would refuse is refused: " + kept);
            check(phone.preferences().equals(before), "and writes nothing");
        }
    }

    private static Map<String, Map<String, Object>> live(String items) {
        Map<String, Map<String, Object>> live = new HashMap<>(); Map<String, Object> profiles = new HashMap<>();
        profiles.put("items", items); live.put("profiles", profiles); return live;
    }
    private static Set<String> keys(List<BackupProfiles.Profile> dropped) { Set<String> r = new TreeSet<>(); for (BackupProfiles.Profile p : dropped) r.add(p.identity.toUpperCase(Locale.ROOT)); return r; }

    /**
     * Replace everything's owner-key guard (KeyBackups.dropped with #972's salvaged) beside every kind of kept entry (round
     * 1, F05): it never goes blind. A readable owner key stays guarded whatever sits beside it; a key in a kept entry is
     * guarded too, and with no profile ID beside it no backup can keep it, so the guard refuses (fail closed); a kept
     * entry with no key in it guards nothing, so Replace everything stays open once the readable keys are backed up.
     */
    private static void guardWithKept(File root) throws Exception {
        List<BackupProfiles.Profile> none = Collections.emptyList();
        List<BackupProfiles.Profile> holdsBoth = BackupProfiles.parse(list(item(A, OWNER, 0), item(L, LATER, 0)));
        // Nested past the backup reader's depth, with no ID: ScooterProfiles keeps it exactly (round 1, F05's trigger).
        String deep = "{\"identity\":\"" + OTHER + "\",\"role\":0,\"x\":[[[[[[[[[[1]]]]]]]]]]}", deepNoKey = "{\"x\":[[[[[[[[[[1]]]]]]]]]]}";
        String[][] rows = {
            // kept entry, owner keys a backup lacking them drops (sorted), owner keys a backup holding A and L still drops
            {"\"not a scooter\"", OWNER + "," + LATER, ""},
            {"{\"identity\":\"" + OTHER + "\",\"role\":0}", OTHER + "," + OWNER + "," + LATER, OTHER},
            {deep, OTHER + "," + OWNER + "," + LATER, OTHER},
            {deepNoKey, OWNER + "," + LATER, ""},
            {"{\"id\":\"" + B + "\",\"identity\":\"" + OTHER + "\",\"role\":5}", OWNER + "," + LATER, ""},
        };
        for (String[] row : rows) {
            Phone phone = phone(list(item(A, OWNER, 0), row[0], item(L, LATER, 0)));
            new ScooterProfiles(phone).save();
            String items = phone.items();
            check(ScooterProfiles.read(items).unreadable.size() == (row[0].contains("\"id\"") ? 0 : 1), "the saved list keeps what Volt can't read: " + row[0]);
            check(keys(KeyBackups.dropped(live(items), none)).equals(new TreeSet<>(Arrays.asList(row[1].split(",")))), "guard beside " + row[0] + ": " + keys(KeyBackups.dropped(live(items), none)));
            check(keys(KeyBackups.dropped(live(items), holdsBoth)).equals(row[2].isEmpty() ? new TreeSet<String>() : new TreeSet<>(Arrays.asList(row[2].split(",")))), "a backup holding both readable keys, beside " + row[0] + ": " + keys(KeyBackups.dropped(live(items), holdsBoth)));
        }
        // The whole list kept as one text entry (no reader could split it, or a number with no text form): every key in it stays guarded.
        for (String damaged : new String[]{"[" + item(A, OWNER, 0) + "," + item(L, LATER, 0), list(item(A, OWNER, 0), item(L, LATER, 0), "1e400")}) {
            Phone phone = phone(damaged);
            ScooterProfiles store = new ScooterProfiles(phone);
            store.create("New", OTHER, 0);
            String items = phone.items();
            Set<String> guarded = keys(KeyBackups.dropped(live(items), BackupProfiles.parse(list(item(A, OWNER, 0), item(L, LATER, 0)))));
            check(guarded.contains(OWNER) && guarded.contains(LATER), "keys in a list kept whole stay guarded even when the backup holds them: " + guarded);
        }
        // Through BackupArchive.plan: a phone whose readable owner key has a saved backup, beside a kept entry with no key, may be replaced; beside one with a key, it may not.
        for (String kept : new String[]{"\"not a scooter\"", "{\"identity\":\"" + OTHER + "\",\"role\":0}"}) {
            BackupTestStore phone = BackupArchiveTest.phone(new File(root, "guard-" + Math.abs(kept.hashCode())));
            String own = (String) phone.preferences().get("profiles").get("items");
            phone.put("profiles", "items", "[" + own.substring(1, own.length() - 1) + "," + kept + "]");
            byte[] complete = BackupTestStore.rich(new File(root, "rich-" + Math.abs(kept.hashCode()))).export(BackupTestStore.all());
            Map<String, Map<String, Object>> before = phone.preferences();
            boolean refused = false;
            try { BackupArchive.plan(phone, phone.stage(complete), BackupTestStore.all(), true, Collections.<String, String>emptyMap()); }
            catch (IOException guard) { refused = true; }
            check(refused == kept.contains("identity"), "Replace everything beside " + kept + (refused ? " refused" : " allowed"));
            if (refused) check(phone.preferences().equals(before), "the refusal wrote nothing");
        }
    }
}
