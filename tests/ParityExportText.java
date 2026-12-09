package com.jjricks.volt;

import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.TreeMap;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import javax.xml.parsers.DocumentBuilderFactory;
import org.w3c.dom.Element;
import org.w3c.dom.Node;
import org.w3c.dom.NodeList;

/**
 * The iPhone parity kit's golden cases for the text catalog (ios/Parity/text-v1.json; ios/README.md, "Text"): the
 * same key and arguments give the same text from Java's T and from the iPhone's TextCatalog, in every language.
 *
 * Java side: Volt's generated T (render, renderPlural, its formatted flags and its English fallback) with a T.Source per
 * language that serves what Android serves: the language folder's text (values-pt-rBR, then values-pt, for pt-BR), the
 * plural item that folder's CLDR rules choose ("other" when the folder lacks it), and null for a key the folder lacks,
 * so T falls back to EnglishText as Android falls back to res/values. The folders are read here with Java's own XML
 * parser and Android's escapes, independently of tools/l10n/gen_ios_catalog.py, which writes the iPhone's catalog.
 *
 * Cases: every key T formats and every plural, in every language, with distinct arguments (strings "«1»", "«2»" ...,
 * numbers 101, 102 ...; a plural's first number is its quantity), so a translation's own argument order shows; plurals
 * at quantities that reach every category of the eleven languages. Plain keys (shown as written) are covered by one
 * SHA-256 per key ("plainKeys", in key order) over "lang TAB text LF" for each language in order. iPhone-only keys (ios/Text/strings_ios.xml)
 * render the same way, String.format when the English holds a %: the language's text from ios/Text/<folder>/strings_ios.xml
 * (the same folders and fallback as res/, pt-BR's values-pt-rBR then values-pt, and that folder's plural rules), else English.
 */
final class ParityExportText {
    private ParityExportText() {}

    static final long[] QUANTITIES = {0, 1, 2, 3, 5, 12, 22, 25, 101, 1000000};
    private static final Pattern ARG = Pattern.compile("%(\\d+)\\$([sdf])");

    /** One language: its tag and the res folders Android serves its text from, best first. */
    static final class Language {
        final String tag;
        final List<Map<String, Entry>> folders = new ArrayList<Map<String, Entry>>();
        /** The same folders under ios/Text/: the iPhone-only keys' translations. */
        final List<Map<String, Entry>> iosFolders = new ArrayList<Map<String, Entry>>();
        final List<String> rules = new ArrayList<String>();
        Language(String tag) { this.tag = tag; }
    }

    /** A string (one "other" item) or a plural, as Android stores it. */
    static final class Entry {
        final boolean plural, translatable, formatted;
        final Map<String, String> items = new LinkedHashMap<String, String>();
        Entry(boolean plural, boolean translatable, boolean formatted) {
            this.plural = plural; this.translatable = translatable; this.formatted = formatted;
        }
    }

