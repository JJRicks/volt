package com.jjricks.volt;

import android.content.SharedPreferences;

import java.util.*;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * The iPhone parity kit's golden cases for Widgets Home's model (ios/Parity/dashboard-v1.json; ios/README.md, "Parity
 * kit"): DashboardLayout over DashboardLayoutTest's own layouts and its deterministic families, every widget type's
 * sizes, ModelTiles' Setting tiles for every model, and the real DashboardConfig (with DefaultDashboard,
 * AllWidgetsDashboard and DashboardExampleIds) run over scripted operations on an in-memory SharedPreferences: every
 * stored value after every operation, so the iPhone's saved form is proven byte-equal to Android's.
 *
 * DashboardConfig needs org.json, which the plain Java tests don't have: tests/json-stubs holds a test-only copy of
 * Android's behaviour (insertion order, Android's number and text forms, its lenient reader). It is checked here against
 * tests/fixtures/legacy/dashboards-v1.json, written by Android itself (Volt 1.3.1), read and written back byte for byte.
 *
 * Widget ids are random on Android (UUID.randomUUID, and DashboardExampleIds.create for the shipped example) and a saved
 * slot's time is the clock's: each case's output names them in the order they appear, version 4 ids as
 * 00000000-0000-4000-8000-<n> and example ids as 566f6c74-0000-8000-8000-<n> (still example ids), and a slot saved
 * during a case at 1765000000000. The iPhone's replay makes its ids and time in the same order.
 */
final class ParityExportDashboard {
    private ParityExportDashboard() {}

    static final long SAVED_AT = 1_765_000_000_000L;

    static String build(java.nio.file.Path root) throws Exception {
        checkStub(root);
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportDashboard.java")
                .key("covers").str("DashboardLayout, DashboardConfig, DefaultDashboard, AllWidgetsDashboard, DashboardExampleIds, ModelTiles, RecorderTap.minimumRows");
        layouts(out);
        sizes(out);
        widgets(out);
        tiles(out);
        configs(out);
        slotNames(out);
        out.close('}');
        return out.toString();
    }

    // ---- The org.json stand-in against Android's own file ----

    private static void checkStub(java.nio.file.Path root) throws Exception {
        String fixture = new String(java.nio.file.Files.readAllBytes(root.resolve("tests/fixtures/legacy/dashboards-v1.json")),
                java.nio.charset.StandardCharsets.UTF_8);
        String trimmed = fixture.endsWith("\n") ? fixture.substring(0, fixture.length() - 1) : fixture;
        String again = new org.json.JSONObject(trimmed).toString(2);
        if (!again.equals(trimmed)) throw new IllegalStateException("tests/json-stubs no longer writes Android's dashboards-v1.json");
    }

    // ---- DashboardLayout ----

    private static String cells(List<DashboardLayout.Cell> cells) {
        StringBuilder b = new StringBuilder();
        for (DashboardLayout.Cell c : cells) {
            if (b.length() > 0) b.append(';');
            b.append(c.id).append(' ').append(c.x).append(' ').append(c.y).append(' ').append(c.w).append(' ').append(c.h);
        }
        return b.toString();
    }

    private static DashboardLayout.Cell cell(String id, int x, int y, int w, int h) { return new DashboardLayout.Cell(id, x, y, w, h); }

    private static void layoutCase(ParityExport.Json out, List<DashboardLayout.Cell> in, int columns, String priority) {
        out.open('{').key("in").str(cells(in)).key("columns").num(columns).key("priority");
        if (priority == null) out.nul(); else out.str(priority);
        out.key("settle").str(cells(DashboardLayout.settle(in, columns, priority)));
        out.key("preview").str(cells(DashboardLayout.preview(in, columns, priority)));
        out.key("lead").str(cells(DashboardLayout.withoutLeadingRows(in)));
        out.close('}');
    }

    private static void layouts(ParityExport.Json out) {
        out.key("layouts").open('[');
        // DashboardLayoutTest's own layouts.
        layoutCase(out, Arrays.asList(cell("right", 2, 0, 2, 2), cell("left", 0, 0, 2, 2), cell("bottom", 1, 4, 2, 3)), 4, null);
        layoutCase(out, Arrays.asList(cell("old-left", 0, 0, 2, 2), cell("old-right", 2, 0, 2, 2), cell("dragged", 0, 0, 2, 2)), 4, "dragged");
        layoutCase(out, Arrays.asList(cell("a", 0, 0, 4, 3), cell("b", 2, 0, 2, 1), cell("c", 0, 1, 2, 1), cell("d", 0, 5, 4, 1)), 4, "a");
        layoutCase(out, Arrays.asList(cell("priority", 1, 0, 1, 1), cell("collision", 1, 0, 1, 1)), 4, "priority");
        layoutCase(out, Arrays.asList(cell("block", 0, 0, 2, 2), cell("collision", 1, 0, 1, 1)), 4, "block");
        for (String p : new String[] {null, "missing"})
            layoutCase(out, Arrays.asList(cell("first", 0, 0, 1, 1), cell("second", 0, 0, 1, 1), cell("third", 0, 0, 1, 1)), 2, p);
        layoutCase(out, Arrays.asList(cell("large", Integer.MAX_VALUE, Integer.MAX_VALUE, Integer.MAX_VALUE, Integer.MAX_VALUE),
                cell("small", Integer.MIN_VALUE, Integer.MIN_VALUE, Integer.MIN_VALUE, Integer.MIN_VALUE)), Integer.MAX_VALUE, "large");
        layoutCase(out, Arrays.asList(cell("a", 3, 0, 4, 2), cell("b", 2, 0, 2, 1)), 0, null);
        List<DashboardLayout.Cell> stacked = new ArrayList<>();
        for (int i = 0; i < 32; i++) stacked.add(cell("tall" + i, 0, 300, 4, 16));
        layoutCase(out, stacked, 4, null);
        layoutCase(out, DashboardLayout.settle(stacked, 4, null), 4, null);
        layoutCase(out, Arrays.asList(cell("a", 0, 300, 1, 1), cell("b", 0, 300, 4, 1), cell("c", 0, 300, 1, 1), cell("d", 0, 300, 3, 1)), 4, null);
        layoutCase(out, Collections.<DashboardLayout.Cell>emptyList(), 2, null);
        layoutCase(out, Arrays.asList(cell("a", 0, 8, 1, 2), cell("b", 1, 12, 1, 3)), 4, null);
        layoutCase(out, Arrays.asList(cell("dragged", 0, 4, 2, 2), cell("next", 0, 2, 2, 2), cell("last", 0, 4, 2, 2)), 2, "dragged");
        layoutCase(out, Arrays.asList(cell("wide", 0, 1, 4, 3), cell("left", 0, 2, 2, 2), cell("right", 2, 2, 2, 2)), 4, "wide");
        for (String p : new String[] {"target", null, "missing"})
            layoutCase(out, Arrays.asList(cell("target", Integer.MAX_VALUE, Integer.MAX_VALUE, Integer.MAX_VALUE, Integer.MAX_VALUE),
                    cell("first", 0, 0, 1, 1), cell("second", 0, 0, 1, 1), cell("third", 0, 0, 1, 1)), 2, p);
        layoutCase(out, Arrays.asList(cell("scooter", 0, 0, 4, 4), cell("lock", 4, 0, 2, 4), cell("battery", 0, 4, 3, 6), cell("chart", 3, 4, 3, 5)), 6, null);
        layoutCase(out, Arrays.asList(cell("scooter", 0, 0, 4, 4), cell("lock", 3, 0, 3, 4), cell("battery", 0, 4, 3, 6), cell("chart", 3, 4, 3, 5)), 6, "lock");
        layoutCase(out, Arrays.asList(cell("a", 0, 0, 99, 1)), 99, null);
        // Its deterministic families (deterministicLayouts, deterministicPreviews).
        for (int columns = 1; columns <= DashboardLayout.MAX_COLUMNS; columns++) {
            for (int variant = 0; variant < 24; variant++) {
                List<DashboardLayout.Cell> input = new ArrayList<>();
                for (int i = 0; i < 12; i++) input.add(cell("card" + i, (i * 3 + variant) % 8 - 1, (i + variant) % 8,
                        1 + (i + variant) % DashboardLayout.MAX_COLUMNS, 1 + (i * 2 + variant) % 5));
                layoutCase(out, input, columns, "card" + variant % 12);
            }
            for (int variant = 0; variant < 16; variant++) {
                List<DashboardLayout.Cell> input = new ArrayList<>();
                for (int i = 0; i < 8; i++) input.add(cell("card" + i, (i * 3 + variant) % 8 - 1, (i * 2 + variant) % 14,
                        1 + (i + variant) % DashboardLayout.MAX_COLUMNS, 1 + (i * 2 + variant) % 5));
                layoutCase(out, input, columns, "card" + variant % 8);
            }
        }
        // Seeded random grids: gaps, overlaps, out-of-bounds values and every priority.
        Random random = new Random(39);
        for (int n = 0; n < 300; n++) {
            int count = 1 + random.nextInt(14), columns = random.nextInt(8);
            List<DashboardLayout.Cell> input = new ArrayList<>();
            for (int i = 0; i < count; i++) input.add(cell("w" + i, random.nextInt(9) - 1, random.nextInt(30) - 2, random.nextInt(8), random.nextInt(18)));
            int pick = random.nextInt(count + 1);
            layoutCase(out, input, columns, pick == count ? null : "w" + pick);
        }
        out.close(']');

        out.key("rescale").open('[');
        Random r = new Random(40);
        List<int[]> rects = new ArrayList<>(Arrays.asList(new int[] {0, 0, 3, 4}, new int[] {3, 0, 1, 4}, new int[] {Integer.MAX_VALUE, -4, Integer.MAX_VALUE, 3}));
        for (int i = 0; i < 120; i++) rects.add(new int[] {r.nextInt(8) - 1, r.nextInt(10), r.nextInt(8) - 1, 1 + r.nextInt(6)});
        for (int[] rect : rects)
            for (int from = 0; from <= 7; from++)
                for (int to = 0; to <= 7; to++) {
                    DashboardLayout.Cell c = DashboardLayout.rescale(cell("r", rect[0], rect[1], rect[2], rect[3]), from, to);
                    out.str(rect[0] + " " + rect[1] + " " + rect[2] + " " + rect[3] + " " + from + " " + to + "=" + c.x + " " + c.y + " " + c.w + " " + c.h);
                }
        out.close(']');

        out.key("overlaps").open('[');
        int[][] pairs = {{0, 0, 2, 2, 1, 1, 1, 1}, {0, 0, 2, 2, 2, 0, 1, 1}, {0, 0, 2, 2, 0, 2, 1, 1}, {0, 0, 2, 2, 1, 1, 0, 2},
                {Integer.MAX_VALUE - 1, 0, 4, 1, Integer.MAX_VALUE, 0, 1, 1}};
        for (int[] p : pairs)
            out.str(p[0] + " " + p[1] + " " + p[2] + " " + p[3] + " " + p[4] + " " + p[5] + " " + p[6] + " " + p[7] + "="
                    + DashboardLayout.overlaps(cell("a", p[0], p[1], p[2], p[3]), cell("b", p[4], p[5], p[6], p[7])));
        for (int i = 0; i < 200; i++) {
            int[] p = new int[8];
            for (int k = 0; k < 8; k++) p[k] = r.nextInt(6) - 1;
            out.str(p[0] + " " + p[1] + " " + p[2] + " " + p[3] + " " + p[4] + " " + p[5] + " " + p[6] + " " + p[7] + "="
                    + DashboardLayout.overlaps(cell("a", p[0], p[1], p[2], p[3]), cell("b", p[4], p[5], p[6], p[7])));
        }
        out.close(']');

        out.key("editorAtEnd").open('[');
        int[][] editor = {{332, 52, 4, 96}, {380, 52, 4, 96}, {304, 52, 4, 96}, {303, 52, 4, 96}, {180, 45, 4, 96}, {400, 48, 2, 96}, {400, 48, 1, 96}, {400, 0, 4, 96}};
        for (int[] e : editor) out.str(e[0] + " " + e[1] + " " + e[2] + " " + e[3] + "=" + DashboardLayout.editorAtEnd(e[0], e[1], e[2], e[3]));
        out.close(']');
    }

