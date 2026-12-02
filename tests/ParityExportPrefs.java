package com.jjricks.volt;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.TreeSet;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * The iPhone parity kit's settings registry (ios/Parity/prefs-v1.json; ios/README.md, "Parity kit"): every rule of
 * BackupRegistry, as the running Java holds it (namespace, key, prefix, type, category or exclusion reason, and the
 * per-scooter, slot and replace-only flags), the categories, and the defaults Android's read sites give each key.
 *
 * The defaults come from a scan of src/com/jjricks/volt: every SharedPreferences getX(key, default) whose key resolves
 * (a literal, a String constant, or a literal or constant prefix followed by "+") to a registered key of the getter's
 * type. A default that names a constant is resolved to its literal; any other expression is kept as its source text.
 * ios/VoltKit's PrefsRegistry mirrors every rule and every read default, so a new or changed Android setting fails the
 * Swift tests until the iPhone's table follows it.
 *
 * Also golden cases for Rule.matches, profile and rename, BackupRegistry.rule and validateTypes' text size bound.
 */
final class ParityExportPrefs {
    private ParityExportPrefs() {}

    private static final Pattern GETTER = Pattern.compile("\\.get(String|Boolean|Int|Long|Float|StringSet)\\(");

    static String build(Path root) throws IOException {
        Path src = root.resolve("src/com/jjricks/volt");
        Map<String, String> sources = new TreeMap<String, String>();
        try (DirectoryStream<Path> files = Files.newDirectoryStream(src, "*.java")) {
            for (Path file : files) {
                String name = file.getFileName().toString();
                sources.put(name.substring(0, name.length() - 5), new String(Files.readAllBytes(file), StandardCharsets.UTF_8));
            }
        }
        ParityExportPrefs.sources = sources;
        UNRESOLVED.clear();
        Map<String, Map<String, String>> constants = constants(sources);
        List<BackupRegistry.Rule> rules = BackupRegistry.rules();
        Map<BackupRegistry.Rule, Set<String>> reads = new HashMap<BackupRegistry.Rule, Set<String>>();
        for (BackupRegistry.Rule rule : rules) reads.put(rule, new TreeSet<String>());
        for (Map.Entry<String, String> file : sources.entrySet()) scan(file.getKey(), file.getValue(), constants, rules, reads);

        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportPrefs.java")
                .key("covers").str("BackupRegistry: every rule, its categories and namespaces, the defaults at Android's read sites, "
                        + "and Rule.matches, profile, rename, BackupRegistry.rule and validateTypes' text size bound");
        out.key("registryVersion").num(BackupRegistry.VERSION);
        out.key("categories").open('[');
        for (int i = 0; i < BackupRegistry.CATEGORIES.length; i++)
            out.open('{').key("id").str(BackupRegistry.CATEGORIES[i]).key("label").str(BackupRegistry.LABELS[i]).close('}');
        out.close(']');
        out.key("namespaces").open('[');
        for (String namespace : BackupRegistry.NAMESPACES) out.str(namespace);
        out.close(']');
        out.key("privateNamespaces").open('[');
        for (String namespace : BackupRegistry.PRIVATE_NAMESPACES) out.str(namespace);
        out.close(']');
        out.key("rules").open('[');
        for (BackupRegistry.Rule rule : rules) {
            out.open('{').key("namespace").str(rule.namespace).key("key").str(rule.key).key("prefix").bool(rule.prefix)
                    .key("type").str(type(rule.type));
            out.key("category");
            if (rule.category == null) out.nul(); else out.str(rule.category);
            out.key("reason");
            if (rule.reason == null) out.nul(); else out.str(rule.reason);
            out.key("perProfile").bool(rule.perProfile).key("slot").bool(rule.slot).key("replaceOnly").bool(rule.replaceOnly);
            out.key("reads").open('[');
            for (String value : reads.get(rule)) out.str(value);
            out.close(']');
            Object absent = ABSENT.get(rule.key);
            if (absent instanceof Set) {
                out.key("absent").open('[');
                for (Object value : (Set<?>) absent) out.str(String.valueOf(value));
                out.close(']');
            } else if (absent != null) out.key("absent").str(String.valueOf(absent));
            out.close('}');
        }
        out.close(']');
        out.key("unresolvedReads").open('[');
        for (String site : UNRESOLVED) out.str(site);
        out.close(']');
        out.key("cases").open('[');
        lookups(out);
        out.close(']');
        out.close('}');
        return out.toString();
    }

