package com.jjricks.volt;

import java.util.Locale;

/**
 * The iPhone parity kit's golden cases for Settings' app-wide choices (ios/Parity/settings-v1.json; ios/README.md,
 * "Parity kit"): Appearance's row value and MainActivity.darkTheme, the text-size sheet's steps, percent labels and
 * starting step, and Ui's clamp, the time-format rule (DisplayTime.is24Hour), Fmt.displayLocale, the language table,
 * LanguagePicker's choices and In progress lists, LanguageSheet.value, and ConnectionFeedbackState's edges.
 *
 * MoreScreen, MainActivity, Ui, DisplayTime and LanguageSheet need Android, so their rules are built here from the
 * same pure calls and catalog text they use, in their order (as ParityExportUnits does for the screens). The language
 * table, LanguagePicker, Fmt.displayLocale and ConnectionFeedbackState are Volt's own classes, run as they are.
 */
final class ParityExportSettings {
    private ParityExportSettings() {}

    private static final String[] THEMES = {"dark", "system", "light"};
    private static final String[] STORED_THEMES = {null, "dark", "system", "light", "Dark", "amoled", ""};
    private static final float[] STORED_SCALES = {1f, 0.8f, 0.85f, 1.4f, 1.05f, 0.83f, 0.825f, 0.5f, 0.7f, 0.75f, 1.8f, 2f, 3f,
            1.375f, 1.374f, 0.9f, 1.1f, 1.2f, 1.25f, 1.3f, 1.35f};
    private static final String[] TIME_CHOICES = {null, "system", "12h", "24h", "24", "", "12H"};

