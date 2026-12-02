// DEBUG builds only: a one-time owner-key import for a developer's test on a real iPhone, with no Add a scooter step.
// At launch the app looks for Documents/dev-import/key.txt (one line: the 12-hex-character key) and mac.txt (the
// scooter's advertised address), saves the key to the Keychain for the saved scooter at that address (adding one if
// there is none), then deletes both files whatever happened, and logs only "dev key imported". Release builds don't
// contain this code at all.

#if DEBUG
import Foundation

public enum DevKeyImport {
    public enum Outcome: Equatable {
        /// No key.txt: nothing to do.
        case nothing
        case imported(UUID)
        /// The files were there but unusable (the reason names no key or address). Both were deleted anyway.
        case refused(String)
    }

    public static let folderName = "dev-import"

    @discardableResult
    public static func run(documents: URL, scooters: SavedScooterStore, keys: OwnerKeyStore,
                           fileManager: FileManager = .default, log: (String) -> Void) -> Outcome {
        let folder = documents.appendingPathComponent(folderName, isDirectory: true)
        let keyFile = folder.appendingPathComponent("key.txt"), macFile = folder.appendingPathComponent("mac.txt")
        guard fileManager.fileExists(atPath: keyFile.path) else { return .nothing }
        defer {
            try? fileManager.removeItem(at: keyFile)
            try? fileManager.removeItem(at: macFile)
            if let left = try? fileManager.contentsOfDirectory(atPath: folder.path), left.isEmpty {
                try? fileManager.removeItem(at: folder)
            }
        }
        let outcome = importFiles(keyFile: keyFile, macFile: macFile, scooters: scooters, keys: keys)
        switch outcome {
        case .imported: log("dev key imported")
        case .refused(let reason): log("dev key import refused: " + reason)
        case .nothing: break
        }
        return outcome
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
        var scooter = scooters.scooter(at: address) ?? SavedScooter(hardwareAddress: address.text)
        if scooters.scooter(scooter.id) == nil { scooters.put(scooter) }
        do {
            try keys.save(trimmed, for: scooter.id)
        } catch {
            return .refused("the Keychain refused the key")
        }
        scooter = scooters.scooter(scooter.id) ?? scooter
        return .imported(scooter.id)
    }
}
#endif
