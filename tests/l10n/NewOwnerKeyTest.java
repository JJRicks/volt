package com.jjricks.volt;

import java.io.File;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Random;
import java.util.Set;

/** Synthetic keys only; no Android needed (tests/l10n/new-owner-key.sources; BackupTestStore from tests/run.sh). */
public final class NewOwnerKeyTest {
    private static int assertions;

    public static void main(String[] args) {
        shape();
        randomness();
        acceptedEverywhereAKeyIs();
        removal();
        record();
        offers();
        writes();
        lockoutChains();
        madeAndTyped();
        try { setupKeys(); } catch (java.io.IOException e) { throw new AssertionError(e); }
        try { backups(); } catch (java.io.IOException e) { throw new AssertionError(e); }
        try { setupBackups(); } catch (java.io.IOException e) { throw new AssertionError(e); }
        transportOrder();
        System.out.println("NewOwnerKeyTest: " + assertions + " assertions passed");
    }

    private static void shape() {
        for (int seed = 0; seed < 200; seed++) {
            String key = NewOwnerKey.generate(new Random(seed));
            check(key.length() == 12, "twelve digits: " + key);
            check(key.matches("[0-9A-F]{12}"), "upper-case hex: " + key);
            check(key.startsWith("88"), "NAVEE's account marker first: " + key);
            check(shaped(key), "shaped: " + key);
        }
        // Every byte after the marker can take any value, including 0x00 and 0xFF.
        Random zeros = new Random() { @Override public void nextBytes(byte[] b) { java.util.Arrays.fill(b, (byte) 0); } };
        check("880000000000".equals(NewOwnerKey.generate(zeros)), "all-zero tail kept");
        Random ones = new Random() { @Override public void nextBytes(byte[] b) { java.util.Arrays.fill(b, (byte) 0xff); } };
        check("88FFFFFFFFFF".equals(NewOwnerKey.generate(ones)), "all-0xFF tail kept");
        check(!shaped(null), "null not shaped");
        check(!shaped("860012345678"), "another top byte not shaped");
        check(!shaped("88001234567"), "eleven digits not shaped");
        check(!shaped("88001234567G"), "non-hex not shaped");
    }

    private static void randomness() {
        Set<String> seen = new HashSet<>();
        for (int i = 0; i < 500; i++) seen.add(NewOwnerKey.generate());
        check(seen.size() == 500, "500 SecureRandom keys all differ, got " + seen.size());
        // The five random bytes each vary (not a counter or a fixed byte).
        for (int position = 2; position < 12; position += 2) {
            Set<String> values = new HashSet<>();
            for (String key : seen) values.add(key.substring(position, position + 2));
            check(values.size() > 100, "byte at " + position / 2 + " varies, saw " + values.size());
        }
    }

    private static void acceptedEverywhereAKeyIs() {
        for (int seed = 0; seed < 50; seed++) {
            String key = NewOwnerKey.generate(new Random(seed));
            // The typed-key path and owner files read it back unchanged, as an owner (role 0).
            OwnerIdentityParser.Result parsed = OwnerIdentityParser.parse(key);
            check(parsed.identity.equalsIgnoreCase(key) && parsed.role == 0, "parser keeps it: " + key);
            // The owner check carries it as bytes 7-12 of a 17-byte 0x30 frame.
            byte[] frame = Protocol.auth(Protocol.fromHex(key), 1, 0);
            check(frame.length == 17 && (frame[3] & 255) == 0x30, "0x30 frame");
            check(Protocol.hex(java.util.Arrays.copyOfRange(frame, 7, 13)).equalsIgnoreCase(key), "key bytes in the frame");
            check(frame[6] == 0, "role 0 (owner)");
        }
    }

    private static void removal() {
        check(NewOwnerKey.removable(false, false), "never offered, never accepted: removable");
        check(!NewOwnerKey.removable(true, false), "offered: kept, whatever happened after");
        check(!NewOwnerKey.removable(true, true), "offered and accepted: kept");
        check(!NewOwnerKey.removable(false, true), "accepted without a recorded offer (restored state): kept");
    }

    private static final String A = "C0:FF:EE:00:00:0A", B = "C0:FF:EE:00:00:0B", C = "C0:FF:EE:00:00:0C";

    /** The made key's record (app_settings made_owner_key + profile ID) and what each value means. */
    private static void record() {
        check(NewOwnerKey.PREFIX.matches("[a-z_]*[a-z]") && NewOwnerKey.key("p-1").equals(NewOwnerKey.PREFIX + "p-1"), "record key: plain id + profile ID");
        check(NewOwnerKey.MADE.matches("[a-z]+") && NewOwnerKey.OFFERED.matches("[a-z]+") && !NewOwnerKey.MADE.equals(NewOwnerKey.OFFERED), "two plain states");
        check(!NewOwnerKey.offered(null), "no record (typed, imported, captured key): not a made key's offer");
        check(!NewOwnerKey.offered(NewOwnerKey.MADE), "made, never offered");
        check(NewOwnerKey.offered(NewOwnerKey.OFFERED), "offered, tied to none (refused): still offered");
        check(NewOwnerKey.offered(A), "tied to A: offered");
        check(NewOwnerKey.tie(null).isEmpty() && NewOwnerKey.tie(NewOwnerKey.MADE).isEmpty() && NewOwnerKey.tie(NewOwnerKey.OFFERED).isEmpty(), "no tie without an address");
        check(A.equals(NewOwnerKey.tie(A)), "the tie is the address");
        // An address always has ':' separators, so it never reads as either state.
        check(!A.equals(NewOwnerKey.MADE) && !A.equals(NewOwnerKey.OFFERED) && NewOwnerKey.tie(A).contains(":"), "addresses and states never collide");
    }

    /** The decision before an owner check to an address, from the record and the profile's saved scooter address. */
    private static void offers() {
        // A key without a record goes anywhere, exactly as before.
        check(NewOwnerKey.offer(null, "", A) == NewOwnerKey.Offer.SEND && NewOwnerKey.offer(null, "", B) == NewOwnerKey.Offer.SEND, "typed/imported key: sent as before");
        check(NewOwnerKey.offer(NewOwnerKey.MADE, "", A) == NewOwnerKey.Offer.TIE, "made key's first offer: tie to A first");
        check(NewOwnerKey.offer(NewOwnerKey.MADE, null, A) == NewOwnerKey.Offer.TIE, "no saved address (null): the tie governs");
        check(NewOwnerKey.offer(NewOwnerKey.OFFERED, "", C) == NewOwnerKey.Offer.TIE, "refused key's next offer: tie to the new scooter first");
        check(NewOwnerKey.offer(A, "", A) == NewOwnerKey.Offer.SEND, "tied to A, at A: sent (rounds 2-3, reconnects, Try again's pick of A)");
        check(NewOwnerKey.offer(A, "", A.toLowerCase(java.util.Locale.ROOT)) == NewOwnerKey.Offer.SEND, "address case does not matter");
        check(NewOwnerKey.offer(A, "", B) == NewOwnerKey.Offer.ELSEWHERE, "tied to A, at B (picked in the chooser): nothing sent");
        check(NewOwnerKey.offer(NewOwnerKey.MADE, "", "") == NewOwnerKey.Offer.ELSEWHERE && NewOwnerKey.offer(NewOwnerKey.MADE, "", null) == NewOwnerKey.Offer.ELSEWHERE,
                "a made key with no address to tie to is never sent");
        check(NewOwnerKey.offer(A, "", "") == NewOwnerKey.Offer.ELSEWHERE, "tied, no address: nothing sent");
        // R4: once a scooter address is saved (remember(): the key accepted, the serial checked), the tie stops: the saved
        // address and serial govern, as for any key. The record itself stays.
        String moved = "C0:FF:EE:00:00:AA";
        check(NewOwnerKey.offer(A, A, moved) == NewOwnerKey.Offer.SEND, "saved at A, now at a new address (repaired board): the owner check goes");
        check(NewOwnerKey.offer(A, A, A) == NewOwnerKey.Offer.SEND, "saved at A, at A: sent");
        check(NewOwnerKey.offer(NewOwnerKey.OFFERED, A, B) == NewOwnerKey.Offer.SEND && NewOwnerKey.offer(NewOwnerKey.MADE, A, B) == NewOwnerKey.Offer.SEND,
                "a saved address governs whatever the record says");
        check(NewOwnerKey.offered(A) && NewOwnerKey.offered(NewOwnerKey.OFFERED), "the record still marks an offered made key after the save");
        // Only the tied scooter's refusal unties; the key stays offered.
        check(NewOwnerKey.OFFERED.equals(NewOwnerKey.afterRefusal(A, A)), "A refuses: untied, still offered");
        check(NewOwnerKey.OFFERED.equals(NewOwnerKey.afterRefusal(A, A.toLowerCase(java.util.Locale.ROOT))), "A refuses (any case): untied");
        check(A.equals(NewOwnerKey.afterRefusal(A, B)), "a refusal from B never clears A's tie");
        check(NewOwnerKey.MADE.equals(NewOwnerKey.afterRefusal(NewOwnerKey.MADE, A)), "never offered: a refusal changes nothing");
        check(NewOwnerKey.OFFERED.equals(NewOwnerKey.afterRefusal(NewOwnerKey.OFFERED, A)), "already untied: unchanged");
        check(NewOwnerKey.afterRefusal(null, A) == null, "typed key's refusal: no record made");
        // A restore's merge (BackupArchive): never loosens this phone's record.
        check(A.equals(NewOwnerKey.merged(A, NewOwnerKey.MADE)) && A.equals(NewOwnerKey.merged(A, null)) && A.equals(NewOwnerKey.merged(A, B)), "this phone's tie stays");
        check(A.equals(NewOwnerKey.merged(NewOwnerKey.MADE, A)) && A.equals(NewOwnerKey.merged(null, A)), "an offered backup record wins over made or none");
        check(A.equals(NewOwnerKey.merged(NewOwnerKey.OFFERED, A)), "an untied record here, a tie in the backup: the tie wins");
        check(A.equals(NewOwnerKey.merged(A, NewOwnerKey.OFFERED)), "a tie here, an untied record in the backup: the tie stays");
        check(NewOwnerKey.OFFERED.equals(NewOwnerKey.merged(NewOwnerKey.OFFERED, NewOwnerKey.MADE)) && NewOwnerKey.OFFERED.equals(NewOwnerKey.merged(NewOwnerKey.MADE, NewOwnerKey.OFFERED)), "offered wins over made, from either side");
        check(NewOwnerKey.MADE.equals(NewOwnerKey.merged(NewOwnerKey.MADE, null)) && NewOwnerKey.MADE.equals(NewOwnerKey.merged(null, NewOwnerKey.MADE)), "made, from either side");
        check(NewOwnerKey.merged(null, null) == null, "an older backup with no record adds none");
    }

