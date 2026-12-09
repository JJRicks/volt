package com.jjricks.volt;

import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;

/**
 * My scooters' NAVEE account number (AccountNumber): the number a key from the NAVEE app carries, none for a made key or
 * a key no account sent, the iPhone's number-to-key rule run backwards, and the number kept out of every text form and
 * every log, report and diagnostics path. Synthetic keys and numbers only. Run from the repository root.
 */
public final class AccountNumberTest {
    private static int checks;

    public static void main(String[] args) throws Exception {
        derivation();
        notAccountKeys();
        roundTrip();
        madeKeys();
        otherRoutes();
        sharedScooters();
        hiddenInText();
        noLogging();
        typedNumbers();
        typedRoundTrip();
        setupNeverKeepsTheNumber();
        lineLayout();
        System.out.println("AccountNumber tests passed: " + checks + " assertions");
    }

    /**
     * The account line (#959 review): the digits never break; Show/Hide and Copy sit beside them only while all of it
     * fits, else they go below. Widths in pixels, synthetic: the case the review found is 344 dp at 1.4x Volt text and
     * a large system font, where the digits plus Hide and Copy are wider than the card.
     */
    private static void lineLayout() throws Exception {
        int gap = 8;
        require(!AccountNumber.buttonsBelow(280, 100, new int[]{60, 60}, gap), "Fits beside at 1x: 100 + 8 + 60 + 8 + 60 = 236 <= 280");
        require(AccountNumber.buttonsBelow(280, 135, new int[]{80, 85}, gap), "344 dp at large text: 135 + 8 + 80 + 8 + 85 = 316 > 280, so below");
        require(!AccountNumber.buttonsBelow(236, 100, new int[]{60, 60}, gap), "Exactly the width fits beside");
        require(AccountNumber.buttonsBelow(235, 100, new int[]{60, 60}, gap), "One pixel short goes below");
        require(!AccountNumber.buttonsBelow(280, 200, new int[]{72}, gap), "Hidden: dots and Show only");
        require(!AccountNumber.buttonsBelow(280, 280, new int[0], gap), "No buttons: never below");
        require(AccountNumber.buttonsBelow(100, 300, new int[]{10}, gap), "Digits wider than the line alone: the buttons go below (the digits still never break)");
        require(AccountNumber.buttonsBelow(Integer.MAX_VALUE - 10, Integer.MAX_VALUE - 10, new int[]{Integer.MAX_VALUE}, gap), "Sums never overflow into fitting");
        // MoreScreen lays the line out by this rule, the digits on one line and out of content capture.
        String more = new String(Files.readAllBytes(Paths.get("src/com/jjricks/volt/MoreScreen.java")), StandardCharsets.UTF_8);
        require(more.contains("below = n > 0 && AccountNumber.buttonsBelow(width, natural, widths, gap);"), "The account line uses the rule");
        require(more.contains("accountValue.setSingleLine(true);"), "The digits are one line");
        require(more.contains("accountValue.setImportantForContentCapture(View.IMPORTANT_FOR_CONTENT_CAPTURE_NO_EXCLUDE_DESCENDANTS)"), "Content capture never gets the number");
        require(more.contains("private final android.view.ViewTreeObserver.OnWindowFocusChangeListener accountFocus = focused -> { if (!focused) hideAccounts(); };")
                && more.contains("accountFocusObserver.addOnWindowFocusChangeListener(accountFocus);") && more.contains("removeOnWindowFocusChangeListener(accountFocus)"),
                "Losing the window's focus hides the number (a gesture swipe to Recents), and the listener goes in close()");
        require(!more.contains("FLAG_SECURE"), "Never screenshot blocking (owner's rule)");
    }

    /** Keys starting 88: the other ten hex digits read as decimal, any case. */
    private static void derivation() {
        require(digits("88003B9ACA00").equals("1000000000"), "the brief's example: 88003B9ACA00 is 1000000000");
        require(digits("88003b9aca00").equals("1000000000"), "lower-case hex reads the same");
        require(digits("880000BC614E").equals("12345678"), "docs/iphone-account-number.md's example, backwards");
        require(digits("880000000001").equals("1"), "the smallest account number");
        require(digits("880005E30A78").equals("98765432"), "an ordinary 8-digit number");
        require(digits("88E8D4A50FFF").equals("999999999999"), "the largest number shown: 12 digits");
    }

