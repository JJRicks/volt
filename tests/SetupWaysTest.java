package com.jjricks.volt;

import java.util.*;

/**
 * Setup's "Best ways for you" (SetupWays, 2.0.8 docket item 7, variant A): the ranking for every combination of answers,
 * equipment, Android version and build; a new owner key first only after a clear "No, Volt only"; every route always
 * listed; and the connection report's setup record, fixed words only. Synthetic values only.
 */
public final class SetupWaysTest {
    private static int checks;
    private static final String[] HAVES = {null, SetupWays.HAVE_YES, SetupWays.HAVE_NO, "", "maybe"};
    private static final String[] NAVEES = {null, SetupWays.NAVEE_KEEP, SetupWays.NAVEE_VOLT_ONLY, SetupWays.NAVEE_NOT_SURE, "", "VOLT_ONLY"};

    public static void main(String[] args) {
        everyCombination();
        mockupRankings();
        playBuild();
        olderAndroid();
        notSureIsKeep();
        firstAnswerNeeded();
        afterRefusal();
        changingAnswers();
        questionsAsked();
        records();
        connectionReport();
        System.out.println("SetupWays tests passed: " + checks + " assertions");
    }

    /**
     * Every answer, tick, Android version and build: every route the build offers is listed exactly once; the best list is
     * never empty; a new key is first only after BOTH have=no and "No, Volt only", and never after a refusal, and then it's
     * the only best way with the warning card; no other answer (not sure, keep, unanswered, garbage, a first question left
     * unanswered) ranks it among the best.
     */
    private static void everyCombination() {
        int combos = 0;
        for (SetupWays.Build build : SetupWays.Build.values())
            for (String have : HAVES) for (String navee : NAVEES)
                for (int kit = 0; kit < 4; kit++) for (boolean a11 : new boolean[]{true, false}) for (boolean refused : new boolean[]{false, true}) {
                    combos++;
                    boolean computer = (kit & 1) != 0, cable = (kit & 2) != 0;
                    SetupWays.Ranking r = SetupWays.rank(build, have, navee, computer, cable, a11, refused);
                    String at = build + " have=" + have + " navee=" + navee + " computer=" + computer + " cable=" + cable + " a11=" + a11
                            + " refused=" + refused + ": " + describe(r);
                    List<String> routes = r.routes();
                    require(new HashSet<>(routes).size() == routes.size(), "no route listed twice: " + at);
                    require(new HashSet<>(routes).equals(new HashSet<>(SetupWays.offered(build))), "every route the build offers is listed: " + at);
                    require(!r.best.isEmpty(), "there is always a best way: " + at);
                    // Literal words on purpose (not SetupWays' constants): the rule as the review states it.
                    boolean voltOnly = "no".equals(have) && "volt_only".equals(navee) && !refused;
                    boolean newKeyBest = false;
                    for (SetupWays.Way w : r.best) newKeyBest |= w.route.equals(SetupWays.NEW_KEY);
                    require(newKeyBest == voltOnly, "a new key is among the best only after No, Volt only: " + at);
                    require(r.first().equals(SetupWays.NEW_KEY) == voltOnly, "a new key starts chosen only after No, Volt only: " + at);
                    require(r.removeFromNaveeFirst == voltOnly, "the remove-from-NAVEE card shows only above a new key ranked first: " + at);
                    if (voltOnly) require(r.best.size() == 1, "Volt only: the new key is the one best way: " + at);
                    require(r.best.get(0).available(), "the way chosen when the page opens is one this phone can take: " + at);
                    if (build == SetupWays.Build.PLAY)
                        require(!routes.contains(SetupWays.SHIZUKU) && !routes.contains(SetupWays.CAPTURE), "Play hides Shizuku and the computer helper: " + at);
                    for (SetupWays.Way w : r.best) require(w.detail != SetupWays.Detail.ONLY_WITHOUT_NAVEE && w.detail != SetupWays.Detail.NEEDS_ANDROID_11,
                            "a best way never says it's for someone else: " + at);
                    for (SetupWays.Way w : r.other) if (w.route.equals(SetupWays.NEW_KEY) && !SetupWays.HAVE_YES.equals(have))
                        require(w.detail == (refused ? SetupWays.Detail.USUAL : SetupWays.Detail.ONLY_WITHOUT_NAVEE),
                                "a new key under Other ways says it's only without the NAVEE app (after a refusal, its own line): " + at);
                    if (!refused) require(describe(r).equals(describe(SetupWays.rank(build, have, navee, computer, cable, a11))),
                            "the six-answer rank is the one before any refusal: " + at);
                }
        require(combos == 2 * HAVES.length * NAVEES.length * 4 * 2 * 2, "every combination ran: " + combos);
    }