    /**
     * R1: Android's SharedPreferences changes its in-memory map before the disk write, so a failed commit() still shows
     * the new value. Every failed write of a made key's record puts the old value back in memory.
     */
    private static void writes() {
        // The tie can't be written: nothing is sent, memory and disk still say made, and a retry tries to tie again.
        Prefs full = new Prefs(); full.disk.put(NewOwnerKey.key(P), NewOwnerKey.MADE); full.memory.putAll(full.disk); full.fail = true;
        check(NewOwnerKey.offerTo(full, P, "", A) == NewOwnerKey.Offer.UNSAVED, "a failed tie: UNSAVED");
        check(NewOwnerKey.MADE.equals(full.memory.get(NewOwnerKey.key(P))) && NewOwnerKey.MADE.equals(full.disk.get(NewOwnerKey.key(P))), "a failed tie: made in memory and on disk");
        check(NewOwnerKey.offerTo(full, P, "", A) == NewOwnerKey.Offer.UNSAVED, "Try again after a failed tie: ties again, and again sends nothing");
        check(NewOwnerKey.offerTo(full, P, "", B) == NewOwnerKey.Offer.UNSAVED, "another scooter after a failed tie: ties, never ELSEWHERE or SEND");
        check(full.written.equals(java.util.Arrays.asList(A, NewOwnerKey.MADE, A, NewOwnerKey.MADE, B, NewOwnerKey.MADE)), "only the new value and the old one are ever written: " + full.written);
        full.fail = false;
        check(NewOwnerKey.offerTo(full, P, "", A) == NewOwnerKey.Offer.SEND && A.equals(full.disk.get(NewOwnerKey.key(P))) && A.equals(full.memory.get(NewOwnerKey.key(P))),
                "storage freed: the tie is written, then sent");
        // A write that throws after changing memory (the old fake returned before changing anything, which hid this).
        Prefs throwing = new Prefs(); throwing.disk.put(NewOwnerKey.key(P), NewOwnerKey.MADE); throwing.memory.putAll(throwing.disk); throwing.fail = true; throwing.throwing = true;
        check(NewOwnerKey.offerTo(throwing, P, "", A) == NewOwnerKey.Offer.UNSAVED && NewOwnerKey.MADE.equals(throwing.memory.get(NewOwnerKey.key(P))),
                "a write that throws: UNSAVED, made back in memory");
        check(NewOwnerKey.offerTo(throwing, P, "", A) == NewOwnerKey.Offer.UNSAVED, "and the retry still sends nothing");
        // The tied scooter's refusal can't be written: the tie stays in memory too, so another scooter is still refused.
        Prefs refusal = new Prefs(); refusal.disk.put(NewOwnerKey.key(P), A); refusal.memory.putAll(refusal.disk); refusal.fail = true;
        check(!NewOwnerKey.refusedBy(refusal, P, A) && A.equals(refusal.memory.get(NewOwnerKey.key(P))) && A.equals(refusal.disk.get(NewOwnerKey.key(P))), "a failed untie: the tie back in memory");
        check(NewOwnerKey.offerTo(refusal, P, "", B) == NewOwnerKey.Offer.ELSEWHERE, "after a failed untie, B is still refused");
        refusal.fail = false;
        check(NewOwnerKey.refusedBy(refusal, P, A) && NewOwnerKey.OFFERED.equals(refusal.disk.get(NewOwnerKey.key(P))), "the untie written once storage allows");
        Prefs other = new Prefs(); other.disk.put(NewOwnerKey.key(P), A); other.memory.putAll(other.disk); other.fail = true;
        check(NewOwnerKey.refusedBy(other, P, B) && other.written.isEmpty(), "another scooter's refusal writes nothing");
        // A new key's record can't be written: no record in memory either, so the key is never made.
        Prefs fresh = new Prefs(); fresh.fail = true;
        check(!NewOwnerKey.recordNew(fresh, P) && !fresh.memory.containsKey(NewOwnerKey.key(P)) && !fresh.disk.containsKey(NewOwnerKey.key(P)), "a failed record: removed from memory");
        check(fresh.written.equals(java.util.Arrays.asList(NewOwnerKey.MADE, null)), "the restore removes, never writes a value that wasn't there: " + fresh.written);
        fresh.fail = false;
        check(NewOwnerKey.recordNew(fresh, P) && NewOwnerKey.MADE.equals(fresh.disk.get(NewOwnerKey.key(P))), "a record written");
        // A typed key has no record: nothing is read into a write, nothing written.
        Prefs typed = new Prefs(); typed.fail = true;
        check(NewOwnerKey.offerTo(typed, P, "", A) == NewOwnerKey.Offer.SEND && NewOwnerKey.offerTo(typed, P, "", B) == NewOwnerKey.Offer.SEND && typed.written.isEmpty(), "typed key: no writes");
        // A saved address: the owner check goes anywhere, and nothing is written.
        Prefs saved = new Prefs(); saved.disk.put(NewOwnerKey.key(P), A); saved.memory.putAll(saved.disk); saved.fail = true;
        check(NewOwnerKey.offerTo(saved, P, A, B) == NewOwnerKey.Offer.SEND && saved.written.isEmpty() && A.equals(saved.memory.get(NewOwnerKey.key(P))), "saved address: sent, record kept, no write");
    }

    private static final String P = "f0000000-0000-4000-8000-00000000000f";

    /** SharedPreferences as Android behaves: memory changes on every write, and the disk only when the write succeeds. */
    private static class Prefs implements NewOwnerKey.Records {
        final Map<String, String> memory = new HashMap<>(), disk = new HashMap<>();
        final List<String> written = new ArrayList<>();
        boolean fail, throwing;
        @Override public String get(String key) { return memory.get(key); }
        @Override public boolean write(String key, String value) {
            written.add(value);
            if (value == null) memory.remove(key); else memory.put(key, value);
            if (fail && throwing) throw new IllegalStateException("disk");
            if (fail) return false;
            if (value == null) disk.remove(key); else disk.put(key, value);
            return true;
        }
    }

    /**
     * The council's lockout chains for #485, as the record and the rules see them, through Android-shaped preferences.
     * The record is made by the transport whatever started the connection, so none of these depend on setup's own
     * pages; the emulator harness (android-tests/NewOwnerKeyValidation.java) drives the screens and the real BleController.
     */
    private static void lockoutChains() {
        // Nearby devices granted while the service still binds, then setup's auto-connect; or the service's own
        // reconnect: the owner check to A ties the key to A, and setup keeps it.
        Link link = new Link(NewOwnerKey.MADE);
        check(link.offer(A) && A.equals(link.record()) && !link.removable(), "first owner check: tied to A and kept");
        // One scooter. The link drops before remember() saves the address; Try again scans (no saved address), the chooser
        // lists A, picking it sends the key there again (connectDiscovered captures its model ID first).
        check(link.offer(A) && !link.removable(), "drop, Try again, pick A: sent, kept");
        // Two unowned scooters. A took the key and dropped; the chooser picks B: B is refused before the owner check.
        check(!link.offer(B) && A.equals(link.record()) && !link.removable(), "a second scooter picked in the chooser is never offered the key");
        // A refusal reported for B (it was never offered the key) leaves A's tie.
        link.refused(B);
        check(A.equals(link.record()) && !link.offer(B) && !link.removable(), "B's refusal: A's tie stands, nothing deleted");
        // A refuses (it has an owner, so it doesn't hold the key): untied, still kept, and the key may go to C, which ties
        // it; setup never deletes it on the way.
        link.refused(A);
        check(NewOwnerKey.OFFERED.equals(link.record()) && !link.removable(), "A refuses: untied, kept");
        check(link.offer(C) && C.equals(link.record()) && !link.removable() && !link.offer(A), "C ties it; A is refused now");
        // R4: C accepted the key and remember() saved it; later C's Bluetooth board is replaced and it shows up at a new
        // address. The owner check goes (remember() follows it on a serial match), and the record stays.
        link.saved = C;
        check(link.offer("C0:FF:EE:00:00:CD") && C.equals(link.record()) && !link.removable(), "a saved made key reaches its scooter at a new address");
        // R1: the tie can't be written. Nothing is sent and memory still says never offered, so a retry ties again and
        // again sends nothing, and setup may still delete a key no scooter heard.
        Link full = new Link(NewOwnerKey.MADE); full.prefs.fail = true;
        check(!full.offer(A) && NewOwnerKey.MADE.equals(full.record()) && full.sent == 0 && full.removable(), "tie not saved: nothing sent");
        check(!full.offer(A) && full.sent == 0 && full.removable(), "Try again with the disk still full: nothing sent");
        full.prefs.fail = false;
        check(full.offer(A) && full.sent == 1 && !full.removable(), "Try again once storage is freed: tied, sent, kept");
        // The chooser is cancelled before any scooter is picked: no owner check, so nothing is recorded.
        check(new Link(NewOwnerKey.MADE).removable(), "chooser cancelled, never offered: may go");
        // A scooter saved under another profile is refused before the record (BleController.mayOffer): never offered.
        check(new Link(NewOwnerKey.MADE).removable(), "saved scooter refused before the owner check: may go");
        // A key with no record (the owner's own, a picked file, a restored scooter, one an older Volt saved): sent anywhere.
        Link typed = new Link(null);
        check(typed.offer(A) && typed.offer(B) && typed.record() == null, "no record: sent anywhere, nothing written");
    }