    static String build(Path repo) throws Exception {
        Map<String, Map<String, String>> table = languageTable(repo.resolve("l10n/lang"));
        List<Language> languages = new ArrayList<Language>();
        for (Map.Entry<String, Map<String, String>> row : table.entrySet()) {
            Language lang = new Language(row.getKey());
            String folder = row.getValue().get("folder");
            if (!folder.equals("values")) {
                lang.folders.add(readFolder(repo.resolve("res").resolve(folder)));
                lang.iosFolders.add(readIosFolder(repo.resolve("ios/Text").resolve(folder)));
                lang.rules.add(lang.tag);
                // Android serves a key values-pt-rBR lacks from values-pt (pt-PT's folder), with that folder's rules.
                if (folder.contains("-r")) {
                    String base = folder.substring(0, folder.indexOf("-r"));
                    for (Map.Entry<String, Map<String, String>> other : table.entrySet())
                        if (other.getValue().get("folder").equals(base)) {
                            lang.folders.add(readFolder(repo.resolve("res").resolve(base)));
                            lang.iosFolders.add(readIosFolder(repo.resolve("ios/Text").resolve(base)));
                            lang.rules.add(other.getKey());
                        }
                }
            }
            languages.add(lang);
        }
        Map<String, Entry> ios = readFile(repo.resolve("ios/Text/strings_ios.xml"), new TreeMap<String, Entry>());

        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportText.java")
                .key("covers").str("T.render and T.renderPlural in every language (Android's folders, plural rules and English "
                        + "fallback) against the iPhone's TextCatalog and ios/VoltKit/Sources/VoltKit/Text/Volt.xcstrings.json");
        out.key("quantities").open('[');
        for (long q : QUANTITIES) out.num(q);
        out.close(']');
        // Every key's arguments, in order: s for text, d for a number (T's typed parameters).
        Map<String, String> signatures = new TreeMap<String, String>();
        for (int id = 0; id < T.size(); id++) signatures.put(T.key(id), signature(englishItems(id)));
        for (Map.Entry<String, Entry> e : ios.entrySet()) signatures.put(e.getKey(), signature(e.getValue().items.values()));
        out.key("languages").open('[');
        for (Language lang : languages) out.str(lang.tag);
        out.close(']');
        List<Object[]> cases = new ArrayList<Object[]>();
        // Every plain key's text in each language, in "languages" order (written below as one hash per key).
        TreeMap<String, List<String>> plainTexts = new TreeMap<String, List<String>>();
        T.Source saved = T.source();
        try {
            for (Language lang : languages) {
                T.install(lang.tag.equals("en") ? null : source(lang));
                TreeMap<String, String> plain = new TreeMap<String, String>();
                for (int id = 0; id < T.size(); id++) {
                    String key = T.key(id), sig = signatures.get(key);
                    if (T.isPlural(id)) {
                        for (long q : QUANTITIES) cases.add(new Object[] {lang.tag, key, q, sig, T.renderPlural(id, q, args(sig, q))});
                    } else if (T.isFormatted(id)) {
                        cases.add(new Object[] {lang.tag, key, null, sig, T.render(id, args(sig, null))});
                    } else {
                        plain.put(key, T.render(id));
                    }
                }
                // iPhone-only keys: the language's ios/Text folders, else English (as T falls back).
                for (Map.Entry<String, Entry> e : ios.entrySet()) {
                    String key = e.getKey(), sig = signatures.get(key);
                    Entry entry = e.getValue();
                    // As T decides (gen_catalog.flag): formatted unless formatted="false", and only when the English holds a %.
                    boolean formatted = false;
                    for (String text : entry.items.values()) formatted |= entry.formatted && text.indexOf('%') >= 0;
                    if (entry.plural) {
                        for (long q : QUANTITIES) {
                            String text = iosText(lang, key, entry, q);
                            cases.add(new Object[] {lang.tag, key, q, sig, formatted ? String.format(Locale.ROOT, text, args(sig, q)) : text});
                        }
                    } else if (formatted) {
                        cases.add(new Object[] {lang.tag, key, null, sig, String.format(Locale.ROOT, iosText(lang, key, entry, null), args(sig, null))});
                    } else if (entry.items.get("other").indexOf('%') >= 0) {
                        // A % shown as written (formatted="false"): its own case, so a mistaken format shows by name.
                        cases.add(new Object[] {lang.tag, key, null, sig, iosText(lang, key, entry, null)});
                    } else {
                        plain.put(key, iosText(lang, key, entry, null));
                    }
                }
                for (Map.Entry<String, String> p : plain.entrySet()) {
                    List<String> texts = plainTexts.get(p.getKey());
                    if (texts == null) plainTexts.put(p.getKey(), texts = new ArrayList<String>());
                    if (texts.size() != languages.indexOf(lang)) throw new IllegalStateException("plain in some languages only: " + p.getKey());
                    texts.add(p.getValue());
                }
            }
        } finally {
            T.install(saved);
        }
        // One line per plain key, sorted: the SHA-256 of "<lang>\t<text>\n" for each language in order (Dec 4 2026: one
        // digest per language over every plain key made every two string-adding pull requests conflict here; per key,
        // only pull requests adding neighbouring keys meet, and a mismatch names its key).
        out.key("plainKeys").open('{');
        for (Map.Entry<String, List<String>> e : plainTexts.entrySet()) {
            if (e.getValue().size() != languages.size()) throw new IllegalStateException("plain in some languages only: " + e.getKey());
            StringBuilder lines = new StringBuilder();
            for (int i = 0; i < languages.size(); i++) lines.append(languages.get(i).tag).append('\t').append(e.getValue().get(i)).append('\n');
            out.key(e.getKey()).str(sha256(lines.toString()));
        }
        out.close('}');
        // ScooterReadingLabels in every language: each Telemetry reading's full, short and compact name, and the groups.
        out.key("readingLabels").open('[');
        saved = T.source();
        try {
            Telemetry model = new Telemetry();
            for (Language lang : languages) {
                T.install(lang.tag.equals("en") ? null : source(lang));
                for (Telemetry.Metric metric : model.metrics()) {
                    out.open('{').key("lang").str(lang.tag).key("key").str(metric.key).key("fallback").str(metric.label)
                            .key("full").str(ScooterReadingLabels.full(metric.key, metric.label))
                            .key("label").str(ScooterReadingLabels.label(metric.key, metric.label))
                            .key("expect").str(ScooterReadingLabels.compact(metric.key, metric.label)).close('}');
                }
                for (String group : new String[] {Telemetry.GROUP_BATTERY, Telemetry.GROUP_RIDE, Telemetry.GROUP_SETTINGS,
                        Telemetry.GROUP_DEVICE, Telemetry.GROUP_DIAGNOSTICS, "Firmware"})
                    out.open('{').key("lang").str(lang.tag).key("group").str(group).key("expect").str(ScooterReadingLabels.group(group)).close('}');
            }
        } finally {
            T.install(saved);
        }
        out.close(']');
        out.key("cases").open('[');
        for (Object[] c : cases) {
            out.open('{').key("lang").str((String) c[0]).key("key").str((String) c[1]);
            if (c[2] != null) out.key("quantity").num((Long) c[2]);
            out.key("args").str((String) c[3]).key("expect").str((String) c[4]).close('}');
        }
        out.close(']');
        out.close('}');
        return out.toString();
    }

