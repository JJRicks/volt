package com.jjricks.volt;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Random;
import java.util.Set;

/**
 * Setup and security's golden cases (ios/README.md, "Parity kit"): ios/Parity/setup-v1.json, replayed by
 * ios/VoltKit/Tests/VoltKitTests/SetupParityTests.swift. Listed in tests/parity-exports.tsv.
 *
 * Reading a key (OwnerIdentityParser over its test's inputs and a grid of separators, cases, lengths, labels, roles,
 * line terminators, frames and look-alikes), KeyRoute, a new key (NewOwnerKey over scripted random sources, its offer
 * rules and its record writes with scripted failures), NewKeyGate, MadeKeyPrompt, FindNearby (its rules, the timeout
 * tally over scripted runs, the sheet, and a find from pick to saved address as BleController composes it),
 * ProximityFollowUp, OwnerRelease with ReleaseHolds over scripted runs and relaunches, the PIN rules, and the frames
 * these features send, byte for byte. Synthetic keys only.
 */
final class ParityExportSetup {
    private ParityExportSetup() { }

    static final String KEY = "886B33AF01C2", ID = "860012345678";
    static final String MAC = "AA:BB:CC:DD:EE:01", MAC_LOWER = "aa:bb:cc:dd:ee:01", OTHER_MAC = "AA:BB:CC:DD:EE:02";
    static final String SERIAL = "N25380000US123456", OTHER_SERIAL = "N25380000US654321";

    static String build() {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportSetup.java")
                .key("covers").str("OwnerIdentityParser, KeyRoute, NewOwnerKey, NewKeyGate, MadeKeyPrompt, FindNearby, ProximityFollowUp, "
                        + "OwnerRelease, ReleaseHolds, ScooterCommands' PIN rules and the frames setup and security send, SetupWays");
        parser(out);
        keyRoute(out);
        setupWays(out);
        newKey(out);
        madeKeyPrompt(out);
        findNearby(out);
        proximity(out);
        release(out);
        pin(out);
        frames(out);
        out.close('}');
        return out.toString();
    }

    // ------------------------------------------------------------------ reading a key