    static String build() {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportSettings.java")
                .key("covers").str("MoreScreen.preferences (Appearance, Text size rows), MainActivity.darkTheme, MoreScreen.textSize, "
                        + "Ui's text-scale clamp, MoreScreen.units' time format and DisplayTime.is24Hour, Fmt.displayLocale, "
                        + "AppLanguages, LanguagePicker, LanguageSheet.value, ConnectionFeedbackState");
        // Appearance: the row's value (MoreScreen.themeIndex, Dark for an unknown value) and the theme drawn.
        String[] names = {T.morePrefsDark(), T.morePrefsFollowSystem(), T.morePrefsLight()};
        out.key("appearance").open('[');
        for (String stored : STORED_THEMES)
            for (boolean systemDark : new boolean[] {false, true}) {
                String theme = stored == null ? "dark" : stored;
                boolean dark = theme.equals("dark") || (theme.equals("system") && systemDark);
                out.open('{').key("stored"); if (stored == null) out.nul(); else out.str(stored);
                out.key("systemDark").bool(systemDark).key("value").str(names[themeIndex(theme)]).key("dark").bool(dark).close('}');
            }
        out.close(']');
        // Text size: every step's scale (float bits) and label; the step a stored scale opens on; the row's value; Ui's clamp.
        out.key("textSteps").open('[');
        for (int p = 0; p <= 12; p++) {
            float scale = 0.8f + p * 0.05f;
            out.open('{').key("progress").num(p).key("scaleBits").num(Float.floatToRawIntBits(scale))
                    .key("label").str(T.fmtPercent(Fmt.integer(Math.round(scale * 100)))).close('}');
        }
        out.close(']');
        out.key("textStored").open('[');
        for (float stored : STORED_SCALES) {
            int initial = Math.round((stored - 0.8f) / 0.05f);
            float applied = Math.max(0.75f, Math.min(1.8f, stored));
            out.open('{').key("storedBits").num(Float.floatToRawIntBits(stored)).key("progress").num(Math.max(0, Math.min(12, initial)))
                    .key("value").str(T.fmtPercent(Fmt.integer(Math.round(stored * 100))))
                    .key("appliedBits").num(Float.floatToRawIntBits(applied)).close('}');
        }
        out.close(']');
        // Time format: the choices (MoreScreen.units) and DisplayTime.is24Hour for each stored value and phone setting.
        out.key("timeChoices").open('[');
        String[] timeNames = {T.morePrefsFollowSystem(), T.moreUnits12Hour(), T.moreUnits24Hour()};
        String[] timeValues = {"system", "12h", "24h"};
        for (int i = 0; i < 3; i++) out.open('{').key("value").str(timeValues[i]).key("label").str(timeNames[i]).close('}');
        out.close(']');
        out.key("is24Hour").open('[');
        for (String stored : TIME_CHOICES)
            for (boolean phone : new boolean[] {false, true}) {
                String choice = stored == null ? "system" : stored;
                boolean is24 = choice.equals("24h") || (!choice.equals("12h") && phone);
                out.open('{').key("stored"); if (stored == null) out.nul(); else out.str(stored);
                out.key("phone24").bool(phone).key("is24").bool(is24).close('}');
            }
        out.close(']');
        // The Units row's value (MoreScreen.unitsSummary): distance, temperature and the clock the time format gives.
        out.key("unitsSummary").open('[');
        for (String units : new String[] {"mi", "km", "dual", "x"})
            for (String temperature : new String[] {"c", "f", "x"})
                for (boolean hours24 : new boolean[] {false, true})
                    out.open('{').key("units").str(units).key("temperature").str(temperature).key("hours24").bool(hours24)
                            .key("value").str(("km".equals(units) ? "km" : "dual".equals(units) ? "mi + km" : "mi") + " · "
                                    + ("f".equals(temperature) ? "°F" : "°C") + " · " + (hours24 ? "24h" : "12h")).close('}');
        out.close(']');
        // Fmt.displayLocale: a shown language and the phone's locale.
        out.key("displayLocale").open('[');
        String[][] locales = {{"en", "en-US"}, {"en", "en-GB"}, {"en", "de-DE"}, {"de", "de-AT"}, {"de", "en-US"}, {"pt-BR", "pt-PT"},
                {"pt-PT", "pt-PT"}, {"fr", "fr-CA"}, {"en", "en"}, {"sv", "sv-SE"}};
        for (String[] pair : locales)
            out.open('{').key("language").str(pair[0]).key("current").str(pair[1])
                    .key("tag").str(Fmt.displayLocale(pair[0], Locale.forLanguageTag(pair[1])).toLanguageTag()).close('}');
        out.close(']');
        // The language table and the picker's lists, for Android's statuses and for the iPhone's (a finished set; the rest draft).
        out.key("languages").open('[');
        for (int i = 0; i < AppLanguages.size(); i++)
            out.open('{').key("tag").str(AppLanguages.tag(i)).key("endonym").str(AppLanguages.endonym(i))
                    .key("status").str(AppLanguages.STATUSES[i]).close('}');
        out.close(']');
        out.key("pickers").open('[');
        picker(out, "android", AppLanguages.STATUSES);
        String[][] finishedSets = {{"en"}, {"en", "de"}, {"en", "es", "pt-BR"}, AllTags.ALL};
        for (String[] finished : finishedSets) picker(out, String.join(",", finished), iosStatuses(finished));
        out.close(']');
        out.key("languageValues").open('[');
        String[] choices = {"", "en", "de", "es", "tr", "xx", "en-XA"};
        for (String[] finished : new String[][] {{"en"}, {"en", "de"}, AllTags.ALL})
            for (String choice : choices)
                for (String system : new String[] {"English", "Deutsch"}) {
                    String[] statuses = iosStatuses(finished);
                    out.open('{').key("finished").str(String.join(",", finished)).key("choice").str(choice).key("system").str(system)
                            .key("value").str(languageValue(choice, system, statuses)).close('}');
                }
        out.close(']');
        out.key("inProgressDescription").str(T.moreLanguageInProgressDescription("%1$s"));
        // ConnectionFeedbackState: scripted edges with the clock, the focus and the source (s1, s2, none).
        out.key("feedback").open('[');
        feedback(out, "connect then lose, focused",
                "o s1 0 1 0", "o s1 1 1 100", "o s1 0 1 2000", "o s1 1 1 4000", "o s1 1 1 8000", "o s1 0 1 9000", "o s1 1 1 14000");
        feedback(out, "flapping link stays quiet until a five-second gap",
                "b s1 1 1 0", "o s1 0 1 1000", "o s1 1 1 2000", "o s1 0 1 3000", "o s1 1 1 7999", "o s1 0 1 13000", "o s1 1 1 18000");
        feedback(out, "hidden changes never replay",
                "b s1 0 1 0", "o s1 1 0 1000", "o s1 1 1 2000", "o s1 0 0 3000", "o s1 0 1 4000", "o s1 1 1 9000");
        feedback(out, "a new source is a baseline",
                "b s1 1 1 0", "o s2 0 1 100", "o s2 1 1 200", "o s1 0 1 300", "o s1 1 1 400", "o n 1 1 500", "o s1 1 1 600");
        feedback(out, "focus regained keeps the quiet period",
                "b s1 1 1 0", "o s1 0 1 1000", "b s1 0 1 1500", "o s1 1 1 3000", "o s1 0 1 4000", "b s1 1 1 8000", "o s1 0 1 8500",
                "b s1 0 1 8600", "o s1 1 1 14000");
        feedback(out, "the clock going back counts as quiet",
                "b s1 1 1 10000", "o s1 0 1 10000", "o s1 1 1 5000", "o s1 0 1 20000", "o s1 1 1 26000");
        feedback(out, "a source starting disconnected",
                "o s1 0 1 0", "o s1 1 1 50", "o s1 0 1 100", "o s1 1 1 5100");
        out.close(']');
        out.close('}');
        return out.toString();
    }