    // ---- Widths, spans and columns (floats as bits) ----

    private static String f(float v) { return String.format(Locale.ROOT, "%08x", Float.floatToRawIntBits(v)); }

    private static void sizes(ParityExport.Json out) {
        float[] widths = {Float.NaN, -1, 0, 1, 104, 143.9f, 144, 149.9f, 150, 240, 279.9f, 280, 284, 300, 308, 320, 324, 344, 354, 360, 390, 396,
                399.9f, 400, 432, 462, 479.9f, 480, 600, 852, 1440, Float.POSITIVE_INFINITY};
        float[] scales = {Float.NaN, 0, .5f, 1, 1.15f, 1.3f, 1.4f, 1.82f, 2, 3, Float.POSITIVE_INFINITY};
        float[] gaps = {Float.NaN, 0, 10};
        float[] grid = {Float.NaN, 0, 1, 104, 280, 284, 308, 324, 354, 396, 399.9f, 400, 462, 600, 852, 1440};
        out.key("maximumColumns").open('[');
        for (float w : widths) out.str(f(w) + "=" + DashboardLayout.maximumColumns(w));
        out.close(']');
        out.key("minimumWidth").open('[');
        for (String type : DashboardConfig.TYPES)
            for (float s : scales) out.str(type + " " + f(s) + "=" + f(DashboardLayout.minimumWidgetWidthDp(type, s)));
        out.close(']');
        out.key("gridWidth").open('[');
        for (String type : DashboardConfig.TYPES)
            for (int columns = 0; columns <= 7; columns++)
                for (float w : grid)
                    for (float s : new float[] {1, 1.4f, 2})
                        out.str(type + " " + columns + " " + f(w) + " " + f(s) + "=" + f(DashboardLayout.minimumGridWidthDp(type, columns, w, s)));
        out.close(']');
        out.key("minimumSpan").open('[');
        for (String type : DashboardConfig.TYPES)
            for (int columns = 0; columns <= 7; columns++)
                for (float w : grid)
                    for (float g : gaps)
                        for (float s : new float[] {1, 1.3f, 2})
                            out.str(type + " " + columns + " " + f(w) + " " + f(g) + " " + f(s) + "=" + DashboardLayout.minimumSpan(type, columns, w, g, s));
        out.close(']');
    }

    // ---- Each widget type's defaults and sizes ----

    private static void widgets(ParityExport.Json out) {
        out.key("types").open('[');
        for (int i = 0; i < DashboardConfig.TYPES.length; i++) {
            String type = DashboardConfig.TYPES[i];
            DashboardConfig.Widget w = new DashboardConfig.Widget("t" + i, type);
            out.open('{').key("type").str(type).key("name").str(DashboardConfig.NAMES[i]).key("title").str(w.title).key("metric").str(w.metric)
                    .key("window").num(w.windowMs).key("keys").str(String.join(",", w.keys)).key("quick").str(String.join(",", w.quickActions))
                    .key("showDisconnect").bool(w.showDisconnect).key("defaultHeight").num(w.defaultHeight()).key("minimumHeight").num(w.minimumHeight());
            w.showDisconnect = !w.showDisconnect;
            out.key("minimumHeightToggled").num(w.minimumHeight());
            w.showDisconnect = !w.showDisconnect;
            out.key("defaultWidth").open('[');
            for (int c = -1; c <= 8; c++) out.num(w.defaultWidth(c));
            out.close(']');
            out.key("minimumHeightAt").open('[');
            for (float width : new float[] {Float.NaN, 0, 57.9f, 58, 111.9f, 112, 143.9f, 144, 191.9f, 192, 400})
                out.str(f(width) + "=" + w.minimumHeight(width));
            out.close(']');
            out.key("shortcuts").str(DashboardConfig.minimumShortcuts(type) + " " + DashboardConfig.maximumShortcuts(type));
            out.close('}');
        }
        out.close(']');
    }