    /** No number: not twelve hex digits, a top byte other than 88, 88 and zeros, or 13 digits and more. */
    private static void notAccountKeys() {
        for (String key : new String[]{null, "", "88", "8800000000", "88003B9ACA0", "88003B9ACA000", "88003B9ACA0G", "88:00:3B:9A:CA:00",
                " 88003B9ACA00", "88003B9ACA00 ", "+88003B9ACA0", "880000000000", "88E8D4A51000", "88FFFFFFFFFF",
                "000000000000", "003B9ACA0000", "873B9ACA0000", "893B9ACA0000", "FF003B9ACA00", "08003B9ACA00", "800000000001"})
            require(AccountNumber.of(key) == null, "no account number for " + key);
        // The floor is the iPhone's (ios AccountNumberKey.naveeIDFloor): every 13-digit number is the NAVEE ID, not an account's.
        require(AccountNumber.NAVEE_ID_FLOOR == 1_000_000_000_000L, "the 13-digit floor");
    }

    /**
     * Every number shown, made into a key the way the NAVEE app does (and the iPhone's account number route), gives back
     * the same key; and every number from 1 to 10^12 - 1 shows from its key.
     */
    private static void roundTrip() {
        Random random = new Random(20261208L);
        long[] edges = {1, 2, 255, 256, 65535, 12345678, 99999999, 100000000, 4294967295L, 4294967296L, 999999999999L};
        for (long n : edges) require(digits(naveeKey(n)).equals(Long.toString(n)), "number to key and back: " + n);
        for (int i = 0; i < 20000; i++) {
            long n = 1 + Math.floorMod(random.nextLong(), AccountNumber.NAVEE_ID_FLOOR - 1);
            require(digits(naveeKey(n)).equals(Long.toString(n)), "number to key and back: " + n);
            String key = String.format(Locale.ROOT, "88%010X", random.nextLong() & 0xFF_FFFF_FFFFL);
            AccountNumber.Shown shown = AccountNumber.of(key);
            if (shown != null) require(naveeKey(Long.parseLong(shown.digits())).equals(key), "key to number and back: " + key);
            else { long v = Long.parseLong(key.substring(2), 16); require(v == 0 || v >= AccountNumber.NAVEE_ID_FLOOR, "only zero and 13 digits hide: " + key); }
        }
    }

    /** A key Volt made never shows a number, by its route word or by its record alone (2.0.0 to 2.0.2 saved no route). */
    private static void madeKeys() {
        Random random = new Random(42);
        String[] records = {NewOwnerKey.MADE, NewOwnerKey.OFFERED, "C0:FF:EE:12:34:56"};
        for (int i = 0; i < 500; i++) {
            String key = NewOwnerKey.generate(random);
            require(AccountNumber.of(key, 0, KeyRoute.MADE, null) == null, "a made key (route word) has no account number");
            for (String record : records) {
                require(AccountNumber.of(key, 0, "", record) == null, "a made key (record only) has no account number: " + record);
                require(AccountNumber.of(key, 0, KeyRoute.MADE, record) == null, "a made key (both) has no account number");
                // A route word another route set never hides a made key's record (KeyRoute.reported: the record wins).
                require(AccountNumber.of(key, 0, KeyRoute.TYPED, record) == null, "a record marks a made key whatever the word");
            }
        }
        require(AccountNumber.of("88003B9ACA00", 0, KeyRoute.MADE, null) == null, "an account-shaped made key shows nothing");
    }

    /** Captured, typed, picked from a file, restored, saved before routes or from the iPhone: the number shows. */
    private static void otherRoutes() {
        List<String> words = new ArrayList<>(KeyRoute.ROUTES);
        words.remove(KeyRoute.MADE);
        words.addAll(Arrays.asList("", null, "account_id", "a_newer_route"));
        for (String word : words) {
            AccountNumber.Shown shown = AccountNumber.of("88003B9ACA00", 0, word, null);
            require(shown != null && shown.digits().equals("1000000000"), "a key from the NAVEE app shows its number: " + word);
            require(AccountNumber.of("000000000000", 0, word, null) == null && AccountNumber.of("FF003B9ACA00", 0, word, null) == null,
                    "a key no account sent shows nothing: " + word);
        }
    }

