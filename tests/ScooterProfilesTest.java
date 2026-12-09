package com.jjricks.volt;

import android.content.Context;
import android.content.SharedPreferences;
import java.io.File;
import java.lang.reflect.Method;
import java.nio.file.Files;
import java.util.*;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Saved scooters Volt can't read (design A, 2.0.8; work/volt-2-0-8/A6-DESIGN.md): "hold, then set aside". The owner's rule:
 * no path may drop an owner key without a saved backup. Before 2.0.8 the loader stopped at the first entry it couldn't
 * read and the next save deleted it and every scooter after it, owner keys included. Now Volt writes the list only when
 * the stored list and the list written are both clean (BackupProfiles.parse(items, true)); while it is held every
 * change lasts the session only, and Set aside moves the unreadable text byte for byte to profiles.unreadable.
 * One case per row of the doc's decision tables, per damage kind (J K R U N D L W) at the first, middle and last place.
 * Synthetic keys only.
 */
public final class ScooterProfilesTest {
    private static int checks;
    private static void check(boolean ok, String message) { checks++; if (!ok) throw new AssertionError(message); }
    private interface Action { void run() throws Exception; }
    private static void throwsHeld(Action action, String message) throws Exception {
        checks++;
        try { action.run(); } catch (ScooterProfiles.Held expected) { return; }
        throw new AssertionError(message);
    }

    static final String KEY_A = "0123456789AB", LATER = "FEDCBA987654", KEY_B = "A1B2C3D4E5F6", KEY_K = "C0FFEE123456", KEY_U = "B0B0B0B0B0B0";
    static final String A = "a0000000-0000-4000-8000-00000000000a", L = "f0000000-0000-4000-8000-00000000000f";

    public static void main(String[] args) throws Exception {
        String iosModels = args.length > 0 ? args[0] : null;
        cleanUnchanged();
        for (Kind kind : kinds()) for (String where : new String[]{"first", "middle", "last"}) for (String bad : kind.samples) damaged(kind, where, bad);
        veryDeep();
        twoAsides();
        importHeld();
        importAtLimit();
        setupChecksFirst();
        releaseHeld();
        randomCleanWrites();
        writerBounds(iosModels);
        guardText();
        File root = Files.createTempDirectory("volt-scooter-profiles-").toFile();
        try { backUpHeld(root); modelEvidenceBackUp(root); mergeHeld(root); replaceGuard(root); }
        finally { AppDataArchive.deleteTree(root); }
        System.out.println("ScooterProfilesTest: " + checks + " checks passed (held lists, set aside, Back up's view, the Replace guard, writer bounds)");
    }

    // ---- A phone's preference files, in memory ----------------------------------------------------------------------

