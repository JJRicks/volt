package com.jjricks.volt;

import java.io.*;
import java.nio.ByteBuffer;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.StandardCopyOption;
import java.util.*;
import java.util.zip.*;
import javax.crypto.SecretKey;

/**
 * Category backups (`.voltbackup` payload version 2) and the read-only restore plan, without
 * Android APIs. Every new file uses the version 1 record encryption unchanged. Staging also
 * accepts the older full backup, `.voltrides`, dashboard layouts and pairing-only owner files. Nothing here changes
 * live data: BackupTransaction applies an approved Plan. The caller pauses every app writer first.
 */
final class BackupArchive {
    static final String FORMAT = "volt-app-data", LAYOUT_SOURCE = "layout-file", SKIP = "", NO_SCOOTER = "unconfigured";
    static final int VERSION = 2, MAX_MANIFEST = 1024 * 1024, MAX_LAYOUT = 1024 * 1024, MAX_OWNER = 16 * 1024;
    static final long HISTORY_BYTES = 64L * 1024 * 1024;
    /** File kinds recognised by content, never by name. */
    static final int UNSUPPORTED = 0, ENCRYPTED = 1, RIDE_FILE = 2, LAYOUT_FILE = 3;
    static final String[] CATEGORIES = BackupRegistry.CATEGORIES;
    private static final String MANIFEST = "manifest.bin", UNASSIGNED = "prefs/unassigned.bin", DATABASE = "database/" + AppDataArchive.DATABASE;
    private static final String UUID_PATTERN = "[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}";
    private static final String[] RECORDING_FOLDERS = {"rides", "phone-rides", "charge-recordings"};
    /** Beside a stage's data: each journal a merge plan re-associated, as the backup held it (keepOriginal). A ride's own
     * journal is kept only when writing it back can't give it; otherwise an empty `<name>.written` says the stage's journal
     * is such a rewrite (rewrite(), #1042 r1 F03). */
    private static final String ORIGINALS = "originals", WRITTEN = ".written";

    /** Android supplies preferences, SQLite and layout validation; tests supply fakes and faults. */
    interface Storage extends AppDataArchive.Storage {
        /** Profile IDs (the `profiles.name` rows) of a validated history database. */
        Set<String> historyProfiles(File database) throws IOException;
        /** Write a closed, checked copy of `live` (may be absent) plus `incoming` rows, remapped by
         * source → destination profile, this phone's rows winning, pruned to the history limit. */
        void mergeHistory(File live, File incoming, Map<String, String> mapping, File out) throws IOException;
        /** A validated layout file as {dashboard, columns, slot 1, slot 2, slot 3}; a null slot is empty. */
        String[] dashboardLayout(String json) throws IOException;
        default void validateProfiles(String items) throws IOException { }
        default long usableSpace(File directory) { return directory.getUsableSpace(); }
        /** Fault injection at a named transaction boundary. */
        default void step(String boundary) throws IOException { }
        /** Where this call reports how far it has got (the Restore screen's bar); none by default. */
        default RestoreProgress progress() { return RestoreProgress.NONE; }
    }
    static final class Source {
        final String id, name, serial;
        Source(String id, String name, String serial) { this.id = id; this.name = name; this.serial = serial; }
    }
    /** One staged ride (with its sidecars) or charge. */
    static final class Recording {
        final String id, path, profile; final long wall, mono; final boolean readable;
        final List<String> group; // paths below files/, sidecars first, journal last
        Recording(String id, String path, String profile, long wall, long mono, boolean readable, List<String> group) {
            this.id = id; this.path = path; this.profile = profile; this.wall = wall; this.mono = mono; this.readable = readable; this.group = group;
        }
    }
    static final class Prepared {
        final String kind; // v2, v1, rides, layout or owner (pairing access only)
        final File directory, data;
        final long createdAtMs; final boolean complete;
        /** Categories in the file, in registry order, with an item count for the preview. */
        final LinkedHashMap<String, Integer> categories;
        final LinkedHashMap<String, Source> sources;
        final Map<String, Map<String, Object>> preferences;
        final List<BackupProfiles.Profile> profiles;
        final List<Recording> rides, charges;
        final List<String> orphans;
        final Set<String> history;
        final int fileCount, preferenceCount; final long totalBytes;
        boolean consumed;
        /** The version code of the app that made the backup, from its manifest (v2); 0 where the format records none. */
        int appVersionCode;
        /** Rides a review compared for another scooter without writing them (mappedDigest, #1042 r1 F03): by file, the
         * scooter and the file as it was (identity, size, date) with the digest worked out. Any thread. */
        final Map<String, Object[]> mapped = new java.util.concurrent.ConcurrentHashMap<>();
        Prepared(String kind, File directory, File data, long created, boolean complete, LinkedHashMap<String, Integer> categories, LinkedHashMap<String, Source> sources,
                Map<String, Map<String, Object>> preferences, List<BackupProfiles.Profile> profiles, List<Recording> rides, List<Recording> charges, List<String> orphans,
                Set<String> history, int files, long bytes) {
            this.kind = kind; this.directory = directory; this.data = data; createdAtMs = created; this.complete = complete; this.categories = categories; this.sources = sources;
            this.preferences = preferences; this.profiles = profiles; this.rides = rides; this.charges = charges; this.orphans = orphans; this.history = history;
            fileCount = files; totalBytes = bytes; int count = 0; for (Map<String, Object> values : preferences.values()) count += values.size(); preferenceCount = count;
        }
        boolean encrypted() { return kind.equals("v2") || kind.equals("v1"); }
    }
    /** Where one backup scooter's data goes. `suggested` is pre-chosen; null needs a choice. */
    static final class Destination {
        final String source, name, suggested; final boolean addable;
        /** Same-account owner profiles are choices, never proof of a physical scooter match. */
        final List<String> accountMatches;
        Destination(String source, String name, String suggested, boolean addable, List<String> accountMatches) {
            this.source = source; this.name = name; this.suggested = suggested; this.addable = addable;
            this.accountMatches = Collections.unmodifiableList(new ArrayList<>(accountMatches));
        }
    }
    static final class Plan {
        final Prepared prepared; final Set<String> categories; final boolean replace;
        final Map<String, String> mapping, historyMapping;
        final List<String> additions, lines;
        /** The review as the screen shows it, one entry per line: a Msg, or English text not moved to the
         * catalog yet. `lines` holds the same lines in English, for logs, tests and approval checks. */
        final List<CharSequence> messages;
        final Map<String, Map<String, Object>> preferences;
        final boolean history;
        /** This phone's recordings folders when planned (recordingsSeen): what Replace everything removes. */
        final String recordings;
        Plan(Prepared prepared, Set<String> categories, boolean replace, Map<String, String> mapping, Map<String, String> historyMapping, List<String> additions,
                List<CharSequence> messages, Map<String, Map<String, Object>> preferences, boolean history, String recordings) {
            this.prepared = prepared; this.categories = Collections.unmodifiableSet(categories); this.replace = replace; this.mapping = Collections.unmodifiableMap(mapping);
            this.historyMapping = Collections.unmodifiableMap(historyMapping); this.additions = Collections.unmodifiableList(additions);
            this.messages = Collections.unmodifiableList(new ArrayList<>(messages)); this.lines = Collections.unmodifiableList(english(messages));
            this.preferences = preferences; this.history = history; this.recordings = recordings;
        }
        private static List<String> english(List<CharSequence> messages) {
            List<String> result = new ArrayList<>();
            for (CharSequence message : messages) result.add(message instanceof Msg ? ((Msg) message).english() : message.toString());
            return result;
        }
        /** Same effect on the same live data, so an approval still describes what apply will do. Replace everything removes
         * every recording here, so a ride or charge saved, or still being written, since the review needs a fresh one; a merge
         * removes none (its lines already count what it adds against what is here). */
        boolean same(Plan other) {
            return other != null && replace == other.replace && additions.equals(other.additions) && lines.equals(other.lines) && preferences.equals(other.preferences)
                    && historyMapping.equals(other.historyMapping) && history == other.history && (!replace || recordings.equals(other.recordings));
        }
    }
    /**
     * One file a backup holds. A compressed charge journal (ChargeSessionStore) travels plain, so an older Volt restores
     * it: `length` is then its plain length and `disk` its size on disk, which the write checks for changes.
     */
    private static final class Entry {
        final String name, category; final File file; final long length, disk; final boolean inflate;
        Entry(String name, String category, File file) { this(name, category, file, file.length(), false); }
        Entry(String name, String category, File file, long length, boolean inflate) {
            this.name = name; this.category = category; this.file = file; this.length = length; this.inflate = inflate; disk = file.length();
        }
    }
    /** The exact plain length of each compressed journal, read through once; a corrupt one travels as it is, unreadable. */
    private static List<Entry> exact(List<Entry> entries) throws IOException {
        List<Entry> result = new ArrayList<>();
        for (Entry entry : entries) {
            if (!entry.inflate) { result.add(entry); continue; }
            long plain = ChargeSessionStore.plainLength(entry.file);
            result.add(plain < 0 ? new Entry(entry.name, entry.category, entry.file) : new Entry(entry.name, entry.category, entry.file, plain, true));
        }
        return result;
    }
    /**
     * The plain bytes a backup of these categories holds, as write() packs them: each charge journal at its exact plain
     * length read through (exact()), a corrupt one at its own size, never its unchecked size field. BackupSaveCheck's room check.
     */
    static long unpacked(Storage storage, Collection<String> categories) throws IOException {
        long total = 0; for (Entry entry : exact(collect(storage, new HashSet<>(categories)))) total += entry.length; return total;
    }
    private BackupArchive() { }

    // ---- Export ------------------------------------------------------------------------------

    /** Cheap counts for the Back up list: {items, bytes} per category. Files are listed, not parsed. */
    static LinkedHashMap<String, long[]> inventory(Storage storage) throws IOException {
        Map<String, Map<String, Object>> live = storage.preferences();
        LinkedHashMap<String, long[]> result = new LinkedHashMap<>();
        for (String category : CATEGORIES) result.put(category, new long[2]);
        result.get(BackupRegistry.SCOOTERS)[0] = profiles(backupView(live)).size();
        result.get(BackupRegistry.DASHBOARDS)[0] = perProfile(live, BackupRegistry.DASHBOARDS).size();
        result.get(BackupRegistry.SCOOTER_PREFERENCES)[0] = perProfile(live, BackupRegistry.SCOOTER_PREFERENCES).size();
        result.get(BackupRegistry.PREFERENCES)[0] = subset(live, BackupRegistry.PREFERENCES).get("app_settings").size();
        for (Entry entry : collect(storage, new HashSet<>(Arrays.asList(CATEGORIES)))) {
            long[] count = result.get(entry.category); count[1] += entry.length;
            if (entry.name.startsWith("files/rides/") || entry.name.startsWith("files/charge-recordings/") || entry.name.equals(DATABASE)) count[0]++;
        }
        return result;
    }

    /** Unreadable saved data still requires an explicit Replace everything choice. A complete
     * backup must remain usable for repair without trusting the destination's profile JSON. */
    static boolean hasData(Storage storage) {
        try {
            if (!ScooterProfiles.unreadableTexts(unreadable(backupView(storage.preferences()))).isEmpty()) return true;
            Map<String, long[]> counts = inventory(storage);
            for (String category : new String[]{BackupRegistry.SCOOTERS, BackupRegistry.RIDES, BackupRegistry.CHARGES, BackupRegistry.HISTORY})
                if (counts.get(category)[0] > 0) return true;
            return false;
        } catch (IOException unreadable) { return true; }
    }

