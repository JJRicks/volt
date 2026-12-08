package com.jjricks.volt;

import java.io.IOException;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.stream.Stream;

/**
 * A control's name inside the connection status ("Applying …", "Reading …") and the readback confirmations: every
 * language shows its own control name (Feature.inSentence and label()), never the English id Feature.label, and
 * English reads exactly as before (the name lower-cased mid-sentence).
 */
public final class ApplyingLabelTest {
    private static int checks;

    /** A shipped language as the app shows it: res/values-<dir>/strings_*.xml, English (T's own) where a key has none. */
    private static final class Catalog implements T.Source {
        private final Map<String, String> text = new HashMap<>();
        private final String language;
        Catalog(String dir, String tag) {
            language = tag;
            Pattern string = Pattern.compile("<string name=\"([^\"]+)\"[^>]*>(.*?)</string>", Pattern.DOTALL);
            try (Stream<Path> files = Files.list(Paths.get("res/values-" + dir))) {
                for (Path file : (Iterable<Path>) files.sorted()::iterator) {
                    if (!file.getFileName().toString().startsWith("strings_")) continue;
                    Matcher m = string.matcher(read(file.toString()));
                    while (m.find()) text.put(m.group(1), m.group(2).replace("\\'", "'").replace("\\\"", "\"")
                            .replace("&amp;", "&").replace("&lt;", "<").replace("&gt;", ">"));
                }
            } catch (IOException e) {
                throw new UncheckedIOException(e);
            }
        }
        @Override public String string(int id) { return text.get(T.key(id)); }
        @Override public String plural(int id, long quantity) { return null; }
        @Override public String language() { return language; }
    }

    public static void main(String[] args) throws Exception {
        try {
            T.install(null);
            english();
            // Spanish and Brazilian Portuguese put the name mid-sentence; German and Portuguese open the sentence with it.
            language("es", "es", "Aplicando PIN del patinete…", "Leyendo PIN del patinete…");
            language("de", "de", "Lenker-PIN: wird übernommen…", null);
            language("pt", "pt-PT", "PIN do guiador: a aplicar…", null);
            language("pt-rBR", "pt-BR", "Aplicando PIN do guidão…", null);
            for (String[] l : new String[][] {{"fr", "fr"}, {"it", "it"}, {"nl", "nl"}, {"pl", "pl"}, {"sv", "sv"}, {"tr", "tr"}})
                language(l[0], l[1], null, null);
            wiring();
        } finally {
            T.install(null);
        }
        System.out.println("ApplyingLabelTest: " + checks + " checks passed (English unchanged, ten languages' control names, wiring)");
    }

    private static java.util.List<ScooterCommands.Feature> all() {
        java.util.List<ScooterCommands.Feature> all = new java.util.ArrayList<>(ScooterCommands.catalog());
        all.addAll(ScooterCommands.oemOnly());
        return all;
    }

    /** English: the same text the old label.toLowerCase(Locale.ROOT) gave, for every control. */
    private static void english() {
        int n = 0;
        for (ScooterCommands.Feature f : all()) {
            String lower = f.label.toLowerCase(Locale.ROOT);
            equal(M.bleApplying(lower).toString(), M.bleApplying(f.inSentence()).toString(), "English applying " + f.key);
            equal(M.bleApplying(lower).english(), M.bleApplying(f.inSentence()).english(), "English applying log " + f.key);
            equal(M.bleReading(lower).toString(), M.bleReading(f.inSentence()).toString(), "English reading " + f.key);
            equal(M.bleLabelConfirmed(f.label).toString(), M.bleLabelConfirmed(f.label()).toString(), "English confirmed " + f.key);
            equal(M.bleSettingConfirmed(f.label).toString(), M.bleSettingConfirmed(f.label()).toString(), "English setting confirmed " + f.key);
            n++;
        }
        check(n > 20, "every control checked (" + n + ")");
        equal("Applying handlebar pin…", M.bleApplying(ScooterCommands.find("pin").inSentence()).toString(), "English handlebar PIN");
        equal("Applying cruise control…", M.bleApplying(ScooterCommands.find("cruise_control").inSentence()).toString(), "English cruise control");
    }

    /**
     * Every control whose name this language translates: the status and confirmations hold the translated name as the
     * catalog writes it (no lower-casing: German nouns keep their capital, and a name that opens the sentence keeps its
     * capital) and never the English name, in any case.
     */
    private static void language(String dir, String tag, String pinApplying, String pinReading) {
        Catalog source = new Catalog(dir, tag);
        T.install(source);
        try {
            check(!Fmt.legacy(), tag + " is not English");
            int translated = 0;
            for (ScooterCommands.Feature f : all()) {
                String shown = f.label().toString();
                equal(shown, f.inSentence().toString(), tag + " in-sentence name of " + f.key);
                String[] texts = {M.bleApplying(f.inSentence()).toString(), M.bleReading(f.inSentence()).toString(),
                        M.bleLabelConfirmed(f.label()).toString(), M.bleSettingConfirmed(f.label()).toString()};
                for (String text : texts) check(text.contains(shown), tag + " " + f.key + ": " + text + " holds " + shown);
                if (shown.equalsIgnoreCase(f.label)) continue;
                translated++;
                String english = f.label.toLowerCase(Locale.ROOT);
                for (String text : texts)
                    check(!text.toLowerCase(Locale.ROOT).contains(english), tag + " " + f.key + ": English name in " + text);
            }
            check(translated > 20, tag + " translates most control names (" + translated + ")");
            if (pinApplying != null) equal(pinApplying, M.bleApplying(ScooterCommands.find("pin").inSentence()).toString(), tag + " PIN applying");
            if (pinReading != null) equal(pinReading, M.bleReading(ScooterCommands.find("pin").inSentence()).toString(), tag + " PIN reading");
        } finally {
            T.install(null);
        }
    }

    /** The screens pass the shown name: BleController's status lines, the lab rows' spoken text and the compatibility table. */
    private static void wiring() {
        String ble = read("src/com/jjricks/volt/BleController.java");
        check(ble.contains("M.bleApplying(ScooterCommands.find(key).inSentence())"), "Applying takes the shown name");
        check(ble.contains("M.bleReading(ScooterCommands.find(key).inSentence())"), "Reading takes the shown name");
        check(ble.contains("M.bleSettingConfirmed(feature.label())") && ble.contains("M.bleLabelConfirmed(feature.label())"),
                "the readback confirmations take the shown name");
        for (String file : new String[] {"BleController", "MoreScreen", "CompatibilityPanel", "MainActivity"}) {
            String code = read("src/com/jjricks/volt/" + file + ".java");
            check(!Pattern.compile("\\.label\\.toLowerCase\\(").matcher(code).find(), file + " lower-cases no English control name");
        }
        String more = read("src/com/jjricks/volt/MoreScreen.java");
        check(more.contains("T.moreLabTryRow(row.feature.inSentence())") && more.contains("slider.setContentDescription(f.label());"),
                "the lab rows speak the shown name");
        check(read("src/com/jjricks/volt/CompatibilityPanel.java").contains("ScooterCommands.find(d.feature).label().toString()"),
                "the compatibility table shows the shown name");
    }

    private static String read(String path) {
        try {
            return new String(Files.readAllBytes(Paths.get(path)), StandardCharsets.UTF_8);
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }
    }

    private static void equal(String expected, String actual, String what) {
        check(expected.equals(actual), what + ": expected <" + expected + "> but was <" + actual + ">");
    }

    private static void check(boolean ok, String message) {
        checks++;
        if (!ok) throw new AssertionError(message);
    }
}
