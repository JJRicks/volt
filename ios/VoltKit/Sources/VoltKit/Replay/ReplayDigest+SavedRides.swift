// The replay kit's rides digest read through RideLibrary's saved summaries (volt-digest rides with
// VOLT_DIGEST_SUMMARIES=<folder>; tools/ios/replay-compare.sh rides --summaries): proves on a real folder that a saved
// entry gives the same summary as a replay, and times both.
//
// RideLibrary recovers an unfinished journal by appending to it, so it never opens the replayed folder: each journal
// that ends finished (RideJournal.finishedStop) and has a ride id's name is copied into the work folder, with its
// modified time, and the library reads the copies. Every other file (unfinished, damaged tail, other names, unreadable)
// is digested directly, as without the variable. The keep verdict and `stopped` need the replay's keep-rule inputs,
// which Android's saved entry doesn't carry, so they come from a direct replay outside the timed library read.
import Foundation

extension ReplayDigest {
    public final class SavedRides {
        private let library: RideLibrary
        private let copies: URL
        private var copied: Set<String> = []
        /// Rides whose summary came from a saved entry (no replay), and the library's time reading summaries.
        public private(set) var served = 0
        public private(set) var libraryMs = 0.0
        public var replays: Int { library.replays }
        public var written: Int { library.index?.entriesWritten ?? 0 }

        /// `work` is a new folder of the caller's (removed by the caller); `summaries` the saved summaries' folder.
        public init(folder: URL, work: URL, summaries: URL) throws {
            copies = work.appendingPathComponent("rides", isDirectory: true)
            try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
            for name in ReplayDigest.sortedNames(folder) where name.hasSuffix(".csv") && RideLibrary.validId(String(name.dropLast(4))) {
                let source = folder.appendingPathComponent(name)
                guard FileManager.default.isReadableFile(atPath: source.path), let key = RideFileTime.of(source),
                      RideJournal.finishedStop(source) != nil else { continue }
                let copy = copies.appendingPathComponent(name)
                try FileManager.default.copyItem(at: source, to: copy)
                guard RideFileTime.setModified(copy, key.modified) else { continue }
                copied.insert(name)
            }
            library = try RideLibrary(directory: copies, heldDirectory: work.appendingPathComponent("held", isDirectory: true),
                                      summaryDirectory: summaries)
        }

        /// One file's digest: through the library when it was copied, else ReplayDigest.ride.
        public func ride(file: URL) throws -> (readable: Bool, fields: Fields) {
            let name = file.lastPathComponent
            guard copied.contains(name) else { return try ReplayDigest.ride(file: file) }
            let before = library.replays, started = DispatchTime.now().uptimeNanoseconds
            let summary = try library.get(String(name.dropLast(4)))
            libraryMs += Double(DispatchTime.now().uptimeNanoseconds - started) / 1e6
            guard let summary else { return (false, []) }
            if library.replays == before { served += 1 }
            guard let a = try RideJournal.replay(file: file, id: String(name.dropLast(4))) else { return (false, []) }
            return (true, rideFields(summary, stopped: !summary.active, keep: keepVerdict(a)))
        }

        /// Waits for the saved summaries' writes.
        public func finish() { library.flushIndex() }
    }
}
