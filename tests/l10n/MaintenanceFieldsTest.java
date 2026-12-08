package com.jjricks.volt;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Paths;
import java.util.Locale;

/**
 * The Maintenance add and edit sheets' number fields (2.0.8; the iPhone port's #715 review). A prefilled distance is
 * written in the same locale Save parses it in, so "310.7" in a comma region is never saved as 3107 (500 km in miles,
 * every manual interval), and a distance left as filled keeps the reminder's own value instead of its one-decimal
 * rounding. Cases: English with a German region, German, and US English, each in km and miles; an edit with no
 * change and one with a change. Also checks Now resets the date button with the date it counts from.
 */
public final class MaintenanceFieldsTest {
    private static int checks;
    private static void check(boolean ok, String message) { checks++; if (!ok) throw new AssertionError(message); }

    private static final T.Source GERMAN = new T.Source() {
        public String string(int id) { return EnglishText.INSTANCE.string(id); }
        public String plural(int id, long quantity) { return EnglishText.INSTANCE.plural(id, quantity); }
        public String language() { return "de"; }
    };

    public static void main(String[] args) throws Exception {
        Locale original = Locale.getDefault();
        try {
            // en-US language with a de-DE region: Android's default locale is en-DE, which writes 310,7.
            roundTrips("en-DE", null, "310,7", "500");
            // The de-DE language (the app's German): Fmt's display locale, comma too.
            roundTrips("de-DE", GERMAN, "310,7", "500");
            // en-US: a dot.
            roundTrips("en-US", null, "310.7", "500");
            // The app in German on an English-US phone. (Not en-FR: some JDKs have no data for it, and fall back to a dot.)
            roundTrips("en-US", GERMAN, "310,7", "500");
        } finally { Locale.setDefault(original); T.install(null); }
        nowResetsTheDateButton();
        System.out.println("MaintenanceFieldsTest: " + checks + " checks passed (fields filled and parsed in one locale; untouched distances kept)");
    }

    private static void roundTrips(String tag, T.Source text, String miles, String km) {
        Locale.setDefault(Locale.forLanguageTag(tag)); T.install(text);
        String where = tag + (text == null ? " (English)" : " (German)");
        double stored = 500;  // a manual interval of 500 km
        // Miles: the field shows 310.7 mi in the locale's own way and parses back to the same number.
        String filled = MaintenanceView.editNumber(MaintenanceView.fromKm(stored, "mi"));
        check(filled.equals(miles), where + ": 500 km is filled as " + filled + " mi, not " + miles);
        double back = MaintenanceView.parseNumber(filled);
        check(Math.abs(back - 310.7) < 1e-9, where + ": the filled " + filled + " parses as " + back + " (3107 is the bug)");
        // Untouched: the reminder's own 500 km, not 310.7 mi (500.02 km).
        check(MaintenanceView.distanceKm(filled, filled, stored, "mi") == stored, where + ": an untouched mile distance was rounded");
        // Changed: what was typed, in miles.
        String typed = MaintenanceView.editNumber(200.5);
        double changed = MaintenanceView.distanceKm(typed, filled, stored, "mi");
        check(Math.abs(changed - 200.5 * MaintenanceView.KM_PER_MILE) < 1e-9, where + ": a changed mile distance saved " + changed);
        // A retyped value equal to the filled text is the same distance: kept.
        check(MaintenanceView.distanceKm(new String(filled.toCharArray()), filled, stored, "mi") == stored, where + ": the same text retyped lost the stored distance");
        // Km: whole numbers have no separator at all; a decimal one round-trips.
        String kmFilled = MaintenanceView.editNumber(MaintenanceView.fromKm(stored, "km"));
        check(kmFilled.equals(km) && MaintenanceView.parseNumber(kmFilled) == 500, where + ": 500 km is filled as " + kmFilled);
        double odd = 482.80032;  // 300 mi stored, shown in km
        String oddFilled = MaintenanceView.editNumber(odd);
        check(Math.abs(MaintenanceView.parseNumber(oddFilled) - 482.8) < 1e-9, where + ": " + oddFilled + " does not parse back as 482.8");
        check(MaintenanceView.distanceKm(oddFilled, oddFilled, odd, "km") == odd, where + ": an untouched km distance was rounded");
        check(MaintenanceView.distanceKm("250", oddFilled, odd, "km") == 250, where + ": a changed km distance");
        // #967 F04: a shortcut tap clears what the field was filled with, so 100 mi is saved exactly even when the
        // prefill (160.9 km shown as 100 mi) reads the same.
        double near = 160.9;
        String nearFilled = MaintenanceView.editNumber(MaintenanceView.fromKm(near, "mi"));
        check(nearFilled.equals("100"), where + ": 160.9 km is filled as " + nearFilled + " mi");
        check(MaintenanceView.distanceKm("100", nearFilled, near, "mi") == near, where + ": left alone it keeps 160.9 km");
        check(MaintenanceView.distanceKm("100", null, near, "mi") == 100 * MaintenanceView.KM_PER_MILE, where + ": after a shortcut, 100 mi exactly");
        // A field that started empty (a new reminder) has nothing to keep.
        check(MaintenanceView.distanceKm("", null, null, "km") != MaintenanceView.distanceKm("", null, null, "km"), where + ": empty is not a number");
        check(MaintenanceView.distanceKm("12", null, null, "mi") == 12 * MaintenanceView.KM_PER_MILE, where + ": a typed number in a new reminder");
        check(Double.isNaN(MaintenanceView.distanceKm("abc", filled, stored, "mi")), where + ": text is not a number");
    }

    /** MaintenanceScreen's Now chip resets the date it counts from and the date button's words (Earlier again shows it). */
    private static void nowResetsTheDateButton() throws Exception {
        String code = new String(Files.readAllBytes(Paths.get("src/com/jjricks/volt/MaintenanceScreen.java")), StandardCharsets.UTF_8);
        int at = code.indexOf("now.setOnClickListener(v -> {");
        check(at >= 0, "the add sheet's Now chip is where the test expects it");
        String body = code.substring(at, code.indexOf("});", at));
        int reset = body.indexOf("fromWall[0] = System.currentTimeMillis();");
        check(reset >= 0 && body.indexOf("dateButton.setText(date(fromWall[0]));", reset) > reset
                && body.contains("dateButton.setContentDescription(date(fromWall[0]));"), "Now resets the date and its button together");
        int fill = code.indexOf("final String[] filledDistance =");
        check(fill >= 0 && code.indexOf("MaintenanceView.distanceKm(distance.getText().toString(), filledDistance[0], filledKm, units)") > fill,
                "Save reads the distance through distanceKm with what the field was filled with");
        check(code.contains("DigitsKeyListener.getInstance(MaintenanceView.fieldLocale()"), "the field takes the keys of the locale it parses in");
        int chips = code.indexOf("for (int value : MaintenanceView.DISTANCE_CHIPS) {");
        check(chips >= 0 && code.substring(chips, code.indexOf("distanceBox.addView(distanceChips);", chips)).contains("filledDistance[0] = null; distance.setText(Fmt.integer(value));"),
                "a distance shortcut counts as a change (#967 F04)");
    }
}