    // ---- ModelTiles: each model's Setting tiles ----

    /** Each model's descriptor as {serial, advertised Model ID}: the advertised ID alone, then serials from three regions. */
    static List<String[]> tileModels() {
        List<String[]> out = new ArrayList<>();
        Set<String> pids = new LinkedHashSet<>(Arrays.asList(ModelRegistry.LISTED));
        pids.addAll(ModelRegistry.knownModels().keySet());
        pids.addAll(Arrays.asList("25382", "25381", "24431", "9999", "0", ""));
        for (String pid : pids) {
            out.add(new String[] {"", pid});
            if (pid.length() < 4) continue;
            for (String region : new String[] {"US", "DE", "CN"}) {
                String serial = "N" + pid.substring(0, 4) + "000" + region + "0000001";
                out.add(new String[] {serial, pid});
                out.add(new String[] {serial, ""});
            }
        }
        return out;
    }

    static DeviceDescriptor descriptor(String serial, String pid) {
        return DeviceDescriptor.of(serial.isEmpty() ? null : serial, pid, pid.isEmpty() ? 0 : 1, null, false, DeviceDescriptor.Transport.STANDARD, 0);
    }

    private static void tiles(ParityExport.Json out) {
        out.key("modelTiles").open('[');
        for (String[] m : tileModels()) {
            DeviceDescriptor d = descriptor(m[0], m[1]);
            List<String> previous = ModelTiles.previousSettingTiles(d);
            out.open('{').key("serial").str(m[0]).key("pid").str(m[1]).key("tiles").str(String.join(",", ModelTiles.settingTiles(d))).key("previous");
            if (previous == null) out.nul(); else out.str(String.join(",", previous));
            out.close('}');
        }
        out.close(']');
    }

    // ---- DashboardConfig over scripted operations ----

    /** An in-memory SharedPreferences: commit and apply both succeed, or (failCommits) commit fails and changes nothing. */
    static final class Prefs implements SharedPreferences {
        final TreeMap<String, Object> values = new TreeMap<>();
        boolean failCommits;
        public boolean getBoolean(String key, boolean fallback) { Object v = values.get(key); return v instanceof Boolean ? (Boolean) v : fallback; }
        public String getString(String key, String fallback) { Object v = values.get(key); return v instanceof String ? (String) v : fallback; }
        public int getInt(String key, int fallback) { Object v = values.get(key); return v instanceof Integer ? (Integer) v : fallback; }
        public boolean contains(String key) { return values.containsKey(key); }
        public Map<String, ?> getAll() { return new TreeMap<>(values); }
        public Editor edit() {
            return new Editor() {
                final LinkedHashMap<String, Object> puts = new LinkedHashMap<>();
                final Object removed = new Object();
                public Editor putBoolean(String key, boolean value) { puts.put(key, value); return this; }
                public Editor putString(String key, String value) { puts.put(key, value == null ? removed : value); return this; }
                public Editor putInt(String key, int value) { puts.put(key, value); return this; }
                public Editor putLong(String key, long value) { puts.put(key, value); return this; }
                public Editor putFloat(String key, float value) { puts.put(key, value); return this; }
                public Editor putStringSet(String key, Set<String> value) { puts.put(key, value); return this; }
                public Editor remove(String key) { puts.put(key, removed); return this; }
                public Editor clear() { throw new UnsupportedOperationException(); }
                public boolean commit() {
                    if (failCommits) return false;
                    apply();
                    return true;
                }
                public void apply() {
                    for (Map.Entry<String, Object> e : puts.entrySet())
                        if (e.getValue() == removed) values.remove(e.getKey()); else values.put(e.getKey(), e.getValue());
                }
            };
        }
    }

    private static final Pattern UUIDS = Pattern.compile("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}");
    private static final Pattern SAVED = Pattern.compile("\"savedAt\":(1[7-9][0-9]{11})");

    /** Names the case's own random ids and slot times in the order they appear (see the class comment). */
    private static String stable(String text, Map<String, String> ids, Set<String> inputs) {
        Matcher m = UUIDS.matcher(text);
        StringBuffer b = new StringBuffer();
        while (m.find()) {
            String id = m.group();
            String named = id;
            if (!inputs.contains(id)) {
                named = ids.get(id);
                if (named == null) {
                    boolean example = DashboardExampleIds.is(id);
                    int n = 0;
                    for (String v : ids.values()) if (v.startsWith(example ? "566f6c74" : "00000000")) n++;
                    named = String.format(Locale.ROOT, example ? "566f6c74-0000-8000-8000-%012d" : "00000000-0000-4000-8000-%012d", n);
                    ids.put(id, named);
                }
            }
            m.appendReplacement(b, named);
        }
        m.appendTail(b);
        Matcher s = SAVED.matcher(b.toString());
        StringBuffer c = new StringBuffer();
        while (s.find()) {
            long at = Long.parseLong(s.group(1));
            s.appendReplacement(c, "\"savedAt\":" + (at > 1_790_000_000_000L ? SAVED_AT : at));
        }
        s.appendTail(c);
        return c.toString();
    }

    private static final class Case {
        final String name, profile;
        final Prefs prefs = new Prefs();
        final Set<String> inputIds = new HashSet<>();
        final Map<String, String> ids = new LinkedHashMap<>();
        final List<String[]> ops = new ArrayList<>();
        String initial;
        DashboardConfig config;
        // Editing (DashboardScreen's Grid and edit actions, reproduced below with the same calls).
        DashboardEditHistory history;
        int gColumns; float gWidth, gScale; boolean gResize;
        DashboardConfig.Widget gWidget;
        DashboardLayout.Cell gOrigin, gRequested;
        List<DashboardLayout.Cell> gSnapshot, gStored;
        DashboardEditHistory.Snapshot gHistory;
        final List<DashboardEditHistory.Snapshot> snaps = new ArrayList<>();
        Case(String name, String profile) { this.name = name; this.profile = profile; inputIds.add(profile); }

        Case put(String key, Object value) {
            prefs.values.put(key, value);
            if (value instanceof String) { Matcher m = UUIDS.matcher((String) value); while (m.find()) inputIds.add(m.group()); }
            return this;
        }

        String snapshot() {
            StringBuilder b = new StringBuilder();
            for (Map.Entry<String, Object> e : prefs.values.entrySet()) {
                Object v = e.getValue();
                String type = v instanceof String ? "s" : v instanceof Integer ? "i" : v instanceof Boolean ? "b" : v instanceof Long ? "l" : "?";
                b.append(e.getKey()).append('\u0001').append(type).append('\u0001').append(v).append('\u0002');
            }
            return b.toString();
        }

        void op(String op, String result, String... args) {
            String[] row = new String[args.length + 3];
            row[0] = op;
            System.arraycopy(args, 0, row, 1, args.length);
            row[args.length + 1] = result == null ? null : result;
            row[args.length + 2] = snapshot();
            ops.add(row);
        }
    }

    private static String cellsOrNull(List<DashboardLayout.Cell> cells) { return cells == null ? null : cells(cells); }

    private static String slotText(DashboardConfig.SavedSlot slot, int index) {
        if (slot == null) return "none";
        return slot.name + "|" + (slot.savedAtMs > 1_790_000_000_000L ? SAVED_AT : slot.savedAtMs) + "|" + slot.widgetCount + "|" + slot.columns + "|"
                + (DashboardConfig.voltSlotName(slot, index) == null ? "owner" : "volt") + "|" + DashboardConfig.displaySlotName(slot, index);
    }