    /** The arguments a case passes: "«n»" for a text argument, 100 + n for a number; a plural's first number is its quantity. */
    static Object[] args(String signature, Long quantity) {
        Object[] args = new Object[signature.length()];
        boolean first = true;
        for (int i = 0; i < args.length; i++) {
            if (signature.charAt(i) == 's') {
                args[i] = "«" + (i + 1) + "»";
            } else {
                args[i] = quantity != null && first ? quantity.longValue() : 100L + i + 1;
                first = false;
            }
        }
        return args;
    }

    private static List<String> englishItems(int id) {
        List<String> items = new ArrayList<String>();
        if (T.isPlural(id)) {
            items.add(EnglishText.INSTANCE.plural(id, 1));
            items.add(EnglishText.INSTANCE.plural(id, 2));
        } else {
            items.add(EnglishText.INSTANCE.string(id));
        }
        return items;
    }

    /**
     * An iPhone-only key's text in one language before formatting: the first of the language's ios/Text folders that has
     * the key as the same kind (a plural's item by that folder's rules, "other" when the item is missing), else English
     * by English rules. quantity is null for a string.
     */
    static String iosText(Language lang, String key, Entry english, Long quantity) {
        for (int k = 0; k < lang.iosFolders.size(); k++) {
            Entry e = lang.iosFolders.get(k).get(key);
            if (e == null || e.plural != english.plural) continue;
            if (!e.plural) return e.items.get("other");
            String item = e.items.get(category(lang.rules.get(k), quantity));
            return item != null ? item : e.items.get("other");
        }
        if (!english.plural) return english.items.get("other");
        return quantity == 1 && english.items.containsKey("one") ? english.items.get("one") : english.items.get("other");
    }