    /**
     * Owner scooters only (#959 review, F05): a shared scooter's key is the sharing owner's account, so a shared rider sees
     * no number, by any route; an owner's typed or captured key shows it; any other role shows nothing.
     */
    private static void sharedScooters() {
        for (String word : new String[]{KeyRoute.TYPED, KeyRoute.SHIZUKU, KeyRoute.CHROME_USB, KeyRoute.HELPER_FILE, "", "account_id"}) {
            require(AccountNumber.of("88003B9ACA00", 0, word, null) != null, "an owner's key from the NAVEE app shows its number: " + word);
            require(AccountNumber.of("88003B9ACA00", 1, word, null) == null, "a shared scooter shows no number: " + word);
        }
        for (int role : new int[]{-1, 2, 7}) require(AccountNumber.of("88003B9ACA00", role, KeyRoute.TYPED, null) == null, "an unknown role shows nothing: " + role);
        require(AccountNumber.of("88003B9ACA00", 1, KeyRoute.MADE, NewOwnerKey.MADE) == null, "shared and made: nothing");
    }

    /** Joined into a string, formatted or printed, the number is "hidden"; only digits() gives it. */
    private static void hiddenInText() {
        AccountNumber.Shown shown = AccountNumber.of("880005E30A78");
        for (String text : new String[]{String.valueOf(shown), "" + shown, Objects.toString(shown), String.format(Locale.ROOT, "%s", shown),
                Arrays.asList(shown).toString(), Collections.singletonMap("n", shown).toString()})
            require(text.contains("hidden") && !text.contains("98765432") && !text.contains("5E30A78") && !text.contains("5e30a78"),
                    "a text form carries the number: " + text);
        require(shown.equals(AccountNumber.of("880005e30a78")) && !shown.equals(AccountNumber.of("880000BC614E")), "equal by number");
    }

    /**
     * The number is never stored, logged or reported: AccountNumber has no log, print, preference or file call; only My
     * scooters asks for it, and only its own account row reads the digits (to show them and to copy them); no report,
     * diagnostics or log class names it.
     */
    private static void noLogging() throws Exception {
        Path src = Paths.get("src/com/jjricks/volt");
        String own = read(src.resolve("AccountNumber.java"));
        for (String banned : new String[]{"Log.", "System.out", "System.err", "printStackTrace", "SharedPreferences", "putString", "java.io",
                "FileOutputStream", "Writer", "CommandLog", "ConnectionEventLog", "Diagnostics", "Report"})
            require(!code(own).contains(banned), "AccountNumber has no " + banned);
        List<String> users = new ArrayList<>();
        try (DirectoryStream<Path> files = Files.newDirectoryStream(src, "*.java")) {
            for (Path file : files) {
                String name = file.getFileName().toString();
                if (name.equals("AccountNumber.java")) continue;
                String text = code(read(file));
                if (text.contains("AccountNumber")) users.add(name);
            }
        }
        Collections.sort(users);
        // 2.0.8: setup's account number route makes a key from a typed number (setupNeverKeepsTheNumber checks it).
        require(users.equals(Arrays.asList("MoreScreen.java", "OnboardingScreen.java")), "only My scooters and setup ask for the account number: " + users);
        String more = read(src.resolve("MoreScreen.java"));
        int start = more.indexOf("private AccountNumber.Shown accountNumber("), end = more.indexOf("private ScooterProfiles.Profile findScooter(");
        require(start > 0 && end > start, "My scooters' account row methods are where this test reads them");
        String row = code(more.substring(start, end));
        for (String banned : new String[]{"Log.", "System.out", "System.err", "printStackTrace", "putString", "edit()", "report", "Report",
                "diagnostic", "Diagnostic", "event(", "toast(number"})
            require(!row.contains(banned), "My scooters' account row has no " + banned);
        int digitsCalls = 0;
        for (String line : code(more).split("\n")) if (line.contains(".digits()")) {
            digitsCalls++;
            require(line.contains("setText(") || line.contains("ClipData.newPlainText("), "the digits go only on screen or to Copy: " + line.trim());
        }
        require(digitsCalls == 2, "the digits are read in two places: shown and copied (" + digitsCalls + ")");
        require(!more.contains("FLAG_SECURE") && !more.contains("setSecure"), "no screenshot blocking (owner's rule)");
    }