    private static void parser(ParityExport.Json out) {
        List<String> inputs = new ArrayList<String>();
        // OwnerIdentityParserTest's inputs, all of them.
        String[] fromTest = {
            "  " + ID + "\n", "ab12cd34ef56",
            "{\"format\":\"navee-offline-owner-v1\",\"owner_identity\":\"" + ID + "\",\"role\":0,\"model_name\":\"NAVEE UT5 MAX\"}",
            "{\"owner_identity\":\"" + ID + "\",\"role\":1}", "Owner identity: " + ID + "\r\nShared-user option: ON\r\n",
            "Keep this private.\nOwner identity: " + ID + "\nShared-user option: OFF\n", "{ \"identity\" : \"" + ID + "\", \"role\" : \"1\" }",
            "owner_identity: " + ID + "\nOwner identity: " + ID + "\n", "88 6B 33 AF 01 C2", "88:6b:33:af:01:c2", "88-6B-33-AF-01-C2",
            "  88 6b 33 Af 01 c2 \n", "86 00 12 34 56 78", "88 6B 33\nAF 01 C2", "88 6B 33\r\nAF 01 C2", "88 6b 33\naf 01 c2\n",
            "\r\n  88 6B 33\r\nAF 01 C2\r\n", "86 00 12\n34 56 78", "88 6B 33\n\nAF 01 C2", "88 6B 33\r\n\r\nAF 01 C2",
            "88 6B 33\n\r\nAF 01 C2", "88 6B 33\rAF 01 C2", "88 6B 33\n\rAF 01 C2", "88 6B 33 \nAF 01 C2", "88 6B 33\n AF 01 C2",
            "88 6B\n33 AF 01 C2", "88 6B 33 AF\n01 C2", "88\n6B\n33\nAF\n01\nC2", "88 6B 33\nAF 01 C2\n88 6B 33\nAF 01 C2",
            "88:6B:33\nAF:01:C2", "88-6B-33\r\nAF-01-C2", "88 6B 33\nAF:01:C2", "88 6B 33\nAF 01-C2", "88 6B 33\tAF 01 C2",
            "88 6B 33\u2028AF 01 C2", "88 6B 33\u0085AF 01 C2", "Key:\n88 6B 33\nAF 01 C2", "88 6B 33\nAF 01", "88 6B 33\nAF 01 C2 D4",
            "88 6B 3\nAF 01 C2", "886B33\nAF01C2", "", "\n   ", "1234", "1234567890XYZ", "owner_identity: 1234567890123",
            "{\"owner_identity\":\"123456789012345\"}", "{\"owner_identity\":\"" + ID + "\",\"role\":2}",
            "{\"owner_identity\":\"" + ID + "\",\"role\":10}", "{\"owner_identity\":\"" + ID + "\",\"role\":-1}",
            "{\"owner_identity\":\"" + ID + "\",\"role\":1.5}", "{\"owner_identity\":\"" + ID + "\",\"role\":true}",
            "Owner identity: " + ID + "\nrole:1\nShared-user option: OFF", "owner_identity: " + ID + "\nowner_identity: 860087654321\n",
            "{\"owner_identity\":\"" + ID + "\",\"role\":0,\"role\":1}", "Authorization: " + ID, "owner_identity: " + ID + "garbage",
            "unrelated_identity: " + ID, "88 6B 33 AF 01", "88 6B 33 AF 01 C2 D4", "88 6B 33 AF 01 C", "88 6B 33-AF 01 C2",
            "88:6B:33 AF:01:C2", "88 6B 33 AF 01-C2", "88  6B 33 AF 01 C2", "88 6B 33 AF 01 C2 x", "x 88 6B 33 AF 01 C2",
            "Key: 88 6B 33 AF 01 C2", "88_6B_33_AF_01_C2", "88.6B.33.AF.01.C2", "88\t6B\t33\tAF\t01\tC2", "88 6B 33 AF 01 CG",
            "886 B33 AF0 1C2 ab cd", "88 6B 33 AF 01 C2\n88 6B 33 AF 01 C2", "\uFF18\uFF18 6B 33 AF 01 C2", "8 86B 33 AF 01 C2",
            "886B 33AF 01C2"};
        inputs.addAll(Arrays.asList(fromTest));
        byte[] idBytes = Protocol.fromHex(ID);
        for (int key = 0; key <= 4; key++) {
            inputs.add(row(Protocol.auth(idBytes, key, 0)));
            inputs.add(row(Protocol.auth(idBytes, key, 1)));
        }
        String valid = row(Protocol.auth(idBytes, 3, 0));
        inputs.add("D unrelated: Authorization: do not import this\n" + valid + "\n" + valid);
        inputs.add(valid + " trailing explanation not part of the bracketed frame");
        inputs.add("Send authData: " + Protocol.hex(Protocol.auth(idBytes, 1, 0)));
        inputs.add("Send authData: [" + Protocol.hex(Protocol.auth(idBytes, 1, 0)).toUpperCase() + "]");
        byte[] damaged14 = Protocol.auth(idBytes, 1, 0);
        damaged14[14] ^= 1;
        inputs.add(row(damaged14) + "\n" + valid);
        inputs.add(row(Protocol.auth(idBytes, 0, 0)) + "\n" + row(Protocol.auth(Protocol.fromHex("860087654321"), 0, 0)));
        inputs.add(row(Protocol.auth(idBytes, 0, 0)) + "\n" + row(Protocol.auth(idBytes, 0, 1)));
        inputs.add("Send otherData: [" + Protocol.hex(Protocol.auth(idBytes, 0, 0)) + "]");
        byte[] frame = Protocol.auth(idBytes, 0, 0);
        for (int offset = 0; offset < 17; offset++) {
            for (int bit : new int[]{0x01, 0x40}) {
                byte[] damaged = frame.clone();
                damaged[offset] ^= bit;
                inputs.add(row(damaged));
                if (offset < 14) {
                    int sum = 0;
                    for (int i = 0; i < 14; i++) sum += damaged[i] & 255;
                    damaged[14] = (byte) sum;
                    inputs.add(row(damaged));
                }
            }
        }
        inputs.add(row(Protocol.auth(idBytes, 0, 0, true)));
        inputs.add("Send authData: [55 aa 00 30 09 00 00 86 00 12 34 56 78 00 00 fe fd]");
        inputs.add("Send authData: " + Protocol.hex(frame) + " arbitrary suffix");
        inputs.add("Send authData: [" + Protocol.hex(frame).substring(2) + "]");
        inputs.add("Send authData: [" + Protocol.hex(frame) + " 00]");
        // Frame separators: none, colon, dash, tab, doubled, mixed, a separator first or last, a byte split in two.
        String plain = Protocol.hex(frame);
        for (String sep : new String[]{"", ":", "-", "\t", "  ", ":-", " :", "\u000b", "\f", "\u00a0", "_", ","}) {
            StringBuilder b = new StringBuilder();
            for (int i = 0; i < plain.length(); i += 2) { if (i > 0) b.append(sep); b.append(plain, i, i + 2); }
            inputs.add("Send authData: [" + b + "]");
            inputs.add("Send authData: " + b.toString().toUpperCase());
        }
        inputs.add("Send authData: [:" + plain + "]");
        inputs.add("Send authData: [" + plain + ":]");
        inputs.add("Send authData: [" + plain.substring(0, 3) + " " + plain.substring(3) + "]");
        inputs.add("Send authData:[" + plain + "]");
        inputs.add("Send authData: [" + plain + "");
        inputs.add("Send authData: [ " + plain + " ]");
        inputs.add("send authData: [" + plain + "]");
        inputs.add("Send authData: [" + plain + "]\r\nSend authData: [" + plain + "]");
        inputs.add("Send authData: [" + plain + "]\rSend authData: [" + plain + "]");
        inputs.add("x Send authData: y Send authData: [" + plain + "]");

        // The written and typed forms: every separator, every case, one byte short and long.
        String[] keys = {KEY, KEY.toLowerCase(), "886b33AF01c2", "000000000000", "FFFFFFFFFFFF", "ffffffffffff"};
        for (String k : keys) {
            for (String sep : new String[]{"", " ", ":", "-", "_", ".", "\t", "  ", "::", "\n", "\r\n", ",", "\u00a0", "\u3000"}) {
                for (int bytes = 5; bytes <= 7; bytes++) {
                    String hex = bytes == 5 ? k.substring(0, 10) : bytes == 7 ? k + "D4" : k;
                    StringBuilder b = new StringBuilder();
                    for (int i = 0; i < hex.length(); i += 2) { if (i > 0) b.append(sep); b.append(hex, i, i + 2); }
                    inputs.add(b.toString());
                }
            }
        }
        for (int n = 10; n <= 14; n++) inputs.add("886B33AF01C2D4E5".substring(0, n));
        // Look-alikes and keys inside other text.
        String[] alike = {"N25380000US123456", "AA:BB:CC:DD:EE:FF", "aa-bb-cc-dd-ee-ff", "AA:BB:CC:DD:EE:FF:00",
            "d41d8cd98f00b204e9800998ecf8427e", "123e4567-e89b-12d3-a456-426614174000", "0x886B33AF01C2", "#886B33AF01C2",
            "886B33AF01C2.", "\"886B33AF01C2\"", "my key is 886B33AF01C2 ok", "886B33AF01C2 886B33AF01C2",
            "886B33AF01C2\n886B33AF01C2", "key=886B33AF01C2", "owner_identity=886B33AF01C2", "\u200b886B33AF01C2",
            "886B33AF01C2\u0000", "\u0000886B33AF01C2", "\u001f886B33AF01C2\u0001", "\u2028886B33AF01C2", "\uFF18\uFF18" + "6B33AF01C2",
            "886B33AF01Ç2", "886B33AF01C\u0332", "ـ886B33AF01C2"};
        inputs.addAll(Arrays.asList(alike));
        // Setup file fields: every label, spacing and quote, every tail and line terminator.
        String[] labels = {"\"owner_identity\"", "owner_identity", "owner identity", "Owner identity", "OWNER IDENTITY", "OWNER_IDENTITY",
            "\"identity\"", "identity", "Identity", "IDENTITY", "\"Identity\"", "xidentity", "_identity", "my identity", "owner  identity",
            "owner\tidentity", "\"owner identity\"", "owner_identity_", "identities", "1identity", "-identity", "é identity"};
        String[] colons = {":", " : ", ":\"", " :\t\"", "=", "::", ": \n", "\n:", ":\r\n "};
        String[] tails = {"", "\"", ",", "}", "\n", "\r\n", "\r", "\u2028", "\u2029", "\u0085", " x", "x", "\"x", " ,", "\t}", "\u000b\n",
            "\f", "\"\"", "\" ,", "\"\n", " \"", "0", "G", ";", "]", "\n\nmore"};
        for (String label : labels) for (String colon : colons) for (String tail : tails) inputs.add(label + colon + ID + tail);
        for (String prefix : new String[]{"", "x", "_", "1", " ", "\n", "\"", "{", "é", "\u2028", "a ", "-", ":"})
            inputs.add(prefix + "owner_identity: " + ID);
        inputs.add("owner_identity: " + ID + "\nidentity: " + ID);
        inputs.add("owner_identity: " + ID + "\nidentity: 860087654321");
        inputs.add("owner_identity: " + ID + "\nidentity:");
        inputs.add("owner_identity: " + ID + "\nidentity: x");
        inputs.add("owner_identity:\nowner_identity: " + ID);
        inputs.add("owner identity identity: " + ID);
        inputs.add("owner_identity: " + ID.toLowerCase() + "\nOWNER_IDENTITY: " + ID);
        // Roles: 0, 1, missing, wrong, repeated, against the shared-user line.
        String[] roleLabels = {"\"role\"", "role", "Role", "ROLE", "\"Role\"", "xrole", "_role", "my role", "roles", "\"role "};
        String[] roleValues = {"0", "1", "\"0\"", "\"1\"", "2", "01", "10", " 1", "1 ", "1\n", "\"1\" ", "-1", "1.0", "true", "", "\"\"",
            "1}", "0,", "1\r", "1\u2028", "\"1\"x", "1x"};
        for (String rl : roleLabels) for (String rv : roleValues) {
            inputs.add("{\"owner_identity\":\"" + ID + "\"," + rl + ":" + rv + "}");
            inputs.add("owner_identity: " + ID + "\n" + rl + ": " + rv);
        }
        inputs.add("owner_identity: " + ID + "\nrole: 1\nrole: 1");
        inputs.add("owner_identity: " + ID + "\nrole: 1\nrole: 0");
        inputs.add("owner_identity: " + ID + "\nrole: 1\nrole: x");
        String[] shared = {"Shared-user option: ON", "Shared-user option: OFF", "shared-user option: on", "SHARED-USER OPTION : Off",
            "  Shared-user option:ON  ", "Shared-user option: ON x", "x Shared-user option: ON", "Shared-user option: YES",
            "Shared-user option:\nON", "\n\n  Shared-user option: ON", "Shared-user option: ON\u2028", "\u2028Shared-user option: ON",
            "Shared-user option: ON\r", "\rShared-user option: OFF", "Shared-user  option: ON", "Shared user option: ON",
            "\u000bShared-user option: ON\u000b", "Shared-user option: ONE", "Shared-user option: OFFx"};
        for (String s : shared) {
            inputs.add("Owner identity: " + ID + "\n" + s);
            inputs.add("Owner identity: " + ID + "\r\n" + s + "\r\n");
            inputs.add("Owner identity: " + ID + "\nrole: 1\n" + s);
            inputs.add("Owner identity: " + ID + "\nrole: 0\n" + s);
        }
        inputs.add("Owner identity: " + ID + "\nShared-user option: ON\nShared-user option: OFF");
        inputs.add("Owner identity: " + ID + "\nShared-user option: ON\n\nShared-user option: ON");
        inputs.add("Owner identity: " + ID + "\nShared-user option: ON\n  \nShared-user option: OFF");
        // An identity field and a capture together: the field wins without reading the capture.
        inputs.add("owner_identity: " + ID + "\n" + row(Protocol.auth(Protocol.fromHex("860087654321"), 0, 1)));
        inputs.add("owner_identity: 12345\n" + valid);

        out.key("parser").open('[');
        for (String input : inputs) parserCase(out, input, null);
        parserCase(out, null, null);
        // The size limit, as generated inputs (prefix, then fill up to the length): the key, padded to the limit and one past.
        parserCase(out, KEY, new Object[]{KEY, " ", 1048576});
        parserCase(out, KEY, new Object[]{KEY, " ", 1048577});
        parserCase(out, " ", new Object[]{" ", "x", 1048577});
        // (Not a file of a million blank lines after a field: SHARED_FIELD's ^\s* makes Java's find() quadratic there.)
        parserCase(out, "owner_identity: " + ID + "\n", new Object[]{"owner_identity: " + ID + "\n", " ", 1048576});
        parserCase(out, valid + "\n", new Object[]{valid + "\n", "y", 1048577});
        out.close(']');
    }

    /** One parser case; `generated` = {prefix, fill, length}: the prefix, then the fill repeated to that many chars. */
    private static void parserCase(ParityExport.Json out, String input, Object[] generated) {
        String text = input;
        if (generated != null) {
            StringBuilder b = new StringBuilder((String) generated[0]);
            int length = (Integer) generated[2];
            while (b.length() < length) b.append((String) generated[1]);
            text = b.toString();
        }
        out.open('{');
        if (generated != null) out.key("prefix").str((String) generated[0]).key("fill").str((String) generated[1]).key("length").num((Integer) generated[2]);
        else if (input == null) out.key("input").nul();
        else out.key("input").str(input);
        try {
            OwnerIdentityParser.Result r = OwnerIdentityParser.parse(text);
            out.key("identity").str(r.identity).key("role").num(r.role);
        } catch (IllegalArgumentException refused) {
            out.key("refusal").str(refusal(refused));
        }
        if (generated == null) {
            out.key("route").str(KeyRoute.ofIdentityInput(text));
            // Setup's identity step (OnboardingScreen.parseIdentity and its field's update, copied below).
            OwnerIdentityParser.Result step = parseIdentity(text);
            String raw = text == null ? "" : text, compact = raw.replaceAll("[\\s:\\-]", "").toUpperCase(java.util.Locale.ROOT);
            boolean typing = compact.matches("[0-9A-F]{0,12}");
            out.key("step").open('{').key("identity"); opt(out, step == null ? null : step.identity);
            out.key("role").num(step == null ? -1 : step.role).key("typing").bool(typing)
                    .key("display").str(typing ? compact : step != null ? step.identity : "")
                    .key("invalid").bool(!typing && step == null && !raw.trim().isEmpty()).close('}');
        }
        out.close('}');
    }

