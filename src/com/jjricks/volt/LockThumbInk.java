package com.jjricks.volt;

/**
 * The lock switch's thumb and the padlock drawn on it (MainActivity.LockControl). Pure Java: the colours come in from the
 * theme (Ui).
 *
 * <p>Locked, the thumb stands out from the bar the way the dark theme has always drawn it: white on the dark bar there,
 * and on the light theme's white bar the text colour, with the padlock in the bar's own white on it. The light theme used
 * the dark theme's white thumb on its white bar, with the padlock in its near-white page colour, so neither showed
 * (2.0.5's spinner builder, FOLLOWUPS). Unlocked it is the accent with the accent's ink; unavailable, the dim colour with
 * the card colour on it.
 */
final class LockThumbInk {
    private LockThumbInk() {}

    /** The thumb's fill. */
    static int thumb(boolean available, boolean locked, boolean dark, int dim, int accent, int text, int white) {
        if (!available) return dim;
        if (!locked) return accent;
        return dark ? white : text;
    }

    /** The padlock on the thumb, and the spinner that takes its place while a change waits. */
    static int glyph(boolean available, boolean locked, boolean dark, int surface, int bg, int onAccent) {
        if (!available) return surface;
        if (!locked) return onAccent;
        return dark ? bg : surface;
    }
}