    private static void run(Case c, String... script) {
        if (c.initial == null) c.initial = c.snapshot();
        for (String line : script) {
            String[] a = line.split(" ", -1);
            switch (a[0]) {
                case "open": {
                    boolean expanded = a.length > 1 && a[1].equals("expanded");
                    List<String> tiles = a.length > 2 ? Arrays.asList(a[2].split(",")) : ModelTiles.DEFAULT;
                    c.config = new DashboardConfig(c.prefs, c.profile, expanded, tiles);
                    c.op(line, c.config.widgetsJson());
                    break;
                }
                case "layout": {
                    String priority = a[2].equals("-") ? null : a[2];
                    c.op(line, cells(c.config.layout(Integer.parseInt(a[1]), priority)));
                    break;
                }
                case "measured": {
                    String priority = a[2].equals("-") ? null : a[2];
                    c.op(line, cells(c.config.layout(Integer.parseInt(a[1]), priority, Float.parseFloat(a[3]), Float.parseFloat(a[4]), Float.parseFloat(a[5]))));
                    break;
                }
                case "save": c.config.save(); c.op(line, c.config.widgetsJson()); break;
                case "reset": c.config.reset(); c.op(line, c.config.widgetsJson()); break;
                case "saveSlot": {
                    int index = Integer.parseInt(a[1]);
                    String name = a[2].equals("-") ? null : a[2].replace('_', ' ');
                    c.op(line, Boolean.toString(c.config.saveSlot(index, name, Integer.parseInt(a[3]))));
                    break;
                }
                case "restoreSlot": c.op(line, c.config.restoreSlot(Integer.parseInt(a[1])) + " " + c.config.widgetsJson()); break;
                case "slot": {
                    int index = Integer.parseInt(a[1]);
                    c.op(line, c.config.slotExists(index) + " " + slotText(c.config.slot(index), index));
                    break;
                }
                case "adapt": {
                    List<String> tiles = Arrays.asList(a[1].split(","));
                    List<String> previous = a.length > 2 ? Arrays.asList(a[2].split(",")) : null;
                    boolean changed = c.config.adaptSettingTiles(tiles, previous);
                    if (changed) c.config.save();
                    c.op(line, changed + " " + c.config.widgetsJson());
                    break;
                }
                case "forceExample": c.op(line, Boolean.toString(c.config.forceExampleSlot())); break;
                case "columns": c.op(line, Integer.toString(c.config.columnPreference())); break;
                case "failCommits": c.prefs.failCommits = a[1].equals("on"); c.op(line, null); break;
                case "parse": {
                    ArrayList<DashboardConfig.Widget> parsed = DashboardConfig.parseWidgets(c.prefs.getString(a[1], null));
                    c.op(line, parsed == null ? "null" : Integer.toString(parsed.size()));
                    break;
                }
                default:
                    if (!edit(c, line, a)) throw new IllegalArgumentException(line);
            }
        }
    }

    // ---- Editing: DashboardScreen's Grid (apply, currentCell, snapshot, settle, prepareEdit, begin/update/finishGesture)
    // and its edit actions (palette Save, duplicateWidget, removeWidget, the Size and Position pickers, restoreDefaults,
    // restoreLayoutSlot), each reproduced line for line with the same DashboardConfig, DashboardLayout,
    // DashboardEditHistory and AllWidgetsDashboard calls. ----

    private static void apply(DashboardConfig config, List<DashboardLayout.Cell> cells, int columns) {
        for (DashboardLayout.Cell cell : cells)
            for (DashboardConfig.Widget widget : config.widgets)
                if (widget.id.equals(cell.id)) config.widgetLayouts(widget).put(columns, cell.copy());
    }

    private static DashboardLayout.Cell current(DashboardConfig config, DashboardConfig.Widget widget, List<DashboardLayout.Cell> displayed, int columns) {
        for (DashboardLayout.Cell cell : displayed) if (cell.id.equals(widget.id)) return cell;
        return config.widgetLayouts(widget).get(columns);
    }

    private static List<DashboardLayout.Cell> snapshotCells(DashboardConfig config, List<DashboardLayout.Cell> displayed, int columns) {
        ArrayList<DashboardLayout.Cell> result = new ArrayList<>();
        for (DashboardConfig.Widget widget : config.widgets) result.add(current(config, widget, displayed, columns).copy());
        return result;
    }

    private static void settle(DashboardConfig config, int columns, float width, float scale, String priority) {
        apply(config, config.layout(columns, priority, width, 10, scale), columns);
    }

    private static String bank(DashboardConfig config, int columns) {
        ArrayList<DashboardLayout.Cell> result = new ArrayList<>();
        for (DashboardConfig.Widget widget : config.widgets) {
            DashboardLayout.Cell cell = config.widgetLayouts(widget).get(columns);
            if (cell != null) result.add(cell);
        }
        return cells(result);
    }

    private static String state(Case c) {
        return (c.history != null && c.history.canUndo() ? "U" : "-") + (c.history != null && c.history.canRedo() ? "R" : "-")
                + " " + c.config.widgetsJson();
    }

    private static String cellText(DashboardLayout.Cell cell) { return cell.id + ":" + cell.x + "," + cell.y + "," + cell.w + "," + cell.h; }

    private static boolean recordEdit(Case c, DashboardEditHistory.Snapshot before) { return c.history.record(before, c.config); }