    /** The mockup's table for GitHub Android (owner-pages/setup-redesign-2026-12-08.html), plus the account number route. */
    private static void mockupRankings() {
        SetupWays.Build g = SetupWays.Build.GITHUB;
        // First time, keeps NAVEE, computer and cable: Chrome and USB, Shizuku, the computer helper.
        expect(SetupWays.rank(g, "no", "keep", true, true, true),
                "best [webadb, shizuku, capture] other [new_key(ONLY_WITHOUT_NAVEE), restore, backup, identity, account]");
        // Just this phone: Shizuku; the computer routes say what they need.
        expect(SetupWays.rank(g, "no", "keep", false, false, true),
                "best [shizuku] other [webadb(NEEDS_COMPUTER_CABLE), capture(NEEDS_COMPUTER_CABLE), new_key(ONLY_WITHOUT_NAVEE), restore, backup, identity, account]");
        // A computer without a cable (or a cable without a computer) is just this phone for these routes.
        expect(SetupWays.rank(g, "no", "keep", true, false, true), describe(SetupWays.rank(g, "no", "keep", false, false, true)));
        expect(SetupWays.rank(g, "no", "keep", false, true, true), describe(SetupWays.rank(g, "no", "keep", false, false, true)));
        // Done with the NAVEE app: a new key, with the warning; the copy routes keep the NAVEE app working.
        expect(SetupWays.rank(g, "no", "volt_only", false, false, true),
                "best [new_key] other [webadb(KEEPS_NAVEE), shizuku(KEEPS_NAVEE), capture(KEEPS_NAVEE), restore, backup, identity, account] note");
        // Already has a key or a backup: restore, file, typed key, account number first; kit and NAVEE answers don't matter.
        String hasKey = "best [restore, backup, identity, account] other [webadb, shizuku, capture, new_key]";
        for (String navee : NAVEES) for (int kit = 0; kit < 4; kit++)
            expect(SetupWays.rank(g, "yes", navee, (kit & 1) != 0, (kit & 2) != 0, true), hasKey);
    }

    /**
     * Play: never Shizuku or the helper. A rider keeping the NAVEE app gets the copy route first, saying what it needs, never
     * a typed key they don't have (a typed key leads only for a rider who has one).
     */
    private static void playBuild() {
        SetupWays.Build p = SetupWays.Build.PLAY;
        require(SetupWays.offered(p).equals(Arrays.asList("webadb", "new_key", "restore", "backup", "identity", "account")), "Play's routes");
        expect(SetupWays.rank(p, "no", "keep", true, true, true), "best [webadb] other [new_key(ONLY_WITHOUT_NAVEE), restore, backup, identity, account]");
        expect(SetupWays.rank(p, "no", "keep", false, false, true),
                "best [webadb(NEEDS_COMPUTER_CABLE)] other [new_key(ONLY_WITHOUT_NAVEE), restore, backup, identity, account]");
        expect(SetupWays.rank(p, "no", "volt_only", true, true, false), "best [new_key] other [webadb(KEEPS_NAVEE), restore, backup, identity, account] note");
        expect(SetupWays.rank(p, "yes", null, false, false, false), "best [restore, backup, identity, account] other [webadb, new_key]");
    }