    /**
     * Setup's account number route, number to key, the iPhone's rules exactly (ios AccountNumberKeyTests, #773): outer
     * whitespace trimmed, ASCII digits with spaces between them, leading zeros allowed; refused when empty, not a number,
     * zero, too long for six bytes, or 13 digits and more (the NAVEE ID).
     */
    private static void typedNumbers() {
        require(typedKey("12345678").equals("880000BC614E"), "docs/iphone-account-number.md's example");
        require(typedKey("1000000000").equals("88003B9ACA00"), "the docket's example");
        require(typedKey("1").equals("880000000001"), "the smallest number");
        require(typedKey("999999999999").equals("88E8D4A50FFF"), "the largest number before the NAVEE ID's 13 digits");
        require(typedKey("  12345678\n").equals("880000BC614E") && typedKey("\u00A012345678\u2003").equals("880000BC614E")
                && typedKey("\t12 345 678\u3000").equals("880000BC614E") && typedKey("\u008512345678\u202F").equals("880000BC614E"),
                "outer whitespace, the iPhone's set, is trimmed; spaces between digits are read");
        require(typedKey("00012345678").equals("880000BC614E"), "leading zeros: the value counts");
        require(typedKey("1 2 3 4 5 6 7 8").equals("880000BC614E"), "spaces between every digit");
        for (String empty : new String[]{"", " ", "\t\n", "\u00A0\u3000"}) refused(empty, AccountNumber.Refusal.EMPTY);
        refused(null, AccountNumber.Refusal.EMPTY);
        for (String bad : new String[]{"+12345678", "-1", "1234.5678", "1,234", "12345678a", "0x1234", "\u0661\u0662\u0663\u0664\u0665\u0666\u0667\u0668", "\uFF11\uFF12\uFF13\uFF14", "12\u00A034",
                "12\t34", "12_34", "e5", "99999999999999999999x"})
            refused(bad, AccountNumber.Refusal.NOT_A_NUMBER);
        for (String zero : new String[]{"0", "000", " 0 0 "}) refused(zero, AccountNumber.Refusal.ZERO);
        // 10^12 up to 2^48 - 1: the NAVEE ID's 13 digits (and more); 2^48 and beyond: too long for six bytes.
        for (String id : new String[]{"1000000000000", "1234567890123", "281474976710655", "0001000000000000"}) refused(id, AccountNumber.Refusal.NAVEE_ID);
        for (String big : new String[]{"281474976710656", "99999999999999999999999999", "18446744073709551616"}) refused(big, AccountNumber.Refusal.TOO_LONG);
        // As on the iPhone: a character that isn't a digit wins over a number already too long.
        refused("281474976710656x", AccountNumber.Refusal.NOT_A_NUMBER);
        require(AccountNumber.MAX_NUMBER == 0xFFFF_FFFF_FFFFL, "six bytes");
        require(AccountNumber.keyOf(AccountNumber.MAX_NUMBER).equals("FFFFFFFFFFFF") && AccountNumber.keyOf(1L << 40).equals("010000000000"),
                "NAVEE's rule keeps a top byte the number fills");
        for (long bad : new long[]{0, -1, AccountNumber.MAX_NUMBER + 1}) {
            boolean threw = false;
            try { AccountNumber.keyOf(bad); } catch (IllegalArgumentException expected) { threw = true; }
            require(threw, "no key for " + bad);
        }
        // The refusal words are the iPhone's (ios AccountNumberKey.Refusal raw values).
        StringBuilder words = new StringBuilder();
        for (AccountNumber.Refusal r : AccountNumber.Refusal.values()) words.append(r.word).append(' ');
        require(words.toString().equals("empty not_a_number zero too_long navee_id "), "the iPhone's refusal words: " + words);
        // Its text form never carries the key.
        String text = String.valueOf(AccountNumber.key("12345678"));
        require(text.equals("hidden") && !text.contains("BC614E"), "a typed number's key prints as hidden: " + text);
        require(String.valueOf(AccountNumber.key("0")).equals("zero"), "a refusal prints its word");
    }