    /** Every tag in the table, for the "all finished" sets. */
    private static final class AllTags {
        static final String[] ALL = all();
        private static String[] all() {
            String[] out = new String[AppLanguages.size()];
            for (int i = 0; i < out.length; i++) out[i] = AppLanguages.tag(i);
            return out;
        }
    }

    private static int themeIndex(String theme) {
        for (int i = 0; i < THEMES.length; i++) if (THEMES[i].equals(theme)) return i;
        return 0;
    }

    /** The iPhone's statuses: Android's for a finished language, draft (In progress) for the others. */
    private static String[] iosStatuses(String[] finished) {
        String[] out = new String[AppLanguages.size()];
        for (int i = 0; i < out.length; i++) {
            boolean done = false;
            for (String tag : finished) done |= tag.equals(AppLanguages.tag(i));
            out[i] = done ? AppLanguages.STATUSES[i] : "draft";
        }
        return out;
    }

    private static void picker(ParityExport.Json out, String name, String[] statuses) {
        out.open('{').key("name").str(name).key("statuses").open('[');
        for (String s : statuses) out.str(s);
        out.close(']').key("choices").open('[');
        for (int i : LanguagePicker.choices(statuses)) out.num(i);
        out.close(']').key("inProgress").open('[');
        for (int i : LanguagePicker.inProgress(statuses)) out.num(i);
        out.close(']').key("offered").bool(offered(statuses)).close('}');
    }

    /**
     * LanguageSheet.offered without the pseudo APK, for these statuses: the Language row shows once a language other
     * than English ships (LanguagePicker.shipped: beta or stable). Android's own method reads AppLanguages.STATUSES and the
     * installed APK, so the loop is repeated here over the statuses given (the iPhone's are its finished set).
     */
    private static boolean offered(String[] statuses) {
        for (int i = 0; i < statuses.length; i++)
            if (LanguagePicker.shipped(statuses[i]) && !AppLanguages.ENGLISH.equals(AppLanguages.tag(i))) return true;
        return false;
    }

    /**
     * LanguageSheet.value with the iPhone's statuses: a stored language the iPhone hasn't finished shows English, so the
     * row names the language shown (the iPhone's one change to Android's rule, which names the stored one).
     */
    private static String languageValue(String choice, String systemName, String[] statuses) {
        if (choice.isEmpty()) return T.moreLanguageSystem(systemName);
        int i = -1;
        for (int k = 0; k < AppLanguages.size(); k++) if (AppLanguages.tag(k).equals(choice)) i = k;
        if (i < 0) return choice;
        int shown = LanguagePicker.shipped(statuses[i]) ? i : 0;
        return "beta".equals(statuses[shown]) ? T.moreLanguageValueBeta(AppLanguages.endonym(shown)) : AppLanguages.endonym(shown);
    }

    /** Steps "b|o source connected focused time": baseline or observe; source s1, s2 or n (none). */
    private static void feedback(ParityExport.Json out, String name, String... steps) {
        final long[] clock = {0};
        ConnectionFeedbackState state = new ConnectionFeedbackState(() -> clock[0]);
        Object s1 = new Object(), s2 = new Object();
        out.open('{').key("name").str(name).key("steps").open('[');
        for (String step : steps) {
            String[] p = step.split(" ");
            Object source = p[1].equals("s1") ? s1 : p[1].equals("s2") ? s2 : null;
            boolean connected = p[2].equals("1"), focused = p[3].equals("1");
            clock[0] = Long.parseLong(p[4]);
            String event = "none";
            if (p[0].equals("b")) state.baseline(source, connected);
            else event = state.observe(source, connected, focused).name().toLowerCase(Locale.ROOT);
            out.open('{').key("op").str(p[0]).key("source").str(p[1]).key("connected").bool(connected).key("focused").bool(focused)
                    .key("time").num(clock[0]).key("event").str(event).close('}');
        }
        out.close(']').close('}');
    }
}
