package com.jjricks.volt;

/**
 * The NAVEE account number behind a saved scooter's owner key, for My scooters' "NAVEE account number" row (2.0.8, the
 * owner's Dec 4 docket item 2). NAVEE's app sends its account's numeric user ID as the owner key: six big-endian bytes,
 * with the top byte set to 0x88 when the ID leaves it zero, which every ordinary account ID does (NewOwnerKey's class
 * note, docs/validation/new-scooter-setup.md). So a key starting 88 is that account's number in its other ten hex digits.
 * Setup's "Use your NAVEE account number" ({@link #key(String)}, as the iPhone's ios AccountNumberKey) goes the other
 * way, number to key.
 *
 * <p>There is a number only where the key is one an account could have sent, and the number is one an account has:
 * <ul>
 * <li>never for a shared scooter: its key is the sharing owner's account, not this rider's;</li>
 * <li>never for a key Volt made (its route word or its NewOwnerKey record says so, KeyRoute.reported): it has the shape
 * of an account's key, but no account behind it;</li>
 * <li>never for a key whose top byte isn't 88. By NAVEE's rule its number would be the whole six bytes, at least 2^40
 * (13 digits). No account's user ID is that long (they're about 8 digits), and the iPhone refuses any number of 13 digits
 * or more as the NAVEE ID, so such a key isn't an account's key at all, and Volt shows no number for it;</li>
 * <li>never for 88 followed by zeros (no account is 0), nor when the ten digits read 10^12 or more (13 digits again).</li>
 * </ul>
 * So every number shown, typed into the iPhone's account number route, gives back the same key.
 *
 * <p>The number is key material: it is never stored, logged or reported. {@link Shown#toString} prints nothing of it, so
 * a careless log line or string join shows "hidden"; only {@link Shown#digits} gives it, for the row's Show and Copy.
 * Pure Java.
 */
final class AccountNumber {
    /** The smallest 13-digit number, 10^12: no account's user ID is this long (ios AccountNumberKey.naveeIDFloor). */
    static final long NAVEE_ID_FLOOR = 1_000_000_000_000L;

    private AccountNumber() { }

    /** An account number to show on request. Its text forms never carry the number. */
    static final class Shown {
        private final long number;
        private Shown(long number) { this.number = number; }
        /** The number in plain ASCII digits, for the row once the rider taps Show, and for Copy. */
        String digits() { return Long.toString(number); }
        @Override public String toString() { return "hidden"; }
        @Override public boolean equals(Object o) { return o instanceof Shown && ((Shown) o).number == number; }
        @Override public int hashCode() { return Long.hashCode(number); }
    }

    /**
     * A saved scooter's account number: {@code identity} its key, {@code role} its role (0 owner, 1 shared rider),
     * {@code keyRoute} its saved route word, {@code madeRecord} its NewOwnerKey record (null for a key Volt didn't make).
     * Null when there's none to show. Owner scooters only: a shared scooter's key is the sharing owner's account, not
     * the rider's, and the iPhone's account number route would set that number up as an owner key (#959 review, F05).
     */
    static Shown of(String identity, int role, String keyRoute, String madeRecord) {
        if (role != 0) return null;
        if (KeyRoute.MADE.equals(KeyRoute.reported(keyRoute, madeRecord))) return null;
        return of(identity);
    }

    /** The largest number six bytes hold, 2^48 - 1 (ios AccountNumberKey.maxNumber). */
    static final long MAX_NUMBER = 0xFFFF_FFFF_FFFFL;

    /**
     * Why a typed account number makes no key: the iPhone's refusals (ios AccountNumberKey.Refusal, #773), with its words,
     * so both apps refuse the same numbers for the same reason.
     */
    enum Refusal {
        /** Nothing typed (or only spaces). */
        EMPTY("empty"),
        /** Anything other than ASCII digits and spaces between them: a sign, a decimal point, a letter, another script's digits. */
        NOT_A_NUMBER("not_a_number"),
        /** The number is zero (no account has it). */
        ZERO("zero"),
        /** More than six bytes hold (2^48 or more). */
        TOO_LONG("too_long"),
        /**
         * 13 digits or more (10^12 up to 2^48 - 1): no account's user ID is that long. The NAVEE app's Settings show a
         * 13-digit "NAVEE ID", which isn't the account's user ID, and every rider tries it first.
         */
        NAVEE_ID("navee_id");

