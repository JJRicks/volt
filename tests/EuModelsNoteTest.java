package com.jjricks.volt;

import java.io.File;
import java.nio.file.Files;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * The scooter pages' "Limited features on EU models" note (owner, Dec 8 2026): when it applies
 * (ModelRegistry.regionLimitedBanner), its per-scooter dismissal (EuModelsNote) and that dismissal's backup round trip.
 */
public final class EuModelsNoteTest {
    private static int assertions;
    private static final String A = BackupTestStore.A, B = BackupTestStore.B, C = BackupArchiveTest.C;

    public static void main(String[] args) throws Exception {
        whenItApplies();
        dismissal();
        backup();
        System.out.println("EuModelsNoteTest: " + assertions + " assertions passed (unidentified, conflict, EU regions, USA bucket, "
                + "unknown region, no region-ruled control, dismissal per scooter, backup)");
    }

    private static boolean note(DeviceDescriptor d) { return ModelRegistry.regionLimitedBanner(d); }

    private static void whenItApplies() {
        // Unidentified or conflicting: the old "Limited controls on this model" banner only, whatever the region.
        for (DeviceDescriptor d : new DeviceDescriptor[]{ModelRegistryTest.serial("Q2547ZZ9ES7777777"), ModelRegistryTest.serial("Q2547ZZ9DE7777777"),
                ModelRegistryTest.both("Q2401ZZ9ES7777777", "24431")})
            check(ModelRegistry.limitedBanner(d) && !note(d), "unidentified or conflicting: the old banner only, never the EU note: " + d);

        // Identified, a known region outside the official app's USA bucket, Top speed region-ruled: the EU note.
        for (String area : new String[]{"DE", "FR", "ES", "IT", "NE", "GB"}) {
            DeviceDescriptor ut5 = ModelRegistryTest.serial("Q2538ZZ9" + area + "7777777"),
                    groupS = ModelRegistryTest.both("Q2443ZZ9" + area + "7777777", "24431"),
                    sim = DeviceDescriptor.simulated("24182", 0, area);
            for (DeviceDescriptor d : new DeviceDescriptor[]{ut5, groupS, sim}) {
                check(area.equals(d.region) && !ModelRegistry.limitedBanner(d), "fixture: identified with region " + area + ": " + d);
                check(ModelRegistry.rule("maximum_speed", d, null, null).reason == CapabilityResolver.Reason.REGION_RULE,
                        "fixture: Top speed is region-ruled in " + area + ": " + d);
                check(note(d), "identified + " + area + " + a region-ruled control: the EU note shows: " + d);
            }
        }

        // The official app's USA bucket (US, CN, RU): nothing is region-ruled, no note.
        for (String area : new String[]{"US", "CN", "RU"}) {
            for (DeviceDescriptor d : new DeviceDescriptor[]{ModelRegistryTest.serial("Q2538ZZ9" + area + "7777777"),
                    ModelRegistryTest.both("Q2443ZZ9" + area + "7777777", "24431"), DeviceDescriptor.simulated("24182", 0, area)})
                check(!note(d), "USA bucket " + area + ": no EU note: " + d);
        }

        // No serial region (sku() still says EUR, and Top speed is region-ruled for the OEM groups): never the note.
        DeviceDescriptor advertisedOnly = ModelRegistryTest.advertised("24431");
        check(advertisedOnly.region == null && "EUR".equals(advertisedOnly.sku())
                && ModelRegistry.rule("maximum_speed", advertisedOnly, null, null).reason == CapabilityResolver.Reason.REGION_RULE,
                "fixture: a group S model without a serial region has Top speed region-ruled");
        for (DeviceDescriptor d : new DeviceDescriptor[]{advertisedOnly, ModelRegistryTest.serial("Q2538ZZ9DE777777"),
                DeviceDescriptor.simulated("", 0), DeviceDescriptor.simulated("24182", 0, null), DeviceDescriptor.simulated("24182", 0, "de")})
            check(d.region == null && !note(d), "region unknown: no EU note: " + d);
        check(!note(null), "no descriptor: no note");

        // Identified, outside the USA bucket, but no control is region-ruled (a model without Top speed): no note.
        for (String[] model : new String[][]{{"2504", "25041"}, {"2808", "28081"}}) {
            DeviceDescriptor d = ModelRegistryTest.both("Q" + model[0] + "ZZ9DE7777777", model[1]);
            check(!ModelRegistry.limitedBanner(d) && "DE".equals(d.region), "fixture: identified in DE: " + d);
            boolean anyRegionRule = false;
            for (ScooterCommands.Feature f : ScooterCommands.catalog())
                anyRegionRule |= ModelRegistry.rule(f.key, d, null, null).reason == CapabilityResolver.Reason.REGION_RULE;
            check(!anyRegionRule && ModelRegistry.rule("maximum_speed", d, null, null).reason == CapabilityResolver.Reason.MODEL_EXCLUDED,
                    "fixture: " + model[1] + " has no Top speed and nothing region-ruled");
            check(!note(d), "no region-ruled control: no EU note: " + d);
        }
    }