    /** OnboardingScreen.parseIdentity, as it is (a private method of an Android screen). */
    private static OwnerIdentityParser.Result parseIdentity(String raw) {
        if (raw == null || raw.trim().isEmpty()) return null;
        String compact = raw.replaceAll("[\\s:\\-]", "");
        try {
            if (compact.matches("(?i)[0-9a-f]{12}")) return OwnerIdentityParser.parse(compact);
            if (compact.matches("(?i)[0-9a-f]*")) return null;
            return OwnerIdentityParser.parse(raw);
        } catch (IllegalArgumentException invalid) { return null; }
    }

    private static String refusal(IllegalArgumentException e) {
        String m = e.getMessage();
        if (e instanceof OwnerIdentityParser.ConflictingIdentityException) return "CONFLICTING";
        if (OwnerIdentityParser.EMPTY_OR_TOO_LARGE.equals(m)) return "EMPTY_OR_TOO_LARGE";
        if (OwnerIdentityParser.NEED_HEX.equals(m)) return "NEED_HEX";
        if (OwnerIdentityParser.NO_IDENTITY.equals(m)) return "NO_IDENTITY";
        if (OwnerIdentityParser.UNSUPPORTED_ROLE.equals(m)) return "UNSUPPORTED_ROLE";
        throw new IllegalStateException("unknown refusal");
    }

    /** OwnerIdentityParserTest.row: a logcat line with the frame's bytes in brackets. */
    private static String row(byte[] bytes) {
        StringBuilder out = new StringBuilder("1791800000.123 123 456 D com.navee.ucaret: Send authData: [");
        for (int i = 0; i < bytes.length; i++) {
            if (i > 0) out.append(' ');
            out.append(String.format("%02x", bytes[i] & 255));
        }
        return out.append(']').toString();
    }

    // ------------------------------------------------------------------ KeyRoute

    private static void keyRoute(ParityExport.Json out) {
        out.key("keyRoute").open('{');
        String capture = "{\"format\":\"navee-offline-owner-v1\",\"owner_identity\":\"" + ID + "\",\"captured_at_utc\":\"2026-11-01T00:00:00Z\"}";
        String[] texts = {null, "", capture, capture.replace("\":\"navee", "\" : \"navee").replace("utc\":", "utc\"\t:\n"),
            "{\"format\":\"navee-offline-owner-v1\",\"owner_identity\":\"" + ID + "\"}", "{\"captured_at_utc\":\"x\"}",
            "{\"format\":\"navee-offline-owner-v2\",\"captured_at_utc\":\"x\"}", "{\"FORMAT\":\"navee-offline-owner-v1\",\"captured_at_utc\":\"x\"}",
            "{\"format\":\"navee-offline-owner-v1\",\"captured_at_utc\": 5}", "\"format\":\"navee-offline-owner-v1\"\"captured_at_utc\":\"",
            "format: navee-offline-owner-v1\ncaptured_at_utc: x", "\"format\"\u00a0:\"navee-offline-owner-v1\" \"captured_at_utc\":\"",
            "\"format\"\"format\":\"navee-offline-owner-v1\"\"captured_at_utc\"\"captured_at_utc\":\"", ID, "86 00 12 34 56 78"};
        out.key("ofFile").open('[');
        for (String helper : new String[]{null, "", KeyRoute.CHROME_USB, KeyRoute.DESKTOP_HELPER, KeyRoute.HELPER_FILE, KeyRoute.TYPED, "x"})
            for (String text : texts) {
                out.open('{').key("helper"); if (helper == null) out.nul(); else out.str(helper);
                out.key("text"); if (text == null) out.nul(); else out.str(text);
                out.key("route").str(KeyRoute.ofFile(helper, text)).close('}');
            }
        out.close(']');
        String[] words = {null, "", "made", "typed", "shizuku", "chrome_usb", "desktop_helper", "helper_file", "setup_file", "unknown",
            "account_id", "MADE", "future_route", "a", "abcdefghijklmnopqrstuvwxyzabcdef", "abcdefghijklmnopqrstuvwxyzabcdefg", "made ", "ma-de", "é", "x1"};
        out.key("words").open('[');
        for (String w : words) {
            out.open('{').key("word"); if (w == null) out.nul(); else out.str(w);
            out.key("known").str(KeyRoute.known(w)).key("kept").str(KeyRoute.kept(w)).key("saved").str(KeyRoute.saved(w)).close('}');
        }
        out.close(']');
        String[] records = {null, NewOwnerKey.MADE, NewOwnerKey.OFFERED, MAC, ""};
        out.key("made").open('[');
        for (String w : words) for (String record : records) for (boolean saved : new boolean[]{false, true}) {
            out.open('{').key("word"); if (w == null) out.nul(); else out.str(w);
            out.key("record"); if (record == null) out.nul(); else out.str(record);
            out.key("addressSaved").bool(saved).key("reported").str(KeyRoute.reported(w, record))
                    .key("madeKey").str(KeyRoute.madeKey(w, record, saved)).close('}');
        }
        out.close(']');
        out.close('}');
    }

    // ------------------------------------------------------------------ setup's ways (2.0.8, #994)

    /**
     * SetupWays: the ranking for every combination of build, answers (each question's words, no answer and a word Volt
     * doesn't know), ticks, Android version and a refused made key; which questions are asked; the report's words; and
     * ConnectionReport's route groups.
     */
    private static void setupWays(ParityExport.Json out) {
        out.key("setupWays").open('{');
        String[] haves = {SetupWays.HAVE_YES, SetupWays.HAVE_NO, null, "maybe"};
        String[] navees = {SetupWays.NAVEE_KEEP, SetupWays.NAVEE_VOLT_ONLY, SetupWays.NAVEE_NOT_SURE, null, "Volt_only"};
        boolean[] tf = {false, true};
        out.key("rank").open('[');
        for (SetupWays.Build build : SetupWays.Build.values()) for (String have : haves) for (String navee : navees)
            for (boolean computer : tf) for (boolean cable : tf) for (boolean android11 : tf) for (boolean refused : tf) {
                SetupWays.Ranking r = SetupWays.rank(build, have, navee, computer, cable, android11, refused);
                out.open('{').key("build").str(build.name()).key("have"); opt(out, have);
                out.key("navee"); opt(out, navee);
                out.key("computer").bool(computer).key("cable").bool(cable).key("android11").bool(android11).key("refused").bool(refused);
                out.key("best"); ways(out, r.best);
                out.key("other"); ways(out, r.other);
                out.key("warning").bool(r.removeFromNaveeFirst).key("first").str(r.first()).close('}');
            }
        out.close(']');
        out.key("questions").open('[');
        for (String have : haves) for (String navee : navees) {
            out.open('{').key("have"); opt(out, have);
            out.key("navee"); opt(out, navee);
            out.key("asksNavee").bool(SetupWays.asksNavee(have)).key("asksKit").bool(SetupWays.asksKit(have, navee))
                    .key("keepsNavee").str(SetupWays.keepsNavee(have, navee)).close('}');
        }
        out.close(']');
        String[] words = {null, "", "webadb", "shizuku", "capture", "new_key", "restore", "backup", "identity", "account", "none",
            "new_key_refused", "account_refused", "owner_rejected", "yes", "no", "not_sure", "not_asked", "NONE", "Account", "x"};
        out.key("words").open('[');
        for (String w : words) {
            out.open('{').key("word"); opt(out, w);
            out.key("way").str(SetupWays.way(w)).key("shown").str(SetupWays.shown(w)).key("tag").str(w == null ? "" : SetupWays.tag(w))
                    .key("group").str(ConnectionReport.routeGroup(w)).close('}');
        }
        out.close(']');
        out.key("routeGroups").open('[');
        for (String route : KeyRoute.ROUTES) out.open('{').key("route").str(route).key("group").str(ConnectionReport.routeGroup(route)).close('}');
        out.close(']');
        out.key("report").open('[');
        for (String way : new String[]{null, "new_key", "unknown", "account"}) for (String keeps : new String[]{null, "yes", "no", "not_sure", "not_asked", "maybe"})
            for (String shown : new String[]{null, "none", "new_key_refused", "account_refused", "owner_rejected", "OWNER_REJECTED"}) {
                out.open('{').key("way"); opt(out, way);
                out.key("keeps"); opt(out, keeps);
                out.key("shown"); opt(out, shown);
                out.key("report").open('{');
                for (Map.Entry<String, Object> e : SetupWays.report(way, keeps, shown).entrySet()) {
                    out.key(e.getKey());
                    if (e.getValue() instanceof Boolean) out.bool((Boolean) e.getValue()); else out.str(String.valueOf(e.getValue()));
                }
                out.close('}').close('}');
            }
        out.close(']');
        out.close('}');
    }

    private static void ways(ParityExport.Json out, List<SetupWays.Way> ways) {
        out.open('[');
        for (SetupWays.Way w : ways) out.open('{').key("route").str(w.route).key("detail").str(w.detail.name()).key("available").bool(w.available()).close('}');
        out.close(']');
    }