    /** "s" or "d" per argument number, 1 to the highest used (gen_catalog.py refuses gaps). */
    static String signature(Iterable<String> texts) {
        TreeMap<Integer, Character> found = new TreeMap<Integer, Character>();
        for (String text : texts) {
            Matcher m = ARG.matcher(text);
            while (m.find()) found.put(Integer.parseInt(m.group(1)), m.group(2).charAt(0));
        }
        StringBuilder out = new StringBuilder();
        for (int i = 1; !found.isEmpty() && i <= found.lastKey(); i++) {
            Character c = found.get(i);
            if (c == null || c == 'f') throw new IllegalStateException("no iPhone rule for argument " + i + " in " + texts);
            out.append(c);
        }
        return out.toString();
    }

    /** What Android serves for one language (see the class comment). */
    private static T.Source source(final Language lang) {
        return new T.Source() {
            @Override public String string(int id) {
                for (Map<String, Entry> folder : lang.folders) {
                    Entry e = folder.get(T.key(id));
                    if (e != null && !e.plural) return e.items.get("other");
                }
                return null;
            }
            @Override public String plural(int id, long quantity) {
                for (int k = 0; k < lang.folders.size(); k++) {
                    Entry e = lang.folders.get(k).get(T.key(id));
                    if (e == null || !e.plural) continue;
                    String item = e.items.get(category(lang.rules.get(k), quantity));
                    return item != null ? item : e.items.get("other");
                }
                return null;
            }
            @Override public String language() { return lang.tag; }
        };
    }

    /**
     * CLDR's integer plural rules for Volt's languages, as ICU's PluralRules.select gives them (the same rules as
     * tools/l10n/test_gen_catalog.py's android.icu stub, which test_plural_rule_stub_is_cldr compares with real ICU).
     */
    static String category(String tag, long quantity) {
        long n = Math.abs(quantity), d = n % 10, h = n % 100;
        boolean million = n != 0 && n % 1000000 == 0;
        switch (tag) {
            case "en": case "de": case "sv": case "nl": case "tr": return n == 1 ? "one" : "other";
            case "es": case "it": case "pt-PT": return n == 1 ? "one" : million ? "many" : "other";
            case "fr": case "pt-BR": return n <= 1 ? "one" : million ? "many" : "other";
            case "pl": return n == 1 ? "one" : d >= 2 && d <= 4 && (h < 12 || h > 14) ? "few" : "many";
            default: throw new IllegalArgumentException("no plural rules for " + tag);
        }
    }

    /** l10n/lang/*.tsv: tag to its fields, English first, then by tag. */
    private static Map<String, Map<String, String>> languageTable(Path dir) throws Exception {
        TreeMap<String, Map<String, String>> sorted = new TreeMap<String, Map<String, String>>();
        try (DirectoryStream<Path> files = Files.newDirectoryStream(dir, "*.tsv")) {
            for (Path file : files) {
                Map<String, String> fields = new LinkedHashMap<String, String>();
                for (String line : Files.readAllLines(file, StandardCharsets.UTF_8)) {
                    if (line.startsWith("#") || line.isEmpty()) continue;
                    String[] cells = line.split("\t", 2);
                    if (cells.length == 2) fields.put(cells[0], cells[1]);
                }
                sorted.put(fields.get("tag"), fields);
            }
        }
        Map<String, Map<String, String>> out = new LinkedHashMap<String, Map<String, String>>();
        out.put("en", sorted.remove("en"));
        out.putAll(sorted);
        return out;
    }