    /** Android 10 and older can't run Shizuku: never a best way, listed dimmed with why; the computer routes lead, saying what they need. */
    private static void olderAndroid() {
        SetupWays.Build g = SetupWays.Build.GITHUB;
        expect(SetupWays.rank(g, "no", "keep", true, true, false),
                "best [webadb, capture] other [shizuku(NEEDS_ANDROID_11), new_key(ONLY_WITHOUT_NAVEE), restore, backup, identity, account]");
        SetupWays.Ranking none = SetupWays.rank(g, "no", "keep", false, false, false);
        expect(none, "best [webadb(NEEDS_COMPUTER_CABLE), capture(NEEDS_COMPUTER_CABLE)] other [shizuku(NEEDS_ANDROID_11), new_key(ONLY_WITHOUT_NAVEE), restore, backup, identity, account]");
        require(none.first().equals(SetupWays.WEBADB), "with nothing that fits, the copy route still leads, never a new key");
        for (SetupWays.Way w : none.other) if (w.route.equals(SetupWays.SHIZUKU)) require(!w.available(), "Shizuku below Android 11 can't be chosen");
        expect(SetupWays.rank(g, "yes", null, false, false, false), "best [restore, backup, identity, account] other [webadb, shizuku(NEEDS_ANDROID_11), capture, new_key]");
    }

    /** "Not sure? Keep it for now" and no answer rank exactly as "Yes, keep it": the routes that copy the NAVEE app's key. */
    private static void notSureIsKeep() {
        for (SetupWays.Build build : SetupWays.Build.values()) for (int kit = 0; kit < 4; kit++) for (boolean a11 : new boolean[]{true, false}) {
            String keep = describe(SetupWays.rank(build, "no", "keep", (kit & 1) != 0, (kit & 2) != 0, a11));
            for (String navee : new String[]{"not_sure", null, "", "VOLT_ONLY", "no"})
                expect(SetupWays.rank(build, "no", navee, (kit & 1) != 0, (kit & 2) != 0, a11), keep);
            for (String have : new String[]{null, "", "maybe"}) expect(SetupWays.rank(build, have, "keep", (kit & 1) != 0, (kit & 2) != 0, a11), keep);
        }
    }

    /**
     * Review F09: "No, Volt only" without "No, this is my first time" (the first question never answered: setup opened an
     * import from the welcome link, then Back to the ways, then Volt only) ranks exactly as no answer: the copy routes.
     */
    private static void firstAnswerNeeded() {
        for (SetupWays.Build build : SetupWays.Build.values()) for (int kit = 0; kit < 4; kit++) for (boolean a11 : new boolean[]{true, false}) {
            boolean computer = (kit & 1) != 0, cable = (kit & 2) != 0;
            String none = describe(SetupWays.rank(build, null, null, computer, cable, a11));
            for (String have : new String[]{null, "", "maybe", "NO", " no"}) {
                SetupWays.Ranking r = SetupWays.rank(build, have, "volt_only", computer, cable, a11);
                require(!r.first().equals(SetupWays.NEW_KEY) && !r.removeFromNaveeFirst, "Volt only alone never ranks a new key first: " + have + " " + describe(r));
                expect(r, none);
            }
        }
        expect(SetupWays.rank(SetupWays.Build.GITHUB, null, "volt_only", false, false, true),
                "best [shizuku] other [webadb(NEEDS_COMPUTER_CABLE), capture(NEEDS_COMPUTER_CABLE), new_key(ONLY_WITHOUT_NAVEE), restore, backup, identity, account]");
    }

