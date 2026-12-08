package com.jjricks.volt;

import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.util.*;

/**
 * KeyBackups (owner, 2026-11-13: no tap may lock a rider out of their own scooter): the fingerprint record a saved
 * backup leaves, how Forget reads it, and the Replace everything guard in BackupArchive.plan. Synthetic keys only.
 */
public final class KeyBackupsTest {
    private static int checks;
    private static void check(boolean ok, String message) { checks++; if (!ok) throw new AssertionError(message); }
    private interface Action { void run() throws Exception; }
    private static void rejects(Action action, String message) throws Exception {
        checks++; try { action.run(); } catch (IOException expected) { return; } throw new AssertionError(message);
    }
    private static final String ID = "c0000000-0000-4000-8000-00000000000c", KEY = "0123456789AB";

    public static void main(String[] args) throws Exception {
        record();
        dropped();
        File root = Files.createTempDirectory("volt-key-backups-").toFile();
        try { replaceGuard(root); } finally { AppDataArchive.deleteTree(root); }
        System.out.println("KeyBackupsTest: " + checks + " checks passed (fingerprints, saved-at reads, dropped owner keys, Replace everything guard)");
    }

    private static Map<String, Object> saved(String id, String identity, long at) {
        Map<String, Object> app = new HashMap<>();
        app.put(KeyBackups.key(id), KeyBackups.value(KeyBackups.fingerprint(id, identity), at));
        return app;
    }

    private static void record() {
        String fp = KeyBackups.fingerprint(ID, KEY);
        check(fp.matches("[0-9a-f]{16}") && fp.length() == KeyBackups.FINGERPRINT_DIGITS, "a fingerprint is 16 lower-case hex digits: " + fp);
        check(fp.equals(KeyBackups.fingerprint(ID, KEY)), "the same on every run");
        check(fp.equals(KeyBackups.fingerprint(ID, KEY.toLowerCase(Locale.ROOT))), "the key's case doesn't matter");
        check(!fp.contains(KEY) && !fp.toUpperCase(Locale.ROOT).contains(KEY), "the record never holds the key itself");
        check(!fp.equals(KeyBackups.fingerprint(ID, "0123456789AC")), "another key, another fingerprint");
        check(!fp.equals(KeyBackups.fingerprint("d0000000-0000-4000-8000-00000000000d", KEY)), "another profile, another fingerprint");
        check(KeyBackups.key(ID).equals("key_backup" + ID), "one app_settings key per profile");
        check(KeyBackups.value(fp, 42).equals(fp + "42"), "fingerprint, then the time saved");
        check(KeyBackups.guarded(0) && !KeyBackups.guarded(1), "owner profiles are guarded, shared ones aren't");

        check(KeyBackups.savedAt(saved(ID, KEY, 1763000000000L), ID, KEY) == 1763000000000L, "a backup of this key reads back its time");
        check(KeyBackups.savedAt(saved(ID, KEY, 1763000000000L), ID, "0123456789ab") == 1763000000000L, "case-insensitive key");
        check(KeyBackups.savedAt(saved(ID, KEY, 1763000000000L), ID, "0123456789AC") == 0, "a changed key needs a new backup");
        check(KeyBackups.savedAt(saved(ID, KEY, 5), "d0000000-0000-4000-8000-00000000000d", KEY) == 0, "another profile has no backup");
        check(KeyBackups.savedAt(new HashMap<>(), ID, KEY) == 0 && KeyBackups.savedAt(null, ID, KEY) == 0, "nothing saved, nothing read");
        check(KeyBackups.savedAt(saved(ID, KEY, 5), ID, "") == 0 && KeyBackups.savedAt(saved(ID, KEY, 5), ID, "not a key!!") == 0, "a profile without a key has no backup of it");
        Map<String, Object> damaged = new HashMap<>();
        String good = KeyBackups.fingerprint(ID, KEY);
        for (Object bad : new Object[]{"", "@", good, good + "@", good + "soon", good + "-", good.substring(1) + "12345", good + "99999999999999999999", 17L, true}) {
            damaged.put(KeyBackups.key(ID), bad);
            check(KeyBackups.savedAt(damaged, ID, KEY) == 0, "a damaged record reads as no backup: " + bad);
        }

        BackupProfiles.Profile owner = new BackupProfiles.Profile(ID, "Phone UT5", KEY, 0, "", "", "{}");
        BackupProfiles.Profile shared = new BackupProfiles.Profile("e0000000-0000-4000-8000-00000000000e", "Shared", "FEDCBA987654", 1, "", "", "{}");
        BackupProfiles.Profile blank = new BackupProfiles.Profile("f0000000-0000-4000-8000-00000000000f", "Spare", "", 0, "", "", "{}");
        Map<String, String> held = KeyBackups.held(Arrays.asList(owner, shared, blank));
        check(held.keySet().equals(new HashSet<>(Arrays.asList(KeyBackups.key(ID), KeyBackups.key(shared.id)))), "every configured profile in the backup is recorded, a blank one isn't: " + held.keySet());
        Map<String, Object> app = new HashMap<>();
        for (Map.Entry<String, String> e : held.entrySet()) app.put(e.getKey(), KeyBackups.value(e.getValue(), 42));
        check(KeyBackups.savedAt(app, ID, KEY) == 42 && KeyBackups.savedAt(app, shared.id, shared.identity) == 42, "what held records reads back");
    }