    /** Encrypt the selected categories; selecting all seven makes a complete backup. */
    static void write(Storage storage, OutputStream output, char[] password, Collection<String> selected) throws IOException {
        AppDataArchive.requirePassword(password); AppDataArchive.ensureNoTransaction(storage); AppDataArchive.checkDatabaseClosed(storage);
        Set<String> categories = new LinkedHashSet<>();
        for (String category : CATEGORIES) if (selected.contains(category)) categories.add(category);
        if (categories.isEmpty() || categories.size() != new HashSet<>(selected).size()) throw new BackupException(M.backupEngineChooseWhatBackUp());
        boolean complete = categories.size() == CATEGORIES.length;
        // Saved scooters Volt holds (ScooterProfiles.held) go in as Set aside would leave them: items every restore takes,
        // and the rest, byte for byte, in profiles.unreadable. Only the backup's copy changes.
        Map<String, Map<String, Object>> live = backupView(copy(storage.preferences()));
        // A phone still holding the retired Route CSV switch backs it up as the one switch (the ride JSON key), so an
        // older Volt restores auto-save as its ride JSON switch. Only the backup's copy changes.
        RideAutoExport.normalize(live.get("app_settings"));
        LinkedHashMap<String, byte[]> prefs = new LinkedHashMap<>();
        try {
            for (String category : categories) { Map<String, Map<String, Object>> values = subset(live, category); if (count(values) > 0) prefs.put("prefs/" + category + ".bin", encode(values)); }
            if (complete) { Map<String, Map<String, Object>> values = unassigned(live); if (count(values) > 0) prefs.put(UNASSIGNED, encode(values)); }
            List<Entry> files = exact(collect(storage, categories));
            LinkedHashMap<String, long[]> totals = new LinkedHashMap<>();
            for (String category : categories) totals.put(category, new long[2]);
            long total = 0;
            for (Map.Entry<String, byte[]> entry : prefs.entrySet()) {
                total = AppDataArchive.addBounded(total, entry.getValue().length, AppDataArchive.MAX_BYTES);
                String category = entry.getKey().equals(UNASSIGNED) ? null : entry.getKey().substring(6, entry.getKey().length() - 4);
                if (category != null) { totals.get(category)[0]++; totals.get(category)[1] += entry.getValue().length; }
            }
            for (Entry entry : files) { total = AppDataArchive.addBounded(total, entry.length, AppDataArchive.MAX_BYTES); totals.get(entry.category)[0]++; totals.get(entry.category)[1] += entry.length; }
            if (prefs.size() + files.size() > AppDataArchive.MAX_ENTRIES) throw new BackupException(M.backupEngineThereTooManyFiles());
            // Names and serials let a restore map rides and settings to a scooter; credentials stay in the Scooters category.
            List<BackupProfiles.Profile> table = new ArrayList<>();
            if (!categories.equals(Collections.singleton(BackupRegistry.PREFERENCES))) try { table = profiles(live); } catch (IOException unreadable) { /* The items still travel exactly. */ }
            ByteArrayOutputStream manifestBytes = new ByteArrayOutputStream(); DataOutputStream manifest = new DataOutputStream(manifestBytes);
            manifest.writeUTF(FORMAT); manifest.writeInt(VERSION); manifest.writeLong(System.currentTimeMillis()); manifest.writeInt(storage.versionCode());
            manifest.writeInt(BackupRegistry.VERSION); manifest.writeBoolean(complete);
            manifest.writeInt(totals.size());
            for (Map.Entry<String, long[]> entry : totals.entrySet()) { manifest.writeUTF(entry.getKey()); manifest.writeInt((int) entry.getValue()[0]); manifest.writeLong(entry.getValue()[1]); }
            manifest.writeInt(table.size());
            for (BackupProfiles.Profile p : table) { manifest.writeUTF(bounded(p.id, 128)); manifest.writeUTF(bounded(p.name, 200)); manifest.writeUTF(bounded(p.serial, 128)); }
            manifest.writeInt(prefs.size() + files.size()); manifest.writeLong(total); manifest.flush();
            if (manifestBytes.size() > MAX_MANIFEST) throw new BackupException(M.backupEngineBackupMetadataTooLarge());
            byte[] header = AppDataArchive.header(); SecretKey key = AppDataArchive.key(password, header);
            output.write(header);
            AppDataArchive.RecordOutput encrypted = new AppDataArchive.RecordOutput(output, header, key);
            ZipOutputStream zip = new ZipOutputStream(encrypted);
            try {
                zip.putNextEntry(new ZipEntry(MANIFEST)); manifestBytes.writeTo(zip); zip.closeEntry();
                for (Map.Entry<String, byte[]> entry : prefs.entrySet()) { zip.putNextEntry(new ZipEntry(entry.getKey())); zip.write(entry.getValue()); zip.closeEntry(); }
                byte[] buffer = new byte[AppDataArchive.BLOCK];
                for (Entry entry : files) {
                    if (entry.file.length() != entry.disk) throw new BackupException(M.backupEngineAppDataChangedDuringBackupTryAgain());
                    zip.putNextEntry(new ZipEntry(entry.name));
                    long copied;
                    try (InputStream in = entry.inflate ? ChargeSessionStore.open(entry.file) : new FileInputStream(entry.file)) {
                        copied = AppDataArchive.copy(in, zip, buffer, AppDataArchive.fileLimit(entry.name));
                    } catch (ZipException | EOFException changed) { copied = -1; } // A compressed charge rewritten mid-read.
                    if (copied != entry.length || entry.file.length() != entry.disk) throw new BackupException(M.backupEngineAppDataChangedDuringBackupTryAgain());
                    zip.closeEntry();
                }
                zip.finish(); encrypted.finish(); output.flush();
            } finally { try { zip.close(); } catch (IOException ignored) { } encrypted.clear(); }
        } finally { for (byte[] bytes : prefs.values()) Arrays.fill(bytes, (byte) 0); }
    }
    /** Durable files of the selected categories, sorted. Temporary repair and mapping files are skipped. */
    private static List<Entry> collect(Storage storage, Set<String> categories) throws IOException {
        List<Entry> result = new ArrayList<>();
        for (String folderName : RECORDING_FOLDERS) {
            String category = folderName.equals("charge-recordings") ? BackupRegistry.CHARGES : BackupRegistry.RIDES;
            if (!categories.contains(category)) continue;
            File folder = new File(storage.files(), folderName); File[] children = folder.listFiles();
            if (folder.exists() && (children == null || Files.isSymbolicLink(folder.toPath()))) throw new BackupException(M.backupEngineRecordingFolderCouldNotRead());
            if (children != null) for (File child : children) {
                String name = "files/" + folderName + "/" + child.getName();
                if (!AppDataArchive.allowedFile(name)) { if (child.getName().endsWith(".repair") || child.getName().endsWith(".mapping")) continue; throw new BackupException(M.backupEngineUnsupportedRecordingFileNeedsAttention()); }
                if (Files.isSymbolicLink(child.toPath()) || !child.isFile() || !child.getCanonicalFile().getParentFile().equals(folder.getCanonicalFile())) throw new BackupException(M.backupEngineUnexpectedRecordingFile());
                if (child.length() > AppDataArchive.fileLimit(name)) throw new BackupException(M.backupEngineOneRecordingTooLargeBackup());
                // A compressed charge journal is backed up plain (its size here a cheap hint; the write reads it through).
                if (category.equals(BackupRegistry.CHARGES) && ChargeSessionStore.compressed(child))
                    result.add(new Entry(name, category, child, ChargeSessionStore.plainLengthHint(child), true));
                else result.add(new Entry(name, category, child));
            }
        }
        File database = storage.database();
        if (categories.contains(BackupRegistry.HISTORY) && database.exists()) {
            if (Files.isSymbolicLink(database.toPath()) || !database.isFile() || database.length() > HISTORY_BYTES) throw new BackupException(M.backupEngineHistoryStorageNotSupported());
            result.add(new Entry(DATABASE, BackupRegistry.HISTORY, database));
        }
        Collections.sort(result, (a, b) -> a.name.compareTo(b.name));
        return result;
    }

    // ---- Staging -----------------------------------------------------------------------------

