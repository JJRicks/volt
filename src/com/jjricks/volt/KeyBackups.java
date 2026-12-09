package com.jjricks.volt;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Which owner keys a saved backup holds, so no tap can lock a rider out of their own scooter (owner, 2026-11-13).
 *
 * The scooter keeps its owner key until it is released (OwnerRelease). Forgetting the scooter in Volt deletes only this
 * phone's copy, and a key Volt made (NewOwnerKey) has no other copy at all. So two things need a backup holding an
 * owner key first: Forget on an owner scooter (MoreScreen), and a Replace everything restore that would drop an owner
 * key the restored backup lacks (BackupArchive.plan).
 *
 * A backup that included Scooters & setup keys and reached its file (BackupActivity) records, per configured profile it
 * held, a fingerprint of the profile ID and key with the time saved, never the key itself. The record is this
 * phone's own: BackupRegistry excludes the prefix, so a restore or another phone never inherits a claim that a file
 * exists. A changed key no longer matches its fingerprint, so it needs a new backup.
 *
 * Stored as app_settings "key_backup" + profile ID → 16 hex digits of fingerprint followed by the time saved in
 * milliseconds. (The language gates allow only plain lower-case ids as new literals here, so the key has no trailing
 * separator and the value is fixed-width instead of split on a character.) The fingerprint only tells a changed key
 * from the saved one; the key itself sits in the same phone's saved scooters.
 */
final class KeyBackups {
    static final String PREFIX = "key_backup";
    /** Hex digits of fingerprint at the start of a stored value. */
    static final int FINGERPRINT_DIGITS = 16;

    private KeyBackups() { }

    /**
     * The record of saved scooter text set aside (profiles.unreadable, ScooterProfiles.setAside): a backup holding exactly
     * that text was saved here. Under the same prefix, so it is excluded from backups like the per-profile records.
     */
    static final String UNREADABLE = "key_backup_unreadable";

    /** Owner keys only: forgetting a shared profile leaves the owner's own access untouched. */
    static boolean guarded(int role) { return role == 0; }

    /** The app_settings key holding one profile's record. */
    static String key(String profileId) { return PREFIX + profileId; }

    /**
     * 16 lower-case hex digits for this profile's key, the same on every run. A configured key is always 12 characters,
     * so profile ID and key run together without ambiguity. The first digit is fixed at a so the length never varies.
     */
    static String fingerprint(String profileId, String identity) {
        long bits = UUID.nameUUIDFromBytes((key(profileId) + identity.toUpperCase(Locale.ROOT)).getBytes(StandardCharsets.UTF_8))
                .getMostSignificantBits();
        return Long.toHexString((bits >>> 4) | (0xaL << 60));
    }

    /** 16 lower-case hex digits for text set aside: a changed text no longer matches. */
    static String fingerprint(String unreadable) {
        long bits = UUID.nameUUIDFromBytes((UNREADABLE + unreadable).getBytes(StandardCharsets.UTF_8)).getMostSignificantBits();
        return Long.toHexString((bits >>> 4) | (0xaL << 60));
    }

    /**
     * A backup holding this key was saved here. A key with no profile ID (in text no reader can parse, or set aside) is
     * covered only by a saved backup holding exactly the text set aside, as Back up would set it aside now.
     */
    static boolean saved(Map<String, Map<String, Object>> live, BackupProfiles.Profile key) {
        Map<String, Object> settings = live == null ? null : live.get("app_settings");
        if (!key.id.isEmpty()) return savedAt(settings, key.id, key.identity) > 0;
        String aside = aside(live);
        Object stored = settings == null ? null : settings.get(UNREADABLE);
        if (aside == null || !(stored instanceof String)) return false;
        String text = (String) stored;
        if (text.length() <= FINGERPRINT_DIGITS || !text.startsWith(fingerprint(aside))) return false;
        try { return Long.parseLong(text.substring(FINGERPRINT_DIGITS)) > 0; } catch (NumberFormatException damaged) { return false; }
    }

    /** The text set aside as a backup made now would hold it: Set aside's result on a held list, else profiles.unreadable. */
    private static String aside(Map<String, Map<String, Object>> live) {
        Map<String, Object> profiles = live == null ? null : live.get("profiles");
        if (profiles == null) return null;
        Object items = profiles.get("items"), unreadable = profiles.get(ScooterProfiles.UNREADABLE);
        String set = unreadable instanceof String ? (String) unreadable : null;
        if (items instanceof String) set = ScooterProfiles.setAside((String) items, set)[1];
        return ScooterProfiles.unreadableTexts(set).isEmpty() ? null : set;
    }

