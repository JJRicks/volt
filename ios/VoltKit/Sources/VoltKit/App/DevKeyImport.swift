// DEBUG builds only: a one-time owner-key import for a developer's test on a real iPhone, with no Add a scooter step.
// At launch the app looks for Documents/dev-import/key.txt (one line: the 12-hex-character key) and mac.txt (the
// scooter's advertised address), saves the key to the Keychain for the saved scooter at that address (adding one if
// there is none), then deletes both files, and logs only "dev key imported". A refused import never deletes a key file:
// it moves its files aside to dev-import/refused/<time>-<n>-key.txt (a new name each time, never over an earlier one),
// and writes a marker (dev-import/refused.marker: the refused key.txt's size and modification time, never its text), so
// the same file is never retried even when it can't be moved; a new key.txt is. When neither the marker nor the move can
// be written (a full disk), the refusal is kept in memory for the rest of the run and logged. It logs only the reason,
// never the key. Like Add, it never
// overwrites a working key: for a scooter that already has a different one, the import waits as a pending key until it
// passes the owner check, and a different key already waiting is never replaced or dropped (it can't be shown here),
// even when the import is the saved key itself. Release builds don't contain this code at all.

#if DEBUG
import Foundation

public enum DevKeyImport {
    public enum Outcome: Equatable {
        /// No key.txt: nothing to do.
        case nothing
        case imported(UUID)
        /// The scooter already had a different working key: the import waits as its pending key until the owner check
        /// passes (OwnerKeyStore.savePending), so a mistyped import can't replace the key that works.
        case pending(UUID)
        /// The files were there but unusable, or a different key is waiting (the reason names no key or address). The
        /// files move to dev-import/refused/.
        case refused(String)
    }

    public static let folderName = "dev-import"
    /// Where a refused import's files go: kept, never imported automatically.
    public static let refusedFolderName = "refused"

    @discardableResult
    public static func run(documents: URL, scooters: SavedScooterStore, keys: OwnerKeyStore,
                           fileManager: FileManager = .default, log: (String) -> Void) -> Outcome {
        let folder = documents.appendingPathComponent(folderName, isDirectory: true)
        let keyFile = folder.appendingPathComponent("key.txt"), macFile = folder.appendingPathComponent("mac.txt")
        guard fileManager.fileExists(atPath: keyFile.path) else { return .nothing }
        let marker = folder.appendingPathComponent(refusedMarkerName)
        let stamp = fileStamp(keyFile, fileManager)
        // Refused before (and left in place because it couldn't be moved): not tried again until key.txt changes. With
        // neither a marker nor a move (a full disk), this run's memory says so instead.
        let memoryKey = keyFile.path + "|" + (stamp ?? "?")
        if refusedThisRun.contains(memoryKey) {
            log("dev key import refused before; replace key.txt to try again")
            return .refused("refused before; replace key.txt to try again")
        }
        if let stamp, let refused = try? String(contentsOf: marker, encoding: .utf8), refused == stamp {
            log("dev key import refused before; replace key.txt to try again")
            return .refused("refused before; replace key.txt to try again")
        }
        let outcome = importFiles(keyFile: keyFile, macFile: macFile, scooters: scooters, keys: keys)
        switch outcome {
        case .imported, .pending:
            log("dev key imported")
            try? fileManager.removeItem(at: marker)
            try? fileManager.removeItem(at: keyFile)
            try? fileManager.removeItem(at: macFile)
            if let left = try? fileManager.contentsOfDirectory(atPath: folder.path), left.isEmpty {
                try? fileManager.removeItem(at: folder)
            }
        case .refused(let reason):
            log("dev key import refused: " + reason)
            let marked = stamp.map { fileManager.createFile(atPath: marker.path, contents: Data($0.utf8)) } ?? false
            let aside = folder.appendingPathComponent(refusedFolderName, isDirectory: true)
            try? fileManager.createDirectory(at: aside, withIntermediateDirectories: true)
            let prefix = uniquePrefix(in: aside, fileManager)
            var keyMoved = false
            for file in [keyFile, macFile] where fileManager.fileExists(atPath: file.path) {
                // A failed move leaves the file where it is (the marker stops a retry); nothing is ever deleted here.
                do {
                    try fileManager.moveItem(at: file, to: aside.appendingPathComponent(prefix + file.lastPathComponent))
                    if file == keyFile { keyMoved = true }
                } catch {}
            }
            if !marked && !keyMoved {
                refusedThisRun.insert(memoryKey)
                log("dev key import: couldn't mark or move the refused key.txt (disk full?); not retried until the app restarts")
            }
        case .nothing: break
        }
        return outcome
    }

