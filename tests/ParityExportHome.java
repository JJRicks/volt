package com.jjricks.volt;

import java.util.*;
import java.util.function.Predicate;

/**
 * The iPhone parity kit's golden cases for Clean Home (ios/Parity/home-v1.json; ios/README.md, "Parity kit"): the page
 * tree (HubPages: every id, its parent, path, subject, title and icon; HubRoutes), every HubSummaries decision over
 * tables of inputs with HubText's words, the Quick access catalogue and Clean's own actions (HomeQuickActions: known,
 * defaults over tables and for every model in the catalogue, the saved form for scripted values),
 * QuickActionLayout's and CleanHeaderFit's rules over grids of widths and names (a fixed width per character), and
 * LockTapQueue over scripted taps and clocks.
 *
 * The per-model defaults answer HomeQuickDefaults' questions from Volt's own resolver for a scooter described only by
 * its model ID (BleController.controlOffered and HomeQuickDefaults.quickControl's rules, no status and no runtime).
 */
final class ParityExportHome {
    private ParityExportHome() {}

    static String build() {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportHome.java")
                .key("covers").str("HubPages, HubRoutes, HubSummaries, HubText, QuickAccessActions, HomeQuickActions, HomeQuickDefaults, QuickActionLayout, CleanHeaderFit, LockTapQueue, HomeReadings");
        pages(out);
        routes(out);
        summaries(out);
        quick(out);
        layout(out);
        header(out);
        lockTaps(out);
        readings(out);
        out.close('}');
        return out.toString();
    }

    private static String en(Msg m) { return m == null ? null : m.english(); }
    private static void strOrNull(ParityExport.Json out, String s) { if (s == null) out.nul(); else out.str(s); }
    private static void intOrNull(ParityExport.Json out, Integer i) { if (i == null) out.nul(); else out.num(i); }
    private static void boolOrNull(ParityExport.Json out, Boolean b) { if (b == null) out.nul(); else out.bool(b); }

    // ---- Pages and routes ----

    private static void pages(ParityExport.Json out) {
        out.key("pages").open('[');
        List<String> ids = new ArrayList<>(HubPages.ALL);
        ids.addAll(Arrays.asList("scooter", "stats", "rides", "more", "bogus", ""));
        ids.add(null);
        for (String id : ids) {
            out.open('{').key("id"); strOrNull(out, id);
            out.key("known").bool(HubPages.known(id)).key("canonical").str(HubPages.canonical(id)).key("parent"); strOrNull(out, HubPages.parent(id));
            out.key("path").str(String.join(" ", HubPages.path(id))).key("depth").num(HubPages.depth(id)).key("subject").str(HubPages.subjectOf(id))
                    .key("app").bool(HubPages.appPage(id)).key("icon").str(HubPages.icon(id)).key("title"); strOrNull(out, en(HubText.title(id)));
            out.key("short"); strOrNull(out, en(HubText.shortTitle(id)));
            out.close('}');
        }
        out.close(']');
        out.key("all").str(String.join(" ", HubPages.ALL)).key("subjects").str(String.join(" ", HubPages.SUBJECTS));
    }

    private static void routes(ParityExport.Json out) {
        out.key("routes").open('[');
        List<String> ids = new ArrayList<>();
        for (QuickAccessActions.Entry e : QuickAccessActions.catalog()) ids.add(e.id);
        ids.addAll(Arrays.asList("riding", "record", "bogus"));
        for (String id : ids) {
            out.open('{').key("id").str(id).key("page"); strOrNull(out, HubRoutes.pageFor(id));
            out.key("sheet"); strOrNull(out, HubRoutes.sheetFor(id));
            out.close('}');
        }
        out.close(']');
        out.key("forFeature").open('[');
        for (ScooterCommands.Feature f : ScooterCommands.catalog()) {
            out.open('{').key("key").str(f.key).key("lab"); strOrNull(out, HubRoutes.forFeature(f, true));
            out.key("plain"); strOrNull(out, HubRoutes.forFeature(f, false));
            out.close('}');
        }
        out.close(']');
    }

