package com.jjricks.volt;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

/**
 * The iPhone parity kit's golden cases for dashboard layout files (ios/Parity/dashboard-transfer-v1.json; ios/README.md,
 * "Parity kit"), replayed by ios/VoltKit/Tests/VoltKitTests/DashboardTransferTests.swift:
 *
 * - "files": every file DashboardConfig.inspectLayouts and transferValues take or refuse (Android's own
 *   tests/fixtures/legacy/dashboards-v1.json, the iPhone's own tests/fixtures/iphone/dashboard-layouts-v1.json, and one
 *   case per refusal), with the refusal's words, the consent preview and the stored values.
 * - "exports": exportLayouts over stored values (byte for byte), and a damaged slot it refuses to leave out.
 * - "imports": importLayouts over stored values: whether it took the file and every stored value after it (a refused
 *   file and a failed commit change nothing).
 *
 * Two files are too large to keep here: a case with "repeat" stands for its text with the marker replaced by the unit
 * repeated that many times. A case with "bom" starts with U+FEFF (Foundation's JSON reader drops it from a text value). DashboardConfig runs on tests/json-stubs and ParityExportDashboard's in-memory preferences.
 * Synthetic data only.
 */
final class ParityExportDashboardTransfer {
    private ParityExportDashboardTransfer() {}

    static final String MARKER = "@@REPEAT@@";

    private static final class File {
        final String name, text, unit; final int times;
        File(String name, String text) { this(name, text, null, 0); }
        File(String name, String text, String unit, int times) { this.name = name; this.text = text; this.unit = unit; this.times = times; }
        String full() {
            if (unit == null) return text;
            StringBuilder b = new StringBuilder(unit.length() * times);
            for (int i = 0; i < times; i++) b.append(unit);
            return text.replace(MARKER, b.toString());
        }
    }

    static String build(Path root) throws Exception {
        String android = read(root, "tests/fixtures/legacy/dashboards-v1.json"), iphone = read(root, "tests/fixtures/iphone/dashboard-layouts-v1.json");
        List<File> files = files(android, iphone);
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportDashboardTransfer.java")
                .key("covers").str("DashboardConfig.exportLayouts, inspectLayouts, transferValues, importLayouts (parseTransfer, validateTransferWidgets)");
        out.key("files").open('[');
        for (File f : files) {
            // Foundation's JSON reader drops a text value's leading U+FEFF, so that case keeps it apart ("bom").
            boolean bom = f.text.startsWith("\uFEFF");
            out.open('{').key("name").str(f.name).key("text").str(bom ? f.text.substring(1) : f.text);
            if (bom) out.key("bom").bool(true);
            if (f.unit != null) out.key("repeat").open('{').key("marker").str(MARKER).key("unit").str(f.unit).key("times").num(f.times).close('}');
            String full = f.full();
            try {
                DashboardConfig.LayoutTransfer info = DashboardConfig.inspectLayouts(full);
                String[] values = DashboardConfig.transferValues(full);
                out.key("refused").nul();
                out.key("transfer").open('[').num(info.columns).num(info.widgetCount).num(info.savedSlotCount).close(']');
                out.key("values").open('[');
                for (String v : values) if (v == null) out.nul(); else out.str(v);
                out.close(']');
            } catch (Exception refused) {
                // Each check's own words; Android's org.json words for anything else are not Volt's and aren't compared.
                String message = refused.getMessage();
                out.key("refused").str(message != null && KNOWN.contains(message) ? message : "other");
                try { DashboardConfig.transferValues(full); throw new IllegalStateException(f.name + ": transferValues took what inspect refused"); }
                catch (org.json.JSONException | RuntimeException expected) { if (expected instanceof IllegalStateException) throw expected; }
            }
            out.close('}');
        }
        out.close(']');
        exports(out, android);
        imports(out, files);
        out.close('}');
        return out.toString();
    }