    /**
     * Number to key to number: every number setup accepts makes a key My scooters shows the same number for, and the key is
     * the one the NAVEE app sends (naveeKey). Every key My scooters shows a number for comes back from that number.
     */
    private static void typedRoundTrip() {
        Random random = new Random(7731208L);
        long[] edges = {1, 9, 10, 255, 256, 12345678, 99999999, 4294967296L, 999999999999L};
        for (long n : edges) roundTrip(n);
        for (int i = 0; i < 20000; i++) roundTrip(1 + Math.floorMod(random.nextLong(), AccountNumber.NAVEE_ID_FLOOR - 1));
        for (int i = 0; i < 2000; i++) {
            String key = String.format(Locale.ROOT, "88%010X", 1 + Math.floorMod(random.nextLong(), AccountNumber.NAVEE_ID_FLOOR - 1));
            require(typedKey(AccountNumber.of(key).digits()).equals(key), "key to number to key: " + key);
        }
    }

    private static void roundTrip(long n) {
        String key = typedKey(Long.toString(n));
        require(key.equals(naveeKey(n)), "the NAVEE app's key for " + n);
        require(digits(key).equals(Long.toString(n)), "number to key and back: " + n);
        require(AccountNumber.of(key, 0, KeyRoute.ACCOUNT_ID, null).digits().equals(Long.toString(n)), "My scooters shows the typed number: " + n);
    }

    /**
     * Setup asks AccountNumber only for a key (AccountNumber.key(...).key()) and its refusal: it never reads digits back,
     * never stores the typed text, and saves the key through the typed key's own save (saveIdentity), then the account_id word.
     */
    private static void setupNeverKeepsTheNumber() throws Exception {
        String setup = code(read(Paths.get("src/com/jjricks/volt/OnboardingScreen.java")));
        require(!setup.contains(".digits()") && !setup.contains("AccountNumber.of("), "setup never turns a key back into a number");
        int start = setup.indexOf("private void enterAccountNumber("), end = setup.indexOf("private boolean refusedSetupKey(");
        require(start > 0 && end > start, "the account number page's methods are where this test reads them");
        String page = setup.substring(start, end);
        for (String banned : new String[]{"Log.", "System.out", "putString", "edit()", "report", "Report", "toast(", "ClipData"})
            require(!page.contains(banned), "the account number page has no " + banned);
        require(page.contains("saveIdentity();") && page.contains("saved.keyRoute = KeyRoute.ACCOUNT_ID;"),
                "the key goes through the typed key's own save, then takes the account_id word");
        require(page.contains("identityField = key;") && page.contains("accountField = field;"), "both fields are cleared with the typed key's when the page goes");
        require(!setup.contains("FLAG_SECURE") && !setup.contains("setSecure"), "no screenshot blocking (owner's rule)");
    }

    private static String typedKey(String text) {
        AccountNumber.Typed typed = AccountNumber.key(text);
        require(typed.key() != null && typed.refusal == null, "a key for " + text.replace("\n", "\\n"));
        return typed.key();
    }

    private static void refused(String text, AccountNumber.Refusal why) {
        AccountNumber.Typed typed = AccountNumber.key(text);
        require(typed.key() == null && typed.refusal == why, "refused as " + why + ": " + text + " (" + typed + ")");
    }

    /** The key the NAVEE app sends for an account number: six big-endian bytes, 0x88 on top when the number leaves it zero. */
    private static String naveeKey(long number) {
        byte[] bytes = new byte[6];
        for (int i = 0; i < 6; i++) bytes[i] = (byte) (number >>> (8 * (5 - i)));
        if (bytes[0] == 0) bytes[0] = (byte) 0x88;
        StringBuilder hex = new StringBuilder();
        for (byte b : bytes) hex.append(String.format(Locale.ROOT, "%02X", b & 0xFF));
        return hex.toString();
    }

    private static String digits(String key) {
        AccountNumber.Shown shown = AccountNumber.of(key);
        require(shown != null, "an account number for " + key);
        return shown.digits();
    }
    private static String read(Path file) throws Exception { return new String(Files.readAllBytes(file), StandardCharsets.UTF_8); }
    /** Source without its comments, so a note that names a word isn't taken for a call. */
    private static String code(String source) {
        return source.replaceAll("(?s)/\\*.*?\\*/", "").replaceAll("//[^\n]*", "");
    }
    private static void require(boolean ok, String message) { checks++; if (!ok) throw new AssertionError(message); }
}