    /**
     * #823 r1 F02 (Android half): a key setup saved from its identity step (typed, or an owner file's text pasted there) is
     * recorded like a made key, in a store of its own (SetupKeyOffers: app_settings setup_key_offer + profile ID), and
     * setup keeps its profile while it is tied: a mistyped key an unowned scooter took, with its reply lost, is the only
     * record of a key the rider doesn't know. Through SharedPreferences-shaped records (memory first, commit() to disk),
     * then the source order the emulator harness (TypedKeyOfferValidation) drives for real.
     */
    /**
     * F03 (#989 round 1): a restore can leave a made key's record and a typed key's tie on one profile. The gate
     * (offerToAll, OnboardingScreen.keyOffered) reads both before writing either; the decision table, both store orders:
     * no record / no tie: TIE all (all on disk or none); a tie naming this address: SEND, untied records tied here too;
     * a tie naming another only: ELSEWHERE, nothing written; a saved address: SEND, nothing written.
     */
    private static void madeAndTyped() {
        String kP = NewOwnerKey.key(P);
        for (boolean madeFirst : new boolean[]{true, false}) {
            String order = madeFirst ? " (made store first)" : " (typed store first)";
            // The review's chain: made (never offered) + typed tied to A; B, then A.
            Prefs made = prefs(NewOwnerKey.MADE), typed = prefs(A);
            List<NewOwnerKey.Records> stores = madeFirst ? java.util.Arrays.asList(made, typed) : java.util.Arrays.asList(typed, made);
            check(NewOwnerKey.offerToAll(stores, P, "", B) == NewOwnerKey.Offer.ELSEWHERE && made.written.isEmpty() && typed.written.isEmpty()
                    && NewOwnerKey.MADE.equals(made.disk.get(kP)), "F03: made + typed tie to A, B tried: refused, and the made record not tied to B" + order);
            check(NewOwnerKey.offerToAll(stores, P, "", A) == NewOwnerKey.Offer.SEND && A.equals(made.disk.get(kP)) && A.equals(typed.disk.get(kP)),
                    "F03: then A: sent, and the made record tied to A too (so setup never treats it as never offered)" + order);
            check(NewOwnerKey.offerToAll(stores, P, "", B) == NewOwnerKey.Offer.ELSEWHERE, "F03: B again: refused" + order);
            check(NewOwnerKey.offerToAll(stores, P, "", "") == NewOwnerKey.Offer.ELSEWHERE, "F03: no address: nothing sent" + order);
            // Offered (refused earlier) + typed tie: the same.
            Prefs offered = prefs(NewOwnerKey.OFFERED), typed2 = prefs(A);
            List<NewOwnerKey.Records> s2 = madeFirst ? java.util.Arrays.asList(offered, typed2) : java.util.Arrays.asList(typed2, offered);
            check(NewOwnerKey.offerToAll(s2, P, "", B) == NewOwnerKey.Offer.ELSEWHERE && NewOwnerKey.offerToAll(s2, P, "", A) == NewOwnerKey.Offer.SEND
                    && A.equals(offered.disk.get(kP)), "F03: offered + typed tie: B refused, A sent and tied" + order);
            // A made tie + a typed record never offered: the made tie governs, the typed record is tied with it.
            Prefs madeTied = prefs(A), typedMade = prefs(NewOwnerKey.MADE);
            List<NewOwnerKey.Records> s3 = madeFirst ? java.util.Arrays.asList(madeTied, typedMade) : java.util.Arrays.asList(typedMade, madeTied);
            check(NewOwnerKey.offerToAll(s3, P, "", B) == NewOwnerKey.Offer.ELSEWHERE && typedMade.written.isEmpty(), "F03: made tie to A + typed never offered: B refused" + order);
            check(NewOwnerKey.offerToAll(s3, P, "", A) == NewOwnerKey.Offer.SEND && A.equals(typedMade.disk.get(kP)), "F03: A: sent, the typed record tied to A" + order);
            // Two ties that disagree (A and B): either scooter a tie names may hold the key, so each is sent; a third is
            // refused; neither tie is loosened.
            Prefs tiedA = prefs(A), tiedB = prefs(B);
            List<NewOwnerKey.Records> s4 = madeFirst ? java.util.Arrays.asList(tiedA, tiedB) : java.util.Arrays.asList(tiedB, tiedA);
            check(NewOwnerKey.offerToAll(s4, P, "", "C0:FF:EE:00:00:0C") == NewOwnerKey.Offer.ELSEWHERE, "F03: ties to A and B: a third scooter refused" + order);
            check(NewOwnerKey.offerToAll(s4, P, "", A) == NewOwnerKey.Offer.SEND && NewOwnerKey.offerToAll(s4, P, "", B) == NewOwnerKey.Offer.SEND
                    && A.equals(tiedA.disk.get(kP)) && B.equals(tiedB.disk.get(kP)) && tiedA.written.isEmpty() && tiedB.written.isEmpty(),
                    "F03: ties to A and B: each named scooter sent, neither tie changed" + order);
            // Both never offered: both tied in one go; the second write fails: the first is put back, nothing sent.
            Prefs one = prefs(NewOwnerKey.MADE), two = prefs(NewOwnerKey.MADE); two.fail = true;
            List<NewOwnerKey.Records> s5 = madeFirst ? java.util.Arrays.asList(one, two) : java.util.Arrays.asList(two, one);
            check(NewOwnerKey.offerToAll(s5, P, "", A) == NewOwnerKey.Offer.UNSAVED && NewOwnerKey.MADE.equals(one.disk.get(kP)) && NewOwnerKey.MADE.equals(one.memory.get(kP))
                    && NewOwnerKey.MADE.equals(two.memory.get(kP)), "F03: a tie only one store took: put back, nothing sent" + order);
            two.fail = false;
            check(NewOwnerKey.offerToAll(s5, P, "", A) == NewOwnerKey.Offer.SEND && A.equals(one.disk.get(kP)) && A.equals(two.disk.get(kP)), "F03: once both can be saved: both tied, sent" + order);
            // A saved address governs; no records: sent as before, nothing written.
            Prefs savedMade = prefs(NewOwnerKey.MADE), savedTyped = prefs(A);
            check(NewOwnerKey.offerToAll(java.util.Arrays.asList(savedMade, savedTyped), P, B, B) == NewOwnerKey.Offer.SEND && savedMade.written.isEmpty(), "F03: a saved address governs" + order);
            Prefs none1 = new Prefs(), none2 = new Prefs();
            check(NewOwnerKey.offerToAll(java.util.Arrays.asList(none1, none2), P, "", B) == NewOwnerKey.Offer.SEND && none1.written.isEmpty() && none2.written.isEmpty(),
                    "F03: no record in either store: sent, nothing written");
        }
        // With one store, offerToAll is offerTo, for every record and address.
        for (String record : new String[]{null, NewOwnerKey.MADE, NewOwnerKey.OFFERED, A, B})
            for (String saved : new String[]{"", A})
                for (String address : new String[]{"", A, B}) {
                    Prefs x = prefs(record), y = prefs(record);
                    check(NewOwnerKey.offerTo(x, P, saved, address) == NewOwnerKey.offerToAll(Collections.<NewOwnerKey.Records>singletonList(y), P, saved, address)
                            && java.util.Objects.equals(x.disk.get(kP), y.disk.get(kP)), "one store: offerToAll = offerTo (" + record + ", " + saved + ", " + address + ")");
                }
        // A refusal from the tied scooter unties each store's record (keyRefused runs both).
        Prefs made = prefs(A), typed = prefs(A);
        NewOwnerKey.refusedBy(made, P, A); NewOwnerKey.refusedBy(typed, P, A);
        check(NewOwnerKey.offerToAll(java.util.Arrays.asList(made, typed), P, "", B) == NewOwnerKey.Offer.SEND && B.equals(made.disk.get(kP)) && B.equals(typed.disk.get(kP)),
                "F03: refused by A in both stores: B may be tried, and both tie to it");
    }
    private static Prefs prefs(String record) {
        Prefs p = new Prefs();
        if (record != null) { p.memory.put(NewOwnerKey.key(P), record); p.disk.put(NewOwnerKey.key(P), record); }
        return p;
    }