    /**
     * What Android's reader makes of a key that has no stored value, for keys it reads through a pure function (or whose
     * getX default is a call): the value the iPhone's table must give for a missing key.
     */
    private static final Map<String, Object> ABSENT = new TreeMap<String, Object>();
    static {
        ABSENT.put("ride_chart_series", RideChartData.defaults());
        ABSENT.put("charge_chart_series", ChargeChartData.defaults());
        ABSENT.put(RidingBrightness.FIXED_KEY, BrightnessCurve.level(RidingBrightness.FIXED_DEFAULT_NOTCH));
        ABSENT.put(RidingClockSeconds.KEY, RidingClockSeconds.on(null));
        ABSENT.put(HomeStyle.KEY, HomeStyle.of(null));
        ABSENT.put(HomeMoment.CHARGING_KEY, HomeMoment.on(null));
        ABSENT.put(HomeMoment.RIDE_KEY, HomeMoment.on(null));
        ABSENT.put(HomeMoment.RECORDING_KEY, HomeMoment.on(null));
        ABSENT.put(MapStore.LIMIT_KEY, MapStore.limitMb(null));
        ABSENT.put("charge_live_lock_detail", ChargeLiveState.Detail.of(null).id);
        ABSENT.put("charge_live_chip", ChargeLiveState.Chip.of(null).id);
        ABSENT.put(ChargeEstimateTip.HIDDEN_PREFIX, ChargeEstimateTip.hidden(ChargeEstimateTip.Tip.values()[0], new HashMap<String, Object>()));
    }

    static String type(Class<?> type) {
        if (type == String.class) return "string";
        if (type == Boolean.class) return "boolean";
        if (type == Integer.class) return "int";
        if (type == Long.class) return "long";
        if (type == Float.class) return "float";
        if (type == Set.class) return "stringSet";
        throw new IllegalStateException("Unknown preference type " + type);
    }

    private static String getterType(String getter) {
        switch (getter) {
            case "String": return "string";
            case "Boolean": return "boolean";
            case "Int": return "int";
            case "Long": return "long";
            case "Float": return "float";
            default: return "stringSet";
        }
    }

    /**
     * Each file's simple constants, by class name and constant name: every declarator of a "static final" String, int,
     * long, float or boolean whose value is a literal, a sum or product of integer literals, or an earlier such constant.
     */
    private static Map<String, Map<String, String>> constants(Map<String, String> sources) {
        Map<String, Map<String, String>> all = new HashMap<String, Map<String, String>>();
        for (Map.Entry<String, String> file : sources.entrySet()) {
            Map<String, String> found = new HashMap<String, String>();
            Matcher m = DECLARATION.matcher(file.getValue());
            while (m.find()) {
                List<String> declarators = declarators(file.getValue(), m.end());
                for (String declarator : declarators) {
                    int equals = declarator.indexOf('=');
                    if (equals < 0) continue;
                    String name = declarator.substring(0, equals).trim(), value = declarator.substring(equals + 1).trim();
                    if (!name.matches("[A-Z][A-Z0-9_]*") || found.containsKey(name)) continue;
                    if (isLiteral(value)) found.put(name, literal(value));
                    else if (value.matches("[0-9 *+]+")) found.put(name, String.valueOf(arithmetic(value)));
                    else if (found.containsKey(value)) found.put(name, found.get(value));
                }
            }
            all.put(file.getKey(), found);
        }
        return all;
    }

    private static final Pattern DECLARATION = Pattern.compile("static\\s+final\\s+(?:String|int|long|float|boolean)\\s+(?=[A-Z])");

