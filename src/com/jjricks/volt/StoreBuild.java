package com.jjricks.volt;

/**
 * Which store a build is for. The GitHub build, the default, compiles this file: PLAY is false. The Google Play bundle
 * (VOLT_STORE=play bash build.sh; docs/play-build.md) compiles a copy with PLAY true in its place, and leaves out what
 * Play's policies don't allow: Shizuku key capture and the computer helper's route in setup, the GitHub update check
 * (Play updates Volt itself), and the product photos (Volt's own drawings, store-art/, instead).
 *
 * <p>PLAY is a compile-time constant, so javac decides each test of it: the GitHub build compiles nothing under
 * {@code if (StoreBuild.PLAY)}, and the rest of its code as it was before the flag. A class the Play bundle leaves out
 * (tools/play/play_build.py, DROPPED) is named only under a test of the flag in the same method or lambda body
 * ({@code if (!StoreBuild.PLAY)}, {@code !StoreBuild.PLAY && ...}): some javac versions keep a lambda's body even inside
 * a test that removes the statement around it, and the bundle's class check then refuses the build.
 */
final class StoreBuild {
    private StoreBuild() {}

    /** True only in the Google Play bundle. */
    static final boolean PLAY = false;

    /**
     * Volt's page in the Play Store app, then on the web: what a Play build's "Check for updates" opens, in turn, as
     * Play's policy allows a Play app to update only through Play (MoreScreen.checkForUpdates).
     */
    static final String[] PLAY_PAGES = {"market://details?id=com.jjricks.volt",
            "https://play.google.com/store/apps/details?id=com.jjricks.volt"};
}
