// The saved backup, opened again where the save sheet put it (BackupSaveCheck.matches, #998): Android reads the saved
// Uri back through its provider; the iPhone reads the saved URL back through the file's provider, with access to it held
// (security-scoped) and the read coordinated, so iCloud Drive and other providers hand over the file they keep, not a
// placeholder. A provider that blocks is given up by the check's stall limit: abandon() cancels the coordination, and
// nothing read after that counts.
import Foundation
import VoltKit

final class CoordinatedSavedFile: BackupSavedFile, @unchecked Sendable {
    private let url: URL
    private let coordinator = NSFileCoordinator()
    private let lock = NSLock()
    private var abandoned = false

    init(_ url: URL) { self.url = url }

    func read(opened: () -> Void, chunk: (UnsafeRawBufferPointer) -> Bool) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var coordination: NSError?
        var failure: Error?
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordination) { readable in
            do {
                try BackupSaveCheck.readFile(readable, opened: opened) { bytes in !self.gone && chunk(bytes) }
            } catch { failure = error }
        }
        if let coordination { throw coordination }
        if let failure { throw failure }
    }

    private var gone: Bool { lock.lock(); defer { lock.unlock() }; return abandoned }

    func abandon() {
        lock.lock(); abandoned = true; lock.unlock()
        coordinator.cancel()
    }
}
