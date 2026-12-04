package com.jjricks.volt;

import java.io.UnsupportedEncodingException;
import java.net.URI;
import java.net.URISyntaxException;
import java.net.URLDecoder;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;

/**
 * A setup link that hands Volt an owner key to add: {@code volt://setup/key?identity=<12 hex>&role=<0|1>&v=1}.
 * An external page builds the link; Volt turns it into the same owner setup a picked file or a capture would
 * (MainActivity feeds the result into the owner-import pipeline, KeyRoute.DEEPLINK). The link is exported and
 * can come from any app or page, so parsing is strict: anything malformed, any unexpected field value, or any
 * schema version this build does not know is refused ({@code null}), never a crash and never a half-read key.
 *
 * <p>Fields: {@code identity} is required, twelve hex characters (stored upper-case, Volt's owner-identity form).
 * {@code role} is optional, {@code 0} (owner, the default) or {@code 1} (shared). {@code v} is the schema version
 * and must be {@code 1}. {@code name} is optional, URL-decoded, trimmed and cut to 80 characters; absent or blank
 * leaves it {@code null} for the caller's default name. Pure Java, so the unit tests run on the JVM.
 */
final class DeepLinkKey {
    /** The one schema version this build reads. A link without it, or with any other, is refused. */
    static final int VERSION = 1;
    private static final int MAX_NAME = 80;

    static final class Result {
        final String identity;
        final int role;
        final int version;
        /** The link's name once decoded, trimmed and cut to length, or {@code null} when it carried none. */
        final String name;
        private Result(String identity, int role, int version, String name) {
            this.identity = identity;
            this.role = role;
            this.version = version;
            this.name = name;
        }
    }

    private DeepLinkKey() { }

    /** The validated key a setup link carries, or {@code null} for any link that is not a well-formed {@code v=1} key. */
    static Result parse(String link) {
        if (link == null) return null;
        URI uri;
        try {
            uri = new URI(link);
        } catch (URISyntaxException notALink) {
            return null;
        }
        if (!"volt".equalsIgnoreCase(uri.getScheme())) return null;
        if (!"setup".equalsIgnoreCase(uri.getHost())) return null;
        if (!"/key".equals(uri.getPath())) return null;

        Map<String, String> query = fields(uri.getRawQuery());
        if (query == null) return null;

        if (!String.valueOf(VERSION).equals(query.get("v"))) return null;

        String identity = query.get("identity");
        if (identity == null || !identity.matches("[0-9A-Fa-f]{12}")) return null;

        int role = 0;
        if (query.containsKey("role")) {
            String raw = query.get("role");
            if ("0".equals(raw)) role = 0;
            else if ("1".equals(raw)) role = 1;
            else return null;
        }

        String name = null;
        if (query.containsKey("name")) {
            String decoded = query.get("name");
            if (decoded == null) return null;
            decoded = decoded.trim();
            if (decoded.length() > MAX_NAME) decoded = decoded.substring(0, MAX_NAME);
            if (!decoded.isEmpty()) name = decoded;
        }

        return new Result(identity.toUpperCase(Locale.ROOT), role, VERSION, name);
    }

    /**
     * The raw query split into its fields, each key and value URL-decoded (UTF-8). {@code null} when a field has no
     * name, a key repeats (an ambiguous link), or a value will not decode. Unrecognised keys are kept but ignored by
     * {@link #parse}; they never make a link ambiguous on their own.
     */
    private static Map<String, String> fields(String rawQuery) {
        Map<String, String> out = new LinkedHashMap<>();
        if (rawQuery == null || rawQuery.isEmpty()) return out;
        for (String part : rawQuery.split("&", -1)) {
            if (part.isEmpty()) return null;
            int eq = part.indexOf('=');
            String rawKey = eq < 0 ? part : part.substring(0, eq);
            String rawValue = eq < 0 ? "" : part.substring(eq + 1);
            String key = decode(rawKey), value = decode(rawValue);
            if (key == null || value == null || key.isEmpty()) return null;
            if (out.containsKey(key)) return null;
            out.put(key, value);
        }
        return out;
    }

    private static String decode(String raw) {
        try {
            return URLDecoder.decode(raw, "UTF-8");
        } catch (UnsupportedEncodingException | IllegalArgumentException invalid) {
            return null;
        }
    }
}