    /**
     * Review F06: after a scooter refused the key this setup made (it has an owner), "Set up another way" never recommends
     * or preselects a new key again: the copy routes lead, the new key is under Other ways with its own line, and no
     * warning card. Other answers rank as before.
     */
    private static void afterRefusal() {
        SetupWays.Build g = SetupWays.Build.GITHUB;
        expect(SetupWays.rank(g, "no", "volt_only", false, false, true, true),
                "best [shizuku] other [webadb(NEEDS_COMPUTER_CABLE), capture(NEEDS_COMPUTER_CABLE), new_key, restore, backup, identity, account]");
        expect(SetupWays.rank(g, "no", "volt_only", true, true, true, true),
                "best [webadb, shizuku, capture] other [new_key, restore, backup, identity, account]");
        expect(SetupWays.rank(g, "no", "volt_only", false, false, false, true),
                "best [webadb(NEEDS_COMPUTER_CABLE), capture(NEEDS_COMPUTER_CABLE)] other [shizuku(NEEDS_ANDROID_11), new_key, restore, backup, identity, account]");
        expect(SetupWays.rank(SetupWays.Build.PLAY, "no", "volt_only", false, false, true, true),
                "best [webadb(NEEDS_COMPUTER_CABLE)] other [new_key, restore, backup, identity, account]");
        for (SetupWays.Build build : SetupWays.Build.values()) for (String have : HAVES) for (String navee : NAVEES) {
            SetupWays.Ranking r = SetupWays.rank(build, have, navee, true, true, true, true);
            require(!r.first().equals(SetupWays.NEW_KEY) && !r.removeFromNaveeFirst && r.routes().contains(SetupWays.NEW_KEY),
                    "after a refusal a new key is listed, never first: " + describe(r));
            if (!("no".equals(have) && "volt_only".equals(navee)))
                require(r.best.equals(SetupWays.rank(build, have, navee, true, true, true).best), "a refusal re-ranks only Volt only's ways: " + describe(r));
        }
    }

    /**
     * Going back and changing an answer re-ranks from the answers alone: the ranking holds no state, so a rider who answered
     * "No, Volt only", went on, then came back and said "Yes, keep it" gets the copy routes again, and the other way round.
     * (Changing an answer never touches a key: OnboardingScreen's answers write only setup's progress; the validations check
     * that a key setup saved survives.)
     */
    private static void changingAnswers() {
        SetupWays.Build g = SetupWays.Build.GITHUB;
        String keepFirst = describe(SetupWays.rank(g, "no", "keep", true, true, true));
        SetupWays.Ranking voltOnly = SetupWays.rank(g, "no", "volt_only", true, true, true);
        require(voltOnly.first().equals(SetupWays.NEW_KEY), "Volt only: a new key");
        expect(SetupWays.rank(g, "no", "keep", true, true, true), keepFirst);
        require(SetupWays.rank(g, "yes", "volt_only", true, true, true).first().equals(SetupWays.RESTORE),
                "a NAVEE answer left over from before Yes, I have one doesn't matter");
    }

    /** Which questions a rider sees: the NAVEE question without a key; the checklist only when keeping the NAVEE app. */
    private static void questionsAsked() {
        require(!SetupWays.asksNavee("yes") && SetupWays.asksNavee("no") && SetupWays.asksNavee(null), "the NAVEE question");
        require(SetupWays.asksKit("no", "keep") && SetupWays.asksKit("no", "not_sure") && SetupWays.asksKit("no", null)
                && !SetupWays.asksKit("no", "volt_only") && !SetupWays.asksKit("yes", "keep"), "the checklist");
        require(SetupWays.keepsNavee("no", "keep").equals("yes") && SetupWays.keepsNavee("no", "volt_only").equals("no")
                && SetupWays.keepsNavee("no", "not_sure").equals("not_sure") && SetupWays.keepsNavee("yes", "volt_only").equals("not_asked")
                && SetupWays.keepsNavee(null, null).equals("not_asked") && SetupWays.keepsNavee("no", "garbage").equals("not_asked"),
                "the connection report's keeps-NAVEE words");
    }

