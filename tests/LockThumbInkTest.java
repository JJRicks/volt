package com.jjricks.volt;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Paths;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * The lock switch's thumb and padlock (LockThumbInk) against both themes' real colours, read from Ui.java: locked, the
 * thumb stands out from the bar and the padlock from the thumb. On the light theme the locked thumb was white on the
 * white Lock bar with a near-white padlock (1:1 and about 1.1:1), so neither showed.
 */
public final class LockThumbInkTest {
    private static int checks;
    private static String ui;

    public static void main(String[] args) throws Exception {
        ui = new String(Files.readAllBytes(Paths.get(args.length > 0 ? args[0] : "src/com/jjricks/volt/Ui.java")), StandardCharsets.UTF_8);
        for (boolean dark : new boolean[] {true, false}) theme(dark);
        String main = new String(Files.readAllBytes(Paths.get(args.length > 1 ? args[1] : "src/com/jjricks/volt/MainActivity.java")), StandardCharsets.UTF_8);
        // The colours follow `looks`: the knob's side, or the confirmed state while a lock change waits (LockWaitLook).
        require(main.contains("int thumb=LockThumbInk.thumb(available,looksLocked,design.dark,design.dim,design.accent,design.text,android.graphics.Color.WHITE);")
                && main.contains("int glyph=LockThumbInk.glyph(available,looksLocked,design.dark,design.surface,design.bg,design.onAccent);")
                && main.contains("int ink=glyph;"), "the lock switch draws its thumb, padlock and spinner with LockThumbInk");
        // The unlocked words (the Unlock action, the compact Unlocked state and its icon rung) use LockThumbInk.unlockedWord, never danger.
        require(main.contains("words.setColor(!available?design.dim:looksUnlocked?LockThumbInk.unlockedWord(design.dark,design.accentText):design.muted);")
                && main.contains("int ink=!available?design.dim:looksUnlocked?LockThumbInk.unlockedWord(design.dark,design.accentText):design.text;")
                && main.contains("head.setColor(color);") && main.contains("drawState(canvas,rung,ink,textLeft,textRight,h)")
                && main.contains("drawLockIcon(canvas,looksLocked?LOCK_ICON:UNLOCK_ICON,ink,textLeft,textRight,h)")
                && !main.contains("Ui.withAlpha(design.danger,235)"), "the lock switch draws its unlocked words with LockThumbInk.unlockedWord");
        System.out.println("LockThumbInkTest: " + checks + " checks");
    }