    private static boolean edit(Case c, String line, String[] a) {
        DashboardConfig config = c.config;
        switch (a[0]) {
            case "history":
                try { c.history = a.length > 1 ? new DashboardEditHistory(Integer.parseInt(a[1])) : new DashboardEditHistory(); c.op(line, "ok"); }
                catch (IllegalArgumentException invalid) { c.op(line, "invalid"); }
                return true;
            case "begin": { // begin <widget> <columns> move|resize <width> <scale>
                DashboardConfig.Widget widget = config.widgets.get(Integer.parseInt(a[1]));
                int columns = Integer.parseInt(a[2]);
                c.gWidth = Float.parseFloat(a[4]); c.gScale = Float.parseFloat(a[5]);
                List<DashboardLayout.Cell> displayed = config.layout(columns, null, c.gWidth, 10, c.gScale);
                config.layout(columns, null);
                c.gHistory = DashboardEditHistory.capture(config);
                c.gStored = new ArrayList<>();
                for (DashboardConfig.Widget w : config.widgets) c.gStored.add(config.widgetLayouts(w).get(columns).copy());
                c.gSnapshot = snapshotCells(config, displayed, columns);
                c.gColumns = columns; c.gWidget = widget; c.gResize = a[3].equals("resize");
                c.gOrigin = current(config, widget, displayed, columns).copy();
                c.gRequested = null;
                c.op(line, cells(c.gSnapshot) + " " + cellText(c.gOrigin));
                return true;
            }
            case "drag": // drag <column> <row>: updateGesture's move target
            case "stretch": { // stretch <dw> <dh>: updateGesture's resize target
                DashboardLayout.Cell target = c.gOrigin.copy();
                int columns = c.gColumns;
                if (a[0].equals("stretch")) {
                    int minimumWidth = c.gWidget.minimumWidth(columns, c.gWidth, 10, c.gScale);
                    target.w = Math.max(minimumWidth, Math.min(columns - target.x, c.gOrigin.w + Integer.parseInt(a[1])));
                    float widthDp = target.w * ((c.gWidth + 10f) / columns) - 10f;
                    target.h = Math.max(c.gWidget.minimumHeight(widthDp), Math.min(16, c.gOrigin.h + Integer.parseInt(a[2])));
                } else {
                    target.x = Math.max(0, Math.min(columns - target.w, Integer.parseInt(a[1])));
                    target.y = Math.max(0, Math.min(300, Integer.parseInt(a[2])));
                }
                boolean changed = c.gRequested == null || target.x != c.gRequested.x || target.y != c.gRequested.y
                        || target.w != c.gRequested.w || target.h != c.gRequested.h;
                if (changed) {
                    c.gRequested = target;
                    ArrayList<DashboardLayout.Cell> next = new ArrayList<>();
                    for (DashboardLayout.Cell original : c.gSnapshot) next.add(original.id.equals(target.id) ? target.copy() : original.copy());
                    apply(config, DashboardLayout.preview(next, columns, target.id), columns);
                }
                c.op(line, changed + " " + cellText(target) + " " + bank(config, columns));
                return true;
            }
            case "finish": {
                boolean recorded = false;
                if (!a[1].equals("commit")) apply(config, c.gStored, c.gColumns);
                else {
                    apply(config, DashboardLayout.withoutLeadingRows(config.layout(c.gColumns, c.gWidget.id)), c.gColumns);
                    config.save();
                    recorded = recordEdit(c, c.gHistory);
                }
                c.gWidget = null;
                c.op(line, recorded + " " + bank(config, c.gColumns) + " " + state(c));
                return true;
            }
            case "add": { // add <type> <columns> <width> <scale>: the palette's pick, then its Save
                DashboardConfig.Widget widget = new DashboardConfig.Widget(a[1]);
                // The palette's pick: the new card below everything at the grid's columns, until its Save.
                int addColumns = Integer.parseInt(a[2]), end = 0;
                for (DashboardConfig.Widget item : config.widgets) {
                    DashboardLayout.Cell cell = config.widgetLayouts(item).get(addColumns);
                    if (cell != null) end = Math.max(end, cell.y + cell.h);
                }
                config.widgetLayouts(widget).put(addColumns, new DashboardLayout.Cell(widget.id, 0, end,
                        widget.defaultWidth(addColumns), widget.defaultHeight()));
                DashboardEditHistory.Snapshot before = DashboardEditHistory.capture(config);
                config.widgets.add(widget);
                settle(config, Integer.parseInt(a[2]), Float.parseFloat(a[3]), Float.parseFloat(a[4]), widget.id);
                boolean recorded = recordEdit(c, before);
                config.save();
                c.op(line, recorded + " " + state(c));
                return true;
            }
            case "duplicate": { // duplicate <widget> <columns> <width> <scale>
                DashboardConfig.Widget widget = config.widgets.get(Integer.parseInt(a[1]));
                if (widget.type.equals("lock") || widget.type.equals("lockbar") || config.widgets.size() >= 32) { c.op(line, "refused " + state(c)); return true; }
                DashboardEditHistory.Snapshot before = DashboardEditHistory.capture(config);
                DashboardConfig.Widget copy = AllWidgetsDashboard.emptyCopy(widget);
                copy.title = widget.title; copy.metric = widget.metric; copy.note = widget.note;
                copy.keys.clear(); copy.keys.addAll(widget.keys);
                copy.quickActions.clear(); copy.quickActions.addAll(widget.quickActions);
                copy.color = widget.color; copy.windowMs = widget.windowMs; copy.minimum = widget.minimum; copy.maximum = widget.maximum;
                copy.advertisedWh = widget.advertisedWh; copy.showDisconnect = widget.showDisconnect; copy.absoluteAxis = widget.absoluteAxis;
                for (boolean expanded : new boolean[] {false, true}) {
                    Map<Integer, DashboardLayout.Cell> target = copy.layouts(expanded);
                    for (Map.Entry<Integer, DashboardLayout.Cell> entry : widget.layouts(expanded).entrySet()) {
                        DashboardLayout.Cell original = entry.getValue();
                        target.put(entry.getKey(), new DashboardLayout.Cell(copy.id, original.x, original.y + original.h, original.w, original.h));
                    }
                }
                config.widgets.add(copy);
                settle(config, Integer.parseInt(a[2]), Float.parseFloat(a[3]), Float.parseFloat(a[4]), copy.id);
                recordEdit(c, before);
                config.save();
                c.op(line, "copied " + state(c));
                return true;
            }
            case "remove": {
                DashboardConfig.Widget widget = config.widgets.get(Integer.parseInt(a[1]));
                DashboardEditHistory.Snapshot before = DashboardEditHistory.capture(config);
                config.widgets.remove(widget);
                config.save();
                recordEdit(c, before);
                c.op(line, state(c));
                return true;
            }
            case "size": // size <widget> <w> <h> <columns> <width> <scale>: the Size picker's Apply
            case "position": { // position <widget> <column> <row> <columns> <width> <scale>: the Position picker's Move (1-based)
                DashboardConfig.Widget widget = config.widgets.get(Integer.parseInt(a[1]));
                int columns = Integer.parseInt(a[4]);
                float width = Float.parseFloat(a[5]), scale = Float.parseFloat(a[6]);
                List<DashboardLayout.Cell> displayed = config.layout(columns, null, width, 10, scale);
                DashboardEditHistory.Snapshot before = DashboardEditHistory.capture(config);
                apply(config, snapshotCells(config, displayed, columns), columns);
                DashboardLayout.Cell latest = config.widgetLayouts(widget).get(columns);
                if (a[0].equals("size")) { latest.w = Integer.parseInt(a[2]); latest.h = Integer.parseInt(a[3]); }
                else {
                    latest.x = Math.max(0, Math.min(columns - 1, Integer.parseInt(a[2]) - 1));
                    latest.y = Math.max(0, Math.min(300, Integer.parseInt(a[3]) - 1));
                }
                settle(config, columns, width, scale, widget.id);
                recordEdit(c, before);
                config.save();
                c.op(line, bank(config, columns) + " " + state(c));
                return true;
            }
            case "defaults": {
                DashboardEditHistory.Snapshot before = DashboardEditHistory.captureWithColumns(config);
                config.reset();
                c.op(line, recordEdit(c, before) + " " + config.columnPreference() + " " + state(c));
                return true;
            }
            case "restoreEdit": { // restoreLayoutSlot's Restore
                boolean restored = config.restoreSlot(Integer.parseInt(a[1]));
                if (restored) c.history.clear();
                c.op(line, restored + " " + state(c));
                return true;
            }
            case "chooseColumns":
                c.prefs.edit().putInt("dashboard_columns", Integer.parseInt(a[1])).apply();
                c.op(line, Integer.toString(config.columnPreference()));
                return true;
            case "undo": c.op(line, c.history.undo(config) + " " + config.columnPreference() + " " + state(c)); return true;
            case "redo": c.op(line, c.history.redo(config) + " " + config.columnPreference() + " " + state(c)); return true;
            case "clear": c.history.clear(); c.op(line, state(c)); return true;
            // The validation's own steps on the history alone: captures, raw changes, record.
            case "snap": c.snaps.add(DashboardEditHistory.capture(config)); c.op(line, Integer.toString(c.snaps.size() - 1)); return true;
            case "snapcols": c.snaps.add(DashboardEditHistory.captureWithColumns(config)); c.op(line, Integer.toString(c.snaps.size() - 1)); return true;
            case "record":
                try { c.op(line, c.history.record(c.snaps.get(Integer.parseInt(a[1])), config) + " " + state(c)); }
                catch (IllegalArgumentException foreign) { c.op(line, "rejected " + state(c)); }
                return true;
            case "title": config.widgets.get(Integer.parseInt(a[1])).title = a[2].replace('_', ' '); c.op(line, state(c)); return true;
            case "cell": { // cell <widget> <columns> <x> <y> <w> <h> [expanded]: a raw change to one placement
                DashboardConfig.Widget widget = config.widgets.get(Integer.parseInt(a[1]));
                boolean expanded = a.length > 7 && a[7].equals("expanded");
                widget.layouts(expanded).put(Integer.parseInt(a[2]), new DashboardLayout.Cell(widget.id, Integer.parseInt(a[3]),
                        Integer.parseInt(a[4]), Integer.parseInt(a[5]), Integer.parseInt(a[6])));
                c.op(line, state(c));
                return true;
            }
            case "swap": {
                int i = Integer.parseInt(a[1]), j = Integer.parseInt(a[2]);
                DashboardConfig.Widget first = config.widgets.get(i);
                config.widgets.set(i, config.widgets.get(j)); config.widgets.set(j, first);
                c.op(line, state(c));
                return true;
            }
            case "drop": config.widgets.remove(Integer.parseInt(a[1])); c.op(line, state(c)); return true;
            case "slotName": { // slotName <typed> <shown> <index>: "-" is empty, "_" a space
                int index = Integer.parseInt(a[3]);
                String typed = a[1].equals("-") ? "" : a[1].replace('_', ' '), shown = a[2].equals("-") ? "" : a[2].replace('_', ' ');
                String name = config.slotNameToSave(typed, shown, config.slot(index), index);
                c.op(line, name == null ? "null" : name);
                return true;
            }
            default: return false;
        }
    }