    // ---- Summaries ----

    private static void summaries(ParityExport.Json out) {
        out.key("summaries").open('{');
        Integer[] toggles = {null, 0, 1, 2, -1};
        out.key("lights").open('[');
        for (boolean offered : new boolean[]{false, true}) for (Integer tail : toggles) for (Integer auto : toggles) {
            HubSummaries.Lights l = HubSummaries.lights(offered, tail, auto);
            out.open('{').key("offered").bool(offered).key("tail"); intOrNull(out, tail);
            out.key("auto"); intOrNull(out, auto);
            out.key("result"); strOrNull(out, l == null ? null : l.name());
            out.key("words"); strOrNull(out, l == null ? null : en(l == HubSummaries.Lights.AUTO ? HubText.automaticLights() : HubText.tailLight(l == HubSummaries.Lights.ON)));
            out.close('}');
        }
        out.close(']');
        out.key("battery").open('[');
        Integer[] percents = {null, -1, 0, 55, 80, 100, 101};
        Boolean[] charging = {null, false, true};
        for (boolean offered : new boolean[]{false, true}) for (Integer limit : percents) for (Integer level : percents) for (Boolean c : charging) {
            HubSummaries.Battery b = HubSummaries.battery(offered, limit, level, c);
            out.open('{').key("offered").bool(offered).key("limit"); intOrNull(out, limit);
            out.key("level"); intOrNull(out, level);
            out.key("charging"); boolOrNull(out, c);
            if (b == null) out.key("result").nul();
            else {
                CharSequence shown = Fmt.percent(Fmt.integerNumber(b.percent));
                out.key("result").str(b.percent + " " + b.limit + " " + b.charging)
                        .key("words").str(en(b.limit ? HubText.batteryLimit(shown, b.charging) : HubText.batteryLevel(shown, b.charging)));
            }
            out.close('}');
        }
        out.close(']');
        out.key("card").open('[');
        for (Boolean c : charging) for (boolean live : new boolean[]{false, true}) for (Integer limit : percents) {
            HubSummaries.CardState s = HubSummaries.card(c, live, limit);
            out.open('{').key("charging"); boolOrNull(out, c);
            out.key("live").bool(live).key("limit"); intOrNull(out, limit);
            out.key("result"); strOrNull(out, s == null ? null : s.name());
            out.close('}');
        }
        out.close(']');
        Double[] healths = {null, Double.NaN, Double.POSITIVE_INFINITY, -3.0, 0.0, 0.4, 0.5, 1.0, 50.5, 99.5, 100.0, 100.2};
        out.key("health").open('[');
        for (Double h : healths) for (boolean live : new boolean[]{false, true}) {
            out.open('{').key("number"); if (h == null) out.nul(); else out.dbl(h);
            out.key("live").bool(live).key("result"); intOrNull(out, HubSummaries.health(h, live));
            out.close('}');
        }
        out.close(']');
        Double[] temps = {null, Double.NaN, Double.NEGATIVE_INFINITY, -41.0, -40.0, 25.5, 100.0, 100.1};
        out.key("temperature").open('[');
        for (Double t : temps) for (boolean live : new boolean[]{false, true}) {
            Double r = HubSummaries.packTemperature(t, live);
            out.open('{').key("number"); if (t == null) out.nul(); else out.dbl(t);
            out.key("live").bool(live).key("result"); if (r == null) out.nul(); else out.dbl(r);
            out.close('}');
        }
        out.close(']');
        out.key("driveMode").open('[');
        Set<Integer> products = new TreeSet<>(Arrays.asList(0, 2538, 2213, 2305, 2546));
        for (DeviceDescriptor d : descriptors()) products.add(ModelRegistry.driveModeLabelProduct(d));
        Double[] codes = {null, Double.NaN, 0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 7.0, 11.0, 99.0};
        for (int product : products) for (Double code : codes) {
            String label = Telemetry.drivingModeLabel(product, code);
            out.open('{').key("product").num(product).key("code"); if (code == null) out.nul(); else out.dbl(code);
            out.key("label").str(label).key("mode"); strOrNull(out, HubSummaries.driveMode(label));
            out.close('}');
        }
        out.close(']');
        out.key("controls").open('[');
        for (String mode : new String[]{"Sport", "Eco 15 mph", "D"}) for (boolean cruise : new boolean[]{false, true})
            out.open('{').key("mode").str(mode).key("cruise").bool(cruise).key("words").str(en(HubText.controls(mode, cruise))).close('}');
        out.close(']');
        out.key("security").open('[');
        for (Boolean pin : charging) for (Boolean prox : charging) {
            HubSummaries.Security s = HubSummaries.security(pin, prox);
            out.open('{').key("pin"); boolOrNull(out, pin);
            out.key("proximity"); boolOrNull(out, prox);
            out.key("words"); strOrNull(out, s == null ? null : en(HubText.security(s.pin, s.proximity)));
            out.close('}');
        }
        out.close(']');
        out.key("service").open('[');
        for (boolean on : new boolean[]{false, true}) for (int due : new int[]{0, 1, 3}) for (int soon : new int[]{0, 2})
            out.open('{').key("on").bool(on).key("due").num(due).key("soon").num(soon).key("result").str(HubSummaries.service(on, due, soon).name()).close('}');
        out.close(']');
        out.key("rescan").open('[');
        for (boolean rec : new boolean[]{false, true}) for (boolean ended : new boolean[]{false, true}) for (boolean known : new boolean[]{false, true})
            for (long since : new long[]{0, 29_999, 30_000, 45_000})
                out.open('{').key("recording").bool(rec).key("ended").bool(ended).key("known").bool(known).key("since").num(since)
                        .key("result").bool(HubSummaries.rescanRides(rec, ended, known, since, 30_000)).close('}');
        out.close(']');
        out.key("takeFound").open('[');
        Long[] ends = {null, 1_000L, 2_000L};
        for (boolean rec : new boolean[]{false, true}) for (Long own : ends) for (Long found : ends) {
            out.open('{').key("recording").bool(rec).key("own"); if (own == null) out.nul(); else out.num(own);
            out.key("found"); if (found == null) out.nul(); else out.num(found);
            out.key("result").bool(HubSummaries.takeFoundRide(rec, own, found)).close('}');
        }
        out.close(']');
        out.key("words").open('{').key("clear").str(en(HubText.serviceClear())).key("data").str(en(HubText.dataSummary()))
                .key("rideNone").str(en(HubText.rideNone())).key("rideRecording").str(en(HubText.rideRecording("12:34")))
                .key("rideToday").str(en(HubText.rideLastToday("3.1 mi"))).key("rideYesterday").str(en(HubText.rideLastYesterday("3.1 mi")))
                .key("rideOn").str(en(HubText.rideLastOn("3.1 mi", "Nov 3"))).close('}');
        out.close('}');
    }