    static final java.util.Set<String> KNOWN = new java.util.HashSet<>(java.util.Arrays.asList(
            "Layout file is too large", "Invalid layout text", "Layout file is too deeply nested", "Invalid layout JSON",
            "Unexpected layout fields", "Not a dashboard layout file", "Unknown layout file version", "Invalid column choice",
            "Expected three saved slots", "Widget title is too long", "Widget note is too long", "Unknown reading key",
            "Gauge span is too large", "Invalid reading key", "Invalid widget flag", "Expected text", "Expected integer",
            "Expected number", "Expected finite number", "Unknown slot version", "Invalid slot name", "Invalid slot timestamp",
            "Too many widgets", "Invalid widget ID", "Unknown widget type", "Invalid widget color", "Invalid chart window",
            "Invalid gauge range", "Invalid battery rating", "Invalid disconnect preference", "Invalid chart axis preference",
            "Invalid shortcut count", "Invalid shortcut", "Too many reading keys", "Missing scooter marker", "Invalid layout width",
            "Invalid layout rectangle", "Layout exceeds column bounds", "Layout exceeds row bounds"));

    private static String read(Path root, String path) throws Exception {
        String text = new String(Files.readAllBytes(root.resolve(path)), StandardCharsets.UTF_8);
        return text.endsWith("\n") ? text.substring(0, text.length() - 1) : text;
    }

    /** The first `from` in `text` replaced by `to`; the case is wrong if `from` isn't there. */
    private static String swap(String text, String from, String to) {
        int at = text.indexOf(from);
        if (at < 0) throw new IllegalStateException("missing: " + from);
        return text.substring(0, at) + to + text.substring(at + from.length());
    }

    private static String swapLast(String text, String from, String to) {
        int at = text.lastIndexOf(from);
        if (at < 0) throw new IllegalStateException("missing: " + from);
        return text.substring(0, at) + to + text.substring(at + from.length());
    }

    private static String repeat(String unit, int times) {
        StringBuilder b = new StringBuilder();
        for (int i = 0; i < times; i++) b.append(unit);
        return b.toString();
    }