    // ------------------------------------------------------------------ a new key

    /** A Random whose nextBytes returns the script (the brief's scripted sources). */
    private static final class Scripted extends Random {
        private static final long serialVersionUID = 1L;
        private final byte[] bytes;
        Scripted(byte[] bytes) { this.bytes = bytes; }
        @Override public void nextBytes(byte[] into) { System.arraycopy(bytes, 0, into, 0, into.length); }
    }

    /** Android's SharedPreferences for the records, with scripted write failures (true: the next write fails). */
    private static final class Records implements NewOwnerKey.Records {
        final Map<String, String> memory = new LinkedHashMap<String, String>(), disk = new LinkedHashMap<String, String>();
        final List<Integer> failures = new ArrayList<Integer>(); // per write: 0 ok, 1 commit false, 2 throws
        int writes;
        @Override public String get(String key) { return memory.get(key); }
        @Override public boolean write(String key, String value) {
            int mode = writes < failures.size() ? failures.get(writes) : 0;
            writes++;
            if (value == null) memory.remove(key); else memory.put(key, value);
            if (mode == 2) throw new IllegalStateException("disk");
            if (mode == 1) return false;
            if (value == null) disk.remove(key); else disk.put(key, value);
            return true;
        }
    }

    private static void newKey(ParityExport.Json out) {
        out.key("newKey").open('{');
        out.key("generated").open('[');
        List<byte[]> scripts = new ArrayList<byte[]>();
        scripts.add(new byte[5]);
        scripts.add(new byte[]{-1, -1, -1, -1, -1});
        scripts.add(new byte[]{1, 2, 3, 4, 5});
        scripts.add(new byte[]{(byte) 0x88, (byte) 0x88, (byte) 0x88, (byte) 0x88, (byte) 0x88});
        scripts.add(new byte[]{0x7f, (byte) 0x80, 0, (byte) 0xff, 0x0a});
        for (int seed = 0; seed < 40; seed++) { byte[] b = new byte[5]; new Random(seed).nextBytes(b); scripts.add(b); }
        for (byte[] rest : scripts) out.open('{').key("rest").str(Protocol.hex(rest)).key("key").str(NewOwnerKey.generate(new Scripted(rest))).close('}');
        out.close(']');
        out.key("removable").open('[');
        for (boolean offered : new boolean[]{false, true}) for (boolean accepted : new boolean[]{false, true})
            out.open('{').key("offered").bool(offered).key("accepted").bool(accepted).key("removable").bool(NewOwnerKey.removable(offered, accepted)).close('}');
        out.close(']');
        String[] records = {null, NewOwnerKey.MADE, NewOwnerKey.OFFERED, MAC, MAC_LOWER, OTHER_MAC, "", "Made"};
        String[] macs = {null, "", MAC, MAC_LOWER, OTHER_MAC};
        out.key("offer").open('[');
        for (String record : records) for (String saved : macs) for (String address : macs) {
            out.open('{').key("record"); opt(out, record); out.key("savedMac"); opt(out, saved); out.key("address"); opt(out, address);
            out.key("offer").str(NewOwnerKey.offer(record, saved, address).name()).close('}');
        }
        out.close(']');
        out.key("afterRefusal").open('[');
        for (String record : records) for (String address : macs) {
            out.open('{').key("record"); opt(out, record); out.key("address"); opt(out, address);
            out.key("after"); opt(out, NewOwnerKey.afterRefusal(record, address));
            out.key("offered").bool(NewOwnerKey.offered(record)).key("tie").str(NewOwnerKey.tie(record)).close('}');
        }
        out.close(']');
        out.key("merged").open('[');
        for (String here : records) for (String incoming : records) {
            out.open('{').key("here"); opt(out, here); out.key("incoming"); opt(out, incoming);
            out.key("merged"); opt(out, NewOwnerKey.merged(here, incoming)); out.close('}');
        }
        out.close(']');
        // The record's writes: scripts of recordNew, offerTo and refusedBy with scripted write failures, the result and
        // what memory and the disk hold after each step.
        out.key("records").open('[');
        Random random = new Random(27);
        String[] ops = {"recordNew", "offerTo", "refusedBy"};
        for (int s = 0; s < 60; s++) {
            Records r = new Records();
            int steps = 3 + random.nextInt(8);
            for (int i = 0; i < 40; i++) r.failures.add(random.nextInt(5) == 0 ? 1 + random.nextInt(2) : 0);
            out.open('{').key("failures").open('[');
            for (int f : r.failures) out.num(f);
            out.close(']').key("steps").open('[');
            for (int i = 0; i < steps; i++) {
                String op = i == 0 && s % 2 == 0 ? "recordNew" : ops[random.nextInt(3)];
                String savedMac = random.nextInt(6) == 0 ? MAC : "";
                String address = macs[random.nextInt(macs.length)];
                String result;
                if (op.equals("recordNew")) result = String.valueOf(NewOwnerKey.recordNew(r, "p1"));
                else if (op.equals("offerTo")) result = NewOwnerKey.offerTo(r, "p1", savedMac, address).name();
                else result = String.valueOf(NewOwnerKey.refusedBy(r, "p1", address));
                out.open('{').key("op").str(op).key("savedMac").str(savedMac).key("address"); opt(out, address);
                out.key("result").str(result).key("memory"); opt(out, r.memory.get(NewOwnerKey.key("p1")));
                out.key("disk"); opt(out, r.disk.get(NewOwnerKey.key("p1"))); out.key("writes").num(r.writes).close('}');
            }
            out.close(']').close('}');
        }
        out.close(']');
        // offerToAll (#989 F03): a made key's and a typed key's records on one profile, every pair of records, saved
        // address and address, with no write failing, the first failing (false), or the second throwing; the result and
        // what each store's memory and disk hold after.
        out.key("offerToAll").open('[');
        String[] pair = {null, NewOwnerKey.MADE, NewOwnerKey.OFFERED, MAC, OTHER_MAC};
        String[] addresses = {null, "", MAC, MAC_LOWER, OTHER_MAC};
        int[][] faults = {{}, {1}, {0, 2}};
        for (String first : pair) for (String second : pair) for (String saved : new String[]{"", MAC}) for (String address : addresses)
            for (int[] fault : faults) {
                Records one = new Records(), two = new Records();
                if (first != null) { one.memory.put(NewOwnerKey.key("p1"), first); one.disk.put(NewOwnerKey.key("p1"), first); }
                if (second != null) { two.memory.put(NewOwnerKey.key("p1"), second); two.disk.put(NewOwnerKey.key("p1"), second); }
                // The faults script every write in order, across both stores.
                Records[] stores = {one, two};
                int[] count = {0};
                List<NewOwnerKey.Records> list = new ArrayList<NewOwnerKey.Records>();
                for (Records r : stores) list.add(new NewOwnerKey.Records() {
                    @Override public String get(String key) { return r.get(key); }
                    @Override public boolean write(String key, String value) {
                        int mode = count[0] < fault.length ? fault[count[0]] : 0;
                        count[0]++;
                        r.failures.clear(); r.failures.add(mode); r.writes = 0;
                        return r.write(key, value);
                    }
                });
                String result = NewOwnerKey.offerToAll(list, "p1", saved, address).name();
                out.open('{').key("first"); opt(out, first); out.key("second"); opt(out, second); out.key("savedMac").str(saved);
                out.key("address"); opt(out, address);
                out.key("faults").open('['); for (int f : fault) out.num(f); out.close(']');
                out.key("result").str(result);
                for (int n = 0; n < 2; n++) {
                    out.key("memory" + n); opt(out, stores[n].memory.get(NewOwnerKey.key("p1")));
                    out.key("disk" + n); opt(out, stores[n].disk.get(NewOwnerKey.key("p1")));
                }
                out.key("writes").num(count[0]).close('}');
            }
        out.close(']');
        out.key("gate").open('[');
        for (boolean ready : new boolean[]{false, true}) for (boolean ticked : new boolean[]{false, true})
            out.open('{').key("storeReady").bool(ready).key("ticked").bool(ticked).key("enabled").bool(NewKeyGate.continueEnabled(ready, ticked)).close('}');
        out.close(']');
        out.close('}');
    }

    // ------------------------------------------------------------------ MadeKeyPrompt