    // ---- Quick actions ----

    static List<DeviceDescriptor> descriptors() {
        Set<String> pids = new LinkedHashSet<>(Arrays.asList(ModelRegistry.LISTED));
        pids.addAll(ModelRegistry.knownModels().keySet());
        pids.addAll(Arrays.asList("25382", "25381", "24431", "9999", "0", ""));
        List<DeviceDescriptor> out = new ArrayList<>();
        for (String pid : pids) out.add(DeviceDescriptor.of(null, pid, pid.isEmpty() ? 0 : 1, null, false, DeviceDescriptor.Transport.STANDARD, 0));
        return out;
    }

    private static List<String> pidsOf(List<DeviceDescriptor> ds) {
        List<String> out = new ArrayList<>();
        for (DeviceDescriptor d : ds) out.add(d.advertisedPid);
        return out;
    }

    /** BleController.controlOffered for a scooter described only by d (not simulating). */
    static boolean controlOffered(DeviceDescriptor d, String key) {
        CapabilityResolver.Decision decision = CapabilityResolver.decide(key, d, null, null);
        return decision.support == CapabilityResolver.Support.KNOWN_ENCODING
                || d.pidSource() == DeviceDescriptor.PidSource.NONE && !ScooterCommands.oemOnly(key);
    }

    /** HomeQuickDefaults.quickControl's rules, the decision from Volt's resolver for d (null: no scooter service). */
    static boolean quickControl(DeviceDescriptor d, String key) {
        ScooterCommands.Feature feature = ScooterCommands.find(key);
        if (feature == null || feature.sensitive) return false;
        if (d == null) return !feature.experimental;
        if (!controlOffered(d, key)) return false;
        CapabilityResolver.Decision decision = CapabilityResolver.decide(key, d, null, null);
        FeatureVariant variant = decision.variant;
        if (variant != null && variant.lab) return false;
        if (!feature.experimental) return true;
        return variant != null && variant.decode != FeatureVariant.Decode.UT5_FEATURE && decision.support == CapabilityResolver.Support.KNOWN_ENCODING;
    }