    private static List<File> files(String a, String iphone) {
        List<File> f = new ArrayList<>();
        f.add(new File("android", a));
        f.add(new File("iphone", iphone));
        f.add(new File("android-compact", a.replace("\n", "").replace("  ", "")));
        f.add(new File("duplicate-name", swap(a, "\"version\": 1,", "\"version\": 2,\n  \"version\": 1,")));
        f.add(new File("columns-six", swap(a, "\"columns\": 3,", "\"columns\": 6,")));
        f.add(new File("columns-zero", swap(a, "\"columns\": 3,", "\"columns\": 0,")));
        f.add(new File("title-80", swap(a, "\"title\": \"Synthetic\"", "\"title\": \"" + repeat("x", 80) + "\"")));
        f.add(new File("note-1200", swap(a, "Synthetic note", repeat("n", 1200))));
        f.add(new File("all-slots-empty", a.substring(0, a.indexOf("\"slots\": [")) + "\"slots\": [\n    null,\n    null,\n    null\n  ]\n}"));
        // Refused.
        f.add(new File("too-many-units", a + MARKER, " ", DashboardConfig.MAX_TRANSFER_BYTES));
        f.add(new File("too-many-bytes", swap(a, "Synthetic note", MARKER), "é", 600_000));
        f.add(new File("control-in-text", swap(a, "Synthetic note", "Synthetic\u0001note")));
        f.add(new File("tab-in-text", swap(a, "Synthetic note", "Synthetic\tnote")));
        f.add(new File("too-deep", "{\"a\":" + repeat("[", 12) + repeat("]", 12) + "}"));
        f.add(new File("deep-not-layout", "{\"a\":" + repeat("[", 11) + repeat("]", 11) + "}"));
        f.add(new File("comment", swap(a, "\n", "\n/* hi */")));
        f.add(new File("single-quotes", swap(a, "\"format\"", "'format'")));
        f.add(new File("unquoted-name", swap(a, "\"format\"", "format")));
        f.add(new File("byte-order-mark", "﻿" + a));
        f.add(new File("unbalanced", a + "}"));
        f.add(new File("unterminated", a.substring(0, a.length() - 1)));
        f.add(new File("open-quote", a.substring(0, a.length() - 1) + "\"}"));
        f.add(new File("trailing-number", a + "\n1"));
        f.add(new File("trailing-object", a + "{}"));
        f.add(new File("array", "[" + a + "]"));
        f.add(new File("empty", ""));
        f.add(new File("extra-field", swap(a, "\"version\": 1,", "\"version\": 1,\n  \"extra\": 1,")));
        f.add(new File("missing-field", swap(a, "\"columns\": 3,\n  ", "")));
        f.add(new File("other-format", swap(a, "\"volt-dashboard-layouts\"", "\"volt-dashboards\"")));
        f.add(new File("format-number", swap(a, "\"volt-dashboard-layouts\"", "1")));
        f.add(new File("version-2", swap(a, "\"version\": 1,", "\"version\": 2,")));
        f.add(new File("version-decimal", swap(a, "\"version\": 1,", "\"version\": 1.0,")));
        f.add(new File("version-text", swap(a, "\"version\": 1,", "\"version\": \"1\",")));
        f.add(new File("columns-seven", swap(a, "\"columns\": 3,", "\"columns\": 7,")));
        f.add(new File("columns-negative", swap(a, "\"columns\": 3,", "\"columns\": -1,")));
        f.add(new File("columns-text", swap(a, "\"columns\": 3,", "\"columns\": \"3\",")));
        f.add(new File("widget-type", swap(a, "\"type\": \"battery\"", "\"type\": \"rocket\"")));
        f.add(new File("widget-field", swap(a, "\"id\": \"w1\",", "\"id\": \"w1\",\n      \"owner\": \"x\",")));
        f.add(new File("title-81", swap(a, "\"title\": \"Synthetic\"", "\"title\": \"" + repeat("x", 81) + "\"")));
        f.add(new File("note-1201", swap(a, "Synthetic note", repeat("n", 1201))));
        f.add(new File("metric-unknown", swap(a, "\"metric\": \"speed_kmh\"", "\"metric\": \"serial_number\"")));
        f.add(new File("key-twice", swap(a, "\"battery_percent\"", "\"battery_percent\", \"battery_percent\"")));
        f.add(new File("key-unknown", swap(a, "\"battery_percent\"", "\"owner_identity\"")));
        f.add(new File("flag-not-boolean", swap(a, "\"id\": \"w1\",", "\"id\": \"w1\",\n      \"scooterStats\": 1,")));
        f.add(new File("span-infinite", swap(swap(a, "\"min\": 0,", "\"min\": -1.7E308,"), "\"max\": 100,", "\"max\": 1.7E308,")));
        f.add(new File("two-slots", swapLast(a, "null,\n    null\n  ]", "null\n  ]")));
        f.add(new File("four-slots", swapLast(a, "null,\n    null\n  ]", "null,\n    null,\n    null\n  ]")));
        f.add(new File("slot-field", swap(a, "\"name\": \"Shared slot\",", "\"name\": \"Shared slot\",\n      \"x\": 1,")));
        f.add(new File("slot-name", swap(a, "\"name\": \"Shared slot\"", "\"name\": \"  Shared  slot\"")));
        f.add(new File("slot-time", swap(a, "\"savedAt\": 1760000000000", "\"savedAt\": 0")));
        f.add(new File("slot-not-object", swapLast(a, "null,\n    null\n  ]", "5,\n    null\n  ]")));
        f.add(new File("slot-metric", swapLast(a, "\"metric\": \"speed_kmh\"", "\"metric\": \"serial_number\"")));
        f.add(new File("gauge-range", swap(a, "\"max\": 100,", "\"max\": 0,")));
        f.add(new File("layout-bounds", swap(a, "\"2\": [\n          0,\n          0,\n          2,", "\"2\": [\n          1,\n          0,\n          2,")));
        return f;
    }

