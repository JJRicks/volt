package com.jjricks.volt;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/**
 * The iPhone Controls page's golden cases (ios/README.md, "Parity kit"): ios/Parity/controls-ui-v1.json, replayed by
 * ios/VoltKit/Tests/VoltKitTests/ControlsUiParityTests.swift. Registered in ParityExport.main.
 *
 * Covers ControlsPages (every page's rows, cards, links, Lab entries and pageOf) and which rows a model offers, by
 * MainActivity's rules (offered, rowOffered, topSpeedCard, labOffered) over the model's own decisions: decide() with no
 * status and no runtime, as the iPhone page lists them before it reads live state. One deliberate difference, named
 * here so it is checked: Android's controlOffered also shows the UT5 MAX catalogue rows (unavailable) for a profile
 * with no identity evidence, and offers Range estimate everywhere for Volt's own estimate; the iPhone lists only what
 * the resolver maps for this model (an unknown model gets readings and lock only).
 */
final class ParityExportControlsUi {
    private ParityExportControlsUi() { }

    /** The models the page cases run for: a serial and an advertised model ID each. */
    static final String[][] MODELS = {
            {"N2538000US0000001", "25382"}, {"N25380000EU123456", "25382"}, {"", "25382"}, {"", ""}, {"", "9999"},
            {"N23452000EU123456", "23452"}, {"N25460000IT123456", "25462"}, {"", "22131"}, {"", "24182"}, {"", "25852"},
            {"", "24162"}, {"", "26202"}, {"", "26192"}, {"", "25472"}, {"", "27452"}, {"", "25431"}, {"", "26572"},
            {"", "24492"}, {"", "25292"}, {"", "24432"}, {"", "25092"}, {"", "24012"}, {"", "24412"}, {"", "25172"},
            {"", "24022"}, {"", "25452"}, {"", "24422"}, {"", "25182"}, {"", "25362"}, {"", "26142"}, {"", "23221"},
            {"", "23341"}, {"", "23263"}, {"", "23141"}, {"", "23271"}, {"", "24362"}, {"", "23281"}, {"", "24372"},
            {"", "26232"}, {"", "23291"}, {"", "24382"}, {"", "23261"}, {"", "24172"}, {"", "24222"}, {"", "26342"},
            {"", "25732"}, {"", "26112"}, {"", "26122"}, {"", "26432"}, {"", "23531"}, {"", "25042"}, {"", "25052"},
            {"", "25062"}};