    private static void theme(boolean dark) {
        String name = dark ? "dark" : "light";
        int bg = colour("bg", dark), surface = colour("surface", dark), raised = colour("raised", dark), text = colour("text", dark);
        int dim = colour("dim", dark), accent = colour("accent", dark), white = 0xFFFFFF, onAccent = white;
        // The bars the thumb sits on: the Lock bar (compact, the card colour), and Home's switch (the page colour on the
        // dark theme, the raised colour on the light one: LockControl.onDraw).
        int[] bars = {surface, dark ? bg : raised};
        int locked = LockThumbInk.thumb(true, true, dark, dim, accent, text, white);
        int padlock = LockThumbInk.glyph(true, true, dark, surface, bg, onAccent);
        for (int bar : bars)
            require(contrast(locked, bar) >= 3, name + ": the locked thumb stands out from its bar (" + ratio(locked, bar) + ":1, at least 3:1)");
        require(contrast(padlock, locked) >= 4.5, name + ": the padlock stands out from the locked thumb (" + ratio(padlock, locked) + ":1, at least 4.5:1)");
        // The dark theme keeps what it always drew: a white thumb and a padlock in the page colour.
        if (dark) require(locked == white && padlock == bg, "dark: the white thumb with the page colour's padlock, as before");
        // Unlocked and unavailable keep their colours on both themes.
        require(LockThumbInk.thumb(true, false, dark, dim, accent, text, white) == accent
                && LockThumbInk.glyph(true, false, dark, surface, bg, onAccent) == onAccent, name + ": unlocked, the accent with its ink");
        require(LockThumbInk.thumb(false, true, dark, dim, accent, text, white) == dim
                && LockThumbInk.glyph(false, true, dark, surface, bg, onAccent) == surface, name + ": unavailable, dim with the card colour");
        require(LockThumbInk.thumb(false, false, dark, dim, accent, text, white) == dim, name + ": unavailable whatever the state");
        // The Unlocked word on the unlocked track (Dec 2026: about 3.4:1 on the light theme in danger red). The track is the accent
        // from alpha 82 at the thumb's end to 20 at the far end, over the bar's own colour (compact: the card colour) or the
        // page or raised colour behind it. The word holds 4.5:1 at the tint's strongest, so wherever a word sits on it.
        int word = LockThumbInk.unlockedWord(dark, accentText(dark)) & 0xFFFFFF;
        for (int under : new int[] {surface, bg, raised})
            for (int alpha : new int[] {82, 51, 20}) {
                int track = over(accent, alpha, under);
                require(contrast(word, track) >= 4.5, name + ": the Unlocked word on the unlocked track (alpha " + alpha + " over "
                        + Integer.toHexString(under) + ") is " + ratio(word, track) + ":1, at least 4.5:1");
            }
        // Still a red: the red channel leads the others well, on both themes.
        require(((word >> 16) & 255) > 2 * ((word >> 8) & 255) || dark && ((word >> 16) & 255) == 255, name + ": the Unlocked word stays red");
    }

    /** Ui.java's accentText: {@code accentText = dark ? Color.parseColor("#dark") : accent;}. */
    private static int accentText(boolean dark) {
        Matcher m = Pattern.compile("accentText = dark \\? Color\\.parseColor\\(\"#([0-9A-Fa-f]{6})\"\\) : accent;").matcher(ui);
        require(m.find(), "Ui.java sets accentText");
        return dark ? Integer.parseInt(m.group(1), 16) : colour("accent", false);
    }

    /** A colour at this alpha (0–255) over an opaque one. */
    private static int over(int top, int alpha, int under) {
        int out = 0;
        for (int shift = 16; shift >= 0; shift -= 8) {
            int t = (top >> shift) & 255, u = (under >> shift) & 255;
            out |= Math.round((t * alpha + u * (255 - alpha)) / 255f) << shift;
        }
        return out;
    }

    /** A theme colour from Ui.java: {@code name = Color.parseColor(dark ? "#dark" : "#light");}. */
    private static int colour(String name, boolean dark) {
        Matcher m = Pattern.compile("\\b" + name + " = Color\\.parseColor\\(dark \\? \"#([0-9A-Fa-f]{6})\" : \"#([0-9A-Fa-f]{6})\"\\);").matcher(ui);
        require(m.find(), "Ui.java sets " + name + " for both themes");
        return Integer.parseInt(m.group(dark ? 1 : 2), 16);
    }

    private static double luminance(int rgb) {
        double r = channel((rgb >> 16) & 255), g = channel((rgb >> 8) & 255), b = channel(rgb & 255);
        return .2126 * r + .7152 * g + .0722 * b;
    }

    private static double channel(int c) {
        double v = c / 255.0;
        return v <= .03928 ? v / 12.92 : Math.pow((v + .055) / 1.055, 2.4);
    }

    /** WCAG's contrast ratio of two colours. */
    private static double contrast(int a, int b) {
        double la = luminance(a), lb = luminance(b);
        return (Math.max(la, lb) + .05) / (Math.min(la, lb) + .05);
    }

    private static String ratio(int a, int b) { return String.format(java.util.Locale.ROOT, "%.2f", contrast(a, b)); }

    private static void require(boolean ok, String message) {
        checks++;
        if (!ok) throw new AssertionError(message);
    }
}