    /** What a backup holding these profiles records once its file is saved: key → fingerprint, configured profiles only. */
    static Map<String, String> held(List<BackupProfiles.Profile> profiles) {
        Map<String, String> result = new LinkedHashMap<>();
        for (BackupProfiles.Profile p : profiles) if (p.configured()) result.put(key(p.id), fingerprint(p.id, p.identity));
        return result;
    }

    /** The stored value for a fingerprint saved at savedAtMs. */
    static String value(String fingerprint, long savedAtMs) { return fingerprint + savedAtMs; }

    /** When a backup holding this profile's current key was saved on this phone, or 0 if none was. */
    static long savedAt(Map<String, ?> appSettings, String profileId, String identity) {
        Object stored = appSettings == null || profileId == null ? null : appSettings.get(key(profileId));
        if (!(stored instanceof String) || identity == null || identity.length() != 12) return 0;
        String text = (String) stored;
        if (text.length() <= FINGERPRINT_DIGITS || !text.startsWith(fingerprint(profileId, identity))) return 0;
        try { long time = Long.parseLong(text.substring(FINGERPRINT_DIGITS)); return Math.max(0, time); }
        catch (NumberFormatException damaged) { return 0; }
    }

    /**
     * Owner keys on this phone that replacing everything with a backup holding incoming would remove: an owner profile
     * the backup doesn't hold, with this key, as an owner profile of the same scooter (same profile ID, or the same
     * scooter by BackupProfiles.Profile.sameScooter). The key alone isn't enough: a NAVEE account's scooters share one
     * key, and Volt can't use a key saved under another scooter's profile. Saved scooters are read entry by entry, so
     * one damaged entry doesn't hide the others' keys. The guard fails closed on what the backup reader can't read:
     * Volt's own reader (ScooterProfiles, org.json) is more lenient and may still be using an owner key there, so every
     * entry the backup reader skipped is read the lenient way too ({@link #salvaged}), and a key in text no reader can
     * parse counts as an owner key with no saved backup. A damaged list with no key in it guards nothing, so Replace
     * everything stays the way out of a list no reader can use.
     */
    static List<BackupProfiles.Profile> dropped(Map<String, Map<String, Object>> live, List<BackupProfiles.Profile> incoming) {
        Map<String, Object> profiles = live == null ? null : live.get("profiles");
        Object items = profiles == null ? null : profiles.get("items");
        List<BackupProfiles.Profile> mine = new ArrayList<>(BackupProfiles.readable(items));
        mine.addAll(salvaged(items, mine));
        // Text set aside (design A), and while the list is held what Set aside would move there: every key in it, with no ID.
        String aside = aside(live);
        // A key already read from the list (with its ID and role) is guarded as that entry; only keys found nowhere else are added.
        if (aside != null) for (String text : ScooterProfiles.unreadableTexts(aside)) mine.addAll(unlisted(text, mine));
        List<BackupProfiles.Profile> result = new ArrayList<>();
        for (BackupProfiles.Profile p : mine) {
            if (!guarded(p.role) || !p.configured()) continue;
            boolean kept = false;
            // An unparseable key (no profile ID) is never kept by the backup: which scooter it was for can't be told.
            for (BackupProfiles.Profile q : incoming)
                if (!p.id.isEmpty() && guarded(q.role) && q.configured() && q.identity.equalsIgnoreCase(p.identity)
                        && (q.id.equals(p.id) || p.sameScooter(q) || sameAddress(p, q))) { kept = true; break; }
            if (!kept) result.add(p);
        }
        return result;
    }

    /** A quoted string of twelve hex digits: the shape of an owner key, wherever it sits in text no reader can parse. */
    private static final Pattern KEY_TEXT = Pattern.compile("\"([0-9a-fA-F]{12})\"");
    /** "-" and a double quote, by character code: a profile ID's last group (after "-") is twelve hex digits too, and isn't a key. */
    private static final char DASH = 45, QUOTE = 34;
    /**
     * Wider (2.0.8): every run of exactly twelve ASCII hex digits, however quoted (single, escaped or none), not after or
     * before a "-", each in double quotes, for KEY_TEXT to find too. Matching more only refuses more.
     */
    private static String anyKeys(String text) {
        StringBuilder found = new StringBuilder();
        int run = 0;
        for (int i = 0; i <= text.length(); i++) {
            char c = i < text.length() ? text.charAt(i) : 0;
            if (c < 128 && Character.digit(c, 16) >= 0) { run++; continue; }
            int start = i - run;
            if (run == 12 && c != DASH && (start == 0 || text.charAt(start - 1) != DASH)) found.append(QUOTE).append(text, start, i).append(QUOTE);
            run = 0;
        }
        return found.toString();
    }