    static String build(java.nio.file.Path root) {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportControlsUi.java")
                .key("covers").str("ControlsPages and MainActivity's offered, rowOffered, topSpeedCard and labOffered by model");

        // MainActivity.RESULT_CHIP_MS, read from the source (MainActivity is an Android class the JVM suite doesn't compile).
        String main;
        try { main = new String(java.nio.file.Files.readAllBytes(root.resolve("src/com/jjricks/volt/MainActivity.java")), "UTF-8"); }
        catch (java.io.IOException e) { throw new RuntimeException(e); }
        java.util.regex.Matcher chip = java.util.regex.Pattern.compile("RESULT_CHIP_MS=(\\d+)").matcher(main);
        if (!chip.find()) throw new IllegalStateException("RESULT_CHIP_MS not found");
        out.key("resultChipMs").num(Long.parseLong(chip.group(1)));

        // LockSliderGeometry, and LockControl's release rule (previewX > width / 2).
        out.key("slider").open('[');
        float[][] sizes = {{390, 64}, {361, 58}, {343, 72}, {100, 120}, {80, 40}, {0, 0}, {1032, 58}, {58, 58}, {116, 30}};
        for (float[] size : sizes) {
            for (boolean rtl : new boolean[] {false, true}) {
                LockSliderGeometry g = new LockSliderGeometry(size[0], size[1], 58, 5, rtl);
                out.open('{').key("width").dbl(size[0]).key("height").dbl(size[1]).key("rtl").bool(rtl)
                        .key("diameter").dbl(g.diameter).key("radius").dbl(g.radius).key("firstCenter").dbl(g.firstCenter).key("travel").dbl(g.travel);
                out.key("centers").open('[');
                for (float p : new float[] {-0.5f, 0, 0.25f, 0.5f, 0.75f, 1, 1.5f}) out.open('[').dbl(p).dbl(g.centerFor(p)).close(']');
                out.close(']');
                out.key("positions").open('[');
                for (float x : new float[] {-10, 0, 20, size[0] / 4, size[0] / 2, size[0] / 2 + 1, size[0] * 3 / 4, size[0], size[0] + 10}) {
                    out.open('[').dbl(x).dbl(g.positionFor(x)).bool(x > size[0] / 2f).close(']');
                }
                out.close(']');
                out.close('}');
            }
        }
        out.close(']');

        out.key("never").open('[');
        for (String id : ControlsPages.NEVER) out.str(id);
        out.close(']');

        out.key("pages").open('[');
        for (String page : ControlsPages.pages()) {
            ControlsPages.Spec spec = ControlsPages.spec(page);
            out.open('{').key("page").str(page).key("topSpeed").bool(spec.topSpeed).key("search").bool(spec.search);
            out.key("rows").open('[');
            for (String id : spec.rows) out.str(id);
            out.close(']');
            out.key("cards").open('[');
            for (List<String> card : ControlsPages.cards(spec)) {
                out.open('[');
                for (String id : card) out.str(id);
                out.close(']');
            }
            out.close(']');
            out.key("linksCardFrom").num(ControlsPages.linksCardFrom(spec));
            out.close('}');
        }
        out.close(']');

        List<String> ids = new ArrayList<String>();
        for (ScooterCommands.Feature f : ScooterCommands.catalog()) ids.add(f.key);
        for (ScooterCommands.Feature f : ScooterCommands.oemOnly()) ids.add(f.key);
        ids.addAll(Arrays.asList("clock_sync", "charge_done", "charge_live", "charge_history", "usable_energy", "charger",
                "headlight_info", "nothing"));
        out.key("pageOf").open('[');
        for (String id : ids) {
            String page = ControlsPages.pageOf(id);
            out.open('{').key("id").str(id).key("page");
            if (page == null) out.nul(); else out.str(page);
            out.close('}');
        }
        out.close(']');

        out.key("labEntryShown").open('[');
        for (int i = 0; i < 8; i++) {
            boolean a = (i & 1) != 0, b = (i & 2) != 0, c = (i & 4) != 0;
            out.open('[').bool(a).bool(b).bool(c).bool(ControlsPages.labEntryShown(a, b, c)).close(']');
        }
        out.close(']');

        out.key("models").open('[');
        for (String[] m : MODELS) {
            DeviceDescriptor d = DeviceDescriptor.of(m[0], m[1], m[1].isEmpty() ? 0 : 1, null, false, DeviceDescriptor.Transport.STANDARD, 0);
            List<String> lab = ModelRegistry.experimental(d);
            out.open('{').key("serial").str(m[0]).key("advertisedPid").str(m[1]);
            out.key("lab").open('[');
            for (String k : lab) out.str(k);
            out.close(']');
            out.key("topSpeedCard").bool(topSpeedCard(d));
            out.key("rows").open('[');
            for (String key : ids) {
                if (!ScooterCommands.known(key)) continue;
                boolean ordinary = rowOffered(key, d) || key.equals("maximum_speed") && topSpeedCard(d);
                out.open('{').key("key").str(key).key("rowOffered").bool(rowOffered(key, d))
                        .key("labOffered").bool(labOffered(key, d, lab)).key("ordinary").bool(ordinary).close('}');
            }
            out.close(']');
            out.key("links").open('[');
            for (String page : ControlsPages.pages()) {
                final DeviceDescriptor dd = d;
                final List<String> ll = lab;
                boolean shown = ControlsPages.linkShown(page, id -> !ScooterCommands.known(id) ? false
                        : rowOffered(id, dd) || id.equals("maximum_speed") && topSpeedCard(dd) || labOffered(id, dd, ll));
                out.open('{').key("page").str(page).key("shown").bool(shown).close('}');
            }
            out.close(']');
            out.close('}');
        }
        out.close(']');
        out.close('}');
        return out.toString();
    }

    private static CapabilityResolver.Decision decision(String key, DeviceDescriptor d) {
        return CapabilityResolver.decide(key, d, StatusFields.NONE, null);
    }
    private static FeatureVariant oemVariant(String key, DeviceDescriptor d) {
        CapabilityResolver.Decision x = decision(key, d);
        return x.variant != null && x.variant.decode != FeatureVariant.Decode.UT5_FEATURE ? x.variant : null;
    }
    /** MainActivity.offered, without the no-identity clause and Range estimate's Volt option (see the class comment). */
    static boolean offered(String key, DeviceDescriptor d) {
        if (!key.equals("clock_sync") && ScooterCommands.find(key).experimental) {
            FeatureVariant v = oemVariant(key, d);
            return v != null && !v.lab && decision(key, d).support == CapabilityResolver.Support.KNOWN_ENCODING;
        }
        return decision(key, d).support == CapabilityResolver.Support.KNOWN_ENCODING;
    }
    static boolean topSpeedCard(DeviceDescriptor d) { return offered("maximum_speed", d) && oemVariant("maximum_speed", d) == null; }
    static boolean rowOffered(String key, DeviceDescriptor d) {
        return key.equals("maximum_speed") ? offered(key, d) && oemVariant(key, d) != null : offered(key, d);
    }
    static boolean labOffered(String key, DeviceDescriptor d, List<String> lab) {
        boolean ordinary = rowOffered(key, d) || key.equals("maximum_speed") && topSpeedCard(d);
        return ControlsPages.labEntryShown(ordinary, lab.contains(key),
                !ordinary && lab.contains(key) && CapabilityResolver.decideExperimental(key, d, StatusFields.NONE, null).experimental());
    }
}