    private static void setupKeys() throws java.io.IOException {
        File dir = java.nio.file.Files.createTempDirectory("setup-key-offers").toFile();
        try {
            Prefs app = new Prefs();
            NewOwnerKey.Records store = SetupKeyOffers.records(app);
            String typo = "e0000000-0000-4000-8000-00000000000e", right = "d0000000-0000-4000-8000-00000000000d";
            String kTypo = NewOwnerKey.key(typo), kRight = NewOwnerKey.key(right);
            String sTypo = SetupKeyOffers.key(typo), sRight = SetupKeyOffers.key(right);
            check(SetupKeyOffers.PREFIX.matches("[a-z_]*[a-z]") && sTypo.equals("setup_key_offer" + typo) && !sTypo.startsWith(NewOwnerKey.PREFIX)
                    && SetupKeyOffers.stored(kTypo).equals(sTypo), "F01: its own app_settings prefix, never a made key's");
            boolean foreign = false;
            try { SetupKeyOffers.stored("other" + typo); } catch (IllegalArgumentException refused) { foreign = true; }
            check(foreign, "only NewOwnerKey's record keys map to the store");
            // S1: the record before the profile; never offered, so a correction may still replace it (C1).
            check(store.get(kTypo) == null && !SetupKeyOffers.releasable(null), "no record: setup keeps the profile (C4)");
            check(NewOwnerKey.recordNew(store, typo) && NewOwnerKey.MADE.equals(store.get(kTypo)) && NewOwnerKey.MADE.equals(app.disk.get(sTypo))
                    && !app.disk.containsKey(kTypo), "S1: never offered, on disk before the profile exists, under the setup prefix only");
            check(SetupKeyOffers.releasable(store.get(kTypo)), "C1: a key no scooter was offered may be replaced");
            // S3, S5, S6: tied to A on disk before the owner check; A again sends; B is refused before any frame.
            check(NewOwnerKey.offerTo(store, typo, "", A) == NewOwnerKey.Offer.SEND && A.equals(store.get(kTypo)) && A.equals(app.disk.get(sTypo)),
                    "S3: the first owner check ties the key to A, on disk first");
            check(NewOwnerKey.offerTo(store, typo, "", A) == NewOwnerKey.Offer.SEND, "S5: A again: sent");
            check(NewOwnerKey.offerTo(store, typo, "", B) == NewOwnerKey.Offer.ELSEWHERE && A.equals(store.get(kTypo)), "S6: B while tied to A: nothing sent");
            // A4, C2: the reply is lost (nothing changes the record); the rider corrects the key: the tied key's profile stays.
            check(!SetupKeyOffers.releasable(store.get(kTypo)), "C2: tied, reply lost: the mistyped key's profile is kept");
            // A3: B's refusal leaves A's tie. S7: once a scooter address is saved the tie stops governing.
            check(NewOwnerKey.refusedBy(store, typo, B) && A.equals(store.get(kTypo)), "A3: another scooter's refusal: still tied");
            check(NewOwnerKey.offerTo(store, typo, A, "C0:FF:EE:00:00:AD") == NewOwnerKey.Offer.SEND && A.equals(store.get(kTypo)), "S7: a saved address governs");
            // C8: the corrected key gets its own record and goes to A, which holds the typo and refuses it: untied, so the
            // next correction may replace it, while the mistyped key's tie stands.
            check(NewOwnerKey.recordNew(store, right) && NewOwnerKey.offerTo(store, right, "", A) == NewOwnerKey.Offer.SEND, "C8: the corrected key tied to A");
            check(NewOwnerKey.refusedBy(store, right, A) && NewOwnerKey.OFFERED.equals(store.get(kRight)) && SetupKeyOffers.releasable(store.get(kRight)),
                    "A2, C3: refused by the tied scooter: untied, may be replaced");
            check(A.equals(store.get(kTypo)) && !SetupKeyOffers.releasable(store.get(kTypo)), "C8: the mistyped key A holds stays tied and kept");
            check(NewOwnerKey.offerTo(store, right, "", B) == NewOwnerKey.Offer.SEND && B.equals(store.get(kRight)), "untied, the corrected key may be tied to another scooter");
            // A removed record goes from the disk too (a released profile's).
            check(store.write(kRight, null) && store.get(kRight) == null && !app.disk.containsKey(sRight), "a released profile's record goes");
            // S2, S4: a write that can't reach the disk: nothing stays in memory, so a retry ties again and sends nothing.
            Prefs full = new Prefs(); full.fail = true;
            NewOwnerKey.Records fullStore = SetupKeyOffers.records(full);
            check(!NewOwnerKey.recordNew(fullStore, typo) && fullStore.get(kTypo) == null, "S2: the record can't be saved: none (saveIdentity then refuses, nothing sent)");
            Prefs stuck = new Prefs(); NewOwnerKey.Records tie = SetupKeyOffers.records(stuck);
            check(NewOwnerKey.recordNew(tie, typo), "a record to tie");
            stuck.fail = true;
            check(NewOwnerKey.offerTo(tie, typo, "", A) == NewOwnerKey.Offer.UNSAVED && NewOwnerKey.MADE.equals(tie.get(kTypo)) && NewOwnerKey.MADE.equals(stuck.disk.get(sTypo)),
                    "S4: the tie can't be saved: nothing sent, memory and disk still never offered");
            stuck.fail = false;
            check(NewOwnerKey.offerTo(tie, typo, "", A) == NewOwnerKey.Offer.SEND && A.equals(tie.get(kTypo)), "once it can be saved: tied and sent");

            // L1-L5: a 2.0.8 development build's no-backup file is folded in; a tie is never loosened, and the file goes
            // only once it was read whole and every record is stored (#989 round 1, F05).
            File legacy = new File(dir, SetupKeyOffers.LEGACY_FILE);
            check(SetupKeyOffers.legacy(legacy).records.isEmpty() && SetupKeyOffers.fold(legacy, new Prefs()).isEmpty(), "L1: no file: nothing to fold in");
            String fileText = kTypo + "\t" + A + "\n" + kRight + "\tmade\n" + NewOwnerKey.key("p-old") + "\toffered\n";
            java.nio.file.Files.write(legacy.toPath(), fileText.getBytes(java.nio.charset.StandardCharsets.UTF_8));
            SetupKeyOffers.Legacy fromFile = SetupKeyOffers.legacy(legacy);
            check(fromFile.records.size() == 3 && A.equals(fromFile.records.get(kTypo)) && fromFile.damaged.isEmpty() && !fromFile.unreadable, "L2: the file's records read");
            Prefs fresh = new Prefs(); fresh.disk.put(SetupKeyOffers.key("p-old"), B); fresh.memory.putAll(fresh.disk);
            check(SetupKeyOffers.adopt(fromFile.records, fresh).isEmpty() && A.equals(fresh.disk.get(sTypo)) && NewOwnerKey.MADE.equals(fresh.disk.get(sRight)),
                    "L3: each record stored under its profile's setup prefix");
            check(B.equals(fresh.disk.get(SetupKeyOffers.key("p-old"))), "L3: a tie already stored stays (never loosened by the file's untied record)");
            Prefs refusing = new Prefs(); refusing.fail = true;
            check(SetupKeyOffers.adopt(fromFile.records, refusing).equals(fromFile.records) && refusing.memory.isEmpty(), "L4: records that can't be stored: all left, memory unchanged");
            // F08 (and F07): the store refuses: the file stays whole, and its tie is honoured from it, so B is still refused.
            Map<String, String> unfolded = SetupKeyOffers.fold(legacy, refusing);
            check(unfolded.equals(fromFile.records) && legacy.isFile() && fileText.equals(readFile(legacy)), "F08: nothing stored: the file stays as it was, every record still to honour");
            NewOwnerKey.Records honoured = SetupKeyOffers.records(refusing, unfolded);
            check(A.equals(honoured.get(kTypo)) && NewOwnerKey.offerTo(honoured, typo, "", B) == NewOwnerKey.Offer.ELSEWHERE,
                    "F08: the file's tie still refuses another scooter while the store refuses it");
            check(NewOwnerKey.offerTo(honoured, typo, "", A) == NewOwnerKey.Offer.SEND, "F08: the tied scooter itself is still sent");
            Prefs madeRefusing = new Prefs(); madeRefusing.fail = true;
            check(NewOwnerKey.offerToAll(java.util.Arrays.asList(madeRefusing, honoured), typo, "", B) == NewOwnerKey.Offer.ELSEWHERE && madeRefusing.written.isEmpty(),
                    "F08: through the gate (both stores): B refused before any write");
            check(NewOwnerKey.offerTo(honoured, right, "", B) == NewOwnerKey.Offer.UNSAVED, "F08: a never-offered record that can't be tied: nothing sent");
            check(SetupKeyOffers.records(refusing, Collections.<String, String>emptyMap()).get(kTypo) == null, "F08: once folded (nothing left), the store alone");
            // The fold on a store that takes the records: every one stored, the file read whole: it goes.
            Prefs takes = new Prefs();
            check(SetupKeyOffers.fold(legacy, takes).isEmpty() && !legacy.exists() && A.equals(takes.disk.get(sTypo)), "L3: all stored, read whole: the file goes, the tie in the store");
            // F05: a read error keeps the file and its records (nothing is known, nothing deleted).
            check(legacy.mkdir() && SetupKeyOffers.legacy(legacy).unreadable, "F05: a file that can't be read reads as unreadable, not as no records");
            Prefs reading = new Prefs();
            check(SetupKeyOffers.fold(legacy, reading).isEmpty() && legacy.isDirectory() && reading.written.isEmpty(), "F05: a read error: the file kept, nothing written");
            check(legacy.delete(), "test: the unreadable stand-in goes");
            // F05: a line that isn't a record keeps the file; the records around it are stored, and the file keeps only
            // that line, so a later fold never re-ties a stored record a scooter has since refused.
            String damagedText = kTypo + "\t" + A + "\nnot a record\n" + kRight + "\tmade\n";
            java.nio.file.Files.write(legacy.toPath(), damagedText.getBytes(java.nio.charset.StandardCharsets.UTF_8));
            SetupKeyOffers.Legacy damaged = SetupKeyOffers.legacy(legacy);
            check(damaged.records.size() == 2 && damaged.damaged.equals(Collections.singletonList("not a record")), "F05: a malformed line set aside, the records around it read");
            Prefs partly = new Prefs();
            check(SetupKeyOffers.fold(legacy, partly).isEmpty() && legacy.isFile() && "not a record\n".equals(readFile(legacy)) && A.equals(partly.disk.get(sTypo))
                    && NewOwnerKey.MADE.equals(partly.disk.get(sRight)), "F05: a malformed line: the file kept with that line, every record stored");
            NewOwnerKey.Records partlyStore = SetupKeyOffers.records(partly);
            check(NewOwnerKey.refusedBy(partlyStore, typo, A) && NewOwnerKey.OFFERED.equals(partly.disk.get(sTypo)), "a refusal after the fold unties the stored record");
            check(SetupKeyOffers.fold(legacy, partly).isEmpty() && NewOwnerKey.OFFERED.equals(partly.disk.get(sTypo)) && legacy.isFile(),
                    "F05: folding the kept file again re-ties nothing; the file stays");
            // F05 with F08: some stored, some not: the file keeps exactly the ones not stored (and stays when a rewrite fails).
            java.nio.file.Files.write(legacy.toPath(), fileText.getBytes(java.nio.charset.StandardCharsets.UTF_8));
            Prefs flaky = new Prefs() {
                @Override public boolean write(String key, String value) { if (key.equals(sRight)) { fail = true; } try { return super.write(key, value); } finally { fail = false; } }
            };
            Map<String, String> left = SetupKeyOffers.fold(legacy, flaky);
            check(left.size() == 1 && NewOwnerKey.MADE.equals(left.get(kRight)) && (kRight + "\tmade\n").equals(readFile(legacy)) && A.equals(flaky.disk.get(sTypo)),
                    "F05/F08: one record not stored: it alone stays in the file and is honoured from there");
            check(SetupKeyOffers.fold(legacy, new Prefs()).size() == 0 && !legacy.exists(), "the next fold that can store it: the file goes");
            // S9: a made key's record is never in this store, and this store is never the made keys' (no made-key popup).
            String screen = read("src/com/jjricks/volt/OnboardingScreen.java");
            String setupRecords = body(screen, "static NewOwnerKey.Records setupKeyRecords(Context context) {", "\n    }\n");
            check(setupRecords.indexOf("Map<String, String> unfolded = foldSetupKeys(context);") > 0
                    && setupRecords.indexOf("foldSetupKeys(context)") < setupRecords.indexOf("return SetupKeyOffers.records(madeKeyRecords(context), unfolded);"),
                    "setup keys' records: app_settings (commit()), the development build's file folded in first, and what it couldn't store honoured (F01, F08)");
            check(body(screen, "static Map<String, String> foldSetupKeys(Context context) {", "\n    }\n")
                    .contains("SetupKeyOffers.fold(new File(context.getNoBackupFilesDir(), SetupKeyOffers.LEGACY_FILE), madeKeyRecords(context));"),
                    "the fold: the development build's no-backup file into app_settings");
            String backup = read("src/com/jjricks/volt/AppDataBackup.java");
            String write = body(backup, "public static synchronized void write(Context context,OutputStream destination,char[] password,Collection<String> categories)throws IOException {", "\n    }\n");
            check(write.indexOf("OnboardingScreen.foldSetupKeys(context);") > 0 && write.indexOf("OnboardingScreen.foldSetupKeys(context);") < write.indexOf("BackupArchive.write("),
                    "F06: Back up folds the development build's ties in before it reads preferences");
            String fold = read("src/com/jjricks/volt/SetupKeyOffers.java");
            check(count(fold, "file.delete()") == 1 && fold.contains("if (left.isEmpty() && legacy.damaged.isEmpty()) {\n                if (file.delete()) tmp.delete();")
                    && fold.contains("if (legacy.unreadable) return Collections.emptyMap();") && fold.indexOf("if (legacy.unreadable)") < fold.indexOf("file.delete()"),
                    "F05: the file is deleted in one place only: read whole, every line a record, every record stored");
            check(body(screen, "static String madeKeyRecord(Context context, String profileId) {", "\n    }\n").contains("madeKeys(context).getString(")
                    && !body(screen, "private boolean madeKey(ScooterProfiles.Profile p) {", "\n    }\n").contains("setupKey"), "madeKey() reads the made store only: no popup for a typed key");
            String save = body(screen, "private void saveIdentity() {", "\n    // ----");
            int record = save.indexOf("if (!recordSetupKey(id)) { keyNotSaved(); return; }"),
                    create = save.indexOf("profile = store.createWithRecord(id, name, parsed.identity, parsed.role, KeyRoute.ofIdentityInput(entered));"),
                    durable = save.indexOf("if (!store.saveNow()) {"), undo = save.indexOf("store.remove(profile.id);"), forget = save.indexOf("forgetSetupKey(id);"),
                    refused = save.indexOf("keyNotSaved();", durable), back = save.indexOf("return;", refused),
                    remove = save.indexOf("if (earlier != null && mayRemoveCreated(earlier)) store.remove(earlier.id);"), next = save.indexOf("afterProfile();");
            check(record > 0 && record < create && create < durable && durable < undo && undo < forget && forget < refused && refused < back && back < remove && remove < next
                    && !save.contains("store.create(name,"),
                    "F07: saveIdentity: the record on disk or refuse; the profile under its ID, committed, or undone with its record and refused; only then the guarded removal of the key it corrects");
            check(body(screen, "private boolean recordSetupKey(String id) {", "\n    }\n").contains("NewOwnerKey.recordNew(setupKeyRecords(host.activity()), id);"), "a setup key's record goes through NewOwnerKey.save");
            String may = body(screen, "private boolean mayRemoveCreated(ScooterProfiles.Profile created) {", "\n    }\n");
            int releasable = may.indexOf("if (!SetupKeyOffers.releasable(setupKeyRecord(host.activity(), created.id))) return false;");
            check(may.indexOf("if (!created.mac.isEmpty()) return false;") >= 0 && releasable > 0 && releasable < may.indexOf("return true;"),
                    "mayRemoveCreated: a typed key goes only when releasable (never offered, or refused by its tied scooter)");
            int madeGate = may.indexOf("if (!removableMade(created) || NewOwnerKey.offered(setupKeyRecord(host.activity(), created.id))) return false;");
            check(madeGate > releasable && madeGate < may.lastIndexOf("return true;") && may.lastIndexOf("setupKeyRecords(host.activity()).write(NewOwnerKey.key(created.id), null);") > madeGate,
                    "F03: a made key with a typed key's offered record merged onto it stays; one that goes takes both records");
            check(body(screen, "static String setupKeyRecord(Context context, String profileId) {", "\n    }\n").contains("catch (RuntimeException unreadable) { return null; }"),
                    "an unreadable setup record is none: kept");
            String offered = body(screen, "static NewOwnerKey.Offer keyOffered(Context context, String profileId, String savedMac, String address) {", "\n    }\n");
            check(offered.contains("return NewOwnerKey.offerToAll(Arrays.asList(madeKeyRecords(context), setupKeyRecords(context)), profileId, savedMac, address);")
                    && !offered.contains("offerTo(") && offered.contains("catch (RuntimeException failed) { return NewOwnerKey.Offer.UNSAVED; }"),
                    "keyOffered: both stores read before either is written (F03), every tie on disk before SEND");
            check(body(screen, "static void keyRefused(Context context, String profileId, String address) {", "\n    }\n").contains("NewOwnerKey.refusedBy(setupKeyRecords(context), profileId, address);"),
                    "a refusal unties a setup key too");
            check(BackupRegistry.root("no_backup/setup-key-offers") == null && BackupRegistry.root("no_backup/setup-key-offers.tmp") == null,
                    "the development build's file: never in a backup, never restored");
            // F06: after an attempt stops on a typed key tied to a scooter that may hold it, Connect offers Set up another
            // way, which keeps the tied profile (only setup's pointers go), so the key typed next is a profile of its own.
            String tied = body(screen, "private boolean tiedTypedKey(ScooterService service) {", "\n    }\n");
            check(tied.contains("!active.mac.isEmpty()") && tied.contains("active.id.equals(prefs.getString(KEY_CREATED, \"\"))")
                    && tied.contains("return !NewOwnerKey.tie(setupKeyRecord(host.activity(), active.id)).isEmpty();")
                    && tied.contains("state != BleController.State.DISCONNECTED && state != BleController.State.WAITING"),
                    "F06: the way on shows only after a stopped attempt, for setup's typed key, tied, with no scooter address saved");
            String connect = body(screen, "private void connectScooter() {", "\n    private void connectNow() {");
            check(connect.contains("TextView otherWay = footerLink(T.onboardingNewOtherWay(), this::setUpAnotherWay);")
                    && connect.contains("Motion.reveal(page, otherWay, !busy && !waitingToStart && (refusedNewKey(service) || tiedTypedKey(service)));"),
                    "F06: Connect's Set up another way also follows a tied typed key");
            String another = body(screen, "private void setUpAnotherWay() {", "\n    }\n");
            check(another.contains(".remove(KEY_PROFILE).remove(KEY_CREATED)") && !another.contains("store.remove(") && !another.contains("forgetSetupKey(")
                    && !another.contains(".write("), "F06: Set up another way removes no profile and no record");
        } finally {
            AppDataArchive.deleteTree(dir);
        }
    }