    private static void dismissal() {
        Map<String, Object> stored = new LinkedHashMap<>();
        check(EuModelsNote.key(A).equals("eu_models_note_hidden" + A), "the key is the prefix and the profile id");
        check(shows(true, A, stored) && shows(true, B, stored), "not dismissed: shows for each scooter");
        stored.put(EuModelsNote.key(A), true);
        check(!shows(true, A, stored), "dismissed: never again for that scooter (reconnects read the same stored answer)");
        check(shows(true, B, stored), "another scooter still shows it");
        check(!shows(false, B, stored), "a model the note doesn't apply to: none");
        check(!EuModelsNote.shows(true, null, false) && !EuModelsNote.shows(true, "", false), "no saved scooter to remember the × against: none");

        // Simulating (#1010 F05): the × is never stored on the active saved scooter; it lasts this session only, and a
        // stored real dismissal doesn't hide the simulator's note either.
        check(EuModelsNote.stored(false) && !EuModelsNote.stored(true), "only a real connection's × is stored");
        check(EuModelsNote.dismissed(false, true, false) && !EuModelsNote.dismissed(false, false, true), "real connection: the stored answer only");
        check(EuModelsNote.dismissed(true, false, true) && !EuModelsNote.dismissed(true, true, false), "simulating: this session's answer only");
        Map<String, Object> phone = new LinkedHashMap<>(); java.util.Set<String> session = new java.util.HashSet<>();
        dismiss(true, A, phone, session);
        check(phone.isEmpty() && session.contains(A), "a × while simulating writes nothing to the phone's preferences: " + phone);
        check(!EuModelsNote.shows(true, A, EuModelsNote.dismissed(true, Boolean.TRUE.equals(phone.get(EuModelsNote.key(A))), session.contains(A))),
                "and hides the simulator's note for the rest of the session");
        check(EuModelsNote.shows(true, A, EuModelsNote.dismissed(false, Boolean.TRUE.equals(phone.get(EuModelsNote.key(A))), session.contains(A))),
                "the real scooter still shows its note on a real connection");
        dismiss(false, A, phone, session);
        check(Boolean.TRUE.equals(phone.get(EuModelsNote.key(A))), "a real connection's × is stored");
    }

    /** As MainActivity.dismissEuModelsNote: stored on a real connection, this session only while simulating. */
    private static void dismiss(boolean simulating, String profile, Map<String, Object> phone, java.util.Set<String> session) {
        if (EuModelsNote.stored(simulating)) phone.put(EuModelsNote.key(profile), true); else session.add(profile);
    }

    private static boolean shows(boolean applies, String profile, Map<String, Object> stored) {
        return EuModelsNote.shows(applies, profile, Boolean.TRUE.equals(stored.get(EuModelsNote.key(profile))));
    }

    private static void backup() throws Exception {
        BackupRegistry.Rule rule = BackupRegistry.rule("app_settings", EuModelsNote.key(A));
        check(rule != null && rule.perProfile && rule.type == Boolean.class && BackupRegistry.SCOOTER_PREFERENCES.equals(rule.category)
                && A.equals(rule.profile(EuModelsNote.key(A))), "registered: a per-scooter Boolean in Scooter preferences");
        File root = Files.createTempDirectory("volt-eu-models-note-").toFile();
        try {
            BackupTestStore source = BackupTestStore.rich(new File(root, "source"));
            source.put("app_settings", EuModelsNote.key(A), true);
            byte[] complete = source.export(BackupTestStore.all());

            BackupTestStore fresh = new BackupTestStore(new File(root, "fresh"));
            fresh.restore(complete, BackupTestStore.all(), true, null);
            Map<String, Object> app = fresh.preferences().get("app_settings");
            check(Boolean.TRUE.equals(app.get(EuModelsNote.key(A))) && !app.containsKey(EuModelsNote.key(B)),
                    "Replace everything: dismissed on A again, B still shows it: " + app.get(EuModelsNote.key(A)));

            BackupTestStore phone = BackupArchiveTest.phone(new File(root, "merge"));
            BackupArchive.Prepared staged = phone.stage(complete);
            Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, B);
            BackupTransaction.apply(phone, BackupArchive.plan(phone, staged, BackupTestStore.all(), false, chosen));
            Map<String, Object> merged = phone.preferences().get("app_settings");
            check(Boolean.TRUE.equals(merged.get(EuModelsNote.key(C))) && !merged.containsKey(EuModelsNote.key(A)),
                    "a merge moves the dismissal onto the scooter A is mapped to: " + merged.get(EuModelsNote.key(C)));
        } finally {
            BackupTestStore.delete(root);
        }
    }

    private static void check(boolean condition, String message) { assertions++; if (!condition) throw new AssertionError(message); }
}