    /** The setup record holds fixed words only: anything else, a key or a number included, is kept and read as unknown or none. */
    private static void records() {
        require(SetupWays.way("new_key").equals("new_key") && SetupWays.way("880000BC614E").equals("unknown") && SetupWays.way(null).equals("unknown"), "way");
        require(SetupWays.shown("new_key_refused").equals("new_key_refused") && SetupWays.shown(null).equals("none") && SetupWays.shown("12345678").equals("none"), "shown");
        Map<String, Object> m = SetupWays.report("880000BC614E", "12345678", "AA:BB:CC:DD:EE:FF");
        require(m.toString().equals("{recorded=true, way=unknown, keeps_navee=unknown, refusal_shown=unknown}"), "a damaged record reads as unknown: " + m);
        require(SetupWays.report(null, "yes", "none").toString().equals("{recorded=false}"), "no way recorded: nothing recorded");
        require(SetupWays.report("account", "yes", "account_refused").toString()
                .equals("{recorded=true, way=account, keeps_navee=yes, refusal_shown=account_refused}"), "an account number route's record");
        for (String route : SetupWays.ORDER) require(SetupWays.report(SetupWays.way(route), "not_sure", "none").get("way").equals(route), "every way: " + route);
        Set<String> tags = new HashSet<>();
        for (String route : SetupWays.ORDER) require(tags.add(SetupWays.tag(route)) && SetupWays.tag(route).equals("setup_way_" + route), "a card tag per way: " + route);
    }

    /**
     * The connection report's setup section (approved Dec 7): the key's route and its group (made, typed, account, file,
     * captured, unknown), and setup's record. The report without it is unchanged (the iPhone parity golden reads it).
     */
    private static void connectionReport() {
        List<ConnectionEventLog.Record> none = new ArrayList<>();
        List<String> lines = new ArrayList<>();
        String before = ConnectionReport.json("2.0.8", 36, "Synthetic Phone", "24012", "standard", 23, none, lines);
        require(!before.contains("\"setup\""), "no setup section unless a route is given");
        require(before.equals(ConnectionReport.json("2.0.8", 36, "Synthetic Phone", "24012", "standard", 23, none, lines, null,
                SetupWays.report("new_key", "no", "none"))), "no route, no section");
        String made = ConnectionReport.json("2.0.8", 36, "Synthetic Phone", "24012", "standard", 23, none, lines, KeyRoute.MADE,
                SetupWays.report("new_key", "no", "new_key_refused"));
        for (String part : new String[]{"\"setup\"", "\"key_route\": \"made\"", "\"route\": \"made\"", "\"way\": \"new_key\"", "\"keeps_navee\": \"no\"",
                "\"refusal_shown\": \"new_key_refused\"", "\"recorded\": true"})
            require(made.contains(part), "the Dec 7 case reads directly: " + part + " in " + made);
        String[][] groups = {{KeyRoute.MADE, "made"}, {KeyRoute.TYPED, "typed"}, {KeyRoute.ACCOUNT_ID, "account"}, {KeyRoute.SETUP_FILE, "file"},
                {KeyRoute.HELPER_FILE, "file"}, {KeyRoute.SHIZUKU, "captured"}, {KeyRoute.CHROME_USB, "captured"}, {KeyRoute.DESKTOP_HELPER, "captured"},
                {KeyRoute.UNKNOWN, "unknown"}, {"a_newer_route", "unknown"}, {"880000BC614E", "unknown"}};
        for (String[] g : groups) {
            require(ConnectionReport.routeGroup(g[0]).equals(g[1]), "route group of " + g[0]);
            String json = ConnectionReport.json("2.0.8", 36, "x", "", "unknown", 23, none, lines, g[0], null);
            require(json.contains("\"route\": \"" + g[1] + "\"") && json.contains("\"recorded\": false") && !json.contains("880000BC614E"),
                    "a route's group, never a key: " + json);
        }
    }

    private static void expect(SetupWays.Ranking r, String want) { require(describe(r).equals(want), "ranking " + describe(r) + "\n   wanted " + want); }

    /** A ranking in one line: best [route(detail), ...] other [...], then " note" with the remove-from-NAVEE card. */
    private static String describe(SetupWays.Ranking r) {
        return "best " + ways(r.best) + " other " + ways(r.other) + (r.removeFromNaveeFirst ? " note" : "");
    }
    private static String ways(List<SetupWays.Way> list) {
        List<String> out = new ArrayList<>();
        for (SetupWays.Way w : list) out.add(w.route + (w.detail == SetupWays.Detail.USUAL ? "" : "(" + w.detail + ")"));
        return out.toString();
    }
    private static void require(boolean ok, String message) { checks++; if (!ok) throw new AssertionError(message); }
}