    /** A made key's record through owner checks and refusals, as BleController.mayOffer and ownerRefused drive it. */
    private static final class Link {
        final Prefs prefs = new Prefs(); String saved = ""; int sent;
        Link(String record) { if (record != null) { prefs.memory.put(NewOwnerKey.key(P), record); prefs.disk.put(NewOwnerKey.key(P), record); } }
        String record() { return prefs.memory.get(NewOwnerKey.key(P)); }
        boolean offer(String address) {
            if (NewOwnerKey.offerTo(prefs, P, saved, address) != NewOwnerKey.Offer.SEND) return false;
            check(java.util.Objects.equals(prefs.memory.get(NewOwnerKey.key(P)), prefs.disk.get(NewOwnerKey.key(P))), "sent only on a record the disk holds");
            sent++; return true;
        }
        void refused(String address) { NewOwnerKey.refusedBy(prefs, P, address); }
        boolean removable() { return NewOwnerKey.removable(NewOwnerKey.offered(record()), !saved.isEmpty()); }
    }

    /**
     * R2: the record travels with its profile in backups (Scooters & setup keys) and restores with it, through the real
     * BackupArchive and BackupTransaction (BackupTestStore). Setup's own pointers never travel, so setup never deletes a
     * restored made key.
     */
    private static void backups() throws java.io.IOException {
        File root = java.nio.file.Files.createTempDirectory("new-owner-key-backup").toFile();
        try {
            Set<String> scooters = Collections.singleton(BackupRegistry.SCOOTERS);
            String key = NewOwnerKey.key(P), made = madeItem(P, "88AA00000001", "", "");
            check(BackupRegistry.SCOOTERS.equals(BackupRegistry.category("app_settings", key)) && BackupRegistry.rule("app_settings", key).perProfile
                    && P.equals(BackupRegistry.rule("app_settings", key).profile(key)), "the record: Scooters & setup keys, per profile");
            for (String wizard : new String[]{"generated_profile_id", "created_profile_id", "profile_id"})
                check(BackupRegistry.rule("onboarding", wizard).excluded(), "setup's pointer stays out of backups: " + wizard);

            // A phone with the made key tied to A (no saved address), and setup pointing at it.
            BackupTestStore source = store(root, "source", made, P, A);
            source.put("onboarding", "generated_profile_id", P); source.put("onboarding", "created_profile_id", P); source.put("onboarding", "profile_id", P);
            byte[] tied = source.export(scooters);
            BackupArchive.Prepared staged = new BackupTestStore(new File(root, "peek")).stage(tied);
            check(A.equals(staged.preferences.get("app_settings").get(key)), "the backup holds the record");
            check(staged.preferences.get("onboarding").keySet().equals(Collections.singleton("onboarding_done")), "the backup holds none of setup's pointers: " + staged.preferences.get("onboarding"));

            // Restored on a fresh phone: the profile and its tie arrive together, so a second scooter is still refused.
            BackupTestStore fresh = new BackupTestStore(new File(root, "fresh"));
            fresh.restore(tied, scooters, false, null);
            check(A.equals(fresh.preferences().get("app_settings").get(key)) && BackupProfiles.find(BackupArchive.profiles(fresh.preferences()), P) != null,
                    "merge onto a fresh phone: the made key with its tie");
            check(NewOwnerKey.offer((String) fresh.preferences().get("app_settings").get(key), "", B) == NewOwnerKey.Offer.ELSEWHERE, "restored, a second scooter is refused");
            check(!fresh.preferences().get("onboarding").containsKey("generated_profile_id") && !fresh.preferences().get("onboarding").containsKey("created_profile_id"),
                    "restored: setup does not point at the made key, so never deletes it");

            // Merge onto a phone with the same profile and another record: this phone's record is never loosened.
            check(merged(root, "same-tied", made, A, NewOwnerKey.MADE).equals(A), "same profile, tied here, made in the backup: the tie stays");
            check(merged(root, "same-made", made, NewOwnerKey.MADE, A).equals(A), "same profile, made here, tied in the backup: tied");
            check(merged(root, "same-two", made, B, A).equals(B), "same profile, tied to B here and A in the backup: this phone's tie");
            check(merged(root, "same-offered", made, NewOwnerKey.OFFERED, NewOwnerKey.MADE).equals(NewOwnerKey.OFFERED), "same profile, offered here: stays offered");
            check(merged(root, "same-untied-tied", made, NewOwnerKey.OFFERED, A).equals(A), "same profile, untied here, tied in the backup: the backup's tie");
            // An older backup with no record: as before, no record means not a made key; it adds none and loosens none.
            check(merged(root, "old-here", made, A, null).equals(A), "an older backup leaves this phone's tie");
            check(merged(root, "old-none", made, null, null).isEmpty(), "an older backup adds no record");
            BackupTestStore old = new BackupTestStore(new File(root, "old-fresh"));
            old.restore(store(root, "old-source", made, P, null).export(scooters), scooters, false, null);
            check(!old.preferences().get("app_settings").containsKey(key) && BackupProfiles.find(BackupArchive.profiles(old.preferences()), P) != null,
                    "an older backup on a fresh phone: the key, no record");
            // The same profile ID holding another key here: the record describes the backup's key, so it isn't applied.
            BackupTestStore otherKey = store(root, "other-key", madeItem(P, "88BB00000002", "", ""), P, null);
            otherKey.restore(tied, scooters, false, null);
            check(!otherKey.preferences().get("app_settings").containsKey(key), "another key under the same ID: no record copied");

            // Renamed: the backup's scooter (saved, serial S) lands on this phone's profile Q for the same scooter.
            String q = "e0000000-0000-4000-8000-00000000000e", qKey = NewOwnerKey.key(q);
            BackupTestStore sameKey = store(root, "rename-same", madeItem(q, "88AA00000001", A, "SERIAL-S"), q, null);
            BackupTestStore renameSource = store(root, "rename-source", madeItem(P, "88AA00000001", A, "SERIAL-S"), P, A);
            sameKey.restore(renameSource.export(scooters), scooters, false, null);
            check(A.equals(sameKey.preferences().get("app_settings").get(qKey)), "renamed onto Q with the same key: the record follows, under Q's ID");
            check(BackupProfiles.find(BackupArchive.profiles(sameKey.preferences()), P) == null, "renamed: no second profile");
            BackupTestStore otherScooterKey = store(root, "rename-other", madeItem(q, "88CC00000003", A, "SERIAL-S"), q, null);
            otherScooterKey.restore(renameSource.export(scooters), scooters, false, null);
            check(!otherScooterKey.preferences().get("app_settings").containsKey(qKey) && !otherScooterKey.preferences().get("app_settings").containsKey(key),
                    "renamed onto Q with another key: no record");

            // Replace everything: the backup's records, but never loosening this phone's record for the same key.
            Set<String> all = BackupTestStore.all();
            BackupTestStore replaced = new BackupTestStore(new File(root, "replace-fresh"));
            replaced.restore(complete(root, "replace-src", made, A), all, true, null);
            check(A.equals(replaced.preferences().get("app_settings").get(key)), "Replace everything onto an empty phone: the tie arrives");
            BackupTestStore keeps = store(root, "replace-keeps", made, P, A);
            keeps.restore(complete(root, "replace-made", made, NewOwnerKey.MADE), all, true, null);
            check(A.equals(keeps.preferences().get("app_settings").get(key)), "Replace everything with an older made record: this phone's tie stays");
            BackupTestStore older = store(root, "replace-older", made, P, A);
            older.restore(complete(root, "replace-none", made, null), all, true, null);
            check(A.equals(older.preferences().get("app_settings").get(key)), "Replace everything with an older backup (no record): this phone's tie stays");
        } finally { AppDataArchive.deleteTree(root); }
    }