    private static void madeKeyPrompt(ParityExport.Json out) {
        out.key("madeKeyPrompt").open('{');
        String[] ids = {null, "", "p1", "p2"};
        String[] identities = {null, "", KEY, KEY.toLowerCase(), "886B33AF01C", "886B33AF01C2D", "886B33AF01CG", "\uFF18" + "86B33AF01C2",
            "000000000000", "FFFFFFFFFFFF", " 886B33AF01C"};
        String[] macs = {null, "", MAC};
        out.key("due").open('[');
        for (boolean made : new boolean[]{false, true}) for (String id : ids) for (String identity : identities) for (String mac : macs)
            for (String shown : ids) {
                out.open('{').key("madeHere").bool(made).key("profileId"); opt(out, id); out.key("identity"); opt(out, identity);
                out.key("savedMac"); opt(out, mac); out.key("shownFor"); opt(out, shown);
                out.key("due").bool(MadeKeyPrompt.due(made, id, identity, mac, shown));
                out.key("dueOnHome").bool(MadeKeyPrompt.dueOnHome(shown, id, made, identity, mac)).close('}');
            }
        out.close(']');
        out.key("mayBeOwed").open('[');
        for (boolean route : new boolean[]{false, true}) for (String gen : ids) for (String shown : ids) for (boolean dismissed : new boolean[]{false, true})
            {
                out.open('{').key("newKeyRoute").bool(route).key("generatedId"); opt(out, gen); out.key("shownFor"); opt(out, shown);
                out.key("dismissedHere").bool(dismissed).key("owed").bool(MadeKeyPrompt.mayBeOwed(route, gen, shown, dismissed)).close('}');
            }
        out.close(']');
        long[] waits = {Long.MIN_VALUE, -5000, -1, 0, 1, 3999, 4000, 4001, 60000, Long.MAX_VALUE};
        out.key("home").open('[');
        for (boolean loaded : new boolean[]{false, true}) for (boolean due : new boolean[]{false, true}) for (boolean owed : new boolean[]{false, true})
            for (long waited : waits)
                out.open('{').key("profileLoaded").bool(loaded).key("due").bool(due).key("mayBeOwed").bool(owed).key("waitedMs").str(Long.toString(waited))
                        .key("home").num(MadeKeyPrompt.home(loaded, due, owed, waited)).close('}');
        out.close(']');
        out.key("owedStale").open('[');
        for (boolean exists : new boolean[]{false, true}) for (boolean made : new boolean[]{false, true})
            out.open('{').key("profileExists").bool(exists).key("madeKey").bool(made).key("stale").bool(MadeKeyPrompt.owedStale(exists, made)).close('}');
        out.close(']');
        // The wait before Done over scripted clocks: every 250 ms from before the popup to past the wait, the edges, and
        // a backup saved at each point.
        List<Long> elapsed = new ArrayList<Long>(Arrays.asList(Long.MIN_VALUE, -1000L, -1L, 0L, 1L, 998L, 999L, 1000L, 1001L, 8999L, 9000L, 9001L,
                9998L, 9999L, 10000L, 10001L, 86_400_000L, Long.MAX_VALUE));
        for (long t = -500; t <= 11_000; t += 250) elapsed.add(t);
        out.key("wait").open('[');
        for (long t : elapsed) for (boolean backup : new boolean[]{false, true})
            out.open('{').key("elapsedMs").str(Long.toString(t)).key("backupSaved").bool(backup).key("secondsLeft").num(MadeKeyPrompt.secondsLeft(t))
                    .key("done").bool(MadeKeyPrompt.doneEnabled(t, backup)).close('}');
        out.close(']');
        out.key("rows").open('[');
        for (String identity : identities) {
            out.open('{').key("identity"); opt(out, identity);
            out.key("oneRow").str(MadeKeyPrompt.oneRow(identity)).key("twoRows").str(MadeKeyPrompt.twoRows(identity).replace(System.lineSeparator(), "\n"))
                    .key("firstRow").str(MadeKeyPrompt.firstRow(identity)).key("spoken").str(MadeKeyPrompt.spoken(identity)).close('}');
        }
        out.close(']');
        out.key("constants").open('{').key("shown").str(MadeKeyPrompt.SHOWN).key("owed").str(MadeKeyPrompt.OWED)
                .key("waitSeconds").num(MadeKeyPrompt.WAIT_SECONDS).key("homeWaitMs").num(MadeKeyPrompt.HOME_WAIT_MS).close('}');
        out.close('}');
    }

    // ------------------------------------------------------------------ Find it nearby

    private static void findNearby(ParityExport.Json out) {
        out.key("findNearby").open('{');
        String[] macs = {null, "", MAC, MAC_LOWER, OTHER_MAC};
        String[] serials = {null, "", SERIAL};
        out.key("eligible").open('[');
        for (String mac : macs) for (String serial : serials) {
            out.open('{').key("savedMac"); opt(out, mac); out.key("savedSerial"); opt(out, serial);
            out.key("eligible").bool(FindNearby.eligible(mac, serial)).key("row").bool(FindNearby.offerRow(mac, serial)).key("home").open('[');
            for (int bits = 0; bits < 64; bits++) {
                boolean[] b = bits(bits, 6);
                out.bool(FindNearby.offerHome(mac, serial, b[0], b[1], b[2], b[3], b[4], b[5]));
            }
            out.close(']').key("stillWanted").open('[');
            for (String tapped : new String[]{null, "p1", "p2"}) for (int bits = 0; bits < 16; bits++) {
                boolean[] b = bits(bits, 4);
                out.bool(FindNearby.homeFindStillWanted(tapped, "p1", mac, serial, b[0], b[1], b[2], b[3]));
            }
            out.close(']').close('}');
        }
        out.close(']');
        out.key("counts").open('[');
        for (ConnectionEventLog.Reason reason : ConnectionEventLog.Reason.values()) for (boolean never : new boolean[]{false, true})
            out.open('{').key("reason").str(reasonName(reason)).key("neverConnected").bool(never).key("counts").bool(FindNearby.counts(reason, never)).close('}');
        out.close(']');
        String[] picks = {null, "", MAC, MAC_LOWER, OTHER_MAC};
        out.key("connect").open('[');
        for (String saved : macs) for (String picked : picks) for (String confirmed : new String[]{null, "", OTHER_MAC, MAC, "aa:bb:cc:dd:ee:02"}) {
            out.open('{').key("savedMac"); opt(out, saved); out.key("picked"); opt(out, picked); out.key("confirmedFind"); opt(out, confirmed);
            out.key("ordinary").bool(FindNearby.ordinaryConnect(saved, picked)).key("may").bool(FindNearby.mayConnect(saved, picked, confirmed)).close('}');
        }
        out.close(']');
        out.key("pick").open('[');
        for (String saved : macs) for (String serial : serials) for (String picked : picks) for (int bits = 0; bits < 4; bits++) {
            boolean elsewhere = (bits & 1) != 0, confirmed = (bits & 2) != 0;
            out.open('{').key("savedMac"); opt(out, saved); out.key("savedSerial"); opt(out, serial); out.key("picked"); opt(out, picked);
            out.key("savedElsewhere").bool(elsewhere).key("confirmed").bool(confirmed)
                    .key("step").str(FindNearby.pick(saved, serial, picked, elsewhere, confirmed).name()).close('}');
        }
        out.close(']');
        out.key("serial").open('[');
        for (String saved : new String[]{null, "", SERIAL, SERIAL.toLowerCase()}) for (String received : new String[]{null, "", SERIAL, OTHER_SERIAL, SERIAL.toLowerCase(), SERIAL + " "}) {
            out.open('{').key("saved"); opt(out, saved); out.key("received"); opt(out, received);
            out.key("serial").str(FindNearby.serial(saved, received).name()).close('}');
        }
        out.close(']');
        out.key("unreadable").open('[');
        for (int error : new int[]{0, 1, 255}) for (int length = 0; length <= 20; length++)
            out.open('{').key("error").num(error).key("length").num(length).key("unreadable").bool(FindNearby.serialUnreadable(error, length)).close('}');
        out.close(']');
        out.key("signal").open('[');
        for (int rssi = -127; rssi <= 20; rssi++) out.num(FindNearby.signalRank(rssi));
        out.close(']');
        String[] pids = {null, "", "2", "253", "2538", "25382", "25462", "2346", "23452", "99999", "x2538", "65535"};
        out.key("models").open('[');
        for (String pid : pids) for (int marker : new int[]{-1, 0, 5})
            for (String serial : new String[]{null, "", SERIAL, "N23450000US123456", "bad"}) {
                out.open('{').key("pid"); opt(out, pid); out.key("marker").num(marker); out.key("serial"); opt(out, serial);
                out.key("modelId"); opt(out, FindNearby.modelId(pid, marker)); out.key("family").str(FindNearby.family(pid));
                out.key("capture").bool(FindNearby.captureModelId(pid, marker, serial));
                out.key("live").str(FindNearby.liveModelId(pid, marker, serial, "25382"));
                out.key("liveNoSaved").str(FindNearby.liveModelId(pid, marker, serial, null));
                DeviceDescriptor d = DeviceDescriptor.of(serial, pid, pid == null || pid.isEmpty() ? 0 : 1, null, false, DeviceDescriptor.Transport.STANDARD, 0);
                out.key("savedFamily").str(FindNearby.family(d)).key("sameModel").open('[');
                for (String family : new String[]{null, "", "2538", "2546"}) out.bool(FindNearby.sameModel(family, pid));
                out.close(']').close('}');
            }
        out.close(']');
        // The sheet over random scans.
        out.key("sheets").open('[');
        Random random = new Random(487);
        String[] sheetMacs = {MAC, MAC_LOWER, OTHER_MAC, "AA:BB:CC:DD:EE:03", "AA:BB:CC:DD:EE:04", "AA:BB:CC:DD:EE:05", null};
        String[] sheetPids = {null, "", "25382", "25462", "2538", "2546", "23452"};
        for (int s = 0; s < 80; s++) {
            List<FindNearby.Heard> heard = new ArrayList<FindNearby.Heard>();
            int n = random.nextInt(9);
            for (int i = 0; i < n; i++) {
                if (random.nextInt(15) == 0) { heard.add(null); continue; }
                heard.add(new FindNearby.Heard(sheetMacs[random.nextInt(sheetMacs.length)], -100 + random.nextInt(70),
                        sheetPids[random.nextInt(sheetPids.length)], random.nextInt(4) == 0));
            }
            String saved = new String[]{null, "", MAC, MAC_LOWER}[random.nextInt(4)];
            String family = new String[]{null, "", "2538", "2546"}[random.nextInt(4)];
            FindNearby.Sheet sheet = FindNearby.sheet(heard, saved, family);
            out.open('{').key("heard").open('[');
            for (FindNearby.Heard h : heard) heardJson(out, h);
            out.close(']').key("savedMac"); opt(out, saved); out.key("family"); opt(out, family);
            out.key("shown").open('[');
            for (FindNearby.Heard h : sheet.shown) out.num(heard.indexOf(h));
            out.close(']').key("hidden").num(sheet.hidden).key("preselected"); opt(out, sheet.preselected); out.close('}');
        }
        out.close(']');
        timeouts(out);
        flows(out);
        out.close('}');
    }