    // ---- exportLayouts ----

    private static ParityExportDashboard.Prefs stored(String android) throws Exception {
        String[] values = DashboardConfig.transferValues(android);
        ParityExportDashboard.Prefs p = new ParityExportDashboard.Prefs();
        p.values.put("dashboard_v1_p1", values[0]);
        p.values.put("dashboard_columns", Integer.parseInt(values[1]));
        p.values.put("dashboard_slot_v1_p1_0", values[2]);
        p.values.put("dashboard_empty_example_v1_p1", true);
        return p;
    }

    private static void dump(ParityExport.Json out, Map<String, ?> values) {
        out.open('{');
        for (Map.Entry<String, ?> e : values.entrySet()) {
            out.key(e.getKey()).open('[');
            Object v = e.getValue();
            if (v instanceof String) out.str("s").str((String) v);
            else if (v instanceof Integer) out.str("i").num((Integer) v);
            else if (v instanceof Boolean) out.str("b").bool((Boolean) v);
            else throw new IllegalStateException("unexpected stored value " + e.getKey());
            out.close(']');
        }
        out.close('}');
    }

    private static void exports(ParityExport.Json out, String android) throws Exception {
        out.key("exports").open('[');
        List<ParityExportDashboard.Prefs> cases = new ArrayList<>();
        List<String> names = new ArrayList<>();
        cases.add(stored(android)); names.add("android-stored");
        ParityExportDashboard.Prefs noColumns = stored(android); noColumns.values.remove("dashboard_columns"); noColumns.values.remove("dashboard_slot_v1_p1_0");
        cases.add(noColumns); names.add("no-columns-no-slots");
        ParityExportDashboard.Prefs damaged = stored(android); damaged.values.put("dashboard_slot_v1_p1_1", "{\"version\":1");
        cases.add(damaged); names.add("damaged-slot");
        ParityExportDashboard.Prefs foreign = stored(android); foreign.values.put("dashboard_slot_v1_p1_2", "{\"version\":2,\"name\":\"x\",\"savedAt\":1,\"columns\":0,\"widgets\":[]}");
        cases.add(foreign); names.add("newer-slot");
        for (int i = 0; i < cases.size(); i++) {
            ParityExportDashboard.Prefs p = cases.get(i);
            out.open('{').key("name").str(names.get(i)).key("stored");
            dump(out, p.values);
            String text;
            try { text = new DashboardConfig(p, "p1").exportLayouts(); } catch (Exception refused) { text = null; }
            out.key("export");
            if (text == null) out.nul(); else out.str(text);
            out.close('}');
        }
        out.close(']');
    }

    // ---- importLayouts ----

    private static void imports(ParityExport.Json out, List<File> files) throws Exception {
        String android = files.get(0).text;
        out.key("imports").open('[');
        String[] take = {"android", "iphone", "all-slots-empty", "duplicate-name", "columns-zero", "widget-type", "two-slots", "slot-metric", "unterminated"};
        for (String name : take)
            for (boolean fail : new boolean[] {false, true}) {
                if (fail && !name.equals("android")) continue;
                File file = null;
                for (File f : files) if (f.name.equals(name)) file = f;
                ParityExportDashboard.Prefs p = stored(swap(android, "\"Shared slot\"", "\"Before\""));
                p.values.put("dashboard_slot_v1_p1_1", p.values.get("dashboard_slot_v1_p1_0").toString());
                DashboardConfig config = new DashboardConfig(p, "p1");
                out.open('{').key("file").str(name).key("failCommit").bool(fail).key("before");
                dump(out, p.values);
                p.failCommits = fail;
                boolean taken = config.importLayouts(file.full());
                out.key("taken").bool(taken).key("after");
                dump(out, p.values);
                // What the config holds now, as it would save it.
                out.key("widgets").str(config.widgetsJson());
                out.close('}');
            }
        out.close(']');
    }
}