    public static let refusedMarkerName = "refused.marker"

    /// Refusals neither marked nor moved (a full disk): key.txt's path and stamp, for the rest of this run.
    private static let refusedThisRun = RefusedMemory()
    private final class RefusedMemory: @unchecked Sendable {
        private var keys: Set<String> = []
        private let lock = NSLock()
        func contains(_ key: String) -> Bool { lock.lock(); defer { lock.unlock() }; return keys.contains(key) }
        func insert(_ key: String) { lock.lock(); defer { lock.unlock() }; keys.insert(key) }
    }

    /// A file's size and modification time, to know the refused key.txt again without keeping its text.
    static func fileStamp(_ url: URL, _ fileManager: FileManager) -> String? {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path) else { return nil }
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? -1
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(size) \(modified)"
    }

    /// "<UTC time>-<n>-": a name prefix no earlier refused file in this folder has.
    static func uniquePrefix(in folder: URL, _ fileManager: FileManager) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let time = formatter.string(from: Date())
        var n = 1
        while fileManager.fileExists(atPath: folder.appendingPathComponent("\(time)-\(n)-key.txt").path)
                || fileManager.fileExists(atPath: folder.appendingPathComponent("\(time)-\(n)-mac.txt").path) { n += 1 }
        return "\(time)-\(n)-"
    }

    private static func importFiles(keyFile: URL, macFile: URL, scooters: SavedScooterStore, keys: OwnerKeyStore) -> Outcome {
        guard let keyText = try? String(contentsOf: keyFile, encoding: .utf8) else { return .refused("key.txt unreadable") }
        let line = keyText.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }).first.map(String.init) ?? ""
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        // Exactly 12 hex characters, as the brief's file format says (no separators here).
        guard trimmed.utf8.count == 12, trimmed.unicodeScalars.allSatisfy({ $0.properties.isASCIIHexDigit }) else {
            return .refused("key.txt is not 12 hex characters")
        }
        guard let macText = try? String(contentsOf: macFile, encoding: .utf8),
              let address = HardwareAddress(text: macText.split(whereSeparator: \.isNewline).first.map(String.init) ?? "") else {
            return .refused("mac.txt missing or not an address")
        }
        // Nothing is added to a held list, and no key is saved for a scooter it can't keep: the files stay.
        scooters.reload()
        if scooters.held { return .refused("saved scooters held: set the unreadable data aside in My scooters first") }
        let scooter = scooters.scooter(at: address) ?? SavedScooter(hardwareAddress: address.text)
        let id = scooter.id
        let key = OwnerKeyText.normalize(trimmed)
        // A working key stays put (as in Add): a different import waits for the owner check instead.
        let waiting = keys.pendingKeyText(for: id)
        if let working = keys.keyText(for: id), working != key {
            if let waiting {
                return waiting == key ? .pending(id) : .refused("a different new key is already waiting for this scooter")
            }
            do { try keys.savePending(trimmed, for: id) } catch { return .refused("the Keychain refused the key") }
            return .pending(id)
        }
        // The saved key again, or no saved key: a different key already waiting is never dropped or bypassed unseen.
        if let waiting, waiting != key { return .refused("a different new key is already waiting for this scooter") }
        if scooters.scooter(id) == nil { scooters.put(scooter) }
        if keys.keyText(for: id) == nil {
            do { try keys.save(trimmed, for: id) } catch { return .refused("the Keychain refused the key") }
        }
        // A pending copy of the same key is now the saved key.
        if waiting != nil { keys.discardPending(for: id) }
        return .imported(id)
    }
}
#endif