    /** ios/Text/<folder>/: empty for a language without iPhone-only translations yet. */
    private static Map<String, Entry> readIosFolder(Path dir) throws Exception {
        return Files.isDirectory(dir) ? readFolder(dir) : new TreeMap<String, Entry>();
    }

    private static Map<String, Entry> readFolder(Path dir) throws Exception {
        Map<String, Entry> out = new TreeMap<String, Entry>();
        List<Path> files = new ArrayList<Path>();
        try (DirectoryStream<Path> list = Files.newDirectoryStream(dir, "strings*.xml")) {
            for (Path file : list) files.add(file);
        }
        Collections.sort(files);
        for (Path file : files) readFile(file, out);
        return out;
    }

    /** The <string> and <plurals> of one resource file, text decoded as aapt stores it. */
    static Map<String, Entry> readFile(Path file, Map<String, Entry> out) throws Exception {
        if (!Files.exists(file)) return out;
        DocumentBuilderFactory factory = DocumentBuilderFactory.newInstance();
        factory.setNamespaceAware(true);
        factory.setExpandEntityReferences(false);
        Element root = factory.newDocumentBuilder().parse(file.toFile()).getDocumentElement();
        NodeList nodes = root.getChildNodes();
        for (int i = 0; i < nodes.getLength(); i++) {
            Node node = nodes.item(i);
            if (node.getNodeType() != Node.ELEMENT_NODE) continue;
            Element e = (Element) node;
            String name = e.getAttribute("name");
            if (name.equals("l10n_tag")) continue;
            boolean translatable = !"false".equals(e.getAttribute("translatable"));
            boolean formatted = !"false".equals(e.getAttribute("formatted"));
            if (e.getLocalName().equals("string")) {
                Entry entry = new Entry(false, translatable, formatted);
                entry.items.put("other", decode(e.getTextContent()));
                out.put(name, entry);
            } else if (e.getLocalName().equals("plurals")) {
                Entry entry = new Entry(true, translatable, formatted);
                NodeList items = e.getElementsByTagName("item");
                for (int k = 0; k < items.getLength(); k++) {
                    Element item = (Element) items.item(k);
                    entry.items.put(item.getAttribute("quantity"), decode(item.getTextContent()));
                }
                out.put(name, entry);
            }
        }
        return out;
    }

    /**
     * Android's resource text as aapt stores it, for the text gen_catalog.py accepts: backslash escapes (\n, \t, \', \",
     * \\, \@, \?, \#, backslash-u and four hex digits) and a "..." around the whole text, which keeps its spaces.
     */
    static String decode(String raw) {
        StringBuilder text = new StringBuilder();
        List<Integer> plainQuotes = new ArrayList<Integer>();
        for (int i = 0; i < raw.length(); i++) {
            char c = raw.charAt(i);
            if (c == '\\' && i + 1 < raw.length()) {
                char e = raw.charAt(++i);
                switch (e) {
                    case 'n': text.append('\n'); break;
                    case 't': text.append('\t'); break;
                    case 'u': text.append((char) Integer.parseInt(raw.substring(i + 1, i + 5), 16)); i += 4; break;
                    default: text.append(e);
                }
            } else {
                if (c == '"') plainQuotes.add(text.length());
                text.append(c);
            }
        }
        int n = text.length();
        if (plainQuotes.size() == 2 && plainQuotes.get(0) == 0 && plainQuotes.get(1) == n - 1 && n >= 2) return text.substring(1, n - 1);
        if (!plainQuotes.isEmpty()) throw new IllegalStateException("unescaped quote in " + raw);
        return text.toString();
    }

    private static String sha256(String text) throws Exception {
        byte[] digest = MessageDigest.getInstance("SHA-256").digest(text.getBytes(StandardCharsets.UTF_8));
        StringBuilder hex = new StringBuilder();
        for (byte b : digest) hex.append(String.format(Locale.ROOT, "%02x", b & 0xff));
        return hex.toString();
    }
}