    private static Map<String, Map<String, Object>> live(String items) {
        Map<String, Map<String, Object>> live = new HashMap<>();
        Map<String, Object> profiles = new HashMap<>(); profiles.put("items", items); live.put("profiles", profiles);
        return live;
    }

    private static void dropped() throws Exception {
        String phone = "[" + BackupTestStore.profileItem(ID, "Phone UT5", KEY, "SERIAL-C") + ","
                + "{\"id\":\"e0000000-0000-4000-8000-00000000000e\",\"name\":\"Shared\",\"identity\":\"FEDCBA987654\",\"role\":1}]";
        List<BackupProfiles.Profile> none = Collections.emptyList();
        List<BackupProfiles.Profile> out = KeyBackups.dropped(live(phone), none);
        check(out.size() == 1 && out.get(0).id.equals(ID), "an owner key the backup lacks is dropped; a shared one isn't counted");
        List<BackupProfiles.Profile> sameId = BackupProfiles.parse("[{\"id\":\"" + ID + "\",\"name\":\"Other name\",\"identity\":\"0123456789ab\",\"role\":0}]");
        check(KeyBackups.dropped(live(phone), sameId).isEmpty(), "the backup holding the same owner key for the same profile keeps it");
        List<BackupProfiles.Profile> sameSerial = BackupProfiles.parse("[{\"id\":\"x1\",\"identity\":\"0123456789AB\",\"role\":0,\"serial\":\"serial-c\"}]");
        check(KeyBackups.dropped(live(phone), sameSerial).isEmpty(), "or for the same scooter under another profile (same serial)");
        // A NAVEE account's scooters share one key; Volt can't use a key saved under another scooter's profile.
        List<BackupProfiles.Profile> otherScooter = BackupProfiles.parse("[{\"id\":\"x1\",\"name\":\"Other name\",\"identity\":\"0123456789ab\",\"role\":0,\"serial\":\"SERIAL-D\"}]");
        check(KeyBackups.dropped(live(phone), otherScooter).size() == 1, "the same key held only for another scooter doesn't keep this one");
        List<BackupProfiles.Profile> unknownScooter = BackupProfiles.parse("[{\"id\":\"x1\",\"identity\":\"0123456789ab\",\"role\":0}]");
        check(KeyBackups.dropped(live(phone), unknownScooter).size() == 1, "nor for a profile that can't be told to be this scooter");
        // A backup made before its phone learned the serial still names the scooter by address.
        List<BackupProfiles.Profile> sameAddress = BackupProfiles.parse("[{\"id\":\"x1\",\"identity\":\"0123456789ab\",\"role\":0,\"mac\":\"02:00:00:00:00:C0\"}]");
        check(KeyBackups.dropped(live(phone), sameAddress).isEmpty(), "the same address with no serial yet keeps it");
        List<BackupProfiles.Profile> addressOtherSerial = BackupProfiles.parse("[{\"id\":\"x1\",\"identity\":\"0123456789ab\",\"role\":0,\"mac\":\"02:00:00:00:00:c0\",\"serial\":\"SERIAL-D\"}]");
        check(KeyBackups.dropped(live(phone), addressOtherSerial).size() == 1, "but not when the serials disagree");
        List<BackupProfiles.Profile> asShared = BackupProfiles.parse("[{\"id\":\"" + ID + "\",\"identity\":\"0123456789AB\",\"role\":1}]");
        check(KeyBackups.dropped(live(phone), asShared).size() == 1, "the key held only as a shared profile still loses the owner's access");
        // The guard fails closed on what the backup reader can't read (B3-B5): Volt's own reader (org.json, lenient) may
        // still use an owner key there. Entries it can parse are read as it reads them (root-level id, identity, role via
        // optInt); a key in text no reader can parse is an owner key no backup keeps (#972 r1 F05).
        check(KeyBackups.dropped(live("[{broken"), none).isEmpty(), "B3: unreadable saved scooters with no key in them: Replace everything stays the way out");
        // A fully unparseable list (cut short): every key in it is guarded, with no ID, and no backup keeps it.
        String cut = "[" + BackupTestStore.profileItem(ID, "Phone UT5", KEY, "SERIAL-C") + ",{\"id\":\"d9\",\"identity\":\"0123456789AD\",\"role\":0,\"na";
        List<BackupProfiles.Profile> torn = KeyBackups.dropped(live(cut), none);
        check(torn.size() == 2 && torn.get(0).identity.equals(KEY) && torn.get(1).identity.equals("0123456789AD") && torn.get(0).id.isEmpty() && torn.get(1).id.isEmpty() && torn.get(1).role == 0,
                "B3: a list no reader can parse: both keys in it are guarded as owner keys with no ID: " + torn.size());
        check(KeyBackups.dropped(live(cut), BackupProfiles.parse("[{\"id\":\"d9\",\"identity\":\"0123456789ad\",\"role\":0}," + BackupTestStore.profileItem(ID, "Other name", KEY, "SERIAL-C") + "]")).size() == 2,
                "B3: unparseable keys fail closed: even a backup holding the same keys doesn't keep them (which scooter can't be told)");
        check(KeyBackups.dropped(live("[{\"identity\":\"0123456789AE\",\"role\":1,"), none).size() == 1, "B3: unparseable text: even a key marked shared counts (fail closed)");
        // Round 1: a brace in a name. The entry is skipped by the backup reader (lastConnected as text) but read by Volt's.
        String braced = "[" + BackupTestStore.profileItem(ID, "Phone UT5", KEY, "SERIAL-C")
                + ",{\"id\":\"d4\",\"name\":\"Bob {fast}\",\"identity\":\"0123456789AF\",\"role\":0,\"lastConnected\":\"soon\"}]";
        List<BackupProfiles.Profile> b = KeyBackups.dropped(live(braced), none);
        check(b.size() == 2 && b.get(1).id.equals("d4") && b.get(1).identity.equals("0123456789AF"), "round 1: a brace before the key in a name keeps the entry's own ID: " + b.size());
        check(KeyBackups.dropped(live(braced), BackupProfiles.parse("[{\"id\":\"d4\",\"identity\":\"0123456789AF\",\"role\":0}," + BackupTestStore.profileItem(ID, "Phone UT5", KEY, "SERIAL-C") + "]")).isEmpty(),
                "round 1: so the backup holding it under that ID keeps it (a safe restore isn't refused)");
        String spoof = "[{\"id\":\"d6\",\"name\":\"x {\\\"id\\\":\\\"spoof\\\",\\\"role\\\":1}\",\"identity\":\"0123456789B0\",\"role\":0,\"lastConnected\":\"soon\"}]";
        List<BackupProfiles.Profile> sp = KeyBackups.dropped(live(spoof), none);
        check(sp.size() == 1 && sp.get(0).id.equals("d6") && sp.get(0).role == 0, "round 1: an id and a shared role written inside a name are text, not the entry's: " + sp.size());
        check(KeyBackups.dropped(live(spoof), BackupProfiles.parse("[{\"id\":\"spoof\",\"identity\":\"0123456789B0\",\"role\":0}]")).size() == 1,
                "round 1: a backup under the ID in the name doesn't keep it");
        // Round 1: a role nested in another field is no role: the entry's key is an owner key.
        String nested = "[{\"id\":\"d7\",\"identity\":\"0123456789B1\",\"extra\":{\"role\":1},\"lastConnected\":\"soon\"}]";
        List<BackupProfiles.Profile> n = KeyBackups.dropped(live(nested), none);
        check(n.size() == 1 && n.get(0).id.equals("d7") && n.get(0).role == 0, "round 1: a nested role 1 never hides an owner key: " + n.size());
        // Round 1: a role stored as text "1" is a shared key, as ScooterProfiles' optInt reads it; "0" an owner key.
        check(KeyBackups.dropped(live("[{\"id\":\"d8\",\"identity\":\"0123456789B2\",\"role\":\"1\"}]"), none).isEmpty(), "a role \"1\" as text: shared, not guarded");
        check(KeyBackups.dropped(live("[{\"id\":\"d8\",\"identity\":\"0123456789B2\",\"role\":\"0\"}]"), none).size() == 1, "a role \"0\" as text: an owner key, guarded");
        // An entry Volt's reader can parse but that has no ID (ScooterProfiles can't load it): its key fails closed.
        List<BackupProfiles.Profile> noId = KeyBackups.dropped(live("[{\"identity\":\"0123456789AE\",\"role\":0}]"), none);
        check(noId.size() == 1 && noId.get(0).id.isEmpty(), "an entry with no ID: its key is guarded with none");
        check(KeyBackups.dropped(live("[{\"identity\":\"0123456789AE\",\"role\":0}]"), BackupProfiles.parse("[{\"id\":\"x1\",\"identity\":\"0123456789AE\",\"role\":0}]")).size() == 1,
                "and no backup keeps a key with no ID");
        Map<String, Map<String, Object>> number = live(null); number.get("profiles").put("items", 7);
        check(KeyBackups.dropped(number, none).isEmpty(), "B4: a list that isn't text holds no key");
        String damaged = "[{\"id\":\"d1\",\"identity\":\"not a key\",\"role\":0}," + BackupTestStore.profileItem(ID, "Phone UT5", KEY, "SERIAL-C")
                + ",{\"id\":7},{\"id\":\"d2\",\"role\":5}]";
        List<BackupProfiles.Profile> left = KeyBackups.dropped(live(damaged), none);
        check(left.size() == 1 && left.get(0).id.equals(ID), "B5: a damaged saved scooter with no key beside an owner key leaves that key guarded: " + left.size());
        String lenient = "[" + BackupTestStore.profileItem(ID, "Phone UT5", KEY, "SERIAL-C") + ",{\"id\":\"d3\",\"identity\":\"0123456789AC\",\"role\":0,\"lastConnected\":\"soon\"}]";
        List<BackupProfiles.Profile> both = KeyBackups.dropped(live(lenient), none);
        check(both.size() == 2 && both.get(1).id.equals("d3") && both.get(1).identity.equals("0123456789AC"),
                "B5: an owner key in an entry only Volt's lenient reader reads is guarded too (it was silently dropped): " + both.size());
        rejects(() -> BackupProfiles.parse(damaged), "a backup's own list is still read strictly");
        check(KeyBackups.dropped(new HashMap<>(), none).isEmpty() && KeyBackups.dropped(null, none).isEmpty() && KeyBackups.dropped(live(null), none).isEmpty(),
                "B1: no saved scooters, nothing dropped");
        check(KeyBackups.dropped(live("[]"), none).isEmpty(), "B2: an empty list, nothing dropped");
    }