    /** Stored dashboards written by hand: legacy fields, damage and every bound readWidgets applies. */
    static final String[] STORED = {
        // The legacy fixture's widget (Volt 1.3.1), no expanded layouts and no quick actions.
        "[{\"id\":\"w1\",\"type\":\"battery\",\"title\":\"Synthetic\",\"metric\":\"speed_kmh\",\"note\":\"Synthetic note\",\"color\":1,\"window\":120000,\"min\":0,\"max\":100,\"advertisedWh\":0,\"showDisconnect\":true,\"absoluteAxis\":false,\"keys\":[\"battery_percent\"],\"layouts\":{\"2\":[0,0,2,2],\"4\":[0,0,2,2]}}]",
        // 0.6.0's photo card with the old generic keys, and the old four-stat default; one already migrated.
        "[{\"id\":\"p1\",\"type\":\"scooter\",\"title\":\"Your scooter\",\"keys\":[\"remaining_range_km\",\"power_w\",\"battery_health_percent\",\"temperature_c\"],\"layouts\":{\"3\":[0,0,3,4]}},"
                + "{\"id\":\"p2\",\"type\":\"scooter\",\"scooterStats\":true,\"keys\":[\"odometer_km\",\"driving_mode\",\"charge_cycles\",\"capacity_throughput_ah\"]},"
                + "{\"id\":\"p3\",\"type\":\"scooter\",\"scooterStats\":true,\"glanceableScooterStats\":true,\"keys\":[\"odometer_km\",\"driving_mode\",\"charge_cycles\",\"capacity_throughput_ah\"]}]",
        // The capacity card's old default title, a custom one, bounds on colour, window, range and rating.
        "[{\"id\":\"c1\",\"type\":\"capacity\",\"title\":\"Capacity experiment\",\"color\":9,\"window\":10,\"min\":5,\"max\":5,\"advertisedWh\":20000},"
                + "{\"id\":\"c2\",\"type\":\"capacity\",\"title\":\"Mine\",\"color\":-3,\"window\":99999999999999,\"min\":-1.5,\"max\":12.25,\"advertisedWh\":512.5},"
                + "{\"id\":\"g1\",\"type\":\"gauge\",\"min\":\"2\",\"max\":\"8.5\",\"color\":\"2\",\"window\":\"60000\",\"showDisconnect\":\"false\",\"absoluteAxis\":\"TRUE\"}]",
        // Unknown types, duplicate ids, a long id, blank ids, a missing id, quick actions to normalize, too many keys, bad layouts.
        "[{\"id\":\"u1\",\"type\":\"radar\"},{\"id\":\"q1\",\"type\":\"quick\",\"quickActions\":[\"bogus\",\"rides\",\"rides\",7,\"lights\",\"stats\",\"controls\",\"more:App\",\"more:Data\",\"more:Lab\",\"section:Ride\",\"charge_done_by\"]},"
                + "{\"id\":\"q1\",\"type\":\"note\"},{\"id\":\"" + repeat("x", 81) + "\",\"type\":\"note\"},{\"id\":\" \",\"type\":\"note\"},{\"id\":\"\",\"type\":\"trip\"},"
                + "{\"id\":\"s1\",\"type\":\"shortcuts\",\"quickActions\":[]},{\"id\":\"s2\",\"type\":\"shortcuts\",\"quickActions\":[\"feature:headlight\",\"feature:cruise_control\",\"lights\",\"rides\",\"stats\"]},"
                + "{\"id\":\"k1\",\"type\":\"readings\",\"keys\":[\"a\",\"b\",\"c\",\"d\",\"e\",\"f\",\"g\",\"h\",\"i\",\"j\",\"k\",\"l\",\"m\",\"n\"],"
                + "\"layouts\":{\"1\":[0,0,1],\"2\":[1,2,1,3],\"7\":[0,0,1,1],\"x\":[0,0,1,1],\"3\":[-4,999,9,40]},\"expandedLayouts\":{}}]",
        // Text that needs escaping, unicode, "/" and a control character; a note; an empty expanded bank kept as the owner's.
        "[{\"id\":\"n/1\",\"type\":\"note\",\"title\":\"Tyres \\\"front\\\" & back/\\u00e9\\u2028\",\"note\":\"Line one\\nLine\\ttwo \\u0001 \\ud83d\\udef4\",\"layouts\":{\"5\":[1,3,2,2]},\"expandedLayouts\":{\"6\":[0,0,6,3]}},"
                + "{\"id\":\"l1\",\"type\":\"lock\",\"showDisconnect\":false,\"layouts\":{\"1\":[0,0,1,2],\"4\":[0,0,4,3]}},{\"id\":\"lb\",\"type\":\"lockbar\"},{\"id\":\"r1\",\"type\":\"ride\"}]",
        // Android's lenient reader: comments, single quotes, unquoted names and values, "=" and ";" separators, octal and
        // exponent numbers, a big long.
        "[ /* c */ {id:'v1', type:tiles; 'color'=>01, window=6e4, min=-0, max=1e2, advertisedWh=0.5, keys:[power_w,temperature_c], layouts:{2:[0,0,2,1]}} # x\n, {\"id\":\"v2\",\"type\":\"trip\",\"window\":12345678901234}]",
        // Unreadable: not an array, an element that isn't an object, a widget missing its type.
        "{\"id\":\"x\"}",
        "[1,2]",
        "[{\"id\":\"m1\"}]",
        // Thirty-three widgets: only the first 32 are read.
        manyWidgets(33),
    };

    private static String repeat(String s, int n) { StringBuilder b = new StringBuilder(); for (int i = 0; i < n; i++) b.append(s); return b.toString(); }

    private static String manyWidgets(int n) {
        StringBuilder b = new StringBuilder("[");
        for (int i = 0; i < n; i++) {
            if (i > 0) b.append(',');
            b.append("{\"id\":\"m").append(i).append("\",\"type\":\"").append(DashboardConfig.TYPES[i % DashboardConfig.TYPES.length]).append("\"}");
        }
        return b.append(']').toString();
    }

    /** A saved slot, as Android writes one, for the hand-written stored cases. */
    static String slot(String name, long savedAt, int columns, String widgets) {
        return "{\"version\":1,\"name\":\"" + name + "\",\"savedAt\":" + savedAt + ",\"columns\":" + columns + ",\"widgets\":" + widgets + "}";
    }