        final String word;
        Refusal(String word) { this.word = word; }
    }

    /** A typed number's owner key (twelve upper-case hex digits), or why there's none. Its text form never carries the key. */
    static final class Typed {
        private final String key;
        final Refusal refusal;
        private Typed(String key, Refusal refusal) { this.key = key; this.refusal = refusal; }
        /** The owner key, or null when the number was refused. */
        String key() { return key; }
        @Override public String toString() { return refusal == null ? "hidden" : refusal.word; }
    }

    /**
     * Setup's account number route (2.0.8, the iPhone's #773 rules exactly): the typed text's owner key. Outer whitespace
     * is trimmed (Java's trim() set, the non-breaking and other Unicode spaces a paste can bring); inside, only ASCII digits
     * and spaces between digit groups are read. Leading zeros are allowed (the value counts, not the digits). Every key it
     * makes is one {@link #of(String)} shows the same number for.
     */
    static Typed key(String text) {
        if (text == null) return new Typed(null, Refusal.EMPTY);
        int[] points = text.codePoints().toArray();
        int start = 0, end = points.length;
        while (start < end && outerSpace(points[start])) start++;
        while (end > start && outerSpace(points[end - 1])) end--;
        if (start == end) return new Typed(null, Refusal.EMPTY);
        long value = 0;
        boolean tooLong = false;
        for (int i = start; i < end; i++) {
            int c = points[i];
            // U+0020 between digit groups; ASCII digits U+0030 to U+0039 only.
            if (c == 0x20) continue;
            if (c < 0x30 || c > 0x39) return new Typed(null, Refusal.NOT_A_NUMBER);
            if (tooLong) continue;
            long next = value * 10 + (c - 0x30);
            if (next > MAX_NUMBER) { tooLong = true; continue; }
            value = next;
        }
        if (tooLong) return new Typed(null, Refusal.TOO_LONG);
        if (value == 0) return new Typed(null, Refusal.ZERO);
        if (value >= NAVEE_ID_FLOOR) return new Typed(null, Refusal.NAVEE_ID);
        return new Typed(keyOf(value), null);
    }

    /**
     * The owner key for an account number from 1 to 2^48 - 1 (NAVEE's rule): six big-endian bytes, the top one set to 0x88
     * when the number leaves it zero, kept when the number fills it.
     */
    static String keyOf(long number) {
        if (number < 1 || number > MAX_NUMBER) throw new IllegalArgumentException();
        StringBuilder hex = new StringBuilder(12);
        for (int shift = 40; shift >= 0; shift -= 8) {
            int b = (int) ((number >>> shift) & 0xFF);
            if (shift == 40 && b == 0) b = NewOwnerKey.MARKER;
            hex.append(Character.toUpperCase(Character.forDigit(b >>> 4, 16))).append(Character.toUpperCase(Character.forDigit(b & 0xF, 16)));
        }
        return hex.toString();
    }

    /** The iPhone's outer whitespace: every control character and the space, plus Unicode's other white space. */
    private static boolean outerSpace(int c) { return c <= 0x20 || c == 0x85 || Character.isSpaceChar(c); }

    /**
     * The account line's layout (#959 review): the digits stay on one line, never broken (the narrow-label ladder), with
     * Show/Hide and Copy beside them while everything fits in {@code width}; otherwise the buttons go on the line below.
     * {@code value} is the digits' (or the dots') one-line width, {@code buttons} the shown buttons' widths, each with
     * {@code gap} before it. Pixels.
     */
    static boolean buttonsBelow(int width, int value, int[] buttons, int gap) {
        long needed = value;
        for (int b : buttons) needed += gap + (long) b;
        return needed > width;
    }

    /** The account number an owner key carries by NAVEE's rule, or null when it isn't an account's key (above). */
    static Shown of(String identity) {
        if (identity == null || identity.length() != 12) return null;
        for (int i = 0; i < 12; i++) if (Character.digit(identity.charAt(i), 16) < 0 || identity.charAt(i) > 0x7F) return null;
        if (Integer.parseInt(identity.substring(0, 2), 16) != NewOwnerKey.MARKER) return null;
        long number = Long.parseLong(identity.substring(2), 16);
        return number >= 1 && number < NAVEE_ID_FLOOR ? new Shown(number) : null;
    }
}