    /** BackupArchive.plan: Replace everything with a backup lacking this phone's owner key needs a backup of it saved here. */
    private static void replaceGuard(File root) throws Exception {
        BackupTestStore source = BackupTestStore.rich(new File(root, "source"));
        byte[] complete = source.export(BackupTestStore.all());
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "phone"));
        // BackupArchiveTest's phone saved a backup of its owner key; this one never did.
        Map<String, Map<String, Object>> unsaved = phone.preferences();
        check(unsaved.get("app_settings").remove(KeyBackups.key(BackupArchiveTest.C)) != null, "the fixture phone records its backup");
        phone.preferences(unsaved);
        Map<String, Map<String, Object>> before = phone.preferences();
        BackupArchive.Prepared prepared = phone.stage(complete);
        rejects(() -> BackupArchive.plan(phone, prepared, BackupTestStore.all(), true, Collections.emptyMap()),
                "Replace everything refuses to drop an owner key no backup on this phone holds");
        check(phone.preferences().equals(before), "the refused review changed nothing");
        check(KeyBackups.savedAt(BackupArchiveTest.phone(new File(root, "fixture")).preferences().get("app_settings"), BackupArchiveTest.C, "0123456789AB") == 1749000000000L,
                "BackupArchiveTest's spelled-out record is what KeyBackups writes");
        try { BackupArchive.plan(phone, prepared, BackupTestStore.all(), true, Collections.emptyMap()); }
        catch (BackupException refused) { check(String.valueOf(refused.getMessage()).contains("owner key"), "the refusal says why: " + refused.getMessage()); }

        Map<String, Map<String, Object>> marked = phone.preferences();
        marked.get("app_settings").put(KeyBackups.key(BackupArchiveTest.C), KeyBackups.value(KeyBackups.fingerprint(BackupArchiveTest.C, "0123456789AB"), 1763000000000L));
        phone.preferences(marked);
        BackupArchive.Plan plan = BackupArchive.plan(phone, phone.stage(complete), BackupTestStore.all(), true, Collections.emptyMap());
        check(plan.replace, "with a backup of it saved here, Replace everything can be reviewed");
        BackupTransaction.apply(phone, plan);
        Map<String, Object> app = phone.preferences().get("app_settings");
        check(app.containsKey(KeyBackups.key(BackupArchiveTest.C)), "the record is this phone's own: Replace everything keeps it");

        // B3/B5 through the real plan: this phone's list can't be read (cut short, or one entry only Volt's lenient reader
        // reads) and holds an owner key nothing saved: Replace everything is refused before anything is planned, and
        // nothing changes. With a backup of that key saved here, it can be reviewed.
        String extra = "{\"id\":\"d3\",\"identity\":\"0123456789AC\",\"role\":0,\"lastConnected\":\"soon\"}";
        String ownItem = BackupTestStore.profileItem(BackupArchiveTest.C, "Phone UT5", "0123456789AB", "SERIAL-C");
        for (String items : new String[]{"[" + ownItem + "," + extra.substring(0, 50), "[" + ownItem + "," + extra + "]"}) {
            BackupTestStore damagedPhone = BackupArchiveTest.phone(new File(root, "damaged-" + items.length()));
            Map<String, Map<String, Object>> prefs = damagedPhone.preferences();
            prefs.get("profiles").put("items", items);
            damagedPhone.preferences(prefs);
            Map<String, Map<String, Object>> was = damagedPhone.preferences();
            BackupArchive.Prepared staged = damagedPhone.stage(complete);
            rejects(() -> BackupArchive.plan(damagedPhone, staged, BackupTestStore.all(), true, Collections.emptyMap()),
                    "Replace everything refuses to drop an owner key in a list it can't read: " + items.length());
            try { BackupArchive.plan(damagedPhone, staged, BackupTestStore.all(), true, Collections.emptyMap()); }
            catch (BackupException refused) { check(String.valueOf(refused.getMessage()).contains("owner key"), "it says why: " + refused.getMessage()); }
            check(damagedPhone.preferences().equals(was), "the refused review changed nothing");
            Map<String, Map<String, Object>> saved = damagedPhone.preferences();
            saved.get("app_settings").put(KeyBackups.key("d3"), KeyBackups.value(KeyBackups.fingerprint("d3", "0123456789AC"), 1763000000000L));
            damagedPhone.preferences(saved);
            if (items.endsWith("]"))
                check(BackupArchive.plan(damagedPhone, damagedPhone.stage(complete), BackupTestStore.all(), true, Collections.emptyMap()).replace,
                        "with a backup of that key saved here, Replace everything repairs the list: " + items.length());
            else rejects(() -> BackupArchive.plan(damagedPhone, damagedPhone.stage(complete), BackupTestStore.all(), true, Collections.emptyMap()),
                    "a list no reader can parse: its keys fail closed even with a saved backup under an ID: " + items.length());
        }

        // The same phone replaced with a backup that holds its own key needs nothing more.
        BackupTestStore self = BackupArchiveTest.phone(new File(root, "self"));
        byte[] own = self.export(BackupTestStore.all());
        check(BackupArchive.plan(self, self.stage(own), BackupTestStore.all(), true, Collections.emptyMap()).replace, "a backup holding this phone's owner key replaces freely");
    }
}