    private static void heardJson(ParityExport.Json out, FindNearby.Heard h) {
        if (h == null) { out.nul(); return; }
        out.open('{').key("mac"); opt(out, h.mac); out.key("rssi").num(h.rssi).key("pid"); opt(out, h.pid);
        out.key("savedElsewhere").bool(h.savedElsewhere).close('}');
    }

    /** The timeout tally over scripted runs: every operation, then what it says for each profile. */
    private static void timeouts(ParityExport.Json out) {
        out.key("timeouts").open('[');
        Random random = new Random(621);
        String[] ids = {null, "", "p1", "p2"};
        String[] macs = {null, "", MAC, MAC_LOWER, OTHER_MAC};
        ConnectionEventLog.Reason[] reasons = {ConnectionEventLog.Reason.CONNECT_TIMEOUT, ConnectionEventLog.Reason.CONNECT_FAILED,
            ConnectionEventLog.Reason.NATIVE_DISCONNECT, ConnectionEventLog.Reason.WRITE_FAILED, ConnectionEventLog.Reason.ADAPTER_OFF};
        for (int s = 0; s < 40; s++) {
            FindNearby.Timeouts t = new FindNearby.Timeouts();
            out.open('[');
            int steps = 10 + random.nextInt(30);
            for (int i = 0; i < steps; i++) {
                int op = random.nextInt(10);
                String id = ids[random.nextInt(ids.length) == 0 ? 0 : 2 + random.nextInt(2)];
                out.open('{');
                if (op < 2) { t.attempt(id); out.key("op").str("attempt").key("id"); opt(out, id); }
                else if (op == 2) { t.active(id); out.key("op").str("active").key("id"); opt(out, id); }
                else if (op == 3) { boolean shown = random.nextInt(3) != 0; t.home(shown); out.key("op").str("home").key("shown").bool(shown); }
                else if (op == 4) { t.connected(); out.key("op").str("connected"); }
                else {
                    String attempt = macs[random.nextInt(macs.length)], saved = random.nextInt(5) == 0 ? macs[random.nextInt(macs.length)] : MAC;
                    ConnectionEventLog.Reason reason = reasons[random.nextInt(reasons.length)];
                    boolean never = random.nextBoolean();
                    t.failed(id, attempt, saved, reason, never);
                    out.key("op").str("failed").key("id"); opt(out, id); out.key("attemptMac"); opt(out, attempt); out.key("savedMac"); opt(out, saved);
                    out.key("reason").str(reasonName(reason)).key("neverConnected").bool(never);
                }
                out.key("after").open('[');
                for (String q : new String[]{"p1", "p2", "", null}) out.num(t.count(q)).num(t.homeCount(q)).bool(t.stuck(q)).bool(t.stuckOnHome(q));
                out.close(']').close('}');
            }
            out.close(']');
        }
        out.close(']');
    }

    /**
     * A find from pick to saved address, as BleController composes FindNearby's rules: the pick (REFUSE and ASK send
     * nothing), the owner check with the profile's key, the 0x74 reply (findSerialRefused: unreadable, then the serial
     * as BleController reads it from the reply), and whether remember() saves the new address: only on MATCH.
     */
    private static void flows(ParityExport.Json out) {
        out.key("flows").open('[');
        byte[][] replies = {null, serialReply(0, SERIAL), serialReply(0, OTHER_SERIAL), serialReply(1, SERIAL), serialReply(0, SERIAL.substring(0, 16)),
            serialReply(0, SERIAL + "XY"), serialReply(0, " " + SERIAL.substring(1)), serialReply(0, SERIAL.substring(0, 16) + "\u0000"),
            serialReply(0, SERIAL.toLowerCase()), serialReply(0, "\u0000" + SERIAL.substring(0, 16)), serialReply(0, SERIAL.substring(0, 16) + "\u00e9"),
            {0}};
        for (String serial : new String[]{null, "", SERIAL}) for (String picked : new String[]{null, MAC_LOWER, OTHER_MAC})
            for (int bits = 0; bits < 4; bits++) for (int owner = 0; owner < 3; owner++) for (byte[] reply : replies) {
                boolean elsewhere = (bits & 1) != 0, confirmed = (bits & 2) != 0;
                FindNearby.Step step = FindNearby.pick(MAC, serial, picked, elsewhere, confirmed);
                String outcome, received = null;
                boolean sendsKey = step == FindNearby.Step.CONNECT || step == FindNearby.Step.FIND, saves = false;
                if (!sendsKey) outcome = step.name();
                else if (step == FindNearby.Step.CONNECT) outcome = "ORDINARY";
                else if (owner == 0) outcome = "OWNER_REFUSED";
                else if (owner == 1 || reply == null) outcome = "UNCHECKED";
                else {
                    Protocol.Frame f = Protocol.parse(notification(0x74, reply));
                    if (FindNearby.serialUnreadable(f.error(), f.data.length)) outcome = "UNCHECKED";
                    else {
                        received = new String(Arrays.copyOfRange(f.data, 1, Math.min(18, f.data.length)), StandardCharsets.US_ASCII)
                                .replace(String.valueOf((char) 0), "").trim();
                        FindNearby.Serial verdict = FindNearby.serial(serial, received);
                        outcome = verdict.name();
                        saves = verdict == FindNearby.Serial.MATCH;
                    }
                }
                out.open('{').key("savedSerial"); opt(out, serial); out.key("picked"); opt(out, picked);
                out.key("savedElsewhere").bool(elsewhere).key("confirmed").bool(confirmed).key("ownerCheck").num(owner)
                        .key("reply"); opt(out, reply == null ? null : Protocol.hex(reply));
                out.key("step").str(step.name()).key("sendsKey").bool(sendsKey).key("received"); opt(out, received);
                out.key("outcome").str(outcome).key("savesAddress").bool(saves).close('}');
            }
        out.close(']');
    }

    private static byte[] serialReply(int status, String serial) {
        byte[] text = serial.getBytes(StandardCharsets.ISO_8859_1);
        byte[] data = new byte[text.length + 1];
        data[0] = (byte) status;
        System.arraycopy(text, 0, data, 1, text.length);
        return data;
    }

    // ------------------------------------------------------------------ proximity

