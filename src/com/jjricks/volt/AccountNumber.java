package com.jjricks.volt;

/**
 * The NAVEE account number behind a saved scooter's owner key, for My scooters' "NAVEE account number" row (2.0.8, the
 * owner's Dec 4 docket item 2). NAVEE's app sends its account's numeric user ID as the owner key: six big-endian bytes,
 * with the top byte set to 0x88 when the ID leaves it zero, which every ordinary account ID does (NewOwnerKey's class
 * note, docs/validation/new-scooter-setup.md). So a key starting 88 is that account's number in its other ten hex digits.
 * The iPhone's "Use your NAVEE account number" (ios AccountNumberKey) goes the other way, number to key.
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
