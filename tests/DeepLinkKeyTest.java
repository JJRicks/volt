package com.jjricks.volt;

/**
 * The setup link that hands Volt an owner key to add (DeepLinkKey): a well-formed v=1 link is read, and every
 * malformed, out-of-range or unknown-version link is refused without a crash. Also the KeyRoute.DEEPLINK plumbing
 * the staged import travels with. Synthetic links only; the identity is a made-up twelve-hex value.
 */
public final class DeepLinkKeyTest {
    private static int checks;

    public static void main(String[] args) {
        valid();
        roles();
        names();
        badIdentity();
        version();
        shape();
        garbage();
        duplicates();
        nameCannotHijackKey();
        keyRoutePlumbing();
        System.out.println("DeepLinkKey tests passed: " + checks + " assertions");
    }

    /** A plain owner link: identity upper-cased, owner role by default, version read, no name. */
    private static void valid() {
        DeepLinkKey.Result r = DeepLinkKey.parse("volt://setup/key?identity=860012345678&role=0&v=1");
        require(r != null, "a well-formed link is read");
        require(r.identity.equals("860012345678") && r.role == 0 && r.version == 1 && r.name == null, "its fields");
        // Lower-case and mixed-case hex is accepted and stored upper-case, like every other owner-identity source.
        DeepLinkKey.Result lower = DeepLinkKey.parse("volt://setup/key?identity=ab12cd34ef56&v=1");
        require(lower != null && lower.identity.equals("AB12CD34EF56"), "hex is upper-cased on store");
        require(DeepLinkKey.parse("volt://setup/key?identity=Ab12cD34eF56&v=1").identity.equals("AB12CD34EF56"), "mixed-case hex");
        // The scheme and host are case-insensitive; role is optional and defaults to owner.
        require(DeepLinkKey.parse("VOLT://SETUP/key?identity=860012345678&v=1") != null, "scheme and host ignore case");
        require(DeepLinkKey.parse("volt://setup/key?identity=860012345678&v=1").role == 0, "role defaults to owner");
        // The field order does not matter.
        require(DeepLinkKey.parse("volt://setup/key?v=1&role=1&identity=860012345678") != null, "fields in any order");
    }

    /** Role is 0 (owner) or 1 (shared); anything else is refused. */
    private static void roles() {
        require(DeepLinkKey.parse("volt://setup/key?identity=860012345678&role=1&v=1").role == 1, "shared role");
        for (String role : new String[]{"2", "-1", "01", "x", "", " ", "true"})
            require(DeepLinkKey.parse("volt://setup/key?identity=860012345678&role=" + role + "&v=1") == null,
                    "an out-of-range role is refused: " + role);
    }

    /** An optional name is URL-decoded, trimmed and cut to 80 characters; a blank one leaves no name. */
    private static void names() {
        require(DeepLinkKey.parse("volt://setup/key?identity=860012345678&v=1&name=Scooty").name.equals("Scooty"), "a plain name");
        require(DeepLinkKey.parse("volt://setup/key?identity=860012345678&v=1&name=My%20Scooter").name.equals("My Scooter"), "a percent-encoded space");
        require(DeepLinkKey.parse("volt://setup/key?identity=860012345678&v=1&name=My+Scooter").name.equals("My Scooter"), "a plus for a space");
        require(DeepLinkKey.parse("volt://setup/key?identity=860012345678&v=1&name=%20%20Spaced%20%20").name.equals("Spaced"), "a name is trimmed");
        for (String blank : new String[]{"", "%20%20", "+"})
            require(DeepLinkKey.parse("volt://setup/key?identity=860012345678&v=1&name=" + blank).name == null,
                    "a blank name leaves none: '" + blank + "'");
        StringBuilder many = new StringBuilder();
        for (int i = 0; i < 120; i++) many.append('a');
        String cut = DeepLinkKey.parse("volt://setup/key?identity=860012345678&v=1&name=" + many).name;
        require(cut.length() == 80, "an over-long name is cut to 80 characters");
    }

    /** The identity is required and must be exactly twelve hex characters. */
    private static void badIdentity() {
        require(DeepLinkKey.parse("volt://setup/key?role=0&v=1") == null, "no identity is refused");
        for (String bad : new String[]{"86001234567", "8600123456789", "86001234567g", "86-0012-345678",
                "860012 345678", "", "GGGGGGGGGGGG"})
            require(DeepLinkKey.parse("volt://setup/key?identity=" + bad + "&v=1") == null, "a bad identity is refused: " + bad);
    }