    private static void proximity(ParityExport.Json out) {
        out.key("proximity").open('{');
        MutationGate.Request request = new MutationGate.Request(MutationGate.Kind.PROXIMITY, ProximityFollowUp.KEY, 1, MutationGate.Origin.USER);
        out.key("judge").open('[');
        long[] nows = {-1, 0, 999, 1000, 30_000, 61_000, 61_001, 70_000};
        for (String serial : new String[]{null, "", SERIAL}) for (int target = 0; target <= 1; target++) {
            ProximityFollowUp.Recheck r = ProximityFollowUp.afterDrop(ProximityFollowUp.KEY, true, false, true, "p1", serial, request, target, true, 500, 1000, null);
            for (String profile : new String[]{null, "", "p1", "p2"}) for (String now : new String[]{null, "", SERIAL, OTHER_SERIAL})
                for (Integer read : new Integer[]{null, 0, 1, 2}) for (long t : nows) {
                    ProximityFollowUp.Verdict v = r.judge(profile, now, read, t);
                    out.open('{').key("serial"); opt(out, serial); out.key("target").num(target).key("profile"); opt(out, profile);
                    out.key("nowSerial"); opt(out, now); out.key("read"); if (read == null) out.nul(); else out.num(read);
                    out.key("nowMs").num(t).key("expired").bool(r.expired(t)).key("verdict").str(v.name()).close('}');
                }
        }
        out.close(']');
        out.key("verdicts").open('[');
        for (int target = 0; target <= 1; target++) for (ProximityFollowUp.Verdict v : ProximityFollowUp.Verdict.values())
            for (Integer read : new Integer[]{null, 0, 1}) {
                ProximityFollowUp.Recheck r = ProximityFollowUp.afterDrop(ProximityFollowUp.KEY, true, false, true, "p1", SERIAL, request, target, false, 0, 0, null);
                CommandLog.Outcome o = r.outcome(v);
                out.open('{').key("target").num(target).key("verdict").str(v.name()).key("read"); if (read == null) out.nul(); else out.num(read);
                out.key("result"); opt(out, r.result(v, read)); out.key("notice"); opt(out, r.notice(v));
                out.key("outcome"); opt(out, o == null ? null : o.name()); out.key("success").bool(r.success(v)).close('}');
            }
        out.close(']');
        out.key("afterDrop").open('[');
        for (String key : new String[]{null, ProximityFollowUp.KEY, "pin", "lock"}) for (int bits = 0; bits < 8; bits++)
            for (String profile : new String[]{null, "", "p1"}) for (boolean hasRequest : new boolean[]{false, true}) {
                boolean[] b = bits(bits, 3);
                ProximityFollowUp.Recheck r = ProximityFollowUp.afterDrop(key, b[0], b[1], b[2], profile, SERIAL, hasRequest ? request : null, 1, true, 100, 200, null);
                out.open('{').key("key"); opt(out, key); out.key("sent").bool(b[0]).key("guided").bool(b[1]).key("reconnect").bool(b[2]);
                out.key("profile"); opt(out, profile); out.key("request").bool(hasRequest).key("recheck").bool(r != null);
                out.key("unconfirmed").bool(ProximityFollowUp.unconfirmedOnDrop(key, b[0], b[1]));
                if (r != null) out.key("droppedMs").num(r.droppedMs).key("sentMs").num(r.sentMs);
                out.close('}');
            }
        out.close(']');
        out.key("closed").open('[');
        for (String key : new String[]{null, ProximityFollowUp.KEY, "pin"}) for (int bits = 0; bits < 16; bits++) {
            boolean[] b = bits(bits, 4);
            out.open('{').key("key"); opt(out, key); out.key("sent").bool(b[0]).key("guided").bool(b[1]).key("reconnecting").bool(b[2]).key("nativeDrop").bool(b[3]);
            out.key("result").str(ProximityFollowUp.closedResult(key, b[0], b[1], b[2], b[3])).key("notices").open('[');
            for (int more = 0; more < 4; more++) {
                boolean[] m = bits(more, 2);
                out.str(ProximityFollowUp.dropNotice("Send failed", m[0], key, b[0], b[1], b[2], b[3], m[1]));
            }
            out.close(']').close('}');
        }
        out.close(']');
        out.key("rows").open('[');
        for (Integer prox : new Integer[]{null, 0, 1}) for (int bits = 0; bits < 32; bits++) {
            boolean[] b = bits(bits, 5);
            out.open('{').key("proximity"); if (prox == null) out.nul(); else out.num(prox);
            out.key("bits").num(bits).key("note"); opt(out, ProximityFollowUp.sectionNote(b[0], b[1], prox, b[2], b[3], b[4]));
            out.key("switch").bool(ProximityFollowUp.switchEnabled(b[0], b[1], prox, b[2], b[3]));
            out.key("pair").bool(ProximityFollowUp.pairEnabled(b[0], b[1], b[2], b[3], prox));
            out.key("pairingEnded").str(ProximityFollowUp.pairingEndedNotice(b[0], prox));
            out.key("paired").str(ProximityFollowUp.pairedNotice(prox));
            out.key("pinReadFirst").bool(ProximityFollowUp.pinReadFirst(prox == null ? 2 : prox, b[0])).close('}');
        }
        out.close(']');
        // Scripted rechecks: a change sent at a time, a drop, a reconnect and its first status read.
        out.key("scripts").open('[');
        Random random = new Random(61);
        for (int s = 0; s < 120; s++) {
            long sent = random.nextInt(100_000), drop = sent + random.nextInt(5000);
            boolean ack = random.nextBoolean(), reconnect = random.nextInt(5) != 0, guided = random.nextInt(8) == 0;
            int target = random.nextInt(2);
            ProximityFollowUp.Recheck r = ProximityFollowUp.afterDrop(ProximityFollowUp.KEY, true, guided, reconnect, "p1", SERIAL, request, target, ack, sent, drop, null);
            long readAt = drop + (random.nextInt(4) == 0 ? -random.nextInt(10) : random.nextInt(80_000));
            String profile = random.nextInt(6) == 0 ? "p2" : "p1";
            String serial = random.nextInt(6) == 0 ? OTHER_SERIAL : SERIAL;
            Integer read = random.nextInt(5) == 0 ? null : random.nextInt(2);
            out.open('{').key("sentMs").num(sent).key("dropMs").num(drop).key("ack").bool(ack).key("reconnect").bool(reconnect).key("guided").bool(guided)
                    .key("target").num(target).key("readAtMs").num(readAt).key("profile").str(profile).key("serial").str(serial)
                    .key("read"); if (read == null) out.nul(); else out.num(read);
            out.key("recheck").bool(r != null);
            if (r != null) {
                ProximityFollowUp.Verdict v = r.judge(profile, serial, read, readAt);
                out.key("verdict").str(v.name()).key("result"); opt(out, r.result(v, read));
                out.key("success").bool(r.success(v));
            }
            out.close('}');
        }
        out.close(']');
        out.close('}');
    }

    // ------------------------------------------------------------------ release

    private static void release(ParityExport.Json out) {
        out.key("release").open('{');
        out.key("afterDrop").open('[');
        long[] after = {-1, 0, 1, 88, 999, 1000, 1001, 5000, -5000};
        for (int bits = 0; bits < 8; bits++) for (int code : new int[]{0, 8, 19, 22, 133, 62}) for (long dt : after) {
            boolean[] b = bits(bits, 3);
            OwnerRelease.Outcome o = OwnerRelease.afterDrop(b[0], b[1], b[2], code, 10_000, 10_000 + dt);
            out.open('{').key("sent").bool(b[0]).key("nativeDrop").bool(b[1]).key("adapterOn").bool(b[2]).key("code").num(code).key("afterMs").num(dt)
                    .key("outcome").str(o.name()).key("forgets").bool(OwnerRelease.forgetsProfile(o)).key("holds").bool(OwnerRelease.holds(o)).close('}');
        }
        out.close(']');
        out.key("reply").open('[');
        for (int status = 0; status < 256; status += status < 4 ? 1 : 63) out.open('{').key("status").num(status).key("outcome").str(OwnerRelease.reply(status).name()).close('}');
        out.close(']');
        out.key("unanswered").open('[').str(OwnerRelease.unanswered(false).name()).str(OwnerRelease.unanswered(true).name()).close(']');
        out.key("offered").open('[').bool(OwnerRelease.offered(0)).bool(OwnerRelease.offered(1)).bool(OwnerRelease.offered(-1)).close(']');
        out.key("cardLine").open('[');
        for (int bits = 0; bits < 4; bits++) out.bool(ReleaseHolds.cardLine((bits & 1) != 0, (bits & 2) != 0));
        out.close(']');
        // Holds over scripted runs: each ending (a reply, a refusal, nothing, the link ending quickly or late), the
        // question, Reconnect, forgetting, and relaunches that read back what was saved.
        out.key("holds").open('[');
        Random random = new Random(492);
        String[] ids = {"p1", "p2", "p3", "", null};
        for (int s = 0; s < 60; s++) {
            final List<List<String>> saved = new ArrayList<List<String>>();
            saved.add(new ArrayList<String>());
            saved.add(new ArrayList<String>());
            final int[] saves = {0};
            ReleaseHolds.Store store = new ReleaseHolds.Store() {
                @Override public void save(Set<String> held, Set<String> owed) {
                    saved.set(0, new ArrayList<String>(held)); saved.set(1, new ArrayList<String>(owed)); saves[0]++;
                }
            };
            ReleaseHolds holds = new ReleaseHolds(null, null, store);
            List<String> profiles = new ArrayList<String>(Arrays.asList("p1", "p2", "p3"));
            out.open('[');
            int steps = 8 + random.nextInt(20);
            for (int i = 0; i < steps; i++) {
                int op = random.nextInt(9);
                String id = ids[random.nextInt(ids.length)];
                out.open('{');
                if (op <= 2) {
                    // A release for id, sent or not, ended one of four ways.
                    boolean sent = random.nextInt(4) != 0;
                    int ending = random.nextInt(4);
                    OwnerRelease.Outcome o;
                    if (ending == 0) o = OwnerRelease.reply(random.nextInt(3) == 0 ? 1 : 0);
                    else if (ending == 1) o = OwnerRelease.unanswered(sent);
                    else o = OwnerRelease.afterDrop(sent, random.nextBoolean(), random.nextInt(5) != 0, new int[]{0, 8, 19, 22}[random.nextInt(4)], 0,
                            ending == 2 ? random.nextInt(1200) : 1000 + random.nextInt(9000));
                    boolean releaseSent = o == OwnerRelease.Outcome.NOT_CONFIRMED;
                    holds.ended(id, releaseSent);
                    if (OwnerRelease.forgetsProfile(o) && id != null) { profiles.remove(id); holds.end(id); }
                    out.key("op").str("release").key("id"); opt(out, id); out.key("sent").bool(sent).key("ending").num(ending).key("outcome").str(o.name());
                } else if (op == 3) { holds.asked(id); out.key("op").str("asked").key("id"); opt(out, id); }
                else if (op == 4) { holds.end(id); out.key("op").str("reconnect").key("id"); opt(out, id); }
                else if (op == 5) { if (id != null) profiles.remove(id); out.key("op").str("forget").key("id"); opt(out, id); }
                else if (op == 6) {
                    holds = new ReleaseHolds(new LinkedHashSet<String>(saved.get(0)), new LinkedHashSet<String>(saved.get(1)), store);
                    out.key("op").str("relaunch");
                } else if (op == 7) { if (id != null && !id.isEmpty() && !profiles.contains(id)) profiles.add(id); out.key("op").str("add").key("id"); opt(out, id); }
                else { holds.prune(profiles); out.key("op").str("prune"); }
                out.key("profiles").open('['); for (String p : profiles) out.str(p); out.close(']');
                out.key("owed"); opt(out, holds.owed(profiles));
                out.key("held").open('['); for (String q : new String[]{"p1", "p2", "p3", "", null}) out.bool(holds.held(q)); out.close(']');
                out.key("retries").open('['); for (String q : new String[]{"p1", "p2", "p3"}) { out.bool(holds.retries(q, false)); out.bool(holds.retries(q, true)); } out.close(']');
                out.key("savedHeld").open('['); for (String p : saved.get(0)) out.str(p); out.close(']');
                out.key("savedOwed").open('['); for (String p : saved.get(1)) out.str(p); out.close(']');
                out.key("saves").num(saves[0]).close('}');
            }
            out.close(']');
        }
        out.close(']');
        out.key("constants").open('{').key("key").str(OwnerRelease.KEY).key("cmd").num(OwnerRelease.CMD).key("quickDropMs").num(OwnerRelease.QUICK_DROP_MS)
                .key("held").str(ReleaseHolds.HELD).key("owed").str(ReleaseHolds.OWED).key("preferences").str(ReleaseHolds.PREFERENCES).close('}');
        out.close('}');
    }