    private static List<Case> cases() {
        List<Case> out = new ArrayList<>();
        String p = "8c1f3a52-0d7e-4b8e-9a41-5b2f6c7d8e90";
        // A first dashboard: the release defaults, five columns, the example in slot 3; every width laid out.
        Case first = new Case("first", p);
        run(first, "open", "columns", "layout 1 -", "layout 2 -", "layout 3 -", "layout 4 -", "layout 5 -", "layout 6 -", "layout 9 -",
                "slot 0", "slot 1", "slot 2", "save");
        out.add(first);
        // The UT5 MAX and the GT3 Max: their model's Setting tiles on a first dashboard, then a model learned later.
        for (DeviceDescriptor d : new DeviceDescriptor[] {descriptor("N2538000US0000001", "25382"), descriptor("", "24431")}) {
            String tiles = String.join(",", ModelTiles.settingTiles(d));
            Case model = new Case("model-" + d.advertisedPid, p);
            run(model, "open compact " + tiles, "layout 5 -", "layout 6 -", "layout 2 -");
            out.add(model);
            Case wide = new Case("model-wide-" + d.advertisedPid, p);
            run(wide, "open expanded " + tiles, "layout 6 -", "layout 4 -", "layout 1 -", "save");
            out.add(wide);
            Case learned = new Case("learned-" + d.advertisedPid, p);
            run(learned, "open", "adapt " + tiles, "adapt " + tiles, "adapt feature:cruise_control feature:maximum_speed,feature:timed_charging");
            out.add(learned);
        }
        Case prev = new Case("previous-tiles", p);
        run(prev, "open compact feature:maximum_speed,feature:cruise_control", "adapt feature:timed_charging,feature:cruise_control feature:maximum_speed,feature:cruise_control");
        out.add(prev);
        // Another scooter's dashboard exists: no five-column choice for this one; reset sets it.
        Case second = new Case("second-profile", p);
        second.put("dashboard_v1_other", "[]");
        run(second, "open", "columns", "reset", "columns");
        out.add(second);
        Case adaptive = new Case("adaptive-installation", p);
        adaptive.put("dashboard_columns", 0);
        run(adaptive, "open", "columns", "layout 3 -");
        out.add(adaptive);
        // Each hand-written stored dashboard, opened compact and expanded, laid out, saved.
        for (int i = 0; i < STORED.length; i++) {
            for (String mode : new String[] {"compact", "expanded"}) {
                Case stored = new Case("stored-" + i + "-" + mode, p);
                stored.put("dashboard_v1_" + p, STORED[i]).put("dashboard_columns", 3).put("dashboard_empty_example_v1_" + p, true);
                run(stored, "parse dashboard_v1_" + p, "open " + mode, "layout 3 -", "layout 6 -", "layout 2 w1",
                        "measured 3 - 344 10 1", "measured 5 - 344 10 1.4", "measured 6 - 852 12 2", "measured 1 - 100 10 1", "save");
                out.add(stored);
            }
        }
        // Priorities while laid out, and measured widths at a large text size.
        Case priority = new Case("priority", p);
        priority.put("dashboard_v1_" + p, STORED[4]).put("dashboard_empty_example_v1_" + p, true).put("dashboard_columns", 4);
        run(priority, "open", "layout 4 l1", "layout 4 n/1", "measured 4 n/1 300 10 2", "layout 4 -");
        out.add(priority);
        // Slots: save, read back, restore, names cleaned, an unreadable one, the example's name, failing commits.
        Case slots = new Case("slots", p);
        slots.put("dashboard_slot_v1_" + p + "_1", "{not json").put("dashboard_slot_v1_" + p + "_0",
                slot("Saved earlier", 1_700_000_000_000L, 4, STORED[0]));
        run(slots, "open", "slot 0", "slot 1", "slot 2", "slot 3", "slot -1", "restoreSlot 1", "restoreSlot 0", "columns",
                "saveSlot 1 __My___layout__ 5", "slot 1", "saveSlot 0 - 2", "slot 0", "saveSlot 2 All_widgets 6", "slot 2",
                "saveSlot 3 x 2", "saveSlot 0 x 7", "saveSlot 0 x -1", "restoreSlot 2", "slot 2", "saveSlot 2 All_widgets 6", "slot 2",
                "failCommits on", "saveSlot 0 Lost 3", "restoreSlot 1", "failCommits off", "slot 0", "restoreSlot 1", "columns");
        out.add(slots);
        // The example slot: seeded, recognised, kept empty when the owner emptied it, owners' and older examples.
        Case example = new Case("example", p);
        run(example, "open", "slot 2", "restoreSlot 2", "layout 6 -", "layout 2 -", "layout 4 -", "saveSlot 2 All_widgets 6", "slot 2",
                "saveSlot 2 Mine 6", "slot 2");
        out.add(example);
        // Developer options › Test layouts › slot 3 (forceExampleSlot): the example over the owner's slot 3, and a failed save.
        Case forced = new Case("example-forced", p);
        run(forced, "open", "saveSlot 2 Mine 6", "slot 2", "forceExample", "slot 2", "restoreSlot 2", "failCommits on", "forceExample",
                "failCommits off", "slot 2");
        out.add(forced);
        Case kept = new Case("example-kept-empty", p);
        kept.put("dashboard_empty_example_v1_" + p, true);
        run(kept, "open", "slot 2");
        out.add(kept);
        Case older = new Case("example-older", p);
        older.put("dashboard_slot_v1_" + p + "_2", slot("All widgets", 1_600_000_000_000L, 6,
                "[{\"id\":\"0a1b2c3d-4e5f-4a6b-8c7d-8e9f0a1b2c3d\",\"type\":\"note\",\"title\":\"Note\",\"metric\":\"power_w\",\"note\":\"Check tyre pressure\",\"color\":0,\"window\":86400000,\"min\":0,\"max\":100,\"advertisedWh\":0,\"keys\":[],\"layouts\":{}}]"));
        older.put("dashboard_slot_v1_" + p + "_0", slot("Slot 1", 1_600_000_000_000L, 0, "[]"));
        older.put("dashboard_slot_v1_" + p + "_1", slot("Bad name ", 1_600_000_000_000L, 0, "[]"));
        run(older, "open", "slot 0", "slot 1", "slot 2", "restoreSlot 0", "columns");
        out.add(older);
        Case exampleIds = new Case("example-ids", p);
        exampleIds.put("dashboard_slot_v1_" + p + "_2", slot("All widgets", 1_600_000_000_000L, 6,
                "[{\"id\":\"566f6c74-1234-8abc-9def-0123456789ab\",\"type\":\"note\",\"title\":\"Note\",\"metric\":\"power_w\",\"note\":\"Check tyre pressure\",\"color\":0,\"window\":86400000,\"min\":0,\"max\":100,\"advertisedWh\":0,\"keys\":[],\"layouts\":{}},"
                        + "{\"id\":\"566f6c74-1234-8abc-9def-0123456789ac\",\"type\":\"note\",\"title\":\"Note\",\"metric\":\"power_w\",\"note\":\"\",\"color\":0,\"window\":86400000,\"min\":0,\"max\":100,\"advertisedWh\":0,\"keys\":[],\"layouts\":{}}]"));
        exampleIds.put("dashboard_slot_v1_" + p + "_0", slot("All widgets", 1_600_000_000_000L, 6,
                "[{\"id\":\"566f6c74-1234-8abc-9def-0123456789ad\",\"type\":\"gauge\",\"title\":\"Speed\",\"metric\":\"speed_kmh\",\"note\":\"\",\"color\":0,\"window\":86400000,\"min\":0,\"max\":50,\"advertisedWh\":0,\"keys\":[],\"layouts\":{}}]"));
        exampleIds.put("dashboard_slot_v1_" + p + "_1", slot("All widgets", 1_600_000_000_000L, 6,
                "[{\"id\":\"566f6c74-1234-8abc-9def-0123456789ae\",\"type\":\"gauge\",\"title\":\"Speed\",\"metric\":\"speed_kmh\",\"note\":\"\",\"color\":0,\"window\":86400000,\"min\":0,\"max\":50,\"advertisedWh\":0,\"keys\":[],\"layouts\":{}}]"));
        run(exampleIds, "open", "slot 0", "slot 1", "slot 2");
        out.add(exampleIds);
        // Damaged slots validateSlot refuses.
        String good = "{\"id\":\"d1\",\"type\":\"note\",\"title\":\"t\",\"metric\":\"power_w\",\"note\":\"\",\"color\":0,\"window\":60000,\"min\":0,\"max\":1,\"advertisedWh\":0,\"keys\":[],\"layouts\":{}}";
        String[] damaged = {
            slot("Ok", 5, 3, "[" + good + "]"),
            "{\"version\":2,\"name\":\"Ok\",\"savedAt\":5,\"columns\":3,\"widgets\":[]}",
            slot("Ok", 0, 3, "[]"), slot("Ok", 5, 7, "[]"), slot("", 5, 3, "[]"), slot(" Ok", 5, 3, "[]"),
            slot("Ok", 5, 3, "[" + good.replace("\"color\":0", "\"color\":4") + "]"),
            slot("Ok", 5, 3, "[" + good.replace("\"color\":0", "\"color\":1.0") + "]"),
            slot("Ok", 5, 3, "[" + good.replace("\"window\":60000", "\"window\":59999") + "]"),
            slot("Ok", 5, 3, "[" + good.replace("\"max\":1", "\"max\":0") + "]"),
            slot("Ok", 5, 3, "[" + good.replace("\"layouts\":{}", "\"layouts\":{\"3\":[2,0,2,1]}") + "]"),
            slot("Ok", 5, 3, "[" + good.replace("\"layouts\":{}", "\"layouts\":{\"3\":[0,1325,1,16]}") + "]"),
            slot("Ok", 5, 3, "[" + good.replace("\"layouts\":{}", "\"layouts\":{\"3\":[0,1324,1,16]}") + "]"),
            slot("Ok", 5, 3, "[" + good.replace("\"layouts\":{}", "\"layouts\":{\"0\":[0,0,1,1]}") + "]"),
            slot("Ok", 5, 3, "[" + good.replace("\"type\":\"note\"", "\"type\":\"scooter\"") + "]"),
            slot("Ok", 5, 3, "[" + good.replace("\"type\":\"note\"", "\"type\":\"scooter\",\"scooterStats\":true,\"glanceableScooterStats\":true") + "]"),
            slot("Ok", 5, 3, "[" + good.replace("\"keys\":[]", "\"keys\":[],\"quickActions\":[\"lights\"]") + "]"),
            slot("Ok", 5, 3, "[" + good.replace("\"type\":\"note\"", "\"type\":\"shortcuts\"").replace("\"keys\":[]", "\"keys\":[],\"quickActions\":[\"lights\"]") + "]"),
            slot("Ok", 5, 3, "[" + good.replace("\"keys\":[]", "\"keys\":[],\"showDisconnect\":\"yes\"") + "]"),
            slot("Ok", 5, 3, "[" + good + "," + good + "]"),
            slot("Ok", 5, 3, "[" + good.replace("\"title\":\"t\"", "\"title\":5") + "]"),
            slot("Ok", 5, 3, "[" + good.replace("\"advertisedWh\":0", "\"advertisedWh\":10001") + "]"),
        };
        for (int i = 0; i < damaged.length; i++) {
            Case d = new Case("damaged-" + i, p);
            d.put("dashboard_slot_v1_" + p + "_0", damaged[i]).put("dashboard_empty_example_v1_" + p, true);
            run(d, "open", "slot 0", "restoreSlot 0", "columns");
            out.add(d);
        }
        // ---- Editing (PR 2): gestures, the edit actions, saved layouts and the history on its own. Widths are the grid's
        // on an iPhone SE (335), a 17 Pro (370) and a 17 Pro Max (408), at Volt's default and doubled text.
        Case gestures = new Case("edit-gestures", p);
        run(gestures, "open", "history",
                "begin 0 3 move 370 1", "drag 1 4", "drag 1 4", "drag 0 9", "drag 9 999", "finish commit", "undo", "redo",
                "begin 2 3 resize 370 1", "stretch 1 2", "stretch -5 -9", "stretch 9 30", "finish commit",
                "begin 1 2 move 335 1", "drag 1 1", "finish cancel",
                "begin 3 3 move 370 1", "finish commit",
                "begin 4 1 resize 335 2", "stretch 0 3", "finish commit",
                "begin 2 5 move 408 1", "drag 3 0", "finish commit",
                "undo", "undo", "undo", "redo", "redo", "save");
        out.add(gestures);
        Case actions = new Case("edit-actions", p);
        run(actions, "open", "history",
                "add note 3 370 1", "add gauge 2 335 1", "title 6 Kept", "duplicate 6 3 370 1", "duplicate 1 3 370 1",
                "remove 0", "size 2 3 4 3 370 1", "size 2 1 1 3 370 1", "position 3 1 5 3 370 1", "position 3 9 999 3 370 1",
                "undo", "undo", "undo", "redo", "redo", "title 0 After_undo", "redo", "redo", "redo",
                "chooseColumns 2", "defaults", "undo", "redo", "undo", "columns", "defaults", "defaults", "chooseColumns 0", "save");
        out.add(actions);
        Case wide = new Case("edit-expanded", p);
        run(wide, "open expanded", "history", "begin 0 6 resize 600 1", "stretch -2 3", "finish commit", "add charging 6 600 1",
                "duplicate 6 6 600 1", "undo", "undo", "undo", "redo", "save");
        out.add(wide);
        Case editSlots = new Case("edit-slots", p);
        run(editSlots, "open", "history", "saveSlot 0 Mine 3", "add note 3 370 1", "restoreEdit 0", "undo", "restoreEdit 1",
                "slotName - - 0", "slotName Mine Mine 0", "slotName Other Mine 0", "slotName Slot_1 Slot_1 0", "slotName - - 1",
                "slot 2", "slotName All_widgets All_widgets 2", "restoreEdit 2", "slotName All_widgets All_widgets 2",
                "duplicate 1 3 370 1", "slotName All_widgets All_widgets 2", "add note 3 370 1", "slotName All_widgets All_widgets 2",
                "slotName Renamed All_widgets 2", "saveSlot 2 All_widgets 3", "slot 2");
        out.add(editSlots);
        // android-tests/DashboardSlotsValidation's editHistory* cases, step for step on the in-memory store.
        Case structure = new Case("history-structure", p);
        run(structure, "open", "history", "snap", "cell 1 6 3 4 3 5", "cell 0 6 0 0 2 4", "record 0", "title 1 Keep_this_name",
                "undo", "redo", "add note 6 600 1", "title 6 Retain_edits", "undo", "redo", "duplicate 6 6 600 1", "undo", "redo",
                "snap", "drop 1", "record 1", "title 0 Latest_retained", "undo", "redo", "undo");
        out.add(structure);
        Case bounds = new Case("history-bounds", p);
        run(bounds, "history 0", "history 41", "open", "history 2", "undo", "redo", "snap", "record 0", "snap", "swap 0 1", "record 1",
                "undo", "snap", "title 0 Settings_only", "record 2", "redo", "undo", "snap", "cell 0 6 0 9 6 1", "record 3", "clear",
                "snap", "cell 0 6 0 1 6 1", "record 4", "snap", "cell 0 6 0 2 6 1", "record 5", "snap", "cell 0 6 0 3 6 1", "record 6",
                "snap", "cell 0 6 0 4 6 1", "record 7", "undo", "undo", "undo", "redo", "redo", "redo");
        out.add(bounds);
        Case both = new Case("history-both-displays", p);
        run(both, "open expanded", "history", "snap", "cell 0 5 2 0 3 7 expanded", "record 0", "snap", "cell 0 5 0 0 1 3", "record 1",
                "title 0 Latest_title", "undo", "undo", "redo", "redo", "snap", "cell 0 5 0 0 1 3", "record 2");
        out.add(both);

        return out;
    }