    static final class Prefs implements SharedPreferences {
        final Map<String, Object> values = new HashMap<>();
        boolean failCommit;
        public boolean getBoolean(String key, boolean fallback) { Object v = values.get(key); return v instanceof Boolean ? (Boolean) v : fallback; }
        public String getString(String key, String fallback) { Object v = values.get(key); if (v != null && !(v instanceof String)) throw new ClassCastException(key); return v == null ? fallback : (String) v; }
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
                public boolean commit() { if (failCommit) return false; for (String k : removed) values.remove(k); values.putAll(pending); return true; }
            };
        }
    }
    static final class Phone extends Context {
        final Map<String, Prefs> files = new HashMap<>();
        public SharedPreferences getSharedPreferences(String name, int mode) { return files.computeIfAbsent(name, n -> new Prefs()); }
        Prefs profiles() { return (Prefs) getSharedPreferences("profiles", MODE_PRIVATE); }
        String items() { return (String) profiles().values.get("items"); }
        String unreadable() { return (String) profiles().values.get(ScooterProfiles.UNREADABLE); }
        Phone items(String items) { profiles().values.put("items", items); profiles().values.put("legacy_migrated", true); return this; }
    }
    static Phone phone(String items) { return new Phone().items(items); }

    static String item(String id, String identity, int role) {
        return "{\"id\":\"" + id + "\",\"name\":\"Synthetic " + id.charAt(0) + "\",\"identity\":\"" + identity + "\",\"role\":" + role
                + ",\"mac\":\"02:00:00:00:00:0" + id.charAt(0) + "\",\"serial\":\"\",\"lastConnected\":5,\"key_route\":\"typed\"}";
    }
    static String list(String... entries) { return "[" + String.join(",", entries) + "]"; }
    static List<String> ids(List<ScooterProfiles.Profile> profiles) { List<String> r = new ArrayList<>(); for (ScooterProfiles.Profile p : profiles) r.add(p.id); return r; }

    // ---- Kinds of damage (A6-DESIGN.md, section 0) -------------------------------------------------------------------

    static final class Kind {
        final String name; final String[] samples; final boolean othersRead, wholeAside;
        Kind(String name, boolean othersRead, boolean wholeAside, String... samples) { this.name = name; this.othersRead = othersRead; this.wholeAside = wholeAside; this.samples = samples; }
    }
    static String deep(int levels) { StringBuilder b = new StringBuilder(); for (int i = 0; i < levels; i++) b.append('['); b.append('1'); for (int i = 0; i < levels; i++) b.append(']'); return b.toString(); }
    static List<Kind> kinds() {
        return Arrays.asList(
            new Kind("J", true, false, "\"x\"", "5", "null", "[]", "{}", "true"),
            new Kind("K", true, false, "{\"identity\":\"" + KEY_K + "\",\"role\":0}", "{\"name\":\"no id\",\"identity\":\"" + KEY_K + "\"}"),
            new Kind("R", true, false, "{\"id\":\"r1\",\"identity\":\"" + KEY_K + "\",\"role\":\"x\"}", "{\"id\":\"r2\",\"identity\":\"" + KEY_K + "\",\"role\":5}",
                    "{\"id\":\"r3\",\"identity\":5}", "{\"id\":\"r4\",\"identity\":\"" + KEY_K + "\",\"lastConnected\":\"abc\"}", "{\"id\":\"r5\",\"name\":null,\"identity\":\"" + KEY_K + "\"}",
                    "{\"id\":5,\"identity\":\"" + KEY_K + "\"}", "{\"id\":\"r7\",\"identity\":\"" + KEY_K + "\",\"fw_meter\":\"01234567890123456\"}",
                    "{\"id\":\"r8\",\"identity\":\"" + KEY_K + "\",\"owner_model\":\"" + repeat('M', 41) + "\"}", "{\"id\":\"r9\",\"identity\":\"" + KEY_K + "\",\"key_route\":\"Typed\"}"),
            // U: a second entry under A's ID, with another key.
            new Kind("U", true, false, "{\"id\":\"" + A + "\",\"identity\":\"" + KEY_U + "\",\"role\":0}"),
            new Kind("N", true, true, "1e400", "{\"id\":\"n2\",\"identity\":\"" + KEY_K + "\",\"x\":NaN}", "{\"id\":\"n3\",\"identity\":\"" + KEY_K + "\",\"x\":[1e999]}"),
            new Kind("D", true, false, "{\"id\":\"d1\",\"identity\":\"" + KEY_K + "\",\"role\":0,\"x\":" + deep(9) + "}", "{\"id\":\"d2\",\"identity\":\"" + KEY_K + "\",\"x\":" + deep(40) + "}"),
            new Kind("L", true, true, "{'id':'l1','identity':'" + KEY_K + "','role':0}", "{id:l2,identity:" + KEY_K + "}"),
            new Kind("W", false, true, "]", "{\"a\":1", "not json"));
    }
    static String repeat(char c, int n) { char[] a = new char[n]; Arrays.fill(a, c); return new String(a); }
    /** The damaged sample among A and L (L holds the owner key saved last). U's duplicate always comes after A. W breaks the list itself. */
    static String placed(Kind kind, String where, String bad) {
        String a = item(A, KEY_A, 0), l = item(L, LATER, 0);
        if (kind.name.equals("W")) {
            String whole = list(a, l);
            return bad.equals("]") ? whole.substring(0, whole.length() - 4) : bad.equals("not json") ? "not json " + whole : "{\"a\":1," + whole.substring(1);
        }
        if (kind.name.equals("U")) return where.equals("first") ? list(a, bad, l) : where.equals("middle") ? list(a, bad, l) : list(a, l, bad);
        return where.equals("first") ? list(bad, a, l) : where.equals("middle") ? list(a, bad, l) : list(a, l, bad);
    }

    // ---- Rows of the decision tables -------------------------------------------------------------------------------

    /** Regression: a clean list reads, saves and reloads byte for byte as Volt writes it; not held; nothing set aside. */
    private static void cleanUnchanged() throws Exception {
        String full = "{\"id\":\"" + A + "\",\"name\":\"Mine\",\"identity\":\"" + KEY_A + "\",\"role\":1,\"mac\":\"02:00:00:00:00:0A\",\"serial\":\"N1234X\",\"lastConnected\":77,"
                + "\"pid_advertised\":\"1234\",\"pid_advertised_wall\":88,\"name_default\":true,\"fw_meter\":\"m1\",\"fw_controller\":\"c1\",\"fw_bms\":\"b1\",\"fw_screen\":\"s1\",\"fw_uwb\":\"u1\",\"fw_wall\":99,"
                + "\"owner_model\":\"UT5 MAX\",\"key_route\":\"typed\",\"pushes_seen\":true}";
        String items = list(full, item(L, LATER, 0));
        Phone phone = phone(items);
        ScooterProfiles store = new ScooterProfiles(phone);
        check(!store.held() && ids(store.all()).equals(Arrays.asList(A, L)), "a clean list reads whole and isn't held");
        ScooterProfiles.Profile p = store.all().get(0);
        check(p.name.equals("Mine") && p.identity.equals(KEY_A) && p.role == 1 && p.serial.equals("N1234X") && p.lastConnected == 77 && p.advertisedPid.equals("1234")
                && p.advertisedPidWall == 88 && p.nameDefault && p.fwMeter.equals("m1") && p.fwUwb.equals("u1") && p.fwWall == 99 && p.ownerModel.equals("UT5 MAX")
                && p.keyRoute.equals("typed") && p.pushesSeen, "every saved field reads as before");
        store.save();
        String once = phone.items();
        check(ScooterProfiles.clean(once), "Volt's own writing is clean");
        new ScooterProfiles(phone).save();
        check(once.equals(phone.items()), "load, save and reload change nothing more");
        check(phone.unreadable() == null, "a clean list sets nothing aside");
        String[] same = ScooterProfiles.setAside(once, null);
        check(same[0].equals(once) && same[1] == null, "Set aside leaves a clean list as it is");
        for (String blank : new String[]{null, "", "  ", "[]"}) check(ScooterProfiles.clean(blank) && !ScooterProfiles.read(blank).held, "blank, missing and [] are clean: " + blank);
        ScooterProfiles.Profile bare = ScooterProfiles.read("[{\"id\":\"x\"}]").profiles.get(0);
        check(bare.name.equals("UT5 MAX") && bare.identity.isEmpty() && bare.role == 0 && bare.keyRoute.isEmpty(), "missing fields keep their defaults");
        // A clean list Volt changes is written: create, rename, forget.
        Phone fresh = phone("[]");
        ScooterProfiles s = new ScooterProfiles(fresh);
        ScooterProfiles.Profile made = s.createMade(UUID.randomUUID().toString(), "", KEY_B);
        check(s.saveNow() && fresh.items().contains(KEY_B), "a new scooter on a clean list is saved");
        made.name = "Renamed"; s.update(made);
        check(fresh.items().contains("Renamed"), "a rename on a clean list is saved");
        check(s.remove(made.id) && !fresh.items().contains(KEY_B), "Forget on a clean list removes it");
        // The legacy migration still runs for an empty, never-migrated list, and never over a held one.
        Phone legacy = new Phone();
        ((Prefs) legacy.getSharedPreferences("scooter", 0)).values.put("identity", KEY_A);
        new ScooterProfiles(legacy);
        check(legacy.items() != null && legacy.items().contains(KEY_A), "the pre-profile setup migrates into an empty list");
        Phone legacyHeld = new Phone(); legacyHeld.profiles().values.put("items", "not json");
        ((Prefs) legacyHeld.getSharedPreferences("scooter", 0)).values.put("identity", KEY_A);
        new ScooterProfiles(legacyHeld);
        check("not json".equals(legacyHeld.items()), "the migration never overwrites a held list (A2)");
    }

    /** One damaged list: start, every write refused byte for byte, Set aside's invariants, then Volt works normally. */
    private static void damaged(Kind kind, String where, String bad) throws Exception {
        String items = placed(kind, where, bad), label = kind.name + " " + where + " " + bad;
        // Start (A1): never throws, others read, held.
        ScooterProfiles.Stored read = ScooterProfiles.read(items);
        check(read.held && ScooterProfiles.held(items), label + ": held");
        if (kind.othersRead) check(ids(read.profiles).containsAll(Arrays.asList(A, L)) && ids(read.profiles).indexOf(A) < ids(read.profiles).indexOf(L), label + ": the others are read, in order: " + ids(read.profiles));
        else check(read.profiles.isEmpty(), label + ": nothing read from text that isn't a list");
        if (kind.name.equals("U")) {
            check(Collections.frequency(ids(read.profiles), A) == 1 && read.profiles.get(0).identity.equals(KEY_A), label + ": the first of a duplicate ID is read, the second isn't");
        }
        Phone phone = phone(items);
        ScooterProfiles store = new ScooterProfiles(phone);
        check(store.held(), label + ": the store is held");
        check(ids(store.all()).equals(ids(read.profiles)), label + ": the service sees what was read");
        // hasConfiguredProfile reads through read(): configured scooters count, W counts none.
        boolean configured = false; for (ScooterProfiles.Profile p : read.profiles) configured |= p.configured();
        check(configured == kind.othersRead, label + ": hasConfiguredProfile counts the readable scooters");
        // Connect, rename, model answer (A3): kept for the session only.
        if (!store.all().isEmpty()) {
            ScooterProfiles.Profile p = store.all().get(0);
            for (ScooterProfiles.Profile q : store.all()) if (q.id.equals(A)) p = q;
            p.name = "Session"; p.mac = "02:11:22:33:44:55"; p.serial = "N0000X"; p.ownerModel = "UT5 Max"; store.update(p); store.save();
            check(p.name.equals("Session") && store.all().contains(p), label + ": the change shows this session");
        }
        check(items.equals(phone.items()), label + ": update and save leave the stored text byte for byte");
        check(!store.saveNow() && items.equals(phone.items()), label + ": saveNow reports false and writes nothing");
        // Add a scooter, a made key, owner import (A4, A8): refused before anything is added.
        int before = store.all().size();
        throwsHeld(() -> store.create("New", KEY_B, 0), label + ": create refused");
        throwsHeld(() -> store.createMade(UUID.randomUUID().toString(), "", KEY_B), label + ": a made key refused");
        throwsHeld(() -> store.createWithRecord(UUID.randomUUID().toString(), "", KEY_B, 0, KeyRoute.UNKNOWN), label + ": a setup key refused");
        throwsHeld(() -> store.createForOwnerImport(UUID.randomUUID().toString(), "", KEY_B, 0), label + ": owner import refused (Held, not an IllegalArgumentException)");
        check(store.all().size() == before && items.equals(phone.items()), label + ": no key exists only in memory, nothing written");
        // Forget (A5): refused, nothing removed.
        if (!store.all().isEmpty()) check(!store.remove(store.all().get(0).id) && store.all().size() == before, label + ": Forget refused");
        check(items.equals(phone.items()) && phone.unreadable() == null, label + ": still byte for byte after every refused write");

        // Set aside (A4): pure, every byte kept, items clean, idempotent, the later key kept.
        String[] aside = ScooterProfiles.setAside(items, null);
        check(ScooterProfiles.clean(aside[0]) && BackupProfiles.parse(aside[0], true) != null, label + ": items after Set aside restore by the backup rule");
        check(aside[1] != null && BackupJson.parse(aside[1], 2) instanceof List, label + ": unreadable is a strict JSON list of strings");
        List<String> texts = ScooterProfiles.unreadableTexts(aside[1]);
        everyByteKept(items, aside[0], texts, label);
        check(aside[0].contains(LATER) || texts.stream().anyMatch(t -> t.contains(LATER)), label + ": the later owner key is in items or set aside");
        check(aside[0].contains(KEY_A) || texts.stream().anyMatch(t -> t.contains(KEY_A)), label + ": the first owner key is in items or set aside");
        if (bad.contains(KEY_K)) check(aside[0].contains(KEY_K) || texts.stream().anyMatch(t -> t.contains(KEY_K)), label + ": the damaged entry's key is kept");
        if (kind.name.equals("U")) check(texts.stream().anyMatch(t -> t.contains(KEY_U)) && !aside[0].contains(KEY_U), label + ": the duplicate's key goes aside");
        if (kind.wholeAside) check(texts.contains(items), label + ": a list that can't be split strictly goes aside whole");
        String[] again = ScooterProfiles.setAside(aside[0], aside[1]);
        check(again[0].equals(aside[0]) && again[1].equals(aside[1]), label + ": a second Set aside changes nothing");
        check(!ScooterProfiles.read(aside[0]).held, label + ": the list after Set aside isn't held");

        // On the phone: one commit, then Volt works normally, with this session's change saved.
        check(store.setAside() && !store.held(), label + ": Set aside on the phone");
        check(phone.unreadable().equals(aside[1]), label + ": profiles.unreadable holds exactly the text set aside");
        check(ScooterProfiles.clean(phone.items()), label + ": the stored list is clean");
        if (kind.othersRead) check(phone.items().contains("Session"), label + ": this session's change is saved once the list is clean");
        ScooterProfiles.Profile added = store.createMade(UUID.randomUUID().toString(), "", KEY_B);
        check(store.saveNow() && phone.items().contains(KEY_B), label + ": a new scooter is saved after Set aside");
        check(store.remove(added.id) && !phone.items().contains(KEY_B), label + ": Forget works after Set aside");
        check(phone.unreadable().equals(aside[1]), label + ": the set-aside text is never touched by later writes");
        ScooterProfiles reloaded = new ScooterProfiles(phone);
        check(!reloaded.held() && ids(reloaded.all()).equals(ids(store.all())), label + ": a restart reads the clean list");
        // A failed commit changes nothing and stays held.
        Phone failing = phone(items); failing.profiles().failCommit = true;
        ScooterProfiles failed = new ScooterProfiles(failing);
        check(!failed.setAside() && failed.held() && items.equals(failing.items()) && failing.unreadable() == null, label + ": a failed Set aside changes nothing");
    }

    /** Every byte of the stored text is in items (an entry clean as stored, written by Volt) or set aside as stored. */
    private static void everyByteKept(String stored, String items, List<String> aside, String label) throws Exception {
        if (aside.contains(stored)) { checks++; return; }
        List<String> elements = BackupJson.elements(stored, 64);
        for (String element : elements) {
            boolean inItems = false;
            if (ScooterProfiles.clean("[" + element + "]")) {
                List<ScooterProfiles.Profile> one = ScooterProfiles.read("[" + element + "]").profiles;
                inItems = one.size() == 1 && items.contains(ScooterProfiles.entry(one.get(0)).toString());
            }
            check(inItems || aside.contains(element), label + ": element kept, in items or set aside byte for byte: " + element);
        }
    }

    /** A text nested far past the reader's limit: no crash at start, nothing read, held; Set aside keeps it whole. */
    private static void veryDeep() throws Exception {
        String items = list(item(A, KEY_A, 0), "{\"id\":\"deep\",\"x\":" + deep(10000) + "}", item(L, LATER, 0));
        ScooterProfiles.Stored read = ScooterProfiles.read(items);
        check(read.held && read.profiles.isEmpty(), "a 10,000-deep text reads nothing and is held, without a crash");
        ScooterProfiles store = new ScooterProfiles(phone(items));
        check(store.held(), "a 10,000-deep text never crashes a start");
        String[] aside = ScooterProfiles.setAside(items, null);
        check(aside[0].equals("[]") && ScooterProfiles.unreadableTexts(aside[1]).equals(Collections.singletonList(items)), "Set aside keeps the deep text whole");
        check(ScooterProfiles.depth(items) == 10002 && ScooterProfiles.depth("['[[[[',{\"a\":\"]]]\"}]") == 2, "the depth scan skips quoted text");
        // Just past the reader's limit, and a deep entry within it.
        // An element n deep sits n + 1 deep in its list.
        check(ScooterProfiles.read(list(item(A, KEY_A, 0), deep(ScooterProfiles.MAX_READ_DEPTH - 1))).profiles.size() == 1, "an entry within the limit leaves the others read");
        check(ScooterProfiles.read(list(item(A, KEY_A, 0), deep(ScooterProfiles.MAX_READ_DEPTH - 1))).held, "and the list is held");
        check(ScooterProfiles.read(list(item(A, KEY_A, 0), deep(ScooterProfiles.MAX_READ_DEPTH))).profiles.isEmpty(), "past the limit nothing is read");
        // Stored as another type than text: held, never a crash.
        Phone wrong = new Phone(); wrong.profiles().values.put("items", 5);
        check(new ScooterProfiles(wrong).held(), "items stored as a number is held");
    }

    /** A second Set aside after new damage adds to the earlier text; a damaged unreadable value is kept whole. */
    private static void twoAsides() throws Exception {
        String first = list(item(A, KEY_A, 0), "\"x\"");
        String[] one = ScooterProfiles.setAside(first, null);
        String second = one[0].substring(0, one[0].length() - 1) + ",{\"identity\":\"" + KEY_K + "\"}]";
        String[] two = ScooterProfiles.setAside(second, one[1]);
        check(ScooterProfiles.unreadableTexts(two[1]).equals(Arrays.asList("\"x\"", "{\"identity\":\"" + KEY_K + "\"}")), "a later Set aside keeps the earlier text first: " + two[1]);
        check(ScooterProfiles.unreadableTexts("{broken").equals(Collections.singletonList("{broken")), "a damaged unreadable value counts as one text");
        check(ScooterProfiles.unreadableTexts("[]").isEmpty() && ScooterProfiles.unreadableTexts(null).isEmpty(), "an empty list sets nothing aside");
        String[] three = ScooterProfiles.setAside(second, "{broken");
        check(ScooterProfiles.unreadableTexts(three[1]).get(0).equals("{broken"), "a damaged earlier value is kept as one string");
    }

    /**
     * Owner import while held (#993 r1): Held, not an IllegalArgumentException, and the import waits before it ends any
     * link (F10). Only a held list keeps a refused file: a permanent refusal (the scooter removed, no longer matching,
     * unavailable) deletes it as before 2.0.8 (F12). The file goes only once the profile is really saved (F20).
     */
    private static void importHeld() throws Exception {
        check(!IllegalArgumentException.class.isInstance(new ScooterProfiles.Held()), "Held is never an IllegalArgumentException");
        check(IllegalStateException.class.isInstance(new ScooterProfiles.Held()), "Held is an IllegalStateException");
        String apply = method("src/com/jjricks/volt/MainActivity.java", "private void maybeApplyOwnerImport()");
        int waits = apply.indexOf("profiles.held()"), room = apply.indexOf("profiles.roomFor("), disconnect = apply.indexOf("ble.disconnect()");
        check(waits > 0 && waits < disconnect, "a held list's import waits before it ends the link (F10)");
        check(room > 0 && room < disconnect, "an import with no room left waits before it ends the link (F20)");
        int at = apply.indexOf("catch(IllegalArgumentException e){");
        check(at > 0, "owner import catches a refusal");
        String refused = apply.substring(at, apply.indexOf('\n', at));
        check(refused.contains("pending.delete()"), "a permanent refusal deletes the staged file, as before 2.0.8 (F12): " + refused);
        int held = apply.indexOf("catch(ScooterProfiles.Held held)");
        check(held > 0 && held < at && !apply.substring(held, apply.indexOf('\n', held)).contains("pending.delete()"), "Held is caught before the refusal, and keeps the file");
        int created = apply.indexOf("createForOwnerImport("), saved = apply.indexOf("profiles.saveNow()", created), deleted = apply.indexOf("pending.delete()", created);
        check(created > 0 && saved > created && saved < deleted, "the staged file goes only after the profile is saved (F20)");
    }

    /** F20: at the profile limit a new profile isn't saved (saveNow false, the list unchanged); Forget one and it is. */
    private static void importAtLimit() throws Exception {
        String[] entries = new String[BackupProfiles.MAX_PROFILES];
        for (int i = 0; i < entries.length; i++) entries[i] = item(String.format("%08x-0000-4000-8000-00000000000%x", i, i % 16), KEY_A, 0);
        String stored = list(entries);
        Phone full = phone(stored);
        ScooterProfiles store = new ScooterProfiles(full);
        check(!store.held() && store.all().size() == BackupProfiles.MAX_PROFILES, "a list at the limit is clean");
        check(!store.roomFor(1) && store.roomFor(0), "at the limit there is no room for one more, and room for an update");
        store.createForOwnerImport("01234567-89ab-4cde-8f01-23456789abcd", "Imported", KEY_B, 0);
        check(!store.saveNow() && stored.equals(full.items()), "a profile past the limit isn't saved: the import keeps its file");
        store.remove(store.all().get(0).id);
        check(store.saveNow() && full.items().contains(KEY_B) && !store.held(), "after a Forget it is saved");
        check(new ScooterProfiles(phone(list(item(A, KEY_A, 0)))).roomFor(1), "an ordinary list has room");
    }

    /** F13: setup refuses a held list before it deletes a waiting owner file (it may hold the only copy of a key). */
    private static void setupChecksFirst() throws Exception {
        for (String name : new String[]{"private void saveIdentity()", "private void makeNewKey()"}) {
            String body = method("src/com/jjricks/volt/OnboardingScreen.java", name);
            int held = body.indexOf("store.held()"), dropped = body.indexOf("abandoned.delete()");
            check(held > 0 && dropped > 0 && held < dropped, name + ": a held list is refused before the waiting owner file is deleted");
        }
    }

    /**
     * F22: Release is refused on a held list before anything is sent, in My scooters (as Forget) and in the service for
     * any caller. A confirmed release whose profile a held list still keeps is held (no reconnect, the release sheet),
     * and reported as not confirmed, never left active silently.
     */
    private static void releaseHeld() throws Exception {
        check(method("src/com/jjricks/volt/MoreScreen.java", "private boolean releaseReady(String id)").contains("profiles.held()"), "Release is refused on a held list before its confirmation");
        String release = method("src/com/jjricks/volt/ScooterService.java", "void releaseScooter(String id,Consumer<OwnerRelease.Outcome> done)");
        int held = release.indexOf("profiles.held()"), sent = release.indexOf("ble.releaseOwner(");
        check(held > 0 && sent > held && release.substring(held, sent).contains("NOT_SENT"), "the service sends no release from a held list, whoever asks");
        check(release.contains("holdRelease(id)") && release.contains("NOT_CONFIRMED"), "a confirmed release whose profile stays is held and not reported as released");
        check(method("src/com/jjricks/volt/BleController.java", "public void holdRelease(String profileId)").contains("ended(profileId,true)"), "holdRelease holds as an unconfirmed release does");
        Phone damaged = phone(list(K_ENTRY, item(A, KEY_A, 0)));
        ScooterProfiles store = new ScooterProfiles(damaged);
        check(store.held() && !store.remove(A) && store.all().size() == 1, "a held list keeps the profile a release would remove");
    }

    /** A method's source, from its signature to its closing brace (quoted text and comments skipped). */
    static String method(String file, String signature) throws Exception {
        String src = new String(Files.readAllBytes(new File(file).toPath()), "UTF-8");
        int at = src.indexOf(signature);
        if (at < 0) throw new AssertionError(signature + " not in " + file);
        int depth = 0; char quote = 0;
        for (int i = src.indexOf('{', at); i < src.length(); i++) {
            char c = src.charAt(i);
            if (quote != 0) { if (c == '\\') i++; else if (c == quote) quote = 0; continue; }
            if (c == '/' && i + 1 < src.length() && src.charAt(i + 1) == '/') { i = src.indexOf('\n', i); continue; }
            if (c == '/' && i + 1 < src.length() && src.charAt(i + 1) == '*') { i = src.indexOf("*/", i) + 1; continue; }
            if (c == '"' || c == '\'') quote = c;
            else if (c == '{') depth++;
            else if (c == '}' && --depth == 0) return src.substring(at, i + 1);
        }
        throw new AssertionError(signature + " never closes in " + file);
    }

    /** Property: any sequence of Volt's own changes to a clean list leaves it clean (Volt never writes a list it would hold). */
    private static void randomCleanWrites() throws Exception {
        Random random = new Random(208);
        List<String> models = NaveeModels.all();
        for (int run = 0; run < 300; run++) {
            Phone phone = phone("[]");
            ScooterProfiles store = new ScooterProfiles(phone);
            for (int step = 0; step < 12; step++) {
                List<ScooterProfiles.Profile> all = store.all();
                int action = random.nextInt(5);
                if (action == 0 || all.isEmpty()) {
                    String key = String.format(Locale.ROOT, "%012X", random.nextLong() & 0xFFFFFFFFFFFFL);
                    String name = random.nextBoolean() ? "" : "Ride é中\"\\" + random.nextInt(99);
                    int kind = random.nextInt(3);
                    if (kind == 0) store.createMade(UUID.randomUUID().toString(), name, key);
                    else store.createWithRecord(UUID.randomUUID().toString(), name, key, random.nextInt(2), KeyRoute.ROUTES.get(random.nextInt(KeyRoute.ROUTES.size())));
                } else {
                    ScooterProfiles.Profile p = all.get(random.nextInt(all.size()));
                    if (action == 1) { p.name = "N" + random.nextInt(); p.nameDefault = false; p.mac = "02:00:00:00:00:" + random.nextInt(10) + "A"; p.serial = "N" + random.nextInt(9999) + "X"; }
                    else if (action == 2) { p.advertisedPid = Integer.toString(random.nextInt(65536)); p.advertisedPidWall = random.nextLong(); p.lastConnected = random.nextLong(); p.pushesSeen = random.nextBoolean(); }
                    else if (action == 3) { p.ownerModel = random.nextInt(4) == 0 ? "" : models.get(random.nextInt(models.size())); p.keyRoute = KeyRoute.saved(KeyRoute.ROUTES.get(random.nextInt(KeyRoute.ROUTES.size()))); }
                    else { store.remove(p.id); continue; }
                    store.update(p);
                }
                check(store.saveNow() && ScooterProfiles.clean(phone.items()), "run " + run + " step " + step + ": Volt's own writing stays clean: " + phone.items());
            }
            check(!new ScooterProfiles(phone).held(), "run " + run + ": a restart finds the list clean");
        }
        // The backstop: a value no restore would take is never written; the stored text stays as it was.
        Phone phone = phone("[]");
        ScooterProfiles store = new ScooterProfiles(phone);
        ScooterProfiles.Profile p = store.createMade(UUID.randomUUID().toString(), "", KEY_B);
        String saved = phone.items();
        p.ownerModel = repeat('M', 41); store.update(p);
        check(!store.saveNow() && saved.equals(phone.items()), "a write that wouldn't restore is refused, and the stored list kept");
    }

    /** Section 3: every value a Volt writer can store passes validModelEvidence, on both apps. */
    private static void writerBounds(String iosModels) throws Exception {
        for (String model : NaveeModels.all()) check(model.matches("[\\x20-\\x7e]{0,40}"), "Android's listed model fits owner_model's bound: " + model);
        if (iosModels != null) {
            String swift = new String(Files.readAllBytes(new File(iosModels).toPath()), "UTF-8");
            String table = swift.substring(swift.indexOf("public static let series"), swift.indexOf("].map", swift.indexOf("public static let series")));
            Matcher name = Pattern.compile("\"([^\"]*)\"").matcher(table);
            int n = 0;
            while (name.find()) { n++; check(name.group(1).matches("[\\x20-\\x7e]{0,40}"), "the iPhone's listed model fits owner_model's bound: " + name.group(1)); }
            check(n > 40, "the iPhone's model table was read: " + n);
        }
        for (String route : KeyRoute.ROUTES) { String saved = KeyRoute.saved(route); check(route.matches(KeyRoute.SHAPE) && (saved.isEmpty() || saved.matches(KeyRoute.SHAPE)), "a key route fits its shape: " + route); }
        check(Integer.toString(65535).matches("[0-9]{0,5}"), "an advertised PID (16 bits) fits five digits");
        // Built through the public fields at their largest: the entry passes the restore rule.
        ScooterProfiles.Profile p = new ScooterProfiles.Profile(A, repeat('n', 500), KEY_A, 1, "02:00:00:00:00:0A", "N65535X", Long.MAX_VALUE);
        p.advertisedPid = "65535"; p.advertisedPidWall = Long.MAX_VALUE; p.nameDefault = true; p.pushesSeen = true; p.keyRoute = KeyRoute.ROUTES.get(0);
        for (String model : NaveeModels.all()) { p.ownerModel = model; check(ScooterProfiles.clean(new org.json.JSONArray().put(ScooterProfiles.entry(p)).toString()), "a saved profile with " + model + " is clean"); }
    }

    /** KeyBackups' scan of text no reader can parse: any quoting, a NaN entry, and a profile ID's tail isn't a key. */
    private static void guardText() throws Exception {
        for (String items : new String[]{"[{'identity':'" + KEY_K + "'}", "\"{\\\"identity\\\":\\\"" + KEY_K + "\\\"}\"", "[{identity:" + KEY_K + "}", "[{\"identity\":\"" + KEY_K + "\",\"x\":NaN}]",
                "[[\"" + KEY_K + "\",1e400]]", "[{\"role\":0,\"identity\":\"" + KEY_K + "\",\"n\":NaN,\"m\":{}}]"}) {
            List<BackupProfiles.Profile> found = KeyBackups.salvaged(items, Collections.<BackupProfiles.Profile>emptyList());
            boolean key = false; for (BackupProfiles.Profile p : found) key |= p.identity.equalsIgnoreCase(KEY_K) && p.id.isEmpty();
            check(key, "the guard finds the key in " + items);
        }
        check(KeyBackups.salvaged("[{\"id\":\"" + A + "\",\"x\":1", Collections.<BackupProfiles.Profile>emptyList()).isEmpty(), "a profile ID's last group isn't read as a key");
        // F08: a list nested too deep for org.json's recursion is read as text, never a crash.
        boolean deepKey = false;
        for (BackupProfiles.Profile p : KeyBackups.salvaged("[{\"identity\":\"" + KEY_K + "\",\"x\":" + deep(50000) + "}]", Collections.<BackupProfiles.Profile>emptyList())) deepKey |= p.identity.equals(KEY_K) && p.id.isEmpty();
        check(deepKey, "the guard reads a 50,000-deep list as text and finds its key");
    }

    // ---- Back up, merge and Replace everything (A5-A7) -------------------------------------------------------------

    static final String C = "c0000000-0000-4000-8000-00000000000c";
    static final String K_ENTRY = "{\"identity\":\"" + KEY_K + "\",\"role\":0}";
    /** A phone holding a damaged list: C (owner key A), the K entry, then L (owner key LATER). */
    static BackupTestStore heldPhone(File root, String damage) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(root);
        phone.put("profiles", "items", list(BackupTestStore.profileItem(C, "Phone UT5", KEY_A, "SERIAL-A"), damage, item(L, LATER, 0)));
        return phone;
    }

    /** Back up while held: works, holds every readable scooter and key, stages, restores, carries the rest; the phone is untouched. */
    private static void backUpHeld(File root) throws Exception {
        BackupTestStore phone = heldPhone(new File(root, "held"), K_ENTRY);
        Map<String, Map<String, Object>> before = phone.preferences();
        String items = (String) before.get("profiles").get("items");
        Map<String, long[]> counts = BackupArchive.inventory(phone);
        check(counts.get(BackupRegistry.SCOOTERS)[0] == 2, "Back up counts the readable scooters while held: " + counts.get(BackupRegistry.SCOOTERS)[0]);
        check(BackupArchive.keepsUnreadable(phone.preferences()), "Back up's note shows");
        Map<String, String> keys = BackupArchive.heldKeys(phone.preferences());
        check(keys.containsKey(KeyBackups.key(C)) && keys.containsKey(KeyBackups.key(L)) && keys.containsKey(KeyBackups.UNREADABLE) && keys.size() == 3,
                "Back up records the readable keys and the set-aside text's fingerprint: " + keys.keySet());
        byte[] bytes = phone.export(BackupTestStore.all());
        check(phone.preferences().equals(before) && items.equals(phone.preferences().get("profiles").get("items")), "Back up changes nothing on the phone");
        BackupTestStore target = new BackupTestStore(new File(root, "held-target"));
        BackupArchive.Prepared staged = target.stage(bytes);
        check(ids2(staged.profiles).equals(Arrays.asList(C, L)), "the held-state backup stages with every readable scooter");
        String aside = (String) staged.preferences.get("profiles").get(ScooterProfiles.UNREADABLE);
        check(ScooterProfiles.unreadableTexts(aside).equals(Collections.singletonList(K_ENTRY)), "the backup carries the unreadable entry byte for byte: " + aside);
        check(KeyBackups.fingerprint(aside).equals(keys.get(KeyBackups.UNREADABLE)), "the recorded fingerprint is the backup's text's");
        target.restore(bytes, BackupTestStore.all(), true, null);
        Map<String, Object> restored = target.preferences().get("profiles");
        check(!ScooterProfiles.held((String) restored.get("items")) && aside.equals(restored.get(ScooterProfiles.UNREADABLE)), "Replace everything on a new phone restores the scooters and carries the text, never read");
        // After Set aside here the backup is the same, and the phone's list is clean.
        Map<String, Map<String, Object>> set = phone.preferences();
        String[] result = ScooterProfiles.setAside(items, null);
        set.get("profiles").put("items", result[0]); set.get("profiles").put(ScooterProfiles.UNREADABLE, result[1]); phone.preferences(set);
        check(BackupArchive.heldKeys(phone.preferences()).equals(keys), "after Set aside, Back up records the same keys and text");
        check(BackupArchive.keepsUnreadable(phone.preferences()), "and still shows its note");
        // W: no scooter read, the whole text goes; hasData still counts it.
        BackupTestStore w = new BackupTestStore(new File(root, "held-w"));
        w.put("profiles", "items", "[" + BackupTestStore.profileItem(C, "Cut", KEY_A, "S").substring(0, BackupTestStore.profileItem(C, "Cut", KEY_A, "S").length() - 5));
        check(BackupArchive.inventory(w).get(BackupRegistry.SCOOTERS)[0] == 0 && BackupArchive.hasData(w), "a cut-short list backs up no scooter, and still counts as data");
        BackupArchive.Prepared wStaged = new BackupTestStore(new File(root, "held-w-target")).stage(w.export(BackupTestStore.all()));
        check(wStaged.profiles.isEmpty() && ScooterProfiles.unreadableTexts((String) wStaged.preferences.get("profiles").get(ScooterProfiles.UNREADABLE)).get(0).contains(KEY_A), "its backup carries the whole text");
    }
    static List<String> ids2(List<BackupProfiles.Profile> profiles) { List<String> r = new ArrayList<>(); for (BackupProfiles.Profile p : profiles) r.add(p.id); return r; }

    /**
     * Section 3's latent hole: Back up reads the list by the restore rule (model evidence), so it never records a key from
     * a backup that wouldn't restore; and such a backup is refused at staging (finish), end to end.
     */
    private static void modelEvidenceBackUp(File root) throws Exception {
        String bad = "{\"id\":\"" + C + "\",\"identity\":\"" + KEY_A + "\",\"role\":0,\"owner_model\":\"" + repeat('M', 41) + "\"}";
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "evidence"));
        phone.put("profiles", "items", list(bad, item(L, LATER, 0)));
        check(ScooterProfiles.held(list(bad, item(L, LATER, 0))), "an out-of-bounds model answer holds the list");
        rejectsIo(() -> BackupArchive.profiles(phone.preferences()), "the phone's list isn't read past the model-evidence rule");
        Map<String, String> keys = BackupArchive.heldKeys(phone.preferences());
        check(!keys.containsKey(KeyBackups.key(C)) && keys.containsKey(KeyBackups.key(L)) && keys.containsKey(KeyBackups.UNREADABLE),
                "the key whose entry wouldn't restore isn't recorded by ID; its text is, by fingerprint: " + keys.keySet());
        BackupArchive.Prepared staged = new BackupTestStore(new File(root, "evidence-target")).stage(phone.export(BackupTestStore.all()));
        check(ids2(staged.profiles).equals(Collections.singletonList(L)) && ScooterProfiles.unreadableTexts((String) staged.preferences.get("profiles").get(ScooterProfiles.UNREADABLE)).contains(bad),
                "the backup made from it stages, the entry carried as text");
        // End to end: a backup file holding that entry in items is refused at staging (finish).
        Map<String, Map<String, Object>> prefs = BackupArchiveTest.phone(new File(root, "evidence-forge")).preferences();
        BackupTestStore target = new BackupTestStore(new File(root, "evidence-forged-target"));
        prefs.get("profiles").put("items", list(item(L, LATER, 0)));
        check(target.stage(forgedScooters(prefs)).profiles.size() == 1, "the forged file's framing stages with a good entry");
        prefs.get("profiles").put("items", list(bad));
        byte[] forged = forgedScooters(prefs);
        rejectsIo(() -> target.stage(forged), "a backup file holding a 41-character model answer is refused at staging");
    }
    /**
     * A Scooters-only backup file of these preferences exactly as they are, past Back up's view: Volt's own Back up never
     * writes a held list into items any more, so a file holding one is made here (BackupArchive's own encoding and framing).
     */
    static byte[] forgedScooters(Map<String, Map<String, Object>> prefs) throws Exception {
        Method encode = BackupArchive.class.getDeclaredMethod("encode", Map.class); encode.setAccessible(true);
        byte[] bin = (byte[]) encode.invoke(null, BackupArchive.subset(prefs, BackupRegistry.SCOOTERS));
        byte[] manifest = BackupArchiveTest.manifest(36, BackupRegistry.VERSION, false, new String[]{BackupRegistry.SCOOTERS}, new int[]{1}, new long[]{bin.length}, 1, bin.length);
        return BackupArchiveTest.encrypt(BackupArchiveTest.entries("manifest.bin", manifest, "prefs/" + BackupRegistry.SCOOTERS + ".bin", bin));
    }
    private static void rejectsIo(Action action, String message) throws Exception {
        checks++;
        try { action.run(); } catch (java.io.IOException expected) { return; }
        throw new AssertionError(message);
    }

    /** Merge restore (A7): refused while held, nothing written; after Set aside it works and never touches profiles.unreadable. */
    private static void mergeHeld(File root) throws Exception {
        BackupTestStore source = BackupTestStore.rich(new File(root, "merge-source"));
        byte[] scooters = source.export(Collections.singleton(BackupRegistry.SCOOTERS));
        BackupTestStore phone = heldPhone(new File(root, "merge-held"), K_ENTRY);
        Map<String, Map<String, Object>> before = phone.preferences();
        BackupArchive.Prepared prepared = phone.stage(scooters);
        try { BackupArchive.destinations(phone, prepared, Collections.singleton(BackupRegistry.SCOOTERS)); throw new AssertionError("a merge into a held list is refused"); }
        catch (BackupException refused) { check(String.valueOf(refused.getMessage()).contains("can't be read"), "the refusal says the saved scooters can't be read: " + refused.getMessage()); }
        check(phone.preferences().equals(before), "the refused merge wrote nothing");
        String items = (String) before.get("profiles").get("items");
        String[] result = ScooterProfiles.setAside(items, null);
        Map<String, Map<String, Object>> set = phone.preferences();
        set.get("profiles").put("items", result[0]); set.get("profiles").put(ScooterProfiles.UNREADABLE, result[1]); phone.preferences(set);
        BackupArchive.Prepared again = phone.stage(scooters);
        Map<String, String> choices = new LinkedHashMap<>();
        for (BackupArchive.Destination d : BackupArchive.destinations(phone, again, Collections.singleton(BackupRegistry.SCOOTERS))) choices.put(d.source, d.addable ? d.source : BackupArchive.SKIP);
        BackupTransaction.apply(phone, BackupArchive.plan(phone, again, Collections.singleton(BackupRegistry.SCOOTERS), false, choices));
        check(result[1].equals(phone.preferences().get("profiles").get(ScooterProfiles.UNREADABLE)), "a merge after Set aside leaves profiles.unreadable untouched");
        check(!ScooterProfiles.held((String) phone.preferences().get("profiles").get("items")), "and the merged list is clean");
        // Every category merged (Preferences too) still leaves it.
        BackupArchive.Prepared all = phone.stage(source.export(BackupTestStore.all()));
        Map<String, String> every = new LinkedHashMap<>();
        for (BackupArchive.Destination d : BackupArchive.destinations(phone, all, BackupTestStore.all())) every.put(d.source, BackupArchive.SKIP);
        BackupTransaction.apply(phone, BackupArchive.plan(phone, all, BackupTestStore.all(), false, every));
        check(result[1].equals(phone.preferences().get("profiles").get(ScooterProfiles.UNREADABLE)), "a merge of every category leaves profiles.unreadable untouched");
    }

    /** Replace everything's guard (A6) over text set aside, and while held over what Set aside would move. */
    private static void replaceGuard(File root) throws Exception {
        BackupTestStore source = BackupTestStore.rich(new File(root, "replace-source"));
        byte[] other = source.export(BackupTestStore.all());
        for (String damage : new String[]{K_ENTRY, "\"x\""}) {
            boolean key = damage.contains(KEY_K);
            BackupTestStore phone = heldPhone(new File(root, "replace-" + damage.length()), damage);
            // The readable keys are recorded as backed up, as by an earlier backup of them.
            Map<String, Map<String, Object>> prefs = phone.preferences();
            prefs.get("app_settings").put(KeyBackups.key(L), KeyBackups.value(KeyBackups.fingerprint(L, LATER), 5));
            phone.preferences(prefs);
            Map<String, Map<String, Object>> before = phone.preferences();
            if (key) {
                try { BackupArchive.plan(phone, phone.stage(other), BackupTestStore.all(), true, Collections.emptyMap()); throw new AssertionError("Replace refused while held with an unsaved key in the junk"); }
                catch (BackupException refused) { check(String.valueOf(refused.getMessage()).contains("owner key"), "refused for the owner key: " + refused.getMessage()); }
                check(phone.preferences().equals(before), "the refused review changed nothing");
            } else {
                check(BackupArchive.plan(phone, phone.stage(other), BackupTestStore.all(), true, Collections.emptyMap()).replace, "junk with no key in it guards nothing");
            }
            // A held-state backup made here records the text: Replace everything is allowed, with that backup or another.
            byte[] mine = phone.export(BackupTestStore.all());
            Map<String, String> keys = BackupArchive.heldKeys(phone.preferences());
            Map<String, Map<String, Object>> recorded = phone.preferences();
            for (Map.Entry<String, String> e : keys.entrySet()) recorded.get("app_settings").put(e.getKey(), KeyBackups.value(e.getValue(), 7));
            phone.preferences(recorded);
            check(BackupArchive.plan(phone, phone.stage(mine), BackupTestStore.all(), true, Collections.emptyMap()).replace, "Replace with a held-state backup made here is allowed");
            check(BackupArchive.plan(phone, phone.stage(other), BackupTestStore.all(), true, Collections.emptyMap()).replace || !key, "once its text was backed up, Replace with another backup is allowed");
            // After Set aside: the text sits in profiles.unreadable; a changed text needs a new backup.
            String items = (String) phone.preferences().get("profiles").get("items");
            String[] result = ScooterProfiles.setAside(items, null);
            Map<String, Map<String, Object>> set = phone.preferences();
            set.get("profiles").put("items", result[0]); set.get("profiles").put(ScooterProfiles.UNREADABLE, result[1]); phone.preferences(set);
            check(BackupArchive.plan(phone, phone.stage(other), BackupTestStore.all(), true, Collections.emptyMap()).replace, "after Set aside the record still matches");
            if (key) {
                Map<String, Map<String, Object>> changed = phone.preferences();
                changed.get("profiles").put(ScooterProfiles.UNREADABLE, "[\"{\\\"identity\\\":\\\"" + KEY_B + "\\\"}\"]"); phone.preferences(changed);
                try { BackupArchive.plan(phone, phone.stage(other), BackupTestStore.all(), true, Collections.emptyMap()); throw new AssertionError("a changed set-aside text needs a new backup"); }
                catch (BackupException refused) { check(true, "refused"); }
            }
        }
        // U with two keys: the second key (set aside) needs a backup of the text; the first is the profile's.
        BackupTestStore u = BackupArchiveTest.phone(new File(root, "replace-u"));
        u.put("profiles", "items", list(BackupTestStore.profileItem(C, "Phone UT5", KEY_A, "SERIAL-A"), "{\"id\":\"" + C + "\",\"identity\":\"" + KEY_U + "\",\"role\":0}"));
        List<BackupProfiles.Profile> dropped = KeyBackups.dropped(u.preferences(), Collections.<BackupProfiles.Profile>emptyList());
        boolean second = false; for (BackupProfiles.Profile p : dropped) second |= p.identity.equalsIgnoreCase(KEY_U);
        check(second, "the duplicate's key is guarded");
        try { BackupArchive.plan(u, u.stage(other), BackupTestStore.all(), true, Collections.emptyMap()); throw new AssertionError("U: Replace refused for the second key"); }
        catch (BackupException refused) { check(true, "refused"); }
    }
}