    // ------------------------------------------------------------------ PIN rules

    private static void pin(ParityExport.Json out) {
        out.key("pin").open('{');
        List<byte[]> replies = new ArrayList<byte[]>();
        replies.add(new byte[]{0, 0, 1, 2, 3, 4});
        replies.add(new byte[]{0, 1, 1, 2, 3, 4});
        replies.add(new byte[]{0, 1, 9, 9, 9, 9});
        replies.add(new byte[]{0, 1, 10, 2, 3, 4});
        replies.add(new byte[]{0, 0, (byte) 0xff, (byte) 0xff, (byte) 0xff, (byte) 0xff});
        replies.add(new byte[]{0, 2, 1, 2, 3, 4});
        replies.add(new byte[]{0, 1, 1, 2, 3});
        replies.add(new byte[]{0, 1, 1, 2, 3, 4, 5});
        replies.add(new byte[]{1});
        replies.add(new byte[]{5, 1, 1, 2, 3, 4});
        replies.add(new byte[]{0});
        out.key("parse").open('[');
        for (int cmd : new int[]{0x7a, 0x70}) for (byte[] reply : replies) for (boolean owner : new boolean[]{false, true}) {
            Protocol.Frame f = Protocol.parse(notification(cmd, reply));
            out.open('{').key("cmd").num(cmd).key("data").str(Protocol.hex(reply)).key("owner").bool(owner);
            try {
                ScooterCommands.PinState p = ScooterCommands.parsePin(f, owner);
                out.key("status").num(p.status).key("enabled"); if (p.enabled == null) out.nul(); else out.bool(p.enabled);
                out.key("configured").bool(p.configured);
            } catch (IllegalArgumentException refused) { out.key("refused").str(owner ? "unexpected" : "owner"); }
            out.key("readback").open('[');
            for (String pin : new String[]{null, "1234", "9999", "1235", "123", "12345", "12a4", "\u0661234"}) for (boolean enabled : new boolean[]{false, true}) {
                try { out.bool(ScooterCommands.pinReadbackMatches(f, enabled, pin == null ? null : pin.toCharArray(), owner)); }
                catch (IllegalArgumentException refused) { out.str("owner"); }
            }
            out.close(']').close('}');
        }
        out.close(']');
        out.key("set").open('[');
        for (String digits : new String[]{null, "", "1234", "0000", "9999", "123", "12345", "12a4", " 123", "\u0661\u0662\u0663\u0664", "１２３４"})
            for (boolean owner : new boolean[]{false, true}) {
                out.open('{').key("digits"); opt(out, digits); out.key("owner").bool(owner);
                try { String built = Protocol.hex(ScooterCommands.setPin(digits, owner)); out.key("frame").str(built); }
                catch (IllegalArgumentException refused) { out.key("refused").str(T.key(((ScooterCommands.Refused) refused).msg().id())); }
                out.close('}');
            }
        out.close(']');
        out.key("enable").open('[');
        for (int bits = 0; bits < 8; bits++) {
            boolean[] b = bits(bits, 3);
            out.open('{').key("enabled").bool(b[0]).key("owner").bool(b[1]).key("known").bool(b[2]);
            try { String built = Protocol.hex(ScooterCommands.enablePin(b[0], b[1], b[2])); out.key("frame").str(built); }
            catch (IllegalArgumentException refused) { out.key("refused").str(T.key(((ScooterCommands.Refused) refused).msg().id())); }
            out.close('}');
        }
        out.close(']');
        out.key("proximity").open('[');
        for (int bits = 0; bits < 8; bits++) for (int reply = -1; reply < replies.size(); reply++) {
            boolean[] b = bits(bits, 3);
            ScooterCommands.PinState state = null;
            if (reply >= 0) {
                try { state = ScooterCommands.parsePin(Protocol.parse(notification(0x7a, replies.get(reply))), true); }
                catch (IllegalArgumentException unexpected) { continue; }
            }
            out.open('{').key("enabled").bool(b[0]).key("owner").bool(b[1]).key("bonded").bool(b[2]).key("pin").num(reply);
            try { String built = Protocol.hex(ScooterCommands.setProximity(b[0], b[1], b[2], state)); out.key("frame").str(built); }
            catch (IllegalArgumentException refused) { out.key("refused").str(T.key(((ScooterCommands.Refused) refused).msg().id())); }
            out.close('}');
        }
        out.close(']');
        out.close('}');
    }

    // ------------------------------------------------------------------ the frames

    private static void frames(ParityExport.Json out) {
        out.key("frames").open('[');
        Map<String, byte[]> frames = new LinkedHashMap<String, byte[]>();
        for (String key : new String[]{"880000000000", "88FFFFFFFFFF", KEY, NewOwnerKey.generate(new Scripted(new byte[]{1, 2, 3, 4, 5}))})
            for (int index = 0; index < Protocol.KEY_COUNT; index++) for (int role = 0; role <= 1; role++)
                frames.put("auth " + key + " " + index + " " + role, Protocol.auth(Protocol.fromHex(key), index, role));
        frames.put("release", Protocol.ownerRelease());
        frames.put("readPin", ScooterCommands.readPin(true));
        frames.put("setPin 1234", ScooterCommands.setPin("1234", true));
        frames.put("setPin 0000", ScooterCommands.setPin("0000", true));
        frames.put("setPin 9876", ScooterCommands.setPin("9876", true));
        frames.put("enablePin on", ScooterCommands.enablePin(true, true, true));
        frames.put("enablePin off", ScooterCommands.enablePin(false, true, false));
        ScooterCommands.PinState on = ScooterCommands.parsePin(Protocol.parse(notification(0x7a, new byte[]{0, 1, 1, 2, 3, 4})), true);
        frames.put("proximity on", ScooterCommands.setProximity(true, true, true, on));
        frames.put("proximity off", ScooterCommands.setProximity(false, true, false, null));
        for (int v = 1; v <= 3; v++) frames.put("lockExpiry " + v, ScooterCommands.set("lock_expiry", v));
        for (Map.Entry<String, byte[]> e : frames.entrySet()) {
            byte[] f = e.getValue();
            out.open('{').key("name").str(e.getKey()).key("bytes").str(Protocol.hex(f))
                    .key("mayTransmitUnadmitted").bool(MutationGate.mayTransmit(f, null)).key("mayTransmitAdmitted").bool(MutationGate.mayTransmit(f, f))
                    .key("sensitive").bool(ScooterCommands.sensitiveCommand(f[3] & 255)).close('}');
        }
        out.close(']');
    }

    // ------------------------------------------------------------------ helpers

    private static String reasonName(ConnectionEventLog.Reason reason) {
        switch (reason) {
            case CONNECT_TIMEOUT: case CONNECT_FAILED: case NATIVE_DISCONNECT: return reason.name();
            default: return "OTHER";
        }
    }

    private static boolean[] bits(int value, int count) {
        boolean[] b = new boolean[count];
        for (int i = 0; i < count; i++) b[i] = (value >> i & 1) != 0;
        return b;
    }

    private static void opt(ParityExport.Json out, String value) { if (value == null) out.nul(); else out.str(value); }

    private static byte[] notification(int cmd, byte[] data) {
        byte[] result = new byte[data.length + 8];
        result[0] = 0x55;
        result[1] = (byte) 0xaa;
        result[3] = (byte) cmd;
        result[4] = (byte) data.length;
        System.arraycopy(data, 0, result, 5, data.length);
        int sum = 0;
        for (int i = 0; i < result.length - 3; i++) sum += result[i] & 255;
        result[result.length - 3] = (byte) sum;
        result[result.length - 2] = (byte) 0xfe;
        result[result.length - 1] = (byte) 0xfd;
        return result;
    }
}