    private static void configs(ParityExport.Json out) {
        out.key("configs").open('[');
        for (Case c : cases()) {
            out.open('{').key("name").str(c.name).key("profile").str(c.profile).key("initial").str(c.initial);
            out.key("ops").open('[');
            // The stored values after an operation that left them as they were are written "=" (the file stays small).
            // "As they were" compares the written (normalized) form too: two saves a millisecond apart differ only in
            // the raw savedAt, which the file writes as the case's fixed time, so the output never depends on timing.
            String previous = c.initial, previousShown = null;
            for (String[] row : c.ops) {
                out.open('[');
                for (int i = 0; i < row.length; i++) {
                    String v = row[i] == null ? null : stable(row[i], c.ids, c.inputIds);
                    if (i == row.length - 1) {
                        String raw = row[i];
                        boolean same = raw.equals(previous) || (v != null && v.equals(previousShown));
                        previous = raw;
                        previousShown = v;
                        if (same) v = "=";
                    }
                    if (v == null) out.nul(); else out.str(v);
                }
                out.close(']');
            }
            out.close(']');
            out.close('}');
        }
        out.close(']');
    }

    // ---- Slot names ----

    private static void slotNames(ParityExport.Json out) throws Exception {
        java.lang.reflect.Method name = DashboardConfig.class.getDeclaredMethod("slotName", String.class, int.class);
        name.setAccessible(true);
        String[] names = {null, "", "   ", "My layout", "  My \t layout\n\u0001x ", "A" + repeat("b", 45), repeat("ab ", 20), "é🛴 two",
                repeat("x", 39) + "  y", repeat("x", 39) + "y", "Slot 1", "Slot 3", " sep　wide", "tab\u000bvt"};
        out.key("slotNames").open('[');
        for (String n : names)
            for (int index = 0; index < 3; index++) {
                out.open('{').key("in");
                if (n == null) out.nul(); else out.str(n);
                out.key("index").num(index).key("out").str((String) name.invoke(null, n, index)).close('}');
            }
        out.close(']');
    }
}
