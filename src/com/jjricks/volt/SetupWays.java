package com.jjricks.volt;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;

/**
 * Setup's "Best ways for you" (2.0.8, docket item 7, the owner's variant A): which setup routes suit the rider, best first,
 * from three answers given one page at a time (OnboardingScreen): already has a key or a backup; keeps using the NAVEE app
 * with this scooter; and what they have (a computer with Chrome or Edge, a USB data cable). Every route the build offers is
 * listed, the ones that don't fit under "Other ways" with a short line saying what they need, so no rider is filtered into
 * a dead end.
 *
 * <p>Owner-key safety, the reason for the order: "Make a new owner key" ranks first only after a clear "No, Volt only". A
 * scooter still in the NAVEE app has an owner and refuses a new key (the Dec 7 report), so "Not sure", "Yes" and no answer
 * all rank the routes that copy the NAVEE app's key, which never change the scooter. Ranking changes no key, profile or
 * record: it only says which route is chosen when the ways page opens.
 *
 * <p>Route words are setup's own (OnboardingScreen's KEY_PATH values). Pure Java.
 */
final class SetupWays {
    /** Which Volt build asks. Android has one build today (GitHub); Play would hide what it can't do (Shizuku, the computer helper). */
    enum Build { GITHUB, PLAY }

    /** "Already have a key or a backup?" */
    static final String HAVE_YES = "yes", HAVE_NO = "no";
    /** "Keep using the NAVEE app with this scooter?": Yes, keep it; No, Volt only; Not sure? Keep it for now. */
    static final String NAVEE_KEEP = "keep", NAVEE_VOLT_ONLY = "volt_only", NAVEE_NOT_SURE = "not_sure";

    /** Setup's route words (OnboardingScreen's KEY_PATH): the Chrome and USB route, Shizuku, the computer helper, ... */
    static final String WEBADB = "webadb", SHIZUKU = "shizuku", CAPTURE = "capture", NEW_KEY = "new_key",
            RESTORE = "restore", FILE = "backup", TYPED = "identity", ACCOUNT = "account";
    /** Every route, in the order Other ways lists them: the copy routes, a new key, then the ones for a key the rider has. */
    static final List<String> ORDER = Collections.unmodifiableList(Arrays.asList(
            WEBADB, SHIZUKU, CAPTURE, NEW_KEY, RESTORE, FILE, TYPED, ACCOUNT));
    /** The routes that copy the key the NAVEE app already uses, so it keeps working. */
    static final List<String> COPIES = Collections.unmodifiableList(Arrays.asList(WEBADB, SHIZUKU, CAPTURE));
    /** The routes for a key, a file or a backup the rider already has. */
    static final List<String> HAVE = Collections.unmodifiableList(Arrays.asList(RESTORE, FILE, TYPED, ACCOUNT));

    /** The line under a route's name. */
    enum Detail {
        /** The route's own line (what it brings, what it takes). */
        USUAL,
        /** "Needs a computer and a USB cable": the rider didn't tick both. */
        NEEDS_COMPUTER_CABLE,
        /** "Needs Android 11 or newer": Shizuku on an older phone; the card is shown dimmed and explains itself. */
        NEEDS_ANDROID_11,
        /** "Only if you stop using the NAVEE app": a new key, for a rider who keeps the NAVEE app (or isn't sure). */
        ONLY_WITHOUT_NAVEE,
        /** "Keeps the NAVEE app working": a copy route, for a rider who said Volt only. */
        KEEPS_NAVEE
    }

    /** One route on the ways page. */
    static final class Way {
        final String route;
        final Detail detail;
        Way(String route, Detail detail) { this.route = route; this.detail = detail; }
        /** False only for a route this phone can't take (Shizuku below Android 11): its card is dimmed and says why. */
        boolean available() { return detail != Detail.NEEDS_ANDROID_11; }
        @Override public String toString() { return route + (detail == Detail.USUAL ? "" : "(" + detail + ")"); }
        @Override public boolean equals(Object o) { return o instanceof Way && ((Way) o).route.equals(route) && ((Way) o).detail == detail; }
        @Override public int hashCode() { return route.hashCode() * 31 + detail.hashCode(); }
    }

    /** The ways page: best first (the first one starts chosen), then every other route the build offers. */
    static final class Ranking {
        final List<Way> best, other;
        /** The warning card above a new key: remove the scooter from the NAVEE app first. Only after "No, Volt only". */
        final boolean removeFromNaveeFirst;
        Ranking(List<Way> best, List<Way> other, boolean removeFromNaveeFirst) {
            this.best = Collections.unmodifiableList(best); this.other = Collections.unmodifiableList(other);
            this.removeFromNaveeFirst = removeFromNaveeFirst;
        }
        /** The route chosen when the page opens. */
        String first() { return best.get(0).route; }
        /** Every route listed, best first. */
        List<String> routes() {
            List<String> all = new ArrayList<>();
            for (Way w : best) all.add(w.route);
            for (Way w : other) all.add(w.route);
            return all;
        }
        @Override public String toString() { return "best " + best + " other " + other + (removeFromNaveeFirst ? " note" : ""); }
    }

    private SetupWays() { }

    /** The routes a build offers, in Other ways' order. Play can't run Shizuku or the computer helper. */
    static List<String> offered(Build build) {
        List<String> all = new ArrayList<>(ORDER);
        if (build == Build.PLAY) { all.remove(SHIZUKU); all.remove(CAPTURE); }
        return all;
    }