    /** Recognise a picked file from its first bytes, so a password is asked only when needed. */
    static int sniff(byte[] head, int length) {
        if (length >= 7 && new String(head, 0, 7, StandardCharsets.ISO_8859_1).equals("VOLTBKP")) return ENCRYPTED;
        if (length >= 4 && head[0] == 'P' && head[1] == 'K' && head[2] == 3 && head[3] == 4) return RIDE_FILE;
        int i = length >= 3 && (head[0] & 0xff) == 0xef && (head[1] & 0xff) == 0xbb && (head[2] & 0xff) == 0xbf ? 3 : 0;
        while (i < length && " \t\r\n".indexOf(head[i]) >= 0) i++;
        return i < length && head[i] == '{' ? LAYOUT_FILE : UNSUPPORTED;
    }
    /** Authenticate, extract with bounds and validate into private staging. A password is needed
     * only for an encrypted file. Live data never changes here. */
    static Prepared stage(Storage storage, InputStream input, char[] password) throws IOException {
        AppDataArchive.ensureNoTransaction(storage);
        BufferedInputStream in = new BufferedInputStream(input, 65536); in.mark(64);
        byte[] head = new byte[64]; int length = 0;
        for (int n; length < head.length && (n = in.read(head, length, head.length - length)) > 0; ) length += n;
        in.reset();
        switch (sniff(head, length)) {
            case ENCRYPTED: return encrypted(storage, in, password);
            case RIDE_FILE: return rides(storage, in);
            case LAYOUT_FILE: return jsonFile(storage, in);
            default: throw new BackupException(M.backupEngineChooseVoltBackupFile());
        }
    }
    static void discard(Storage storage, Prepared prepared) throws IOException {
        if (prepared != null && !prepared.consumed && AppDataArchive.isStage(storage, prepared.directory)) { AppDataArchive.deleteTree(prepared.directory); prepared.consumed = true; }
    }
    private static File newStage(Storage storage) throws IOException {
        AppDataArchive.mkdir(storage.work());
        File directory = new File(storage.work(), "stage-" + UUID.randomUUID()); AppDataArchive.mkdir(directory); return directory;
    }
    private static IOException failed(File directory, Exception failure) {
        try { AppDataArchive.deleteTree(directory); } catch (IOException cleanup) { failure.addSuppressed(cleanup); }
        return failure instanceof IOException ? (IOException) failure : new BackupException(M.backupEngineBackupCouldNotOpened(), failure);
    }
    private static Prepared encrypted(Storage storage, InputStream in, char[] password) throws IOException {
        AppDataArchive.requirePassword(password);
        File directory = newStage(storage);
        RestoreProgress progress = storage.progress();
        // Decrypting takes the first tenth of the bar; extract() splits the rest once the backup's own list of contents is read.
        progress.plan(new int[]{RestoreProgress.UNPACKING, RestoreProgress.UNPACKING}, new long[]{1, 9});
        progress.step(RestoreProgress.UNPACKING, progress.sourceBytes(), RestoreProgress.UNCOUNTED);
        try {
            File payload = new File(directory, "payload.zip");
            // Authenticate every record, including the terminal record, before interpreting ZIP input. The payload is this
            // stage's own temporary copy, read back at once and removed: no sync (a stage never outlives a restart).
            try (FileOutputStream out = new FileOutputStream(payload)) { AppDataArchive.decrypt(progress.counting(in), out, password); }
            File data = new File(directory, "data"); AppDataArchive.mkdir(data);
            String format;
            try (ZipInputStream zip = new ZipInputStream(new BufferedInputStream(new FileInputStream(payload)))) {
                ZipEntry first = zip.getNextEntry();
                if (first == null || first.isDirectory() || !MANIFEST.equals(first.getName())) throw new BackupException(M.backupEngineNotSupportedVoltApp());
                format = new DataInputStream(new ByteArrayInputStream(AppDataArchive.readBounded(zip, MAX_MANIFEST))).readUTF();
            }
            Prepared result;
            if ("volt-full-app-data".equals(format)) {
                // An older (v1) backup lists its sizes only inside what it unpacks, and that reports nothing: its unpacking
                // has no total, so the bar moves on its own after a moment instead of holding at a tenth (#1038 F01).
                progress.step(RestoreProgress.UNPACKING, 0, RestoreProgress.UNCOUNTED);
                AppDataArchive.Prepared legacy = AppDataArchive.extract(storage, payload, data);
                planChecks(progress, 0, legacy.totalBytes, 0, 0);
                AppDataArchive.deleteTree(new File(data, "preferences.bin"));
                result = finish(storage, "v1", directory, data, legacy.createdAtMs, true, Arrays.asList(CATEGORIES), legacy.preferences, null, legacy.fileCount, legacy.totalBytes);
            } else if (FORMAT.equals(format)) result = extract(storage, payload, directory, data);
            else throw new BackupException(M.backupEngineUnsupportedBackupFormat());
            if (!payload.delete()) throw new BackupException(M.backupEngineCouldNotRemoveTemporaryBackup());
            return result;
        } catch (Exception failure) { throw failed(directory, failure); }
    }
    private static Prepared extract(Storage storage, File archive, File directory, File data) throws IOException {
        Map<String, Map<String, Object>> prefs = new LinkedHashMap<>();
        LinkedHashMap<String, long[]> declared = new LinkedHashMap<>(), actual = new LinkedHashMap<>();
        LinkedHashMap<String, Source> table = new LinkedHashMap<>();
        long created, expectedBytes, total = 0; int expectedEntries, entries = 0, fileCount = 0, appCode; boolean complete;
        RestoreProgress progress = storage.progress();
        // Each unpacked file is synced to storage on another thread while the next is written; all are synced before staging ends.
        try (RestoreWorkers syncs = new RestoreWorkers(); ZipInputStream zip = new ZipInputStream(new BufferedInputStream(new FileInputStream(archive)))) {
            zip.getNextEntry();
            DataInputStream in = new DataInputStream(new ByteArrayInputStream(AppDataArchive.readBounded(zip, MAX_MANIFEST)));
            if (!FORMAT.equals(in.readUTF()) || in.readInt() != VERSION) throw new BackupException(M.backupEngineUnsupportedBackupFormat());
            created = in.readLong(); int app = in.readInt(), registry = in.readInt(); complete = in.readBoolean(); appCode = app;
            if (created <= 0 || app <= 0 || app > storage.versionCode() || registry <= 0 || registry > BackupRegistry.VERSION) throw new BackupException(M.backupEngineBackupNeedsNewerApp());
            int categories = in.readInt(); if (categories < 1 || categories > CATEGORIES.length) throw new BackupException(M.backupEngineBackupInvalidMetadata());
            for (int i = 0; i < categories; i++) {
                String id = in.readUTF(); int items = in.readInt(); long bytes = in.readLong();
                if (!BackupRegistry.known(id) || items < 0 || items > AppDataArchive.MAX_ENTRIES || bytes < 0 || bytes > AppDataArchive.MAX_BYTES || declared.put(id, new long[]{items, bytes}) != null) throw new BackupException(M.backupEngineBackupInvalidCategories());
            }
            if (complete && declared.size() != CATEGORIES.length) throw new BackupException(M.backupEngineBackupInvalidCategories());
            int profiles = in.readInt(); if (profiles < 0 || profiles > BackupProfiles.MAX_PROFILES) throw new BackupException(M.backupEngineBackupInvalidScooters());
            for (int i = 0; i < profiles; i++) {
                String id = in.readUTF(), name = in.readUTF(), serial = in.readUTF();
                if (id.isEmpty() || id.length() > 128 || name.length() > 200 || serial.length() > 128 || table.put(id, new Source(id, name, serial)) != null) throw new BackupException(M.backupEngineBackupInvalidScooters());
            }
            expectedEntries = in.readInt(); expectedBytes = in.readLong();
            if (in.read() != -1 || expectedEntries < 0 || expectedEntries > AppDataArchive.MAX_ENTRIES || expectedBytes < 0 || expectedBytes > AppDataArchive.MAX_BYTES) throw new BackupException(M.backupEngineBackupInvalidMetadata());
            planChecks(progress, expectedBytes, bytes(declared, BackupRegistry.RIDES), bytes(declared, BackupRegistry.CHARGES), bytes(declared, BackupRegistry.HISTORY));
            progress.step(RestoreProgress.UNPACKING, expectedBytes, RestoreProgress.BYTES);
            zip.closeEntry();
            Set<String> seen = new HashSet<>(Collections.singleton(MANIFEST)); ZipEntry entry;
            while ((entry = zip.getNextEntry()) != null) {
                String name = entry.getName();
                if (!seen.add(name) || entry.isDirectory() || ++entries > expectedEntries) throw new BackupException(M.backupEngineBackupContainsUnsupportedDuplicate());
                String category; long length;
                if (name.equals(UNASSIGNED) || name.startsWith("prefs/")) {
                    category = name.equals(UNASSIGNED) ? null : name.substring(6, Math.max(6, name.length() - 4));
                    if (category == null ? !complete : !name.equals("prefs/" + category + ".bin") || !declared.containsKey(category)) throw new BackupException(M.backupEngineBackupContainsUnsupportedEntry());
                    byte[] bytes = AppDataArchive.readBounded(zip, AppDataArchive.MAX_PREFERENCES); length = bytes.length;
                    progress.add(length);
                    try {
                        for (Map.Entry<String, Map<String, Object>> namespace : AppDataArchive.decodePreferences(bytes, true).entrySet()) {
                            Map<String, Object> values = prefs.computeIfAbsent(namespace.getKey(), k -> new LinkedHashMap<>());
                            for (Map.Entry<String, Object> value : namespace.getValue().entrySet()) if (values.put(value.getKey(), value.getValue()) != null) throw new BackupException(M.backupEngineBackupRepeatsAppPreference());
                        }
                    } finally { Arrays.fill(bytes, (byte) 0); }
                } else {
                    category = fileCategory(name);
                    if (category == null || !declared.containsKey(category)) throw new BackupException(M.backupEngineBackupContainsUnsupportedOut());
                    File target = AppDataArchive.contained(data, name); AppDataArchive.mkdir(target.getParentFile());
                    try (FileOutputStream out = new FileOutputStream(target)) { length = AppDataArchive.copy(zip, progress.counting(out), new byte[AppDataArchive.BLOCK], Math.min(AppDataArchive.fileLimit(name), AppDataArchive.MAX_BYTES - total)); }
                    syncs.sync(target);
                    fileCount++;
                }
                total = AppDataArchive.addBounded(total, length, AppDataArchive.MAX_BYTES);
                if (category != null) { long[] sum = actual.computeIfAbsent(category, k -> new long[2]); sum[0]++; sum[1] += length; }
                zip.closeEntry();
            }
            syncs.await();
        }
        if (entries != expectedEntries || total != expectedBytes) throw new BackupException(M.backupEngineBackupIncompleteInconsistentContents());
        for (Map.Entry<String, long[]> category : declared.entrySet()) {
            long[] sum = actual.containsKey(category.getKey()) ? actual.get(category.getKey()) : new long[2];
            if (sum[0] != category.getValue()[0] || sum[1] != category.getValue()[1]) throw new BackupException(M.backupEngineBackupIncompleteInconsistentContents());
        }
        Prepared prepared = finish(storage, "v2", directory, data, created, complete, declared.keySet(), prefs, table, fileCount, total);
        prepared.appVersionCode = appCode;
        return prepared;
    }
    private static String fileCategory(String name) {
        if (!AppDataArchive.allowedFile(name)) return null;
        if (name.equals(DATABASE)) return BackupRegistry.HISTORY;
        return name.startsWith("files/charge-recordings/") ? BackupRegistry.CHARGES : BackupRegistry.RIDES;
    }
    private static Prepared rides(Storage storage, InputStream in) throws IOException {
        File work = storage.work(); AppDataArchive.mkdir(work);
        RideArchive.Storage view = new RideArchive.Storage() {
            public File files() { return storage.files(); }
            public File work() { return work; }
            public void sync(File directory) throws IOException { storage.syncDirectory(directory); }
        };
        // A ride file unpacks and checks each ride in RideArchive.stage before its sizes are known here: Unpacking's words
        // and, with no total, a bar that moves on its own; the checks below then count (#1038 F02). A count of the file's
        // bytes would read full while stage still checks every ride.
        storage.progress().step(RestoreProgress.UNPACKING, 0, RestoreProgress.UNCOUNTED);
        RideArchive.Prepared rides = RideArchive.stage(view, in);
        planChecks(storage.progress(), 0, rides.bytes, 0, 0);
        try {
            File data = new File(rides.directory, "data"), files = new File(data, "files"); AppDataArchive.mkdir(files);
            for (String folder : new String[]{"rides", "phone-rides"}) {
                File from = new File(rides.directory, folder);
                if (from.exists()) Files.move(from.toPath(), new File(files, folder).toPath());
            }
            LinkedHashMap<String, Source> table = new LinkedHashMap<>();
            for (Map.Entry<String, String> source : rides.profiles.entrySet()) table.put(source.getKey(), new Source(source.getKey(), source.getValue(), ""));
            int count = 0; for (String folder : new String[]{"rides", "phone-rides"}) { File[] list = new File(files, folder).listFiles(); if (list != null) count += list.length; }
            return finish(storage, "rides", rides.directory, data, rides.createdAtMs, false, Collections.singleton(BackupRegistry.RIDES), new LinkedHashMap<>(), table, count, rides.bytes);
        } catch (Exception failure) { throw failed(rides.directory, failure); }
    }
    private static Prepared jsonFile(Storage storage, InputStream in) throws IOException {
        byte[] bytes = AppDataArchive.readBounded(in, MAX_LAYOUT); String json;
        try { json = StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(bytes)).toString(); }
        catch (IOException bad) { throw new BackupException(M.backupEngineChooseVoltBackupFile(), bad); }
        if (json.startsWith("﻿")) json = json.substring(1);
        // Strict parsing rejects duplicate keys and excessive nesting before either Android
        // layout parsing or credentials are considered. File names never select an import mode.
        Map<String, Object> parsed = BackupJson.object(BackupJson.parse(json, 12));
        if ("navee-offline-owner-v1".equals(parsed.get("format"))) return owner(storage, parsed, bytes.length);
        return layout(storage, json, bytes.length);
    }
    private static Prepared layout(Storage storage, String json, int length) throws IOException {
        String[] layout = storage.dashboardLayout(json);
        if (layout == null || layout.length != 5 || layout[0] == null || layout[1] == null) throw new BackupException(M.backupEngineNotDashboardLayoutFile());
        Map<String, Object> app = new LinkedHashMap<>();
        try { app.put("dashboard_columns", Integer.parseInt(layout[1])); } catch (NumberFormatException bad) { throw new BackupException(M.backupEngineNotDashboardLayoutFile(), bad); }
        app.put("dashboard_v1_" + LAYOUT_SOURCE, layout[0]);
        for (int i = 0; i < 3; i++) if (layout[2 + i] != null) app.put("dashboard_slot_v1_" + LAYOUT_SOURCE + "_" + i, layout[2 + i]);
        // An imported empty third slot is intentional; keep the example from being reseeded.
        app.put("dashboard_empty_example_v1_" + LAYOUT_SOURCE, layout[4] == null);
        Map<String, Map<String, Object>> prefs = new LinkedHashMap<>(); prefs.put("app_settings", app);
        LinkedHashMap<String, Source> table = new LinkedHashMap<>(); table.put(LAYOUT_SOURCE, new Source(LAYOUT_SOURCE, "Layout file", ""));
        File directory = newStage(storage);
        try { File data = new File(directory, "data"); AppDataArchive.mkdir(data); return finish(storage, "layout", directory, data, 0, false, Collections.singleton(BackupRegistry.DASHBOARDS), prefs, table, 0, length); }
        catch (Exception failure) { throw failed(directory, failure); }
    }
    /** Old owner exports contain one access key, not app data. Convert to a Scooters-only
     * staged profile so the ordinary preview, add-only merge and transaction apply unchanged. */
    private static Prepared owner(Storage storage, Map<String, Object> json, int length) throws IOException {
        if (length > MAX_OWNER) throw new BackupException(M.backupEnginePairingFileTooLarge());
        Set<String> allowed = new HashSet<>(Arrays.asList("format", "owner_identity", "role", "name", "scooter_address", "scooter_serial", "model_name", "captured_at_utc", "note"));
        if (!allowed.containsAll(json.keySet())) throw new BackupException(M.backupEnginePairingFileContainsUnsupported());
        String identity = ownerText(json, "owner_identity", 12, true).toUpperCase(Locale.ROOT);
        if (!identity.matches("[0-9A-F]{12}")) throw new BackupException(M.backupEnginePairingFileInvalidOwnerIdentity());
        Object roleValue = json.get("role");
        if (!(roleValue instanceof Number) || (((Number)roleValue).doubleValue() != 0 && ((Number)roleValue).doubleValue() != 1))
            throw new BackupException(M.backupEnginePairingFileInvalidOwnerRole());
        int role = ((Number)roleValue).intValue();
        // The command-line and browser setup helpers emit this metadata rather than a
        // user's profile name. It is display text only, never model capability evidence.
        String model = ownerText(json, "model_name", 80, false).trim();
        ownerText(json, "captured_at_utc", 64, false); ownerText(json, "note", 1024, false);
        String name = ownerText(json, "name", 80, false).trim(); if (name.isEmpty()) name = model.isEmpty() ? "Scooter" : model;
        String mac = ownerText(json, "scooter_address", 17, false).toUpperCase(Locale.ROOT);
        if (!mac.isEmpty() && !mac.matches("([0-9A-F]{2}:){5}[0-9A-F]{2}")) throw new BackupException(M.backupEnginePairingFileInvalidBluetooth());
        String serial = ownerText(json, "scooter_serial", 128, false);
        // An account identity may belong to several scooters. Without hardware identifiers,
        // each import needs a fresh source ID so an old derived UUID cannot silently match
        // the first scooter. The user resolves same-account imports in the destination step.
        String id = mac.isEmpty() && serial.isEmpty() ? UUID.randomUUID().toString()
                : UUID.nameUUIDFromBytes(("volt-owner-v1\0" + identity + "\0" + role + "\0" + mac + "\0" + serial.toUpperCase(Locale.ROOT)).getBytes(StandardCharsets.UTF_8)).toString();
        String raw = "{\"id\":" + BackupJson.quote(id) + ",\"name\":" + BackupJson.quote(name)
                + ",\"identity\":" + BackupJson.quote(identity) + ",\"role\":" + role
                + ",\"mac\":" + BackupJson.quote(mac) + ",\"serial\":" + BackupJson.quote(serial) + ",\"lastConnected\":0}";
        Map<String, Object> profile = new LinkedHashMap<>(); profile.put("items", "[" + raw + "]"); profile.put("active", id);
        Map<String, Map<String, Object>> prefs = new LinkedHashMap<>(); prefs.put("profiles", profile);
        File directory = newStage(storage);
        try { File data = new File(directory, "data"); AppDataArchive.mkdir(data); return finish(storage, "owner", directory, data, 0, false, Collections.singleton(BackupRegistry.SCOOTERS), prefs, null, 0, length); }
        catch (Exception failure) { throw failed(directory, failure); }
    }
    private static String ownerText(Map<String, Object> json, String key, int max, boolean required) throws IOException {
        Object value = json.get(key);
        if (!json.containsKey(key) && !required) return "";
        if (!(value instanceof String) || ((String)value).length() > max || ((String)value).matches("(?s).*[\\x00-\\x1f\\x7f].*"))
            throw new IOException("The pairing file has an invalid " + key.replace('_', ' ') + ".");
        return (String)value;
    }
    /** Validate everything staged and describe it. Unreadable recordings are kept for an exact
     * Replace everything (as older versions copied them) but are never merged. */
    private static Prepared finish(Storage storage, String kind, File directory, File data, long created, boolean complete, Collection<String> present,
            Map<String, Map<String, Object>> preferences, LinkedHashMap<String, Source> table, int fileCount, long totalBytes) throws IOException {
        Map<String, Map<String, Object>> prefs = new LinkedHashMap<>();
        for (String name : BackupRegistry.NAMESPACES) prefs.put(name, preferences.containsKey(name) ? preferences.get(name) : new LinkedHashMap<>());
        for (String name : preferences.keySet()) if (!BackupRegistry.namespace(name)) throw new BackupException(M.backupEngineBackupUnsupportedPreferenceGroup());
        BackupRegistry.validateTypes(prefs);
        Object items = prefs.get("profiles").get("items");
        List<BackupProfiles.Profile> profiles = BackupProfiles.parse(items, true);
        if (items != null) storage.validateProfiles((String) items);
        LinkedHashMap<String, Source> sources = new LinkedHashMap<>();
        if (table != null) sources.putAll(table);
        for (BackupProfiles.Profile p : profiles) if (!sources.containsKey(p.id)) sources.put(p.id, new Source(p.id, p.name, p.serial));
        // Rides are checked side by side (below), each adding itself here; sorted back into name order afterwards.
        List<Recording> rides = Collections.synchronizedList(new ArrayList<>()), charges = new ArrayList<>(); List<String> orphans = new ArrayList<>();
        File files = new File(data, "files");
        Set<String> rideIds = new HashSet<>();
        File[] journals = new File(files, "rides").listFiles();
        RestoreProgress progress = storage.progress();
        progress.step(RestoreProgress.RIDES, journals == null ? 0 : journals.length, RestoreProgress.ITEMS);
        // Each ride is checked on one of a few threads: its files' text, then its journal.
        try (RestoreWorkers workers = new RestoreWorkers()) {
        if (journals != null) for (File journal : sorted(journals)) {
            String id = journal.getName().substring(0, journal.getName().length() - 4); rideIds.add(id.toLowerCase(Locale.ROOT));
            workers.run(() -> {
            List<String> group = new ArrayList<>();
            for (String path : RideArchive.paths(id)) if (new File(files, path).isFile()) group.add(path);
            RideStore.Summary summary = null;
            try {
                for (String path : group) RideArchive.validateText(new File(files, path), path.startsWith("rides/"), path.endsWith("-motion.csv"));
                summary = RideStore.inspectStaged(journal);
                if (summary.scooterId.isEmpty() || summary.scooterId.length() > 160) summary = null;
            } catch (IOException unreadable) { summary = null; }
            rides.add(summary == null ? new Recording(id, "rides/" + journal.getName(), "", 0, 0, false, group)
                    : new Recording(id, "rides/" + journal.getName(), summary.scooterId, summary.startWallMs, summary.startMonotonicMs, true, group));
            progress.add(1);
            return null;
            });
        }
        workers.await();
        }
        rides.sort((a, b) -> a.path.compareTo(b.path));
        File[] phones = new File(files, "phone-rides").listFiles();
        if (phones != null) for (File phone : sorted(phones)) {
            String name = phone.getName(); String id = name.length() > 36 ? name.substring(0, 36) : "";
            if (!id.matches(UUID_PATTERN) || !name.matches(UUID_PATTERN + "-(phone|motion)\\.csv") || !rideIds.contains(id.toLowerCase(Locale.ROOT))) orphans.add("phone-rides/" + name);
        }
        Set<String> chargeIds = new HashSet<>();
        File[] saved = new File(files, "charge-recordings").listFiles();
        progress.step(RestoreProgress.CHARGES, saved == null ? 0 : saved.length, RestoreProgress.ITEMS);
        if (saved != null) for (File charge : sorted(saved)) {
            String id = charge.getName().substring(0, 36);
            if (!chargeIds.add(id.toLowerCase(Locale.ROOT))) throw new BackupException(M.backupEngineBackupRepeatsChargeRecording());
            ChargeSessionStore.Journal journal = null;
            // A backup holds plain journals; anything else in one is no charge Volt merges (kept for an exact Replace everything).
            try { journal = ChargeSessionStore.compressed(charge) ? null : ChargeSessionStore.inspectJournal(charge); } catch (IOException unreadable) { journal = null; }
            String path = "charge-recordings/" + charge.getName();
            if (journal == null) charges.add(new Recording(id, path, "", 0, 0, false, Collections.singletonList(path)));
            else {
                // Charge pruning keeps the newest by modification time; date a restored journal by its start.
                if (journal.startedWall > 0) charge.setLastModified(journal.startedWall);
                charges.add(new Recording(id, path, journal.profile, journal.startedWall, journal.startedMono, true, Collections.singletonList(path)));
            }
            progress.add(1); // once checked, as the comparison counts (#1038 F03)
        }
        Set<String> history = new LinkedHashSet<>();
        File database = new File(data, DATABASE);
        if (database.exists()) progress.step(RestoreProgress.HISTORY, 0, RestoreProgress.UNCOUNTED);
        if (database.exists()) { storage.validateDatabase(database); history.addAll(storage.historyProfiles(database)); }
        for (String source : referenced(prefs, profiles, rides, charges, history, new HashSet<>(Arrays.asList(CATEGORIES))))
            if (!sources.containsKey(source)) sources.put(source, new Source(source, "Saved scooter", ""));
        LinkedHashMap<String, Integer> categories = new LinkedHashMap<>();
        for (String category : CATEGORIES) if (present.contains(category)) {
            int count;
            if (category.equals(BackupRegistry.SCOOTERS)) count = profiles.size();
            else if (category.equals(BackupRegistry.DASHBOARDS)) count = perProfile(prefs, category).size();
            else if (category.equals(BackupRegistry.SCOOTER_PREFERENCES)) count = perProfile(prefs, category).size();
            else if (category.equals(BackupRegistry.PREFERENCES)) count = subset(prefs, category).get("app_settings").size();
            else if (category.equals(BackupRegistry.RIDES)) count = rides.size();
            else if (category.equals(BackupRegistry.CHARGES)) count = charges.size();
            else count = database.exists() ? Math.max(1, history.size()) : 0;
            categories.put(category, count);
        }
        return new Prepared(kind, directory, data, created, complete, categories, sources, prefs, profiles, rides, charges, orphans, history, fileCount, totalBytes);
    }
    private static File[] sorted(File[] files) { Arrays.sort(files, (a, b) -> a.getName().compareTo(b.getName())); return files; }
    /** A category's bytes as the backup's list of contents declares them; 0 when it holds none. */
    private static long bytes(Map<String, long[]> declared, String category) { long[] sum = declared.get(category); return sum == null ? 0 : sum[1]; }
    /** The rest of opening a file's bar: unpacking (when the file is a version 2 backup) and checking each kind, by size. */
    private static void planChecks(RestoreProgress progress, long unpack, long rides, long charges, long history) {
        progress.plan(new int[]{RestoreProgress.UNPACKING, RestoreProgress.RIDES, RestoreProgress.CHARGES, RestoreProgress.HISTORY},
                new long[]{RestoreProgress.cost(RestoreProgress.UNPACKING, unpack), RestoreProgress.cost(RestoreProgress.RIDES, rides),
                        RestoreProgress.cost(RestoreProgress.CHARGES, charges), RestoreProgress.cost(RestoreProgress.HISTORY, history)});
    }

    // ---- Plan --------------------------------------------------------------------------------

    /** Backup scooters whose data the chosen categories would place, other than IDs already here. */
    static List<Destination> destinations(Storage storage, Prepared prepared, Collection<String> selected) throws IOException {
        checkStage(storage, prepared);
        Map<String, Map<String, Object>> live = storage.preferences();
        List<BackupProfiles.Profile> local = profiles(live);
        Object active = live.get("profiles") == null ? null : live.get("profiles").get("active");
        List<Destination> result = new ArrayList<>();
        // In the backup's scooter order, so the screen is stable.
        Set<String> referenced = referenced(prepared.preferences, prepared.profiles, prepared.rides, prepared.charges, prepared.history, new HashSet<>(selected));
        List<String> ordered = new ArrayList<>(prepared.sources.keySet()); ordered.retainAll(referenced);
        for (String source : ordered) {
            if (BackupProfiles.find(local, source) != null) continue;
            Source info = prepared.sources.get(source);
            BackupProfiles.Profile item = BackupProfiles.find(prepared.profiles, source);
            BackupProfiles.Profile match = item == null ? new BackupProfiles.Profile(source, info.name, "", 0, "", info.serial, "") : item;
            String matched = null;
            List<String> accountMatches = new ArrayList<>();
            boolean unidentifiedOwner = prepared.kind.equals("owner") && item != null && item.serial.isEmpty() && item.mac.isEmpty();
            for (BackupProfiles.Profile p : local) {
                if (p.sameScooter(match) && matched == null) matched = p.id;
                if (unidentifiedOwner && p.role == item.role && !p.identity.isEmpty() && p.identity.equalsIgnoreCase(item.identity)) accountMatches.add(p.id);
            }
            // A layout file belongs to no scooter: default to the selected one, as Home's import did.
            if (source.equals(LAYOUT_SOURCE) && !local.isEmpty()) matched = active instanceof String && BackupProfiles.find(local, (String) active) != null ? (String) active : local.get(0).id;
            boolean addable = selected.contains(BackupRegistry.SCOOTERS) && item != null && matched == null;
            result.add(new Destination(source, info.name, !accountMatches.isEmpty() ? null : matched != null ? matched : addable ? source : null, addable, accountMatches));
        }
        return result;
    }
    /** Compute the complete effect against live data. Staged journals are re-associated here
     * (private copies only), so identity checks run after mapping and repeated imports stay idempotent. */
    static Plan plan(Storage storage, Prepared prepared, Collection<String> selected, boolean replace, Map<String, String> chosen) throws IOException {
        checkStage(storage, prepared); AppDataArchive.ensureNoTransaction(storage);
        Set<String> categories = new LinkedHashSet<>();
        for (String category : CATEGORIES) if (selected.contains(category)) categories.add(category);
        if (categories.isEmpty() || categories.size() != new HashSet<>(selected).size() || !prepared.categories.keySet().containsAll(categories)) throw new BackupException(M.backupEngineChooseWhatRestore());
        if (replace && (!prepared.complete || categories.size() != CATEGORIES.length)) throw new BackupException(M.backupEngineReplaceEverythingNeedsComplete());
        // Replace everything installs the staged folders as they are: an earlier merge preview of this file re-associated
        // some journals in place, so the backup's own bytes go back first: a kept journal by a rename, a ride written without
        // a kept copy written back for its own scooter (#1042 r1 F03).
        if (replace) {
            try { restoreOriginals(storage, prepared); }
            catch (IOException failure) { throw BackupTransaction.spaceRefusal(storage, failure); }
        }
        String recordings = recordingsSeen(storage);
        Map<String, Map<String, Object>> live = copy(storage.preferences());
        List<CharSequence> lines = new ArrayList<>(); List<String> additions = new ArrayList<>();
        Map<String, String> mapping = new LinkedHashMap<>(), historyMapping = new LinkedHashMap<>();
        Map<String, Map<String, Object>> result;
        boolean history;
        if (replace) {
            // An owner key this phone holds that the backup lacks is gone once everything is replaced (KeyBackups):
            // without a backup of it saved here, that is the only copy Volt has.
            for (BackupProfiles.Profile dropped : KeyBackups.dropped(live, prepared.profiles))
                if (KeyBackups.savedAt(live.get("app_settings"), dropped.id, dropped.identity) == 0)
                    // A key with no profile ID: covered only by a saved backup holding the text set aside (KeyBackups.saved).
                    if (!KeyBackups.saved(live, dropped))
                    throw new BackupException(M.backupEngineReplaceOwnerKeyUnsaved());
            result = replacement(live, prepared.preferences);
            // A made or typed key's record (NewOwnerKey, SetupKeyOffers) for a key this phone and the backup hold under one profile ID: replacing
            // never loosens what this phone knows about where that key went.
            Map<String, Object> liveProfiles = live.get("profiles"), liveSettings = live.get("app_settings");
            for (BackupProfiles.Profile mine : BackupProfiles.readable(liveProfiles == null ? null : liveProfiles.get("items"))) {
                BackupProfiles.Profile theirs = BackupProfiles.find(prepared.profiles, mine.id);
                if (theirs != null && sameKey(mine, theirs) && liveSettings != null) {
                    madeKeyRecord(result, mine.id, liveSettings.get(NewOwnerKey.key(mine.id)), result.get("app_settings").get(NewOwnerKey.key(mine.id)));
                    setupKeyRecord(result, mine.id, liveSettings.get(SetupKeyOffers.key(mine.id)), result.get("app_settings").get(SetupKeyOffers.key(mine.id)));
                }
            }
            // The odometer record (OdometerCarry) of a profile this phone and the backup share by ID: the newer reading wins.
            for (BackupProfiles.Profile mine : BackupProfiles.readable(liveProfiles == null ? null : liveProfiles.get("items")))
                if (BackupProfiles.find(prepared.profiles, mine.id) != null && liveSettings != null)
                    odometerRecord(result, mine.id, liveSettings.get(OdometerCarry.key(mine.id)), result.get("app_settings").get(OdometerCarry.key(mine.id)));
            history = true;
            lines.add(M.backupEnginePlanReplaceEverything());
            for (Map.Entry<String, Integer> category : prepared.categories.entrySet()) lines.add(BackupRegistry.label(category.getKey()) + ": " + count(category.getKey(), category.getValue()));
        } else {
            // Merges need trustworthy existing identities; complete replacement only snapshots
            // their raw preference values for rollback and does not resolve against them.
            List<BackupProfiles.Profile> local = profiles(live);
            for (String source : referenced(prepared.preferences, prepared.profiles, prepared.rides, prepared.charges, prepared.history, categories)) mapping.put(source, source);
            List<Destination> needed = destinations(storage, prepared, categories);
            for (Destination d : needed) {
                String target = chosen == null ? null : chosen.get(d.source);
                if (target == null) throw new BackupException(M.backupEngineChooseWhereEachScooters());
                if (!target.equals(SKIP) && BackupProfiles.find(local, target) == null && !(d.addable && target.equals(d.source))) throw new BackupException(M.backupEngineChooseWhereEachScooters());
                if (!d.accountMatches.isEmpty() && !target.equals(SKIP) && !target.equals(d.source) && !d.accountMatches.contains(target))
                    throw new BackupException(M.backupEngineChooseScooterUsingSetup());
                mapping.put(d.source, target);
            }
            Map<String, Integer> uses = new HashMap<>();
            for (String target : mapping.values()) if (!target.equals(SKIP)) uses.merge(target, 1, Integer::sum);
            result = copy(live);
            Map<String, String> names = new HashMap<>();
            for (BackupProfiles.Profile p : local) names.put(p.id, p.name);
            for (Source s : prepared.sources.values()) names.putIfAbsent(s.id, s.name);
            // Where each chosen scooter's data lands, as the earlier ride restore confirmed; a layout's Dashboards line names it.
            for (Destination d : needed) { String target = mapping.get(d.source); if (!target.equals(SKIP) && !target.equals(d.source) && !d.source.equals(LAYOUT_SOURCE)) lines.add(M.backupEnginePlanDestination(d.name, names.get(target))); }
            if (categories.contains(BackupRegistry.SCOOTERS)) scooters(prepared, live, local, mapping, result, lines);
            if (categories.contains(BackupRegistry.DASHBOARDS)) perScooter(BackupRegistry.DASHBOARDS, prepared, mapping, uses, names, result, lines);
            if (categories.contains(BackupRegistry.PREFERENCES)) {
                Map<String, Map<String, Object>> incoming = subset(prepared.preferences, BackupRegistry.PREFERENCES);
                for (String name : BackupRegistry.NAMESPACES) {
                    result.get(name).keySet().removeIf(key -> BackupRegistry.PREFERENCES.equals(BackupRegistry.category(name, key)));
                    result.get(name).putAll(incoming.get(name));
                }
                lines.add(M.backupEnginePlanPreferences(count(incoming), count(incoming)));
            }
            // A review whose writes run out of space anyway is refused for space, as its check refuses (#1054 r1 F04).
            try {
                match(storage, prepared, categories, mapping);
                if (categories.contains(BackupRegistry.RIDES)) recordings(storage, prepared, prepared.rides, false, mapping, additions, lines, prepared.orphans);
                if (categories.contains(BackupRegistry.CHARGES)) recordings(storage, prepared, prepared.charges, true, mapping, additions, lines, null);
            } catch (IOException failure) { throw BackupTransaction.spaceRefusal(storage, failure); }
            if (categories.contains(BackupRegistry.HISTORY)) {
                Set<String> targets = new LinkedHashSet<>(); int skipped = 0;
                for (String source : prepared.history) { String target = mapping.get(source); if (target == null || target.equals(SKIP)) skipped++; else { historyMapping.put(source, target); targets.add(target); } }
                lines.add(targets.isEmpty() ? M.backupEnginePlanHistoryNothing() : M.backupEnginePlanHistoryAdds(targets.size(), targets.size()));
                if (skipped > 0) lines.add(M.backupEnginePlanHistorySkipped(skipped, skipped));
            }
            if (categories.contains(BackupRegistry.SCOOTER_PREFERENCES)) perScooter(BackupRegistry.SCOOTER_PREFERENCES, prepared, mapping, uses, names, result, lines);
            history = !historyMapping.isEmpty();
        }
        // Home style (HomeStyle): a backup made before Home styles existed carries no home_style; restoring it leaves this
        // phone's style and the owner's choice as they are (hub layout plan, open question 6). One that has it applies it.
        Map<String, Object> backedUp = prepared.preferences.get("app_settings"), mineNow = live.get("app_settings");
        boolean preHub = !backedUp.containsKey(HomeStyle.KEY);
        if ((replace || categories.contains(BackupRegistry.PREFERENCES)) && preHub)
            for (String key : new String[]{HomeStyle.KEY, HomeStyle.CHOSEN_KEY}) {
                Object mine = mineNow.get(key);
                if (mine == null) result.get("app_settings").remove(key); else result.get("app_settings").put(key, mine);
            }
        // A pre-Hub backup's App preferences are an earlier owner's: on a phone with neither a style nor an origin yet (a
        // fresh installation restoring from the welcome screen) they store that owner's Widgets, unchosen, so setup's end
        // records origin update and What's new with its background-recording notice still shows. Not on Replace
        // everything: that brings the backup's finished setup back, which the seed already reads as an earlier owner.
        if (!replace && categories.contains(BackupRegistry.PREFERENCES) && preHub
                && HomeStyle.preHubRestoreStoresWidgets(mineNow.containsKey(HomeStyle.KEY), mineNow.get(HomeStyle.ORIGIN_KEY)))
            result.get("app_settings").put(HomeStyle.KEY, HomeStyle.WIDGETS);
        // ...except a style this phone's owner never chose (the new install's Clean after setup was skipped, or a seeded
        // style): the backup owner's dashboards and preferences come back, and so does their Home, Widgets.
        if ((replace || categories.contains(BackupRegistry.PREFERENCES) || categories.contains(BackupRegistry.DASHBOARDS)) && preHub
                && HomeStyle.preHubRestoreGivesWidgets(Boolean.TRUE.equals(mineNow.get(HomeStyle.CHOSEN_KEY)), mineNow.containsKey(HomeStyle.KEY), mineNow.get(HomeStyle.ORIGIN_KEY))) {
            result.get("app_settings").put(HomeStyle.KEY, HomeStyle.WIDGETS);
            result.get("app_settings").remove(HomeStyle.CHOSEN_KEY);
        }
        // The background-recording notice (council's second review of part 9, finding 1): a backup made before the background
        // switch that brings Record rides automatically back on stops its background starts, after setup as well as at the
        // welcome screen, so the restore marks the notice due on this installation; What's new shows it whatever the origin.
        // A backup from 1.13.2 or later (its manifest's version code) that holds the switch marks nothing: its owner changed it.
        // One from 1.13.2 without it still does (council review 5908466131 on #392, finding 2: its note may never have been read).
        if ((replace || categories.contains(BackupRegistry.PREFERENCES))
                && HomeStyle.restoreMarksNotice(prepared.appVersionCode, preHub, backedUp.containsKey(AutoStartPolicy.AUTO_RECORD_BACKGROUND_KEY),
                        result.get("app_settings").get(AutoStartPolicy.AUTO_RECORD_KEY), result.get("app_settings").get(AutoStartPolicy.AUTO_RECORD_BACKGROUND_KEY)))
            result.get("app_settings").put(HomeStyle.RESTORED_NOTICE_KEY, true);
        // Clean Home's moment switches (HomeMoment): a backup made before them carries none (nor home_style); restoring
        // it keeps this phone's switches as they are instead of dropping them (absent means on). One that has them applies them.
        if ((replace || categories.contains(BackupRegistry.PREFERENCES)) && preHub
                && !backedUp.containsKey(HomeMoment.CHARGING_KEY) && !backedUp.containsKey(HomeMoment.RIDE_KEY)
                && !backedUp.containsKey(HomeMoment.RECORDING_KEY))
            for (String key : new String[]{HomeMoment.CHARGING_KEY, HomeMoment.RIDE_KEY, HomeMoment.RECORDING_KEY}) {
                Object mine = mineNow.get(key);
                if (mine == null) result.get("app_settings").remove(key); else result.get("app_settings").put(key, mine);
            }
        // Online map tiles after the restore: the ride maps' basemap, or the Just back card's own (JustBackBasemap.KEY).
        if ((replace || categories.contains(BackupRegistry.PREFERENCES)) && (Boolean.TRUE.equals(result.get("app_settings").get("map_basemap_enabled"))
                || Boolean.TRUE.equals(result.get("app_settings").get("just_back_basemap")))) lines.add(M.backupEnginePlanOnlineMap());
        Map<String, Map<String, Object>> touched = new LinkedHashMap<>();
        for (String name : BackupRegistry.NAMESPACES) if (!result.get(name).equals(live.get(name))) touched.put(name, result.get(name));
        return new Plan(prepared, categories, replace, mapping, historyMapping, additions, lines, touched, history, recordings);
    }
    private static void scooters(Prepared prepared, Map<String, Map<String, Object>> live, List<BackupProfiles.Profile> local, Map<String, String> mapping,
            Map<String, Map<String, Object>> result, List<CharSequence> lines) {
        List<BackupProfiles.Profile> added = new ArrayList<>(); int here = 0, skipped = 0;
        for (BackupProfiles.Profile p : prepared.profiles) {
            boolean matched = BackupProfiles.find(local, p.id) != null;
            for (BackupProfiles.Profile mine : local) matched |= mine.sameScooter(p);
            String target = mapping.get(p.id);
            if (target == null || target.equals(SKIP)) skipped++;
            else if (matched || !target.equals(p.id)) here++;
            else added.add(p);
        }
        Map<String, Object> profiles = result.get("profiles");
        if (!added.isEmpty()) {
            profiles.put("items", BackupProfiles.join(local, added));
            if (local.isEmpty()) {
                Object active = prepared.preferences.get("profiles").get("active");
                profiles.put("active", active instanceof String && BackupProfiles.find(added, (String) active) != null ? active : added.get(0).id);
            }
        }
        // A made key's record (NewOwnerKey), and a typed key's (SetupKeyOffers), goes where its key does: under the backup profile's own ID when that profile is
        // added or already here, or onto the chosen profile only when that holds the same key (a record describes a key,
        // and a merge never copies a key onto another profile). This phone's record is never loosened (NewOwnerKey.merged).
        // Each merges against the running result, not this phone's record alone, so two backup profiles mapped onto one
        // profile here can't undo each other's tie (#989 round 1, F02). A profile can then hold both kinds of record;
        // the connection gate reads both before writing either (OnboardingScreen.keyOffered, F03).
        for (BackupProfiles.Profile p : prepared.profiles) {
            String target = mapping.get(p.id);
            if (target == null || target.equals(SKIP)) continue;
            BackupProfiles.Profile mine = BackupProfiles.find(local, target);
            if (mine == null ? !target.equals(p.id) : !sameKey(mine, p)) continue;
            Map<String, Object> running = result.get("app_settings");
            madeKeyRecord(result, target, running.get(NewOwnerKey.key(target)), prepared.preferences.get("app_settings").get(NewOwnerKey.key(p.id)));
            setupKeyRecord(result, target, running.get(SetupKeyOffers.key(target)), prepared.preferences.get("app_settings").get(SetupKeyOffers.key(p.id)));
        }
        // The odometer record (OdometerCarry) goes only to the profile with the backup's own ID (added or already here),
        // never onto another scooter's profile; the record whose last reading is newer stays (this phone's on a tie).
        for (BackupProfiles.Profile p : prepared.profiles)
            if (p.id.equals(mapping.get(p.id)))
                odometerRecord(result, p.id, live.get("app_settings").get(OdometerCarry.key(p.id)), prepared.preferences.get("app_settings").get(OdometerCarry.key(p.id)));
        // A restored profile list must never let the pre-profile setup migrate a second copy.
        if (!local.isEmpty() || !added.isEmpty()) profiles.put("legacy_migrated", true);
        boolean configured = false;
        for (BackupProfiles.Profile p : local) configured |= p.configured();
        boolean alreadyConfigured = configured;
        for (BackupProfiles.Profile p : added) configured |= p.configured();
        if (configured && (!prepared.kind.equals("owner") || !alreadyConfigured)) { Map<String, Object> onboarding = result.get("onboarding"); onboarding.clear(); onboarding.put(BackupRegistry.OnboardingKeys.DONE, true); }
        lines.add(M.backupEnginePlanScooters(added.size(), here));
        if (skipped > 0) lines.add(M.backupEnginePlanScootersSkipped(skipped, skipped));
    }
    /** The same owner key: one identity, one role. */
    private static boolean sameKey(BackupProfiles.Profile a, BackupProfiles.Profile b) { return a.role == b.role && !a.identity.isEmpty() && a.identity.equalsIgnoreCase(b.identity); }
    /** Profile {@code target}'s made-key record after a restore: this phone's and the backup's, merged (NewOwnerKey.merged). */
    private static void madeKeyRecord(Map<String, Map<String, Object>> result, String target, Object here, Object incoming) {
        String kept = NewOwnerKey.merged(here instanceof String ? (String) here : null, incoming instanceof String ? (String) incoming : null);
        if (kept != null) result.get("app_settings").put(NewOwnerKey.key(target), kept);
    }
    /** Profile {@code target}'s setup-key record (SetupKeyOffers) after a restore: merged by the same rule as a made key's. */
    private static void setupKeyRecord(Map<String, Map<String, Object>> result, String target, Object here, Object incoming) {
        String kept = NewOwnerKey.merged(here instanceof String ? (String) here : null, incoming instanceof String ? (String) incoming : null);
        if (kept != null) result.get("app_settings").put(SetupKeyOffers.key(target), kept);
    }
    /** Profile {@code id}'s odometer record after a restore: this phone's and the backup's, merged (OdometerCarry.merged). */
    private static void odometerRecord(Map<String, Map<String, Object>> result, String id, Object here, Object incoming) {
        String kept = OdometerCarry.merged(here instanceof String ? (String) here : null, incoming instanceof String ? (String) incoming : null);
        if (kept != null) result.get("app_settings").put(OdometerCarry.key(id), kept);
    }
    /** Dashboards or scooter preferences: each mapped scooter's entries are replaced as a set. A layout file carries only
     * Widgets Home's {@code dashboard_} keys, so it replaces only those: riding mode's layout and power scale stay. */
    private static void perScooter(String category, Prepared prepared, Map<String, String> mapping, Map<String, Integer> uses, Map<String, String> names,
            Map<String, Map<String, Object>> result, List<CharSequence> lines) {
        Set<String> sources = perProfile(prepared.preferences, category), replaced = new LinkedHashSet<>(), shared = new LinkedHashSet<>(); int skipped = 0;
        boolean layoutFile = prepared.kind.equals("layout");
        for (String source : sources) {
            String target = mapping.get(source);
            if (target == null || target.equals(SKIP)) { skipped++; continue; }
            if (uses.getOrDefault(target, 0) > 1) { shared.add(target); continue; }
            replaced.add(target);
            for (String name : BackupRegistry.NAMESPACES) {
                result.get(name).keySet().removeIf(key -> { BackupRegistry.Rule rule = BackupRegistry.rule(name, key);
                    return rule != null && rule.perProfile && target.equals(rule.profile(key)) && (!layoutFile || rule.key.startsWith("dashboard_"))
                            && (category.equals(rule.category) || (category.equals(BackupRegistry.DASHBOARDS) && rule.excluded() && rule.key.startsWith("dashboard_"))); });
                for (Map.Entry<String, Object> entry : prepared.preferences.get(name).entrySet()) {
                    BackupRegistry.Rule rule = BackupRegistry.rule(name, entry.getKey());
                    if (rule != null && category.equals(rule.category) && rule.perProfile && source.equals(rule.profile(entry.getKey())))
                        // Onto another profile, a maintenance document drops the other scooter's raw odometer baseline.
                        result.get(name).put(rule.rename(entry.getKey(), target), source.equals(target) ? entry.getValue() : MaintenanceStore.movedToAnotherScooter(entry.getKey(), entry.getValue()));
                }
            }
        }
        if (category.equals(BackupRegistry.DASHBOARDS) && !replaced.isEmpty() && prepared.preferences.get("app_settings").containsKey("dashboard_columns"))
            result.get("app_settings").put("dashboard_columns", prepared.preferences.get("app_settings").get("dashboard_columns"));
        List<String> labels = new ArrayList<>(); for (String target : replaced) labels.add(names.getOrDefault(target, "Saved scooter"));
        String label = BackupRegistry.label(category);
        // The moved lines name the category in the shown language; the line still built here in English keeps LABELS' English.
        Msg shown = BackupRegistry.labelMsg(category);
        // Name what is replaced, so the line never reads as replacing the scooter itself.
        String what = category.equals(BackupRegistry.DASHBOARDS) ? "layouts" : "settings";
        lines.add(label + ": " + (labels.isEmpty() ? "nothing to replace" : "replaces " + what + " for " + String.join(", ", labels)));
        for (String target : shared) lines.add(M.backupEnginePlanKept(shown, names.getOrDefault(target, "Saved scooter")));
        if (skipped > 0) lines.add(M.backupEnginePlanCategorySkipped(skipped, shown, skipped));
    }
    /** Add-only by UUID, then by scooter and START clocks; a differing local copy is kept. */
    private static void recordings(Storage storage, Prepared prepared, List<Recording> staged, boolean charges, Map<String, String> mapping, List<String> additions, List<CharSequence> lines, List<String> orphans) throws IOException {
        File data = prepared.data;
        File liveFolder = new File(storage.files(), charges ? "charge-recordings" : "rides");
        // The step starts before this phone's own journals are read, so that read shows its words (#1042 r1 F02's twin).
        RestoreProgress progress = storage.progress();
        progress.step(charges ? RestoreProgress.CHARGES : RestoreProgress.RIDES, staged.size(), RestoreProgress.ITEMS);
        Map<String, String> clocks = new HashMap<>();
        File[] existing = liveFolder.listFiles();
        if (liveFolder.exists() && existing == null) throw new BackupException(M.backupEngineSavedRecordingsCannotRead());
        int kept = 0;
        if (existing != null) for (File file : existing) {
            String key = null;
            if (charges && file.getName().matches("[a-f0-9-]{36}\\.(csv|active)")) kept++;
            if (charges && file.getName().matches(UUID_PATTERN + "\\.(csv|active)")) {
                try { ChargeSessionStore.Journal j = ChargeSessionStore.inspectJournal(file); key = j.profile + "|" + j.startedWall + "|" + j.startedMono; } catch (IOException unreadable) { key = null; }
            } else if (!charges && file.getName().matches(UUID_PATTERN + "\\.csv")) {
                RideStore.Start start = RideStore.start(file); if (start != null) key = start.scooterId + "|" + start.wallMs + "|" + start.monotonicMs;
            }
            if (key != null) clocks.put(key, file.getName().substring(0, 36).toLowerCase(Locale.ROOT));
        }
        int identical = 0, conflicts = 0, notRestored = 0, unreadable = 0;
        List<Recording> candidates = new ArrayList<>();
        for (Recording recording : staged) {
            // Counted once compared, however that ends: the last never reads "1 of 1" while still being read (#1038 F03).
            try {
            if (!recording.readable) { unreadable++; continue; }
            String target = mapping.get(recording.profile);
            if (target == null || target.equals(SKIP)) { notRestored++; continue; }
            // A scooter whose ID the charge store refuses (only a hand-edited backup brings one: BackupProfiles takes any ID):
            // its charges are left out and counted with the ones not restored, never the whole restore (reassignJournal would
            // refuse it). #452 review, round 2; #670 review, F01: listed, not silently dropped.
            if (charges && !ChargeSessionStore.validProfile(target)) { notRestored++; continue; }
            File journal = AppDataArchive.contained(data, "files/" + recording.path);
            // The journal's digest as it would be written for `target`, when it isn't written (a recording this phone has).
            RideStore.Digest mapped = null;
            // A journal that already names its destination (match(), or this file's earlier review) is never rewritten again.
            if (!current(journal, charges).equals(target)) {
                // Back to the backup's own scooter: its own bytes, when an earlier preview kept them.
                boolean restored = recording.profile.equals(target) && restoreOriginal(prepared, recording.path);
                if (restored) { /* The backup's own journal, as it was. */ }
                // One this phone has is compared as it would be written, never written: it is never added (#1042 r1 F03).
                else if (onPhone(storage, recording, charges)) mapped = mappedDigest(prepared, recording, journal, charges, target);
                else if (charges) { keepOriginal(prepared, recording.path); ChargeSessionStore.reassignJournal(journal, target); }
                else rewrite(prepared, recording, journal, target);
            }
            boolean exists = false, equal = true;
            for (String path : group(recording, charges)) {
                File mine = new File(storage.files(), path), incoming = new File(data, "files/" + path);
                if (Files.exists(mine.toPath(), LinkOption.NOFOLLOW_LINKS)) { exists = true; if (Files.isSymbolicLink(mine.toPath()) || !mine.isFile()) throw new BackupException(M.backupEngineUnexpectedRecordingFile()); }
                RideStore.Digest theirs = path.equals(recording.path) ? mapped : null;
                // A saved charge may be compressed on this phone: the same recording then matches by its plain text.
                if (mine.exists() != incoming.isFile()) equal = false;
                else if (mine.exists()) {
                    if (charges) { if (!Arrays.equals(ChargeSessionStore.digest(mine), theirs != null ? theirs.sha256 : ChargeSessionStore.digest(incoming))) equal = false; }
                    else if (theirs != null) { if (!theirs.matches(mine.length(), RideArchive.digest(mine))) equal = false; }
                    else if (mine.length() != incoming.length() || !Arrays.equals(RideArchive.digest(mine), RideArchive.digest(incoming))) equal = false;
                }
            }
            if (exists) { if (equal) identical++; else conflicts++; continue; }
            String clock = target + "|" + recording.wall + "|" + recording.mono;
            if (clocks.containsKey(clock)) { conflicts++; continue; }
            clocks.put(clock, recording.id.toLowerCase(Locale.ROOT));
            candidates.add(recording);
            } finally { progress.add(1); }
        }
        // The charge store rotates above MAX_RECORDINGS: add only the newest that fit, so nothing here is lost to the count.
        // (Over its budget in bytes it rotates the oldest away too, once they are compressed.)
        int full = 0, room = Math.max(0, ChargeSessionStore.MAX_RECORDINGS - kept);
        if (charges && candidates.size() > room) {
            List<Recording> newest = new ArrayList<>(candidates);
            newest.sort((a, b) -> a.wall != b.wall ? Long.compare(b.wall, a.wall) : a.id.compareTo(b.id));
            Set<Recording> fit = new HashSet<>(newest.subList(0, room));
            full = candidates.size() - fit.size(); candidates.retainAll(fit);
        }
        for (Recording recording : candidates) additions.addAll(recording.group);
        String noun = charges ? "charge" : "ride";
        lines.add(charges ? M.backupEnginePlanCharges(candidates.size(), identical, conflicts) : M.backupEnginePlanRides(candidates.size(), identical, conflicts));
        if (full > 0) lines.add(plural(full, noun) + " skipped · " + ChargeSessionStore.MAX_RECORDINGS + "-charge limit");
        if (notRestored > 0) lines.add(plural(notRestored, noun) + " skipped · scooter not restored");
        if (unreadable > 0) lines.add(plural(unreadable, noun) + " skipped · unreadable");
        if (orphans != null && !orphans.isEmpty()) lines.add(M.backupEnginePlanPhoneFilesSkipped(orphans.size(), orphans.size()));
    }
    /**
     * Names each staged ride and charge these choices send to another scooter for that scooter, before recordings()
     * compares them with this phone (2.0.9): side by side on a few threads, and only a journal that doesn't name it yet.
     * Only a recording this phone lacks is written (#1042 r1 F03): one it has (any of its files, by name) is never added,
     * so a ride of those is compared as it would be written, by the digest its journal would have (worked out here, kept
     * on the stage for the restore's own planning), and a charge in recordings(). A ride is written in place, its journal
     * as the backup held it kept aside only when writing it back for its own scooter wouldn't give it again (rewrite()),
     * so the stage holds one copy of each; a charge keeps a copy (they are small). A ride sent back to its own scooter is
     * written here too when an earlier review wrote it without keeping its journal (#1054 r1 F01); one kept goes back by a
     * rename in recordings(). The space those writes need at most is checked first, before any of them, with the full size
     * of each journal that will be kept because its bytes aren't as Volt writes them (#1054 r1 F04).
     */
    private static void match(Storage storage, Prepared prepared, Set<String> categories, Map<String, String> mapping) throws IOException {
        List<Recording> moved = new ArrayList<>(); List<Boolean> kinds = new ArrayList<>(), here = new ArrayList<>(); long bytes = 0;
        File originals = new File(prepared.directory, ORIGINALS);
        for (boolean charges : new boolean[]{false, true}) {
            if (!categories.contains(charges ? BackupRegistry.CHARGES : BackupRegistry.RIDES)) continue;
            for (Recording recording : charges ? prepared.charges : prepared.rides) {
                String target = mapping.get(recording.profile);
                if (!recording.readable || target == null || target.equals(SKIP) || (charges && !ChargeSessionStore.validProfile(target))) continue;
                if (target.equals(recording.profile) && (charges || !writtenOnly(originals, recording.path))) continue;
                moved.add(recording); kinds.add(charges); here.add(onPhone(storage, recording, charges));
                bytes += AppDataArchive.contained(new File(prepared.data, "files"), recording.path).length();
            }
        }
        RestoreProgress progress = storage.progress();
        if (!progress.planned()) progress.plan(new int[]{RestoreProgress.MATCHING, RestoreProgress.RIDES, RestoreProgress.CHARGES},
                new long[]{RestoreProgress.cost(RestoreProgress.MATCHING, bytes), (prepared.rides.size() + 1L) * RestoreProgress.PER_ITEM, (prepared.charges.size() + 1L) * RestoreProgress.PER_ITEM});
        if (moved.isEmpty()) return;
        progress.step(RestoreProgress.MATCHING, moved.size(), RestoreProgress.ITEMS);
        // Which journals name another scooter still (none, when the same choices are planned again), and which of those
        // rewrite() will keep aside whole: the backup's own journal (none kept or marked yet) not as Volt writes it.
        List<java.util.concurrent.Future<String>> naming = new ArrayList<>();
        List<String> names;
        boolean[] keeps = new boolean[moved.size()];
        try (RestoreWorkers workers = new RestoreWorkers()) {
            for (int i = 0; i < moved.size(); i++) {
                Recording recording = moved.get(i); boolean charges = kinds.get(i), onPhone = here.get(i); String target = mapping.get(recording.profile); int at = i;
                naming.add(workers.run(() -> {
                    File journal = AppDataArchive.contained(new File(prepared.data, "files"), recording.path), kept = AppDataArchive.contained(originals, recording.path);
                    String name = current(journal, charges);
                    if (!charges && !onPhone && !name.equals(target) && !kept.isFile() && !new File(kept.getPath() + WRITTEN).isFile()) keeps[at] = !RideStore.canonical(journal);
                    return name;
                }));
            }
            workers.await();
            names = RestoreWorkers.results(naming);
        }
        List<Long> rides = new ArrayList<>(); long charged = 0, kept = 0; List<Integer> writes = new ArrayList<>();
        for (int i = 0; i < moved.size(); i++) {
            if (here.get(i) || names.get(i).equals(mapping.get(moved.get(i).profile))) continue;
            writes.add(i);
            long size = Math.max(0, AppDataArchive.contained(new File(prepared.data, "files"), moved.get(i).path).length());
            if (kinds.get(i)) charged += size; else if (keeps[i]) kept += size; else rides.add(size);
        }
        checkRoom(storage, rides, charged, kept);
        // Folders first, here: two threads making one folder at once would see the other's and fail (AppDataArchive.mkdir).
        for (int i : writes) AppDataArchive.mkdir(AppDataArchive.contained(originals, moved.get(i).path).getParentFile());
        try (RestoreWorkers workers = new RestoreWorkers()) {
            for (int i = 0; i < moved.size(); i++) {
                Recording recording = moved.get(i); boolean charges = kinds.get(i), onPhone = here.get(i); String target = mapping.get(recording.profile), now = names.get(i);
                workers.run(() -> {
                    if (!now.equals(target)) {
                        File journal = AppDataArchive.contained(new File(prepared.data, "files"), recording.path);
                        if (onPhone) { if (!charges) mappedDigest(prepared, recording, journal, false, target); }
                        else if (charges) { keepOriginal(prepared, recording.path); ChargeSessionStore.reassignJournal(journal, target); }
                        else rewrite(prepared, recording, journal, target);
                    }
                    progress.add(1);
                    return null;
                });
            }
            workers.await();
        }
    }
    /** A recording's files, by path below files/. */
    private static List<String> group(Recording recording, boolean charge) {
        return charge ? Arrays.asList("charge-recordings/" + recording.id + ".csv", "charge-recordings/" + recording.id + ".active") : RideArchive.paths(recording.id);
    }
    /** Whether this phone has any of a recording's files: then recordings() compares it and never adds it. */
    private static boolean onPhone(Storage storage, Recording recording, boolean charge) {
        for (String path : group(recording, charge)) if (Files.exists(new File(storage.files(), path).toPath(), LinkOption.NOFOLLOW_LINKS)) return true;
        return false;
    }
    /** Whether a ride's staged journal is a review's rewrite with no kept copy (only its `.written` mark). */
    private static boolean writtenOnly(File originals, String path) throws IOException {
        File kept = AppDataArchive.contained(originals, path);
        return new File(kept.getPath() + WRITTEN).isFile() && !kept.isFile();
    }
    /**
     * A review's writes fit before any is made, or it is refused with the restore's own words (#1042 r1 F03): the margin a
     * restore keeps free (BackupTransaction.MARGIN), the ride journals being written at once (each beside its own until it
     * replaces it: the largest, as many as there are threads), the rides whose journals stay kept beside their new ones
     * (`kept`: their full size, #1054 r1 F04) and each charge's kept copy with its new file.
     */
    private static void checkRoom(Storage storage, List<Long> rides, long charges, long kept) throws IOException {
        if (rides.isEmpty() && charges <= 0 && kept <= 0) return;
        List<Long> largest = new ArrayList<>(rides); largest.sort(Collections.reverseOrder());
        long need = BackupTransaction.MARGIN + 2 * charges + kept;
        for (int i = 0; i < Math.min(largest.size(), RestoreWorkers.threads()); i++) need += largest.get(i);
        BackupTransaction.requireSpace(storage, need);
    }
    /**
     * The digest a staged recording's journal would have once written for `target`, written nowhere (#1042 r1 F03), from
     * the kept original when the stage has one, as a rewrite would be; a charge's is its plain text's (ChargeSessionStore's
     * digest). A ride's is worked out once a file and scooter and kept on the stage.
     */
    private static RideStore.Digest mappedDigest(Prepared prepared, Recording recording, File journal, boolean charge, String target) throws IOException {
        File kept = AppDataArchive.contained(new File(prepared.directory, ORIGINALS), recording.path);
        File source = kept.isFile() ? kept : journal;
        if (charge) {
            byte[] plain = ChargeSessionStore.reassigned(source, target);
            try { return new RideStore.Digest(plain.length, java.security.MessageDigest.getInstance("SHA-256").digest(plain)); }
            catch (java.security.NoSuchAlgorithmException missing) { throw new AssertionError(missing); }
        }
        // The file as it is now (its identity, size and date) and the scooter: a journal written since is worked out again.
        String key = target + "|" + RideArchive.identity(source) + "|" + source.length() + "|" + source.lastModified();
        Object[] known = prepared.mapped.get(source.getPath());
        if (known != null && known[0].equals(key)) return (RideStore.Digest) known[1];
        RideStore.Digest digest = RideStore.reassignedDigest(source, target);
        prepared.mapped.put(source.getPath(), new Object[]{key, digest});
        return digest;
    }
    /**
     * One staged ride's journal written for `target` (see match()), never a second copy where one will do (#1042 r1 F03):
     * - from its kept original, when the stage has one;
     * - in place, when the stage's journal is a review's rewrite (`.written`): writing back for its own scooter gives the
     *   backup's bytes again, so that's what it holds then;
     * - otherwise (the backup's own journal) it moves aside as the kept original while the new one is written, and once
     *   writing that back would give its bytes (RideStore.reassignJournal's `own`: any journal Volt wrote), `.written` is
     *   left in its place and the copy goes. If the write fails, the journal goes back.
     */
    private static void rewrite(Prepared prepared, Recording recording, File journal, String target) throws IOException {
        File kept = AppDataArchive.contained(new File(prepared.directory, ORIGINALS), recording.path), written = new File(kept.getPath() + WRITTEN);
        if (kept.isFile()) { RideStore.reassignJournal(kept, journal, target); return; }
        if (written.isFile()) {
            RideStore.reassignJournal(journal, target);
            if (target.equals(recording.profile)) Files.deleteIfExists(written.toPath());
            return;
        }
        // Only recordings(), one at a time, gets here without the folder (match() makes them first).
        if (!kept.getParentFile().isDirectory()) AppDataArchive.mkdir(kept.getParentFile());
        Files.move(journal.toPath(), kept.toPath(), StandardCopyOption.ATOMIC_MOVE);
        boolean reversible;
        // The mark is made before the new journal is installed (#1054 r1 F06): a mark that can't be made refuses the write,
        // and the journal goes back, so no rewrite stands with its copy kept for nothing.
        try { reversible = RideStore.reassignJournal(kept, journal, target, recording.profile, written); }
        catch (IOException | RuntimeException failure) {
            try { Files.move(kept.toPath(), journal.toPath(), StandardCopyOption.ATOMIC_MOVE); } catch (IOException back) { failure.addSuppressed(back); }
            throw failure;
        }
        // A copy that can't be removed stays (a kept copy is always used first), costing only its space.
        if (reversible) { try { Files.delete(kept.toPath()); } catch (IOException stays) { /* See above. */ } }
    }
    /** Keeps a staged journal as the backup held it (bytes and date), once, before a merge plan re-associates it in place. */
    private static void keepOriginal(Prepared prepared, String path) throws IOException {
        File kept = AppDataArchive.contained(new File(prepared.directory, ORIGINALS), path);
        if (kept.exists()) return;
        File journal = AppDataArchive.contained(prepared.data, "files/" + path), partial = new File(kept.getPath() + ".partial");
        try {
            AppDataArchive.copyFile(journal, partial, AppDataArchive.MAX_FILE_BYTES);
            partial.setLastModified(journal.lastModified());
            Files.move(partial.toPath(), kept.toPath(), StandardCopyOption.ATOMIC_MOVE);
        } catch (IOException failure) {
            // A copy cut short (no space) is removed at once: left in the stage, it would hold that space until the stage
            // goes, and a retry in this session would need it on top (BackupTransaction's margin). Council P3 on #966.
            try { AppDataArchive.deleteTree(partial); } catch (IOException cleanup) { failure.addSuppressed(cleanup); }
            throw failure;
        }
    }
    /** Puts one kept journal back in the stage; false when none was kept. */
    private static boolean restoreOriginal(Prepared prepared, String path) throws IOException {
        File kept = AppDataArchive.contained(new File(prepared.directory, ORIGINALS), path);
        if (!kept.isFile()) return false;
        Files.move(kept.toPath(), AppDataArchive.contained(prepared.data, "files/" + path).toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
        Files.deleteIfExists(new File(kept.getPath() + WRITTEN).toPath());
        return true;
    }
    /**
     * Every staged journal back as the backup held it, so the stage holds the backup's files as they were: each ride a
     * review wrote without keeping its journal (`.written`) written back for its own scooter, which gives its bytes, side
     * by side, under Matching's words (its space checked first, for those not written back yet: #1054 r1 F07, a retry after
     * a write back failed partway); then every kept journal moved back.
     */
    private static void restoreOriginals(Storage storage, Prepared prepared) throws IOException {
        File originals = new File(prepared.directory, ORIGINALS);
        if (!originals.exists()) return;
        List<Recording> marked = new ArrayList<>();
        for (Recording ride : prepared.rides) if (ride.readable && writtenOnly(originals, ride.path)) marked.add(ride);
        List<java.util.concurrent.Future<String>> naming = new ArrayList<>();
        List<String> names;
        try (RestoreWorkers workers = new RestoreWorkers()) {
            for (Recording ride : marked) naming.add(workers.run(() -> current(AppDataArchive.contained(prepared.data, "files/" + ride.path), false)));
            workers.await();
            names = RestoreWorkers.results(naming);
        }
        List<Recording> back = new ArrayList<>(); List<Long> sizes = new ArrayList<>();
        for (int i = 0; i < marked.size(); i++) {
            Recording ride = marked.get(i);
            if (names.get(i).equals(ride.profile)) continue;
            back.add(ride); sizes.add(Math.max(0, AppDataArchive.contained(prepared.data, "files/" + ride.path).length()));
        }
        if (!back.isEmpty()) {
            checkRoom(storage, sizes, 0, 0);
            RestoreProgress progress = storage.progress();
            long total = 0; for (long size : sizes) total += size;
            if (!progress.planned()) progress.plan(new int[]{RestoreProgress.MATCHING}, new long[]{RestoreProgress.cost(RestoreProgress.MATCHING, total)});
            progress.step(RestoreProgress.MATCHING, back.size(), RestoreProgress.ITEMS);
            try (RestoreWorkers workers = new RestoreWorkers()) {
                for (Recording ride : back) workers.run(() -> {
                    File journal = AppDataArchive.contained(prepared.data, "files/" + ride.path);
                    RideStore.reassignJournal(journal, ride.profile);
                    progress.add(1);
                    return null;
                });
                workers.await();
            }
        }
        for (String folder : RECORDING_FOLDERS) {
            File[] kept = new File(originals, folder).listFiles();
            if (kept != null) for (File file : kept) {
                String name = file.getName();
                if (!name.endsWith(".partial") && !name.endsWith(".mapping") && !name.endsWith(WRITTEN)) restoreOriginal(prepared, folder + "/" + name);
            }
        }
        AppDataArchive.deleteTree(originals);
    }
    /** This phone's recordings folders, each as its file count, newest change and total size. A folder that can't be listed
     * counts as -1 here; Replace everything then refuses at its rollback copy, before any change (BackupTransaction). */
    static String recordingsSeen(Storage storage) {
        StringBuilder seen = new StringBuilder();
        for (String folder : RECORDING_FOLDERS) {
            File directory = new File(storage.files(), folder); File[] files = directory.listFiles();
            long newest = 0, bytes = 0; int count = files == null ? directory.exists() ? -1 : 0 : files.length;
            if (files != null) for (File file : files) { newest = Math.max(newest, file.lastModified()); bytes += file.length(); }
            seen.append(folder).append(':').append(count).append(':').append(newest).append(':').append(bytes).append(';');
        }
        return seen.toString();
    }
    private static String current(File journal, boolean charge) throws IOException {
        if (charge) return ChargeSessionStore.inspectJournal(journal).profile;
        RideStore.Start start = RideStore.start(journal); if (start != null) return start.scooterId;
        // START past the journal's first records (all RideStore.start reads): read the whole journal, as staging did, so
        // whatever staging accepted the review accepts, and it is rewritten only if it names another scooter (#1038 F04).
        try { return RideStore.inspectStaged(journal).scooterId; }
        catch (IOException unreadable) { throw new BackupException(M.backupEngineBackupContainsUnreadableRide(), unreadable); }
    }
    /** Replace everything: backup values for every assigned and unassigned key, this phone's
     * excluded keys kept; a finished setup drops wizard progress and dashboard undo is dropped. */
    static Map<String, Map<String, Object>> replacement(Map<String, Map<String, Object>> live, Map<String, Map<String, Object>> backup) {
        Map<String, Map<String, Object>> result = new LinkedHashMap<>();
        for (String name : BackupRegistry.NAMESPACES) {
            Map<String, Object> values = new LinkedHashMap<>();
            for (Map.Entry<String, Object> entry : live.get(name).entrySet()) {
                BackupRegistry.Rule rule = BackupRegistry.rule(name, entry.getKey());
                if (rule != null && rule.excluded() && !rule.key.equals("dashboard_restore_undo_v1_")) values.put(entry.getKey(), entry.getValue());
            }
            for (Map.Entry<String, Object> entry : backup.get(name).entrySet()) {
                BackupRegistry.Rule rule = BackupRegistry.rule(name, entry.getKey());
                if (rule == null || !rule.excluded()) values.put(entry.getKey(), copyValue(entry.getValue()));
            }
            result.put(name, values);
        }
        if (Boolean.TRUE.equals(result.get("onboarding").get(BackupRegistry.OnboardingKeys.DONE))) result.get("onboarding").keySet().removeIf(key -> !key.equals(BackupRegistry.OnboardingKeys.DONE));
        return result;
    }
    /** Every backup scooter referenced by the given categories, in a stable order. */
    private static Set<String> referenced(Map<String, Map<String, Object>> prefs, List<BackupProfiles.Profile> profiles, List<Recording> rides, List<Recording> charges, Set<String> history, Set<String> categories) {
        Set<String> result = new LinkedHashSet<>();
        if (categories.contains(BackupRegistry.SCOOTERS)) for (BackupProfiles.Profile profile : profiles) result.add(profile.id);
        for (String category : new String[]{BackupRegistry.DASHBOARDS, BackupRegistry.SCOOTER_PREFERENCES}) if (categories.contains(category)) result.addAll(perProfile(prefs, category));
        if (categories.contains(BackupRegistry.RIDES)) for (Recording r : rides) if (r.readable) result.add(r.profile);
        if (categories.contains(BackupRegistry.CHARGES)) for (Recording r : charges) if (r.readable) result.add(r.profile);
        if (categories.contains(BackupRegistry.HISTORY)) result.addAll(history);
        return result;
    }

    // ---- Helpers -----------------------------------------------------------------------------

    static void checkStage(Storage storage, Prepared prepared) throws IOException {
        if (prepared == null || prepared.consumed || !AppDataArchive.isStage(storage, prepared.directory) || !prepared.data.isDirectory()) throw new BackupException(M.backupEngineChooseBackupAgain());
    }
    /**
     * This phone's saved scooters, read by the rule a restore uses (model evidence included), so Back up never records keys
     * from a list that wouldn't restore. A held list (ScooterProfiles.held) is refused: set aside first, or read through
     * {@link #backupView}.
     */
    static List<BackupProfiles.Profile> profiles(Map<String, Map<String, Object>> prefs) throws IOException {
        Map<String, Object> profiles = prefs.get("profiles");
        refuseHeld(profiles);
        try { return BackupProfiles.parse(profiles == null ? null : profiles.get("items")); }
        catch (IOException unreadable) { throw new BackupException(M.backupEngineSavedScootersPhoneCantRead(), unreadable); }
    }
    /**
     * A held list (ScooterProfiles.held) is refused, with the engine's message as before 2.0.8 (My scooters says how to set it aside). Held means the restore rule (model evidence
     * included) refuses it, so a list that passes here also passes that rule: profiles() reads by it.
     */
    private static void refuseHeld(Map<String, Object> profiles) throws IOException {
        Object items = profiles == null ? null : profiles.get("items");
        if (items instanceof String && ScooterProfiles.held((String) items)) throw new BackupException(M.backupEngineSavedScootersPhoneCantRead());
    }
    /**
     * Back up's view of the phone's preferences (design A, A5): while the saved scooters are held, a copy with
     * ScooterProfiles.setAside applied (items clean, the rest in profiles.unreadable); otherwise the preferences themselves.
     * The count, the file, the keys recorded and the note all read this one view.
     */
    static Map<String, Map<String, Object>> backupView(Map<String, Map<String, Object>> prefs) {
        Map<String, Object> profiles = prefs.get("profiles");
        Object items = profiles == null ? null : profiles.get("items");
        if (!(items instanceof String) || !ScooterProfiles.held((String) items)) return prefs;
        Object unreadable = profiles.get(ScooterProfiles.UNREADABLE);
        String[] aside = ScooterProfiles.setAside((String) items, unreadable instanceof String ? (String) unreadable : null);
        Map<String, Map<String, Object>> view = copy(prefs);
        view.get("profiles").put("items", aside[0]);
        if (aside[1] != null) view.get("profiles").put(ScooterProfiles.UNREADABLE, aside[1]);
        return view;
    }
    /** The saved scooter text set aside in these preferences (profiles.unreadable), or null. */
    static String unreadable(Map<String, Map<String, Object>> prefs) {
        Map<String, Object> profiles = prefs.get("profiles");
        Object text = profiles == null ? null : profiles.get(ScooterProfiles.UNREADABLE);
        return text instanceof String ? (String) text : null;
    }
    /** Back up holds saved scooter data Volt can't read (its note): the one rule the file and the note share. */
    static boolean keepsUnreadable(Map<String, Map<String, Object>> prefs) { return !ScooterProfiles.unreadableTexts(unreadable(backupView(prefs))).isEmpty(); }
    /**
     * What a backup of Scooters & setup keys records once its file is saved (KeyBackups): each owner key its list holds,
     * and the fingerprint of the text set aside when there is any.
     */
    static Map<String, String> heldKeys(Map<String, Map<String, Object>> prefs) throws IOException {
        Map<String, Map<String, Object>> view = backupView(prefs);
        Map<String, String> result = KeyBackups.held(profiles(view));
        String unreadable = unreadable(view);
        if (!ScooterProfiles.unreadableTexts(unreadable).isEmpty()) result.put(KeyBackups.UNREADABLE, KeyBackups.fingerprint(unreadable));
        return result;
    }
    /** Keys of one category, by namespace; every namespace is present. */
    static Map<String, Map<String, Object>> subset(Map<String, Map<String, Object>> prefs, String category) {
        Map<String, Map<String, Object>> result = new LinkedHashMap<>();
        for (String name : BackupRegistry.NAMESPACES) {
            Map<String, Object> values = new LinkedHashMap<>();
            Map<String, Object> source = prefs.get(name);
            if (source != null) for (Map.Entry<String, Object> entry : source.entrySet()) if (category.equals(BackupRegistry.category(name, entry.getKey()))) values.put(entry.getKey(), copyValue(entry.getValue()));
            result.put(name, values);
        }
        return result;
    }
    private static Map<String, Map<String, Object>> unassigned(Map<String, Map<String, Object>> prefs) {
        Map<String, Map<String, Object>> result = new LinkedHashMap<>();
        for (String name : BackupRegistry.NAMESPACES) {
            Map<String, Object> values = new LinkedHashMap<>();
            for (Map.Entry<String, Object> entry : prefs.get(name).entrySet()) if (BackupRegistry.rule(name, entry.getKey()) == null) values.put(entry.getKey(), copyValue(entry.getValue()));
            result.put(name, values);
        }
        return result;
    }
    /** Scooter IDs with entries of a per-scooter category. Home's no-scooter layout is not a
     * scooter: it is never counted, mapped or merged, and travels only with Replace everything. */
    private static Set<String> perProfile(Map<String, Map<String, Object>> prefs, String category) {
        Set<String> result = new LinkedHashSet<>();
        for (String name : BackupRegistry.NAMESPACES) if (prefs.get(name) != null) for (String key : prefs.get(name).keySet()) {
            BackupRegistry.Rule rule = BackupRegistry.rule(name, key);
            if (rule != null && category.equals(rule.category) && rule.perProfile && rule.profile(key) != null) result.add(rule.profile(key));
        }
        result.remove(NO_SCOOTER);
        return result;
    }
    private static byte[] encode(Map<String, Map<String, Object>> values) throws IOException {
        List<String> names = new ArrayList<>(); for (Map.Entry<String, Map<String, Object>> entry : values.entrySet()) if (!entry.getValue().isEmpty()) names.add(entry.getKey());
        return AppDataArchive.encodePreferences(values, names);
    }
    static int count(Map<String, Map<String, Object>> values) { int n = 0; for (Map<String, Object> v : values.values()) n += v.size(); return n; }
    static Map<String, Map<String, Object>> copy(Map<String, Map<String, Object>> prefs) {
        Map<String, Map<String, Object>> result = new LinkedHashMap<>();
        for (String name : BackupRegistry.NAMESPACES) { Map<String, Object> values = new LinkedHashMap<>(); Map<String, Object> source = prefs.get(name);
            if (source != null) for (Map.Entry<String, Object> e : source.entrySet()) values.put(e.getKey(), copyValue(e.getValue())); result.put(name, values); }
        return result;
    }
    private static Object copyValue(Object value) { return value instanceof Set ? new LinkedHashSet<>((Set<?>) value) : value; }
    private static String count(String category, int items) {
        if (category.equals(BackupRegistry.SCOOTERS) || category.equals(BackupRegistry.DASHBOARDS) || category.equals(BackupRegistry.SCOOTER_PREFERENCES) || category.equals(BackupRegistry.HISTORY)) return plural(items, "scooter");
        if (category.equals(BackupRegistry.PREFERENCES)) return plural(items, "setting");
        return plural(items, category.equals(BackupRegistry.RIDES) ? "ride" : "charge");
    }
    static String plural(int count, String noun) { return count + " " + noun + (count == 1 ? "" : "s"); }
    private static String bounded(String value, int max) { return value.length() <= max ? value : value.substring(0, max); }
}