    /**
     * Owner keys in saved scooters the backup reader skipped, read as ScooterProfiles reads them: org.json, leniently,
     * each entry's root-level "id" and "identity" (optString) and its "role" through optInt (so "1" is a shared key, and a
     * role nested in another field is no role: an owner key). An entry already read under the same ID and key is left
     * out. Text no reader can parse (the whole list, or one entry) gives every quoted twelve-hex-digit string in it as
     * an owner key with no profile ID, which no backup keeps and no saved backup covers: the guard refuses. A list
     * that isn't text, or has no key in it, gives none.
     */
    static List<BackupProfiles.Profile> salvaged(Object items, List<BackupProfiles.Profile> read) {
        List<BackupProfiles.Profile> result = new ArrayList<>();
        if (!(items instanceof String)) return result;
        String text = (String) items;
        // Too deep for org.json's recursion (ScooterProfiles.MAX_READ_DEPTH): read as text, never a crash.
        if (ScooterProfiles.depth(text) > ScooterProfiles.MAX_READ_DEPTH) { unreadable(text, result); return result; }
        org.json.JSONArray list;
        try { list = new org.json.JSONArray(text); }
        catch (org.json.JSONException | RuntimeException unparseable) { unreadable(text, result); return result; }
        for (int i = 0; i < list.length(); i++) {
            Object entry = list.opt(i);
            // An entry org.json can't write back as text (a non-finite number inside) is read from the whole list's text.
            if (!(entry instanceof org.json.JSONObject)) { String shown = entry == null ? null : entry.toString(); unreadable(shown == null ? text : shown, result); continue; }
            org.json.JSONObject o = (org.json.JSONObject) entry;
            // As ScooterProfiles reads them: optString turns a number into text, and an entry without an ID is one it can't load.
            String id = o.optString("id", ""), identity = o.optString("identity", "");
            if (id.isEmpty()) { String shown = o.toString(); unreadable(shown == null ? text : shown, result); continue; }
            boolean known = false;
            for (BackupProfiles.Profile p : read) known |= p.id.equals(id) && p.identity.equalsIgnoreCase(identity);
            if (!known) result.add(new BackupProfiles.Profile(id, "", identity, o.optInt("role", 0), "", "", ""));
        }
        return result;
    }

    /** Every quoted twelve-hex-digit string in text no reader can parse, as an owner key with no profile ID. */
    private static void unreadable(String text, List<BackupProfiles.Profile> out) {
        text = text + anyKeys(text);
        Matcher key = KEY_TEXT.matcher(text);
        while (key.find()) out.add(new BackupProfiles.Profile("", "", key.group(1), 0, "", "", ""));
        once(out);
    }
    /** The keys in text set aside that no entry in mine already holds, each with no profile ID. */
    private static List<BackupProfiles.Profile> unlisted(String text, List<BackupProfiles.Profile> mine) {
        List<BackupProfiles.Profile> found = new ArrayList<>(), result = new ArrayList<>();
        unreadable(text, found);
        for (BackupProfiles.Profile key : found) {
            boolean listed = false;
            for (BackupProfiles.Profile p : mine) listed |= p.identity.equalsIgnoreCase(key.identity);
            if (!listed) result.add(key);
        }
        return result;
    }
    /** Each key with no profile ID once (the wider scan and the text set aside find the same key again), first place kept. */
    private static void once(List<BackupProfiles.Profile> keys) {
        List<String> seen = new ArrayList<>();
        for (java.util.Iterator<BackupProfiles.Profile> it = keys.iterator(); it.hasNext(); ) {
            BackupProfiles.Profile p = it.next();
            if (!p.id.isEmpty()) continue;
            String key = p.identity.toUpperCase(Locale.ROOT);
            if (seen.contains(key)) it.remove(); else seen.add(key);
        }
    }
    /**
     * The same scooter address with no conflicting serial: sameScooter() needs both serials once either is known, but a
     * backup made before its phone learned the serial still names the scooter by address.
     */
    private static boolean sameAddress(BackupProfiles.Profile p, BackupProfiles.Profile q) {
        boolean serialsAgree = p.serial.isEmpty() || q.serial.isEmpty() || p.serial.equalsIgnoreCase(q.serial);
        return !p.mac.isEmpty() && p.mac.equalsIgnoreCase(q.mac) && serialsAgree;
    }
}