    private static void quick(ParityExport.Json out) {
        out.key("quick").open('{');
        out.key("catalog").open('[');
        for (QuickAccessActions.Entry e : QuickAccessActions.catalog()) {
            out.open('{').key("id").str(e.id).key("label").str(en(e.label())).key("short").str(en(e.shortLabel())).key("icon").str(e.icon)
                    .key("group").str(en(e.groupLabel())).key("feature"); strOrNull(out, e.featureKey);
            out.key("direct").bool(e.directToggle()).close('}');
        }
        out.close(']');
        out.key("own").open('[');
        for (String id : new String[]{HomeQuickActions.RIDING, HomeQuickActions.RECORD, HomeQuickActions.CHARGE_ALERTS}) {
            QuickAccessActions.Entry e = HomeQuickActions.entry(id);
            out.open('{').key("id").str(e.id).key("label").str(en(e.label())).key("short").str(en(e.shortLabel())).key("icon").str(e.icon)
                    .key("group").str(en(e.groupLabel())).close('}');
        }
        out.close(']');
        out.key("ownEntries").open('[');
        for (boolean alerts : new boolean[]{false, true}) {
            List<String> ids = new ArrayList<>();
            for (QuickAccessActions.Entry e : HomeQuickActions.ownEntries(alerts)) ids.add(e.id);
            out.str(String.join(" ", ids));
        }
        out.close(']');
        out.key("known").open('[');
        List<String> ids = new ArrayList<>();
        for (QuickAccessActions.Entry e : QuickAccessActions.catalog()) ids.add(e.id);
        ids.addAll(Arrays.asList("riding", "record", "bogus", "", "feature:nope", "feature:", "section:Nope", "Riding"));
        for (String id : ids) out.open('{').key("id").str(id).key("known").bool(HomeQuickActions.known(id))
                .key("starts").bool(HomeQuickActions.startsRide(id, false)).key("ends").bool(HomeQuickActions.endsRide(id, true)).close('}');
        out.open('{').key("id").nul().key("known").bool(HomeQuickActions.known(null)).close('}');
        out.close(']');
        out.key("defaults").open('[');
        List<List<String>> offeredSets = Arrays.asList(null, Collections.<String>emptyList(), HomeQuickActions.CONTROL_ORDER,
                Arrays.asList("traction_control"), Arrays.asList("energy_recovery", "overspeed_control"),
                Arrays.asList("parking_assist", "cruise_control"), Arrays.asList("hill_descent_control"), Arrays.asList("pin", "proximity_key", "nope"));
        for (boolean done : new boolean[]{false, true}) for (boolean alerts : new boolean[]{false, true}) for (int i = 0; i < offeredSets.size(); i++) {
            List<String> set = offeredSets.get(i);
            Predicate<String> p = set == null ? null : set::contains;
            out.open('{').key("done").bool(done).key("alerts").bool(alerts).key("offered");
            if (set == null) out.nul(); else out.str(String.join(" ", set));
            out.key("result").str(String.join(" ", HomeQuickActions.defaults(done, alerts, p))).close('}');
        }
        out.close(']');
        out.key("models").open('[');
        List<DeviceDescriptor> ds = descriptors();
        List<String> pids = pidsOf(ds);
        for (int i = 0; i < ds.size(); i++) {
            DeviceDescriptor d = ds.get(i);
            boolean doneBy = controlOffered(d, "timed_charging") && controlOffered(d, "charge_start");
            boolean alerts = ChargeAlertPolicy.offered(d);
            out.open('{').key("pid").str(pids.get(i)).key("doneBy").bool(doneBy).key("alerts").bool(alerts)
                    .key("result").str(String.join(" ", HomeQuickActions.defaults(doneBy, alerts, key -> quickControl(d, key)))).close('}');
        }
        out.close(']');
        // HomeQuickDefaults.forScooter(null): no scooter service, so the UT5 MAX catalogue's answers.
        out.key("noScooter").str(String.join(" ", HomeQuickActions.defaults(true, false, key -> quickControl(null, key))));
        out.key("saved").open('[');
        List<String> base = HomeQuickActions.defaults(true, false, HomeQuickActions.CONTROL_ORDER::contains);
        String[] stored = {null, "", " ", " , ,", "riding,record", "record,record,bogus,lights,stats,rides",
                "feature:cruise_control, riding ,charge_alerts,feature:pin,section:Security", "a,b,c,d,e", "rides,controls,stats,lights,riding",
                "feature:headlight,feature:nope,more:Lab", ",,riding,,", "Riding,RECORD", "controls"};
        for (String s : stored) for (List<String> defaults : Arrays.asList(base, (List<String>) null)) {
            out.open('{').key("stored"); strOrNull(out, s);
            out.key("defaults"); if (defaults == null) out.nul(); else out.str(String.join(" ", defaults));
            List<String> parsed = HomeQuickActions.parse(s);
            out.key("parsed"); if (parsed == null) out.nul(); else out.str(String.join("|", parsed));
            out.key("load").str(String.join(" ", HomeQuickActions.load(s, defaults))).close('}');
        }
        out.close(']');
        out.key("encode").open('[');
        List<List<String>> lists = Arrays.asList(Arrays.asList("riding", "record", "feature:cruise_control", "rides"), Arrays.asList("a,b", "", "riding"),
                Collections.<String>emptyList(), Arrays.asList("section:Dashboard & sound", "more:App"));
        for (List<String> list : lists) out.open('{').key("ids").str(String.join("|", list)).key("encoded").str(HomeQuickActions.encode(list)).close('}');
        out.close(']');
        out.key("key").str(HomeQuickActions.key("abc-1"));
        out.close('}');
    }