    /**
     * #972's F01: a typed key's record (SetupKeyOffers) travels with its profile in backups and restores by the made key's
     * rule (NewOwnerKey.merged), through the real BackupArchive and BackupTransaction (BackupTestStore). The decision
     * table: the record present (tied, untied, never offered) or absent (an older backup) × the restored phone meeting
     * the same or another scooter × Scooters merge (fresh phone, same profile, renamed onto another profile) or Replace
     * everything.
     */
    private static void setupBackups() throws java.io.IOException {
        File root = java.nio.file.Files.createTempDirectory("setup-key-backup").toFile();
        try {
            Set<String> scooters = Collections.singleton(BackupRegistry.SCOOTERS), all = BackupTestStore.all();
            String key = SetupKeyOffers.key(P), typed = madeItem(P, "0000000000A1", "", "");
            check(BackupRegistry.SCOOTERS.equals(BackupRegistry.category("app_settings", key)) && BackupRegistry.rule("app_settings", key).perProfile
                    && P.equals(BackupRegistry.rule("app_settings", key).profile(key)), "T0: the record: Scooters & setup keys, per profile");
            // T1: tied to A, backed up, restored on a fresh phone: the tie arrives with the profile; B is refused, A sent.
            byte[] tied = setupStore(root, "source", typed, P, A).export(scooters);
            check(A.equals(new BackupTestStore(new File(root, "peek")).stage(tied).preferences.get("app_settings").get(key)), "T1: the backup holds the tie");
            BackupTestStore fresh = new BackupTestStore(new File(root, "fresh"));
            fresh.restore(tied, scooters, false, null);
            String restored = (String) fresh.preferences().get("app_settings").get(key);
            check(A.equals(restored) && BackupProfiles.find(BackupArchive.profiles(fresh.preferences()), P) != null, "T1: merge onto a fresh phone: the typed key with its tie");
            check(NewOwnerKey.offer(restored, "", B) == NewOwnerKey.Offer.ELSEWHERE && NewOwnerKey.offer(restored, "", A) == NewOwnerKey.Offer.SEND,
                    "T1: the restored phone meets another scooter: nothing sent; the tied one: sent");
            check(!SetupKeyOffers.releasable(restored), "T1: restored and tied: setup never deletes it");
            check(!fresh.preferences().get("app_settings").containsKey(NewOwnerKey.key(P)), "T1: never restored as a made key (no popup)");
            // T2: a backup without Scooters & setup keys never carries it.
            byte[] prefsOnly = setupStore(root, "prefs-only", typed, P, A).export(Collections.singleton(BackupRegistry.PREFERENCES));
            check(!new BackupTestStore(new File(root, "peek-prefs")).stage(prefsOnly).preferences.get("app_settings").containsKey(key), "T2: App preferences alone: no record");
            // T3-T6: the same profile here: never loosened (the made key's rule).
            check(setupMerged(root, "same-made", typed, NewOwnerKey.MADE, A).equals(A), "T3: made here, tied in the backup: tied");
            check(setupMerged(root, "same-none", typed, null, A).equals(A), "T3: no record here, tied in the backup: tied");
            check(setupMerged(root, "same-tied", typed, A, NewOwnerKey.MADE).equals(A), "T4: tied here, made in the backup: the tie stays");
            check(setupMerged(root, "same-two", typed, B, A).equals(B), "T4: tied to B here and to A in the backup: this phone's tie");
            check(setupMerged(root, "same-offered", typed, NewOwnerKey.OFFERED, NewOwnerKey.MADE).equals(NewOwnerKey.OFFERED), "T5: offered here: stays offered");
            check(setupMerged(root, "same-untied-tied", typed, NewOwnerKey.OFFERED, A).equals(A), "T5: untied here, tied in the backup: the backup's tie");
            // T6: an older backup (before this record travelled) adds none and loosens none: the key sends as before.
            check(setupMerged(root, "old-here", typed, A, null).equals(A), "T6: an older backup leaves this phone's tie");
            check(setupMerged(root, "old-none", typed, null, null).isEmpty(), "T6: an older backup adds no record");
            // T7: the same profile ID holding another key here: the record describes the backup's key, so it isn't applied.
            BackupTestStore otherKey = setupStore(root, "other-key", madeItem(P, "0000000000B2", "", ""), P, null);
            otherKey.restore(tied, scooters, false, null);
            check(!otherKey.preferences().get("app_settings").containsKey(key), "T7: another key under the same ID: no record copied");
            // T8: renamed onto this phone's profile Q for the same scooter: the record follows under Q's ID only with the same key.
            String q = "e0000000-0000-4000-8000-00000000000e", qKey = SetupKeyOffers.key(q);
            byte[] saved = setupStore(root, "rename-source", madeItem(P, "0000000000A1", A, "SERIAL-S"), P, A).export(scooters);
            BackupTestStore sameKey = setupStore(root, "rename-same", madeItem(q, "0000000000A1", A, "SERIAL-S"), q, null);
            sameKey.restore(saved, scooters, false, null);
            check(A.equals(sameKey.preferences().get("app_settings").get(qKey)) && BackupProfiles.find(BackupArchive.profiles(sameKey.preferences()), P) == null,
                    "T8: renamed onto Q with the same key: the record follows, under Q's ID");
            BackupTestStore otherScooterKey = setupStore(root, "rename-other", madeItem(q, "0000000000C3", A, "SERIAL-S"), q, null);
            otherScooterKey.restore(saved, scooters, false, null);
            check(!otherScooterKey.preferences().get("app_settings").containsKey(qKey) && !otherScooterKey.preferences().get("app_settings").containsKey(key),
                    "T8: renamed onto Q with another key: no record");
            // T9: Replace everything: the backup's record arrives; this phone's tie for the same key is never loosened.
            BackupTestStore replaced = new BackupTestStore(new File(root, "replace-fresh"));
            replaced.restore(setupStore(root, "replace-src", typed, P, A).export(all), all, true, null);
            check(A.equals(replaced.preferences().get("app_settings").get(key)), "T9: Replace everything onto an empty phone: the tie arrives");
            BackupTestStore keeps = setupStore(root, "replace-keeps", typed, P, A);
            keeps.restore(setupStore(root, "replace-made", typed, P, NewOwnerKey.MADE).export(all), all, true, null);
            check(A.equals(keeps.preferences().get("app_settings").get(key)), "T9: Replace everything with a never-offered record: this phone's tie stays");
            BackupTestStore older = setupStore(root, "replace-older", typed, P, A);
            older.restore(setupStore(root, "replace-none", typed, P, null).export(all), all, true, null);
            check(A.equals(older.preferences().get("app_settings").get(key)), "T9: Replace everything with an older backup: this phone's tie stays");
            // T10: a restored profile with a saved scooter address: the address governs, as on the phone that saved it.
            check(NewOwnerKey.offer(A, A, B) == NewOwnerKey.Offer.SEND, "T10: a saved address governs a restored tie");
        } finally { AppDataArchive.deleteTree(root); }
    }
    /** A store whose one profile is {@code item}, with this setup-key record (SetupKeyOffers) for profile {@code id} (none when null). */
    private static BackupTestStore setupStore(File root, String name, String item, String id, String record) throws java.io.IOException {
        BackupTestStore s = store(root, name, item, id, null);
        if (record != null) s.put("app_settings", SetupKeyOffers.key(id), record);
        return s;
    }
    /** Profile P's setup-key record after a Scooters merge of a backup holding {@code incoming} onto a phone holding {@code here} ("" for none). */
    private static String setupMerged(File root, String name, String item, String here, String incoming) throws java.io.IOException {
        BackupTestStore phone = setupStore(root, name + "-phone", item, P, here);
        phone.restore(setupStore(root, name + "-backup", item, P, incoming).export(Collections.singleton(BackupRegistry.SCOOTERS)), Collections.singleton(BackupRegistry.SCOOTERS), false, null);
        Object kept = phone.preferences().get("app_settings").get(SetupKeyOffers.key(P));
        return kept == null ? "" : (String) kept;
    }