    /**
     * The ways for these answers. {@code have} is HAVE_YES, HAVE_NO or null (not answered); {@code navee} NAVEE_KEEP,
     * NAVEE_VOLT_ONLY, NAVEE_NOT_SURE or null; {@code computer} and {@code cable} the checklist's ticks; {@code android11}
     * whether this phone can run Shizuku. Any other text reads as no answer. No answer never ranks a new key first.
     */
    static Ranking rank(Build build, String have, String navee, boolean computer, boolean cable, boolean android11) {
        List<String> offered = offered(build);
        boolean hasKey = HAVE_YES.equals(have);
        boolean voltOnly = !hasKey && NAVEE_VOLT_ONLY.equals(navee);
        boolean kit = computer && cable;
        List<Way> best = new ArrayList<>();
        if (hasKey) {
            for (String r : HAVE) best.add(new Way(r, Detail.USUAL));
        } else if (voltOnly) {
            best.add(new Way(NEW_KEY, Detail.USUAL));
        } else {
            // Keeping the NAVEE app, not sure, or no answer: the routes that copy its key, those this rider can take first.
            for (String r : COPIES) {
                if (!offered.contains(r)) continue;
                if (r.equals(SHIZUKU) ? android11 : kit) best.add(new Way(r, Detail.USUAL));
            }
            if (build == Build.PLAY) best.add(new Way(TYPED, Detail.USUAL));
            // Nothing this phone and kit can do: the copy routes still lead, saying what they need. Never a new key.
            if (best.isEmpty()) for (String r : COPIES) if (offered.contains(r) && !r.equals(SHIZUKU)) best.add(new Way(r, Detail.NEEDS_COMPUTER_CABLE));
        }
        List<Way> other = new ArrayList<>();
        for (String r : offered) {
            boolean listed = false;
            for (Way w : best) listed |= w.route.equals(r);
            if (listed) continue;
            other.add(new Way(r, otherDetail(r, hasKey, voltOnly, kit, android11)));
        }
        return new Ranking(best, other, voltOnly);
    }

    private static Detail otherDetail(String route, boolean hasKey, boolean voltOnly, boolean kit, boolean android11) {
        if (route.equals(SHIZUKU) && !android11) return Detail.NEEDS_ANDROID_11;
        if (COPIES.contains(route)) {
            if (voltOnly) return Detail.KEEPS_NAVEE;
            if (!hasKey && !route.equals(SHIZUKU) && !kit) return Detail.NEEDS_COMPUTER_CABLE;
            return Detail.USUAL;
        }
        if (route.equals(NEW_KEY) && !hasKey) return Detail.ONLY_WITHOUT_NAVEE;
        return Detail.USUAL;
    }

    /** The refusal line setup's Connect page showed, for the connection report: none yet, or which line. */
    static final String SHOWN_NONE = "none", SHOWN_NEW_KEY_REFUSED = "new_key_refused", SHOWN_ACCOUNT_REFUSED = "account_refused",
            SHOWN_OWNER_REJECTED = "owner_rejected";
    private static final List<String> SHOWN = Arrays.asList(SHOWN_NONE, SHOWN_NEW_KEY_REFUSED, SHOWN_ACCOUNT_REFUSED, SHOWN_OWNER_REJECTED);
    private static final List<String> KEEPS = Arrays.asList("yes", "no", "not_sure", "not_asked");

    /**
     * A profile's setup record (OnboardingScreen.recordSetup): the route setup was on, the "keeps NAVEE" answer and the
     * refusal line shown, as fixed words only. Anything else is written as unknown, so no free text, key or number can
     * reach it.
     */
    static String record(String route, String keepsNavee, String shown) {
        return "way=" + (ORDER.contains(route) ? route : "unknown") + ";navee=" + (KEEPS.contains(keepsNavee) ? keepsNavee : "not_asked")
                + ";shown=" + (SHOWN.contains(shown) ? shown : SHOWN_NONE);
    }

    /** A record's refusal line, or none (no record, or one Volt can't read). */
    static String shown(String record) { return field(record, "shown", SHOWN, SHOWN_NONE); }

    /**
     * The connection report's view of a record (null: setup recorded nothing for this scooter): "way", "keeps_navee" and
     * "refusal_shown", each one of its fixed words, else "unknown".
     */
    static java.util.Map<String, Object> report(String record) {
        java.util.Map<String, Object> m = new java.util.LinkedHashMap<>();
        if (record == null) { m.put("recorded", false); return m; }
        m.put("recorded", true);
        m.put("way", field(record, "way", ORDER, "unknown"));
        m.put("keeps_navee", field(record, "navee", KEEPS, "unknown"));
        m.put("refusal_shown", field(record, "shown", SHOWN, "unknown"));
        return m;
    }

    private static String field(String record, String name, List<String> words, String otherwise) {
        if (record == null) return otherwise;
        for (String part : record.split(";", -1)) {
            int eq = part.indexOf('=');
            if (eq > 0 && part.substring(0, eq).equals(name)) { String v = part.substring(eq + 1); return words.contains(v) ? v : otherwise; }
        }
        return otherwise;
    }

    /** Which questions this rider sees: the NAVEE question only without a key; the checklist only when keeping the NAVEE app. */
    static boolean asksNavee(String have) { return !HAVE_YES.equals(have); }
    static boolean asksKit(String have, String navee) { return asksNavee(have) && !NAVEE_VOLT_ONLY.equals(navee); }

    /** The connection report's "keeps NAVEE" answer: yes, no, not_sure, or not_asked (a key or backup, or no answer). */
    static String keepsNavee(String have, String navee) {
        if (!asksNavee(have)) return "not_asked";
        if (NAVEE_KEEP.equals(navee)) return "yes";
        if (NAVEE_VOLT_ONLY.equals(navee)) return "no";
        if (NAVEE_NOT_SURE.equals(navee)) return "not_sure";
        return "not_asked";
    }
}