    /** The declarators from a declaration's first name to its ";", split at top-level commas. */
    private static List<String> declarators(String text, int start) {
        List<String> parts = new ArrayList<String>();
        int depth = 0, from = start;
        boolean inString = false;
        for (int i = start; i < text.length(); i++) {
            char c = text.charAt(i);
            if (inString) { if (c == '\\') i++; else if (c == '"') inString = false; continue; }
            if (c == '"') inString = true;
            else if (c == '(' || c == '[' || c == '{') depth++;
            else if (c == ')' || c == ']' || c == '}') depth--;
            else if ((c == ',' || c == ';') && depth == 0) {
                parts.add(text.substring(from, i));
                if (c == ';') return parts;
                from = i + 1;
            }
            if (depth < 0) return parts;
        }
        return parts;
    }

    /** A sum of products of non-negative integer literals. */
    private static long arithmetic(String expression) {
        long sum = 0;
        for (String term : expression.split("\\+")) {
            long product = 1;
            for (String factor : term.split("\\*")) product *= Long.parseLong(factor.trim());
            sum += product;
        }
        return sum;
    }

    /** A literal in one canonical spelling: strings quoted as written, numbers without suffixes or underscores. */
    private static String literal(String text) {
        if (text.startsWith("\"")) return text;
        if (text.equals("true") || text.equals("false") || text.equals("null")) return text;
        String number = text.replace("_", "");
        if (number.endsWith("L") || number.endsWith("l") || number.endsWith("F") || number.endsWith("f"))
            number = number.substring(0, number.length() - 1);
        if (number.startsWith(".")) number = "0" + number;
        if (number.startsWith("-.")) number = "-0" + number.substring(1);
        return number;
    }

    private static boolean isLiteral(String text) {
        return text.matches("\"(?:[^\"\\\\]|\\\\.)*\"|-?[0-9][0-9_]*[LlFf]?|-?[0-9]*\\.[0-9]+[Ff]?|true|false|null");
    }

    /** A constant reference (NAME or Class.NAME) as its literal, or null. */
    private static String resolve(String expression, String file, Map<String, Map<String, String>> constants) {
        String[] parts = expression.split("\\.");
        if (parts.length == 1) {
            Map<String, String> own = constants.get(file);
            return own == null ? null : own.get(parts[0]);
        }
        if (parts.length == 2) {
            Map<String, String> other = constants.get(parts[0]);
            return other == null ? null : other.get(parts[1]);
        }
        return null;
    }

    private static void scan(String file, String text, Map<String, Map<String, String>> constants, List<BackupRegistry.Rule> rules,
            Map<BackupRegistry.Rule, Set<String>> reads) {
        Matcher m = GETTER.matcher(text);
        while (m.find()) {
            List<String> args = arguments(text, m.end());
            if (args == null || args.size() != 2) continue;
            String keyExpression = args.get(0), fallback = args.get(1);
            String key = null;
            boolean prefix = false;
            int plus = topLevelPlus(keyExpression);
            String head = plus < 0 ? keyExpression : keyExpression.substring(0, plus).trim();
            if (head.startsWith("\"") && isLiteral(head)) key = unquote(head);
            else if (head.matches("[A-Za-z_][A-Za-z0-9_]*(\\.[A-Z][A-Z0-9_]*)?")) {
                String value = resolve(head, file, constants);
                if (value != null && value.startsWith("\"")) key = unquote(value);
            }
            prefix = plus >= 0;
            if (key == null && plus < 0) {
                String[] built = builtKey(head, file, constants);
                if (built != null) { key = built[0]; prefix = built[1] != null; }
            }
            if (key == null) {
                UNRESOLVED.add(file + ": get" + m.group(1) + "(" + keyExpression.replaceAll("\\s+", " ") + ", " + fallback.replaceAll("\\s+", " ") + ")");
                continue;
            }
            String type = getterType(m.group(1));
            for (BackupRegistry.Rule rule : rules) {
                if (rule.prefix != prefix || !rule.key.equals(key) || !type(rule.type).equals(type)) continue;
                reads.get(rule).add(fallbackText(fallback, file, constants));
            }
        }
    }