    // ---- Layout ----

    /** A fixed width per character at the full size: capitals 9, spaces 3.5, digits and others 7.5, lower case 7. */
    static float width(String text) {
        float w = 0;
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            w += Character.isUpperCase(c) ? 9f : c == ' ' ? 3.5f : Character.isLowerCase(c) ? 7f : 7.5f;
        }
        return w;
    }

    private static String name(QuickActionLayout.Name n) { return n.iconOnly() ? "-" : n.text + "@" + n.scale; }

    private static void layout(ParityExport.Json out) {
        out.key("layout").open('{');
        out.key("columns").open('[');
        for (float w : new float[]{0, 60, 120, 200, 250, 274, 275, 300, 360, 412}) for (int count = 0; count <= 5; count++) {
            int columns = QuickActionLayout.columns(w, count);
            float column = QuickActionLayout.column(w, columns);
            out.open('{').key("width").str(Float.toString(w)).key("count").num(count).key("columns").num(columns).key("column").str(Float.toString(column))
                    .key("circle").num(QuickActionLayout.circleDp(column)).key("room").str(Float.toString(QuickActionLayout.room(column))).close('}');
        }
        out.close(']');
        String[][] ladders = {{"Ride"}, {"Record ride", "Record"}, {"Charge done by", "Charge by"}, {"Cruise control", "Cruise"},
                {"Search settings", "Search"}, {"Traction control"}, {"Controle de cruzeiro", "Cruzeiro"}, {"Batteriewarnungen", "Warnungen"},
                {"", null, "Lights"}, {}, {"Live Stats", "Live Stats", "Stats"}, {"Bolts & folding", "Bolts"}};
        out.key("oneWordFirst").open('[');
        for (String[] l : ladders) {
            out.open('{').key("in").str(String.join("|", nonNull(l))).key("out").str(String.join("|", nonNull(QuickActionLayout.oneWordFirst(l)))).close('}');
        }
        out.close(']');
        out.key("firstNames").str(QuickActionLayout.firstNames(", ", Arrays.asList(ladders)));
        out.key("name").open('[');
        for (float room = 20; room <= 120; room += 7.5f) for (String[] l : ladders) {
            out.open('{').key("room").str(Float.toString(room)).key("ladder").str(String.join("|", nonNull(l)))
                    .key("name").str(name(QuickActionLayout.name(room, ParityExportHome::width, l))).close('}');
        }
        out.close(']');
        out.key("names").open('[');
        String[][][] rows = {{ladders[0], ladders[1], ladders[2], ladders[3]}, {ladders[0], ladders[6], ladders[5], ladders[7]},
                {ladders[4], ladders[9], ladders[10], ladders[11]}, {ladders[5], ladders[5], ladders[5], ladders[5]}};
        for (float room = 30; room <= 110; room += 5) for (int r = 0; r < rows.length; r++) {
            QuickActionLayout.Name[] names = QuickActionLayout.names(room, ParityExportHome::width, rows[r]);
            List<String> shown = new ArrayList<>();
            for (QuickActionLayout.Name n : names) shown.add(name(n));
            out.open('{').key("room").str(Float.toString(room)).key("row").num(r).key("names").str(String.join(" | ", shown)).close('}');
        }
        out.close(']');
        out.key("looks").open('[');
        for (Integer v : new Integer[]{null, 0, 1, 2}) for (boolean live : new boolean[]{false, true})
            out.str("lock " + v + " " + live + " " + QuickActionLayout.lock(v, live));
        for (Integer level : new Integer[]{null, 0, 80}) for (Integer low : new Integer[]{null, 20})
            out.str("alerts " + level + " " + low + " " + QuickActionLayout.alerts(level, low));
        for (Integer v : new Integer[]{null, 0, 1, 2}) for (Integer off : new Integer[]{null, 0}) for (boolean live : new boolean[]{false, true})
            out.str("setting " + v + " " + off + " " + live + " " + QuickActionLayout.setting(v, off, live));
        for (boolean armed : new boolean[]{false, true}) for (boolean live : new boolean[]{false, true})
            out.str("schedule " + armed + " " + live + " " + QuickActionLayout.schedule(armed, live));
        out.close(']');
        out.close('}');
    }

    private static List<String> nonNull(String[] l) {
        List<String> out = new ArrayList<>();
        for (String s : l) out.add(s == null ? "~" : s);
        return out;
    }

    private static void header(ParityExport.Json out) {
        out.key("header").open('{');
        out.key("names").open('[');
        String[] texts = {null, "", "  ", "Commuter", "UT5 MAX", "Joel's scooter", "My very long scooter name here",
                "Supercalifragilisticexpialidocious", "A B C D E F G H I J", "Scooter  with   spaces"};
        for (float row = 120; row <= 420; row += 30) for (String t : texts) {
            float room = CleanHeaderFit.nameRoomDp(row);
            CleanHeaderFit.Name n = CleanHeaderFit.name(t, room, ParityExportHome::width);
            out.open('{').key("row").str(Float.toString(row)).key("text"); strOrNull(out, t);
            out.key("room").str(Float.toString(room)).key("name").str(n.lines + " " + n.scale + " " + n.clipped).close('}');
        }
        out.close(']');
        out.key("rooms").open('[');
        for (int buttons = -1; buttons <= 3; buttons++) out.str(buttons + " " + CleanHeaderFit.buttonsDp(buttons) + " " + CleanHeaderFit.nameRoomDp(300, buttons) + " " + CleanHeaderFit.nameRoomDp(50, buttons));
        out.close(']');
        out.key("heights").open('[');
        for (float status : new float[]{-5, 0, 17.5f, 20}) for (float name : new float[]{30, 48, 61.5f, 90})
            out.str(status + " " + name + " " + CleanHeaderFit.statusTargetDp(status) + " " + CleanHeaderFit.nameRowDp(name) + " " + CleanHeaderFit.heightDp(status, name));
        out.close(']');
        out.key("minScale").str(Float.toString(CleanHeaderFit.minScale()));
        out.close('}');
    }

    // ---- Lock taps ----

    private static Boolean bool(String s) { return s.equals("-") ? null : s.equals("1"); }

    private static void lockTaps(ParityExport.Json out) {
        out.key("lockTaps").open('{');
        out.key("gates").open('[');
        for (CapabilityResolver.Reason reason : CapabilityResolver.Reason.values())
            for (boolean available : new boolean[]{false, true}) for (boolean off : new boolean[]{false, true}) for (boolean pending : new boolean[]{false, true})
                out.str(reason.name() + " " + available + " " + off + " " + pending + " " + LockTapQueue.gate(available, reason, off, pending).name());
        out.close(']');
        String[][] scripts = {
            // A tap in the first moments: held while the gate waits, then sent once, then confirmed.
            {"req 0 1 1000", "step 1500 1 0 0 WAIT", "step 3000 1 0 0 WAIT", "step 4000 1 0 0 OPEN", "sent", "step 4200 1 0 1 OPEN", "step 4800 1 1 0 OPEN"},
            // The hold runs out: never sent late, even when the gate opens on the first look past it.
            {"req 1 0 0", "step 4999 1 1 0 WAIT", "step 5000 1 1 0 WAIT", "step 5001 1 1 0 OPEN", "take", "take"},
            // A tap back cancels; a second tap the same way changes nothing; a tap while sent is refused.
            {"req 0 1 10", "req 0 1 20", "req 0 0 30", "req 0 1 40", "sent", "req 0 0 50", "step 60 1 0 0 OPEN", "take"},
            // The connection drops while waiting, and after sending.
            {"req 0 1 0", "step 100 0 0 0 OPEN", "take", "req 0 1 200", "sent", "step 300 0 0 1 OPEN", "take"},
            // Unknown state: no tap. Sending: a redraw from inside the send changes nothing.
            {"req - 1 0", "req 1 0 0", "sending 1", "step 100 1 1 0 OPEN", "sending 0", "step 200 1 1 0 REFUSE", "refused", "step 300 1 1 0 OPEN"},
            // A hard refusal while another write is in flight; and after sending, reject does nothing.
            {"req 0 1 0", "reject Riding", "take", "req 0 1 10", "sent", "reject Riding", "step 20 1 0 0 OPEN", "take"},
            // Riding mode: stopped-only taps hold until still, then go back after the hold; the gate closing puts them back.
            {"req 0 1 0 1", "still 100 0 Stop_first", "still 5000 0 Stop_first", "still 5001 0 Stop_first", "take",
             "req 0 1 6000 1", "closed 1 Hidden", "closed 0 Hidden", "take", "req 0 1 7000 1", "still 7100 1 Stop_first", "step 7200 1 0 0 OPEN"},
        };
        out.key("scripts").open('[');
        for (String[] script : scripts) {
            LockTapQueue q = new LockTapQueue();
            out.open('[');
            for (String line : script) {
                String[] p = line.split(" ");
                String result;
                switch (p[0]) {
                    case "req": result = String.valueOf(q.request(bool(p[1]), p[2].equals("1"), Long.parseLong(p[3]), p.length > 4 && p[4].equals("1"))); break;
                    case "step": result = q.step(Long.parseLong(p[1]), p[2].equals("1"), bool(p[3]), p[4].equals("1"), LockTapQueue.Gate.valueOf(p[5])).name(); break;
                    case "sent": q.sent(); result = "-"; break;
                    case "sending": q.sending(p[1].equals("1")); result = "-"; break;
                    case "refused": q.refused(); result = "-"; break;
                    case "reject": result = q.reject(p[1].replace('_', ' ')).name(); break;
                    case "still": result = q.untilStill(Long.parseLong(p[1]), p[2].equals("1"), p[3].replace('_', ' ')).name(); break;
                    case "closed": result = q.stoppedGateClosed(p[1].equals("1"), p[2].replace('_', ' ')).name(); break;
                    case "take": {
                        LockTapQueue.Failure kind = q.failureKind();
                        String text = q.takeFailure();
                        result = (kind == null ? "-" : kind.name()) + " " + (text == null ? "-" : text);
                        break;
                    }
                    default: throw new IllegalStateException(line);
                }
                out.open('{').key("op").str(line).key("result").str(result).key("waiting").bool(q.waiting()).key("target"); boolOrNull(out, q.target());
                out.key("at").num(q.requestedAt()).key("stoppedOnly").bool(q.stoppedOnly()).key("shown0"); boolOrNull(out, q.shown(false));
                out.close('}');
            }
            out.close(']');
        }
        out.close(']');
        out.close('}');
    }

    // ---- Overview readings ----

    private static void readings(ParityExport.Json out) {
        out.key("readings").open('{');
        out.key("catalog").open('[');
        for (String key : HomeReadings.catalog()) out.str(key + " " + HomeReadings.group(key));
        out.close(']');
        out.key("key").str(HomeReadings.key(0, "p1") + " " + HomeReadings.key(1, "p1"));
        List<String> picks = new ArrayList<>(Arrays.asList(null, "", "bogus", "odometer_km", "driving_mode", "battery_percent", "voltage_v",
                "speed_kmh", "stored_trips", "ride_read_raw"));
        picks.add(HomeReadings.catalog().get(HomeReadings.catalog().size() - 1));
        out.key("resolve").open('[');
        for (String a : picks) for (String b : picks) {
            List<String> r = HomeReadings.resolve(a, b);
            out.open('{').key("first"); strOrNull(out, a);
            out.key("second"); strOrNull(out, b);
            out.key("result").str(String.join(" ", r)).close('}');
        }
        out.close(']');
        out.key("load").open('[');
        Map<String, String> stored = new HashMap<>();
        stored.put(HomeReadings.key(0, "p1"), "voltage_v");
        stored.put(HomeReadings.key(1, "p1"), "odometer_km");
        stored.put(HomeReadings.key(0, "p2"), "driving_mode");
        for (String profile : new String[]{null, "", "p1", "p2", "p3"}) {
            out.open('{').key("profile"); strOrNull(out, profile);
            out.key("result").str(String.join(" ", HomeReadings.load(stored::get, profile)));
            out.key("noStore").str(String.join(" ", HomeReadings.load(null, profile))).close('}');
        }
        out.close(']');
        out.key("choose").open('[');
        List<List<String>> currents = Arrays.asList(null, Arrays.asList("odometer_km"), Arrays.asList("odometer_km", "driving_mode"),
                Arrays.asList("voltage_v", "odometer_km"), Arrays.asList("bogus", "bogus"));
        for (int c = 0; c < currents.size(); c++) for (int slot = -1; slot <= 2; slot++) for (String pick : picks) {
            List<String> current = currents.get(c);
            out.open('{').key("current"); if (current == null) out.nul(); else out.str(String.join(" ", current));
            out.key("slot").num(slot).key("pick"); strOrNull(out, pick);
            out.key("result").str(String.join(" ", HomeReadings.choose(current, slot, pick))).close('}');
        }
        out.close(']');
        out.close('}');
    }
}