    /** A made key's profile item: an owner (role 0) with this key, address and serial ("" before any scooter took it). */
    private static String madeItem(String id, String identity, String mac, String serial) {
        return "{\"id\":\"" + id + "\",\"name\":\"New key\",\"identity\":\"" + identity + "\",\"role\":0,\"mac\":\"" + mac + "\",\"serial\":\"" + serial + "\",\"lastConnected\":0}";
    }
    /** A store whose one profile is {@code item}, with this record for profile {@code id} (none when null). */
    private static BackupTestStore store(File root, String name, String item, String id, String record) throws java.io.IOException {
        BackupTestStore s = new BackupTestStore(new File(root, name));
        s.put("profiles", "items", "[" + item + "]"); s.put("profiles", "active", id); s.put("onboarding", "onboarding_done", true);
        if (record != null) s.put("app_settings", NewOwnerKey.key(id), record);
        return s;
    }
    /** A complete backup (every category) of one made-key profile with this record. */
    private static byte[] complete(File root, String name, String item, String record) throws java.io.IOException {
        return store(root, name, item, P, record).export(BackupTestStore.all());
    }
    /** Profile P's record after a Scooters merge of a backup holding {@code incoming} onto a phone holding {@code here} ("" for none). */
    private static String merged(File root, String name, String item, String here, String incoming) throws java.io.IOException {
        BackupTestStore phone = store(root, name + "-phone", item, P, here);
        phone.restore(store(root, name + "-backup", item, P, incoming).export(Collections.singleton(BackupRegistry.SCOOTERS)), Collections.singleton(BackupRegistry.SCOOTERS), false, null);
        Object kept = phone.preferences().get("app_settings").get(NewOwnerKey.key(P));
        return kept == null ? "" : (String) kept;
    }