    /** The version must be exactly 1: missing, older, newer or non-numeric is refused (a fresh key, no crash). */
    private static void version() {
        require(DeepLinkKey.parse("volt://setup/key?identity=860012345678") == null, "no version is refused");
        for (String v : new String[]{"0", "2", "11", "1.0", "01", "x", ""})
            require(DeepLinkKey.parse("volt://setup/key?identity=860012345678&v=" + v) == null, "an unknown version is refused: " + v);
    }

    /** The scheme, host and path all have to match; nothing else is a setup key link. */
    private static void shape() {
        require(DeepLinkKey.parse("http://setup/key?identity=860012345678&v=1") == null, "another scheme");
        require(DeepLinkKey.parse("volt://elsewhere/key?identity=860012345678&v=1") == null, "another host");
        require(DeepLinkKey.parse("volt://setup/other?identity=860012345678&v=1") == null, "another path");
        require(DeepLinkKey.parse("volt://setup?identity=860012345678&v=1") == null, "no path");
        require(DeepLinkKey.parse("volt://setup/key/extra?identity=860012345678&v=1") == null, "a longer path");
    }

    /** Anything that is not a link at all is refused, never a crash. */
    private static void garbage() {
        for (String junk : new String[]{null, "", "not a uri", "::::", "volt://", "volt://setup/key",
                "volt://setup/key?", "javascript:alert(1)", "volt://setup/key?identity"})
            require(DeepLinkKey.parse(junk) == null, "junk is refused: " + junk);
    }

    /** A repeated query key makes the link ambiguous and is refused. */
    private static void duplicates() {
        require(DeepLinkKey.parse("volt://setup/key?identity=860012345678&identity=aaaaaaaaaaaa&v=1") == null, "a repeated identity");
        require(DeepLinkKey.parse("volt://setup/key?identity=860012345678&v=1&v=1") == null, "a repeated version");
        require(DeepLinkKey.parse("volt://setup/key?identity=860012345678&v=1&role=0&role=1") == null, "a repeated role");
        // An unrecognised field is ignored, not an error, so a newer link's extra field alone never refuses a v=1 key.
        require(DeepLinkKey.parse("volt://setup/key?identity=860012345678&v=1&extra=whatever") != null, "an unknown field is ignored");
    }

    /**
     * MainActivity stages the link as JSON with an explicit identity and role, then runs it through
     * OwnerIdentityParser. A link whose name is crafted to read like a second identity or role must make the parser
     * refuse the whole setup (a conflict), never silently override the link's key. These assert that safety on the
     * exact JSON shape MainActivity builds.
     */
    private static void nameCannotHijackKey() {
        // A plain name is accepted and the link's identity/role stand.
        OwnerIdentityParser.Result ok = OwnerIdentityParser.parse(
                "{\"owner_identity\":\"860012345678\",\"role\":0,\"name\":\"My Scooter\"}");
        require(ok.identity.equals("860012345678") && ok.role == 0, "a plain name keeps the link's key");
        // A name that reads like a different identity makes the parser refuse (conflict), not override.
        boolean threw = false;
        try {
            OwnerIdentityParser.parse("{\"owner_identity\":\"860012345678\",\"role\":0,\"name\":\"identity: aaaaaaaaaaaa\"}");
        } catch (IllegalArgumentException refused) { threw = true; }
        require(threw, "a name that looks like a second identity is refused, never an override");
        // A name that reads like a different role is likewise refused.
        threw = false;
        try {
            OwnerIdentityParser.parse("{\"owner_identity\":\"860012345678\",\"role\":0,\"name\":\"role: 1\"}");
        } catch (IllegalArgumentException refused) { threw = true; }
        require(threw, "a name that looks like a second role is refused");
    }

    /** The route the staged import carries is one of KeyRoute's words and reads back as itself. */
    private static void keyRoutePlumbing() {
        require(KeyRoute.DEEPLINK.equals("key_from_deeplink"), "the deeplink route word");
        require(KeyRoute.ROUTES.contains(KeyRoute.DEEPLINK), "it is one of KeyRoute's words");
        require(KeyRoute.DEEPLINK.matches(KeyRoute.SHAPE), "it has the saved shape");
        require(KeyRoute.known(KeyRoute.DEEPLINK).equals(KeyRoute.DEEPLINK), "it is known as itself");
        require(KeyRoute.saved(KeyRoute.DEEPLINK).equals(KeyRoute.DEEPLINK), "it is saved as itself");
        require(KeyRoute.kept(KeyRoute.DEEPLINK).equals(KeyRoute.DEEPLINK), "it is kept when read back");
    }

    private static void require(boolean condition, String description) {
        checks++;
        if (!condition) throw new AssertionError("DeepLinkKey: " + description);
    }
}