    /** Read sites whose key the scan can't resolve (a variable, an array element, a non-preference getX): PrefsRegistry.unscannedReads lists each, checked by hand, and the parity test fails on a new one. */
    private static final Set<String> UNRESOLVED = new TreeSet<String>();
    private static Map<String, String> sources = new TreeMap<String, String>();
    private static final Pattern CALL = Pattern.compile("(?s)(?:([A-Z][A-Za-z0-9_]*)\\.)?([a-z][A-Za-z0-9_]*)\\s*\\((.*)\\)");

    /**
     * A key built by a method (RangeSource.key(id), HomeQuickActions.key(id), chargerKey()): the method's one return
     * expression, a literal or constant optionally followed by "+". {key, null} for an exact key, {prefix, "+"} for a
     * prefix; null when the method isn't that simple.
     */
    private static String[] builtKey(String expression, String file, Map<String, Map<String, String>> constants) {
        Matcher call = CALL.matcher(expression);
        if (!call.matches()) return null;
        String owner = call.group(1) == null ? file : call.group(1);
        String text = sources.get(owner);
        if (text == null) return null;
        Matcher method = Pattern.compile("\\bString\\s+" + Pattern.quote(call.group(2)) + "\\s*\\([^)]*\\)\\s*\\{\\s*return\\s+([^;]+);").matcher(text);
        if (!method.find()) return null;
        String body = method.group(1).trim();
        int plus = topLevelPlus(body);
        String head = plus < 0 ? body : body.substring(0, plus).trim();
        String key = null;
        if (head.startsWith("\"") && isLiteral(head)) key = unquote(head);
        else if (head.matches("[A-Za-z_][A-Za-z0-9_]*(\\.[A-Z][A-Z0-9_]*)?")) {
            String value = resolve(head.contains(".") ? head : owner + "." + head, owner, constants);
            if (value == null) value = resolve(head, owner, constants);
            if (value != null && value.startsWith("\"")) key = unquote(value);
        }
        return key == null ? null : new String[] {key, plus < 0 ? null : "+"};
    }

    private static String fallbackText(String fallback, String file, Map<String, Map<String, String>> constants) {
        if (isLiteral(fallback)) return literal(fallback);
        if (fallback.matches("[A-Za-z_][A-Za-z0-9_]*(\\.[A-Za-z_][A-Za-z0-9_]*)?")) {
            String value = resolve(fallback, file, constants);
            if (value != null) return value;
        }
        return "expr:" + fallback.replaceAll("\\s+", " ");
    }

    private static String unquote(String literal) { return literal.substring(1, literal.length() - 1); }

    /** The index of a "+" outside strings and brackets, or -1. */
    private static int topLevelPlus(String expression) {
        int depth = 0;
        boolean inString = false;
        for (int i = 0; i < expression.length(); i++) {
            char c = expression.charAt(i);
            if (inString) { if (c == '\\') i++; else if (c == '"') inString = false; continue; }
            if (c == '"') inString = true;
            else if (c == '(' || c == '[' || c == '{') depth++;
            else if (c == ')' || c == ']' || c == '}') depth--;
            else if (c == '+' && depth == 0) return i;
        }
        return -1;
    }

    /** The call's arguments from just after its "(" to the matching ")", split at top-level commas; null if unbalanced. */
    private static List<String> arguments(String text, int start) {
        List<String> args = new ArrayList<String>();
        int depth = 0, from = start;
        boolean inString = false, inChar = false;
        for (int i = start; i < text.length(); i++) {
            char c = text.charAt(i);
            if (inString) { if (c == '\\') i++; else if (c == '"') inString = false; continue; }
            if (inChar) { if (c == '\\') i++; else if (c == '\'') inChar = false; continue; }
            if (c == '"') inString = true;
            else if (c == '\'') inChar = true;
            else if (c == '(' || c == '[' || c == '{' || c == '<') depth++;
            else if (c == ']' || c == '}' || c == '>') depth = Math.max(0, depth - 1);
            else if (c == ')') {
                if (depth == 0) { args.add(text.substring(from, i).trim()); return args; }
                depth--;
            } else if (c == ',' && depth == 0) { args.add(text.substring(from, i).trim()); from = i + 1; }
        }
        return null;
    }

    // ---------------------------------------------------------------- lookups: rule, profile, rename, text size