    /** Where the rules live in Android code: their order in the transport, setup and the backup table. */
    private static void transportOrder() {
        String ble = read("src/com/jjricks/volt/BleController.java");
        String auth = body(ble, "private void authenticate(){", "private boolean mayOffer(String address){");
        int sim = auth.indexOf("if(simulating())return;"), gate = auth.indexOf("if(gatt==null||!mayOffer(gatt.getDevice().getAddress()))return;");
        int frame = auth.indexOf("send(Protocol.auth(");
        check(sim >= 0 && sim < gate, "simulation returns before anything (never reaches the record)");
        check(gate > 0 && gate < frame, "mayOffer decides before the owner check is queued");
        check(auth.indexOf("send(Protocol.auth(", frame + 1) < 0 && ble.indexOf("Protocol.auth(") == ble.indexOf("send(Protocol.auth(") + 5,
                "authenticate() is BleController's only owner check");
        String may = body(ble, "private boolean mayOffer(String address){", "private void ownerRefused(");
        int saved = may.indexOf("profiles.hardwareMatch(profile.id,address,null)"), hook = may.indexOf("OnboardingScreen.keyOffered(context,profile.id,profile.mac,address)");
        check(saved > 0 && saved < hook, "saved-hardware refusal before the record, which gets the saved address (R4: the tie stops once one is saved)");
        check(may.contains("case ELSEWHERE:refused=M.bleFailedNewKeyElsewhere();") && may.contains("case UNSAVED:refused=M.bleFailedNewKeyUnsaved();")
                && may.indexOf("return true;") == may.indexOf("default:return true;") + 8, "only SEND lets the owner check go");
        check(may.contains("wanted=false;") && may.contains("failed(refused,false,"), "a refusal before the owner check: no reconnect");
        String refused = body(ble, "private void ownerRefused(String address,int code){", "\n");
        check(refused.indexOf("OnboardingScreen.keyRefused(context,profile.id,address);") >= 0
                && refused.indexOf("OnboardingScreen.keyRefused(") < refused.indexOf("failed(OWNER_REJECTED,false,"), "a refusal unties before the link fails");
        check(ble.contains("if(f.error()!=0){ownerRefused(f.error());return;}") && ble.contains("private void ownerRefused(int code){ownerRefused(gatt==null?null:gatt.getDevice().getAddress(),code);}")
                && count(ble, "failed(OWNER_REJECTED,") == 1, "the owner check's refusal is the only path to OWNER_REJECTED, through ownerRefused");
        // R3: no direct reconnect to the tie. With no saved address, connectLast scans and Connect shows the chooser, as on
        // main; the pick goes through connectDiscovered (the advertised model ID captured), then mayOffer.
        String last = body(ble, "public void connectLast(){", "\n");
        check(last.contains("if(p.mac.isEmpty())scan();else connect(p,p.mac);") && !ble.contains("connectAddress"), "connectLast: the saved address, else a scan (R3)");
        String main = read("src/com/jjricks/volt/MainActivity.java");
        check(main.contains("scooterService.ble.connectLast();if(profile.mac.isEmpty())showScanner(false);") && !main.contains("connectAddress"),
                "Connect opens the chooser whenever no scooter address is saved (R3)");
        String discovered = body(ble, "public void connectDiscovered(ScanResult result){", "\n    /**");
        check(discovered.indexOf("pendingAdvertised=id;") > 0 && discovered.indexOf("pendingAdvertised=id;") < discovered.indexOf("connect(p,mac);"), "the chooser's pick keeps its advertised model ID");
        String failure = body(ble, "private void failed(String text,boolean retry,ConnectionEventLog.Reason reason,int code){", "\n    private void notice(");
        check(failure.contains("boolean reconnect=retry&&wanted&&workAllowed()&&profile!=null&&!profile.mac.isEmpty();") && failure.contains("connect(profile,profile.mac);"),
                "the controller's own reconnect needs a saved address: none with an empty one (no loop, nowhere by itself)");

        String screen = read("src/com/jjricks/volt/OnboardingScreen.java");
        String offered = body(screen, "static NewOwnerKey.Offer keyOffered(Context context, String profileId, String savedMac, String address) {", "\n    }\n");
        check(offered.contains("NewOwnerKey.offerToAll(Arrays.asList(madeKeyRecords(context), setupKeyRecords(context)), profileId, savedMac, address);")
                && offered.contains("catch (RuntimeException failed) { return NewOwnerKey.Offer.UNSAVED; }"), "the tie and offer: one commit through NewOwnerKey.save, and a failure sends nothing");
        check(body(screen, "static void keyRefused(Context context, String profileId, String address) {", "\n    }\n").contains("NewOwnerKey.refusedBy(madeKeyRecords(context), profileId, address);"),
                "the untie goes through NewOwnerKey.save (R1)");
        check(body(screen, "private boolean recordMade(String id) {", "\n    }\n").contains("NewOwnerKey.recordNew(madeKeyRecords(host.activity()), id);"),
                "a new key's record goes through NewOwnerKey.save (R1)");
        String records = body(screen, "private static NewOwnerKey.Records madeKeyRecords(Context context) {", "\n    }\n");
        check(records.contains("return p.getString(key, null);") && records.contains("return (value == null ? edit.remove(key) : edit.putString(key, value)).commit();"),
                "the record's reads and writes are SharedPreferences' memory and commit()");
        check(count(screen, ".putString(NewOwnerKey.key(") == 0, "no other code writes a made key's record");
        check(screen.contains("return context.getSharedPreferences(\"app_settings\", Context.MODE_PRIVATE);"), "records live outside setup's preferences (R6)");
        String connect = body(screen, "private void toConnect() {", "private void afterProfile()");
        check(!connect.contains("keyOffered(") && !connect.contains("NewOwnerKey.key("), "setup's Connect page does not decide whether the key was offered");
        String make = body(screen, "private void makeNewKey() {", "private boolean recordMade(String id) {");
        check(make.indexOf("if (!recordMade(id))") > 0 && make.indexOf("if (!recordMade(id))") < make.indexOf("store.createMade(id,"),
                "a made key's record is on disk before its profile exists");
        String pending = body(screen, "private void applyPendingName() {", "\n    }\n");
        check(pending.contains("if (p == null || madeKey(p)) return;"), "a pending name never renames a made key (F03)");
        String refresh = body(screen, "@Override public void refresh() {", "\n    }\n");
        check(refresh.indexOf("if (step == IMPORT) leaveMadeKey();") > 0 && refresh.indexOf("leaveMadeKey();") < refresh.indexOf("applyPendingName();"),
                "Import leaves the made key before a pending name is applied (F03)");
        check(body(screen, "private void go(int next) {", "\n    }\n").contains("if (next == IMPORT) leaveMadeKey();"), "every way into Import leaves the made key (F03)");
        String leave = body(screen, "private void leaveMadeKey() {", "\n    }\n");
        check(leave.indexOf("if (!removableMade(made)) return;") > 0 && leave.indexOf("if (!removableMade(made)) return;") < leave.indexOf("service.ble.disconnect();")
                && leave.indexOf("service.ble.disconnect();") < leave.indexOf("if (mayRemoveCreated(made)) { store.remove(made.id); scooterSwitched(); }"),
                "Import removes only a never-offered key, after its connection ends");
        // Failure mode 8: every removal in setup is mayRemoveCreated's, or the undo of a key whose save failed before Connect.
        int makeAt = screen.indexOf("private void makeNewKey() {"), undoAt = screen.indexOf("if (!saved) {", makeAt), makeEnd = screen.indexOf("private boolean recordMade(", makeAt);
        int typedAt = screen.indexOf("private void saveIdentity() {"), typedUndo = screen.indexOf("if (!store.saveNow()) {", typedAt), typedEnd = screen.indexOf("keyNotSaved();", typedUndo);
        int removals = 0, guarded = 0, undo = 0;
        for (int at = screen.indexOf("store.remove("); at >= 0; at = screen.indexOf("store.remove(", at + 1)) {
            removals++;
            String line = screen.substring(screen.lastIndexOf('\n', at) + 1, screen.indexOf('\n', at));
            if (line.contains("mayRemoveCreated(")) guarded++;
            else if (at > undoAt && undoAt > makeAt && at < makeEnd) undo++;
            else if (at > typedUndo && typedUndo > typedAt && at < typedEnd && line.contains("store.remove(profile.id);")) undo++;
            else check(false, "a setup removal not guarded by mayRemoveCreated: " + line.trim());
        }
        check(removals == guarded + undo && undo == 2 && guarded >= 3, "setup removals: " + guarded + " through mayRemoveCreated, " + undo + " failed-save undos");
        String may2 = body(screen, "private boolean mayRemoveCreated(ScooterProfiles.Profile created) {", "\n    }\n");
        check(may2.indexOf("if (!created.mac.isEmpty()) return false;") >= 0 && may2.indexOf("if (!removableMade(created) || NewOwnerKey.offered(setupKeyRecord(host.activity(), created.id))) return false;") > 0, "mayRemoveCreated: accepted or offered made keys stay");
        check(body(screen, "private boolean removableMade(ScooterProfiles.Profile made) {", "\n    }\n").contains("record == null || NewOwnerKey.offered(record)"),
                "a made key without a readable record counts as offered");
        String registry = read("src/com/jjricks/volt/BackupRegistry.java");
        check(registry.contains("prefix(app, NewOwnerKey.PREFIX, String.class, SCOOTERS, true);"), "the record travels with its profile (BackupRegistry, R2)");
        String archive = read("src/com/jjricks/volt/BackupArchive.java");
        check(count(archive, "madeKeyRecord(result, ") == 2, "a merge and Replace everything both merge the record (BackupArchive)");
    }

    private static String body(String text, String start, String end) {
        int from = text.indexOf(start);
        check(from >= 0, "found: " + start);
        int to = text.indexOf(end, from + start.length());
        check(to > from, "end found after: " + start);
        return text.substring(from, to);
    }

    private static int count(String text, String part) { int n = 0; for (int at = text.indexOf(part); at >= 0; at = text.indexOf(part, at + 1)) n++; return n; }

    private static String readFile(File file) {
        try { return new String(java.nio.file.Files.readAllBytes(file.toPath()), java.nio.charset.StandardCharsets.UTF_8); }
        catch (java.io.IOException e) { throw new AssertionError("cannot read " + file, e); }
    }

    private static String read(String path) {
        try {
            return new String(java.nio.file.Files.readAllBytes(java.nio.file.Paths.get(path)), java.nio.charset.StandardCharsets.UTF_8);
        } catch (java.io.IOException e) { throw new AssertionError("cannot read " + path, e); }
    }

    /** Twelve hex digits starting 88: the shape of every key generate() makes. */
    private static boolean shaped(String key) { return key != null && key.matches("(?i)88[0-9a-f]{10}"); }

    private static void check(boolean ok, String what) {
        if (!ok) throw new AssertionError(what);
        assertions++;
    }
}
