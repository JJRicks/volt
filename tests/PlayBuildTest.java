package com.jjricks.volt;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Paths;
import java.util.Arrays;
import java.util.List;

/**
 * The Google Play build's Java side (StoreBuild; VOLT_STORE=play bash build.sh, docs/play-build.md): the source tree's
 * flag is the GitHub build's; "Check for updates" on Play opens only Volt's Play page, never a GitHub page or APK; setup on
 * Play never lands on a route it doesn't offer; and the drawings' folded pictures stand on their own tyre rows. The Play
 * build's manifest, resources and classes are checked by tests/play-build-test.py and by the build itself. Run from the
 * repository root.
 */
public final class PlayBuildTest {
    private static int checks;

    public static void main(String[] args) throws Exception {
        defaultIsGitHub();
        playPages();
        setupRoutes();
        drawingRows();
        System.out.println("PlayBuild tests passed: " + checks + " assertions");
    }

    private static void require(boolean ok, String what) {
        checks++;
        if (!ok) throw new AssertionError(what);
    }

    /** The compiled source tree is the GitHub build: build.sh swaps in PLAY true only for the Play bundle. */
    private static void defaultIsGitHub() {
        require(!StoreBuild.PLAY, "src/StoreBuild.java must say PLAY = false: the GitHub build is the default");
    }

    /** The Play Store app first, then the web; both for this app's package; neither a GitHub page nor an APK. */
    private static void playPages() throws Exception {
        String manifest = new String(Files.readAllBytes(Paths.get("AndroidManifest.xml")), StandardCharsets.UTF_8);
        java.util.regex.Matcher m = java.util.regex.Pattern.compile("package=\"([^\"]+)\"").matcher(manifest);
        require(m.find(), "the manifest names its package");
        String pkg = m.group(1);
        List<String> pages = Arrays.asList(StoreBuild.PLAY_PAGES);
        require(pages.equals(Arrays.asList("market://details?id=" + pkg, "https://play.google.com/store/apps/details?id=" + pkg)),
                "Play pages: the store app, then the web, for " + pkg + ": " + pages);
        for (String page : pages) {
            require(!UpdateCheck.safePage(page) && !UpdateCheck.safeDownload(page), "not a GitHub release page or APK: " + page);
            require(!page.toLowerCase(java.util.Locale.ROOT).contains("github") && !page.endsWith(".apk"), "no GitHub, no APK: " + page);
        }
        require(UpdateCheck.safePage(UpdateCheck.RELEASES + "tag/v2.0.9"), "control: a GitHub release page is one");
    }

    /**
     * A route saved by a GitHub build (Shizuku, the computer helper) reads as the Chrome and USB route on Play, which
     * offers it; every other word, and every word on the GitHub build, is kept; and whatever Play's setup reads is offered.
     */
    private static void setupRoutes() {
        String[] words = {SetupWays.WEBADB, SetupWays.SHIZUKU, SetupWays.CAPTURE, SetupWays.NEW_KEY, SetupWays.RESTORE,
                SetupWays.FILE, SetupWays.TYPED, SetupWays.ACCOUNT};
        List<String> play = SetupWays.offered(SetupWays.Build.PLAY);
        require(!play.contains(SetupWays.SHIZUKU) && !play.contains(SetupWays.CAPTURE), "Play offers no Shizuku or computer route");
        for (String w : words) {
            require(w.equals(SetupWays.offeredRoute(SetupWays.Build.GITHUB, w)), "GitHub keeps " + w);
            String taken = SetupWays.offeredRoute(SetupWays.Build.PLAY, w);
            require(play.contains(taken), "Play takes an offered route for " + w + ": " + taken);
            if (play.contains(w)) require(w.equals(taken), "Play keeps its own route " + w);
        }
        require(SetupWays.WEBADB.equals(SetupWays.offeredRoute(SetupWays.Build.PLAY, SetupWays.SHIZUKU)), "Shizuku → Chrome and USB");
        require(SetupWays.WEBADB.equals(SetupWays.offeredRoute(SetupWays.Build.PLAY, SetupWays.CAPTURE)), "computer → Chrome and USB");
        require("other".equals(SetupWays.offeredRoute(SetupWays.Build.PLAY, "other")), "an unknown word is left to setup's own handling");
        require(SetupWays.offeredRoute(SetupWays.Build.PLAY, null) == null, "no word stays none");
        // Every ranking Play makes leads with and lists only routes it offers.
        for (String have : new String[]{null, SetupWays.HAVE_YES, SetupWays.HAVE_NO})
            for (String navee : new String[]{null, SetupWays.NAVEE_KEEP, SetupWays.NAVEE_VOLT_ONLY, SetupWays.NAVEE_NOT_SURE})
                for (int kit = 0; kit < 4; kit++) for (boolean a11 : new boolean[]{true, false}) for (boolean refused : new boolean[]{true, false}) {
                    SetupWays.Ranking r = SetupWays.rank(SetupWays.Build.PLAY, have, navee, (kit & 1) != 0, (kit & 2) != 0, a11, refused);
                    require(play.containsAll(r.routes()) && r.routes().size() == play.size(), "Play lists its own routes: " + r.routes());
                    // A rider without a key is never recommended typing one: a keeper gets the copy route, saying what it needs.
                    boolean typedBest = false;
                    for (SetupWays.Way w : r.best) typedBest |= w.route.equals(SetupWays.TYPED);
                    require(typedBest == SetupWays.HAVE_YES.equals(have), "a typed key leads only for a rider who has one: " + r.routes());
                    boolean voltOnly = SetupWays.HAVE_NO.equals(have) && SetupWays.NAVEE_VOLT_ONLY.equals(navee) && !refused;
                    if (!SetupWays.HAVE_YES.equals(have) && !voltOnly)
                        require(r.first().equals(SetupWays.WEBADB), "without a key, the Chrome and USB route leads on Play: " + r.routes());
                }
    }

    /**
     * Volt's drawings (store builds) keep each photo's size; three folded drawings stand a pixel or three higher than their
     * photos (store-art/tools/measure-geometry.py; the iPhone's ScooterArt.DRAWING_TYRE_Y), every other row is the photo's.
     */
    private static void drawingRows() {
        require(ChargeFolded.forKey(null, true) == null && ChargeFolded.forKey("ut5max", true) == null, "no folded picture stays none");
        for (ChargeFolded.Model photo : ChargeFolded.all()) {
            ChargeFolded.Model same = ChargeFolded.forKey(photo.key, false), drawing = ChargeFolded.forKey(photo.key, true);
            require(same == photo, "the photos' table is unchanged: " + photo.key);
            require(drawing.key.equals(photo.key) && drawing.width == photo.width && drawing.height == photo.height, "same size: " + photo.key);
            int want;
            switch (photo.key) {
                case "st3pro": want = 471; break;
                case "n65i": want = 350; break;
                case "n65iii": want = 521; break;
                default: want = photo.tyreY;
            }
            require(drawing.tyreY == want, photo.key + " drawing's tyre row: " + drawing.tyreY + ", wanted " + want);
            require(Math.abs(drawing.tyreY - photo.tyreY) <= 3, "within three rows of the photo: " + photo.key);
        }
    }
}