    private static final String[][] NAMES = {
        {"app_settings", "theme"}, {"app_settings", "units"}, {"app_settings", "units_extra"}, {"app_settings", "unknown_key"},
        {"app_settings", "charge_time_reading_"}, {"app_settings", "charge_time_reading_p-1"},
        {"app_settings", "charge_time_reading_0d1f2e3c-4b5a-4968-8778-a1b2c3d4e5f6"},
        {"app_settings", "dashboard_v1_p1"}, {"app_settings", "dashboard_slot_v1_p1_0"}, {"app_settings", "dashboard_slot_v1_p1_9"},
        {"app_settings", "dashboard_slot_v1_p_1_3"}, {"app_settings", "dashboard_slot_v1_p1_x"}, {"app_settings", "dashboard_slot_v1_p1_10"},
        {"app_settings", "dashboard_slot_v1__3"}, {"app_settings", "dashboard_slot_v1_p1"},
        {"app_settings", "estimate_tip_hidden_learned"}, {"app_settings", "stats_group_power"}, {"app_settings", "stats_chart_group_power"},
        {"app_settings", "connect_report_p2"}, {"app_settings", "report_invite_ut5"}, {"app_settings", "keep_on_restorep3"},
        {"app_settings", "made_owner_keyp4"}, {"app_settings", "odometer_recordp4"}, {"app_settings", "odometer_keptSN"},
        {"app_settings", "key_backupp5"}, {"app_settings", "charge_alerts_p6"}, {"app_settings", "charge_alert_state_p6"},
        {"app_settings", "maintenance_v1_p7"}, {"app_settings", "maintenance_seen_p7"}, {"app_settings", "home_quick_v1_p8"},
        {"app_settings", "home_reading_1_v1_p8"}, {"app_settings", "home_reading_2_v1_p8"}, {"app_settings", "riding_layout_v1_p9"},
        {"app_settings", "riding_power_scale_v1_p9"}, {"app_settings", "range_source_p9"}, {"app_settings", "dashboard_restore_undo_v1_p9"},
        {"app_settings", "text_scale"}, {"app_settings", "map_storage_limit_mb"}, {"app_settings", "riding_brightness_band_0"},
        {"profiles", "items"}, {"profiles", "active"}, {"profiles", "theme"}, {"scooter", "mac"}, {"scooter", "role"},
        {"control_evidence", "p1"}, {"control_evidence", ""}, {"onboarding", "onboarding_done"}, {"onboarding", "tick_scan"},
        {"onboarding", "tick_"}, {"onboarding", "step"}, {"pending_documents", "x"},
    };

    private static void lookups(ParityExport.Json out) {
        List<BackupRegistry.Rule> rules = BackupRegistry.rules();
        for (String[] name : NAMES) {
            BackupRegistry.Rule rule = BackupRegistry.rule(name[0], name[1]);
            out.open('{').key("kind").str("rule").key("namespace").str(name[0]).key("name").str(name[1]);
            out.key("expect").open('{').key("rule").num(rule == null ? -1 : rules.indexOf(rule));
            String profile = rule == null ? null : rule.profile(name[1]);
            out.key("profile");
            if (profile == null) out.nul(); else out.str(profile);
            out.key("renamed");
            if (profile == null) out.nul(); else out.str(rule.rename(name[1], "q-42"));
            out.close('}').close('}');
        }
        float[] scales = {0f, 0.49f, 0.5f, 1f, 1.3f, 3f, 3.01f, Float.NaN, Float.POSITIVE_INFINITY, -1f};
        for (float scale : scales) {
            Map<String, Map<String, Object>> all = new TreeMap<String, Map<String, Object>>();
            Map<String, Object> app = new TreeMap<String, Object>();
            app.put("text_scale", scale);
            all.put("app_settings", app);
            boolean valid = true;
            try { BackupRegistry.validateTypes(all); } catch (IOException e) { valid = false; }
            out.open('{').key("kind").str("textScale").key("value").str(String.format(java.util.Locale.ROOT, "%08x", Float.floatToRawIntBits(scale)))
                    .key("expect").bool(valid).close('}');
        }
    }
}
